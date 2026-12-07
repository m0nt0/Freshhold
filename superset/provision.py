"""Idempotent provisioning over the Superset REST API: IRIS connection, datasets on the CrunchCo_View SQL views, charts, dashboard "Freshhold - Sam's Monday"."""
import json
import os
import sys
import time

import requests

E = os.environ.get
BASE = "http://localhost:8088"
USER, PWD = E("SUPERSET_ADMIN_USER", "admin"), E("SUPERSET_ADMIN_PASSWORD", "admin")
IRIS_URI = "iris://%s:%s@%s:%s/%s" % (E("IRIS_USER", "_SYSTEM"), E("IRIS_PASSWORD", "SYS"), E("IRIS_HOST", "iris"), E("IRIS_SQL_PORT", "1972"), E("IRIS_NAMESPACE", "SC"))
DB, DASH, SCHEMA = "Freshhold IRIS (SC)", "Freshhold - Sam's Monday", "CrunchCo_View"

# (chart name, view, viz_type, params, what Sam does with it)
CHARTS = [
    ("Supplier late rate (%)", "SupplierDelivery", "echarts_timeseries_bar",
     {"x_axis": "supplier", "metrics": [{"expressionType": "SQL", "sqlExpression": "MAX(latePct)", "label": "late %"}], "orientation": "horizontal", "groupby": []}),
    ("Fill rate: delivered vs in transit (%)", "FillRate", "echarts_timeseries_bar",
     {"x_axis": "supplier", "metrics": [{"expressionType": "SQL", "sqlExpression": "MAX(deliveredPct)", "label": "delivered %"},
                                         {"expressionType": "SQL", "sqlExpression": "MAX(inTransitPct)", "label": "in transit %"}], "groupby": []}),
    ("Stock by days to expiry (units)", "StockExpiry", "echarts_timeseries_bar",
     {"x_axis": "bucket", "metrics": [{"expressionType": "SQL", "sqlExpression": "SUM(quantity)", "label": "units"}], "groupby": []}),
    ("Late store orders by customer", "LateStoreOrders", "echarts_timeseries_bar",
     {"x_axis": "customer", "metrics": [{"expressionType": "SQL", "sqlExpression": "COUNT(*)", "label": "late orders"}], "orientation": "horizontal", "groupby": []}),
    ("Revenue by gift basket", "RevenueByBasket", "echarts_timeseries_bar",
     {"x_axis": "basket", "metrics": [{"expressionType": "SQL", "sqlExpression": "SUM(revenue)", "label": "revenue"}], "orientation": "horizontal", "groupby": []}),
    ("Late store orders (total)", "LateStoreOrders", "big_number_total",
     {"metric": {"expressionType": "SQL", "sqlExpression": "COUNT(*)", "label": "late orders"}}),
]


def main():
    s = requests.Session()
    for _ in range(120):  # server start
        try:
            if s.get(BASE + "/health", timeout=3).ok: break
        except requests.RequestException: pass
        time.sleep(3)
    tok = s.post(BASE + "/api/v1/security/login", json={"username": USER, "password": PWD, "provider": "db", "refresh": True}).json()["access_token"]
    s.headers["Authorization"] = "Bearer " + tok
    s.headers["X-CSRFToken"] = s.get(BASE + "/api/v1/security/csrf_token/").json()["result"]
    s.headers["Referer"] = BASE

    def api(method, path, **kw):
        r = s.request(method, BASE + "/api/v1/" + path, **kw)
        if not r.ok: raise RuntimeError("%s %s: %s %s" % (method, path, r.status_code, r.text[:300]))
        return r.json()

    def find(path, col, val):
        q = json.dumps({"filters": [{"col": col, "opr": "eq", "value": val}]})
        res = api("GET", path + "/", params={"q": q})["result"]
        return res[0]["id"] if res else None

    db = find("database", "database_name", DB)
    if not db:
        db = api("POST", "database/", json={"database_name": DB, "sqlalchemy_uri": IRIS_URI, "expose_in_sqllab": True})["id"]
    ds = {}
    for v in {c[1] for c in CHARTS}:
        q = json.dumps({"filters": [{"col": "table_name", "opr": "eq", "value": v}]})
        res = api("GET", "dataset/", params={"q": q})["result"]
        ds[v] = res[0]["id"] if res else api("POST", "dataset/", json={"database": db, "schema": SCHEMA, "table_name": v})["id"]
    dash = find("dashboard", "dashboard_title", DASH) or api("POST", "dashboard/", json={"dashboard_title": DASH, "published": True})["id"]
    ids = []
    for name, view, viz, params in CHARTS:
        p = dict(params, viz_type=viz, datasource="%d__table" % ds[view], adhoc_filters=[], row_limit=1000, color_scheme="supersetColors")
        # query_context makes the chart renderable and its data API usable without opening it in the explorer first
        qc = {"datasource": {"id": ds[view], "type": "table"}, "force": False, "result_format": "json", "result_type": "full", "form_data": p,
              "queries": [{"columns": [p["x_axis"]] if "x_axis" in p else [], "metrics": p.get("metrics") or [p["metric"]], "filters": [], "extras": {"where": "", "having": ""},
                           "row_limit": 1000, "orderby": [], "annotation_layers": [], "series_limit": 0}]}
        body = {"slice_name": name, "viz_type": viz, "datasource_id": ds[view], "datasource_type": "table", "params": json.dumps(p),
                "query_context": json.dumps(qc), "dashboards": [dash]}
        cid = find("chart", "slice_name", name)
        if cid: api("PUT", "chart/%d" % cid, json=body)
        else: cid = api("POST", "chart/", json=body)["id"]
        ids.append((cid, name))
    # grid: the number on top, then charts two per row
    pos = {"DASHBOARD_VERSION_KEY": "v2", "ROOT_ID": {"type": "ROOT", "id": "ROOT_ID", "children": ["GRID_ID"]},
           "GRID_ID": {"type": "GRID", "id": "GRID_ID", "children": [], "parents": ["ROOT_ID"]}}
    order = ids[-1:] + ids[:-1]
    for r in range(0, len(order), 2):
        row = "ROW-%d" % r
        pos["GRID_ID"]["children"].append(row)
        pos[row] = {"type": "ROW", "id": row, "children": [], "parents": ["ROOT_ID", "GRID_ID"], "meta": {"background": "BACKGROUND_TRANSPARENT"}}
        for cid, name in order[r:r + 2]:
            k = "CHART-%d" % cid
            pos[row]["children"].append(k)
            pos[k] = {"type": "CHART", "id": k, "children": [], "parents": ["ROOT_ID", "GRID_ID", row],
                      "meta": {"chartId": cid, "sliceName": name, "width": 4 if cid == order[0][0] else 6, "height": 50}}
    api("PUT", "dashboard/%d" % dash, json={"position_json": json.dumps(pos), "published": True})
    print("provisioned dashboard %r (id %d) with %d charts" % (DASH, dash, len(ids)), flush=True)


if __name__ == "__main__":
    try: main()
    except Exception as ex:
        print("PROVISION FAILED:", ex, file=sys.stderr, flush=True)
