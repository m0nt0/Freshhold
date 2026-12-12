/// GET /api/crunchco/v1/shipments/in-transit[?warehouse=uid] (routed from CrunchCo.API.REST): supplier shipments not yet arrived at the data's date, with
/// the last position the data holds (SupplyShipment.latestCoordinate "lat,lon") and the straight-line (haversine) km to the destination. Read only:
/// nothing is written to the tracking objects. Gather() reads SCO tables, Compute() is a pure function of what Gather() returns (the unit tests feed it synthetic data).
/// No speed, no new ETA, no cost: km, mode, dates and ETA are the data's own. A missing coordinate gives null km, never an error.
Class CrunchCo.API.InTransit Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

/// A shipment this close (km, straight line) to its destination is "nearly there".
ClassMethod NearKm() As %Integer
{
    Quit 50
}

/// Straight-line km between two [lat, lon] points (mean Earth radius 6371.0088 km).
ClassMethod Haversine(a, b) [ Language = python ]
{
    from math import radians, sin, cos, asin, sqrt
    p, q = radians(b[0] - a[0]), radians(b[1] - a[1])
    x = sin(p / 2) ** 2 + cos(radians(a[0])) * cos(radians(b[0])) * sin(q / 2) ** 2
    return 2 * 6371.0088 * asin(sqrt(x))
}

/// Raw rows for Compute(): one per shipment not arrived at asOf (one uid, or the ones to a warehouse, or all).
ClassMethod Gather(wh As %String = "", uid As %String = "") [ Language = python ]
{
    import iris
    asof = iris.cls("CrunchCo.Config").AsOf()
    sql = ("SELECT s.uid, s.supplierId, u.name, s.destinationLocationId, d.name, d.latitude, d.longitude, s.originLocationId, o.name, o.city, o.latitude, o.longitude, s.latestCoordinate, s.transportMode,"
           " COALESCE(s.committedTimeOfArrival, s.requestedTimeOfArrival), s.estimatedTimeOfArrival FROM SC_Data.SupplyShipment s LEFT JOIN SC_Data.Supplier u ON u.uid=s.supplierId"
           " LEFT JOIN SC_Data.Location d ON d.uid=s.destinationLocationId LEFT JOIN SC_Data.Location o ON o.uid=s.originLocationId WHERE (s.actualTimeOfArrival IS NULL OR s.actualTimeOfArrival > ?)")
    args = [asof]
    for col, v in (("s.destinationLocationId", wh), ("s.uid", uid)):
        if v: sql, args = sql + " AND %s = ?" % col, args + [v]
    pt = lambda a, b: [float(a), float(b)] if a not in (None, "") and b not in (None, "") else None
    ships = {}
    for u, sid, sup, did, dn, dla, dlo, oid, on, oc, ola, olo, pos, mode, due, eta in iris.sql.exec(sql + " ORDER BY s.uid", *args):
        try: p = [float(x) for x in str(pos).split(",")] if pos else None
        except ValueError: p = None
        ships[u] = {"uid": u, "supplierId": sid or "", "supplier": sup or "Unknown supplier", "warehouseId": did or "", "warehouse": dn or did or "", "dest": pt(dla, dlo),
                    "origin": {"name": on, "city": oc, "point": pt(ola, olo)} if oid else None, "pos": p if p and len(p) == 2 else None, "mode": mode or None,
                    "due": str(due or "")[:19], "eta": str(eta or "")[:19], "items": [], "issueId": None}
    if not ships: return {"asof": asof, "ships": []}
    names = {p: n for p, n in iris.sql.exec("SELECT uid, name FROM SC_Data.Product")}
    # summed here: SQL's GROUP BY would upper-case the shipment uid
    for s, p, q in iris.sql.exec("SELECT s.uid, l.productId, l.quantityShipped FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid=l.supplyShipmentId ORDER BY s.uid, l.uid"):
        if s in ships:
            c = next((c for c in ships[s]["items"] if c["productId"] == p), None)
            if c: c["quantity"] += float(q or 0)
            else: ships[s]["items"].append({"productId": p, "name": names.get(p, p), "quantity": float(q or 0)})
    # the first open issue of a shipment (lowest uid), as the Brief does
    for s, i in iris.sql.exec("SELECT impactedObjectId, uid FROM SC_Data.Issue WHERE impactedObjectType='SupplyShipment' AND status IN ('open','workflow') ORDER BY uid DESC"):
        if s in ships: ships[s]["issueId"] = i
    return {"asof": asof, "ships": list(ships.values())}
}

/// The rows of the API from a Gather() dataset (pure): late first, then km left ascending (no position last), then uid.
ClassMethod Compute(d) [ Language = python ]
{
    import iris
    from datetime import date
    me = iris.cls(__name__)
    day, near = date.fromisoformat(d["asof"][:10]), me.NearKm()
    ll = lambda p: {"latitude": p[0], "longitude": p[1]} if p else None
    out = []
    for s in d["ships"]:
        o = s["origin"]
        left = me.Haversine(s["pos"], s["dest"]) if s["pos"] and s["dest"] else None
        total = me.Haversine(o["point"], s["dest"]) if o and o["point"] and s["dest"] else None
        late = bool(s["due"]) and s["due"] < d["asof"]
        out.append({"uid": s["uid"], "supplier": s["supplier"], "warehouseId": s["warehouseId"], "warehouse": s["warehouse"],
                    "origin": {"name": o["name"], "city": o["city"], **(ll(o["point"]) or {})} if o else None, "destination": ll(s["dest"]), "latestCoordinate": ll(s["pos"]),
                    "kmLeft": round(left, 1) if left is not None else None, "kmTotal": round(total, 1) if total is not None else None,
                    "transportMode": (s["mode"] or "").capitalize() or None, "promised": s["due"][:10] or None, "late": late,
                    "daysLate": max(0, (day - date.fromisoformat(s["due"][:10])).days) if late else 0, "eta": s["eta"][:10] or None,
                    "components": s["items"], "issueId": s["issueId"], "nearlyThere": left is not None and left < near})
    return sorted(out, key=lambda r: (not r["late"], r["kmLeft"] is None, r["kmLeft"] or 0, r["uid"]))
}

/// Compute() on a JSON dataset (for the unit tests).
ClassMethod ComputeJson(data As %String) As %String [ Language = python ]
{
    import iris, json
    return json.dumps(iris.cls(__name__).Compute(json.loads(data)), separators=(",", ":"))
}

ClassMethod Json(wh As %String = "") As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    return json.dumps(me.Compute(me.Gather(wh)), separators=(",", ":"))
}

ClassMethod List() As %Status
{
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ..Json(wh)
    Quit $$$OK
}

}
