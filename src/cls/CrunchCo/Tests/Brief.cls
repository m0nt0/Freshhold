/// Today brief (allocation through the BOM, ranking, determinism), the issue close endpoint and the Task 4 business KPIs against SQL.
Class CrunchCo.Tests.Brief Extends %UnitTest.TestCase
{

ClassMethod Http(method As %String, path As %String, body As %String = "", Output out) As %Integer
{
    Set r = ##class(%Net.HttpRequest).%New()
    Set r.Server = "localhost", r.Port = 52773, r.Username = "_SYSTEM", r.Password = "SYS", r.ContentType = "application/json"
    If body'="" Do r.EntityBody.Write(body)
    Do r.Send(method,"/api/crunchco/v1/"_path)
    Set txt = r.HttpResponse.Data.Read(10000000)
    Set out = $select(txt="":"",1:##class(%DynamicAbstractObject).%FromJSON(txt))
    Quit r.HttpResponse.StatusCode
}

/// The SCO pass-through runs with the Loader's account: only the page's own paths may pass, however the rest is written.
Method TestPassThroughPaths()
{
    For p = "scdata/v1/issues","scdata/v1/supplyshipments","scdata/v1/suppliers","scbi/v1/kpi/values/SupplierFillRate","scbi/v1/kpi/definitions/LateSalesOrders" {
        Do $$$AssertEquals({}.%FromJSON(##class(CrunchCo.API.Today).ScoJson(p,"pageSize=1")).status,200,p)
    }
    For p = "scdata/v1/customers","scdata/v1/issuesX","scdata/v1/issues/","scdata/v1/issues/../customers","scdata/v1/issues/%2e%2e/customers","scdata/v1/issues/%252e%252e/customers",
        "scdata/v1/issues/%2e%2e/%2e%2e/%2e%2e/%2e%2e/atelier/","scbi/v1/kpi/values/","scbi/v1/kpi/values/..","scbi/v1/kpi/values/a/b","scdata/v1/issues"_$c(10),"scdata/v1/issues?x","" {
        Do $$$AssertEquals({}.%FromJSON(##class(CrunchCo.API.Today).ScoJson(p,"")).status,403,"refused: "_p)
    }
}

/// GET /page holds what the single routes answer, and GET /brief the options of its issues.
Method TestPageIsTheSingleRoutes()
{
    Set wh = ..Scalar("SELECT TOP 1 uid FROM SC_Data.Location WHERE type='warehouse' ORDER BY uid DESC")
    For q = "","?warehouse="_wh {
        Do $$$AssertEquals(..Http("GET","page"_q,,.p),200,"page"_q)
        Do $$$AssertEquals(p.errors.%Size(),0,"no part failed: "_p.errors.%ToJSON())
        For r = "warehouses","suppliers"_q,"kpis"_q {
            Do ..Http("GET",r,,.one)
            Do $$$AssertEquals(p.%Get($piece(r,"?")).%ToJSON(),one.%ToJSON(),r)
        }
        Do ..Http("GET","shipments/in-transit"_q,,.one)
        Do $$$AssertEquals(p.transit.%ToJSON(),one.%ToJSON(),"in transit")
        Do ..Http("GET","inventory/expiry-summary"_q,,.one)
        Do $$$AssertEquals(p.summary.%ToJSON(),one.%ToJSON(),"expiry summary")
        Do $$$AssertEquals(p.issues.%Size(),+..Scalar("SELECT COUNT(*) FROM SC_Data.Issue WHERE status IN ('open','workflow')"),"open issues")
        Do ..Http("GET","humidity/status"_q,,.one)
        Do $$$AssertEquals(p.readings.%Size(),one.%Size(),"readings of the zones in view")
        Do ..Http("GET","brief"_q,,.b)
        Set it = b.options.%GetIterator()
        While it.%GetNext(.uid,.o) {
            Do ..Http("GET","issues/"_uid_"/analysis",,.one)
            Do $$$AssertEquals(o.%ToJSON(),one.%ToJSON(),"options of "_uid)
        }
    }
    Do $$$AssertEquals(..Http("GET","page?warehouse=NOPE",,.e),404,"unknown warehouse")
}

/// A kept KPI answer is used only while the cubes and the definitions are the ones it was read from.
Method TestKeptKpis()
{
    Set path = "values/LateSalesOrders", fresh = ##class(CrunchCo.Setup.Loader).Call("GET","scbi/v1/kpi/"_path)
    Set ^CrunchCo("kpi",path) = ["another stamp",1,"old"].%ToJSON()
    Do $$$AssertEquals(##class(CrunchCo.Setup.Loader).Kpi(path),fresh,"an answer from before the last change is not used")
    Set was = $get(^DeepSee.Update("cubes","REVENUECUBE","lastDataUpdate"))
    Do ##class(%DeepSee.Utils).%BuildCube("RevenueCube",0,0)
    Do $$$AssertNotEquals(^DeepSee.Update("cubes","REVENUECUBE","lastDataUpdate"),was,"a build changes the stamp")
    Do $$$AssertEquals(##class(CrunchCo.Setup.Loader).CubeStamp(),"","nothing is kept right after a build")
    // two minutes later
    For c = "SUPPLIERDELIVERYCUBE","FILLRATECUBE","STOCKEXPIRYCUBE","ORDERBOOKCUBE","REVENUECUBE" { Set real(c) = ^DeepSee.Update("cubes",c,"lastDataUpdate"), ^DeepSee.Update("cubes",c,"lastDataUpdate") = ($horolog-1)_",1" }
    Try {
        Do ##class(CrunchCo.Setup.Loader).Kpi(path)
        Set kept = [].%FromJSON(^CrunchCo("kpi",path)) Do kept.%Set(2,"kept") Set ^CrunchCo("kpi",path) = kept.%ToJSON()
        Do $$$AssertEquals(##class(CrunchCo.Setup.Loader).Kpi(path),"kept","the same data: SCO is not asked again")
    } Catch ex { Do $$$AssertStatusOK(ex.AsStatus(),"kept answer") }
    Set c = "" For { Set c = $order(real(c),1,t) Quit:c=""  Set ^DeepSee.Update("cubes",c,"lastDataUpdate") = t }
    Kill ^CrunchCo("kpi")
}

/// What somebody acted on leaves the cards, the next one takes its place, and the facts do not change.
Method TestDone()
{
    Set d = {}.%FromJSON(..Data())
    Do d.ships.%Push({"uid":"S-LATE2","supplier":"Late Co","due":"2026-12-09 00:00:00","eta":"","items":{"A":50}})
    Do d.lots.%Push({"uid":"L3","productId":"A","name":"Part A","lot":"LOT-3","qty":7,"exp":"2026-12-01","expired":true,"where":"Dock","wh":"W"})
    Do d.lots.%Push({"uid":"L4","productId":"A","name":"Part A","lot":"LOT-4","qty":5,"exp":"2026-12-02","expired":true,"where":"Dock","wh":"W"})
    Set d.minimum = [{"productId":"A","warehouseId":"W","min":500,"have":10,"inbound":0},{"productId":"B","warehouseId":"W","min":5,"have":1,"inbound":0}]
    Set b = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON()))
    Do $$$AssertEquals(b.done.%Size(),0,"nothing done yet")
    Do $$$AssertTrue(..Card(b,"supplier").title["Slow Co","first call: "_..Card(b,"supplier").title)
    Do $$$AssertTrue(..Card(b,"expiry").title["Pull 2 expired lots","two lots")
    Do $$$AssertTrue(..Card(b,"stock").title["2 products","two below the minimum")
    Set d.done = [{"issueId":"I1","type":"SupplyShipment","objectId":"S-LATE","note":"Called Slow Co","user":"sam","at":"2026-12-11 10:00"},
        {"issueId":"I2","type":"ProductInventory","objectId":"L3","note":"Pulled","user":"sam","at":"2026-12-11 09:00"},
        {"issueId":"CC-LOW-W-A","type":"Product","objectId":"A","note":"Decided","user":"sam","at":"2026-12-11 08:00"},
        {"issueId":"I9","type":"SupplyShipment","objectId":"OTHER-WAREHOUSE","note":"x","user":"sam","at":"2026-12-11 08:00"}]
    Set a = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON()))
    Do $$$AssertEquals(a.done.%Size(),3,"three done, the one out of scope is not listed")
    Do $$$AssertEquals(a.done.%Get(0).note,"Called Slow Co","with its note")
    Do $$$AssertTrue(..Card(a,"supplier").title["Late Co","next call: "_..Card(a,"supplier").title)
    Do $$$AssertTrue(..Card(a,"expiry").title["Pull 1 expired lot","one lot left: "_..Card(a,"expiry").title)
    Do $$$AssertTrue(..Card(a,"stock").title["1 product is","one product left: "_..Card(a,"stock").title)
    Do $$$AssertEquals(a.lateOrders.waiting,b.lateOrders.waiting,"the orders still wait")
    Do $$$AssertEquals(a.stock.%ToJSON(),b.stock.%ToJSON(),"the stock is still there")
    // everything acted on
    Do d.done.%Push({"issueId":"I3","type":"SupplyShipment","objectId":"S-LATE2","note":"Called","user":"sam","at":"2026-12-11 10:00"})
    Do d.done.%Push({"issueId":"I4","type":"ProductInventory","objectId":"L4","note":"Pulled","user":"sam","at":"2026-12-11 10:00"})
    Do d.done.%Push({"issueId":"CC-LOW-W-B","type":"Product","objectId":"B","note":"Decided","user":"sam","at":"2026-12-11 10:00"})
    Set a = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON()))
    Do $$$AssertEquals(..Card(a,"supplier"),"","nobody left to call")
    Do $$$AssertEquals(..Card(a,"stock"),"","no stock card")
    Do $$$AssertTrue(..Card(a,"expiry").title'["Pull","no lot left to pull: "_..Card(a,"expiry").title)
}

ClassMethod IsDone(uid As %String) As %Boolean [ Language = python ]
{
    import iris
    return int(any(x["issueId"] == uid and x["user"] == "_SYSTEM" for x in iris.cls("CrunchCo.Brief").Done()))
}

ClassMethod PickWarehouse(risk1, risk2, seen1, peak1 = 100, day1 = 16) As %String [ Language = python ]
{
    import iris
    f = lambda w, p, r, s, day: {"warehouseId": w, "peak": float(p), "peakAt": "2026-12-%sT12:00:00Z" % day, "spell": {"start": "2026-12-%sT06:00:00Z" % day} if float(p) >= 85 else None, "state": "alert" if float(p) >= 85 else "ok", "risk": [["Cookies", 5]] if int(r) else [], "seen": bool(int(s))}
    return iris.cls("CrunchCo.Brief").WorstForecast([f("W1", peak1, risk1, seen1, day1), f("W2", 100, risk2, 0, 16)])["warehouseId"]
}

/// All warehouses: the humidity card is about the one with stock to move, and it is urgent only when there is some.
Method TestHumidityWhereStockIs()
{
    Do $$$AssertEquals(..PickWarehouse(1,0,0),"W1","same peak: the warehouse with sensitive stock")
    Do $$$AssertEquals(..PickWarehouse(1,0,0,97),"W1","lower peak, but stock at risk")
    Do $$$AssertEquals(..PickWarehouse(1,0,0,60),"W2","dry air is no risk")
    Do $$$AssertEquals(..PickWarehouse(1,0,1),"W2","already checked")
    Do $$$AssertEquals(..PickWarehouse(1,1,0,100,15),"W1","same peak, stock in both: the damp air that comes first")
    Do $$$AssertEquals(..PickWarehouse(1,1,0,100,17),"W2","and the other way round")
    Set d = {}.%FromJSON(..Data())
    Set d.humidity = {"warehouseId":"W","warehouseName":"Dock","peak":100,"peakAt":"2026-12-11T22:00:00Z","state":"alert","thresholds":{"watching":75,"warning":85},"spell":{"start":"2026-12-11T20:00:00Z","hoursAbove":5},"risk":[["Cookies",5]]}
    Do $$$AssertEquals(..Card({}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())),"humidity").priority,"act-now","stock to move today")
    Set d.humidity.risk = []
    Do $$$AssertEquals(..Card({}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())),"humidity").priority,"watch","nothing to move")
}

ClassMethod Card(b As %DynamicObject, area As %String) As %DynamicObject
{
    Set it = b.actions.%GetIterator()
    While it.%GetNext(, .x) { If x.area = area Quit }
    If $IsObject($Get(x)), x.area = area Quit x
    Quit ""
}

/// The demo account reads everything the page shows, but posts no humidity readings and runs no ingest.
Method TestDemoAccountCannotWrite()
{
    If '##class(%SYSTEM.SQL.Security).UserExists("sam") { Do $$$AssertSkipped("no demo account") Quit }
    Do $$$AssertEquals($System.SQL.Security.CheckPrivilege("sam",1,"CrunchCo_Data.HumidityReading","i","SC"),0,"sam has no insert privilege")
    For p = "humidity/readings","humidity/refresh" {
        Set r = ##class(%Net.HttpRequest).%New(), r.Server = "localhost", r.Port = 52773, r.Username = "sam", r.Password = "sam", r.ContentType = "application/json"
        Do r.EntityBody.Write("[]"), r.Send("POST","/api/crunchco/v1/"_p)
        Do $$$AssertEquals(r.HttpResponse.StatusCode,403,p_" as the demo account")
    }
    For p = "brief","page" {
        Kill ^CrunchCo("kpi")
        Set r = ##class(%Net.HttpRequest).%New(), r.Server = "localhost", r.Port = 52773, r.Username = "sam", r.Password = "sam"
        Do r.Get("/api/crunchco/v1/"_p)
        Do $$$AssertEquals(r.HttpResponse.StatusCode,200,p_" is readable by the demo account")
        If p = "page" { Set e = {}.%FromJSON(r.HttpResponse.Data.Read(10000000)).errors Do $$$AssertEquals(e.%Size(),0,"every part of it: "_e.%ToJSON()) }
    }
}

ClassMethod Scalar(sql As %String, args... As %String) As %String
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,sql,args...)
    Do rs.%Next()
    Quit rs.%GetData(1)
}

/// A small synthetic world, asOf Fri 2026-12-11: basket B = 2 x part A. Shippable A: 10 (the lot with 100 more expires in 5 days and does not count).
ClassMethod Data() As %String
{
    Quit {
      "asof":"2026-12-11 12:00:00","minDays":21,
      "names":{"A":"Part A","B":"Basket B"},
      "bom":{"B":[["A",2]]},
      "lots":[{"uid":"L1","productId":"A","name":"Part A","lot":"LOT-1","qty":10,"exp":"2027-02-01","expired":false,"where":"Dock","wh":"W"},
              {"uid":"L2","productId":"A","name":"Part A","lot":"LOT-2","qty":100,"exp":"2026-12-16","expired":false,"where":"Dock","wh":"W"}],
      "orders":[{"uid":"o3","customer":"Store 3","status":"open","due":"2026-12-09 00:00:00","placed":"2026-12-01 00:00:00","value":20,"lines":[["B",2]]},
                {"uid":"o1","customer":"Store 1","status":"open","due":"2026-12-05 00:00:00","placed":"2026-12-01 00:00:00","value":30,"lines":[["B",3]]},
                {"uid":"o2","customer":"Store 2","status":"open","due":"2026-12-07 00:00:00","placed":"2026-12-01 00:00:00","value":30,"lines":[["B",3]]}],
      "ships":[{"uid":"S-LATE","supplier":"Slow Co","due":"2026-12-08 00:00:00","eta":"","items":{"A":50}},
               {"uid":"S-OK","supplier":"Fast Co","due":"2026-12-20 00:00:00","eta":"","items":{"A":50}}],
      "ontime":{"Slow Co":[1,4],"Fast Co":[4,4]},
      "humidity":null,"lotIssue":{},"shipIssue":{"S-LATE":"ISS-1"}
    }.%ToJSON()
}

/// Oldest committed first: o1 (6 of 10) is packed, o2 needs 6 of the 4 left and waits without taking anything, o3 (4) still fits.
Method TestAllocationThroughBom()
{
    Set b = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(..Data()))
    Set lo = b.lateOrders
    Do $$$AssertEquals(lo.total,3,"3 late orders")
    Do $$$AssertEquals(lo.packNow,2,"pack 2")
    Do $$$AssertEquals(lo.pack.%Get(0).order,"o1","oldest first")
    Do $$$AssertEquals(lo.pack.%Get(1).order,"o3","the smaller later order fits")
    Do $$$AssertEquals(lo.wait.%Get(0).order,"o2","o2 waits")
    Do $$$AssertEquals(lo.wait.%Get(0).missing,2,"missing 2 units of part A")
    Do $$$AssertEquals(lo.blocking.%Get(0).productId,"A","blocking component")
    Do $$$AssertEquals(lo.blocking.%Get(0).inbound.shipment,"S-LATE","earliest inbound shipment with the component")
    Do $$$AssertTrue($find(b.headline,"2 of 3 late store orders")>0,"headline: "_b.headline)
    Do $$$AssertTrue($find(b.headline,"1 wait for stock (30)")>0,"value of the waiting orders in the headline")
}

/// Products below their minimum: worst first, the inbound quantity decides between chasing and reordering; at or above the minimum there is no card.
Method TestMinimumStock()
{
    Set d = {}.%FromJSON(..Data())
    Set d.minimum = [{"productId":"A","warehouseId":"W","min":100,"have":50,"inbound":60},{"productId":"B","warehouseId":"W","min":100,"have":10,"inbound":95},{"productId":"C","warehouseId":"W","min":100,"have":100,"inbound":0}]
    Set c = ..StockCard(d)
    Do $$$AssertTrue($isobject(c)&&($extract(c.title,1,14)="2 products are"),"two below, the one at its minimum is not counted")
    Do $$$AssertTrue($find(c.detail,"Basket B 10 of 100")<$find(c.detail,"Part A 50 of 100"),"worst first: "_c.detail)
    Do $$$AssertTrue(c.detail["no new order needed","inbound covers both")
    Set d.minimum.%Get(0).inbound = 49
    Set c = ..StockCard(d)
    Do $$$AssertTrue(c.detail["reorder: Part A.","one unit short even with the inbound: reorder that one only")
    Set d.minimum = [{"productId":"C","warehouseId":"W","min":100,"have":100,"inbound":0}]
    Do $$$AssertTrue('$isobject(..StockCard(d)),"nothing below: no card")
}

ClassMethod StockCard(d As %DynamicObject) As %DynamicObject
{
    Set it = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).actions.%GetIterator()
    While it.%GetNext(,.a) { If a.area = "stock" Return a }
    Quit ""
}

/// The supplier of the overdue shipment that blocks a waiting order is called first; the order action follows; output order is stable.
Method TestRanking()
{
    Set b = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(..Data()))
    Set a0 = b.actions.%Get(0)
    Do $$$AssertEquals(a0.area,"supplier","supplier first")
    Do $$$AssertEquals(a0.priority,"act-now","act now")
    Do $$$AssertTrue($find(a0.title,"Slow Co")>0,"names the supplier: "_a0.title)
    Do $$$AssertTrue($find(a0.title,"due 8 Dec")>0,"names the shipment by its due date: "_a0.title)
    Do $$$AssertTrue($find(a0.title_a0.detail_b.headline,"S-LATE")=0,"no uid in the text")
    Do $$$AssertTrue($find(b.lateOrders.pack.%Get(0).label,"Store 1, ship by 5 Dec, 30")>0,"order label: "_b.lateOrders.pack.%Get(0).label)
    Do $$$AssertTrue($find(b.lateOrders.blocking.%Get(0).inbound.label,"Slow Co, due 8 Dec (3 d late) - Part A 50")>0,"shipment label: "_b.lateOrders.blocking.%Get(0).inbound.label)
    // the orders that wait for each shipment, also one that is not late; only what the shipment carries counts
    Set d = {}.%FromJSON(..Data())
    Do d.ships.%Push({"uid":"S-OTHER","supplier":"Other Co","due":"2026-12-08 00:00:00","eta":"","items":{"Z":50}})
    Set w = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).lateOrders
    Do $$$AssertEquals(w.byShipment.%Get("S-LATE").%Size(),w.waiting,"every waiting order is short of what S-LATE carries")
    Do $$$AssertEquals(w.byShipment.%Get("S-OK").%Size(),w.waiting,"a shipment on time is listed too")
    Do $$$AssertEquals(w.byShipment.%IsDefined("S-OTHER"),0,"nobody waits for S-OTHER")
    Do $$$AssertEquals(w.byShipment.%Get("S-LATE").%Get(0).short.%Get(0).name,"Part A","what the order is short of")
    Do $$$AssertTrue(w.byShipment.%Get("S-LATE").%Get(0).short.%Get(0).missing>0,"and how much")
    Do $$$AssertEquals(a0.ref,"ISS-1","ref is the SCO issue of the shipment")
    Do $$$AssertEquals(a0.actions.%Get(0).label,"Called","Called button")
    Do $$$AssertEquals(b.actions.%Get(1).area,"orders","orders second")
    Set last = 0, it = b.actions.%GetIterator()
    While it.%GetNext(,.a) { Set r = $case(a.priority,"act-now":0,"watch":1,:2) Do $$$AssertTrue(r>=last,"priority order") Set last = r }
}

/// With no waiting order the call goes to the supplier with the most inbound shipments at risk, then to the worst on-time rate.
Method TestCallFallbacks()
{
    Set d = {}.%FromJSON(..Data())
    Set d.orders = [], d.bom = {}
    Set a0 = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).actions.%Get(0)
    Do $$$AssertTrue(a0.title["Slow Co"&&(a0.title["1 inbound shipment"),"most inbound at risk: "_a0.title)
    Set d.ships = []
    Set a0 = {}.%FromJSON(##class(CrunchCo.Brief).ComputeJson(d.%ToJSON())).actions.%Get(0)
    Do $$$AssertTrue(a0.title["Slow Co"&&(a0.title["lowest on-time"),"worst on-time rate: "_a0.title)
}

Method TestDeterministic()
{
    Do $$$AssertEquals(##class(CrunchCo.Brief).ComputeJson(..Data()),##class(CrunchCo.Brief).ComputeJson(..Data()),"same input, same output")
    Do $$$AssertEquals(##class(CrunchCo.Brief).BriefJson(),##class(CrunchCo.Brief).BriefJson(),"same data, same brief")
}

/// Late = open/partial status, due before asOf, and a line with something still to ship.
ClassMethod LateWhere() As %String
{
    Quit "orderStatus IN ('open','partialship') AND COALESCE(committedShipDate,requestedShipDate) < ? AND EXISTS (SELECT 1 FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId=o.uid AND l.quantity > (SELECT COALESCE(SUM(s.quantityShipped),0) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId=l.uid))"
}

/// A fully shipped order with a stale open/partial header is not late: not in the brief, KPI or cube.
Method TestStaleStatusNotLate()
{
    Set cut = ##class(CrunchCo.Config).AsOf()
    Set all = ..Scalar("SELECT COUNT(*) FROM SC_Data.SalesOrder WHERE orderStatus IN ('open','partialship') AND COALESCE(committedShipDate,requestedShipDate) < ?",cut)
    Set late = ..Scalar("SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE "_..LateWhere(),cut)
    Set stale = ..Scalar("SELECT TOP 1 uid FROM SC_Data.SalesOrder o WHERE orderStatus IN ('open','partialship') AND COALESCE(committedShipDate,requestedShipDate) < ? AND NOT EXISTS (SELECT 1 FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId=o.uid AND l.quantity > (SELECT COALESCE(SUM(s.quantityShipped),0) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId=l.uid))",cut)
    Do $$$AssertEquals(..Http("GET","brief",,.b),200,"200")
    Do $$$AssertEquals(b.lateOrders.total,+late,"brief counts only orders with something to ship")
    If stale="" { Do $$$AssertSkipped("no stale-status order in this dataset") Quit }
    Do $$$AssertTrue(+late<+all,"stale orders are excluded, not added")
    Set st = ..Scalar("SELECT orderStatus FROM SC_Data.SalesOrder WHERE uid=?",stale), com = ..Scalar("SELECT committedShipDate FROM SC_Data.SalesOrder WHERE uid=?",stale), req = ..Scalar("SELECT requestedShipDate FROM SC_Data.SalesOrder WHERE uid=?",stale)
    Do $$$AssertEquals(##class(CrunchCo.BI.OrderBookCube).Late(stale,st,com,req),0,"cube: stale order is not late")
    Set it = b.lateOrders.pack.%GetIterator()
    While it.%GetNext(,.p) { Do $$$AssertTrue(p.order'=stale,"stale order not in pack list") }
}

/// Live brief: shape, and the late-order count equals the KPI and plain SQL.
Method TestBriefEndpoint()
{
    Do $$$AssertEquals(..Http("GET","brief",,.b),200,"200")
    Do $$$AssertTrue($length(b.headline)>20,"headline")
    Do $$$AssertTrue((b.actions.%Size()>=3)&&(b.actions.%Size()<=6),"3-6 actions")
    Set it = b.actions.%GetIterator()
    While it.%GetNext(,.a) {
        Do $$$AssertTrue(",act-now,watch,ok,"[(","_a.priority_","),"priority "_a.priority)
        Do $$$AssertTrue((a.area'="")&&(a.title'="")&&(a.detail'=""),"area, title, detail")
    }
    Set cut = ##class(CrunchCo.Config).AsOf()
    Set n = ..Scalar("SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE "_..LateWhere(),cut)
    Do $$$AssertEquals(b.lateOrders.total,+n,"late orders equal SQL")
    Do $$$AssertEquals(b.lateOrders.packNow+b.lateOrders.waiting,b.lateOrders.total,"packed + waiting = late")
    Do $$$AssertEquals(..Http("GET","brief?warehouse=NOPE",,.e),404,"unknown warehouse")
}

Method TestKpisMatchSql()
{
    Do $$$AssertEquals(..Http("GET","kpis",,.k),200,"200")
    Set cut = ##class(CrunchCo.Config).AsOf()
    Do $$$AssertEquals(k.lateSalesOrders,+..Scalar("SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE "_..LateWhere(),cut),"late sales orders")
    Set tot = ..Scalar("SELECT SUM(value) FROM SC_Data.SalesOrderLine")
    Do $$$AssertTrue($zabs(k.revenueTotal-tot)<0.01,"revenue total "_k.revenueTotal_" vs "_tot)
    Set it = k.revenueByProduct.%GetIterator(), sum = 0
    While it.%GetNext(,.r) {
        Set sum = sum+r.revenue
        Set v = ..Scalar("SELECT SUM(l.value) FROM SC_Data.SalesOrderLine l JOIN SC_Data.Product p ON p.uid=l.productId WHERE p.name=?",r.product)
        Do $$$AssertTrue($zabs(r.revenue-v)<0.01,"revenue of "_r.product)
    }
    Do $$$AssertTrue($zabs(sum-tot)<0.05,"products add up to the total")
    // expiring = on hand that is expired or has fewer than 21 days left (calendar days), as a share of on-hand quantity
    Set exp = ..Scalar("SELECT SUM(quantity) FROM SC_Data.ProductInventory WHERE expirationDate IS NOT NULL AND DATEDIFF('day',?,expirationDate) < 21",$extract(cut,1,10)_" 00:00:00")
    Set all = ..Scalar("SELECT SUM(quantity) FROM SC_Data.ProductInventory")
    Do $$$AssertTrue($zabs(k.expiringInventoryPct-(100*exp/all))<0.01,"expiring "_k.expiringInventoryPct_" vs "_(100*exp/all))
}

/// 404 for an unknown issue, 200 for an open one (note, user and time recorded), 409 when closed again.
Method TestCloseIssue()
{
    Set uid = "CC-TEST-CLOSE"
    Set loc = ..Scalar("SELECT TOP 1 uid FROM SC_Data.Location")
    Try { Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/issues/"_uid) } Catch {}
    Do ##class(CrunchCo.Setup.Loader).Call("POST","scdata/v1/issues",{"uid":(uid),"description":"test","triggerType":"API","triggerObjectId":"t","impactedObjectType":"Location","impactedObjectId":(loc),"severity":1}.%ToJSON())
    Do $$$AssertEquals(..Http("POST","issues/NO-SUCH-ISSUE/close","{}",.e),404,"unknown issue")
    Do $$$AssertEquals(..Http("POST","issues/"_uid_"/close","[1]",.e),400,"body must be an object")
    Do $$$AssertEquals(..Http("POST","issues/"_uid_"/close","{""option"":1}",.e),409,"no options to choose from on this issue")
    Do $$$AssertEquals(..Http("POST","issues/"_uid_"/close",{"note":"Called Slow Co"}.%ToJSON(),.ok),200,"closes")
    Do $$$AssertTrue(ok.resolutionNote["Called Slow Co"&&(ok.resolutionNote["_SYSTEM"),"note and user: "_ok.resolutionNote)
    Do $$$AssertEquals(..Scalar("SELECT status FROM SC_Data.Issue WHERE uid=?",uid),"closed","status closed")
    Do $$$AssertEquals(..Scalar("SELECT resolutionUser FROM SC_Data.Issue WHERE uid=?",uid),"_SYSTEM","resolutionUser")
    Do $$$AssertTrue(##class(CrunchCo.Tests.Brief).IsDone(uid),"and it is listed as done")
    Do $$$AssertEquals(..Http("POST","issues/"_uid_"/close","{}",.e),409,"already closed")
    Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/issues/"_uid)
}

/// The BI dashboard exists and every widget, opened the way the viewer does (its dataSource pivot), runs its own query:
/// more than one row and the intended measures, not the cube's total count.
Method TestBiDashboard()
{
    Do $$$AssertTrue(##class(%DeepSee.UserLibrary.Utils).%FolderItemExists("Freshhold/Monday Morning.dashboard"),"dashboard exists")
    Set r = ##class(CrunchCo.BI.Dashboard).Check()
    Set want = $lb("OnTimeRate","FillRate","On hand","Late orders","Revenue","Peak RH","Count")
    Do $$$AssertEquals(r."__len__"(),$ll(want),"one result per widget")
    For i=0:1:r."__len__"()-1 {
        Set row = r."__getitem__"(i), t = row."__getitem__"(0)
        Do $$$AssertEquals(row."__getitem__"(4),"",t_" runs")
        Do $$$AssertTrue(row."__getitem__"(2)>1,t_" has more than one row")
        Do $$$AssertTrue(row."__getitem__"(3)[$lg(want,i+1),t_" shows measure "_$lg(want,i+1)_": "_row."__getitem__"(3))
    }
}

}
