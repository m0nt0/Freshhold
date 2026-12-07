/// Cube behind LateSalesOrders: one fact per sales order. Late = status in Config.OpenStatuses() with a line still to ship, and the committed
/// ship date (else the requested one) is before Config.AsOf() at build time.
Class CrunchCo.BI.OrderBookCube Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.SalesOrder ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="OrderBookCube" displayName="Store orders" sourceClass="SC.Data.SalesOrder" countMeasureName="%COUNT" defaultListing="OrderListing">
  <dimension name="customer" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.OrderBookCube).CustomerName(%source.customerId)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="status" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="%source.orderStatus" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="lateOrder" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="$select(##class(CrunchCo.BI.OrderBookCube).Late(%source.uid,%source.orderStatus,%source.committedShipDate,%source.requestedShipDate):&quot;Late&quot;,1:&quot;OnSchedule&quot;)"/>
    </hierarchy>
  </dimension>
  <measure name="LateOrders" displayName="Late orders" sourceExpression="##class(CrunchCo.BI.OrderBookCube).Late(%source.uid,%source.orderStatus,%source.committedShipDate,%source.requestedShipDate)" aggregate="SUM" type="integer"/>
  <measure name="OrderValue" displayName="Order value" sourceProperty="orderValue" aggregate="SUM" type="number"/>
  <listing name="OrderListing" listingType="table" fieldList="uid,customerId,orderStatus,committedShipDate,requestedShipDate,orderValue"/>
</cube>
}

ClassMethod CustomerName(uid As %String) As %String [ Language = python ]
{
    import iris
    for r in iris.sql.exec("SELECT name FROM SC_Data.Customer WHERE uid=?", uid or ""): return r[0] or uid
    return uid or ""
}

/// 1 when something is still to ship (status open/partial, a line with remaining quantity) and its committed (else requested) ship date is before asOf.
ClassMethod Late(uid As %String, status As %String, com As %String, req As %String) As %Integer [ Language = python ]
{
    import iris
    due = str(com or req or "")
    if not due or due[:19] >= iris.cls("CrunchCo.Config").AsOf() or (status or "").lower() not in iris.cls("CrunchCo.Config").OpenStatuses().split(","): return 0
    # stale headers: an order whose lines are all shipped is not late
    for r in iris.sql.exec("SELECT 1 FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId=? AND l.quantity > (SELECT COALESCE(SUM(s.quantityShipped),0) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId=l.uid)", uid): return 1
    return 0
}

}
