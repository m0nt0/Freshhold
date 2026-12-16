/// The simulated tracking provider "Freshhold Simulator" (Freshhold dataset only). It stands where Track & Trace and a real provider such as MacroPoint would stand: it moves the supplier
/// shipments it follows and writes what SCO's tracking objects hold, through the SCO Data API only (Loader.Call), never SQL, never SCO's classes.
///
/// State() is a pure function of (base, events, now): the same input always gives the same position, ETA and milestones, so a restart or a double round does no harm. The shipment moves in a STRAIGHT
/// LINE from its position at the load (t0) to the warehouse at the km/h of its mode (Cruise). The ETA of the data leaves more time than that takes, so halfway it stands still for the rest ("Customs clearance"),
/// then drives the second half and reaches the warehouse exactly at its ETA; a delay stops it for its hours and moves the ETA by as much (delays queue). Without an ETA in the data,
/// ETA = t0 + km left / the km per day of its mode, stops included (Speed). It is a model, not a road, and nobody receives the goods here: arriving means "at the dock",
/// actualTimeOfArrival, status and stock stay as they are. Our own state is CrunchCo.Data.TrackedShipment and CrunchCo.Data.TrackingEvent.
/// Every SCO object this writes has a uid starting with CC-TRK- (Clear() removes them).
Class CrunchCo.Tracking.Simulator
{

ClassMethod Provider() As %String
{
    Quit "Freshhold Simulator"
}

/// Seconds between two sends for one shipment at 1x; faster than that, every round of the service (10 s) sends.
ClassMethod Interval() As %Integer
{
    Quit 300
}

/// Delays one shipment can take from the page (the demo must not push a shipment away for ever).
ClassMethod MaxDelays() As %Integer
{
    Quit 3
}

/// Km per day of each mode with its stops, for the ETA of a shipment that has none (simulation parameters, not data); no mode counts as TRUCK. generate.py uses the same table.
ClassMethod Speed(mode As %String) As %Integer [ Language = python ]
{
    return {"TRUCK": 600, "RAIL": 700, "SEA": 800, "AIR": 5000}.get((mode or "").upper(), 600)
}

/// Km/h of each mode while it moves (simulation parameters, not data); no mode counts as TRUCK.
ClassMethod Cruise(mode As %String) As %Integer [ Language = python ]
{
    return {"TRUCK": 60, "RAIL": 70, "SEA": 35, "AIR": 800}.get((mode or "").upper(), 60)
}

/// base {pos [lat, lon], dest [lat, lon], eta, t0, departed, due, mode}, events [{kind, hours, reason, at}], now: UTC "YYYY-MM-DD HH:MM:SS".
/// Returns {pos, eta, status (enroute, stopped, delayed, atDock), until (end of the halfway stop), atDock, since, delayHours, kmLeft, milestones [{code, text, at}]}. An event before t0 is history: a milestone, nothing moves,
/// because the position and ETA of the data already include it. Events after now have not happened.
ClassMethod State(base, events, now) [ Language = python ]
{
    import iris
    from datetime import datetime, timedelta
    me = iris.cls(__name__)
    P = lambda s: datetime.strptime(str(s)[:19].replace("T", " "), "%Y-%m-%d %H:%M:%S")
    F = lambda d: d.strftime("%Y-%m-%d %H:%M:%S") if d else None
    hrs = lambda h: timedelta(hours=h)
    now, t0 = P(now), P(base["t0"])
    pos, dest = base.get("pos") or None, base.get("dest") or None
    km = lambda a, b: iris.cls("CrunchCo.API.InTransit").Haversine(a, b) if a and b else None
    eta0 = P(base["eta"]) if base.get("eta") else None
    if eta0 is None and pos and dest: eta0 = t0 + timedelta(days=km(pos, dest) / me.Speed(base.get("mode")))
    ev = sorted((P(e["at"]), e["kind"], float(e.get("hours") or 0), e.get("reason") or "") for e in events if P(e["at"]) <= now)
    arrival, tail, stops, called = eta0, t0, [], None  # arrival: the ETA so far; tail: end of the last stop
    for at, kind, h, why in ev:
        if kind == "arrive": called = at if called is None else min(called, at)
        elif at >= t0 and arrival is not None and max(at, tail) < arrival:  # a delay after the arrival does nothing
            stops.append((max(at, tail), max(at, tail) + hrs(h), why))
            tail, arrival = stops[-1][1], arrival + hrs(h)
    reached = [x for x in (arrival if arrival is not None and now >= arrival else None, called) if x is not None]
    docked = min(reached) if reached else None
    cur = next((s for s in stops if s[0] <= now < s[1]), None)
    half, hold, until = None, timedelta(), None  # the halfway stop: when it starts and how long it lasts, on a clock that stands still during the delays
    if pos and dest:
        gone = sum((min(b, now) - a for a, b, _ in stops if a < now), timedelta())
        total, x = eta0 - t0, (now - t0) - gone
        drive = hrs(km(pos, dest) / me.Cruise(base.get("mode")))
        if total - drive < hrs(1): drive = total  # no time for a stop: one go, at the speed the ETA asks for
        half, hold = drive / 2, total - drive
        if hold and half <= x < half + hold and not cur: until = now + (half + hold - x)
        f = max(0.0, min(1.0, (x if x < half else max(half, x - hold)) / drive)) if drive > timedelta() else 1.0
        here = [pos[0] + (dest[0] - pos[0]) * f, pos[1] + (dest[1] - pos[1]) * f]
    else: here = pos
    if docked: here, until = dest or pos, None
    ms = [("AF", "Departed", P(base["departed"]) if base.get("departed") else t0)]
    if base.get("due") and eta0 and not (docked and docked <= t0): ms.append(("2" if eta0 > P(base["due"]) else "1", "Tracking started: " + ("ETA after the promised date" if eta0 > P(base["due"]) else "on time"), t0))
    ms += [("2", "Delayed %g h: %s" % (h, why), at) for at, kind, h, why in ev if kind == "delay" and not (docked and at > docked)]
    def when(x):  # the time at which the clock above shows x
        at = t0 + x
        for a, b, _ in stops:
            if a < at: at += b - a
        return at
    if hold: ms += [(c, text, at) for c, text, at in (("X4", "Halfway stop: customs clearance", when(half)), ("P1", "Cleared, on the way again", when(half + hold))) if at <= (docked or now)]
    if docked: ms.append(("X1", "Arrived at the dock", docked))
    ms.sort(key=lambda m: m[2])
    left = km(here, dest)
    return {"pos": [round(here[0], 5), round(here[1], 5)] if here else None, "eta": F(docked or arrival), "status": "atDock" if docked else "delayed" if cur else "stopped" if until else "enroute", "until": F(until), "atDock": bool(docked), "since": F(docked),
            "delayHours": round(sum((b - a).total_seconds() for a, b, _ in stops) / 3600, 2), "kmLeft": round(left, 1) if left is not None else None, "reason": cur[2] if cur else None,
            "milestones": [{"code": c, "text": t, "at": F(a)} for c, t, a in ms]}
}

/// State() on JSON (for the unit tests).
ClassMethod StateJson(base As %String, events As %String, now As %String) As %String [ Language = python ]
{
    import iris, json
    return json.dumps(iris.cls(__name__).State(json.loads(base), json.loads(events), now), separators=(",", ":"))
}

ClassMethod Now() As %String [ Language = python ]
{
    from datetime import datetime, timezone
    return datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
}

/// The speeds the page offers: how many times faster than real time the shipments move.
ClassMethod Speeds() [ Language = python ]
{
    return [1, 100, 200, 500]
}

/// Seconds a faster speed lasts (30 minutes, 10 at 500x); then the clock runs at 1x again, so nobody leaves a shared demo with every shipment at the dock.
ClassMethod FastFor(speed As %Integer) As %Integer
{
    Quit $select(speed<500:1800, 1:600)
}

/// The simulated time at now (pure): the clock showed simAt at realAt and ran speed times as fast since, for at most FastFor(speed) seconds. It never goes back.
ClassMethod SimTime(speed As %Integer, realAt As %String, simAt As %String, now As %String) As %String [ Language = python ]
{
    import iris
    from datetime import datetime, timedelta
    P = lambda s: datetime.strptime(str(s)[:19], "%Y-%m-%d %H:%M:%S")
    gone = max(0, (P(now) - P(realAt)).total_seconds())
    fast = min(gone, iris.cls(__name__).FastFor(int(speed)))
    return (P(simAt) + timedelta(seconds=fast * int(speed) + gone - fast)).strftime("%Y-%m-%d %H:%M:%S")
}

/// {speed, sim}: the speed and the simulated time at now (real UTC). The shipments, their events and milestones live in simulated time; what SCO gets as "last updated" is real time.
ClassMethod Clock(now) [ Language = python ]
{
    import iris
    from datetime import datetime
    me = iris.cls(__name__)
    row = next(iter(iris.sql.exec("SELECT speed, realAt, simAt FROM CrunchCo_Data.TrackingClock")), None)
    if not row: return {"speed": 1, "sim": now}
    speed, real, sim = int(row[0]), str(row[1])[:19], str(row[2])[:19]
    P = lambda s: datetime.strptime(s, "%Y-%m-%d %H:%M:%S")
    return {"speed": speed if (P(now) - P(real)).total_seconds() < me.FastFor(speed) else 1, "sim": me.SimTime(speed, real, sim, now)}
}

/// For the page: {speed, speeds, now, simulated, updated} with UTC ISO times (updated = the last round that went to SCO); "null" on the official dataset.
ClassMethod ClockJson() As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    if iris.cls("CrunchCo.Config").Dataset() != "demo": return "null"
    now, iso = me.Now(), lambda s: str(s)[:19].replace(" ", "T") + "Z" if s else None
    c = me.Clock(now)
    last = list(iris.sql.exec("SELECT MAX(lastSent) FROM CrunchCo_Data.TrackedShipment"))[0][0]
    return json.dumps({"speed": c["speed"], "speeds": me.Speeds(), "now": iso(now), "simulated": iso(c["sim"]), "updated": iso(last)})
}

