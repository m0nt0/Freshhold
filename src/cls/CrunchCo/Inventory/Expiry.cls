/// Shared FEFO query + status rules (used by the REST API, the warehouse summary and ExpiryAlert).
/// "Today" is CrunchCo.Config.AsOf(), so the pinned official snapshot gives the same numbers on any real day.
Class CrunchCo.Inventory.Expiry
{

/// Rows (list of dicts) of lots with quantity>0 expiring within <var>days</var>, FEFO order. Parameters are bound, never concatenated.
ClassMethod Query(days, location = "", product = "", limit = 0, warehouse = "") [ Language = python ]
{
    import iris
    asof = iris.cls("CrunchCo.Config").AsOf()
    limit = int(limit or 0)
    sql = ("SELECT" + (" TOP %d" % limit if limit > 0 else "") + " i.uid, i.productId, p.name, i.siteLocationId, l.name, i.lotNumber, i.quantity, i.expirationDate,"
        " DATEDIFF('second', ?, i.expirationDate), l.region, w.name, l.type"
        " FROM SC_Data.ProductInventory i LEFT JOIN SC_Data.Product p ON p.uid = i.productId LEFT JOIN SC_Data.Location l ON l.uid = i.siteLocationId LEFT JOIN SC_Data.Location w ON w.uid = l.region"
        " WHERE i.quantity > 0 AND i.expirationDate < DATEADD('day', ?, ?)")
    # window = daysToExpiry <= days (days are floored), same rule as the status below: a lot 7.5 days out is "critical" and in the 7-day window
    args = [asof, int(days) + 1, asof]
    for cond, v in (("i.siteLocationId = ?", location), ("(l.region = ? OR l.uid = ?)", warehouse), ("i.productId = ?", product)):
        if v:
            sql += " AND " + cond
            args += [v] * cond.count("?")
    sql += " ORDER BY i.expirationDate, i.lotNumber"
    out = []
    for r in iris.sql.exec(sql, *args):
        secs = int(r[8])
        d = secs // 86400  # floor, also for lots already expired
        q = float(r[6])
        # a lot sits in a zone (region = its warehouse) or, in the official dataset, directly in the warehouse
        wid, wname = (r[9], r[10]) if r[9] else (r[3], r[4]) if str(r[11]).lower() == "warehouse" else ("", "")
        out.append({"uid": r[0], "productId": r[1], "productName": r[2], "locationId": r[3], "locationName": r[4], "lotNumber": r[5],
            "quantity": int(q) if q == int(q) else q, "expirationDate": str(r[7]).split(".")[0].replace(" ", "T") + "Z",
            "daysToExpiry": d, "status": "expired" if secs < 0 else "critical" if d <= 7 else "warning", "warehouseId": wid, "warehouseName": wname})
    return out
}

/// JSON of GET /inventory/next-expiring (the SCO ProductInventory uid is exposed as inventoryId, the impactedObjectId of expiry issues).
ClassMethod NextExpiringJson(days, limit, location, product, warehouse) As %String [ Language = python ]
{
    import iris, json
    rows = iris.cls(__name__).Query(days, location, product, limit, warehouse)
    for r in rows: r["inventoryId"] = r.pop("uid")
    return json.dumps(rows, separators=(",", ":"))
}

/// JSON of GET /lots/next: the in-stock lot of an item that expires next and can still ship, i.e. whose expiration day is
/// on or after asOf + minDays (day granularity: a lot expiring exactly on that day ships). Lots passed over are listed with the reason.
/// With quantity, also a FEFO pick plan over the eligible lots. Errors come back as {"error","status"}; the route maps status to HTTP.
ClassMethod NextLotJson(item, asOf, minDays, warehouse, quantity) As %String [ Language = python ]
{
    import iris, json
    from datetime import date, timedelta
    def err(code, msg): return json.dumps({"error": msg, "status": code})
    num = lambda x: int(x) if x == int(x) else x
    if not item: return err(400, "item is required")
    try: day = date.fromisoformat(asOf or iris.cls("CrunchCo.Config").AsOf()[:10])
    except ValueError: return err(400, "asOf must be a date YYYY-MM-DD")
    need = 0
    if quantity:
        try: need = float(quantity)
        except ValueError: need = 0
        if not (0 < need < 1e12): return err(400, "quantity must be a number greater than 0")
    minDays = int(minDays)
    prods = list(iris.sql.exec("SELECT uid, name FROM SC_Data.Product WHERE uid = ?", item))
    if not prods: prods = list(iris.sql.exec("SELECT uid, name FROM SC_Data.Product WHERE UPPER(name) = UPPER(?)", item))
    if not prods: return err(404, "unknown item")
    if len(prods) > 1: return err(400, "item name is ambiguous, use the product id")
    pid, pname = prods[0][0], prods[0][1]
    try: cutoff = day + timedelta(days=minDays)
    except OverflowError: return err(400, "asOf is out of range")
    sql = ("SELECT i.uid, i.lotNumber, i.siteLocationId, l.name, l.region, l.type, i.quantity, i.expirationDate"
        " FROM SC_Data.ProductInventory i LEFT JOIN SC_Data.Location l ON l.uid = i.siteLocationId WHERE i.productId = ? AND i.quantity > 0")
    args = [pid]
    if warehouse:
        sql += " AND (l.region = ? OR l.uid = ?)"
        args += [warehouse, warehouse]
    lots = []
    for u, lot, loc, ln, reg, typ, q, exp in iris.sql.exec(sql, *args):
        d = date.fromisoformat(str(exp)[:10]) if exp else None
        lots.append({"inventoryId": u, "lotNumber": lot or "", "locationId": loc, "locationName": ln,
            "warehouseId": reg or (loc if str(typ).lower() == "warehouse" else ""), "quantity": num(float(q)),
            "expirationDate": str(exp).split(".")[0].replace(" ", "T") + "Z" if exp else None, "daysLeft": (d - day).days if d else None, "_d": d})
    # earliest expiration first, then the bigger lot, then uid; lots without a date sort last (they are never eligible)
    lots.sort(key=lambda r: (r["_d"] is None, r["_d"] or date.max, -r["quantity"], r["inventoryId"]))
    ok, skipped = [], []
    for r in lots:
        d = r.pop("_d")
        if d is not None and d >= cutoff: ok.append(r)
        else:
            why = "no expiration date" if d is None else "expired" if d < day else "expires within %d days" % minDays
            skipped.append({"inventoryId": r["inventoryId"], "quantity": r["quantity"], "expirationDate": r["expirationDate"], "daysLeft": r["daysLeft"], "reason": why})
    out = {"item": pid, "itemName": pname, "asOf": day.isoformat(), "minDays": minDays, "cutoff": cutoff.isoformat(),
        "warehouse": warehouse or None, "lot": ok[0] if ok else None, "skipped": skipped}
    if need:
        left, take = need, []
        for r in ok:
            if left <= 0: break
            t = min(left, r["quantity"])
            take.append({"inventoryId": r["inventoryId"], "lotNumber": r["lotNumber"], "locationId": r["locationId"], "quantity": num(t),
                "expirationDate": r["expirationDate"], "daysLeft": r["daysLeft"]})
            left -= t
        out["pickPlan"] = {"quantity": num(need), "lots": take, "shortfall": num(round(left, 6)) if left > 0 else 0}
    return json.dumps(out, separators=(",", ":"))
}

/// JSON of GET /inventory/expiry-summary: counts per status, total and per location.
ClassMethod SummaryJson(warehouse) As %String [ Language = python ]
{
    import iris, json
    tot = {"expired": 0, "critical": 0, "warning": 0}
    loc = {}
    for r in iris.cls(__name__).Query(30, "", "", 0, warehouse):
        tot[r["status"]] += 1
        l = loc.setdefault(r["locationId"], {"locationId": r["locationId"], "locationName": r["locationName"], "expired": 0, "critical": 0, "warning": 0})
        l[r["status"]] += 1
    tot["byLocation"] = [loc[k] for k in sorted(loc)]
    return json.dumps(tot, separators=(",", ":"))
}

}
