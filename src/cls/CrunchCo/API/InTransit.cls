/// GET /api/crunchco/v1/shipments/in-transit[?warehouse=uid] (routed from CrunchCo.API.REST): supplier shipments not yet arrived at the data's date, with
/// the last position SCO holds (SupplyShipment.latestCoordinate "lat,lon") and the straight-line (haversine) km to the destination. Gather() reads SCO tables, Compute() is a pure function of what
/// Gather() returns (the unit tests feed it synthetic data). This endpoint only reads.
/// Official dataset: no speed, no new ETA, nothing is written to SCO's tracking objects: km, mode, dates and ETA are the data's own, and "tracking" is null.
/// Freshhold dataset: the simulated provider "Freshhold Simulator" (CrunchCo.Tracking.Simulator) writes the position, the updated ETA and the milestones into SCO's tracking objects, and "tracking"
/// says so. The ETA of a row is the updated one (SupplyShipment.updatedEta) when there is one, else the estimate; an arrival at the dock is "tracking.atDock", the shipment is not received.
/// POST /shipments/:uid/simulate saves a delay or an arrival as a CrunchCo.Data.TrackingEvent, which the production sends on. A missing coordinate gives null km, never an error.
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
           " COALESCE(s.committedTimeOfArrival, s.requestedTimeOfArrival), COALESCE(s.updatedEta, s.estimatedTimeOfArrival), s.trackingServiceProvider FROM SC_Data.SupplyShipment s LEFT JOIN SC_Data.Supplier u ON u.uid=s.supplierId"
           " LEFT JOIN SC_Data.Location d ON d.uid=s.destinationLocationId LEFT JOIN SC_Data.Location o ON o.uid=s.originLocationId WHERE (s.actualTimeOfArrival IS NULL OR s.actualTimeOfArrival > ?)")
    args = [asof]
    for col, v in (("s.destinationLocationId", wh), ("s.uid", uid)):
        if v: sql, args = sql + " AND %s = ?" % col, args + [v]
    pt = lambda a, b: [float(a), float(b)] if a not in (None, "") and b not in (None, "") else None
    ships = {}
    for u, sid, sup, did, dn, dla, dlo, oid, on, oc, ola, olo, pos, mode, due, eta, prov in iris.sql.exec(sql + " ORDER BY s.uid", *args):
        try: p = [float(x) for x in str(pos).split(",")] if pos else None
        except ValueError: p = None
        ships[u] = {"uid": u, "supplierId": sid or "", "supplier": sup or "Unknown supplier", "warehouseId": did or "", "warehouse": dn or did or "", "dest": pt(dla, dlo),
                    "origin": {"name": on, "city": oc, "point": pt(ola, olo)} if oid else None, "pos": p if p and len(p) == 2 else None, "mode": mode or None,
                    "due": str(due or "")[:19], "eta": str(eta or "")[:19], "items": [], "issueId": None, "provider": prov or None, "tracking": None}
    if not ships: return {"asof": asof, "ships": []}
    ms = {}
    for u, c, m, at in iris.sql.exec("SELECT shipmentId, statusCode, milestone, estimatedTime FROM SC_Data.ShipmentMilestone WHERE shipmentType='SupplyShipment' ORDER BY estimatedTime, ID"):
        if u in ships: ms.setdefault(u, []).append({"code": c, "text": m, "at": str(at)[:19].replace(" ", "T") + "Z"})
    for u, st, last, eta, msg in iris.sql.exec("SELECT shipmentId, trackingServiceStatus, trackingServiceLastUpdatedTimeUTC, etaDateTimeUTC, trackingServiceShipmentMessage FROM SC_Data.ShipmentTracking WHERE shipmentType='SupplyShipment'"):
        if u in ships: ships[u]["tracking"] = {"status": st, "updated": str(last or "")[:19], "eta": str(eta or "")[:19], "message": msg or "", "milestones": ms.get(u, [])}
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

/// "Freshhold Simulator" is the only provider this app calls simulated.
ClassMethod Provider() As %String
{
    Quit ##class(CrunchCo.Tracking.Simulator).Provider()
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
                    "components": s["items"], "issueId": s["issueId"], "nearlyThere": left is not None and left < near, "tracking": me.Tracking(s)})
    return sorted(out, key=lambda r: (not r["late"], r["kmLeft"] is None, r["kmLeft"] or 0, r["uid"]))
}

/// The "tracking" object of a row: null when SCO holds no tracking row for the shipment. atDock = the provider closed the tracking (arrival at the dock); times are UTC ISO.
ClassMethod Tracking(s) [ Language = python ]
{
    import iris
    t = s.get("tracking")
    if not t: return None
    iso = lambda v: v.replace(" ", "T") + "Z" if v else None
    return {"provider": s.get("provider"), "simulated": s.get("provider") == iris.cls(__name__).Provider(), "status": t["status"], "updated": iso(t["updated"]), "eta": iso(t["eta"]),
            "atDock": t["status"] == "Closed", "message": t.get("message") or "", "milestones": t["milestones"]}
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

/// POST /shipments/:uid/simulate, body {"event": "delay"} (12 hours) or {"event": "arrive"}: 202 when the event is saved (the production sends it within about 10 seconds). 400 invalid body or event,
/// 404 unknown shipment or the official dataset, 409 already at the dock, an event waiting, or 3 delays already, 503 while the data reloads.
ClassMethod Simulate(uid As %String) As %Status
{
    Set event = ""
    Try { Set body = ##class(%DynamicAbstractObject).%FromJSON(%request.Content), event = body.event } Catch { Set event = "" }
    If $isobject(event) Set event = ""
    Set res = {}.%FromJSON(##class(CrunchCo.Tracking.Simulator).Request(uid, event))
    Set %response.Status = $case(res.status, 202:"202 Accepted", 400:"400 Bad Request", 404:"404 Not Found", 409:"409 Conflict", 503:"503 Service Unavailable", :"502 Bad Gateway")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

/// POST /tracking/speed, body {"speed": 100}: how many times faster than real time the simulated shipments move (Simulator.Speeds), for everybody, for 30 minutes (10 at 500x).
/// 400 another value, 404 the official dataset, 503 while the data reloads.
ClassMethod Speed() As %Status
{
    Set speed = ""
    Try { Set body = ##class(%DynamicAbstractObject).%FromJSON(%request.Content), speed = body.speed } Catch { Set speed = "" }
    If $isobject(speed) Set speed = ""
    Set res = {}.%FromJSON(##class(CrunchCo.Tracking.Simulator).SetSpeed(speed))
    Set %response.Status = $case(res.status, 200:"200 OK", 400:"400 Bad Request", 404:"404 Not Found", 503:"503 Service Unavailable", :"502 Bad Gateway")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

}
