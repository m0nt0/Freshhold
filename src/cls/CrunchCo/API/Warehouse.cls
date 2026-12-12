/// GET /api/crunchco/v1/warehouses and /suppliers (routed from CrunchCo.API.REST) + warehouse helpers for the other routes.
/// Logic is Embedded Python; the ObjectScript methods only talk to %request/%response.
Class CrunchCo.API.Warehouse Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

/// 1 if uid is a Location of type warehouse.
ClassMethod Known(uid As %String) As %Boolean [ Language = python ]
{
    import iris
    return 1 if list(iris.sql.exec("SELECT 1 FROM SC_Data.Location WHERE type='warehouse' AND uid=?", uid)) else 0
}

/// Reads the optional ?warehouse= param. Returns 0 and writes a 404 if it names no warehouse.
ClassMethod CheckParam(Output wh As %String) As %Boolean
{
    Set wh = %request.Get("warehouse","")
    If wh'="",'..Known(wh) {
        Set %response.Status = "404 Not Found"
        Write {"error":"unknown warehouse"}.%ToJSON()
        Quit 0
    }
    Quit 1
}

/// KPI values by warehouse name, read through the SCO KPI framework: {name: value}.
ClassMethod Kpi(kpi As %String) As %SYS.Python [ Language = python ]
{
    import iris, json
    r = json.loads(iris.cls("CrunchCo.Setup.Loader").Call("GET", "scbi/v1/kpi/values/" + kpi + "?expandDimension=warehouse"))
    return {v["label"]: v["value"] for v in r.get("values", [])}
}

/// KPI values by supplier, optionally filtered to one warehouse name: {supplier: value} (missing = no value); every supplier seen is added to `suppliers`.
/// SCO answers 500 (<DIVIDE> in KpiApiImpl) for a percentage KPI when one supplier in the slice has no
/// delivered shipment; then each supplier is asked on its own and the failing one gets no value.
ClassMethod KpiBySupplier(kpi As %String, whName As %String, suppliers As %SYS.Python) As %SYS.Python [ Language = python ]
{
    import iris, json
    from urllib.parse import quote
    call = iris.cls("CrunchCo.Setup.Loader").Call
    wf = "(warehouse,%s)" % quote(whName) if whName else ""
    out = {}
    try:
        r = json.loads(call("GET", "scbi/v1/kpi/values/%s?expandDimension=supplier%s" % (kpi, "&kpiFilter=" + wf if wf else "")))
        for v in r.get("values", []):
            out[v["label"]] = v["value"]
            suppliers[v["label"]] = 1
    except Exception:
        for s in sorted(suppliers):
            try:
                v = json.loads(call("GET", "scbi/v1/kpi/values/%s?kpiFilter=(supplier,%s)%s" % (kpi, quote(s), "," + wf if wf else ""))).get("values", [])
                if v: out[s] = v[0]["value"]
            except Exception: pass
    return out
}

/// Fill fields from the five fill-rate KPI values of one supplier or warehouse (None = no value): fillRate is delivered / ordered, projectedFillRate adds the in-transit goods.
ClassMethod Fill(k As %SYS.Python) As %SYS.Python [ Language = python ]
{
    f, t = k["FillRate"], k["InTransitRate"]
    # a slice without a line in scope: SCO answers 0 instead of no value
    n = float(k["OrderedQty"] or 0) > 0
    return {"fillRate": f if n else None, "inTransitRate": t if n else None, "projectedFillRate": round(float(f) + float(t), 2) if n else None,
            "orderedQty": k["OrderedQty"] if n else None, "deliveredQty": k["DeliveredQty"] if n else None, "inTransitQty": k["InTransitQty"] if n else None}
}

