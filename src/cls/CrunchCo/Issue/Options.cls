/// Action options for one SCO issue (what SCO's Issue Analysis shows as action scenarios). Every number comes from the data:
///  - unit cost = weighted average Value/Quantity of the purchase order lines of the product (of the supplier where it matters); a missing Value
///    (the demo dataset has none) gives costImpact 0 and the text says "value not in the data". Nothing is invented: no expedite fee, no markdown, no disposal cost.
///  - moving stock inside the warehouse costs 0, it only counts as urgency.
///  - expected consumption = demand plan x bill of materials (single level, non-alternate rows), minus the lots of the product that expire earlier (first expired, first out).
///  - supplier delay / lead time = history of delivered shipments (actual vs committed arrival, actual arrival vs order date), median.
/// Gather() reads SCO tables, Compute() is a pure function of what Gather() returns (the unit tests feed it synthetic datasets).
/// Units of timeImpact: humidity = hours until the spell starts, expiry = days left, inbound shipment = days.
Class CrunchCo.Issue.Options
{

/// JSON {cause, impact, recommendation, urgency, options:[{number, name, description, costImpact, timeImpact, feasibility, recommended}]} for an issue uid.
/// {"options":[]} when the issue type has no options.
ClassMethod Build(issueUid As %String) As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    none = {"cause": "", "impact": "", "recommendation": "", "urgency": 1, "options": []}
    try: d = me.Gather(issueUid)
    except IndexError:  # the issue is there but its lot, shipment or location is not (a reload removed it): no options
        none["cause"] = "The data behind this issue (lot, shipment or location) is no longer present."
        d = None
    return json.dumps(me.Compute(d) if d else none, separators=(",", ":"))
}

/// Compute() on a JSON dataset (for the unit tests).
ClassMethod ComputeJson(data As %String) As %String [ Language = python ]
{
    import iris, json
    return json.dumps(iris.cls(__name__).Compute(json.loads(data)), separators=(",", ":"))
}

