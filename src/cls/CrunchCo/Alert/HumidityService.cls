/// Humidity rules, in Python. Two paths write HumidityReading and raise SCO Issues (one open Issue per location, never a duplicate):
///  - zone (indoor sensors, source "sensor"): N consecutive readings > Location.maxHumidity open one, N consecutive <= close it;
///  - warehouse (weather forecast, source "weather"): peak RH in the next 72 h >= the KPI warning threshold opens one (and refreshes
///    its text while it stays open), peak < the KPI watching threshold closes it. Thresholds come from the KPI definition
///    WarehouseHumidityPeak72h (scbi/v1/kpi/definitions): one source of truth.
/// Issue uid = CC-HUM-<location uid>-<yyyymmddThhmmss>. Closing uses scbi/v1/closeissue/:uid (the Issue uid, NOT the SQL row ID).
/// The Loader wipes issues with uid CC-%, so these go away on reload.
Class CrunchCo.Alert.HumidityService
{

/// Validate a JSON array of sensor readings, route it through the production, return {"saved":n,"alerts":[..]} or {"error":".."} (JSON text).
ClassMethod Ingest(body As %String) As %String [ Language = python ]
{
    import iris, json, re
    me = iris.cls(__name__)
    items = json.loads(body)
    if not isinstance(items, list) or not items: return json.dumps({"error": "body must be a reading object or a non-empty array"})
    if len(items) > 1000: return json.dumps({"error": "max 1000 readings per call"})
    now, rows = iris.cls("CrunchCo.Config").AsOf(), []
    num = lambda v: isinstance(v, (int, float)) and not isinstance(v, bool)
    for i, r in enumerate(items):
        p = "reading[%d]: " % i
        if not isinstance(r, dict) or not isinstance(r.get("location"), str) or not isinstance(r.get("sensorId"), str):
            return json.dumps({"error": p + "location and sensorId (strings) required"})
        if not me.Zone(r["location"]): return json.dumps({"error": p + "unknown location '%s'" % r["location"]})
        rh = r.get("relativeHumidity")
        if not num(rh) or rh < 0 or rh > 100: return json.dumps({"error": p + "relativeHumidity must be a number 0..100"})
        if "temperature" in r and not num(r["temperature"]): return json.dumps({"error": p + "temperature must be a number"})
        ts = me.ParseTs(r["ts"]) if "ts" in r else now
        if not ts: return json.dumps({"error": p + "ts must be ISO 8601, e.g. 2026-12-06T10:00:00Z"})
        rows.append([r["location"], r["sensorId"], ts, rh, r.get("temperature"), 0])
    return iris.cls("CrunchCo.Humidity.SensorService").Submit(json.dumps({"source": "sensor", "rows": rows}))
}

/// ISO-8601 (T or space, optional fraction, optional Z; UTC assumed) -> "YYYY-MM-DD HH:MM:SS", "" if invalid.
ClassMethod ParseTs(v) As %String [ Language = python ]
{
    import re
    from datetime import datetime
    v = v.strip() if isinstance(v, str) else ""
    if not re.fullmatch(r"\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d(\.\d+)?Z?", v): return ""
    t = v[:10] + " " + v[11:19]
    try: datetime.strptime(t, "%Y-%m-%d %H:%M:%S")
    except ValueError: return ""
    return t
}

/// 1 if the Location exists.
ClassMethod Zone(uid As %String) As %Boolean [ Language = python ]
{
    import iris
    return 1 if list(iris.sql.exec("SELECT 1 FROM SC_Data.Location WHERE uid=?", uid)) else 0
}

/// Open humidity issue uid for a location, "" if none.
ClassMethod OpenIssue(location As %String) As %String [ Language = python ]
{
    import iris
    for r in iris.sql.exec("SELECT TOP 1 uid FROM SC_Data.Issue WHERE impactedObjectType='Location' AND impactedObjectId=? AND status IN ('open','workflow') AND uid %STARTSWITH ?", location, "CC-HUM-"): return r[0]
    return ""
}

/// [watching, warning] thresholds of the KPI definition (defaults 75/85 when SCO does not answer).
ClassMethod Thresholds() As %String [ Language = python ]
{
    import iris, json
    try:
        d = json.loads(iris.cls("CrunchCo.Setup.Loader").Call("GET", "scbi/v1/kpi/definitions/" + "WarehouseHumidityPeak72h"))
        d = d[0] if isinstance(d, list) else d
        return json.dumps([float(d["watchingThreshold"]), float(d["warningThreshold"])])
    except Exception: return "[75, 85]"
}

/// Save a message {"source":"sensor|weather","rows":[[location,sensorId,ts,rh,temp,forecast]..]} (weather replaces the location's weather rows).
/// Returns {"saved":n,"locations":[..]}. Serialised by a lock: the production poll and a manual refresh must not interleave delete and insert.
ClassMethod Save(msg As %String) As %String
{
    Lock +^CrunchCo("lock","humidity"):60
    Try { Set out = ..SaveRows(msg) } Catch ex { Lock -^CrunchCo("lock","humidity")  Throw ex }
    Lock -^CrunchCo("lock","humidity")
    Quit out
}

ClassMethod SaveRows(msg As %String) As %String [ Language = python ]
{
    import iris, json
    m = json.loads(msg)
    locs = list(dict.fromkeys(r[0] for r in m["rows"]))
    iris.sql.exec("START TRANSACTION")
    try:
        if m["source"] == "weather":
            for l in locs:
                try: iris.sql.exec("DELETE FROM CrunchCo_Data.HumidityReading WHERE source='weather' AND location=?", l)
                except Exception as e:
                    if getattr(e, "sqlcode", None) != 100: raise
        cols = "INSERT INTO CrunchCo_Data.HumidityReading (location, sensorId, ts, relativeHumidity, %ssource, forecast) VALUES (?,?,?,?,%s?,?)"
        st, st0 = iris.sql.prepare(cols % ("temperature, ", "?,")), iris.sql.prepare(cols % ("", ""))  # a None parameter is not SQL NULL: omit the column
        for r in m["rows"]:
            if r[4] is None: st0.execute(*r[:4], m["source"], r[5])
            else: st.execute(*r[:5], m["source"], r[5])
        iris.sql.exec("COMMIT")
    except Exception:
        iris.sql.exec("ROLLBACK")
        raise
    return json.dumps({"saved": len(m["rows"]), "locations": locs})
}

/// Save + evaluate in one call (what the production does with separate hosts); used when the production is not running.
ClassMethod Apply(msg As %String) As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    res = json.loads(me.Save(msg))
    res["mode"] = json.loads(msg).get("mode")
    res["alerts"] = [a for a in (json.loads(me.Evaluate(l)) for l in res.pop("locations")) if a["action"] != "none"]
    return json.dumps(res)
}

