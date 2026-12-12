Class CrunchCo.Tests.Warehouse Extends %UnitTest.TestCase
{

/// GET path under /api/crunchco/v1; returns status, body parsed in .json
ClassMethod Get(path As %String, Output json) As %Integer
{
    Set r = ##class(%Net.HttpRequest).%New()
    Set r.Server = "localhost", r.Port = 52773, r.Username = "_SYSTEM", r.Password = "SYS"
    $$$ThrowOnError(r.Get("/api/crunchco/v1/"_path))
    Set txt = r.HttpResponse.Data.Read(10000000)
    Set json = $select(txt="":"",1:##class(%DynamicAbstractObject).%FromJSON(txt))
    Quit r.HttpResponse.StatusCode
}

Method TestWarehouses()
{
    Do $$$AssertEquals(..Get("warehouses",.a),200,"200")
    Do $$$AssertEquals(a.%Size(),##class(CrunchCo.Tests.Loader).Count("SC_Data.Location","type='warehouse'"),"one row per warehouse (official 1, demo 3)")
    Set it = a.%GetIterator()
    While it.%GetNext(,.w) {
        Do $$$AssertEquals(w.zones,##class(CrunchCo.Tests.Loader).Count("SC_Data.Location","maxHumidity IS NOT NULL AND region='"_w.warehouseId_"'"),w.warehouseId_" zones")
        Do $$$AssertTrue((w.lateRate>0)&&(w.lateRate<=100)&&(w.fillRate>0),w.warehouseId_" KPIs present")
        Do $$$AssertTrue($zabs(w.fillRate+w.inTransitRate-w.projectedFillRate)<0.02,w.warehouseId_" projected = fill + in transit")
        Do $$$AssertTrue((w.orderedQty>0)&&(w.deliveredQty+w.inTransitQty<=w.orderedQty),w.warehouseId_" quantities")
        // same numbers as the expiry-summary of that warehouse
        Do ..Get("inventory/expiry-summary?warehouse="_w.warehouseId,.s)
        Do $$$AssertEquals(w.expired,s.expired,w.warehouseId_" expired")
        Do $$$AssertEquals(w.critical,s.critical,w.warehouseId_" critical")
        Do $$$AssertEquals(w.warning,s.warning,w.warehouseId_" warning")
        Do $$$AssertTrue((w.expired+w.critical+w.warning)>0,w.warehouseId_" has expiring lots")
        // zones / zonesInAlert match the filtered humidity status
        Do ..Get("humidity/status?warehouse="_w.warehouseId,.h)
        Set n = 0, z = 0, hi = h.%GetIterator()
        While hi.%GetNext(,.e) {
            Set z = z+1, n = n+(e.state="alert")
            Do $$$AssertEquals(e.warehouseId,w.warehouseId,"status entry belongs to warehouse")
        }
        Do $$$AssertEquals(w.zones,z,w.warehouseId_" zones")
        Do $$$AssertEquals(w.zonesInAlert,n,w.warehouseId_" zonesInAlert")
        // KPI numbers equal what the SCO KPI framework returns with a kpiFilter
        For k="SupplierLateDeliveryRate:lateRate","SupplierAvgDelayDays:avgDelayDays","SupplierFillRate:fillRate" {
            Set v = ##class(CrunchCo.Tests.KPI).Call("scbi/v1/kpi/values/"_$piece(k,":")_"?kpiFilter="_$zcvt("(warehouse,"_w.name_")","O","URL")).values.%Get(0).value
            Do $$$AssertTrue($zabs(v-$property(w,$piece(k,":",2)))<0.01,w.warehouseId_" "_k)
        }
    }
}

/// Demo only: the seeded warehouse personas.
Method TestWarehousePersonas()
{
    If ##class(CrunchCo.Config).Dataset()'="demo" { Do $$$AssertSkipped("demo dataset only") Quit }
    Do ..Get("warehouses",.a)
    Do $$$AssertTrue(..Rate(a,"CC-WH-RTM")>..Rate(a,"CC-WH"),"Rotterdam late rate worse than Milano")
    Do $$$AssertTrue(..Rate(a,"CC-WH-RTM")>..Rate(a,"CC-WH-LYO"),"Rotterdam late rate worse than Lyon")
}

ClassMethod Rate(a, id) As %Numeric
{
    Set it = a.%GetIterator()
    While it.%GetNext(,.w) { If w.warehouseId=id Quit }
    Quit w.lateRate
}

/// Every open issue of ours belongs to exactly one warehouse (humidity + expiry + KPI).
Method TestOpenIssues()
{
    Do ..Get("warehouses",.a)
    Set it = a.%GetIterator(), t = 0
    While it.%GetNext(,.w) { Set t = t+w.openIssues }
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) FROM SC_Data.Issue WHERE status IN ('open','workflow') AND impactedObjectType IN ('Location','ProductInventory','SupplyShipment')")
    Do rs.%Next()
    Do $$$AssertEquals(t,rs.%GetData(1),"openIssues add up to all open issues")
}

Method TestFilterConsistency()
{
    Do ..Get("inventory/expiry-summary",.g)
    Do ..Get("warehouses",.a)
    Set it = a.%GetIterator(), e = 0, c = 0, w = 0, rows = 0
    While it.%GetNext(,.x) {
        Set e = e+x.expired, c = c+x.critical, w = w+x.warning
        Do ..Get("inventory/next-expiring?days=30&limit=1000&warehouse="_x.warehouseId,.n)
        Set rows = rows+n.%Size()
        Set ni = n.%GetIterator(), ok = 1
        While ni.%GetNext(,.r) { If r.warehouseId'=x.warehouseId||(r.warehouseName'=x.name) { Set ok = 0 } }
        Do $$$AssertTrue(ok,"next-expiring rows carry "_x.warehouseId)
    }
    Do $$$AssertEquals(e,g.expired,"sum expired = global")
    Do $$$AssertEquals(c,g.critical,"sum critical = global")
    Do $$$AssertEquals(w,g.warning,"sum warning = global")
    Do ..Get("inventory/next-expiring?days=30&limit=1000",.all)
    Do $$$AssertEquals(rows,all.%Size(),"filtered rows add up to unfiltered")
    Do ..Get("humidity/status",.hs)
    Do $$$AssertEquals(hs.%Size(),##class(CrunchCo.Tests.Loader).Count("SC_Data.Location","maxHumidity IS NOT NULL"),"all zones unfiltered (demo 12, official 0)")
    If hs.%Size() { Do $$$AssertTrue(hs.%Get(0).warehouseName'="","status has warehouseName") }
}

Method TestBadWarehouse()
{
    For p="inventory/next-expiring","inventory/expiry-summary","humidity/status","suppliers","shipments/in-transit" {
        Do $$$AssertEquals(..Get(p_"?warehouse=NOPE",.j),404,p_" unknown warehouse -> 404")
        Do $$$AssertTrue(j.%IsDefined("error"),p_" error body")
        // a location that is not a warehouse (demo zone, official customer site)
        Do $$$AssertEquals(..Get(p_"?warehouse="_$select(##class(CrunchCo.Config).Dataset()="demo":"CC-LOC-DRYA",1:"LOC-CUST-1"),.j),404,p_" non-warehouse location is not a warehouse")
        Do $$$AssertEquals(..Get(p_"?warehouse=x%27%20OR%201%3D1",.j),404,p_" injection attempt")
    }
}

/// /suppliers answers for every warehouse, even where SCO's percentage KPI divides by zero (Lyon),
/// and matches kpiFilter values where SCO can compute them.
Method TestSuppliers()
{
    Do $$$AssertEquals(..Get("suppliers",.all),200,"all warehouses 200")
    Do $$$AssertEquals(all.%Size(),##class(CrunchCo.Tests.Loader).Count("SC_Data.Supplier"),"one row per supplier")
    Do ..Get("warehouses",.a)
    Set it = a.%GetIterator()
    While it.%GetNext(,.w) {
        Do $$$AssertEquals(..Get("suppliers?warehouse="_w.warehouseId,.s),200,w.name_" 200")
        Set i2 = s.%GetIterator(), nulls = 0
        While i2.%GetNext(,.r) {
            If r.lateRate="" { Set nulls = nulls+1 Do $$$AssertTrue(r.avgDelayDays="",w.name_" "_r.supplier_": no deliveries -> no delay") Continue }
            Set v = ##class(CrunchCo.Tests.KPI).Call("scbi/v1/kpi/values/SupplierLateDeliveryRate?kpiFilter="_$zcvt("(warehouse,"_w.name_"),(supplier,"_r.supplier_")","O","URL")).values.%Get(0).value
            Do $$$AssertEquals(r.lateRate,v,w.name_" "_r.supplier_" late rate = kpiFilter")
        }
        // every row of the fill block: fill + in transit = projected, quantities present
        Set i3 = s.%GetIterator()
        While i3.%GetNext(,.r) {
            If r.orderedQty="" { Continue }
            Do $$$AssertTrue($zabs(r.fillRate+r.inTransitRate-r.projectedFillRate)<0.01,w.name_" "_r.supplier_" projected = fill + in transit")
            Do $$$AssertTrue((r.deliveredQty+r.inTransitQty)<=r.orderedQty,w.name_" "_r.supplier_" delivered + in transit <= ordered")
            Do $$$AssertTrue($zabs(r.fillRate-(100*r.deliveredQty/r.orderedQty))<0.01,w.name_" "_r.supplier_" fill = delivered / ordered")
        }
        If w.warehouseId="CC-WH-LYO" Do $$$AssertTrue(nulls>0,"Lyon has a supplier without deliveries (the SCO divide-by-zero case)")
    }
}

}
