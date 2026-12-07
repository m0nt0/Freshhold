/// Cube behind ExpiringInventoryPct: one fact per inventory lot. ExpiringQty = quantity that cannot ship at asOf, i.e. expired or with
/// fewer than Config.ShipDays() days left (calendar days, same rule as GET /lots/next). The flags use Config.AsOf() at build time.
Class CrunchCo.BI.StockExpiryCube Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.ProductInventory ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="StockExpiryCube" displayName="Stock expiry" sourceClass="SC.Data.ProductInventory" countMeasureName="%COUNT" defaultListing="LotListing">
  <dimension name="product" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.StockExpiryCube).Calc(%source.productId,%source.siteLocationId,%source.expirationDate,&quot;product&quot;)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="warehouse" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.StockExpiryCube).Calc(%source.productId,%source.siteLocationId,%source.expirationDate,&quot;warehouse&quot;)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="bucket" hasAll="false">
    <hierarchy name="H1">
      <level name="label" sourceExpression="##class(CrunchCo.BI.StockExpiryCube).Calc(%source.productId,%source.siteLocationId,%source.expirationDate,&quot;bucket&quot;)"/>
    </hierarchy>
  </dimension>
  <measure name="Quantity" displayName="On hand" sourceProperty="quantity" aggregate="SUM" type="number"/>
  <measure name="ExpiringQty" displayName="Cannot ship" sourceExpression="##class(CrunchCo.BI.StockExpiryCube).Calc(%source.productId,%source.siteLocationId,%source.expirationDate,&quot;expiring&quot;,%source.quantity)" aggregate="SUM" type="number"/>
  <calculatedMember name="ExpiringPct" dimension="Measures" valueExpression="IIF([Measures].[Quantity]=0,0,100*[Measures].[ExpiringQty]/[Measures].[Quantity])"/>
  <listing name="LotListing" listingType="table" fieldList="uid,productId,siteLocationId,lotNumber,quantity,expirationDate"/>
</cube>
}

/// One value of one lot (what = product | warehouse | bucket | expiring). Buckets carry a digit so they sort in time order.
ClassMethod Calc(pid As %String, loc As %String, exp As %String, what As %String, qty As %Numeric = 0) As %String [ Language = python ]
{
    import iris
    from datetime import date
    one = lambda sql, a: next(iter(iris.sql.exec(sql, a)), (None, None, None))
    if what == "product": return one("SELECT name FROM SC_Data.Product WHERE uid=?", pid)[0] or pid
    if what == "warehouse":
        n, reg, typ = one("SELECT name, region, type FROM SC_Data.Location WHERE uid=?", loc)
        return (one("SELECT name FROM SC_Data.Location WHERE uid=?", reg)[0] or reg) if reg else n or loc
    if not exp: return "6 No date" if what == "bucket" else 0
    d = (date.fromisoformat(str(exp)[:10]) - date.fromisoformat(iris.cls("CrunchCo.Config").AsOf()[:10])).days
    if what == "expiring": return float(qty or 0) if d < iris.cls("CrunchCo.Config").ShipDays() else 0
    return "1 Expired" if d < 0 else "2 0-7 d" if d <= 7 else "3 8-20 d" if d <= 20 else "4 21-60 d" if d <= 60 else "5 61+ d"
}

}
