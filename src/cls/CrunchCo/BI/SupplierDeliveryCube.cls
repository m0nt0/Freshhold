/// Cube for the supplier KPIs SCO's SupplyShipmentCube cannot express (delay days, at risk) and for filtering
/// every supplier KPI by warehouse (SCO's cube has no warehouse dimension).
/// One fact per SHIPMENT (not per line): SCO's `kpiissues` maps the cube's fact ids to the KPI baseObject table,
/// so the cube source must be SC.Data.SupplyShipment for the issues to point at shipments.
/// Committed date = the shipment's own, else its purchase order's (committed, then requested). Delivery measures and the
/// late/on-time flags are empty for in-transit shipments; atRiskShipment flags in-transit ones already past that date.
Class CrunchCo.BI.SupplierDeliveryCube Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.SupplyShipment ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="SupplierDeliveryCube" displayName="Supplier Delivery" sourceClass="SC.Data.SupplyShipment" countMeasureName="%COUNT" defaultListing="ShipmentListing">
  <dimension name="supplier" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).SupplierName(%source.supplierId)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="warehouse" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).WarehouseName(%source.destinationLocationId)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="lateShipment" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).LateFlag(##class(CrunchCo.BI.SupplierDeliveryCube).Due(%source.committedTimeOfArrival,%source.requestedTimeOfArrival,%source.purchaseOrder),%source.actualTimeOfArrival)"/>
    </hierarchy>
  </dimension>
  <dimension name="onTimeShipment" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).OnTimeFlag(##class(CrunchCo.BI.SupplierDeliveryCube).Due(%source.committedTimeOfArrival,%source.requestedTimeOfArrival,%source.purchaseOrder),%source.actualTimeOfArrival)"/>
    </hierarchy>
  </dimension>
  <dimension name="atRiskShipment" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).AtRiskFlag(##class(CrunchCo.BI.SupplierDeliveryCube).Due(%source.committedTimeOfArrival,%source.requestedTimeOfArrival,%source.purchaseOrder),%source.actualTimeOfArrival,##class(CrunchCo.BI.SupplierDeliveryCube).Eta(%source.updatedEta,%source.estimatedTimeOfArrival))"/>
    </hierarchy>
  </dimension>
  <dimension name="deliveredShipment" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).DeliveredFlag(%source.actualTimeOfArrival)"/>
    </hierarchy>
  </dimension>
  <dimension name="month" hasAll="false" type="time" sourceProperty="committedTimeOfArrival">
    <hierarchy name="H1">
      <level name="month" timeFunction="MonthYear"/>
    </hierarchy>
  </dimension>
  <measure name="DelayDays" displayName="Delay days" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).DelayDays(##class(CrunchCo.BI.SupplierDeliveryCube).Due(%source.committedTimeOfArrival,%source.requestedTimeOfArrival,%source.purchaseOrder),%source.actualTimeOfArrival)" aggregate="AVG" type="number" scale="2"/>
  <measure name="DeliveredCount" displayName="Delivered" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).Is(##class(CrunchCo.BI.SupplierDeliveryCube).DeliveredFlag(%source.actualTimeOfArrival),&quot;Delivered&quot;)" aggregate="SUM" type="integer"/>
  <measure name="OnTimeCount" displayName="On time" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).Is(##class(CrunchCo.BI.SupplierDeliveryCube).OnTimeFlag(##class(CrunchCo.BI.SupplierDeliveryCube).Due(%source.committedTimeOfArrival,%source.requestedTimeOfArrival,%source.purchaseOrder),%source.actualTimeOfArrival),&quot;OnTime&quot;)" aggregate="SUM" type="integer"/>
  <measure name="LateCount" displayName="Late" sourceExpression="##class(CrunchCo.BI.SupplierDeliveryCube).Is(##class(CrunchCo.BI.SupplierDeliveryCube).LateFlag(##class(CrunchCo.BI.SupplierDeliveryCube).Due(%source.committedTimeOfArrival,%source.requestedTimeOfArrival,%source.purchaseOrder),%source.actualTimeOfArrival),&quot;Late&quot;)" aggregate="SUM" type="integer"/>
  <calculatedMember name="OnTimeRate" dimension="Measures" valueExpression="IIF([Measures].[DeliveredCount]=0,0,100*[Measures].[OnTimeCount]/[Measures].[DeliveredCount])"/>
  <listing name="ShipmentListing" listingType="table" fieldList="uid,status,supplierId,destinationLocationId,committedTimeOfArrival,actualTimeOfArrival"/>
</cube>
}

/// Helpers below run once per fact row (1777 shipments in the official dataset): Python keeps the cube build to a few seconds.
ClassMethod WarehouseName(uid As %String) As %String [ Language = python ]
{
    import iris
    if not uid: return ""
    for r in iris.sql.exec("SELECT name FROM SC_Data.Location WHERE uid=?", uid): return r[0]
    return uid
}

ClassMethod SupplierName(uid As %String) As %String [ Language = python ]
{
    import iris
    if not uid: return ""
    for r in iris.sql.exec("SELECT name FROM SC_Data.Supplier WHERE uid=?", uid): return r[0]
    return uid
}

/// "Late" for a delivered shipment that arrived after its committed time, else empty.
ClassMethod LateFlag(com As %String, act As %String) As %String [ Language = python ]
{
    return "Late" if act and com and act > com else ""
}

/// "OnTime" for a delivered shipment that arrived on or before its due date, else empty.
ClassMethod OnTimeFlag(com As %String, act As %String) As %String [ Language = python ]
{
    return "OnTime" if act and com and act <= com else ""
}

/// "AtRisk" for an in-transit shipment already past its due date (asOf) or whose ETA (updated, else estimated) is after it, else empty.
ClassMethod AtRiskFlag(com As %String, act As %String, eta As %String) As %String [ Language = python ]
{
    import iris
    if act or not com: return ""
    return "AtRisk" if iris.cls("CrunchCo.Config").AsOf() > com or (eta and eta > com) else ""
}

/// The ETA to trust: the tracking provider's updated one, else the original estimate.
ClassMethod Eta(updated As %String, estimate As %String) As %String
{
    Quit $select(updated '= "":updated, 1:estimate)
}

/// Date the shipment is measured against: its own committed date, else the purchase order's committed, then requested date.
ClassMethod Due(com As %String, req As %String, po As %String) As %String [ Language = python ]
{
    import iris
    if com: return com
    for c, r in iris.sql.exec("SELECT committedDeliveryDate, requestedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid=?", po or ""):
        return str(c or req or r or "")
    return str(req or "")
}

/// 1 when the flag equals the wanted member (for the count measures behind the BI pivots).
ClassMethod Is(flag As %String, want As %String) As %Integer
{
    Quit (flag=want)
}

ClassMethod DeliveredFlag(act As %String) As %String [ Language = python ]
{
    return "Delivered" if act else "InTransit"
}

/// Days late (negative = early); empty while in transit.
ClassMethod DelayDays(com As %String, act As %String) As %Numeric [ Language = python ]
{
    from datetime import datetime
    if not com or not act: return None
    f = lambda s: datetime.strptime(s[:19], "%Y-%m-%d %H:%M:%S")
    return round((f(act) - f(com)).total_seconds() / 86400, 2)
}

}
