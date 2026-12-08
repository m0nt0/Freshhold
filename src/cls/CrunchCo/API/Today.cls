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

/// Body (optional): {"note": "..."} up to 200 characters. 404 unknown issue, 409 not open.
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
    allowed = ("scdata/v1/issues", "scdata/v1/supplyshipments", "scdata/v1/suppliers", "scbi/v1/kpi/values/", "scbi/v1/kpi/definitions/")
    if ".." in path or not path.startswith(allowed): return json.dumps({"status": 403, "body": json.dumps({"error": "not allowed"})})
    try: return json.dumps({"status": 200, "body": iris.cls("CrunchCo.Setup.Loader").Call("GET", path + ("?" + query if query else ""))})
    except RuntimeError as e:
        m = re.match(r"HTTP (\d+) GET [^:]*: (.*)", str(e), re.S)
        return json.dumps({"status": int(m.group(1)) if m else 502, "body": m.group(2) if m else json.dumps({"error": str(e)})})
}

ClassMethod Close(uid As %String) As %Status
{
    Set note = ""
    If %request.Content '= "" {
        Try { Set body = ##class(%DynamicAbstractObject).%FromJSON(%request.Content) } Catch { Set body = "" }
        If '$isobject(body) || ('body.%IsA("%Library.DynamicObject")) { Set %response.Status = "400 Bad Request" Write {"error":"body must be a JSON object"}.%ToJSON() Quit $$$OK }
        Set note = body.note
        If $isobject(note) { Set %response.Status = "400 Bad Request" Write {"error":"note must be a string"}.%ToJSON() Quit $$$OK }
    }
    Set res = {}.%FromJSON(##class(CrunchCo.Brief).CloseIssue(uid, note, $username))
    Set %response.Status = $case(res.status, 200:"200 OK", 400:"400 Bad Request", 404:"404 Not Found", 409:"409 Conflict", :"502 Bad Gateway")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

}