/// JSON of GET /suppliers[?warehouse=uid]: late rate, on-time rate, avg delay and the fill figures per supplier from the SCO KPI framework.
ClassMethod SuppliersJson(wh As %String) As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    wn = ""
    if wh:
        for r in iris.sql.exec("SELECT name FROM SC_Data.Location WHERE uid=?", wh): wn = r[0]
    sup = {}
    # the raw KPIs never divide by zero: run them first so the supplier list is known for the fallback
    delay = me.KpiBySupplier("SupplierAvgDelayDays", wn, sup)
    q = {k: me.KpiBySupplier("Supplier" + k, wn, sup) for k in ("FillRate", "InTransitRate", "OrderedQty", "DeliveredQty", "InTransitQty")}
    late = me.KpiBySupplier("SupplierLateDeliveryRate", wn, sup)
    ontime = me.KpiBySupplier("SupplierOnTimeRate", wn, sup)
    out = []
    for s in sorted(sup):
        # no delivered shipment in the slice (late rate undefined): the raw delay KPI then reports 0, which is not a measurement
        r = {"supplier": s, "lateRate": late.get(s), "onTimeRate": ontime.get(s), "avgDelayDays": delay.get(s) if s in late else None}
        r.update(me.Fill({k: v.get(s) for k, v in q.items()}))
        out.append(r)
    return json.dumps(out, separators=(",", ":"))
}

/// JSON of GET /warehouses: one summary row per warehouse.
ClassMethod ListJson() As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    W = {}
    for u, n, c, k in iris.sql.exec("SELECT uid,name,city,country FROM SC_Data.Location WHERE type='warehouse' ORDER BY name"):
        W[u] = {"warehouseId": u, "name": n, "city": c, "country": k, "zones": 0, "zonesInAlert": 0, "expired": 0, "critical": 0, "warning": 0}
    alert = {r[0] for r in iris.sql.exec("SELECT impactedObjectId FROM SC_Data.Issue WHERE impactedObjectType='Location' AND status IN ('open','workflow') AND uid %STARTSWITH 'CC-HUM-'")}
    for u, wh in iris.sql.exec("SELECT uid,region FROM SC_Data.Location WHERE maxHumidity IS NOT NULL"):
        if wh in W:
            W[wh]["zones"] += 1
            W[wh]["zonesInAlert"] += u in alert
    for r in iris.cls("CrunchCo.Inventory.Expiry").Query(30):
        if r["warehouseId"] in W: W[r["warehouseId"]][r["status"]] += 1
    # open issues by owning warehouse: zone issue -> zone; expiry issue -> lot -> zone (or the warehouse itself); KPI issue -> shipment destination
    oi = {w: n for w, n in iris.sql.exec(
        "SELECT w, COUNT(*) FROM ("
        "SELECT COALESCE(NULLIF(l.region,''),l.uid) w FROM SC_Data.Issue i JOIN SC_Data.Location l ON l.uid=i.impactedObjectId WHERE i.status IN ('open','workflow') AND i.impactedObjectType='Location'"
        " UNION ALL SELECT COALESCE(NULLIF(l.region,''),l.uid) FROM SC_Data.Issue i JOIN SC_Data.ProductInventory p ON p.uid=i.impactedObjectId JOIN SC_Data.Location l ON l.uid=p.siteLocationId WHERE i.status IN ('open','workflow') AND i.impactedObjectType='ProductInventory'"
        " UNION ALL SELECT s.destinationLocationId FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid=i.impactedObjectId WHERE i.status IN ('open','workflow') AND i.impactedObjectType='SupplyShipment'"
        ") GROUP BY w") if w}
    late, delay = me.Kpi("SupplierLateDeliveryRate"), me.Kpi("SupplierAvgDelayDays")
    q = {k: me.Kpi("Supplier" + k) for k in ("FillRate", "InTransitRate", "OrderedQty", "DeliveredQty", "InTransitQty")}
    out = []
    for u in sorted(W):
        o, n = W[u], W[u]["name"]
        # a warehouse with no delivered shipment (or no line in scope) has no KPI row: report 0
        o["lateRate"], o["avgDelayDays"] = (round(float(k.get(n, 0)), 2) for k in (late, delay))
        o.update({k: round(float(v or 0), 2) for k, v in me.Fill({k: v.get(n, 0) for k, v in q.items()}).items()})
        o["openIssues"] = oi.get(u, 0)
        out.append(o)
    return json.dumps(out, separators=(",", ":"))
}

ClassMethod Suppliers() As %Status
{
    Quit:'..CheckParam(.wh) $$$OK
    Write ..SuppliersJson(wh)
    Quit $$$OK
}

ClassMethod List() As %Status
{
    Write ..ListJson()
    Quit $$$OK
}

}