/// POST /tracking/speed: JSON {"status": 200|400|404|502|503, ...}. The clock goes on from the simulated time it shows now.
ClassMethod SetSpeed(speed As %String) As %String [ Language = python ]
{
    import iris, json
    me, rs = iris.cls(__name__), iris.cls("CrunchCo.Setup.ResetState")
    no = lambda code, msg: json.dumps({"status": code, "error": msg})
    if iris.cls("CrunchCo.Config").Dataset() != "demo": return no(404, "no tracking on this dataset")
    if str(speed) not in [str(x) for x in me.Speeds()]: return no(400, "speed must be one of " + ", ".join(str(x) for x in me.Speeds()))
    if not rs.Take("simulate", 5): return no(503, "another request is being handled, try again in a moment")
    try:
        if rs.Phase() == "data": return no(503, "data reload in progress")
        now = me.Now()
        C = iris.cls("CrunchCo.Data.TrackingClock")
        ids = list(iris.sql.exec("SELECT ID FROM CrunchCo_Data.TrackingClock"))
        c = C._OpenId(ids[0][0]) if ids else C._New()  # an object, not SQL: the demo user may not write to our tables with SQL
        c.simAt = me.Clock(now)["sim"]
        c.speed, c.realAt = int(speed), now
        st = c._Save()
        if st != 1: return no(502, iris.cls("%SYSTEM.Status").GetErrorText(st))
    finally: rs.Release("simulate")
    return json.dumps({"status": 200, **json.loads(me.ClockJson())})
}

