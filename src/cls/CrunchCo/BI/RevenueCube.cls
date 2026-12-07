/// Cube behind RevenueByProduct: one fact per sales order line; Revenue = line value (quantity x unit price, as loaded).
Class CrunchCo.BI.RevenueCube Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.SalesOrderLine ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="RevenueCube" displayName="Revenue" sourceClass="SC.Data.SalesOrderLine" countMeasureName="%COUNT" defaultListing="LineListing">
  <dimension name="product" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.RevenueCube).ProductName(%source.productId)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <measure name="Revenue" displayName="Revenue" sourceProperty="value" aggregate="SUM" type="number"/>
  <measure name="Units" displayName="Units" sourceProperty="quantity" aggregate="SUM" type="number"/>
  <listing name="LineListing" listingType="table" fieldList="uid,salesOrderId,productId,quantity,value"/>
</cube>
}

ClassMethod ProductName(uid As %String) As %String [ Language = python ]
{
    import iris
    for r in iris.sql.exec("SELECT name FROM SC_Data.Product WHERE uid=?", uid or ""): return r[0] or uid
    return uid or ""
}

}
