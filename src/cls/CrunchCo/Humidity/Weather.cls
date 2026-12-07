/// Open-Meteo humidity forecast for every warehouse Location with coordinates (Python, stdlib only).
/// Window [asOf - 24 h, asOf + 72 h] (Config.AsOf). Source "live" asks the API (forecast, or archive for past windows) and falls back to the
/// recorded fixture src/data/weather/<warehouse uid>.json (raw Open-Meteo JSON) on any error; "recorded" uses the fixture only.
/// Demo fixtures were recorded for 2026-12-05..09 and are re-anchored to the current time; the official one is used as recorded.
/// Weather data by Open-Meteo.com (CC BY 4.0, https://open-meteo.com).
Class CrunchCo.Humidity.Weather
{

/// Warehouse name of a location uid: the uid's own name for a warehouse, else the name of its region (zone -> warehouse).
ClassMethod WarehouseName(uid As %String) As %String [ Language = python ]
{
    import iris
    for n, r in iris.sql.exec("SELECT name, region FROM SC_Data.Location WHERE uid=?", uid):
        for (w,) in iris.sql.exec("SELECT name FROM SC_Data.Location WHERE uid=?", r or ""): return w
        return n
    return ""
}

/// "Next72h" for a timestamp in (asOf, asOf + 72 h].
ClassMethod WindowFlag(ts As %String) As %String [ Language = python ]
{
    import iris
    from datetime import datetime, timedelta
    a = datetime.strptime(iris.cls("CrunchCo.Config").AsOf(), "%Y-%m-%d %H:%M:%S")
    t = datetime.strptime(str(ts)[:19], "%Y-%m-%d %H:%M:%S")
    return "Next72h" if a < t <= a + timedelta(hours=72) else ""
}

/// [(ts, rh, temperature)] of a location's weather points in the next `hours` hours from asOf, ascending.
ClassMethod Points(location As %String, hours As %Integer = 72) [ Language = python ]
{
    import iris
    from datetime import datetime, timedelta
    a = datetime.strptime(iris.cls("CrunchCo.Config").AsOf(), "%Y-%m-%d %H:%M:%S")
    return [(str(t), float(r), None if tc is None else float(tc)) for t, r, tc in iris.sql.exec("SELECT ts, relativeHumidity, temperature FROM CrunchCo_Data.HumidityReading WHERE source='weather' AND location=? AND ts>? AND ts<=? ORDER BY ts",
        location, str(a), str(a + timedelta(hours=hours)))]
}

/// Hourly points of an Open-Meteo payload inside [start, end] as [ts, rh, temp, forecast]; shifted by `shift` seconds; null points skipped.
ClassMethod Parse(payload, start, end, asof, shift = 0) [ Language = python ]
{
    from datetime import datetime, timedelta
    h = payload["hourly"]
    out = []
    for t, rh, tc in zip(h["time"], h["relative_humidity_2m"], h["temperature_2m"]):
        d = datetime.strptime(t, "%Y-%m-%dT%H:%M") + timedelta(seconds=shift)
        if rh is not None and start <= d <= end: out.append([d.strftime("%Y-%m-%d %H:%M:%S"), rh, tc, 1 if d > asof else 0])
    return out
}

/// JSON array of messages (one per warehouse with coordinates) for the production: {"source":"weather","mode":"live|recorded","rows":[[location,"",ts,rh,temp,forecast]..]}.
ClassMethod Fetch(source As %String = "live", baseUrl As %String = "") As %String [ Language = python ]
{
    import iris, json, os, urllib.request
    from datetime import datetime, timedelta, timezone
    me = iris.cls(__name__)
    asof = datetime.strptime(iris.cls("CrunchCo.Config").AsOf(), "%Y-%m-%d %H:%M:%S")
    start, end = asof - timedelta(hours=24), asof + timedelta(hours=72)
    shift = 0
    if iris.cls("CrunchCo.Config").Dataset() == "demo":
        shift = int((asof.replace(minute=0, second=0) - datetime.strptime("2026-12-06 12:00:00", "%Y-%m-%d %H:%M:%S")).total_seconds())
    live, out = source != "recorded", []
    for uid, lat, lon in iris.sql.exec("SELECT uid, latitude, longitude FROM SC_Data.Location WHERE type='warehouse' AND latitude IS NOT NULL AND longitude IS NOT NULL ORDER BY uid"):
        rows = None
        if live:
            try:
                url = baseUrl or "https://api.open-meteo.com/v1/forecast"
                if end.date() < datetime.now(timezone.utc).date() - timedelta(days=7):  # too old for the forecast API
                    url = url.replace("//api.", "//archive-api.").replace("/forecast", "/archive")
                q = "?latitude=%s&longitude=%s&hourly=relative_humidity_2m,temperature_2m&timezone=UTC&start_date=%s&end_date=%s" % (lat, lon, start.date(), end.date())
                with urllib.request.urlopen(url + q, timeout=8) as r: rows = me.Parse(json.loads(r.read()), start, end, asof)
                mode = "live"
            except Exception as e:
                print("weather: live fetch failed (%s: %s), using the recorded fixture" % (type(e).__name__, e))
                live = False
        if rows is None:
            f = os.path.join(iris.cls("CrunchCo.Setup.Loader").Root(), "src", "data", "weather", uid + ".json")
            if not os.path.exists(f):
                print("weather: no recorded fixture for", uid, "(skipped)")
                continue
            rows, mode = me.Parse(json.load(open(f)), start - timedelta(seconds=shift), end - timedelta(seconds=shift), asof - timedelta(seconds=shift), shift), "recorded"
        out.append(json.dumps({"source": "weather", "mode": mode, "rows": [[uid, "open-meteo" if mode == "live" else "recorded"] + r for r in rows]}))
    return json.dumps(out)
}

/// GET /humidity/forecast: JSON for one warehouse (hourly points of the next hours h, thresholds, peak, spell, state, open issue), "" if it is not a warehouse;
/// with wh = "" a JSON array for every warehouse that has weather points.
ClassMethod Forecast(wh As %String, hours As %Integer = 72) As %String [ Language = python ]
{
    import iris, json
    hours = int(hours)
    if not wh:
        return json.dumps([json.loads(iris.cls(__name__).Forecast(r[0], hours)) for r in iris.sql.exec("SELECT DISTINCT location FROM CrunchCo_Data.HumidityReading WHERE source='weather' ORDER BY location")])
    S = iris.cls("CrunchCo.Alert.HumidityService")
    rows = list(iris.sql.exec("SELECT name FROM SC_Data.Location WHERE uid=? AND type='warehouse'", wh))
    if not rows: return ""
    lo, hi = json.loads(S.Thresholds())
    pts = iris.cls(__name__).Points(wh, hours)
    out = {"warehouseId": wh, "warehouseName": rows[0][0], "asOf": iris.cls("CrunchCo.Config").AsOf(), "hours": hours, "thresholds": {"watching": lo, "warning": hi},
           "peak": None, "peakAt": None, "state": "none", "spell": None, "openIssueId": S.OpenIssue(wh), "dataSource": None, "points": []}
    if pts:
        i, a, b = S.Spell(pts, hi)
        peak = pts[i][1]
        out.update(peak=peak, peakAt=pts[i][0].replace(" ", "T") + "Z", state="alert" if peak >= hi else "warning" if peak >= lo else "ok")
        if peak >= hi: out["spell"] = {"start": pts[a][0].replace(" ", "T") + "Z", "end": pts[b][0].replace(" ", "T") + "Z", "hoursAbove": b - a + 1}
        out["dataSource"] = list(iris.sql.exec("SELECT TOP 1 sensorId FROM CrunchCo_Data.HumidityReading WHERE source='weather' AND location=?", wh))[0][0]
        out["points"] = [{"ts": t.replace(" ", "T") + "Z", "relativeHumidity": r, "temperature": tc} for t, r, tc in pts]
    return json.dumps(out)
}

/// Rebuild the humidity cube (its `window` flag depends on the business time).
ClassMethod Rebuild() [ Language = python ]
{
    import iris
    st = iris.cls("%DeepSee.Utils")._BuildCube("HumidityCube", 0, 0)
    if not iris.cls("%SYSTEM.Status").IsOK(st): raise RuntimeError(iris.cls("%SYSTEM.Status").GetErrorText(st))
}

/// One weather ingest now: through the production when it runs (the WeatherService host), else the same steps inline.
/// Returns JSON text [{"location","mode","saved","alerts"}].
ClassMethod Refresh(source As %String = "", baseUrl As %String = "") As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    try:
        return iris.cls("CrunchCo.Humidity.WeatherService").Trigger()
    except Exception as e:
        print("weather: production not available (%s), ingesting inline" % e)
        out = []
        for m in json.loads(me.Fetch(source or iris.cls("CrunchCo.Config").WeatherSource(), baseUrl)):
            out.append(dict(json.loads(iris.cls("CrunchCo.Alert.HumidityService").Apply(m)), mode=json.loads(m)["mode"]))
        me.Rebuild()
        return json.dumps(out)
}

}
