/// Dataset loading: the CSV/JSON mapping, row counts, business date, wipe and idempotency. Runs against whichever dataset is loaded
/// (CrunchCo.Config.Dataset()); checks that only make sense for one dataset skip on the other.
Class CrunchCo.Tests.Loader Extends %UnitTest.TestCase
{

ClassMethod Scalar(sql As %String, args... As %String) As %String
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,sql,args...)
    Do rs.%Next()
    Quit rs.%GetData(1)
}

ClassMethod Count(table As %String, where As %String = "") As %Integer
{
    Quit ..Scalar("SELECT COUNT(*) FROM "_table_$select(where="":"",1:" WHERE "_where))
}

ClassMethod Official() As %Boolean
{
    Quit ##class(CrunchCo.Config).Dataset()="official"
}

/// Lines of a CSV file minus the header (no multi-line fields in the dataset).
ClassMethod CsvRows(file As %String) As %Integer
{
    Set f = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(f.LinkToFile(##class(CrunchCo.Setup.Loader).Root()_"src/data/official/"_file))
    Set n = -1
    While 'f.AtEnd { Do f.ReadLine() Set n = n+1 }
    Quit n
}

/// Every table of the dataset has exactly the rows of its source, and the loader recorded them.
Method TestMappingRowCounts()
{
    Set exp = {}.%FromJSON(##class(CrunchCo.Setup.Loader).Expected())
    Set it = exp.%GetIterator()
    While it.%GetNext(.t,.n) {
        Do $$$AssertEquals(^CrunchCo("loaded",t),n,t_" loaded rows = source rows ("_n_")")
        Do $$$AssertTrue(..Count("SC_Data."_t)>=n,t_" rows in SC_Data")
    }
    Do $$$AssertEquals(^CrunchCo("loadedDataset"),##class(CrunchCo.Config).Dataset(),"loaded dataset recorded")
}

/// Official only: row counts against the CSV line counts, through mapping.json.
Method TestCsvLineCounts()
{
    If '..Official() { Do $$$AssertSkipped("official dataset only") Quit }
    Set exp = {}.%FromJSON(##class(CrunchCo.Setup.Loader).Expected())
    Do $$$AssertEquals(exp.%Size()+0,17,"all 17 official tables mapped")
    Set f = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(f.LinkToFile(##class(CrunchCo.Setup.Loader).Root()_"src/data/official/mapping.json"))
    Set tables = {}.%FromJSON(f).tables, it = tables.%GetIterator()
    While it.%GetNext(.t,.spec) { Do $$$AssertEquals(exp.%Get(t),..CsvRows(spec.file),t_" = lines of "_spec.file) }
}

/// Spot checks of the CSV -> SCO attribute mapping (official).
Method TestOfficialMapping()
{
    If '..Official() { Do $$$AssertSkipped("official dataset only") Quit }
    Do $$$AssertEquals(..Scalar("SELECT name FROM SC_Data.Location WHERE uid='LOC-WARE-001'"),"CrunchCo Distribution Center","warehouse name")
    Do $$$AssertEquals(..Scalar("SELECT type FROM SC_Data.Location WHERE uid='LOC-WARE-001'"),"Warehouse","warehouse type kept as in the CSV")
    Do $$$AssertEquals(..Scalar("SELECT postalCode||'/'||stateProvince||'/'||latitude||'/'||longitude FROM SC_Data.Location WHERE uid='LOC-WARE-001'"),"17111/PA/40.264070/-76.795410","Zip, State, Coordinates -> postalCode, stateProvince, latitude, longitude")
    Do $$$AssertEquals(..Scalar("SELECT name FROM SC_Data.Supplier WHERE uid='SUP-0001'"),"North Pole Confections","supplier name")
    Do $$$AssertEquals(..Count("SC_Data.SupplyShipment","destinationLocationId='LOC-WARE-001'"),1777,"every supply shipment goes to the warehouse (DestinationId -> destinationLocationId)")
    Do $$$AssertEquals(..Count("SC_Data.SupplyShipment","actualTimeOfArrival IS NOT NULL"),1667,"DeliveryDate -> actualTimeOfArrival, empty -> NULL")
    Do $$$AssertEquals(..Count("SC_Data.SupplyShipment","actualTimeOfArrival IS NOT NULL AND deliveredDateTime IS NULL"),0,"DeliveryDate also fills deliveredDateTime")
    Do $$$AssertEquals(..Count("SC_Data.SupplyShipment","purchaseOrder IS NULL OR purchaseOrder=''"),0,"purchaseOrder derived from the shipment lines")
    Do $$$AssertEquals(..Count("SC_Data.SupplyShipment s JOIN SC_Data.PurchaseOrder p ON p.uid=s.purchaseOrder AND p.supplierId=s.supplierId"),1777,"shipment -> PO -> same supplier")
    Do $$$AssertEquals(..Scalar("SELECT committedTimeOfArrival FROM SC_Data.SupplyShipment WHERE uid='f4d42743-8302-4e8e-b8ee-ae50ae402518'"),"2026-12-21 09:00:00","CommittedDeliveryDate -> committedTimeOfArrival")
    Do $$$AssertEquals(..Scalar("SELECT orderPlacedDate FROM SC_Data.PurchaseOrder WHERE uid='216a7930-6ed8-47f2-b9d0-a5e9feb535ba'"),"2026-12-10 00:00:00","date-only value -> midnight")
    Do $$$AssertEquals(..Count("SC_Data.PurchaseOrderLine","shipToLocationId<>'LOC-WARE-001' OR shipToLocationId IS NULL"),0,"PO line shipTo looked up from its PO")
    Do $$$AssertEquals(..Scalar("SELECT lotNumber FROM SC_Data.ProductInventory WHERE uid='179458b8-4e8d-4c9a-9d5d-e45fe68c8012'"),"179458b8-4e8d-4c9a-9d5d-e45fe68c8012","inventory id is the lot")
    Do $$$AssertEquals(..Scalar("SELECT quantityUpperThreshold||'/'||quantityLowerThreshold FROM SC_Data.InventoryThreshold WHERE uid='LOC-WARE-001_PART001'"),"2430/700","thresholds")
    Do $$$AssertEquals(..Scalar("SELECT isAlternate FROM SC_Data.BOM WHERE uid='BOM-0000'"),0,"Is Alternate NO -> 0")
    Do $$$AssertEquals(..Scalar("SELECT customerId||'/'||committedDeliveryDate FROM SC_Data.SalesOrder WHERE uid='577511b0-2dce-4db3-ba59-584f2430777d'"),"CUST007/2027-01-15 00:00:00","sales order")
    Do $$$AssertEquals(..Scalar("SELECT SUM(value) FROM SC_Data.SalesOrderLine WHERE salesOrderId='577511b0-2dce-4db3-ba59-584f2430777d'"),174.97,"sales order line values add up to the order value")
}

/// Business date: pinned for the official snapshot, the real clock for the demo.
Method TestAsOf()
{
    Set asof = ##class(CrunchCo.Config).AsOf()
    If ..Official() {
        Do $$$AssertEquals(asof,"2026-12-11 23:59:59","official snapshot is pinned to Dec 11")
    } Else {
        Do $$$AssertEquals($data(^CrunchCo("asOf")),0,"demo: no pinned business date")
        Do $$$AssertTrue($zabs($system.SQL.Functions.DATEDIFF("second",asof,$zdatetime($ztimestamp,3,1)))<5,"demo: AsOf is now")
    }
    // an explicit ^CrunchCo("asOf") wins; restored afterwards
    Set old = $get(^CrunchCo("asOf"),$c(0))
    Set ^CrunchCo("asOf") = "2030-01-02 03:04:05"
    Do $$$AssertEquals(##class(CrunchCo.Config).AsOf(),"2030-01-02 03:04:05","^CrunchCo(""asOf"") wins")
    If old=$c(0) { Kill ^CrunchCo("asOf") } Else { Set ^CrunchCo("asOf") = old }
    Do $$$AssertEquals(##class(CrunchCo.Config).AsOf(),asof,"restored")
}

Method TestDatasetSwitch()
{
    Set old = $get(^CrunchCo("dataset"),$c(0))
    Set ^CrunchCo("dataset") = "Demo"
    Do $$$AssertEquals(##class(CrunchCo.Config).Dataset(),"demo","^CrunchCo(""dataset"") wins, case-insensitive")
    Kill ^CrunchCo("dataset")
    If old'=$c(0) { Set ^CrunchCo("dataset") = old }
    Do $$$AssertTrue(##class(CrunchCo.Config).Dataset()?1(1"official",1"demo"),"dataset is official or demo")
}

/// An unknown dataset is an error (no silent fallback); the IPM parameter: demo never overrides an earlier choice, official always applies.
Method TestDatasetUnknownAndIpmParameter()
{
    Set old = $get(^CrunchCo("dataset"),$c(0))
    Set ^CrunchCo("dataset") = "mars"
    Set err = 0
    Try { Do ##class(CrunchCo.Config).Dataset() } Catch e { Set err = (e.DisplayString()["dataset must be official or demo, got mars") }
    Do $$$AssertTrue(err,"unknown dataset: clear error")
    Kill ^CrunchCo("dataset")
    Do ##class(CrunchCo.Setup.Loader).SetDataset("demo")
    Do $$$AssertEquals($get(^CrunchCo("dataset")),"demo","no earlier choice: demo is recorded")
    Do ##class(CrunchCo.Setup.Loader).SetDataset("Official")
    Do $$$AssertEquals($get(^CrunchCo("dataset")),"official","official always applies")
    Do ##class(CrunchCo.Setup.Loader).SetDataset("demo")
    Do $$$AssertEquals($get(^CrunchCo("dataset")),"official","an upgrade with the default does not undo the choice")
    Set err = 0
    Try { Do ##class(CrunchCo.Setup.Loader).SetDataset("mars") } Catch e { Set err = 1 }
    Do $$$AssertTrue(err,"the IPM parameter is checked too")
    Kill ^CrunchCo("dataset")
    If old'=$c(0) { Set ^CrunchCo("dataset") = old }
}

/// Demo only: sales side (customers, baskets, BOM, orders) and humidity exist.
Method TestDemoData()
{
    If ..Official() { Do $$$AssertSkipped("demo dataset only") Quit }
    Do $$$AssertEquals(..Count("SC_Data.Location","type='warehouse'"),3,"3 warehouses")
    Do $$$AssertEquals(..Count("SC_Data.Location","type NOT IN ('supplier','vehicle')"),15,"3 warehouses + 12 zones")
    Do $$$AssertEquals(..Count("SC_Data.Location","type='supplier'"),8,"one place per supplier, where its shipments start")
    Do $$$AssertEquals(..Count("SC_Data.Supplier"),8,"suppliers")
    Do $$$AssertEquals(..Count("SC_Data.Customer"),8,"customers")
    Do $$$AssertEquals(..Count("SC_Data.Product","productCategory='Gift Basket'"),6,"gift baskets")
    Do $$$AssertEquals(..Count("SC_Data.BOM b JOIN SC_Data.Product p ON p.uid=b.productId AND p.productCategory='Gift Basket' JOIN SC_Data.Product c ON c.uid=b.itemId"),..Count("SC_Data.BOM"),"BOM: baskets made of our products")
    Do $$$AssertTrue(..Count("SC_Data.SalesOrder","orderStatus='open' AND committedDeliveryDate<'"_##class(CrunchCo.Config).AsOf()_"'")>0,"late sales orders")
    Do $$$AssertTrue(..Count("SC_Data.SalesOrder","orderStatus='open' AND committedDeliveryDate>='"_##class(CrunchCo.Config).AsOf()_"'")>0,"open sales orders")
    Do $$$AssertEquals(..Scalar("SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE ABS(o.orderValue-(SELECT SUM(l.value) FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId=o.uid))>0.01"),0,"order value = sum of its lines")
    Do $$$AssertTrue(..Count("CrunchCo_Data.HumidityReading")>=3000,"humidity readings")
    Do $$$AssertTrue(..Count("SC_Data.ProductInventory","quantity>0 AND expirationDate<CURRENT_TIMESTAMP")>0,"expired lot")
    Do $$$AssertTrue(..Count("SC_Data.ProductInventory","quantity>0 AND expirationDate>=CURRENT_TIMESTAMP AND expirationDate<=DATEADD('day',7,CURRENT_TIMESTAMP)")>0,"lot <=7d")
    Do $$$AssertTrue(..Count("SC_Data.ProductInventory","quantity=0")>0,"zero qty lot")
    For s="CC-SUP-06","CC-SUP-07" {
        Do $$$AssertTrue(..Count("SC_Data.SupplyShipment","supplierId='"_s_"' AND actualTimeOfArrival>committedTimeOfArrival")>0,"late shipment "_s)
    }
    Do $$$AssertTrue(..Count("SC_Data.SupplyShipment","actualTimeOfArrival IS NULL")>0,"in transit shipment")
}

/// Demo only: live humidity excursions with open alerts.
Method TestHumidityExcursion()
{
    If ..Official() { Do $$$AssertSkipped("demo dataset only") Quit }
    Do $$$AssertTrue(..Scalar("SELECT COUNT(*) FROM CrunchCo_Data.HumidityReading r JOIN SC_Data.Location l ON l.uid=r.location WHERE r.relativeHumidity>l.maxHumidity AND r.ts>=DATEADD('hour',-24,CURRENT_TIMESTAMP)")>0,"live excursion in last 24h")
    Do $$$AssertTrue(..Scalar("SELECT COUNT(DISTINCT l.region) FROM CrunchCo_Data.HumidityReading r JOIN SC_Data.Location l ON l.uid=r.location WHERE r.relativeHumidity>l.maxHumidity AND r.ts>=DATEADD('hour',-3,CURRENT_TIMESTAMP)")>=2,"live excursions in at least 2 warehouses")
    Do $$$AssertTrue(..Scalar("SELECT COUNT(DISTINCT l.region) FROM SC_Data.Issue i JOIN SC_Data.Location l ON l.uid=i.impactedObjectId WHERE i.status IN ('open','workflow') AND i.uid %STARTSWITH 'CC-HUM-'")>=2,"open humidity alerts in at least 2 warehouses")
}

/// Indoor humidity data (zones, sensor readings) only exists in the demo dataset; nothing may break without it. Weather points exist in both.
Method TestNoHumidityData()
{
    If '..Official() { Do $$$AssertSkipped("official dataset only") Quit }
    Do $$$AssertEquals(..Count("CrunchCo_Data.HumidityReading","source='sensor'"),0,"no sensor readings")
    Do $$$AssertTrue(..Count("CrunchCo_Data.HumidityReading","source='weather'")>=72,"weather forecast loaded")
    Do $$$AssertEquals(..Count("SC_Data.Location","maxHumidity IS NOT NULL"),0,"no zones")
    Do $$$AssertEquals(##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Alert.HumidityService).EvaluateAll()).%Size(),0,"EvaluateAll is a no-op")
}

/// The wipe removes what the loader loaded and nothing else.
Method TestForeignDataSurvives()
{
    &sql(INSERT INTO SC_Data.Location (uid,name,type) VALUES ('ZZ-FOREIGN','Foreign site','warehouse'))
    &sql(INSERT INTO SC_Data.Supplier (uid,name) VALUES ('SUP-0001-X','Foreign supplier'))
    Do ..PlaceOrder()
    Do $$$AssertEquals(..Count("SC_Data.PurchaseOrder","uid='CC-PO-CC-TEST-RELOAD'")+..Count("SC_Data.PurchaseOrderLine","uid='CC-PO-CC-TEST-RELOAD-L1'"),2,"a reorder's purchase order is in SCO")
    $$$ThrowOnError(##class(CrunchCo.Setup.Loader).Run(1))
    Do $$$AssertEquals(..Count("SC_Data.PurchaseOrder","uid='CC-PO-CC-TEST-RELOAD'")+..Count("SC_Data.PurchaseOrderLine","uid='CC-PO-CC-TEST-RELOAD-L1'"),0,"and a reload removes it, so the product can be reordered again")
    Do $$$AssertEquals(..Count("SC_Data.Location","uid='ZZ-FOREIGN'"),1,"foreign location survives a reload")
    Do $$$AssertEquals(..Count("SC_Data.Supplier","uid='SUP-0001-X'"),1,"foreign supplier survives a reload")
    &sql(DELETE FROM SC_Data.Location WHERE uid='ZZ-FOREIGN')
    &sql(DELETE FROM SC_Data.Supplier WHERE uid='SUP-0001-X')
}

/// A purchase order made for a reorder (Brief.PlaceOrder), left for the reload to remove.
ClassMethod PlaceOrder() [ Language = python ]
{
    import iris
    one = lambda sql: list(iris.sql.exec(sql))[0][0]
    iris.cls("CrunchCo.Brief").PlaceOrder("CC-TEST-RELOAD", {"supplierId": one("SELECT TOP 1 uid FROM SC_Data.Supplier ORDER BY uid"), "productId": one("SELECT TOP 1 uid FROM SC_Data.Product ORDER BY uid"),
        "qty": 3, "warehouseId": one("SELECT TOP 1 uid FROM SC_Data.Location ORDER BY uid"), "currency": "", "value": 9.0, "days": 1})
}

/// Reloading gives the same rows; Run() without force skips the (static) official reload.
Method TestIdempotent()
{
    Set exp = {}.%FromJSON(##class(CrunchCo.Setup.Loader).Expected()), it = exp.%GetIterator()
    While it.%GetNext(.t,.n) { Set before(t) = ..Count("SC_Data."_t) }
    Set hb = ..Count("CrunchCo_Data.HumidityReading"), ib = ..Count("SC_Data.Issue","triggerType='KPI'")
    $$$ThrowOnError(##class(CrunchCo.Setup.Loader).Run(1))
    $$$ThrowOnError(##class(CrunchCo.Setup.Loader).Run())
    Set it = exp.%GetIterator()
    While it.%GetNext(.t,.n) { Do $$$AssertEquals(..Count("SC_Data."_t),before(t),t_" unchanged") }
    Do $$$AssertEquals(..Count("CrunchCo_Data.HumidityReading"),hb,"humidity unchanged")
    Do $$$AssertEquals(..Count("SC_Data.Issue","triggerType='KPI'"),ib,"KPI issues unchanged")
    Do $$$AssertTrue(##class(%File).Exists("/tmp/crunchco.loaded"),"healthcheck marker written")
}

}