/// Apply the rule that fits the location (warehouse with weather rows, or zone with maxHumidity).
/// Returns {"action":"created"|"refreshed"|"closed"|"none","location","issueId","description"} as JSON text.
ClassMethod Evaluate(location As %String) As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    res = {"action": "none", "location": location}
    row = list(iris.sql.exec("SELECT name, maxHumidity FROM SC_Data.Location WHERE uid=?", location))
    if not row: return json.dumps(res)
    name, mx = row[0]
    opn = me.OpenIssue(location)
    if list(iris.sql.exec("SELECT TOP 1 1 FROM CrunchCo_Data.HumidityReading WHERE source='weather' AND location=?", location)):
        res.update(me.EvalWeather(location, name, opn))
    elif mx is not None:
        res.update(me.EvalZone(location, name, float(mx), opn))
    return json.dumps(res)
}

/// Zone rule on the last N sensor readings.
ClassMethod EvalZone(location, name, mx, opn) [ Language = python ]
{
    import iris
    from datetime import datetime, timezone
    me = iris.cls(__name__)
    v = [float(r[0]) for r in iris.sql.exec("SELECT TOP %d relativeHumidity FROM CrunchCo_Data.HumidityReading WHERE location=? AND source='sensor' ORDER BY ts DESC, ID DESC" % 3, location)]
    if len(v) < 3: return {}
    above, peak = sum(x > mx for x in v), max(v)
    if above == 3 and not opn:
        uid = "CC-HUM-" + location + "-" + datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S")
        desc = ("Humidity %g%% > %g%% at %s for %d readings" % (peak, mx, name, 3))[:128]
        return me.Raise(uid, desc, location, 4 if peak >= mx + 10 else 3, me.AtRisk(location))
    if above == 0 and opn: return me.Close(opn, location)
    return {}
}

