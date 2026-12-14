/// GET /brief, GET /kpis and POST /issues/:uid/close (routed from CrunchCo.API.REST). Logic is Python (CrunchCo.Brief); this only maps HTTP.
Class CrunchCo.API.Today Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

ClassMethod Brief() As %Status
{
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ##class(CrunchCo.Brief).BriefJson(wh)
    Quit $$$OK
}

/// The Task 4 business KPIs as read from the SCO KPI framework.
ClassMethod Kpis() As %Status
{
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ..KpisJson(wh)
    Quit $$$OK
}

ClassMethod KpisJson(wh As %String) As %String [ Language = python ]
{
    import iris, json
    from urllib.parse import quote
    call = iris.cls("CrunchCo.Setup.Loader").Call
    num = lambda v: round(float(v), 2)
    f = ""
    if wh: f = "?kpiFilter=(warehouse,%s)" % quote(list(iris.sql.exec("SELECT name FROM SC_Data.Location WHERE uid=?", wh))[0][0])
    try: pct = num(json.loads(call("GET", "scbi/v1/kpi/values/ExpiringInventoryPct" + f))["values"][0]["value"])
    except Exception: pct = None  # SCO answers 500 for a slice without stock
    late = num(json.loads(call("GET", "scbi/v1/kpi/values/LateSalesOrders"))["values"][0]["value"])
    rev = json.loads(call("GET", "scbi/v1/kpi/values/RevenueByProduct?expandDimension=product"))["values"]
    total = num(json.loads(call("GET", "scbi/v1/kpi/values/RevenueByProduct"))["values"][0]["value"])
    cur = next((r[0] for r in iris.sql.exec("SELECT TOP 1 valueCurrency FROM SC_Data.SalesOrderLine WHERE valueCurrency IS NOT NULL")), "")
    return json.dumps({"expiringInventoryPct": pct, "lateSalesOrders": int(late), "revenueTotal": total, "currency": cur,
        "revenueByProduct": sorted(({"product": v["label"], "revenue": num(v["value"])} for v in rev), key=lambda x: (-x["revenue"], x["product"]))}, separators=(",", ":"))
}

/// Read-only pass-through to the SCO APIs the page reads, run as the Loader's SCO account, so a demo user needs no SCO API role
/// (SCO's scbi analytics role would also let it delete KPI definitions).
ClassMethod Sco(path As %String) As %Status
{
    Set q = $Get(%request.CgiEnvs("QUERY_STRING"))
    Set res = {}.%FromJSON(..ScoJson(path, q))
    Set %response.Status = res.status_" "_$case(res.status, 200:"OK", 403:"Forbidden", 404:"Not Found", :"Error")
    Write res.body
    Quit $$$OK
}

ClassMethod ScoJson(path As %String, query As %String) As %String [ Language = python ]
{
    import iris, json, re
    # whole-path match, letters and digits only in the variable part: this call runs with the Loader's account, so a path must not be able to leave these routes (encoded ".." included)
    if not re.fullmatch(r"scdata/v1/(issues|supplyshipments|suppliers)|scbi/v1/kpi/(values|definitions)/[A-Za-z0-9]+", path): return json.dumps({"status": 403, "body": json.dumps({"error": "not allowed"})})
    try: return json.dumps({"status": 200, "body": iris.cls("CrunchCo.Setup.Loader").Call("GET", path + ("?" + query if query else ""))})
    except RuntimeError as e:
        m = re.match(r"HTTP (\d+) GET [^:]*: (.*)", str(e), re.S)
        return json.dumps({"status": int(m.group(1)) if m else 502, "body": m.group(2) if m else json.dumps({"error": str(e)})})
}

/// Latest analysis SCO ran for an issue with its action scenarios, from SCO's Data API; 404 when there is none yet.
ClassMethod Analysis(uid As %String) As %Status
{
    Set res = {}.%FromJSON(..AnalysisJson(uid))
    Set %response.Status = $case(res.status, 200:"200 OK", 404:"404 Not Found", :"502 Bad Gateway")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

ClassMethod AnalysisJson(uid As %String) As %String [ Language = python ]
{
    import iris, json
    from urllib.parse import quote
    try: a = json.loads(iris.cls("CrunchCo.Setup.Loader").Call("GET", "scdata/v1/issues/" + quote(uid, safe=""))).get("latestAnalysis") or {}
    except RuntimeError as e: return json.dumps({"status": 404, "error": "unknown issue"} if str(e).startswith("HTTP 404") else {"status": 502, "error": str(e)[:200]})
    if not a.get("rootCauseAnalysis"): return json.dumps({"status": 404, "error": "no analysis yet"})
    opts = [{"number": int(s["optionNumber"]), "name": s["optionName"], "description": s.get("description", ""), "costImpact": float(s.get("costImpact") or 0), "timeImpact": float(s.get("timeImpact") or 0),
             "feasibility": int(s.get("feasibility") or 0), "recommended": bool(s.get("recommended"))} for s in a.get("scenarios") or []]
    return json.dumps({"status": 200, "issueId": uid, "analysisStatus": a.get("status"), "cause": a["rootCauseAnalysis"], "impact": a.get("impactAnalysis", ""), "recommendation": a.get("recommendation", ""),
                       "urgency": a.get("urgency"), "updated": a.get("lastUpdatedTime", ""), "options": sorted(opts, key=lambda o: o["number"])})
}

/// Body (optional): {"note": "...", "option": 1}: note up to 200 characters, option = number of the chosen option. 404 unknown issue, 409 not open.
ClassMethod Close(uid As %String) As %Status
{
    If ##class(CrunchCo.Setup.ResetState).Phase() = "data" { Set %response.Status = "503 Service Unavailable" Write {"error":"data reload in progress"}.%ToJSON() Quit $$$OK }
    Set note = "", option = ""
    If %request.Content '= "" {
        Try { Set body = ##class(%DynamicAbstractObject).%FromJSON(%request.Content) } Catch { Set body = "" }
        If '$isobject(body) || ('body.%IsA("%Library.DynamicObject")) { Set %response.Status = "400 Bad Request" Write {"error":"body must be a JSON object"}.%ToJSON() Quit $$$OK }
        Set note = body.note
        If $isobject(note) { Set %response.Status = "400 Bad Request" Write {"error":"note must be a string"}.%ToJSON() Quit $$$OK }
        Set option = body.option
        If $isobject(option) || (option '= "" && (option '? 1.2N)) { Set %response.Status = "400 Bad Request" Write {"error":"option must be a number"}.%ToJSON() Quit $$$OK }
    }
    Set res = {}.%FromJSON(##class(CrunchCo.Brief).CloseIssue(uid, note, $username, option))
    Set %response.Status = $case(res.status, 200:"200 OK", 400:"400 Bad Request", 404:"404 Not Found", 409:"409 Conflict", :"502 Bad Gateway")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

}
