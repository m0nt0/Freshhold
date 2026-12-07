/// Routes under /api/crunchco/v1/inventory
Class CrunchCo.API.Inventory Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/next-expiring" Method="GET" Call="NextExpiring"/>
<Route Url="/expiry-summary" Method="GET" Call="Summary"/>
</Routes>
}

/// Optional integer query param in [min,max]; sets err on invalid input.
ClassMethod IntParam(name As %String, def As %Integer, min As %Integer, max As %Integer, Output err As %String) As %Integer
{
    Set err = "", v = %request.Get(name,"")
    If v="" Quit def
    If v'?1.N && (v'?1"-"1.N) { Set err = name_" must be an integer" Quit def }
    If (v<min)||(v>max) { Set err = name_" must be between "_min_" and "_max Quit def }
    Quit +v
}

ClassMethod Fail(msg As %String) As %Status
{
    Set %response.Status = "400 Bad Request"
    Write {"error":(msg)}.%ToJSON()
    Quit $$$OK
}

ClassMethod NextExpiring() As %Status
{
    Set days = ..IntParam("days",30,0,3650,.e1), limit = ..IntParam("limit",50,1,1000,.e2)
    If e1'="" Quit ..Fail(e1)
    If e2'="" Quit ..Fail(e2)
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ##class(CrunchCo.Inventory.Expiry).NextExpiringJson(days,limit,%request.Get("location",""),%request.Get("product",""),wh)
    Quit $$$OK
}

/// GET /api/crunchco/v1/lots/next (routed from CrunchCo.API.REST)
ClassMethod NextLot() As %Status
{
    Set minDays = ..IntParam("minDays",21,0,365,.e1)
    If e1'="" Quit ..Fail(e1)
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Set j = ##class(CrunchCo.Inventory.Expiry).NextLotJson(%request.Get("item",""),%request.Get("asOf",""),minDays,wh,%request.Get("quantity",""))
    Set o = {}.%FromJSON(j)
    If o.error'="" {
        Set %response.Status = $case(o.status,404:"404 Not Found",:"400 Bad Request")
        Set j = {"error":(o.error)}.%ToJSON()
    }
    Write j
    Quit $$$OK
}

ClassMethod Summary() As %Status
{
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ##class(CrunchCo.Inventory.Expiry).SummaryJson(wh)
    Quit $$$OK
}

}
