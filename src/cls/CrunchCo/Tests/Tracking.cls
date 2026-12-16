/// The simulated tracking provider: the pure State() function, the Brief's "Unload" card and tracked-position text, and (Freshhold dataset) the rounds, the POST /shipments/:uid/simulate codes, the
/// reload leaving no tracking row behind, a shipment of another provider left alone. On the official dataset the simulator writes nothing and answers 404.
Class CrunchCo.Tests.Tracking Extends %UnitTest.TestCase
{

/// HTTP as a given user (the tracking POST must work for sam, who has no SCO write role).
ClassMethod Http(user As %String, method As %String, path As %String, body As %String = "", Output out) As %Integer
{
    Set r = ##class(%Net.HttpRequest).%New()
    Set r.Server = "localhost", r.Port = 52773, r.Username = user, r.Password = $select(user="sam":"sam",1:"SYS"), r.ContentType = "application/json"
    If body'="" Do r.EntityBody.Write(body)
    Do r.Send(method,"/api/crunchco/v1/"_path)
    Set txt = r.HttpResponse.Data.Read(10000000)
    Set out = $select(txt="":"",1:##class(%DynamicAbstractObject).%FromJSON(txt))
    Quit r.HttpResponse.StatusCode
}

/// State of a straight 10-degree trip along the equator (about 1,112 km) that starts 2026-12-01 00:00 and is due 10 days later; events as JSON.
ClassMethod State(events As %String = "[]", now As %String, base As %String = "") As %DynamicObject
{
    If base = "" Set base = {"pos":[0,0],"dest":[0,10],"eta":"2026-12-11 00:00:00","t0":"2026-12-01 00:00:00","departed":"2026-11-30 00:00:00","due":"2026-12-12 00:00:00","mode":"TRUCK"}.%ToJSON()
    Quit {}.%FromJSON(##class(CrunchCo.Tracking.Simulator).StateJson(base, events, now))
}

Method TestStraightLine()
{
    // 60 km/h for half the way (556 km, 9 h 16 min), customs clearance, then 60 km/h to be there at the ETA
    Set s = ..State(, "2026-12-01 05:00:00")
    Do $$$AssertEquals(s.kmLeft,812,"a truck drives 300 km in 5 hours: "_s.kmLeft)
    Set s = ..State(, "2026-12-01 12:00:00")
    Do $$$AssertTrue((s.status="stopped")&&(s.pos.%Get(1)=5)&&(s.until]"2026-12-10 14:43:00")&&("2026-12-10 14:45:00"]s.until),"halfway it stands still, until it has to leave: "_s.status_" "_s.until)
    Do $$$AssertEquals(s.milestones.%Get(s.milestones.%Size()-1).code,"X4","with its milestone")
    Set s = ..State(, "2026-12-10 19:00:00")
    Do $$$AssertEquals(s.kmLeft,300,"5 hours before the ETA, 300 km")
    Do $$$AssertEquals(s.milestones.%Get(s.milestones.%Size()-1).code,"P1","on the way again")
    Set s = ..State(, "2026-12-01 10:00:00", {"pos":[0,0],"dest":[0,10],"eta":"2026-12-01 20:00:00","t0":"2026-12-01 00:00:00"}.%ToJSON())
    Do $$$AssertEquals(s.status_s.pos.%Get(1),"stopped5","a short stop when little time is left")
    Set s = ..State(, "2026-12-01 05:00:00", {"pos":[0,0],"dest":[0,10],"eta":"2026-12-01 10:00:00","t0":"2026-12-01 00:00:00"}.%ToJSON())
    Do $$$AssertEquals(s.status_s.pos.%Get(1),"enroute5","no stop when the ETA leaves no time for it")
    Set s = ..State(, "2026-12-01 00:00:00")
    Do $$$AssertEquals(s.pos.%Get(1),0,"at t0 it is at the base")
    Do $$$AssertEquals(s.status,"enroute","moving")
    Set s = ..State(, "2026-12-06 00:00:00")
    Do $$$AssertEquals(s.pos.%Get(1),5,"half the time, half the way")
    Do $$$AssertEquals(s.eta,"2026-12-11 00:00:00","ETA unchanged")
    Do $$$AssertEquals(s.kmLeft,556,"km left (haversine, one decimal): "_s.kmLeft)
    Set s = ..State(, "2026-12-11 00:00:00")
    Do $$$AssertTrue(s.atDock&&(s.pos.%Get(1)=10)&&(s.status="atDock"),"at the ETA it is at the dock")
    Set codes = "", it = s.milestones.%GetIterator()
    While it.%GetNext(,.m) { Set codes = codes_" "_m.code }
    Do $$$AssertEquals(codes," AF 1 X4 P1 X1","at the dock the earlier milestones are still there: their numbers are their uids in SCO")
    Set s = ..State(, "2026-12-20 00:00:00")
    Do $$$AssertTrue(s.atDock&&(s.pos.%Get(1)=10)&&(s.since="2026-12-11 00:00:00"),"and stays there, since the ETA")
    Set again = ..State(, "2026-12-20 00:00:00")
    Do $$$AssertEquals(again.%ToJSON(),s.%ToJSON(),"same input, same output")
}

Method TestDelay()
{
    Set ev = "[{""kind"":""delay"",""hours"":24,""reason"":""Border queue"",""at"":""2026-12-03 00:00:00""}]"
    Set s = ..State(ev, "2026-12-03 12:00:00")
    Do $$$AssertEquals(s.status,"delayed","standing")
    Do $$$AssertEquals(s.reason,"Border queue","with its reason")
    Do $$$AssertEquals(s.pos.%Get(1),5,"standing halfway")
    Do $$$AssertEquals(s.eta,"2026-12-12 00:00:00","ETA slips by the hours")
    Set s = ..State(ev, "2026-12-06 00:00:00")
    Do $$$AssertTrue((s.status="stopped")&&(s.until]"2026-12-11 14:43:00")&&("2026-12-11 14:45:00"]s.until),"the customs stop goes on, a day longer: "_s.until)
    Set road = "[{""kind"":""delay"",""hours"":24,""reason"":""Breakdown"",""at"":""2026-12-01 05:00:00""}]"
    Set s = ..State(road, "2026-12-01 20:00:00")
    Do $$$AssertEquals(s.status_s.kmLeft,"delayed812","a delay on the road stops it where it is")
    Set s = ..State(road, "2026-12-02 07:00:00")
    Do $$$AssertEquals(s.status_s.kmLeft,"enroute692","then it drives on: 2 more hours, 120 km")
    Set s = ..State(road, "2026-12-03 00:00:00")
    Do $$$AssertTrue(s.milestones.%Get(s.milestones.%Size()-1).at["2026-12-02 09:1","the halfway stop starts a day later: "_s.milestones.%Get(s.milestones.%Size()-1).at)
    Set s = ..State(ev, "2026-12-11 12:00:00")
    Do $$$AssertTrue('s.atDock,"not at the dock at the old ETA")
    Set s = ..State(ev, "2026-12-12 00:00:00")
    Do $$$AssertTrue(s.atDock,"at the dock at the new one")
    Set s = ..State(ev, "2026-12-02 00:00:00")
    Do $$$AssertEquals(s.eta,"2026-12-11 00:00:00","an event that has not happened yet changes nothing")
    // two delays queue: 3-4 Dec and 4-5 Dec
    Set two = "[{""kind"":""delay"",""hours"":24,""reason"":""a"",""at"":""2026-12-03 00:00:00""},{""kind"":""delay"",""hours"":24,""reason"":""b"",""at"":""2026-12-03 12:00:00""}]"
    Set s = ..State(two, "2026-12-04 12:00:00")
    Do $$$AssertEquals(s.status,"delayed","still standing in the second")
    Do $$$AssertEquals(s.pos.%Get(1),5,"halfway")
    Do $$$AssertEquals(s.eta,"2026-12-13 00:00:00","ETA 2 days later")
    Do $$$AssertEquals(s.delayHours,48,"48 hours of delay")
    Set s = ..State(two, "2026-12-06 00:00:00")
    Do $$$AssertEquals(s.status,"stopped","after 5 Dec back to the customs stop")
    Do $$$AssertEquals(s.milestones.%Size(),5,"departed, started, halfway stop, 2 delays: "_s.milestones.%Size())
}

Method TestHistoryAndArrive()
{
    Set ev = "[{""kind"":""delay"",""hours"":24,""reason"":""Port congestion"",""at"":""2026-11-30 12:00:00""}]"
    Set s = ..State(ev, "2026-12-06 00:00:00")
    Do $$$AssertEquals(s.pos.%Get(1),5,"an event before t0 moves nothing")
    Do $$$AssertEquals(s.eta,"2026-12-11 00:00:00","and does not move the ETA")
    Set found = 0, it = s.milestones.%GetIterator()
    While it.%GetNext(,.m) { If m.text["Port congestion" Set found = 1 }
    Do $$$AssertTrue(found,"but it is a milestone")
    Set s = ..State("[{""kind"":""arrive"",""at"":""2026-12-04 06:00:00""}]", "2026-12-05 00:00:00")
    Do $$$AssertTrue(s.atDock&&(s.pos.%Get(1)=10)&&(s.since="2026-12-04 06:00:00"),"arrive: at the dock at that time")
    Do $$$AssertEquals(s.milestones.%Get(s.milestones.%Size()-1).code,"X1","with its milestone")
    Set s = ..State("[{""kind"":""arrive"",""at"":""2026-12-04 06:00:00""}]", "2026-12-03 00:00:00")
    Do $$$AssertTrue('s.atDock,"not before it happens")
    Set s = ..State("[{""kind"":""arrive"",""at"":""2026-12-01 03:00:00""}]", "2026-12-20 00:00:00")
    Do $$$AssertEquals(s.milestones.%Get(s.milestones.%Size()-1).code_" "_s.milestones.%Size(),"X1 3","no customs stop after the arrival")
}

Method TestNoEtaAndNoCoordinates()
{
    Set base = {"pos":[0,6],"dest":[0,0],"t0":"2026-12-01 00:00:00","mode":"TRUCK"}
    Set s = ..State(, "2026-12-01 00:00:00", base.%ToJSON())
    Do $$$AssertTrue((s.eta]"2026-12-02 00:00:00")&&("2026-12-03 00:00:00"]s.eta),"no ETA: 667 km at 600 km a day is a bit over a day: "_s.eta)
    Set base.mode = "AIR"
    Set s = ..State(, "2026-12-01 00:00:00", base.%ToJSON())
    Do $$$AssertTrue("2026-12-01 05:00:00"]s.eta,"air: hours, not days: "_s.eta)
    Set base.mode = ""
    Set s = ..State(, "2026-12-01 00:00:00", base.%ToJSON())
    Do $$$AssertTrue(s.eta]"2026-12-02 00:00:00","no mode counts as truck")
    Set s = ..State("[{""kind"":""delay"",""hours"":5,""reason"":""x"",""at"":""2026-12-01 12:00:00""}]", "2026-12-02 00:00:00", {"t0":"2026-12-01 00:00:00","eta":"2026-12-05 00:00:00"}.%ToJSON())
    Do $$$AssertEquals(s.pos,"","no coordinates: no position, no error")
    Do $$$AssertEquals(s.eta,"2026-12-05 05:00:00","but the ETA still moves")
    Set s = ..State(, "2026-12-02 00:00:00", {"t0":"2026-12-01 00:00:00"}.%ToJSON())
    Do $$$AssertEquals(s.eta,"","nothing to go on: no ETA, no error")
}

