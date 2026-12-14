/// POST /demo/presence and POST /demo/reset (routed from CrunchCo.API.REST): the public demo's "Reset demo data". 404 unless FRESHHOLD_DAILY_RESET=1.
/// The request only writes a flag; CrunchCo.Setup.ResetService starts the reload (see CrunchCo.Setup.ResetState).
Class CrunchCo.API.Demo Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

/// The tab id of the body; "" after answering the error itself.
ClassMethod Tab(Output force As %Boolean) As %String
{
    If '##class(CrunchCo.Setup.ResetState).Enabled() { Set %response.Status = "404 Not Found" Write {"error":"not the public demo"}.%ToJSON() Quit "" }
    Set tab = "", force = 0
    Try { Set body = ##class(%DynamicAbstractObject).%FromJSON(%request.Content), tab = body.tab, force = (body.%GetTypeOf("force") = "boolean") && body.force } Catch { }
    If $isobject(tab) || '$match(tab, "^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$") { Set %response.Status = "400 Bad Request" Write {"error":"tab must be a UUID"}.%ToJSON() Quit "" }
    Quit tab
}

ClassMethod Presence() As %Status
{
    Set tab = ..Tab()
    If tab '= "" Write ##class(CrunchCo.Setup.ResetState).Presence(tab)
    Quit $$$OK
}

ClassMethod Reset() As %Status
{
    Set tab = ..Tab(.force)
    If tab = "" Quit $$$OK
    Set res = {}.%FromJSON(##class(CrunchCo.Setup.ResetState).Request(tab, force))
    Set %response.Status = $case(res.status, 202:"202 Accepted", :"409 Conflict")
    Do res.%Remove("status")
    Write res.%ToJSON()
    Quit $$$OK
}

}
