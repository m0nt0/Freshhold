/// GET /brief, GET /page, GET /kpis, POST /issues/:uid/close and POST /issues/:uid/reopen (routed from CrunchCo.API.REST). Logic is Python (CrunchCo.Brief); this only maps HTTP.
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

/// Everything the page shows besides the brief, in one answer.
ClassMethod Page() As %Status
{
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ..PageJson(wh)
    Quit $$$OK
}

/// One key per part; a part that fails is left out and its message goes in "errors", so the other sections still show.
ClassMethod PageJson(wh As %String) As %String [ Language = python ]
{
    import iris, json
    W, H, E = iris.cls("CrunchCo.API.Warehouse"), iris.cls("CrunchCo.API.Humidity"), iris.cls("CrunchCo.Inventory.Expiry")
    kpi = lambda p: json.loads(iris.cls("CrunchCo.Setup.Loader").Kpi(p))
    total = lambda k: kpi("values/" + k)["values"][0]["value"]
    cols = ["uid", "status", "severity", "description", "triggerType", "triggerObjectId", "impactedObjectType", "impactedObjectId"]
    live = "status IN ('open','workflow')"
    parts = {
        "warehouses": W.ListJson,
        "status": lambda: H.StatusJson(""),
        "readings": lambda: json.dumps({z["locationId"]: [r["relativeHumidity"] for r in json.loads(H.ReadingsJson(z["locationId"], 24))] for z in json.loads(H.StatusJson(wh))}),
        "forecast": lambda: iris.cls("CrunchCo.Humidity.Weather").Forecast("", 72),
        "issues": lambda: json.dumps([dict(zip(cols, r)) for r in iris.sql.exec("SELECT %s FROM SC_Data.Issue WHERE %s ORDER BY ID" % (",".join(cols), live))]),
        "ships": lambda: json.dumps({u: {"supplier": n or s, "wh": w} for u, n, s, w in iris.sql.exec("SELECT s.uid, p.name, s.supplierId, s.destinationLocationId FROM SC_Data.SupplyShipment s"
            " LEFT JOIN SC_Data.Supplier p ON p.uid=s.supplierId WHERE s.uid IN (SELECT impactedObjectId FROM SC_Data.Issue WHERE impactedObjectType='SupplyShipment' AND %s)" % live)}),
        "lots": lambda: E.NextExpiringJson(90, 1000, "", "", ""),
        "summary": lambda: E.SummaryJson(wh),
        "suppliers": lambda: W.SuppliersJson(wh),
        "net": lambda: json.dumps({"late": total("SupplierLateDeliveryRate"), "fill": total("SupplierFillRate"), "transit": total("SupplierInTransitRate")}),
        "defs": lambda: json.dumps({k: kpi("definitions/" + d) for k, d in (("late", "SupplierLateDeliveryRate"), ("delay", "SupplierAvgDelayDays"), ("fill", "SupplierFillRate"),
            ("exp", "ExpiringInventoryPct"), ("lso", "LateSalesOrders"))}),
        "kpis": lambda: iris.cls(__name__).KpisJson(wh),
        "transit": lambda: iris.cls("CrunchCo.API.InTransit").Json(wh),
        "tracking": iris.cls("CrunchCo.Tracking.Simulator").ClockJson}
    out, errors = [], {}
    for k, f in parts.items():
        try: out.append('"%s":%s' % (k, f()))
        except Exception as e: errors[k] = str(e)[:200]
    return "{%s}" % ",".join(out + ['"errors":' + json.dumps(errors)])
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
    get = iris.cls("CrunchCo.Setup.Loader").Kpi
    num = lambda v: round(float(v), 2)
    f = ""
    if wh: f = "?kpiFilter=(warehouse,%s)" % quote(list(iris.sql.exec("SELECT name FROM SC_Data.Location WHERE uid=?", wh))[0][0])
    try: pct = num(json.loads(get("values/ExpiringInventoryPct" + f))["values"][0]["value"])
    except Exception: pct = None  # SCO answers 500 for a slice without stock
    late = num(json.loads(get("values/LateSalesOrders"))["values"][0]["value"])
    rev = json.loads(get("values/RevenueByProduct?expandDimension=product"))["values"]
    total = num(json.loads(get("values/RevenueByProduct"))["values"][0]["value"])
    cur = next((r[0] for r in iris.sql.exec("SELECT TOP 1 valueCurrency FROM SC_Data.SalesOrderLine WHERE valueCurrency IS NOT NULL")), "")
    return json.dumps({"expiringInventoryPct": pct, "lateSalesOrders": int(late), "revenueTotal": total, "currency": cur,
        "revenueByProduct": sorted(({"product": v["label"], "revenue": num(v["value"])} for v in rev), key=lambda x: (-x["revenue"], x["product"]))}, separators=(",", ":"))
}