/// Warehouse rule on the weather points of the next 72 h.
ClassMethod EvalWeather(location, name, opn) [ Language = python ]
{
    import iris, json
    from datetime import datetime, timedelta
    me = iris.cls(__name__)
    lo, hi = json.loads(me.Thresholds())
    pts = iris.cls("CrunchCo.Humidity.Weather").Points(location, 72)
    if not pts: return {}
    peak = max(p[1] for p in pts)
    if peak >= hi:
        i, a, b = me.Spell(pts, hi)
        f = lambda t: datetime.strptime(t, "%Y-%m-%d %H:%M:%S").strftime("%d %b %H:%M")
        desc = ("Humidity forecast peak %g%% RH at %s UTC, spell %s-%s UTC (%d h >= %g%%)" % (peak, f(pts[i][0]), f(pts[a][0]), f(pts[b][0]), b - a + 1, hi))[:128]
        data = ("Peak %g%% RH, spell %s to %s UTC, %d h at or above %g%% (warning), %d h in the next 72 h. " % (peak, f(pts[a][0]), f(pts[b][0]), b - a + 1, hi, sum(p[1] >= hi for p in pts)))
        data += me.AtRisk(location, 1)[:512 - len(data)]
        sev = 4 if peak >= hi + 10 else 3
        if not opn:
            # somebody checked this warehouse from the page in the last 24 hours: do not ask again at the next hourly forecast
            since = (datetime.utcnow() - timedelta(hours=24)).strftime("%Y-%m-%d %H:%M")
            if any(x["objectId"] == location and x["at"] >= since for x in iris.cls("CrunchCo.Brief").Done()): return {}
            uid = "CC-HUM-" + location + "-" + pts[a][0].replace("-", "").replace(" ", "T").replace(":", "")
            n = list(iris.sql.exec("SELECT COUNT(*) FROM SC_Data.Issue WHERE uid %STARTSWITH ?", uid))[0][0]  # the same spell can come back after a close
            return me.Raise(uid + ("-%d" % n if n else ""), desc, location, sev, data)
        cur = list(iris.sql.exec("SELECT description, issueData FROM SC_Data.Issue WHERE uid=?", opn))[0]
        if (cur[0], cur[1]) == (desc, data): return {}
        iris.cls("CrunchCo.Setup.Loader").Call("PATCH", "scdata/v1/issues/" + opn, json.dumps({"description": desc, "issueData": data, "severity": sev}))
        me.Reanalyse(opn)
        return {"action": "refreshed", "issueId": opn, "description": desc}
    if peak < lo and opn: return me.Close(opn, location)
    return {}
}

/// Index of the peak and first/last index of the contiguous run of points >= hi around it (pts = [(ts, rh, ..)]).
ClassMethod Spell(pts, hi) [ Language = python ]
{
    i = [p[1] for p in pts].index(max(p[1] for p in pts))
    a = b = i
    while a > 0 and pts[a - 1][1] >= hi: a -= 1
    while b < len(pts) - 1 and pts[b + 1][1] >= hi: b += 1
    return i, a, b
}

/// Ask SCO for a new analysis (it runs one by itself only for an issue that has none). A run still in the queue will read the new text anyway.
ClassMethod Reanalyse(uid) [ Language = python ]
{
    import iris, json
    L = iris.cls("CrunchCo.Setup.Loader")
    row = list(iris.sql.exec("SELECT ID FROM SC_Data.Issue WHERE uid=?", uid))
    if row and L.AnalysisState(row[0][0]) in ("ended", "waiting"): L.Call("POST", "scbi/v1/runissueanalysis/" + uid, json.dumps({"processName": "CrunchCo.Issue.Advisor"}))
}

/// Open issues (of any kind) whose analysis ended without leaving a choice to make: SCO marks one that hangs as failed after an hour and never runs it again. Returns their uids.
ClassMethod RetryStalled() As %String [ Language = python ]
{
    import iris, json
    me, L, out = iris.cls(__name__), iris.cls("CrunchCo.Setup.Loader"), []
    for i, u in list(iris.sql.exec("SELECT ID, uid FROM SC_Data.Issue WHERE status='open' AND processName='CrunchCo.Issue.Advisor'")):
        if L.AnalysisState(i) != "ended": continue
        me.Reanalyse(u)
        out.append(u)
    return json.dumps(out)
}

