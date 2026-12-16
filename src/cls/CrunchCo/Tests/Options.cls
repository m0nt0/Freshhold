/// Issue options: the pure logic on synthetic data (humidity peak within / beyond 24 h, lot usable / not usable / expired, missing cost, no alternative
/// supplier), and the issues whose data is gone (CrunchCo.Tests.Advisor runs the integration through SCO's Issue Analysis).
Class CrunchCo.Tests.Options Extends %UnitTest.TestCase
{

ClassMethod Compute(d As %DynamicObject) As %DynamicObject
{
    Quit {}.%FromJSON(##class(CrunchCo.Issue.Options).ComputeJson(d.%ToJSON()))
}

ClassMethod Rec(o As %DynamicObject) As %Integer
{
    Set n = 0, it = o.options.%GetIterator()
    While it.%GetNext(,.x) { If x.recommended Set n = n + 1, num = x.number }
    Quit $select(n=1:num, 1:-n)
}

Method TestHumidity()
{
    Set d = {"kind":"humidity","where":"Dock","peak":82,"limit":65,"hours":6,"currency":"USD","items":[["Cookies",100,2.5],["Candy",50,null]]}
    Set o = ..Compute(d)
    Do $$$AssertEquals(o.options.%Size(),2,"two options")
    Do $$$AssertEquals(..Rec(o),1,"move the lots is recommended")
    Do $$$AssertEquals(o.urgency,4,"peak within 24 h is urgent")
    Do $$$AssertEquals(o.options.%Get(0).costImpact,0,"moving inside the warehouse costs 0")
    Do $$$AssertEquals(o.options.%Get(0).timeImpact,6,"time = hours to the peak")
    Do $$$AssertEquals(o.options.%Get(1).costImpact,250,"doing nothing risks the lots that have a cost (100 x 2.5)")
    Do $$$AssertTrue(o.options.%Get(1).description["no cost in the data","product without cost is said so")
    Set d.hours = 40
    Do $$$AssertEquals(..Compute(d).urgency,3,"peak beyond 24 h is not urgent")
    Do $$$AssertEquals(..Rec(..Compute(d)),1,"still move the lots")
}

Method TestHumidityNothingSensitive()
{
    Set o = ..Compute({"kind":"humidity","where":"Dock","peak":99,"limit":85,"hours":6,"currency":"EUR","items":[]})
    Do $$$AssertEquals(+o.options.%Get(0).recommended,0,"nothing to move, so moving is not recommended")
    Do $$$AssertTrue(o.options.%Get(0).description["Not feasible","and says it is not feasible")
    Do $$$AssertEquals(+o.options.%Get(1).recommended,1,"doing nothing is")
}

Method TestHumidityNoCost()
{
    Set o = ..Compute({"kind":"humidity","where":"Dock","peak":82,"limit":65,"hours":0,"currency":"","items":[["Cookies",100,null]]})
    Do $$$AssertEquals(o.options.%Get(1).costImpact,0,"missing cost counts 0")
    Do $$$AssertTrue(o.options.%Get(1).description["value not in the data","and says so")
}

Method TestExpiry()
{
    Set d = {"kind":"expiry","product":"Cookies","qty":100,"left":60,"expired":false,"where":"Dock","minDays":21,"use":400,"ahead":50,"unitCost":2,"currency":"USD"}
    Set o = ..Compute(d)
    Do $$$AssertEquals(..Rec(o),1,"consumed in time: use it first")
    Do $$$AssertEquals(o.options.%Get(0).costImpact,0,"using it costs 0")
    Do $$$AssertTrue(o.options.%Get(0).description["200 USD","the saved value is in the description")
    Do $$$AssertEquals(o.options.%Get(1).costImpact,200,"withdrawing loses the lot value")
    // the demand plan does not use the lot before it can no longer ship: withdraw
    Set d.use = 120
    Do $$$AssertEquals(..Rec(..Compute(d)),2,"not consumed in time: withdraw")
    Do $$$AssertEquals(..Compute(d).options.%Get(0).feasibility,1,"option 1 not feasible")
    // expired
    Set d.use = 400, d.expired = 1, d.left = -3
    Set o = ..Compute(d)
    Do $$$AssertEquals(..Rec(o),2,"expired: withdraw")
    Do $$$AssertEquals(o.urgency,4,"expired is urgent")
    // no cost in the data
    Set o = ..Compute({"kind":"expiry","product":"Cookies","qty":100,"left":-3,"expired":true,"where":"Dock","minDays":21,"use":0,"ahead":0,"unitCost":null,"currency":""})
    Do $$$AssertEquals(o.options.%Get(1).costImpact,0,"no cost: 0")
    Do $$$AssertTrue(o.options.%Get(1).description["value not in the data","and says so")
}

Method TestShipment()
{
    Set d = {"kind":"shipment","supplier":"Slow Co","late":2,"due":"2026-12-09","main":"Part A","qty":50,"currency":"USD","orders":3,"orderValue":900,"delayDays":6,"etaDays":0,
        "alt":{"supplier":"Fast Co","onTimePct":90,"shipments":10,"leadDays":3,"unitCost":4}}
    Set o = ..Compute(d)
    Do $$$AssertEquals(o.options.%Get(0).costImpact,900,"waiting costs the blocked order value")
    Do $$$AssertEquals(o.options.%Get(0).timeImpact,6,"waiting takes the historical delay")
    Do $$$AssertEquals(o.options.%Get(1).costImpact,200,"reorder = quantity x its unit cost")
    Do $$$AssertEquals(o.options.%Get(1).timeImpact,3,"its median lead time")
    Do $$$AssertEquals(..Rec(o),2,"fewer days of delay: reorder")
    Set d.alt.leadDays = 9
    Do $$$AssertEquals(..Rec(..Compute(d)),1,"longer lead time: wait")
    // nobody else delivered the component
    Set o = ..Compute({"kind":"shipment","supplier":"Slow Co","late":0,"due":"2026-12-20","main":"Part A","qty":50,"currency":"","orders":0,"orderValue":0,"delayDays":null,"etaDays":0,"alt":null})
    Do $$$AssertEquals(o.options.%Size(),2,"still two options")
    Do $$$AssertEquals(..Rec(o),1,"no alternative: wait")
    Do $$$AssertEquals(o.options.%Get(1).feasibility,1,"the missing alternative is not feasible")
    Do $$$AssertTrue(o.options.%Get(1).description["in the data","and says it is not in the data")
}

ClassMethod Order(d As %DynamicObject) As %DynamicObject
{
    Quit {}.%FromJSON(..OrderJson(d.%ToJSON()))
}

ClassMethod OrderJson(d As %String) As %String [ Language = python ]
{
    import iris, json
    return json.dumps(iris.cls("CrunchCo.Issue.Options").Order(json.loads(d)))
}

/// The purchase order of the reorder option: the product, quantity and warehouse of the option text, its cost and days; an unknown cost or lead time is left out (null), never 0; only a reorder with a supplier has one.
Method TestOrder()
{
    Set d = {"kind":"shipment","ship":"S1","supplierId":"S0","mainId":"P1","dest":"W1","supplier":"Slow Co","late":2,"due":"2026-12-09","main":"Part A","qty":50,"currency":"USD","orders":3,"orderValue":900,"delayDays":6,"etaDays":0,
        "alt":{"id":"S2","supplier":"Fast Co","onTimePct":90,"shipments":10,"leadDays":3,"unitCost":4}}
    Set o = ..Order(d)
    Do $$$AssertEquals(o.supplierId_"/"_o.productId_"/"_o.qty_"/"_o.warehouseId,"S2/P1/50/W1","shipment: supplier, product, quantity, destination")
    Do $$$AssertEquals(o.value_"/"_o.days_"/"_o.currency,"200/3/USD","cost and days of the option shown")
    Do $$$AssertEquals(o.name,"Reorder from Fast Co","the option's name")
    Do $$$AssertTrue(..Compute(d).options.%Get(1).description[o.head,"the head is the start of the option text: "_o.head)
    Set d.sim = {"waitDays":7,"waitCost":480,"altDays":4.5,"altCost":210}
    Set o = ..Order(d)
    Do $$$AssertEquals(o.value_"/"_o.days,"210/4","with SCO's scenario: its cost, its days (rounded as in the text)")
    Do d.%Remove("sim")
    Do d.alt.%Set("unitCost","","null"), d.alt.%Set("leadDays","","null")
    Set o = ..Order(d)
    Do $$$AssertEquals(o.%GetTypeOf("value"),"null","unknown cost: no value, not 0")
    Do $$$AssertEquals(o.%GetTypeOf("days"),"null","unknown lead time: no date, not 0")
    Do d.%Set("alt","","null")
    Do $$$AssertEquals(..OrderJson(d.%ToJSON()),"null","no supplier to reorder from: no order")
    Set l = {"kind":"lowstock","productId":"P1","warehouseId":"W1","where":"Dock","product":"Flour","min":100,"have":40,"inbound":10,"etaDays":3,"currency":"USD","alt":{"id":"S2","supplier":"Beta","onTimePct":90,"shipments":10,"leadDays":2,"unitCost":2}}
    Set o = ..Order(l)
    Do $$$AssertEquals(o.supplierId_"/"_o.productId_"/"_o.qty_"/"_o.warehouseId_"/"_o.value_"/"_o.days,"S2/P1/60/W1/120/2","low stock: what is short of the minimum")
    Do $$$AssertEquals(..OrderJson({"kind":"humidity","where":"X","peak":99,"limit":65,"hours":1,"currency":"USD","items":[]}.%ToJSON()),"null","other kinds of issue have no order")
}

Method TestLengths()
{
    Set o = ..Compute({"kind":"humidity","where":"X","peak":99,"limit":65,"hours":1,"currency":"USD","items":[["Cookies",100,2.5]]})
    Set it = o.options.%GetIterator()
    While it.%GetNext(,.x) { Do $$$AssertTrue(($length(x.name)'>64)&&($length(x.description)'>512),"SCO field lengths") }
    Do $$$AssertTrue($length(o.recommendation)'>128,"recommendation fits")
}

/// Real data: Build() answers for a lot issue and a KPI shipment issue without errors (the official dataset has both).
Method TestBuildOnData()
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 1 uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-EXP-' AND status IN ('open','workflow')")
    If rs.%Next() {
        Set o = {}.%FromJSON(##class(CrunchCo.Issue.Options).Build(rs.%GetData(1)))
        Do $$$AssertEquals(o.options.%Size(),2,"expiry issue: two options")
        Do $$$AssertTrue(..Rec(o)>0,"expiry issue: one recommended")
    }
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 1 uid FROM SC_Data.Issue WHERE triggerObjectId='SupplierInboundAtRisk' AND status IN ('open','workflow')")
    If rs.%Next() {
        Set o = {}.%FromJSON(##class(CrunchCo.Issue.Options).Build(rs.%GetData(1)))
        // wait, reorder and, when another warehouse has the goods, move
        Do $$$AssertTrue((o.options.%Size()=2)||(o.options.%Size()=3),"shipment issue: two or three options: "_o.options.%Size())
        Do $$$AssertTrue(..Rec(o)>0,"shipment issue: one recommended")
    }
    Do $$$AssertEquals(##class(CrunchCo.Issue.Options).Build("NO-SUCH-ISSUE"),{"cause":"","impact":"","recommendation":"","urgency":1,"options":[]}.%ToJSON(),"unknown issue: no options")
}

/// An issue whose lot, shipment or location is gone (a reload removed it) gets no options and no error.
Method TestDataGone()
{
    For t = "Location","ProductInventory","SupplyShipment" {
        // SCO checks the object when the issue is created, so the issue is created on a real one and pointed at a missing one
        Set obj = ##class(CrunchCo.Tests.Brief).Scalar("SELECT TOP 1 uid FROM SC_Data."_t)
        Set uid = "CC-TEST-GONE-"_t
        Do ##class(CrunchCo.Setup.Loader).Call("POST","scdata/v1/issues",{"uid":(uid),"description":"Test, no processName","triggerType":"API","triggerObjectId":(obj),"impactedObjectType":(t),"impactedObjectId":(obj),"severity":1}.%ToJSON())
        Do ##class(CrunchCo.Setup.Loader).Call("PATCH","scdata/v1/issues/"_uid,{"impactedObjectId":"NO-SUCH-OBJECT"}.%ToJSON())
        Set o = {}.%FromJSON(##class(CrunchCo.Issue.Options).Build(uid))
        Do $$$AssertEquals(o.options.%Size(),0,t_": no options")
        Do $$$AssertTrue(o.cause["no longer present",t_": says the data is gone")
        Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/issues/"_uid)
    }
}

}