/// The shipments of the data not yet received (Freshhold dataset): one CrunchCo.Data.TrackedShipment each, and the events of src/data/demo/trackingevents.json (dates shifted by delta seconds like the rest).
/// A shipment that already has a tracking provider is left alone. t0 = now.
ClassMethod Seed(delta As %Integer) [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    now, asof = me.Now(), iris.cls("CrunchCo.Config").AsOf()
    def insert(table, row):  # only the columns that have a value: a Python None is not an SQL NULL
        c = [k for k, v in row.items() if v not in (None, "")]
        iris.sql.exec("INSERT INTO CrunchCo_Data.%s (%s) VALUES (%s)" % (table, ",".join(c), ",".join("?" * len(c))), *[row[k] for k in c])
    n, cut = 0, lambda v: str(v)[:19] if v else None
    for u, pos, eta, dep, due, mode, la, lo in list(iris.sql.exec("SELECT s.uid, s.latestCoordinate, s.estimatedTimeOfArrival, s.actualShipDate, COALESCE(s.committedTimeOfArrival, s.requestedTimeOfArrival), s.transportMode, d.latitude, d.longitude"
            " FROM SC_Data.SupplyShipment s LEFT JOIN SC_Data.Location d ON d.uid=s.destinationLocationId WHERE (s.actualTimeOfArrival IS NULL OR s.actualTimeOfArrival > ?) AND COALESCE(s.trackingServiceProvider,'')='' ORDER BY s.uid", asof)):
        insert("TrackedShipment", {"shipment": u, "basePos": pos, "baseEta": cut(eta), "t0": now, "departed": cut(dep), "due": cut(due), "dest": "%s,%s" % (la, lo) if la and lo else None, "mode": mode, "atRisk": 0})
        n += 1
    tracked = {r[0] for r in iris.sql.exec("SELECT shipment FROM CrunchCo_Data.TrackedShipment")}
    for r in iris.cls("CrunchCo.Setup.Loader").Rows("demo", "TrackingEvent", delta):
        if r["shipment"] in tracked: insert("TrackingEvent", {**r, "done": 0})
    print("tracking: %d shipments followed" % n)
}