/// The simulated clock: speed times real time for 30 minutes (10 at 500x), then 1x, never back.
Method TestClock()
{
    Set S = ##class(CrunchCo.Tracking.Simulator).%ClassName(1), from = "2026-12-01 00:00:00", sim = "2026-12-03 00:00:00"
    Do $$$AssertEquals($classmethod(S,"SimTime",100,from,sim,"2026-12-01 00:00:10"),"2026-12-03 00:16:40","100x: 10 seconds are 1,000")
    Do $$$AssertEquals($classmethod(S,"SimTime",100,from,sim,"2026-12-01 00:30:00"),"2026-12-05 02:00:00","30 minutes are 50 hours")
    Do $$$AssertEquals($classmethod(S,"SimTime",100,from,sim,"2026-12-01 00:31:00"),"2026-12-05 02:01:00","after that, 1x")
    Do $$$AssertEquals($classmethod(S,"SimTime",500,from,sim,"2026-12-01 00:11:00"),"2026-12-06 11:21:00","500x lasts 10 minutes")
    Do $$$AssertEquals($classmethod(S,"SimTime",100,from,sim,"2026-11-30 23:59:00"),sim,"never before simAt")
}

/// POST /tracking/speed as sam: the codes, every shipment in every round while it is fast, the clock goes on when the speed goes back to 1x.
Method TestSpeed()
{
    If ##class(CrunchCo.Tests.Loader).Official() { Do $$$AssertEquals(..Http("sam","POST","tracking/speed",{"speed":100}.%ToJSON()),404,"404 on the official dataset") Quit }
    For bad = "{""speed"":7}","{""speed"":[100]}","{}","x" { Do $$$AssertEquals(..Http("sam","POST","tracking/speed",bad),400,"400 "_bad) }
    Do $$$AssertEquals(..Http("sam","POST","tracking/speed",{"speed":100}.%ToJSON(),.c),200,"200 at 100x")
    Do $$$AssertEquals(c.speed,100,"and says so")
    Do ##class(CrunchCo.Tracking.Simulator).Apply(##class(CrunchCo.Tracking.Simulator).Pending())
    Hang 2
    Set msg = ##class(CrunchCo.Tracking.Simulator).Pending()
    Do $$$AssertTrue(msg'="","a second round at once")
    Set round = ##class(%DynamicAbstractObject).%FromJSON($select(msg="":"{""ships"":[]}", 1:msg)), n = round.ships.%Size()
    Do $$$AssertTrue(n>30,"with every shipment we follow: "_n)
    Do $$$AssertEquals(..Http("sam","POST","tracking/speed",{"speed":1}.%ToJSON(),.b),200,"back to 1x")
    Do $$$AssertTrue((b.speed=1)&&(b.simulated]c.simulated)&&(b.simulated]b.now),"the simulated time goes on from where it was: "_b.simulated)
}

