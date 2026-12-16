/// Scenario template "FreshholdSupply" for SCO's scenario analysis module (scsam): goods are late, at risk or short, two ways out.
///  - WaitForGoods: keep what is on the way;
///  - ReorderFromSupplier: reorder the component from each other supplier that already delivered it (the preprocessor lists them; only the snapshot gets the purchase order).
/// Context kind = "shipment" (a supplier shipment at risk) or "lowstock" (a product under its minimum stock). Validation: a reorder needs an active supplier with a delivery
/// and a known lead time in the data; waiting for a low-stock product needs a shipment on the way. Impacts, with the definitions of CrunchCo.Issue.Options:
///  - days: shipment wait = the longest of the supplier's median historical delay, the days already late and the ETA past the committed date; low-stock wait = days to the soonest
///    ETA of the shipments on the way (0 when it is already past); reorder = median lead time (actual arrival - order date) of that supplier's deliveries of the component;
///  - cost: shipment wait = value of the store orders held back (in the context, a property of the issue); low-stock wait = 0; reorder = quantity x the supplier's weighted unit cost (0 when the data has none).
/// Everything reads the snapshot (snapshot.Query), nothing runs against SC_Data. The call action (CrunchCo.SAM.NoAction) places no order (the purchase order of a reorder comes from Brief.CloseIssue). Recommendation: CrunchCo.SAM.Functions.SupplyBetter.
Class CrunchCo.SAM.Supply
{

ClassMethod Name() As %String
{
    Quit "FreshholdSupply"
}

/// The template JSON.
ClassMethod Template() As %String [ Language = python ]
{
    import json
    P = ["kind", "mode", "chosenSupplier", "ownSupplierId", "shipmentId", "productId", "warehouseId", "quantity", "orderValue"]
    cls = lambda m: "##class(CrunchCo.SAM.Supply).%s()" % m
    return json.dumps({"name": "FreshholdSupply",
        "transformation": {"name": "SupplyStrategies", "rules": [
            {"description": "Keep what is on the way and wait", "name": "WaitForGoods", "type": "ObjectScript", "expression": cls("Wait"), "parameters": ["productId"], "callAction": "CrunchCo.SAM.NoAction"},
            {"description": "Reorder the component from a supplier that already delivered it", "name": "ReorderFromSupplier", "type": "ObjectScript", "expression": cls("Reorder"),
             "parameters": ["productId", "quantity", "warehouseId"],
             "preprocessor": {"expression": cls("Suppliers"), "type": "ObjectScript", "parameters": ["productId", "ownSupplierId"], "transformationParameterIdx": 1, "transformationParameter": "supplierId"},
             "callAction": "CrunchCo.SAM.NoAction"},
            {"description": "Move stock from another warehouse", "name": "MoveFromWarehouse", "type": "ObjectScript", "expression": cls("Move"), "parameters": ["productId", "quantity", "warehouseId"],
             "preprocessor": {"expression": cls("Warehouses"), "type": "ObjectScript", "parameters": ["productId", "warehouseId"], "transformationParameterIdx": 1, "transformationParameter": "fromWarehouseId"},
             "callAction": "CrunchCo.SAM.NoAction"}]},
        "validation": {"name": "SupplyValidations", "rules": [
            {"description": "Reorder: active supplier with a delivery and a lead time in the data; wait: something is on the way", "name": "SupplyPossible", "type": "ObjectScript", "expression": cls("Check"), "parameters": P}]},
        "impact": {"name": "SupplyImpacts", "rules": [
            {"description": "Days until the goods are here", "name": "TimeDays", "type": "ObjectScript", "expression": cls("Days"), "parameters": P},
            {"description": "Money at stake", "name": "CostAmount", "type": "ObjectScript", "expression": cls("Cost"), "parameters": P}]},
        "recommendation": "CrunchCo.SAM.SupplyRule",
        "transformationValidationRulesMapping": [{"transformationRuleName": n, "validationRuleNames": ["SupplyPossible"]} for n in ("WaitForGoods", "ReorderFromSupplier", "MoveFromWarehouse")]}, separators=(",", ":"))
}

/// Component names of the template, in the order to delete them (transformation, validation, impact and their rules are stored apart from the template).
ClassMethod Parts() As %String
{
    Quit "templates/FreshholdSupply,transformations/SupplyStrategies,validations/SupplyValidations,impacts/SupplyImpacts,transformationrules/WaitForGoods,transformationrules/ReorderFromSupplier,transformationrules/MoveFromWarehouse,validationrules/SupplyPossible,impactrules/TimeDays,impactrules/CostAmount"
}

/// Suppliers other than the shipment's own that delivered the product (history up to the data's date). Preprocessor: reads the real tables, writes nothing.
ClassMethod Suppliers(productId As %String, ownSupplierId As %String, samRunContext As %DynamicObject) As %ListOfDataTypes [ Language = python ]
{
    import iris
    out = iris.cls("%ListOfDataTypes")._New()
    for (u,) in iris.sql.exec("SELECT DISTINCT s.supplierId FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId=s.uid WHERE l.productId=? AND s.supplierId IS NOT NULL AND s.supplierId<>?"
            " AND s.actualTimeOfArrival <= ? ORDER BY s.supplierId", productId, ownSupplierId or "-", iris.cls("CrunchCo.Config").AsOf()): out.Insert(u)
    return out
}

/// Other warehouses that hold shippable stock of the product (preprocessor; reads the real tables, writes nothing). Nothing on a one-warehouse dataset.
ClassMethod Warehouses(productId As %String, warehouseId As %String, samRunContext As %DynamicObject) As %ListOfDataTypes [ Language = python ]
{
    import iris
    out = iris.cls("%ListOfDataTypes")._New()
    for w in iris.cls("CrunchCo.Issue.Options").Holders(productId, warehouseId, iris.cls("CrunchCo.Config").AsOf()): out.Insert(w)
    return out
}

/// Rows of a snapshot query as tuples of n columns (n = 0 for a statement).
ClassMethod Rows(snapshot, sql, params, n) As %SYS.Python [ Language = python ]
{
    import iris
    a = iris.cls("%DynamicArray")._New()
    for p in params: a._Push(p)
    rs = snapshot.Query(sql, a)
    out = []
    while rs._Next(): out.append(tuple(rs._GetData(i + 1) for i in range(n)))
    return out
}

ClassMethod Wait(productId As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status [ Language = python ]
{
    import iris
    iris.cls("SC.Core.Analytics.SAM.Util.SAMLogger").LogInfo(samRunContext, snapshot.uid, "Wait for " + productId)
    snapshot.AddContext("", "", "mode", "wait")
    snapshot.AddContext("", "", "chosenSupplier", "-")
    return 1
}

/// Puts the reorder in the snapshot only (a purchase order and its line, as in the guide's example).
ClassMethod Reorder(supplierId As %String, productId As %String, quantity As %String, warehouseId As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status [ Language = python ]
{
    import iris
    me, G = iris.cls(__name__), iris.cls("%SYSTEM.Util")
    po = G.CreateGUID()
    iris.cls("SC.Core.Analytics.SAM.Util.SAMLogger").LogInfo(samRunContext, snapshot.uid, "Reorder %s from %s" % (productId, supplierId))
    me.Rows(snapshot, "INSERT INTO SC_Data.PurchaseOrder(uid, supplierId, shipToLocationId) VALUES (?, ?, ?)", [po, supplierId, warehouseId], 0)
    me.Rows(snapshot, "INSERT INTO SC_Data.PurchaseOrderLine(uid, purchaseOrderId, productId, shipToLocationId, lineNumber, quantity) VALUES (?, ?, ?, ?, ?, ?)", [G.CreateGUID(), po, productId, warehouseId, 1, float(quantity)], 0)
    snapshot.AddContext("", "", "mode", "reorder")
    snapshot.AddContext("", "", "chosenSupplier", supplierId)
    return 1
}

/// Median lead time (days) of a supplier's deliveries of a product, None when the data has no order date.
ClassMethod Lead(snapshot, supplier, product) [ Language = python ]
{
    import iris
    from datetime import datetime
    dd = lambda a, c: (datetime.strptime(str(a)[:19], "%Y-%m-%d %H:%M:%S") - datetime.strptime(str(c)[:19], "%Y-%m-%d %H:%M:%S")).total_seconds() / 86400.0
    rows = iris.cls(__name__).Rows(snapshot, "SELECT DISTINCT s.actualTimeOfArrival, o.orderPlacedDate, s.uid FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid"
        " LEFT JOIN SC_Data.PurchaseOrder o ON o.uid = s.purchaseOrder WHERE l.productId = ? AND s.supplierId = ? AND s.actualTimeOfArrival <= ?", [product, supplier, iris.cls("CrunchCo.Config").AsOf()], 3)
    return iris.cls("CrunchCo.Issue.Options").Median([dd(a, p) for a, p, u in rows if p])
}

/// Days from the data's date to the soonest ETA of the shipments on the way to the warehouse with the product; None when nothing is on the way.
ClassMethod Soonest(snapshot, product, warehouse) [ Language = python ]
{
    import iris
    from datetime import date
    asof = iris.cls("CrunchCo.Config").AsOf()
    d = [str(r[0])[:10] for r in iris.cls(__name__).Rows(snapshot, "SELECT COALESCE(s.updatedEta, s.estimatedTimeOfArrival, s.committedTimeOfArrival, s.requestedTimeOfArrival) FROM SC_Data.SupplyShipment s"
        " JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid WHERE l.productId = ? AND s.destinationLocationId = ? AND (s.actualTimeOfArrival IS NULL OR s.actualTimeOfArrival > ?)", [product, warehouse, asof], 1) if r[0]]
    return max(0, (date.fromisoformat(min(d)) - date.fromisoformat(asof[:10])).days) if d else None
}

/// The reorder's twin for stock moved between our warehouses: recorded in the snapshot as the mode and the warehouse that gives; nothing is moved.
ClassMethod Move(fromWarehouseId As %String, productId As %String, quantity As %String, warehouseId As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status [ Language = python ]
{
    import iris
    iris.cls("SC.Core.Analytics.SAM.Util.SAMLogger").LogInfo(samRunContext, snapshot.uid, "Move %s of %s from %s" % (quantity, productId, fromWarehouseId))
    snapshot.AddContext("", "", "mode", "move")
    snapshot.AddContext("", "", "chosenSupplier", fromWarehouseId)
    return 1
}

/// Days of the road from warehouse a to b (RouteLeg), None when the data has no leg.
ClassMethod Leg(snapshot, a, b) [ Language = python ]
{
    import iris
    r = iris.cls(__name__).Rows(snapshot, "SELECT leadTime FROM SC_Data.RouteLeg WHERE startLocationId = ? AND endLocationId = ?", [a, b], 1)
    return float(r[0][0]) if r and r[0][0] is not None else None
}

/// Shippable stock of the product in the warehouse, and its minimum (InventoryThreshold, 0 when none), from the snapshot.
ClassMethod Giver(snapshot, wh, product) [ Language = python ]
{
    import iris
    from datetime import date, timedelta
    me = iris.cls(__name__)
    asof = iris.cls("CrunchCo.Config").AsOf()
    last = (date.fromisoformat(asof[:10]) + timedelta(days=iris.cls("CrunchCo.Config").ShipDays())).isoformat() + " 00:00:00"
    region = {u: r or u for u, r in me.Rows(snapshot, "SELECT uid, region FROM SC_Data.Location", [], 2)}
    have = sum(float(q or 0) for s, q, e in me.Rows(snapshot, "SELECT siteLocationId, quantity, expirationDate FROM SC_Data.ProductInventory WHERE productId = ?", [product], 3) if region.get(s, s) == wh and (not e or str(e) >= last))
    lo = me.Rows(snapshot, "SELECT quantityLowerThreshold FROM SC_Data.InventoryThreshold WHERE siteLocationId = ? AND productId = ?", [wh, product], 1)
    return have, float(lo[0][0]) if lo and lo[0][0] is not None else 0.0
}

ClassMethod Check(kind, mode, chosenSupplier, ownSupplierId, shipmentId, productId, warehouseId, quantity, orderValue, samRunContext, snapshot) As %Boolean [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    if mode == "wait": return 1 if kind == "shipment" or me.Soonest(snapshot, productId, warehouseId) is not None else 0
    if mode == "move":  # the warehouse that gives stays at or above its own minimum, and the data has a road
        have, lo = me.Giver(snapshot, chosenSupplier, productId)
        return 1 if have - float(quantity) >= lo and me.Leg(snapshot, chosenSupplier, warehouseId) is not None else 0
    st = me.Rows(snapshot, "SELECT status FROM SC_Data.Supplier WHERE uid = ?", [chosenSupplier], 1)
    return 1 if st and str(st[0][0]).lower() == "active" and me.Lead(snapshot, chosenSupplier, productId) is not None else 0
}

ClassMethod Days(kind, mode, chosenSupplier, ownSupplierId, shipmentId, productId, warehouseId, quantity, orderValue, samRunContext, snapshot) As %String [ Language = python ]
{
    import iris
    from datetime import datetime
    me, med = iris.cls(__name__), iris.cls("CrunchCo.Issue.Options").Median
    asof = iris.cls("CrunchCo.Config").AsOf()
    if mode == "reorder": return me.Lead(snapshot, chosenSupplier, productId) or 0
    if mode == "move": return me.Leg(snapshot, chosenSupplier, warehouseId) or 0
    if kind == "lowstock": return me.Soonest(snapshot, productId, warehouseId) or 0
    dd = lambda a, c: (datetime.strptime(str(a)[:19], "%Y-%m-%d %H:%M:%S") - datetime.strptime(str(c)[:19], "%Y-%m-%d %H:%M:%S")).total_seconds() / 86400.0
    delays = [dd(a, c) for a, c in me.Rows(snapshot, "SELECT s.actualTimeOfArrival, COALESCE(s.committedTimeOfArrival, s.requestedTimeOfArrival) FROM SC_Data.SupplyShipment s WHERE s.supplierId = ? AND s.actualTimeOfArrival <= ?", [ownSupplierId, asof], 2) if c]
    due, eta = me.Rows(snapshot, "SELECT COALESCE(committedTimeOfArrival, requestedTimeOfArrival), COALESCE(updatedEta, estimatedTimeOfArrival) FROM SC_Data.SupplyShipment WHERE uid = ?", [shipmentId], 2)[0]
    late = max(0, (datetime.strptime(asof[:10], "%Y-%m-%d").date() - datetime.strptime(str(due)[:10], "%Y-%m-%d").date()).days) if due and str(due) < asof else 0
    return max(med(delays) or 0, late, dd(eta, due) if eta and due else 0)
}

ClassMethod Cost(kind, mode, chosenSupplier, ownSupplierId, shipmentId, productId, warehouseId, quantity, orderValue, samRunContext, snapshot) As %String [ Language = python ]
{
    import iris
    if mode == "wait": return float(orderValue or 0) if kind == "shipment" else 0
    me = iris.cls(__name__)
    if mode == "move":
        c = me.Rows(snapshot, "SELECT unitCost FROM SC_Data.ShippingCost WHERE originLocationId = ? AND destinationLocationId = ? AND productId = ?", [chosenSupplier, warehouseId, productId], 1)
        return float(quantity) * float(c[0][0]) if c and c[0][0] is not None else 0  # two plain queries: a join of the two tables the reorder changed fails now and then in SCO's snapshot SQL
    pos = {r[0] for r in me.Rows(snapshot, "SELECT uid FROM SC_Data.PurchaseOrder WHERE supplierId = ?", [chosenSupplier], 1)}
    rows = [r for r in me.Rows(snapshot, "SELECT purchaseOrderId, value, quantity FROM SC_Data.PurchaseOrderLine WHERE value IS NOT NULL AND quantity > 0 AND productId = ?", [productId], 3) if r[0] in pos and (not r[0].startswith("CC-PO-") or "-" not in r[0][6:])]  # not the orders Freshhold created for a reorder (CC-PO-<issue>), as in Options.UnitCosts
    v, q = (sum(float(r[1]) for r in rows), sum(float(r[2]) for r in rows)) if rows else (None, 0)
    return float(quantity) * float(v) / float(q) if v is not None and q else 0
}

}
