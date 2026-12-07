/// SQL views (schema CrunchCo_View) with Sam's numbers, for external BI tools that speak SQL (Apache Superset, see superset/).
/// Same rules as the cubes in this package, at Config.AsOf() (written into the views at install; Install() runs at every Loader.Run).
Class CrunchCo.BI.SupplyViews
{

/// [view name, SQL]; {A} is asOf. Due date of a shipment: its own committed date, else the PO's committed, then requested dates.
ClassMethod Views() [ Language = python ]
{
    due = "COALESCE(s.committedTimeOfArrival, po.committedDeliveryDate, s.requestedTimeOfArrival, po.requestedDeliveryDate)"
    return [
        ["SupplierDelivery", """SELECT supplier, COUNT(*) AS delivered, SUM(onTime) AS onTime, SUM(late) AS late,
 100.0*SUM(onTime)/COUNT(*) AS onTimePct, 100.0*SUM(late)/COUNT(*) AS latePct FROM (
 SELECT sup.name AS supplier, CASE WHEN s.actualTimeOfArrival <= {D} THEN 1 ELSE 0 END AS onTime, CASE WHEN s.actualTimeOfArrival > {D} THEN 1 ELSE 0 END AS late
 FROM SC_Data.SupplyShipment s JOIN SC_Data.Supplier sup ON sup.uid = s.supplierId LEFT JOIN SC_Data.PurchaseOrder po ON po.uid = s.purchaseOrder
 WHERE s.actualTimeOfArrival IS NOT NULL AND {D} IS NOT NULL) GROUP BY supplier""".replace("{D}", due)],
        ["FillRate", """SELECT supplier, SUM(ordered) AS ordered, SUM(delivered) AS delivered, SUM(inTransit) AS inTransit,
 100.0*SUM(delivered)/SUM(ordered) AS deliveredPct, 100.0*SUM(inTransit)/SUM(ordered) AS inTransitPct FROM (
 SELECT sup.name AS supplier, l.quantity AS ordered,
  (SELECT COALESCE(SUM(x.quantityShipped),0) FROM SC_Data.SupplyShipmentLine x JOIN SC_Data.SupplyShipment sh ON sh.uid = x.supplyShipmentId
   WHERE x.purchaseOrderLineId = l.uid AND sh.actualTimeOfArrival <= '{A}') AS delivered,
  (SELECT COALESCE(SUM(x.quantityShipped),0) FROM SC_Data.SupplyShipmentLine x JOIN SC_Data.SupplyShipment sh ON sh.uid = x.supplyShipmentId
   WHERE x.purchaseOrderLineId = l.uid AND (sh.actualTimeOfArrival IS NULL OR sh.actualTimeOfArrival > '{A}')) AS inTransit
 FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId JOIN SC_Data.Supplier sup ON sup.uid = po.supplierId
 WHERE EXISTS (SELECT 1 FROM SC_Data.SupplyShipmentLine x WHERE x.purchaseOrderLineId = l.uid)
    OR COALESCE(po.committedDeliveryDate, l.requestedDeliveryDate, po.requestedDeliveryDate) < '{A}') GROUP BY supplier"""],
        ["StockExpiry", """SELECT p.name AS product, i.quantity AS quantity, i.expirationDate AS expirationDate, d AS daysToExpiry,
 CASE WHEN d < 0 THEN '1 Expired' WHEN d <= 7 THEN '2 0-7 d' WHEN d <= 20 THEN '3 8-20 d' WHEN d <= 60 THEN '4 21-60 d' ELSE '5 61+ d' END AS bucket,
 CASE WHEN d < 21 THEN i.quantity ELSE 0 END AS cannotShip
 FROM (SELECT *, DATEDIFF('dd', '{A}', expirationDate) AS d FROM SC_Data.ProductInventory WHERE expirationDate IS NOT NULL) i JOIN SC_Data.Product p ON p.uid = i.productId"""],
        ["LateStoreOrders", """SELECT c.name AS customer, o.uid AS orderId, o.orderStatus AS status, COALESCE(o.committedShipDate, o.requestedShipDate) AS dueDate, o.orderValue AS orderValue
 FROM SC_Data.SalesOrder o JOIN SC_Data.Customer c ON c.uid = o.customerId
 WHERE LOWER(o.orderStatus) IN ('open','partialship') AND COALESCE(o.committedShipDate, o.requestedShipDate) < '{A}'
 AND EXISTS (SELECT 1 FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId = o.uid
   AND l.quantity > (SELECT COALESCE(SUM(s.quantityShipped),0) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid))"""],
        ["RevenueByBasket", """SELECT p.name AS basket, SUM(l.quantity) AS units, SUM(l.value) AS revenue
 FROM SC_Data.SalesOrderLine l JOIN SC_Data.Product p ON p.uid = l.productId GROUP BY p.name"""],
    ]
}

/// (Re)create the views at the current asOf. Raises on SQL errors.
ClassMethod Install() As %Integer [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    asof = iris.cls("CrunchCo.Config").AsOf()[:19]
    for name, sql in me.Views():
        full = "CrunchCo_View." + name
        iris.sql.exec("DROP VIEW IF EXISTS " + full)
        iris.sql.exec("CREATE VIEW " + full + " AS " + sql.replace("{A}", asof))
    return len(me.Views())
}

}