/// The Brief: a shipment at the dock that holds back orders gets "Unload", not "Call"; the position text says it is tracked.
Method TestBrief()
{
    Set d = {}.%FromJSON(##class(CrunchCo.Tests.Brief).Data())
    Set s = d.ships.%Get(0)
    Set s.km = 56, s.mode = "Truck", s.track = "simulated", s.eta = "2026-12-15 15:40:00"
    Set a = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).actions.%Get(0)
    Do $$$AssertTrue(a.detail["Tracked position (simulated): 56 km from the warehouse (Truck), expected 15 Dec 15:40.","tracked text: "_a.detail)
    Do $$$AssertTrue(a.title["Call Slow Co first","still a call while it is on the road")
    Set s.dock = "2026-12-11T09:40:00Z", s.km = 0
    Set out = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON()))
    Set a = out.actions.%Get(0)
    Do $$$AssertEquals(a.title,"Unload Slow Co first: at the dock since 09:40","the Unload card")
    Do $$$AssertEquals(a.priority,"act-now","act now")
    Do $$$AssertEquals(a.actions.%Get(0).label,"Unload","with its button")
    Do $$$AssertEquals(a.actions.%Get(0).issueId,"ISS-1","closing the shipment's issue")
    Do $$$AssertTrue(a.detail["holds back","and counts the orders")
    Do $$$AssertTrue(out.headline["unload Slow Co first","in the headline")
    Set it = out.actions.%GetIterator(), calls = 0
    While it.%GetNext(,.x) { If x.title["Call Slow Co" Set calls = calls + 1 }
    Do $$$AssertEquals(calls,0,"no call card for the shipment at the dock")
}

Method TestOfficialHasNoTracking()
{
    If '##class(CrunchCo.Tests.Loader).Official() { Do $$$AssertSkipped("official dataset only") Quit }
    For t = "ShipmentTracking","ShipmentStop","ShipmentMilestone","TrackingService","ServiceSLA" { Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data."_t,"uid %STARTSWITH 'CC-TRK-'"),0,t_": no row") }
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.Location","type='vehicle'"),0,"no vehicle location")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.SupplyShipment","trackingServiceProvider='Freshhold Simulator'"),0,"no shipment tracked")
    Do $$$AssertEquals(..Http("sam","POST","shipments/CC-SH-001/simulate",{"event":"delay"}.%ToJSON()),404,"the endpoint says 404")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("CrunchCo_Data.TrackedShipment"),0,"nothing followed")
    Set st = ..Http("sam","GET","shipments/in-transit","",.a)
    Set it = a.%GetIterator(), n = 0
    While it.%GetNext(,.x) { If x.tracking '= "" Set n = n + 1 }
    Do $$$AssertEquals(n,0,"tracking is null on every row")
}

Method TestRoundsAndEndpoint()
{
    If ##class(CrunchCo.Tests.Loader).Official() { Do $$$AssertSkipped("Freshhold dataset only") Quit }
    Set T = ##class(CrunchCo.Tests.Loader).Count("CrunchCo_Data.TrackedShipment")
    Do $$$AssertTrue(T>0,"shipments are followed: "_T)
    // two equal rounds: no row twice, no error
    For r = 1,2 {
        Set res = {}.%FromJSON(##class(CrunchCo.Tracking.Simulator).Apply(##class(CrunchCo.Tracking.Simulator).Pending("", 1), 0))
        Do $$$AssertEquals(res.errors.%Size(),0,"round "_r_" without errors")
    }
    For t = "ShipmentTracking","Location" { Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data."_t,"uid %STARTSWITH 'CC-TRK-'"),T,t_": one row per shipment") }
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.ShipmentStop","uid %STARTSWITH 'CC-TRK-'"),2*T,"two stops each")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.TrackingService","uid %STARTSWITH 'CC-TRK-'"),1,"one service")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.ServiceSLA","uid %STARTSWITH 'CC-TRK-'"),1,"one SLA")
    Set m1 = ##class(CrunchCo.Tests.Loader).Count("SC_Data.ShipmentMilestone","uid %STARTSWITH 'CC-TRK-'")
    Do ##class(CrunchCo.Tracking.Simulator).Apply(##class(CrunchCo.Tracking.Simulator).Pending("", 1), 0)
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.ShipmentMilestone","uid %STARTSWITH 'CC-TRK-'"),m1,"milestones not duplicated")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.Location","type='vehicle'"),T,"vehicle locations are not warehouses or zones: only the type vehicle")
    // codes of the POST, as sam
    Set u = ##class(CrunchCo.Tests.Loader).Scalar("SELECT TOP 1 shipment FROM CrunchCo_Data.TrackedShipment WHERE shipment NOT IN ('CC-SH-301','CC-SH-315') ORDER BY shipment DESC")
    Set p = "shipments/"_u_"/simulate"
    Do $$$AssertEquals(..Http("sam","POST",p,{"event":"jump"}.%ToJSON()),400,"400 invalid event")
    Do $$$AssertEquals(..Http("sam","POST",p,"[1]"),400,"400 not an object")
    Do $$$AssertEquals(..Http("sam","POST","shipments/NOPE/simulate",{"event":"delay"}.%ToJSON()),404,"404 unknown shipment")
    Do $$$AssertEquals(..Http("sam","POST","shipments/CC-SH-001/simulate",{"event":"delay"}.%ToJSON()),404,"404 a shipment that is not followed")
    // CC-SH-312 has a delay of the dataset some hours after the load: until then it must not block the page's buttons
    Do $$$AssertEquals(..Http("sam","POST","shipments/CC-SH-312/simulate",{"event":"delay"}.%ToJSON()),202,"202 with an event of the data still to come")
    Set before = ##class(CrunchCo.Tests.Loader).Scalar("SELECT updatedEta FROM SC_Data.SupplyShipment WHERE uid=?", u)
    Do $$$AssertEquals(..Http("sam","POST",p,{"event":"delay"}.%ToJSON()),202,"202 delay, as sam")
    Do $$$AssertEquals(..Http("sam","POST",p,{"event":"delay"}.%ToJSON()),409,"409 while the first is not sent")
    Do ##class(CrunchCo.Tracking.Simulator).Apply(##class(CrunchCo.Tracking.Simulator).Pending())
    Set after = ##class(CrunchCo.Tests.Loader).Scalar("SELECT updatedEta FROM SC_Data.SupplyShipment WHERE uid=?", u)
    Do $$$AssertTrue(after]before,"the ETA moved in SCO: "_before_" -> "_after)
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("CrunchCo_Data.TrackingEvent","shipment='"_u_"' AND done=0"),0,"the event is marked sent")
    For i = 1:1:2 {
        Do $$$AssertEquals(..Http("sam","POST",p,{"event":"delay"}.%ToJSON()),202,"delay "_(i+1))
        Do ##class(CrunchCo.Tracking.Simulator).Apply(##class(CrunchCo.Tracking.Simulator).Pending())
    }
    Do $$$AssertEquals(..Http("sam","POST",p,{"event":"delay"}.%ToJSON()),409,"409 after 3 delays")
    // arrival: the vehicle is at the dock, nothing is received
    Set st = ##class(CrunchCo.Tests.Loader).Scalar("SELECT status FROM SC_Data.SupplyShipment WHERE uid=?", u)
    Set stock = ##class(CrunchCo.Tests.Loader).Scalar("SELECT SUM(quantity) FROM SC_Data.ProductInventory")
    Do $$$AssertEquals(..Http("sam","POST",p,{"event":"arrive"}.%ToJSON()),202,"202 arrive")
    Do ##class(CrunchCo.Tracking.Simulator).Apply(##class(CrunchCo.Tracking.Simulator).Pending())
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Scalar("SELECT trackingStatus FROM SC_Data.SupplyShipment WHERE uid=?", u),"Completed","tracking completed")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE uid=? AND actualTimeOfArrival IS NULL", u),1,"actualTimeOfArrival untouched")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Scalar("SELECT status FROM SC_Data.SupplyShipment WHERE uid=?", u),st,"status untouched")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Scalar("SELECT SUM(quantity) FROM SC_Data.ProductInventory"),stock,"stock untouched")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Scalar("SELECT trackingServiceShipmentStatus FROM SC_Data.ShipmentTracking WHERE shipmentId=?", u),1022,"tracking completed successfully (1022)")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.ShipmentMilestone","statusCode='X1' AND shipmentId='"_u_"'"),1,"and SCO has the arrival milestone")
    Do $$$AssertEquals(..Http("sam","POST",p,{"event":"arrive"}.%ToJSON()),409,"409 already at the dock")
    Do ..Http("sam","GET","shipments/in-transit","",.a)
    Set it = a.%GetIterator()
    While it.%GetNext(,.x) { If x.uid = u { Do $$$AssertTrue(x.tracking.atDock&&x.tracking.simulated&&(x.tracking.provider="Freshhold Simulator"),"the endpoint says at the dock, simulated") } }
    // reset: no event is written while the data reloads
    Set phase = $get(^CrunchCo("reset","phase"))
    Set ^CrunchCo("reset","phase") = "data"
    Do $$$AssertEquals(..Http("sam","POST","shipments/"_u_"/simulate",{"event":"delay"}.%ToJSON()),503,"503 while the data reloads")
    If phase = "" { Kill ^CrunchCo("reset","phase") } Else { Set ^CrunchCo("reset","phase") = phase } // the page counts the options while the phase is "options"
}

