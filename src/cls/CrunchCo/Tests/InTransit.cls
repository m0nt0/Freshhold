/// In transit: km, ordering and "nearly there" on synthetic data, the endpoint against SQL on both datasets, and the km in the Today card and the option text.
Class CrunchCo.Tests.InTransit Extends %UnitTest.TestCase
{

ClassMethod Compute(d As %DynamicObject) As %DynamicArray
{
    Quit {}.%FromJSON(##class(CrunchCo.API.InTransit).ComputeJson(d.%ToJSON()))
}

ClassMethod Ship(uid, due, pos, mode) As %DynamicObject
{
    Quit {"uid":(uid),"supplier":"Co","warehouseId":"W","warehouse":"Dock","dest":[0,0],"origin":{"name":"O","city":"Far","point":[0,10]},"pos":(pos),"mode":(mode),"due":(due),"eta":"","items":[],"issueId":null}
}

Method TestHaversine()
{
    Set o = ..Compute({"asof":"2026-12-11 23:59:59","ships":[(..Ship("a","2026-12-20 09:00:00",[0,1],"")),(..Ship("b","2026-12-20 09:00:00",[0,0],""))]})
    Do $$$AssertTrue($zabs(o.%Get(1).kmLeft-111.2)<0.01,"one degree of longitude on the equator is 111.2 km: "_o.%Get(1).kmLeft)
    Do $$$AssertEquals(o.%Get(0).kmLeft,0,"same point: 0 km")
}

Method TestCompute()
{
    Set d = {"asof":"2026-12-11 23:59:59","ships":[]}
    // on time and far; late and 3 degrees away; late and 0.1 degree away (nearly there); late with no position; on time, no mode
    Do d.ships.%Push(..Ship("far","2026-12-20 09:00:00",[0,5],"RAIL"))
    Do d.ships.%Push(..Ship("late-mid","2026-12-09 09:00:00",[0,3],"truck"))
    Do d.ships.%Push(..Ship("late-near","2026-12-11 09:00:00",[0,0.1],""))
    Do d.ships.%Push(..Ship("late-nopos","2026-12-01 09:00:00","","Truck"))
    Do d.ships.%Push(..Ship("near-ok","2026-12-30 09:00:00",[0,0.4],""))
    Set o = ..Compute(d), ids = ""
    Set it = o.%GetIterator()
    While it.%GetNext(,.x) { Set ids = ids_$lb(x.uid) }
    Do $$$AssertEquals(ids,$lb("late-near","late-mid","late-nopos","near-ok","far"),"late first by km left, no position last in its group, then the others by km")
    Set n = o.%Get(0)
    Do $$$AssertTrue($zabs(n.kmLeft-11.1)<0.05,"0.1 degree = 11.1 km: "_n.kmLeft)
    Do $$$AssertTrue(n.nearlyThere,"under 50 km is nearly there")
    Do $$$AssertEquals(n.transportMode,"","empty mode is null")
    Do $$$AssertEquals(n.late,1,"due earlier today is late")
    Do $$$AssertEquals(n.daysLate,0,"but 0 days")
    Do $$$AssertTrue($zabs(n.kmTotal-1111.9)<0.5,"km total = origin to destination: "_n.kmTotal)
    Do $$$AssertEquals(o.%Get(1).daysLate,2,"days late")
    Do $$$AssertEquals(o.%Get(1).transportMode,"Truck","mode is capitalised")
    Do $$$AssertEquals(o.%Get(2).kmLeft,"","no position: km null, no error")
    Do $$$AssertEquals(o.%Get(2).nearlyThere,0,"and not nearly there")
    Do $$$AssertEquals(o.%Get(3).nearlyThere,1,"on time but 44.5 km away: nearly there")
    Do $$$AssertEquals(o.%Get(4).late,0,"on time")
    Do $$$AssertEquals(o.%Get(4).daysLate,0,"no days late")
    // no coordinates at all (the demo data may have none)
    Set d.ships = [], x = ..Ship("x","2026-12-01 09:00:00","","")
    Set x.dest = "", x.origin = ""
    Do d.ships.%Push(x)
    Set o = ..Compute(d)
    Do $$$AssertEquals(o.%Get(0).kmLeft,"","no destination: null")
    Do $$$AssertEquals(o.%Get(0).kmTotal,"","no origin: null")
    Do $$$AssertEquals(o.%Get(0).destination,"","no destination: null")
}

Method TestEndpoint()
{
    Set st = ##class(CrunchCo.Tests.Brief).Http("GET","shipments/in-transit","",.a)
    Do $$$AssertEquals(st,200,"200")
    Set asof = ##class(CrunchCo.Config).AsOf()
    Set n = ##class(CrunchCo.Tests.Loader).Count("SC_Data.SupplyShipment","actualTimeOfArrival IS NULL OR actualTimeOfArrival > '"_asof_"'")
    Do $$$AssertEquals(a.%Size(),n,"every shipment not yet arrived")
    Set late = 0, it = a.%GetIterator()
    While it.%GetNext(,.x) {
        Set late = late + x.late
        If x.kmLeft'="" { Do $$$AssertTrue((x.kmLeft>=0)&&(x.latestCoordinate'="")&&(x.destination'=""),x.uid_" km needs both points") }
    }
    Do $$$AssertEquals(late,##class(CrunchCo.Tests.Loader).Count("SC_Data.SupplyShipment","(actualTimeOfArrival IS NULL OR actualTimeOfArrival > '"_asof_"') AND COALESCE(committedTimeOfArrival, requestedTimeOfArrival) < '"_asof_"'"),"late = promised date before the data's date")
    // one warehouse: the shipments that go there
    Set w = ##class(CrunchCo.Tests.Loader).Scalar("SELECT TOP 1 uid FROM SC_Data.Location WHERE type='warehouse' ORDER BY uid")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("GET","shipments/in-transit?warehouse="_w,"",.b),200,"warehouse filter")
    Do $$$AssertEquals(b.%Size(),##class(CrunchCo.Tests.Loader).Count("SC_Data.SupplyShipment","(actualTimeOfArrival IS NULL OR actualTimeOfArrival > '"_asof_"') AND destinationLocationId='"_w_"'"),"shipments to that warehouse")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("GET","shipments/in-transit?warehouse=NOPE","",.c),404,"unknown warehouse")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("GET","shipments/in-transit?warehouse=x%27%20OR%201%3D1","",.c),404,"injection attempt")
    If '##class(CrunchCo.Tests.Loader).Official() { Do $$$AssertSkipped("official numbers") Quit }
    Set m = {}, it = a.%GetIterator()
    While it.%GetNext(,.x) { Set k = $select(x.transportMode="":"none",1:x.transportMode) Do m.%Set(k,m.%Get(k)+1) }
    Do $$$AssertEquals(a.%Size(),110,"official: 110 in transit")
    Do $$$AssertEquals(late,27,"official: 27 late on 11 Dec")
    Do $$$AssertEquals(m.Truck,30,"30 Truck")
    Do $$$AssertEquals(m.Rail,25,"25 Rail")
    Do $$$AssertEquals(m.none,55,"55 without a mode")
    Set it = a.%GetIterator()
    While it.%GetNext(,.x) { Do $$$AssertTrue((x.kmLeft'="")&&(x.components.%Size()>0),x.uid_" has a position and components") }
}

/// The card and the option say how far the shipment is; the advice does not change.
Method TestKmInText()
{
    Set d = {}.%FromJSON(##class(CrunchCo.Tests.Brief).Data())
    Set base = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).actions.%Get(0)
    Set s = d.ships.%Get(0), s.km = 2421.4, s.mode = "Rail"
    Set a = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).actions.%Get(0)
    Do $$$AssertTrue(a.detail["Last known position in the data: 2,421 km from the warehouse (Rail).","card text: "_a.detail)
    Do $$$AssertEquals(a.title,base.title,"same advice")
    Do $$$AssertEquals(a.priority,base.priority,"same priority")
    Set s.km = 33, s.mode = ""
    Set a = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).actions.%Get(0)
    Do $$$AssertTrue(a.detail["33 km from the warehouse.","no mode: no brackets")
    Set o = ##class(CrunchCo.Tests.Options).Compute({"kind":"shipment","km":279,"mode":"Truck","supplier":"Slow Co","late":2,"due":"2026-12-09","main":"Part A","qty":50,"currency":"USD","orders":3,"orderValue":900,"delayDays":6,"etaDays":0,"alt":null})
    Do $$$AssertTrue(o.options.%Get(0).description["Last known position in the data: 279 km away (Truck).","option text: "_o.options.%Get(0).description)
    Do $$$AssertEquals(##class(CrunchCo.Tests.Options).Rec(o),1,"the recommendation is unchanged")
}

}
