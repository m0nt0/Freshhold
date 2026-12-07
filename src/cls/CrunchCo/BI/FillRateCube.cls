/// Cube behind the fill-rate KPIs: one fact per purchase order line (so `kpiissues`, which we never call on these KPIs, would map to the
/// right table). Measures are quantities, so any slice (supplier, warehouse) is a quantity-weighted combination, never an average of percentages.
/// In scope = the line has a shipment line, or it was never shipped and is overdue at asOf (promised date before it).
/// Delivered = shipment lines of shipments that arrived (actualTimeOfArrival <= asOf); in transit = the other shipment lines.
Class CrunchCo.BI.FillRateCube Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.PurchaseOrderLine ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="FillRateCube" displayName="Fill rate" sourceClass="SC.Data.PurchaseOrderLine" countMeasureName="%COUNT" defaultListing="LineListing">
  <dimension name="supplier" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.FillRateCube).Calc(%source.uid,&quot;supplier&quot;)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="warehouse" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.FillRateCube).Calc(%source.uid,&quot;warehouse&quot;)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="inScope" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(CrunchCo.BI.FillRateCube).Calc(%source.uid,&quot;scope&quot;)"/>
    </hierarchy>
  </dimension>
  <measure name="Ordered" sourceExpression="##class(CrunchCo.BI.FillRateCube).Calc(%source.uid,&quot;ordered&quot;)" aggregate="SUM" type="number"/>
  <measure name="Delivered" sourceExpression="##class(CrunchCo.BI.FillRateCube).Calc(%source.uid,&quot;delivered&quot;)" aggregate="SUM" type="number"/>
  <measure name="InTransit" sourceExpression="##class(CrunchCo.BI.FillRateCube).Calc(%source.uid,&quot;transit&quot;)" aggregate="SUM" type="number"/>
  <calculatedMember name="FillRate" dimension="Measures" valueExpression="IIF([Measures].[Ordered]=0,0,100*[Measures].[Delivered]/[Measures].[Ordered])"/>
  <calculatedMember name="InTransitRate" dimension="Measures" valueExpression="IIF([Measures].[Ordered]=0,0,100*[Measures].[InTransit]/[Measures].[Ordered])"/>
  <listing name="LineListing" listingType="table" fieldList="uid,purchaseOrderId,productId,quantity,shipToLocationId"/>
</cube>
}

/// Ordered, delivered and in-transit quantity of one line, and whether it is in scope. `sh` is a JSON list of [quantityShipped, arrival or null]
/// for the line's shipment lines, `due` the promised date. Returns JSON [ordered, delivered, inTransit, inScope].
ClassMethod Figures(q As %Numeric, due As %String, sh As %String, asof As %String) As %String [ Language = python ]
{
    import json
    s = json.loads(sh)
    d = sum(n for n, a in s if a and a <= asof)
    scope = bool(s) or bool(due and due < asof)
    return json.dumps([q if scope else 0, d, sum(n for n, a in s) - d, scope], separators=(",", ":"))
}

/// One value of one line (what = supplier | warehouse | scope | ordered | delivered | transit). Runs once per fact and value: 3 small queries each.
ClassMethod Calc(uid As %String, what As %String) As %String [ Language = python ]
{
    import iris, json
    one = lambda sql, a: next(iter(iris.sql.exec(sql, a)), (None,) * 4)
    q, req, loc, po = one("SELECT quantity,requestedDeliveryDate,shipToLocationId,purchaseOrderId FROM SC_Data.PurchaseOrderLine WHERE uid=?", uid)
    sup, com, preq, ploc = one("SELECT supplierId,committedDeliveryDate,requestedDeliveryDate,shipToLocationId FROM SC_Data.PurchaseOrder WHERE uid=?", po)
    sh = [(float(n), str(a)[:19] if a else None, str(w or "")) for n, a, w in iris.sql.exec(
        "SELECT l.quantityShipped, s.actualTimeOfArrival, s.destinationLocationId FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid=l.supplyShipmentId WHERE l.purchaseOrderLineId=?", uid)]
    o, d, t, scope = json.loads(iris.cls(__name__).Figures(float(q or 0), str(com or req or preq or "")[:19], json.dumps([x[:2] for x in sh]), iris.cls("CrunchCo.Config").AsOf()))
    if what == "supplier": return one("SELECT name FROM SC_Data.Supplier WHERE uid=?", sup)[0] or ""
    if what == "warehouse":
        w = loc or ploc or next((x[2] for x in sh if x[2]), "")
        return one("SELECT name FROM SC_Data.Location WHERE uid=?", w)[0] or w
    return {"scope": "Yes" if scope else "", "ordered": o, "delivered": d, "transit": t}[what]
}

}
