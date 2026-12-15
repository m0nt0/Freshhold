/// /api/crunchco/v1/humidity/...  (forwarded from CrunchCo.API.REST)
Class CrunchCo.API.Humidity Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/readings" Method="POST" Call="PostReadings"/>
<Route Url="/readings" Method="GET" Call="GetReadings"/>
<Route Url="/status" Method="GET" Call="GetStatus"/>
<Route Url="/forecast" Method="GET" Call="GetForecast"/>
<Route Url="/refresh" Method="POST" Call="PostRefresh"/>
</Routes>
}

ClassMethod Fail(code As %String, msg As %String) As %Status
{
    Set %response.Status = code
    Write {"error":(msg)}.%ToJSON()
    Quit $$$OK
}

/// Only users who may insert readings (SQL privilege) can post them or run an ingest: the demo account cannot.
ClassMethod CanWrite() As %Boolean
{
    Quit $System.SQL.Security.CheckPrivilege($Username, 1, "CrunchCo_Data.HumidityReading", "i", "SC")
}

/// While the data is reloaded nothing may be written.
ClassMethod Reloading() As %Boolean
{
    Quit ##class(CrunchCo.Setup.ResetState).Phase() = "data"
}

ClassMethod PostReadings() As %Status
{
    If ..Reloading() Return ..Fail("503 Service Unavailable","data reload in progress")
    If '..CanWrite() Return ..Fail("403 Forbidden","not allowed")
    Try {
        Set body = ##class(%DynamicAbstractObject).%FromJSON(%request.Content)
    } Catch { Return ..Fail("400 Bad Request","invalid JSON body") }
    If $isobject(body),body.%IsA("%Library.DynamicObject") { Set arr = [] Do arr.%Push(body) Set body = arr }
    Set res = ##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Alert.HumidityService).Ingest(body.%ToJSON()))
    If res.%IsDefined("error") { Return ..Fail("400 Bad Request",res.error) }
    Set %response.Status = "201 Created"
    Write res.%ToJSON()
    Quit $$$OK
}

ClassMethod GetReadings() As %Status
{
    Set loc = $get(%request.Data("location",1)), hours = $get(%request.Data("hours",1),24)
    If loc="" Quit ..Fail("400 Bad Request","location is required")
    If hours'?1.N||(hours<1)||(hours>720) Quit ..Fail("400 Bad Request","hours must be an integer 1..720")
    If '##class(CrunchCo.Alert.HumidityService).Zone(loc) Quit ..Fail("404 Not Found","unknown location")
    Write ..ReadingsJson(loc,hours)
    Quit $$$OK
}

ClassMethod ReadingsJson(loc As %String, hours As %Integer) As %String
{
    Set h = $zdatetimeh(##class(CrunchCo.Config).AsOf(),3), s = ($p(h,",",1)*86400)+($p(h,",",2)\1)-(hours*3600)
    Set cutoff = $zdatetime((s\86400)_","_(s#86400),3,1)
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT ts,relativeHumidity,temperature FROM CrunchCo_Data.HumidityReading WHERE location=? AND ts>=? ORDER BY ts",loc,cutoff)
    Set out = []
    While rs.%Next() { Do out.%Push({"ts":($tr(rs.%GetData(1)," ","T")_"Z"),"relativeHumidity":(+rs.%GetData(2)),"temperature":(rs.%GetData(3))}) }
    Quit out.%ToJSON()
}

/// Weather forecast of one warehouse (all warehouses when warehouse is omitted): next hours h (1..168, default 72), thresholds, peak, spell, open issue.
ClassMethod GetForecast() As %Status
{
    Set hours = $get(%request.Data("hours",1),72)
    If hours'?1.N||(hours<1)||(hours>168) Quit ..Fail("400 Bad Request","hours must be an integer 1..168")
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ##class(CrunchCo.Humidity.Weather).Forecast(wh,hours)
    Quit $$$OK
}

/// One weather ingest now (the WeatherService host); returns [{"location","mode","saved","alerts"}].
ClassMethod PostRefresh() As %Status
{
    If ..Reloading() Return ..Fail("503 Service Unavailable","data reload in progress")
    If '..CanWrite() Return ..Fail("403 Forbidden","not allowed")
    Try { Write ##class(CrunchCo.Humidity.Weather).Refresh() } Catch ex { Return ..Fail("500 Internal Server Error",ex.DisplayString()) }
    Quit $$$OK
}

ClassMethod GetStatus() As %Status
{
    If '##class(CrunchCo.API.Warehouse).CheckParam(.wh) Quit $$$OK
    Write ..StatusJson(wh)
    Quit $$$OK
}

ClassMethod StatusJson(wh As %String) As %String
{
    Set out = [], svc = "CrunchCo.Alert.HumidityService"
    Set args = (wh'="")
    Set:args args(1) = wh
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT l.uid,l.name,l.maxHumidity,l.region,w.name FROM SC_Data.Location l LEFT JOIN SC_Data.Location w ON w.uid=l.region WHERE l.maxHumidity IS NOT NULL"_$select(wh="":"",1:" AND l.region=?")_" ORDER BY l.name",args...)
    While rs.%Next() {
        Set uid = rs.%GetData(1), max = rs.%GetData(3), z = {"locationId":(uid),"locationName":(rs.%GetData(2)),"maxHumidity":(+max),"warehouseId":(rs.%GetData(4)),"warehouseName":(rs.%GetData(5))}
        Set r = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 1 ts,relativeHumidity,temperature FROM CrunchCo_Data.HumidityReading WHERE location=? ORDER BY ts DESC, ID DESC",uid)
        Set open = $classmethod(svc,"OpenIssue",uid), state = "ok"
        If r.%Next() {
            Set rh = +r.%GetData(2)
            Set z.lastReading = {"ts":($tr(r.%GetData(1)," ","T")_"Z"),"relativeHumidity":(rh),"temperature":(r.%GetData(3))}
            If rh>=(0.9*max) { Set state = "warning" }
        } Else { Set z.lastReading = "" }
        If open'="" { Set state = "alert" }
        Set z.state = state, z.openIssueId = open
        Do out.%Push(z)
    }
    Quit out.%ToJSON()
}

}
