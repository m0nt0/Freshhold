/// Indoor sensor zone rule (throwaway zone CC-TEST-HUM, max 60) and the weather pipeline (throwaway warehouse CC-TEST-WH, no
/// coordinates so the weather fetch ignores it). Removes the test locations, readings and issues afterwards. Runs on both datasets.
Class CrunchCo.Tests.Humidity Extends %UnitTest.TestCase
{

Parameter Loc = "CC-TEST-HUM";

Parameter Wh = "CC-TEST-WH";

Method OnBeforeAllTests() As %Status
{
    Do ..Clean()
    Do ##class(CrunchCo.Setup.Loader).Call("POST","scdata/v1/locations",{"uid":(..#Loc),"name":"Test Zone","type":"zone","maxHumidity":60}.%ToJSON())
    Do ##class(CrunchCo.Setup.Loader).Call("POST","scdata/v1/locations",{"uid":(..#Wh),"name":"Test Warehouse","type":"warehouse"}.%ToJSON())
    Quit $$$OK
}

Method OnAfterAllTests() As %Status
{
    Do ..Clean()
    Do ##class(CrunchCo.Humidity.Weather).Rebuild()
    Quit $$$OK
}

/// Remove the test warehouse readings and issues (between tests).
ClassMethod Reset()
{
    Set loc = ..#Wh
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT uid FROM SC_Data.Issue WHERE impactedObjectId=?",loc)
    While rs.%Next() { Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/issues/"_rs.%GetData(1)) }
    &sql(DELETE FROM CrunchCo_Data.HumidityReading WHERE location=:loc)
}

ClassMethod Clean()
{
    For loc = ..#Loc,..#Wh {
        Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT uid FROM SC_Data.Issue WHERE impactedObjectId=?",loc)
        While rs.%Next() { Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/issues/"_rs.%GetData(1)) }
        &sql(DELETE FROM CrunchCo_Data.HumidityReading WHERE location=:loc)
        If ##class(CrunchCo.Alert.HumidityService).Zone(loc) { Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/locations/"_loc) }
    }
}

/// Business time (Config.AsOf) as seconds.
ClassMethod Now() As %Integer
{
    Set h = $zdatetimeh(##class(CrunchCo.Config).AsOf(),3)
    Quit ($p(h,",",1)*86400)+($p(h,",",2)\1)
}

ClassMethod Ts(s As %Integer) As %String
{
    Quit $zdatetime((s\86400)_","_(s#86400),3,1)
}

/// Post n sensor readings at rh, one minute apart, continuing after the previous Post (clock starts 2h before the business date AsOf).
ClassMethod Post(n, rh) As %DynamicObject
{
    If '$data(^||T) { Set ^||T = ..Now()-7200 }
    Set arr = []
    For i=1:1:n {
        Set ^||T = ^||T+60
        Do arr.%Push({"location":(..#Loc),"sensorId":"T","ts":(..Ts(^||T)),"relativeHumidity":(rh)})
    }
    Quit ##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Alert.HumidityService).Ingest(arr.%ToJSON()))
}

/// Weather message for the test warehouse: one point per hour after the business time with the given humidity values; applied
/// inline (save + evaluate). Returns the parsed result.
ClassMethod Wx(values As %DynamicArray) As %DynamicObject
{
    Set rows = [], t = ..Now(), it = values.%GetIterator()
    While it.%GetNext(.i,.v) { Do rows.%Push([(..#Wh),"T",(..Ts(t+((i+1)*3600)-(t#3600))),(v),20,1]) }
    Quit ##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Alert.HumidityService).Apply({"source":"weather","mode":"test","rows":(rows)}.%ToJSON()))
}

ClassMethod Open(loc = {..#Loc}) As %String
{
    Quit ##class(CrunchCo.Alert.HumidityService).OpenIssue(loc)
}

ClassMethod Count(loc) As %Integer
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) FROM SC_Data.Issue WHERE impactedObjectId=? AND uid %STARTSWITH 'CC-HUM-'",loc)
    Do rs.%Next()
    Quit rs.%GetData(1)
}

/// HTTP to the crunchco API; returns status code, parsed body in out.
ClassMethod Http(method, path, body = "", ByRef out) As %Integer
{
    Set r = ##class(%Net.HttpRequest).%New()
    Set r.Server = "localhost", r.Port = 52773, r.Username = "_SYSTEM", r.Password = "SYS", r.ContentType = "application/json"
    If body'="" Do r.EntityBody.Write(body)
    Do r.Send(method,"/api/crunchco/v1/humidity"_path)
    Set out = ##class(%DynamicAbstractObject).%FromJSON(r.HttpResponse.Data.Read(10000000))
    Quit r.HttpResponse.StatusCode
}

ClassMethod State() As %String
{
    Do ..Http("GET","/status",,.o)
    Set it = o.%GetIterator()
    While it.%GetNext(.k,.z) { If z.locationId=..#Loc Quit }
    Quit z.state
}

Method TestLifecycle()
{
    Kill ^||T
    Do ..Post(2,70)
    Do $$$AssertEquals(..Open(),"","N-1 readings above threshold: no issue")
    Do $$$AssertEquals(..Post(1,70).alerts.%Size(),1,"Nth consecutive reading creates one alert")
    Set first = ..Open()
    Do $$$AssertNotEquals(first,"","open issue exists")
    Do $$$AssertEquals(..State(),"alert","status: alert")
    Do ..Post(2,80)
    Do $$$AssertEquals(..Open(),first,"more excursion readings: same issue")
    Do $$$AssertEquals(##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Alert.HumidityService).Evaluate(..#Loc)).action,"none","repeated evaluation is a no-op")
    Do $$$AssertEquals(..Count(..#Loc),1,"exactly one issue row")
    Do ..Post(2,50)
    Do $$$AssertEquals(..Open(),first,"2 normal readings do not close")
    Do ..Post(1,50)
    Do $$$AssertEquals(..Open(),"","3 normal readings close the issue")
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT status FROM SC_Data.Issue WHERE uid=?",first)
    Do rs.%Next()
    Do $$$AssertEquals(rs.%GetData(1),"closed","issue status closed")
    Do $$$AssertEquals(..State(),"ok","status: ok")
    Do ..Post(1,57)
    Do $$$AssertEquals(..State(),"warning","status: warning at >= 90% of max (57 vs 60)")
}

Method TestReadingsEndpoint()
{
    Do ..Post(1,50)
    Set code = ..Http("GET","/readings?location="_..#Loc_"&hours=24",,.o)
    Do $$$AssertEquals(code,200)
    Do $$$AssertTrue(o.%Size()>0,"returns readings")
    Do $$$AssertTrue(o.%Get(0).ts']o.%Get(o.%Size()-1).ts,"ascending")
    Do $$$AssertEquals(..Http("GET","/readings?location="_..#Loc_"&hours=0",,.o),400,"hours 0 -> 400")
    Do $$$AssertEquals(..Http("GET","/readings?location="_..#Loc_"&hours=721",,.o),400,"hours 721 -> 400")
    Do $$$AssertEquals(..Http("GET","/readings?hours=5",,.o),400,"missing location -> 400")
}

Method TestValidation()
{
    Set b = "{""location"":"""_..#Loc_""",""sensorId"":""T"",""relativeHumidity"":"
    Do $$$AssertEquals(..Http("POST","/readings",b_"150}",.o),400,"rh 150")
    Do $$$AssertEquals(..Http("POST","/readings",b_"""abc""}",.o),400,"rh string")
    Do $$$AssertEquals(..Http("POST","/readings",b_"-1}",.o),400,"rh negative")
    Do $$$AssertEquals(..Http("POST","/readings","{""location"":""NOPE"",""sensorId"":""T"",""relativeHumidity"":50}",.o),400,"unknown location")
    Do $$$AssertEquals(..Http("POST","/readings",b_"50,""ts"":""yesterday""}",.o),400,"bad ts")
    Do $$$AssertEquals(..Http("POST","/readings","not json",.o),400,"bad json")
    Set big = [], one = {"location":(..#Loc),"sensorId":"T","relativeHumidity":50}
    For i=1:1:1001 { Do big.%Push(one) }
    Do $$$AssertEquals(..Http("POST","/readings",big.%ToJSON(),.o),400,">1000 items")
    Do $$$AssertTrue(o.%IsDefined("error"),"error body")
    Do $$$AssertEquals(..Http("POST","/readings",b_"50}",.o),201,"valid single object accepted")
}

ClassMethod ParseJson() As %String [ Language = python ]
{
    import iris, json
    from datetime import datetime
    p = {"hourly": {"time": ["2026-12-12T00:00", "2026-12-12T01:00", "2026-12-12T02:00", "2026-12-12T03:00"], "relative_humidity_2m": [70, None, 90, 95], "temperature_2m": [1.5, 2, None, 3]}}
    d = lambda h, m: datetime(2026, 12, 12, h, m)
    W = iris.cls("CrunchCo.Humidity.Weather")
    return json.dumps([W.Parse(p, d(0, 30), d(2, 30), d(1, 0)), W.Parse(p, d(1, 0), d(1, 0), d(1, 0), 3600)])
}

ClassMethod SpellJson() As %String [ Language = python ]
{
    import iris, json
    pts = [("a", 70), ("b", 86), ("c", 84), ("d", 90), ("e", 97), ("f", 88), ("g", 60)]
    return json.dumps(list(iris.cls("CrunchCo.Alert.HumidityService").Spell(pts, 85)))
}

/// Open-Meteo payload: null points are skipped, only the window is kept, the forecast flag follows the business time, a shift moves the points.
Method TestParse()
{
    Do $$$AssertEquals(..ParseJson(),"[[[""2026-12-12 02:00:00"", 90, null, 1]], [[""2026-12-12 01:00:00"", 70, 1.5, 0]]]")
}

/// The spell is the run of points >= threshold around the peak, not the earlier isolated one.
Method TestSpell()
{
    Do $$$AssertEquals(..SpellJson(),"[4, 3, 5]")
}

Method TestThresholdsFromKpi()
{
    Do $$$AssertEquals(##class(CrunchCo.Alert.HumidityService).Thresholds(),"[75.0, 85.0]","thresholds read from the KPI definition")
}

/// Raise at the warning level (85), keep one issue per spell, refresh its text, keep it between 75 and 85, close below 75.
Method TestWeatherIssue()
{
    Do ..Reset()
    Do ..Wx([60,62,64])
    Do $$$AssertEquals(..Open(..#Wh),"","peak below the warning threshold: no issue")
    Set r = ..Wx([60,80,90,92,70])
    Do $$$AssertEquals(r.alerts.%Get(0).action,"created","peak 92 >= 85 creates an issue")
    Set first = ..Open(..#Wh)
    Do $$$AssertNotEquals(first,"","open issue exists")
    Do $$$AssertEquals(r.mode,"test","mode travels through the pipeline")
    Do $$$AssertEquals(..Wx([60,80,90,92,70]).alerts.%Size(),0,"same forecast: no new action")
    Set r = ..Wx([60,80,90,97,70])
    Do $$$AssertEquals(r.alerts.%Get(0).action,"refreshed","higher peak refreshes the open issue")
    Do $$$AssertEquals(..Open(..#Wh),first,"same issue id")
    Do $$$AssertEquals(..Count(..#Wh),1,"exactly one issue row for the spell")
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT description,issueData FROM SC_Data.Issue WHERE uid=?",first)
    Do rs.%Next()
    Do $$$AssertTrue(rs.%GetData(1)["peak 97%","description names the peak")
    Do $$$AssertTrue(rs.%GetData(1)["2 h","description names the hours above threshold")
    Do $$$AssertTrue(rs.%GetData(2)["At risk:","issueData lists the products at risk")
    Do $$$AssertEquals(..Wx([60,80,78,77,76]).alerts.%Size(),0,"between watching and warning: issue stays open")
    Do $$$AssertEquals(..Open(..#Wh),first,"still open at 78")
    Set r = ..Wx([60,70,72,71,65])
    Do $$$AssertEquals(r.alerts.%Get(0).action,"closed","peak below the watching threshold closes the issue")
    Do $$$AssertEquals(..Open(..#Wh),"","no open issue")
    Do $$$AssertEquals(..Count(..#Wh),1,"still one issue row")
    Set r = ..Wx([60,90,91,70])
    Do $$$AssertEquals(..Count(..#Wh),2,"a later spell is a new issue")
    Do ##class(CrunchCo.Humidity.Weather).Rebuild()
}

Method TestKpiValue()
{
    Do ..Reset()
    Do ..Wx([60,91,88,70])
    Do ##class(CrunchCo.Humidity.Weather).Rebuild()
    Set txt = ##class(CrunchCo.Setup.Loader).Call("GET","scbi/v1/kpi/values/WarehouseHumidityPeak72h?expandDimension=warehouse")
    Set it = ##class(%DynamicAbstractObject).%FromJSON(txt).values.%GetIterator(), found = 0
    While it.%GetNext(.k,.v) { If v.label="Test Warehouse" { Set found = 1  Do $$$AssertEquals(v.value,91,"KPI value = peak RH of the next 72 h") } }
    Do $$$AssertTrue(found,"test warehouse present in kpi/values with expandDimension=warehouse")
    Do ..Reset()
}

/// A network failure (unreachable BaseUrl) falls back to the recorded fixture; "recorded" never touches the network.
Method TestFallbackToRecorded()
{
    Set wh = ##class(CrunchCo.Humidity.Weather).Fetch("live","http://127.0.0.1:1/v1/forecast")
    Set it = ##class(%DynamicAbstractObject).%FromJSON(wh).%GetIterator(), n = 0
    While it.%GetNext(.k,.m) { Set m = ##class(%DynamicAbstractObject).%FromJSON(m), n = n+1  Do $$$AssertEquals(m.mode,"recorded","bad BaseUrl -> recorded: "_m.rows.%Get(0).%Get(0))  Do $$$AssertTrue(m.rows.%Size()>=72,"at least 72 hourly points") }
    Do $$$AssertTrue(n>0,"one message per warehouse with coordinates")
    Set rec = ##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Humidity.Weather).Fetch("recorded"))
    Do $$$AssertEquals(rec.%Size(),n,"recorded source: same warehouses")
    Set m = ##class(%DynamicAbstractObject).%FromJSON(rec.%Get(0))
    Do $$$AssertTrue(m.rows.%Get(0).%Get(2)']##class(CrunchCo.Config).AsOf(),"window starts before the business time")
    Do $$$AssertTrue(m.rows.%Get(m.rows.%Size()-1).%Get(2)]##class(CrunchCo.Config).AsOf(),"window reaches into the future")
}

/// Official dataset: the recorded forecast of Harrisburg peaks at 98 % on 2026-12-14 (real Open-Meteo data), a spell opens an issue.
Method TestOfficialForecast()
{
    If ##class(CrunchCo.Config).Dataset()'="official" { Do $$$LogMessage("skipped: demo dataset")  Quit }
    Set code = ..Http("GET","/forecast?warehouse=LOC-WARE-001",,.o)
    Do $$$AssertEquals(code,200)
    Do $$$AssertEquals(o.peak,98,"peak in the next 72 h")
    Do $$$AssertEquals(o.state,"alert")
    Do $$$AssertEquals(o.spell.hoursAbove,22,"spell hours")
    Do $$$AssertNotEquals(o.openIssueId,"","open issue")
}

Method TestForecastEndpoint()
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 1 location FROM CrunchCo_Data.HumidityReading WHERE source='weather' AND location<>? ORDER BY location",..#Wh)
    Do rs.%Next()
    Set wh = rs.%GetData(1)
    Do $$$AssertEquals(..Http("GET","/forecast?warehouse="_wh_"&hours=48",,.o),200)
    Do $$$AssertEquals(o.warehouseId,wh)
    Do $$$AssertEquals(o.thresholds.watching,75)
    Do $$$AssertEquals(o.thresholds.warning,85)
    Do $$$AssertTrue(o.points.%Size()'>48&&(o.points.%Size()>0),"at most 48 hourly points")
    Do $$$AssertTrue(o.points.%Get(0).ts]##class(CrunchCo.Config).AsOf()||1,"points carry ts")
    Do $$$AssertEquals(..Http("GET","/forecast?warehouse=NOPE",,.o),404,"unknown warehouse")
    Do $$$AssertEquals(..Http("GET","/forecast?hours=0",,.o),400,"hours 0")
    Do $$$AssertEquals(..Http("GET","/forecast",,.o),200,"all warehouses")
    Do $$$AssertTrue(o.%IsA("%Library.DynamicArray"),"array without the warehouse parameter")
}

/// POST /humidity/refresh runs one ingest through the production (live, or recorded when offline) and is idempotent.
Method TestRefreshEndpoint()
{
    Set code = ..Http("POST","/refresh","{}",.o)
    Do $$$AssertEquals(code,200)
    Do $$$AssertTrue(o.%Size()>0,"one result per warehouse")
    Do $$$AssertTrue(o.%Get(0).saved>=72,"readings saved")
    Set loc = ##class(%SQL.Statement).%ExecDirect(,"SELECT location, COUNT(*) c FROM CrunchCo_Data.HumidityReading WHERE source='weather' AND location<>? GROUP BY location",..#Wh)
    Do loc.%Next()
    Set c1 = loc.c
    Do ..Http("POST","/refresh","{}",.o)
    Set loc = ##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) c FROM CrunchCo_Data.HumidityReading WHERE source='weather' AND location=?",loc.location)
    Do loc.%Next()
    Do $$$AssertEquals(loc.c,c1,"a second refresh replaces the points, no duplicates")
}

}