/// Read-only pass-through to a few SCO APIs, run as the Loader's SCO account, so a demo user needs no SCO API role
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

/// Latest analysis SCO ran for an issue with its action scenarios; 404 when there is none yet. An option has "order": true when Sam's yes on it creates a purchase order in SCO (the feasible "Reorder from <supplier>", see Brief.CloseIssue).
ClassMethod Analysis(uid As %String) As %Status
{
    Set res = {}.%FromJSON(..AnalysisJson(uid))
    Set %response.Status = $case(res.status, 200:"200 OK", :"404 Not Found")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

/// Embedded SQL: the demo user has no right on SCO's analysis table. Read without a lock: SCO may be writing it.
ClassMethod AnalysisJson(uid As %String) As %String
{
    Set id = ""
    &sql(SELECT ID INTO :id FROM SC_Data.Issue WHERE uid = :uid)
    If id = "" Quit {"status":404,"error":"unknown issue"}.%ToJSON()
    Set run = ""
    &sql(SELECT TOP 1 ID INTO :run FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :id ORDER BY runSequence DESC)
    Set a = $select(run="":"", 1:##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(run, 0))
    If '$isobject(a) || (a.rootCauseAnalysis = "") Quit {"status":404,"error":"no analysis yet"}.%ToJSON()
    For i = 1:1:a.scenarios.Count() { Set s = a.scenarios.GetAt(i), byNumber(+s.optionNumber) = s }
    Set options = [], n = ""
    For { Set n = $order(byNumber(n), 1, s) Quit:n=""
        Do options.%Push({"number":(n),"name":(s.optionName),"description":(s.description),"costImpact":(+s.costImpact),"timeImpact":(+s.timeImpact),"feasibility":(+s.feasibility)}.%Set("recommended",''s.recommended,"boolean").%Set("order",($extract(s.optionName,1,13)="Reorder from ")&&(+s.feasibility>1),"boolean")) }
    Quit {"status":200,"issueId":(uid),"analysisStatus":(a.status),"cause":(a.rootCauseAnalysis),"impact":(a.impactAnalysis),"recommendation":(a.recommendation),"urgency":(a.urgency),"updated":($translate(a.lastUpdatedTime," ","T")_"Z"),"options":(options)}.%ToJSON()
}

/// Body (optional): {"note": "...", "option": 1}: note up to 200 characters, option = number of the chosen option. 404 unknown issue, 409 not open, being closed already, or the data changed since SCO prepared a reorder option. Answer 200 has "order" (the purchase order number) when the choice created one.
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

/// Takes back a close made from the page. No body. 404 unknown issue, 409 not closed from the page, being changed already, or a newer open issue about the same thing.
/// Answer 200 has "orderRemoved" when the decision had created a purchase order.
ClassMethod Reopen(uid As %String) As %Status
{
    If ##class(CrunchCo.Setup.ResetState).Phase() = "data" { Set %response.Status = "503 Service Unavailable" Write {"error":"data reload in progress"}.%ToJSON() Quit $$$OK }
    Set res = {}.%FromJSON(##class(CrunchCo.Brief).ReopenIssue(uid, $username))
    Set %response.Status = $case(res.status, 200:"200 OK", 404:"404 Not Found", 409:"409 Conflict", :"502 Bad Gateway")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

}