/// Remove everything the simulator wrote to SCO (DELETE through the Data API, children first) and empty our three classes. Called by the loader's wipe before the shipments and locations go.
ClassMethod Clear() [ Language = python ]
{
    import iris
    call = iris.cls("CrunchCo.Setup.Loader").Call
    for table, path in (("ShipmentMilestone", "shipmentmilestones"), ("ShipmentStop", "shipmentstops"), ("ShipmentTracking", "shipmenttrackings"), ("ServiceSLA", "serviceslas"), ("TrackingService", "trackingservices"), ("Location", "locations")):
        for (u,) in list(iris.sql.exec("SELECT uid FROM SC_Data.%s WHERE uid %%STARTSWITH 'CC-TRK-'" % table)): call("DELETE", "scdata/v1/%s/%s" % (path, u))
    for c in ("TrackedShipment", "TrackingEvent", "TrackingClock"): iris.cls("CrunchCo.Data." + c)._KillExtent()
}

/// What the page and the round need: the tracked shipments with their events, as [{id, uid, base, events, sent, lastSent, atRisk}]. The ones a real provider took over, or the warehouse received, are left out.
ClassMethod Tracked() [ Language = python ]
{
    import iris
    skip = {r[0] for r in iris.sql.exec("SELECT uid FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NOT NULL OR COALESCE(trackingServiceProvider,'') NOT IN ('', ?)", iris.cls(__name__).Provider())}
    evs = {}
    for i, u, k, h, why, at, done in iris.sql.exec("SELECT ID, shipment, kind, hours, reason, eventTime, done FROM CrunchCo_Data.TrackingEvent ORDER BY eventTime, ID"):
        evs.setdefault(u, []).append({"id": i, "kind": k, "hours": float(h or 0), "reason": why or "", "at": str(at)[:19], "done": bool(done)})
    out = []
    for i, u, pos, eta, t0, dep, due, dest, mode, sent, last, risk in iris.sql.exec("SELECT ID, shipment, basePos, baseEta, t0, departed, due, dest, mode, sent, lastSent, atRisk FROM CrunchCo_Data.TrackedShipment ORDER BY shipment"):
        pt = lambda s: [float(x) for x in s.split(",")] if s else None
        if u in skip: continue
        out.append({"id": i, "uid": u, "base": {"pos": pt(pos), "dest": pt(dest), "eta": str(eta)[:19] if eta else None, "t0": str(t0)[:19], "departed": str(dep)[:19] if dep else None,
                    "due": str(due)[:19] if due else None, "mode": mode}, "events": evs.get(u, []), "sent": sent or "", "lastSent": str(last)[:19] if last else None, "atRisk": bool(risk)})
    return out
}

