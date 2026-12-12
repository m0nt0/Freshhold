/// Daily job: one SCO Issue per expired/critical lot (dedup in our code).
Class CrunchCo.Inventory.ExpiryAlert
{

/// Returns number of issues created.
ClassMethod Run() As %Integer [ Language = python ]
{
    import iris, json
    call = iris.cls("CrunchCo.Setup.Loader").Call
    st = iris.sql.prepare("SELECT uid, status, processName FROM SC_Data.Issue WHERE impactedObjectType='ProductInventory' AND impactedObjectId=? AND (status IN ('open','workflow') OR uid=?)")
    n = 0
    for r in iris.cls("CrunchCo.Inventory.Expiry").Query(7):
        uid = "CC-EXP-" + r["uid"]
        had = list(st.execute(r["uid"], uid))
        if had:  # open: nothing to create; closed: Sam dealt with the lot (SCO refuses a second POST of the uid)
            # the lot expired after its issue was opened: raise the severity and ask SCO for the options
            if r["status"] == "expired" and any(h[0] == uid and h[1] == "open" and not h[2] for h in had):
                call("PATCH", "scdata/v1/issues/" + uid, json.dumps({"severity": 4, "processName": "CrunchCo.Issue.Advisor"}))
            continue
        when = "expired" if r["status"] == "expired" else "expires in %dd" % r["daysToExpiry"]
        call("POST", "scdata/v1/issues", json.dumps({"uid": uid, "description": (("%s lot %s %s @ %s" % (r["productName"], r["lotNumber"], when, r["locationName"])) if r["lotNumber"] and r["lotNumber"] != r["uid"]
            else ("%s, best before %s, %s pcs %s @ %s" % (r["productName"], r["expirationDate"][8:10].lstrip("0") + " " + ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"][int(r["expirationDate"][5:7]) - 1], format(int(r["quantity"]), ","), when, r["locationName"])))[:128],
            "triggerType": "API", "impactedObjectType": "ProductInventory", "impactedObjectId": r["uid"], "severity": 4 if r["status"] == "expired" else 3, "status": "open", **({"processName": "CrunchCo.Issue.Advisor"} if r["status"] == "expired" else {})}))  # options only for expired lots (the ones the brief acts on): SCO analyses ~2 issues a minute
        n += 1
    return n
}

/// Idempotent: registers the daily task (06:00, namespace SC) unless it already exists.
ClassMethod Install() As %Status
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT ID FROM %SYS.Task WHERE TaskClass=?","CrunchCo.Inventory.ExpiryTask")
    If rs.%Next() Quit $$$OK
    Set t = ##class(%SYS.Task).%New()
    Set t.Name = "CrunchCo expiry alert", t.TaskClass = "CrunchCo.Inventory.ExpiryTask", t.NameSpace = "SC"
    Set t.TimePeriod = 0, t.TimePeriodEvery = 1, t.DailyFrequency = 0, t.DailyStartTime = 6*3600
    Set t.Description = "Create SCO issues for expired/critical lots"
    Quit t.%Save()
}

}