/// Median of a list of numbers, None when empty.
ClassMethod Median(v) [ Language = python ]
{
    v = sorted(v)
    return None if not v else (v[len(v) // 2] if len(v) % 2 else (v[len(v) // 2 - 1] + v[len(v) // 2]) / 2.0)
}

/// Unit costs {product: weighted Value/Quantity} over the PO lines that carry a Value; supplier restricts to that supplier's orders.
ClassMethod UnitCosts(supplier = "") [ Language = python ]
{
    import iris
    sql = "SELECT l.productId, SUM(l.value), SUM(l.quantity) FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder o ON o.uid=l.purchaseOrderId WHERE l.value IS NOT NULL AND l.quantity > 0"
    if supplier: return {p: float(v) / float(q) for p, v, q in iris.sql.exec(sql + " AND o.supplierId=? GROUP BY l.productId", supplier)}
    return {p: float(v) / float(q) for p, v, q in iris.sql.exec(sql + " GROUP BY l.productId")}
}

/// Everything Compute() needs for the issue, or None when the issue has no options.
ClassMethod Gather(uid) [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    row = list(iris.sql.exec("SELECT impactedObjectType, impactedObjectId FROM SC_Data.Issue WHERE uid=?", uid))
    if not row: return None
    typ, obj = row[0]
    cur = next((r[0] for r in iris.sql.exec("SELECT TOP 1 valueCurrency FROM SC_Data.PurchaseOrderLine WHERE valueCurrency IS NOT NULL")), "") or ""
    if typ == "Location": return me.GatherHumidity(uid, obj, cur)
    if typ == "ProductInventory": return me.GatherExpiry(obj, cur)
    if typ == "SupplyShipment": return me.GatherShipment(obj, cur)
    return None
}

ClassMethod GatherHumidity(uid, loc, cur) [ Language = python ]
{
    import iris, json
    from datetime import datetime
    S = iris.cls("CrunchCo.Alert.HumidityService")
    name, mx, typ, region = list(iris.sql.exec("SELECT name, maxHumidity, type, region FROM SC_Data.Location WHERE uid=?", loc))[0]
    asof = datetime.strptime(iris.cls("CrunchCo.Config").AsOf(), "%Y-%m-%d %H:%M:%S")
    peak, hours, limit = None, 0.0, float(mx) if mx not in (None, "") else None
    fc = json.loads(iris.cls("CrunchCo.Humidity.Weather").Forecast(loc, 72) or "null") if str(typ).lower() == "warehouse" else None
    if fc and fc.get("points"):  # forecast issue: hours until the spell starts
        lim = fc["thresholds"]["warning"]
        peak, limit = fc["peak"], lim
        if fc["spell"]: hours = max(0.0, (datetime.strptime(fc["spell"]["start"][:19], "%Y-%m-%dT%H:%M:%S") - asof).total_seconds() / 3600.0)
    else:  # sensor issue: the readings are above the limit now
        v = [float(r[0]) for r in iris.sql.exec("SELECT TOP 3 relativeHumidity FROM CrunchCo_Data.HumidityReading WHERE location=? AND source='sensor' ORDER BY ts DESC, ID DESC", loc)]
        peak = max(v) if v else None
    ids = {n: u for u, n in iris.sql.exec("SELECT uid, name FROM SC_Data.Product")}
    cost = iris.cls(__name__).UnitCosts()
    return {"kind": "humidity", "where": name, "peak": peak, "limit": limit, "hours": hours, "currency": cur,
            "items": [[n, q, cost.get(ids.get(n))] for n, q in S.AtRiskItems(loc, 1)]}
}

ClassMethod GatherExpiry(lot, cur) [ Language = python ]
{
    import iris
    from datetime import datetime, timedelta
    cfg = iris.cls("CrunchCo.Config")
    asof = datetime.strptime(cfg.AsOf(), "%Y-%m-%d %H:%M:%S")
    pid, qty, exp, site, pname, region, typ = list(iris.sql.exec("SELECT i.productId, i.quantity, i.expirationDate, i.siteLocationId, p.name, l.region, l.type FROM SC_Data.ProductInventory i"
        " LEFT JOIN SC_Data.Product p ON p.uid=i.productId LEFT JOIN SC_Data.Location l ON l.uid=i.siteLocationId WHERE i.uid=?", lot))[0]
    wh = region or site
    exp = datetime.strptime(str(exp)[:19], "%Y-%m-%d %H:%M:%S")
    secs = (exp - asof).total_seconds()
    left = int(secs // 86400)
    minDays = cfg.ShipDays()
    # demand of the product (as component through the BOM, or itself) from asOf until the lot must leave: expiry - minDays
    end = exp - timedelta(days=minDays)
    use = 0.0
    if end > asof:
        k = {pid: 1.0}
        for p, q in iris.sql.exec("SELECT productId, quantity FROM SC_Data.BOM WHERE itemId=? AND COALESCE(isAlternate,0)=0", pid): k[p] = k.get(p, 0) + float(q)
        for p, st, tf, dd, q in iris.sql.exec("SELECT productId, startDate, timeFrameDays, DailyDemand, quantity FROM SC_Data.DemandPlan WHERE locationId=?", wh):
            if p not in k or not st or not tf: continue
            a = datetime.strptime(str(st)[:19], "%Y-%m-%d %H:%M:%S")
            days = (min(a + timedelta(days=int(tf)), end) - max(a, asof)).total_seconds() / 86400.0
            if days > 0: use += k[p] * (float(dd) if dd is not None else float(q) / float(tf)) * days
    # lots of the same product in the same warehouse that expire earlier are used first
    ahead = sum(float(r[0]) for r in iris.sql.exec("SELECT i.quantity FROM SC_Data.ProductInventory i JOIN SC_Data.Location l ON l.uid=i.siteLocationId WHERE i.productId=? AND i.uid<>? AND i.quantity>0"
        " AND i.expirationDate > ? AND i.expirationDate < ? AND (l.region=? OR l.uid=?)", pid, lot, str(asof), str(exp), wh, wh))
    return {"kind": "expiry", "product": pname or pid, "qty": float(qty), "left": left, "expired": secs < 0, "where": list(iris.sql.exec("SELECT name FROM SC_Data.Location WHERE uid=?", site))[0][0],
            "minDays": minDays, "use": use, "ahead": ahead, "unitCost": iris.cls(__name__).UnitCosts().get(pid), "currency": cur}
}

ClassMethod GatherShipment(ship, cur) [ Language = python ]
{
    import iris
    from datetime import datetime
    me = iris.cls(__name__)
    B = iris.cls("CrunchCo.Brief")
    asof = iris.cls("CrunchCo.Config").AsOf()
    day = datetime.strptime(asof[:10], "%Y-%m-%d").date()
    sid, due, eta = list(iris.sql.exec("SELECT supplierId, COALESCE(committedTimeOfArrival, requestedTimeOfArrival), estimatedTimeOfArrival FROM SC_Data.SupplyShipment WHERE uid=?", ship))[0]
    items = {p: float(q) for p, q in iris.sql.exec("SELECT productId, SUM(quantityShipped) FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId=? GROUP BY productId", ship)}
    sname = list(iris.sql.exec("SELECT name FROM SC_Data.Supplier WHERE uid=?", sid))[0][0] if sid else "Unknown supplier"
    pn = {u: n for u, n in iris.sql.exec("SELECT uid, name FROM SC_Data.Product")}
    late = max(0, (day - datetime.strptime(str(due)[:10], "%Y-%m-%d").date()).days) if due and str(due) < asof else 0
    # late store orders that wait for stock, and what each is short of (the brief's allocation)
    g = B.Gather("")
    stock = {}
    for l in g["lots"]:
        if (datetime.strptime(l["exp"], "%Y-%m-%d").date() - day).days >= g["minDays"]: stock[l["productId"]] = stock.get(l["productId"], 0) + l["qty"]
    res = B.Allocate(g["orders"], g["bom"], stock)
    val = {o["uid"]: o["value"] for o in g["orders"]}
    blocked = [w for w in res["waiting"] if any(p in items for p in w["short"])]
    shortQ = {}
    for w in blocked:
        for p, q in w["short"].items():
            if p in items: shortQ[p] = shortQ.get(p, 0) + q
    main = max(shortQ, key=lambda p: (shortQ[p], p)) if shortQ else max(items, key=lambda p: (items[p], p))
    # history of delivered shipments: this supplier's delay, and who else has delivered the main component
    dd = lambda a, c: (datetime.strptime(str(a)[:19], "%Y-%m-%d %H:%M:%S") - datetime.strptime(str(c)[:19], "%Y-%m-%d %H:%M:%S")).total_seconds() / 86400.0
    delays = [dd(r[1], r[2]) for r in iris.sql.exec("SELECT s.uid, s.actualTimeOfArrival, COALESCE(s.committedTimeOfArrival, s.requestedTimeOfArrival) FROM SC_Data.SupplyShipment s WHERE s.supplierId=? AND s.actualTimeOfArrival <= ?", sid, asof) if r[2]]
    cand = {}
    for sup, a, c, placed, u in iris.sql.exec("SELECT DISTINCT s.supplierId, s.actualTimeOfArrival, COALESCE(s.committedTimeOfArrival, s.requestedTimeOfArrival), o.orderPlacedDate, s.uid FROM SC_Data.SupplyShipment s"
            " JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId=s.uid LEFT JOIN SC_Data.PurchaseOrder o ON o.uid=s.purchaseOrder WHERE l.productId=? AND s.supplierId<>? AND s.supplierId IS NOT NULL AND s.actualTimeOfArrival <= ?",
            main, sid or "", asof):
        x = cand.setdefault(sup, {"n": 0, "ok": 0, "delay": [], "lead": []})
        x["n"] += 1
        if c:
            x["delay"].append(dd(a, c))
            x["ok"] += dd(a, c) <= 0
        if placed: x["lead"].append(dd(a, placed))
    best = max(cand, key=lambda s: (cand[s]["ok"] / cand[s]["n"], -(me.Median(cand[s]["delay"]) or 0), s)) if cand else None
    alt = None
    if best:
        x = cand[best]
        alt = {"supplier": list(iris.sql.exec("SELECT name FROM SC_Data.Supplier WHERE uid=?", best))[0][0], "onTimePct": round(100.0 * x["ok"] / x["n"]), "shipments": x["n"],
               "leadDays": me.Median(x["lead"]), "unitCost": me.UnitCosts(best).get(main)}
    return {"kind": "shipment", "supplier": sname, "late": late, "due": str(due or "")[:10], "main": pn.get(main, main), "qty": items[main], "currency": cur,
            "orders": len(blocked), "orderValue": round(sum(val[w["uid"]] for w in blocked), 2), "delayDays": me.Median(delays), "etaDays": dd(eta, due) if eta and due else 0, "alt": alt}
}

/// The options (pure). Text in English, short, with the number it rests on.
ClassMethod Compute(d) [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    N = lambda x: format(int(round(x)), ",")
    cur = (" " + d["currency"]) if d.get("currency") else ""
    money = lambda x: N(x) + cur
    opt = lambda n, name, desc, cost, t, f, rec: {"number": n, "name": name[:64], "description": desc[:512], "costImpact": round(cost, 2), "timeImpact": round(t, 1), "feasibility": f, "recommended": 1 if rec else 0}
    k = d["kind"]
    if k == "humidity":
        soon = d["hours"] <= 24
        known = [(n, q, c) for n, q, c in d["items"] if c is not None]
        risk = sum(q * c for n, q, c in known)
        names = ", ".join(n for n, q, c in d["items"][:3])
        when = ("the spell starts in about %d h" % round(d["hours"])) if d["hours"] > 0 else "the humidity is above the limit now"
        lim = ("%g%% limit" % d["limit"]) if d.get("limit") is not None else "limit"
        o1 = opt(1, "Move the sensitive lots away from the dock",
                 "Move the humidity-sensitive lots (%s) away from the dock before the peak. Moving stock inside the warehouse costs nothing in the data; %s." % (names or "none in stock", when), 0, d["hours"], 5 if d["hours"] >= 2 else 4, True)
        o2 = opt(2, "Do nothing",
                 ("Leave the lots where they are. At risk: %s of sensitive stock at its purchase cost%s." % (money(risk), "" if len(known) == len(d["items"]) else "; some products have no cost in the data and count 0")) if known
                 else "Leave the lots where they are. Value at risk: value not in the data, counted as 0.", risk, d["hours"], 5, False)
        return {"cause": ("Humidity %s%% against the %s at %s." % (("%g" % d["peak"]) if d.get("peak") is not None else "above the limit", lim, d["where"]))[:512],
                "impact": ("%d humidity-sensitive product%s in stock there%s." % (len(d["items"]), "" if len(d["items"]) == 1 else "s", (", worth %s at purchase cost" % money(risk)) if known else "; value not in the data"))[:512],
                "recommendation": "Move the sensitive lots away from the dock" + (" now" if soon else " before the peak"), "urgency": 4 if soon else 3, "options": [o1, o2]}
    if k == "expiry":
        free = d["use"] - d["ahead"]
        can = not d["expired"] and d["left"] > d["minDays"] and free >= d["qty"]
        c = d.get("unitCost")
        value = d["qty"] * c if c is not None else None
        v = money(value) if value is not None else "value not in the data"
        left = max(d["left"], 0)
        why = ("expired already" if d["expired"] else "only %d days left and %d are needed to ship" % (d["left"], d["minDays"]) if d["left"] <= d["minDays"]
               else "the demand plan uses %s of the %s units before day %d, other lots go first" % (N(max(free, 0)), N(d["qty"]), d["left"] - d["minDays"]))
        o1 = opt(1, "Use it first in the baskets",
                 ("Pack this lot first (first expired, first out): the demand plan and bill of materials use %s units before it can no longer ship. Saves %s." % (N(free), v)) if can
                 else "Not feasible: " + why + ".", 0, left, 5 if can else 1, can)
        o2 = opt(2, "Withdraw the lot", "Take it out of stock. Value lost: %s (purchase cost, no disposal cost in the data)." % v, value or 0, left, 5, not can)
        return {"cause": ("%s, %s units at %s, %s." % (d["product"], N(d["qty"]), d["where"], "expired" if d["expired"] else "expires in %d days" % d["left"]))[:512],
                "impact": ("Stock value %s." % v)[:512],
                "recommendation": ("Use it first in the baskets" if can else "Withdraw the lot")[:128], "urgency": 4 if d["expired"] or d["left"] <= 3 else 3 if d["left"] <= 7 else 2, "options": [o1, o2]}
    if k == "shipment":
        a, orders = d.get("alt"), d["orders"]
        wait = max(d["delayDays"] or 0, d["late"], d.get("etaDays") or 0)
        o1 = opt(1, "Wait for the shipment",
                 "Keep the order with %s%s. Expected delay %s days (the longest of its median historical delay, the days already late and the ETA past the committed date). %s" % (d["supplier"], (", due %s" % d["due"]) if d["due"] else "", N(wait),
                    ("%d store order%s wait for it, worth %s." % (orders, "" if orders == 1 else "s", money(d["orderValue"]))) if orders else "No store order waits for it yet."), d["orderValue"], wait, 4, False)
        if a:
            cost = d["qty"] * a["unitCost"] if a["unitCost"] is not None else 0
            lead = a["leadDays"] if a["leadDays"] is not None else 0
            o2 = opt(2, "Reorder from %s" % a["supplier"],
                     "Order %s %s from %s, the most punctual supplier that already delivered it (%d%% on time in %d shipments). Cost %s; its median lead time is %s days%s." % (
                        N(d["qty"]), d["main"], a["supplier"], a["onTimePct"], a["shipments"], money(cost) if a["unitCost"] is not None else "value not in the data (counted as 0)",
                        N(lead) if a["leadDays"] is not None else "not in the data", "" if a["leadDays"] is not None else ", counted as 0"), cost, lead, 3, False)
        else:
            o2 = opt(2, "Reorder from another supplier", "No other supplier has delivered %s in the data: no alternative to cost." % d["main"], 0, 0, 1, False)
        rec = 2 if a and a["leadDays"] is not None and orders and a["leadDays"] < wait else 1
        (o1 if rec == 1 else o2)["recommended"] = 1
        return {"cause": ("Shipment from %s %s." % (d["supplier"], ("is %d days past its committed date" % d["late"]) if d["late"] else "is at risk of arriving after its committed date"))[:512],
                "impact": (("%d store order%s wait for it, worth %s." % (orders, "" if orders == 1 else "s", money(d["orderValue"]))) if orders else "No store order waits for it yet.")[:512],
                "recommendation": ("Wait for the shipment" if rec == 1 else "Reorder from " + a["supplier"])[:128], "urgency": 4 if orders and d["late"] else 3 if orders else 2, "options": [o1, o2]}
    return {"cause": "", "impact": "", "recommendation": "", "urgency": 1, "options": []}
}

}