/// Create the Issue through the SCO Data API.
ClassMethod Raise(uid, desc, location, severity, data) [ Language = python ]
{
    import iris, json
    iris.cls("CrunchCo.Setup.Loader").Call("POST", "scdata/v1/issues", json.dumps({"uid": uid, "description": desc, "triggerType": "API", "triggerObjectId": location,
        "impactedObjectType": "Location", "impactedObjectId": location, "severity": severity, "issueData": data, "processName": "CrunchCo.Issue.Advisor"}))
    return {"action": "created", "issueId": uid, "description": desc}
}

ClassMethod Close(uid, location) [ Language = python ]
{
    import iris
    iris.cls("CrunchCo.Setup.Loader").Call("POST", "scbi/v1/closeissue/" + uid, "{}")  # endpoint requires a JSON body
    return {"action": "closed", "issueId": uid}
}

/// Evaluate every zone with a maxHumidity and every warehouse with weather rows; returns JSON text, the non-"none" results.
ClassMethod EvaluateAll() As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    ids = [r[0] for r in iris.sql.exec("SELECT uid FROM SC_Data.Location WHERE maxHumidity IS NOT NULL")]
    ids += [r[0] for r in iris.sql.exec("SELECT DISTINCT location FROM CrunchCo_Data.HumidityReading WHERE source='weather'")]
    return json.dumps([a for a in (json.loads(me.Evaluate(l)) for l in ids) if a["action"] != "none"])
}

/// Insert N one-minute-spaced sensor readings ending at the business time (Config.AsOf), through the same path as POST /humidity/readings.
ClassMethod Simulate(location As %String, readings As %Integer = 6, rh As %Numeric = 85) As %String [ Language = python ]
{
    import iris, json
    from datetime import datetime, timedelta
    t = datetime.strptime(iris.cls("CrunchCo.Config").AsOf(), "%Y-%m-%d %H:%M:%S")
    arr = [{"location": location, "sensorId": "SIM", "ts": (t - timedelta(minutes=i)).strftime("%Y-%m-%dT%H:%M:%SZ"), "relativeHumidity": float(rh), "temperature": 22} for i in range(readings - 1, -1, -1)]
    return iris.cls(__name__).Ingest(json.dumps(arr))
}

/// Raise issues for whatever is in excursion right now (Loader, after the load and the first weather ingest).
ClassMethod Install() [ Language = python ]
{
    import iris, json
    for r in json.loads(iris.cls(__name__).EvaluateAll()): print("humidity", r["location"], r["action"])
}

/// Humidity-sensitive (sensitive=1: cookies, gingerbread, candy, chocolate, pretzels, popcorn: by category, family or name) or all products stocked at the
/// location (zone, or warehouse with its zones; qty>0) as [(name, quantity)], biggest first. Names keep their stored casing (SQL GROUP BY on name upper-cases it).
ClassMethod AtRiskItems(location As %String, sensitive As %Boolean = 0) [ Language = python ]
{
    import iris
    sites = [location] + [r[0] for r in iris.sql.exec("SELECT uid FROM SC_Data.Location WHERE region=?", location)]
    kw = ("cookie", "gingerbread", "candy", "choc", "pretzel", "popcorn")
    names = {u: (n, c or "", f or "") for u, n, c, f in iris.sql.exec("SELECT uid, name, productCategory, productFamily FROM SC_Data.Product")}
    qty = {}
    for p, q in iris.sql.exec("SELECT productId, SUM(quantity) FROM SC_Data.ProductInventory WHERE siteLocationId IN (%s) AND quantity>0 GROUP BY productId" % ",".join("?" * len(sites)), *sites):
        if p in names and (not sensitive or any(k in " ".join(names[p]).lower() for k in kw)): qty[p] = float(q)
    return [(names[p][0], q) for p, q in sorted(qty.items(), key=lambda x: (-x[1], x[0]))]
}

/// "At risk: A (400), B (320)" fitted into Issue.issueData (512).
ClassMethod AtRisk(location As %String, sensitive As %Boolean = 0) As %String [ Language = python ]
{
    import iris
    s, c = "At risk: ", 0
    for n, q in iris.cls(__name__).AtRiskItems(location, sensitive):
        item = "%s (%d)" % (n, q)
        if len(s) + len(item) > 400: s += " +more"; break
        s += (", " if c else "") + item; c += 1
    return s if c else "At risk: none in stock"
}

}
