Class CrunchCo.Tests.KPI Extends %UnitTest.TestCase
{

/// label -> value for a KPI expanded by supplier; returns the number of suppliers
ClassMethod Values(kpi As %String, Output v) As %Integer
{
    Kill v
    Set r = ..Call("scbi/v1/kpi/values/"_kpi_"?expandDimension=supplier")
    Set it = r.values.%GetIterator()
    While it.%GetNext(.k,.o) { Set v(o.label) = o.value }
    Quit r.values.%Size()
}

/// GET on the SCO API, parsed.
ClassMethod Call(path As %String) As %DynamicObject
{
    Quit ##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Setup.Loader).Call("GET",path))
}

ClassMethod Scalar(sql As %String, args... As %String) As %String
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,sql,args...)
    Do rs.%Next()
    Quit rs.%GetData(1)
}

ClassMethod Demo() As %Boolean
{
    Quit ##class(CrunchCo.Config).Dataset()="demo"
}

Method TestDefinitions()
{
    Set n = ..Scalar("SELECT COUNT(DISTINCT supplierId) FROM SC_Data.SupplyShipment")
    Do $$$AssertTrue(n>0,"suppliers with shipments")
    For k="SupplierLateDeliveryRate","SupplierOnTimeRate","SupplierAvgDelayDays","SupplierFillRate","SupplierInTransitRate","SupplierOrderedQty","SupplierDeliveredQty","SupplierInTransitQty" {
        Set d = ..Call("scbi/v1/kpi/definitions/"_k)
        Do $$$AssertEquals(d.name,k,"definition "_k)
        // the fill KPIs cover every supplier with a line in scope (a supplier with only future, never shipped lines has none)
        If (k["Fill")||(k["Transit")||(k["Qty") { Do $$$AssertTrue(..Values(k,.v)>=n,"at least "_n_" suppliers for "_k) Continue }
        Do $$$AssertEquals(..Values(k,.v),n,n_" suppliers for "_k)
    }
}

/// Late shipments and delivered shipments behind the late-rate KPI equal a plain SQL count (committed vs actual arrival).
Method TestLateRateMatchesSql()
{
    Set g = ..Call("scbi/v1/kpi/values/SupplierLateDeliveryRate").values.%Get(0).details
    Do $$$AssertEquals(g.rawValue,..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival>committedTimeOfArrival"),"late shipments")
    Do $$$AssertEquals(g.baseValue,..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NOT NULL"),"delivered shipments")
    // per supplier, by name
    Set it = ..Call("scbi/v1/kpi/values/SupplierLateDeliveryRate?expandDimension=supplier").values.%GetIterator()
    While it.%GetNext(,.v) {
        Do $$$AssertEquals(v.details.rawValue,..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment s JOIN SC_Data.Supplier u ON u.uid=s.supplierId WHERE u.name=? AND s.actualTimeOfArrival>s.committedTimeOfArrival",v.label),v.label_" late")
    }
}

/// Average delay (days) of delivered shipments equals SQL.
Method TestAvgDelayMatchesSql()
{
    Set v = ..Call("scbi/v1/kpi/values/SupplierAvgDelayDays").values.%Get(0).value
    Set sql = ..Scalar("SELECT AVG(DATEDIFF('second',committedTimeOfArrival,actualTimeOfArrival))/86400.0 FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NOT NULL")
    Do $$$AssertTrue($zabs(v-sql)<0.01,"avg delay "_v_" = "_sql)
}

Method TestLateSuppliersRankWorse()
{
    If '..Demo() { Do $$$AssertSkipped("demo suppliers have seeded personas") Quit }
    Do ..Values("SupplierLateDeliveryRate",.l)
    Do ..Values("SupplierAvgDelayDays",.d)
    For s="Golden Grain Mills","Pure Peak Dairy" {
        For b="SlowBoat Imports","Tortoise Snacks Ltd" {
            Do $$$AssertTrue(l(b)>l(s),b_" late rate > "_s)
            Do $$$AssertTrue(d(b)>d(s),b_" delay > "_s)
        }
    }
}

Method TestShortShipperLowestFillRate()
{
    Do ..Values("SupplierFillRate",.f)
    If '..Demo() {
        Set s = "", ok = 1
        For { Set s = $order(f(s)) Quit:s=""  If (f(s)<=0)||(f(s)>100) { Set ok = 0 } }
        Do $$$AssertTrue(ok,"official: fill rates within (0,100]")
        Quit
    }
    Set name = ""
    &sql(SELECT name INTO :name FROM SC_Data.Supplier WHERE uid='CC-SUP-08')
    Set s = ""
    For {
        Set s = $order(f(s))
        Quit:s=""
        If s'=name { Do $$$AssertTrue(f(name)<f(s),name_" fill < "_s) }
    }
}

/// Every KPI can be expanded by and filtered on the warehouse dimension; slices add up to the global numbers.
Method TestWarehouseDimension()
{
    Set nw = ..Scalar("SELECT COUNT(DISTINCT destinationLocationId) FROM SC_Data.SupplyShipment")
    // the busiest warehouse: a slice where a supplier has no delivery makes SCO's percentage KPI divide by zero (see FINDINGS)
    Set wn = ..Scalar("SELECT TOP 1 l.name FROM SC_Data.Location l JOIN SC_Data.SupplyShipment s ON s.destinationLocationId=l.uid GROUP BY l.name ORDER BY COUNT(*) DESC")
    Set ns = ..Scalar("SELECT COUNT(DISTINCT s.supplierId) FROM SC_Data.SupplyShipment s JOIN SC_Data.Location l ON l.uid=s.destinationLocationId WHERE l.name=?",wn)
    For k="SupplierLateDeliveryRate","SupplierAvgDelayDays" {
        Set r = ..Call("scbi/v1/kpi/values/"_k_"?expandDimension=warehouse")
        Do $$$AssertEquals(r.values.%Size(),nw,k_" expands to "_nw_" warehouse(s)")
        Set f = ..Call("scbi/v1/kpi/values/"_k_"?expandDimension=supplier&kpiFilter="_$zconvert("(warehouse,"_wn_")","O","URL"))
        Do $$$AssertEquals(f.values.%Size(),ns,k_" filtered by "_wn_", per supplier")
    }
    Set r = ..Call("scbi/v1/kpi/values/SupplierLateDeliveryRate?expandDimension=warehouse")
    Set it = r.values.%GetIterator(), late = 0, del = 0
    While it.%GetNext(,.v) { Set late = late+v.details.rawValue, del = del+v.details.baseValue }
    Set g = ..Call("scbi/v1/kpi/values/SupplierLateDeliveryRate").values.%Get(0).details
    Do $$$AssertEquals(late,g.rawValue,"late shipments add up")
    Do $$$AssertEquals(del,g.baseValue,"delivered shipments add up")
}

/// Per-line figures: split line, short line, in transit, never shipped overdue (in scope) and never shipped due later (out of scope).
Method TestFigures()
{
    Set asof = "2026-12-11 23:59:59"
    // ordered 100, delivered 40, in transit 40: the 40 / 40 / 100 example, over two shipments of one line
    Do $$$AssertEquals(..Figures(100,"2026-12-01 00:00:00",[[40,"2026-12-05 09:00:00"],[40,""]],asof),"[100,40,40,true]","split line: one delivered, one in transit")
    Do $$$AssertEquals(..Figures(100,"2026-12-01 00:00:00",[[90,"2026-12-05 09:00:00"]],asof),"[100,90,0,true]","short line")
    Do $$$AssertEquals(..Figures(100,"2026-12-01 00:00:00",[[100,"2026-12-20 09:00:00"]],asof),"[100,0,100,true]","arrival after asOf is in transit")
    Do $$$AssertEquals(..Figures(100,"2026-12-01 00:00:00",[],asof),"[100,0,0,true]","never shipped, overdue: in scope")
    Do $$$AssertEquals(..Figures(100,"2027-01-01 00:00:00",[],asof),"[0,0,0,false]","never shipped, due later: out of scope")
    Do $$$AssertEquals(..Figures(100,"",[],asof),"[0,0,0,false]","never shipped, no date: out of scope")
}

ClassMethod Figures(q, due, sh As %DynamicArray, asof) As %String
{
    Quit ##class(CrunchCo.BI.FillRateCube).Figures(q,due,sh.%ToJSON(),asof)
}

/// The fill KPIs equal a plain SQL recomputation, globally and per supplier: ordered over in-scope lines, delivered and in transit over
/// the shipment lines; the quantity weighting makes the supplier and warehouse values add up to the global one.
Method TestFillKpisMatchSql()
{
    Set asof = ##class(CrunchCo.Config).AsOf()
    Set from = " FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder o ON o.uid=l.purchaseOrderId JOIN SC_Data.Supplier u ON u.uid=o.supplierId"
    Set scope = " WHERE (EXISTS (SELECT 1 FROM SC_Data.SupplyShipmentLine x WHERE x.purchaseOrderLineId=l.uid) OR COALESCE(o.committedDeliveryDate,l.requestedDeliveryDate,o.requestedDeliveryDate)<'"_asof_"')"
    Set sl = " FROM SC_Data.SupplyShipmentLine x JOIN SC_Data.SupplyShipment s ON s.uid=x.supplyShipmentId JOIN SC_Data.PurchaseOrderLine l ON l.uid=x.purchaseOrderLineId JOIN SC_Data.PurchaseOrder o ON o.uid=l.purchaseOrderId JOIN SC_Data.Supplier u ON u.uid=o.supplierId WHERE "
    Set tot = 0
    Set it = ..Call("scbi/v1/kpi/values/SupplierOrderedQty?expandDimension=supplier").values.%GetIterator()
    While it.%GetNext(,.v) {
        Set n = v.label
        Set ord = ..Scalar("SELECT SUM(l.quantity)"_from_scope_" AND u.name=?",n)
        Set del = +..Scalar("SELECT SUM(x.quantityShipped)"_sl_"s.actualTimeOfArrival<=? AND u.name=?",asof,n)
        Set tr = +..Scalar("SELECT SUM(x.quantityShipped)"_sl_"(s.actualTimeOfArrival IS NULL OR s.actualTimeOfArrival>?) AND u.name=?",asof,n)
        Set f = ..Call("scbi/v1/kpi/values/SupplierFillRate?kpiFilter="_$zconvert("(supplier,"_n_")","O","URL")).values.%Get(0).value
        Set t = ..Call("scbi/v1/kpi/values/SupplierInTransitRate?kpiFilter="_$zconvert("(supplier,"_n_")","O","URL")).values.%Get(0).value
        Do $$$AssertEquals(v.value,ord,n_" ordered")
        Do $$$AssertTrue($zabs(f-(100*del/ord))<0.001,n_" fill "_f_" = "_(100*del/ord))
        Do $$$AssertTrue($zabs(t-(100*tr/ord))<0.001,n_" in transit "_t_" = "_(100*tr/ord))
        Do $$$AssertTrue((del+tr)<=ord,n_" delivered + in transit <= ordered (no overshipping)")
        Set tot = tot+ord
    }
    Do $$$AssertEquals(..Call("scbi/v1/kpi/values/SupplierOrderedQty").values.%Get(0).value,tot,"supplier quantities add up")
    Set it = ..Call("scbi/v1/kpi/values/SupplierDeliveredQty?expandDimension=warehouse").values.%GetIterator(), d = 0
    While it.%GetNext(,.v) { Set d = d+v.value }
    Do $$$AssertEquals(d,..Call("scbi/v1/kpi/values/SupplierDeliveredQty").values.%Get(0).value,"warehouse delivered quantities add up")
    Set g = ..Call("scbi/v1/kpi/values/SupplierFillRate").values.%Get(0).value
    Do $$$AssertTrue($zabs(g-(100*d/tot))<0.001,"global fill = total delivered / total ordered")
}

/// On-time = delivered on or before the committed date: matches SQL, complements the late rate, thresholds as defined (watching 90, warning 80).
Method TestOnTimeRate()
{
    Set d = ..Call("scbi/v1/kpi/definitions/SupplierOnTimeRate")
    Do $$$AssertEquals(d.watchingThreshold,90,"watching below 90")
    Do $$$AssertEquals(d.warningThreshold,80,"warning below 80")
    Set g = ..Call("scbi/v1/kpi/values/SupplierOnTimeRate").values.%Get(0).details
    Set l = ..Call("scbi/v1/kpi/values/SupplierLateDeliveryRate").values.%Get(0).details
    Do $$$AssertEquals(g.rawValue,..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival<=committedTimeOfArrival"),"on-time shipments")
    Do $$$AssertEquals(g.rawValue+l.rawValue,g.baseValue,"on-time + late = delivered")
    Set it = ..Call("scbi/v1/kpi/values/SupplierOnTimeRate?expandDimension=supplier").values.%GetIterator()
    While it.%GetNext(,.v) {
        Do $$$AssertEquals(v.details.rawValue,..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment s JOIN SC_Data.Supplier u ON u.uid=s.supplierId WHERE u.name=? AND s.actualTimeOfArrival<=s.committedTimeOfArrival",v.label),v.label_" on time")
    }
}

/// In-transit shipments past their committed date (asOf past it, or ETA after it) are counted by the KPI and raise one issue each.
Method TestInboundAtRisk()
{
    Set asof = ##class(CrunchCo.Config).AsOf()
    If ..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL")=0 { Do $$$AssertSkipped("no in-transit shipments") Quit }
    Set n = ..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL AND committedTimeOfArrival IS NOT NULL AND (committedTimeOfArrival<? OR estimatedTimeOfArrival>committedTimeOfArrival)",asof)
    Set g = ..Call("scbi/v1/kpi/values/SupplierInboundAtRisk").values.%Get(0).details
    Do $$$AssertEquals(g.rawValue,n,"at-risk shipments match SQL")
    Do $$$AssertEquals(g.baseValue,..Scalar("SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL"),"base = in transit")
    Do $$$AssertEquals(..Scalar("SELECT COUNT(*) FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid=i.impactedObjectId WHERE i.triggerType='KPI' AND i.triggerObjectId='SupplierInboundAtRisk' AND s.actualTimeOfArrival IS NULL"),n,"one issue per at-risk shipment, all in transit")
}

/// Rerunning the loader must not accumulate KPI issues.
Method TestIssuesStableAcrossRuns()
{
    Set before = ..KpiIssues()
    Do $$$AssertTrue(before>0,"KPI issues raised")
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid=i.impactedObjectId WHERE i.triggerType='KPI' AND i.impactedObjectType='SupplyShipment'")
    Do rs.%Next()
    Do $$$AssertEquals(rs.%GetData(1),before,"KPI issues point at shipments")
    $$$ThrowOnError(##class(CrunchCo.Setup.Loader).Run(1))
    Do $$$AssertEquals(..KpiIssues(),before,"KPI issue count stable after rerun")
}

ClassMethod KpiIssues() As %Integer
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) FROM SC_Data.Issue WHERE triggerType='KPI'")
    Do rs.%Next()
    Quit rs.%GetData(1)
}

}