/// A delay across the promised date changes SCO's KPI at once, also when the same KPI was read just before (the result cache must not keep the old total).
Method TestKpiFollowsDelay()
{
    If ##class(CrunchCo.Tests.Loader).Official() { Do $$$AssertSkipped("Freshhold dataset only") Quit }
    Set u = ##class(CrunchCo.Tests.Loader).Scalar("SELECT TOP 1 t.shipment FROM CrunchCo_Data.TrackedShipment t JOIN SC_Data.SupplyShipment s ON s.uid=t.shipment WHERE t.atRisk=0 AND s.trackingStatus='Created' AND DATEDIFF('hh', s.updatedEta, t.due) BETWEEN 0 AND 11 ORDER BY t.shipment")
    If u = "" { Do $$$AssertSkipped("no shipment within 12 hours of its promised date") Quit }
    Set before = ##class(CrunchCo.Tests.KPI).Call("scbi/v1/kpi/values/SupplierInboundAtRisk").values.%Get(0).details.rawValue
    Do $$$AssertEquals(..Http("sam","POST","shipments/"_u_"/simulate",{"event":"delay"}.%ToJSON()),202,"delay "_u)
    // the production's own round may send it first: wait for either
    For i = 1:1:20 {
        Do ##class(CrunchCo.Tracking.Simulator).Apply(##class(CrunchCo.Tracking.Simulator).Pending())
        Set after = ##class(CrunchCo.Tests.KPI).Call("scbi/v1/kpi/values/SupplierInboundAtRisk").values.%Get(0).details.rawValue
        Quit:after'=before  Hang 1
    }
    Do $$$AssertEquals(after,before+1,"one more shipment at risk in SCO's KPI")
}

