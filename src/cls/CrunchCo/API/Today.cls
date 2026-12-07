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