/// What is due to go out at now (real time; the shipments are where they are at the simulated time of Clock()): a shipment with an event that has happened and was not sent, or last sent Interval() seconds ago,
/// or any shipment while the clock runs faster than 1x (all = everything, for the first round). JSON for Apply(), "" when nothing is due.
ClassMethod Pending(now As %String = "", all As %Boolean = 0) As %String [ Language = python ]
{
    import iris, json
    from datetime import datetime
    me = iris.cls(__name__)
    now = now or me.Now()
    P = lambda s: datetime.strptime(s, "%Y-%m-%d %H:%M:%S")
    clock, ships = me.Clock(now), []
    sim = clock["sim"]
    for t in me.Tracked():
        happened = [e for e in t["events"] if e["at"] <= sim]
        fresh = any(not e["done"] for e in happened)
        if not (all or fresh or clock["speed"] > 1 or not t["lastSent"] or (P(now) - P(t["lastSent"])).total_seconds() >= me.Interval()): continue
        s = me.State(t["base"], happened, sim)
        risk = bool(t["base"]["due"] and ((s["eta"] and s["eta"] > t["base"]["due"]) or now > t["base"]["due"]))
        ships.append({"uid": t["uid"], "id": t["id"], "base": t["base"], "state": s, "sent": t["sent"], "atRisk": risk, "riskChanged": risk != t["atRisk"], "events": [e["id"] for e in happened if not e["done"]]})
    return json.dumps({"now": now, "ships": ships}, separators=(",", ":")) if ships else ""
}