/// A shipment a real provider tracks is not ours: no round touches it, the endpoint refuses it.
Method TestOtherProviderUntouched()
{
    If ##class(CrunchCo.Tests.Loader).Official() { Do $$$AssertSkipped("Freshhold dataset only") Quit }
    Set u = ##class(CrunchCo.Tests.Loader).Scalar("SELECT TOP 1 shipment FROM CrunchCo_Data.TrackedShipment WHERE shipment NOT IN ('CC-SH-301','CC-SH-315') ORDER BY shipment")
    Do ##class(CrunchCo.Setup.Loader).Call("PATCH","scdata/v1/supplyshipments/"_u,{"trackingServiceProvider":"Other Provider"}.%ToJSON())
    Set msg = ##class(CrunchCo.Tracking.Simulator).Pending("", 1)
    Do $$$AssertTrue(msg'[("""uid"":"""_u_""""),"it is not in the round")
    Do $$$AssertEquals(..Http("sam","POST","shipments/"_u_"/simulate",{"event":"delay"}.%ToJSON()),404,"and the endpoint refuses it")
}

/// A full reload leaves exactly one set of tracking rows: nothing orphaned, no extra CC-TRK-LOC-*. Runs the loader (about a minute).
Method TestReloadLeavesNoOrphans()
{
    If ##class(CrunchCo.Tests.Loader).Official() { Do $$$AssertSkipped("Freshhold dataset only") Quit }
    Set T0 = ##class(CrunchCo.Tests.Loader).Count("CrunchCo_Data.TrackedShipment")
    Do $$$AssertEquals($$$ISOK(##class(CrunchCo.Setup.Loader).Run(1)),1,"reload")
    Set T = ##class(CrunchCo.Tests.Loader).Count("CrunchCo_Data.TrackedShipment")
    Do $$$AssertEquals(T,T0,"the same shipments are followed again")
    For t = "ShipmentTracking","ShipmentMilestone","ShipmentStop" { Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data."_t,"shipmentId NOT IN (SELECT uid FROM SC_Data.SupplyShipment)"),0,t_": no orphan") }
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.ShipmentTracking","uid %STARTSWITH 'CC-TRK-'"),T,"one tracking row each")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.Location","uid %STARTSWITH 'CC-TRK-LOC-'"),T,"one position each, none extra")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.Location","type='vehicle'"),T,"and they are the vehicles")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.TrackingService"),1,"one service")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.SupplyShipment","trackingServiceProvider='Freshhold Simulator'"),T,"every followed shipment names the provider")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("CrunchCo_Data.TrackingEvent","done=0 AND eventTime<'"_##class(CrunchCo.Tracking.Simulator).Now()_"'"),0,"every event that happened was sent")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Loader).Count("SC_Data.ShipmentStop","uid %STARTSWITH 'CC-TRK-'"),2*T,"two stops each")
}

}
