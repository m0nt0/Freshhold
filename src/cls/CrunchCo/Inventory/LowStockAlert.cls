/// One SCO Issue per product under the minimum stock of a warehouse (InventoryThreshold, the brief's own figures), uid CC-LOW-<warehouse>-<product>, analysed by the Advisor.
/// Run by the Loader and the daily task, after the expiry alert. Dedup in our code: an issue Sam closed is not raised again (SCO refuses a second POST of the uid).
Class CrunchCo.Inventory.LowStockAlert
{

/// Returns the number of issues created.
ClassMethod Run() As %Integer [ Language = python ]
{
    import iris, json
    call = iris.cls("CrunchCo.Setup.Loader").Call
    have = {r[0] for r in iris.sql.exec("SELECT uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-LOW-'")}
    names = {u: n for u, n in iris.sql.exec("SELECT uid, name FROM SC_Data.Product")}
    wnames = {u: n for u, n in iris.sql.exec("SELECT uid, name FROM SC_Data.Location")}
    n = 0
    for m in iris.cls("CrunchCo.Brief").Gather("")["minimum"]:
        short = m["min"] - m["have"]
        uid = "CC-LOW-%s-%s" % (m["warehouseId"], m["productId"])
        if short <= 0 or uid in have: continue
        call("POST", "scdata/v1/issues", json.dumps({"uid": uid, "description": ("%s below minimum @ %s: %s of %s" % (names.get(m["productId"], m["productId"]), wnames.get(m["warehouseId"], m["warehouseId"]), format(int(m["have"]), ","), format(int(m["min"]), ",")))[:128],
            "triggerType": "API", "impactedObjectType": "Product", "impactedObjectId": m["productId"], "issueRegion": m["warehouseId"], "severity": 3, "status": "open", "processName": "CrunchCo.Issue.Advisor"}))
        n += 1
    return n
}

}