/// Write a Pending() message to SCO and note it in our tables. facts=1: a shipment whose risk of arriving late changed has SupplierDeliveryCube synchronized (%SynchronizeCube: the changed shipments only), so SCO raises or
/// closes the issue; the first round of a load passes 0 because the cube is built right after it. Returns JSON {"shipments": n, "calls": n, "errors": [..], "seconds": s}. One failing shipment does not stop the others.
ClassMethod Apply(msg As %String, facts As %Boolean = 1) As %String [ Language = python ]
{
    import iris, json, time
    from datetime import datetime
    me = iris.cls(__name__)
    prov, call = me.Provider(), iris.cls("CrunchCo.Setup.Loader").Call
    t_start, calls, errors, moved = time.time(), [0], [], []
    def sco(m, path, body):
        calls[0] += 1
        return call(m, "scdata/v1/" + path, json.dumps(body))
    z = lambda s: s.replace(" ", "T") + "Z"
    def day(s): return "%d %s" % (int(s[8:10]), datetime.strptime(s, "%Y-%m-%d %H:%M:%S").strftime("%b %H:%M"))  # "17 Dec 08:00", UTC like the page
    def number(a): return ("%.5f" % a).rstrip("0").rstrip(".")
    have = {t: {r[0] for r in iris.sql.exec("SELECT uid FROM SC_Data.%s WHERE uid %%STARTSWITH 'CC-TRK-'" % t)} for t in ("TrackingService", "ServiceSLA", "Location", "ShipmentTracking", "ShipmentStop", "ShipmentMilestone")}
    d = json.loads(msg) if msg else {"now": me.Now(), "ships": []}
    now = d["now"]
    if d["ships"] and "CC-TRK-SVC" not in have["TrackingService"]:
        sco("POST", "trackingservices", {"uid": "CC-TRK-SVC", "trackingServiceProvider": prov, "serviceProviderId": "freshhold-simulator"})
    if d["ships"] and "CC-TRK-SLA" not in have["ServiceSLA"]:
        sco("POST", "serviceslas", {"uid": "CC-TRK-SLA", "serviceId": "CC-TRK-SVC", "serviceObject": "TrackingService", "type": "tracking", "termName": "trackingIntervalinMinutes", "termValue": str(me.Interval() // 60), "termValueUOM": "minute"})
    for x in d["ships"]:
        u, s, b = x["uid"], x["state"], x["base"]
        try:
            sig = json.dumps([s["pos"], s["eta"], s["status"], len(s["milestones"])])
            if sig == x["sent"]: pass  # nothing moved since the last send: the provider has nothing new to say
            else:
                loc, trk, pick, drop = "CC-TRK-LOC-" + u, "CC-TRK-" + u, "CC-TRK-STP-%s-1" % u, "CC-TRK-STP-%s-2" % u
                ship = list(iris.sql.exec("SELECT originLocationId, destinationLocationId FROM SC_Data.SupplyShipment WHERE uid=?", u))[0]
                if s["pos"]:
                    p = {"latitude": number(s["pos"][0]), "longitude": number(s["pos"][1]), "coordinates": "%s,%s" % (number(s["pos"][0]), number(s["pos"][1]))}
                    if loc in have["Location"]: sco("PATCH", "locations/" + loc, p)
                    else: sco("POST", "locations", {"uid": loc, "name": "%s: %s" % (prov, u), "type": "vehicle", "status": "active", **p})
                done = s["atDock"]
                t = {"trackingServiceStatus": "Closed" if done else "Active", "trackingServiceShipmentStatus": "1022" if done else "1021", "trackingServiceLastUpdatedTimeUTC": z(now),
                     "trackingServiceShipmentMessage": ("Arrived at the dock" if done else "Delayed: " + s["reason"] if s["status"] == "delayed" else "Customs clearance until " + day(s["until"]) if s["status"] == "stopped" else "On the way")[:256]}
                if s["eta"]: t["etaDateTimeUTC"] = z(s["eta"])
                if s["pos"]: t["latestLocationId"] = loc
                if trk in have["ShipmentTracking"]: sco("PATCH", "shipmenttrackings/" + trk, t)
                else: sco("POST", "shipmenttrackings", {"uid": trk, "shipmentId": u, "shipmentType": "SupplyShipment", "trackingServiceProvider": prov, "datasource": prov, **t})
                for n, (sid, kind, at, why) in enumerate(((pick, "Pickup", ship[0], "Pickup"), (drop, "DropOff", ship[1], "Drop-off")), 1):
                    if sid not in have["ShipmentStop"] and at:
                        sco("POST", "shipmentstops", {"uid": sid, "shipmentId": u, "shipmentType": "SupplyShipment", "stopType": kind, "stopNumber": n, "locationId": at, "name": why, **({"latestDateTime": z(b["due"])} if n == 2 and b["due"] else {})})
                for n, m in enumerate(s["milestones"], 1):
                    mid = "CC-TRK-MS-%s-%d" % (u, n)
                    if mid not in have["ShipmentMilestone"]:
                        sco("POST", "shipmentmilestones", {"uid": mid, "shipmentId": u, "shipmentType": "SupplyShipment", "stopId": pick if m["code"] == "AF" else drop, "stopType": "Pickup" if m["code"] == "AF" else "DropOff", "statusCode": m["code"],
                            "milestone": m["text"][:256], "estimatedTime": z(m["at"]), "lastUpdatedTimeUTC": z(m["at"]), "updatedBy": prov})
                patch = {"trackingServiceProvider": prov, "trackStartDateTime": z(b["t0"]), "trackingStatus": "Completed" if done else "Created", "latestCoordinateTime": z(now)}
                if s["pos"]: patch["latestCoordinate"] = "%s,%s" % (number(s["pos"][0]), number(s["pos"][1]))
                if s["eta"]: patch["updatedEta"] = z(s["eta"])
                sco("PATCH", "supplyshipments/" + u, patch)
                have["Location"].add(loc); have["ShipmentTracking"].add(trk); have["ShipmentStop"].update((pick, drop))
                have["ShipmentMilestone"].update("CC-TRK-MS-%s-%d" % (u, n) for n in range(1, len(s["milestones"]) + 1))
            iris.sql.exec("UPDATE CrunchCo_Data.TrackedShipment SET sent=?, lastSent=? WHERE ID=?", sig, now, x["id"])
            if x["riskChanged"]: moved.append(x)
            for e in x["events"]: iris.sql.exec("UPDATE CrunchCo_Data.TrackingEvent SET done=1 WHERE ID=?", e)
        except Exception as ex: errors.append("%s: %s" % (u, str(ex)[:300]))
    try:
        if moved and facts:  # SCO's cube would not see the new ETAs before the next build. Not %ProcessFact: it leaves the old KPI totals in the result cache
            st = iris.cls("%DeepSee.Utils")._SynchronizeCube("SupplierDeliveryCube", 0)
            if st != 1: raise RuntimeError(iris.cls("%SYSTEM.Status").GetErrorText(st))
        for x in moved: iris.sql.exec("UPDATE CrunchCo_Data.TrackedShipment SET atRisk=?, riskChanged=? WHERE ID=?", int(x["atRisk"]), now, x["id"])  # only now: after a failure the next send tries again
    except Exception as ex: errors.append("cube: " + str(ex)[:300])
    return json.dumps({"shipments": len(d["ships"]), "calls": calls[0], "errors": errors, "seconds": round(time.time() - t_start, 1)})
}

/// The first round of a load: everything goes out once. Returns Apply()'s answer.
ClassMethod First() As %String [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    return me.Apply(me.Pending("", 1), 0)
}

/// POST /shipments/:uid/simulate: JSON {"status": 202|400|404|409|503, ...}. Saves one CrunchCo.Data.TrackingEvent (the production's tracking service sends it within 10 seconds). The checks and the save run under one lock,
/// so two clicks give one event. event: "delay" (12 hours) or "arrive".
ClassMethod Request(uid As %String, event As %String) As %String [ Language = python ]
{
    import iris, json
    me, rs = iris.cls(__name__), iris.cls("CrunchCo.Setup.ResetState")
    no = lambda code, msg: json.dumps({"status": code, "error": msg})
    if iris.cls("CrunchCo.Config").Dataset() != "demo": return no(404, "no tracking on this dataset")
    if event not in ("delay", "arrive"): return no(400, 'event must be "delay" or "arrive"')
    if rs.Phase() == "data": return no(503, "data reload in progress")
    if not rs.Take("simulate", 5): return no(409, "another request is being handled, try again in a moment")
    try:
        t = next((t for t in me.Tracked() if t["uid"] == uid), None)
        if not t: return no(404, "shipment is not followed by the simulator")
        now = me.Clock(me.Now())["sim"]
        happened = [e for e in t["events"] if e["at"] <= now]
        if me.State(t["base"], happened, now)["atDock"]: return no(409, "the shipment is already at the dock")
        if any(not e["done"] for e in happened): return no(409, "an event for this shipment is still being sent")
        if event == "delay" and sum(1 for e in t["events"] if e["kind"] == "delay" and e["at"] >= t["base"]["t0"]) >= me.MaxDelays(): return no(409, "this shipment has had %d delays already" % me.MaxDelays())
        e = iris.cls("CrunchCo.Data.TrackingEvent")._New()
        e.shipment, e.kind, e.eventTime = uid, event, now
        if event == "delay": e.hours, e.reason = 12, "Delay requested from the page (simulation)"
        st = e._Save()
        if st != 1: return no(502, iris.cls("%SYSTEM.Status").GetErrorText(st))
        return json.dumps({"status": 202, "shipment": uid, "event": event})
    finally: rs.Release("simulate")
}

}
