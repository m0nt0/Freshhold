/// Runs SCO's scenario analysis (scsam, template CrunchCo.SAM.Supply) for the issues on supplier shipments, ahead of the Advisor, and keeps the result per issue.
/// Sweep() queues a run for every open shipment issue that has none and collects the finished ones: it reads the run's report and keeps the numbers (with the snapshot ids)
/// in ^CrunchCo("sim", issue, "r"); the run stays Complete. Brief.CloseIssue calls Choose() when Sam picks an option: the run is resolved with the snapshot of that option
/// (status Resolved, the other snapshots are deleted by SCO, the call action CrunchCo.SAM.NoAction places no order: the purchase order of a reorder comes from Brief.CloseIssue). A run nobody chose from is left to DeleteOldSnapshots (InstallCleanup).
/// CrunchCo.Issue.Options.Gather reads Result(): when the result is there, days and cost of the options come from SCO's scenario analysis, else from our own calculation.
Class CrunchCo.SAM.Sim
{

/// Template, call action in the production, Queue Scenario Analysis polling every 5 s, Run Scenario Analysis pool. Idempotent.
ClassMethod Install(pool As %Integer = 8) [ Language = python ]
{
    import iris, json
    L, S = iris.cls("CrunchCo.Setup.Loader"), iris.cls("CrunchCo.SAM.Supply")
    if S.Name() not in {t["name"] for t in json.loads(L.Call("GET", "scsam/v1/templates"))}: L.Call("POST", "scsam/v1/templates", S.Template())
    P = iris.cls("Ens.Config.Production")._OpenId("SC.Core.BP.SCDefaultProduction")
    items = {P.Items.GetAt(i).Name: P.Items.GetAt(i) for i in range(1, P.Items.Count() + 1)}
    if "CrunchCo.SAM.NoAction" not in items:
        it = iris.cls("Ens.Config.Item")._New()
        it.Name, it.ClassName, it.PoolSize, it.Enabled, it.Category = "CrunchCo.SAM.NoAction", "CrunchCo.SAM.NoAction", 1, 1, "Freshhold"
        P.Items.Insert(it)
    items["Run Scenario Analysis"].PoolSize = pool
    q = items["Queue Scenario Analysis"]
    for j in range(1, q.Settings.Count() + 1):
        if q.Settings.GetAt(j).Name == "CallInterval": q.Settings.GetAt(j).Value = "5"
    P._Save()
    iris.cls("Ens.Director").UpdateProduction()
    iris.cls(__name__).InstallCleanup()
}

/// Template context of a shipment issue (from Options.Gather), None for other issues.
ClassMethod Context(issue) [ Language = python ]
{
    import iris
    d = iris.cls("CrunchCo.Issue.Options").Gather(issue)
    if d and d["kind"] == "lowstock":
        return {"kind": "lowstock", "ownSupplierId": "-", "shipmentId": "-", "productId": d["productId"], "warehouseId": d["warehouseId"], "quantity": max(d["min"] - d["have"], 0), "orderValue": 0}
    if not d or d["kind"] != "shipment": return None
    return {"kind": "shipment", "ownSupplierId": d["supplierId"], "shipmentId": d["ship"], "productId": d["mainId"], "warehouseId": d["dest"], "quantity": d["qty"], "orderValue": d["orderValue"]}
}

/// Queues a run for the issue, returns the run id.
ClassMethod Start(issue As %String) As %String [ Language = python ]
{
    import iris, json
    c = iris.cls(__name__).Context(issue)
    r = iris.cls("CrunchCo.Setup.Loader").Call("POST", "scsam/v1/scenarioanalysis", json.dumps({"templateName": iris.cls("CrunchCo.SAM.Supply").Name(), "contexts": [{"parameterName": k, "value": str(v)} for k, v in c.items()]}))
    return json.loads(r)["uid"]
}

/// The run as JSON text.
ClassMethod Poll(id As %String) As %String [ Language = python ]
{
    import iris
    return iris.cls("CrunchCo.Setup.Loader").Call("GET", "scsam/v1/scenarioanalysis/" + id)
}

/// Resolve the run with the snapshot of the option kept (any: nothing is applied).
ClassMethod Resolve(id As %String, snapshotId As %String) As %String [ Language = python ]
{
    import iris, json
    return iris.cls("CrunchCo.Setup.Loader").Call("POST", "scsam/v1/resolvescenarioanalysis", json.dumps({"scenarioanalysisId": id, "snapshotId": snapshotId}))
}

/// A finished run as {"wait": {days, cost, snapshot}, "alt": {supplierId: {days, cost, snapshot}}} (pure; None when the run has no report).
ClassMethod Parse(run) [ Language = python ]
{
    import re
    out = {"wait": None, "alt": {}, "move": {}}
    for it in run.get("report") or []:
        v = {i["impactName"]: float(i["impactResult"]) for i in it.get("impactResultItems", [])}
        x = {"days": v.get("TimeDays"), "cost": v.get("CostAmount"), "snapshot": it["snapshotId"]}
        m = re.search(r"supplierId : (.+?) \)", it["transformationRuleName"])
        w = re.search(r"fromWarehouseId : (.+?) \)", it["transformationRuleName"])
        if w: out["move"][w.group(1)] = x
        elif m: out["alt"][m.group(1)] = x
        elif it["transformationRuleName"] == "WaitForGoods": out["wait"] = x
    return out if out["wait"] or out["alt"] or out["move"] else None
}

/// Queues the missing runs and collects the finished ones. Returns [started, collected, failed]; one sweep at a time (a second caller gets [0,0,0] at once).
ClassMethod Sweep() As %String
{
    Lock +^CrunchCo("lock","sim"):0
    If '$test Quit "[0,0,0]"
    Try { Set r = ..SweepRun() } Catch ex { Lock -^CrunchCo("lock","sim")  Throw ex }
    Lock -^CrunchCo("lock","sim")
    Quit r
}

ClassMethod SweepRun() As %String [ Language = python ]
{
    import iris, json
    me, g = iris.cls(__name__), iris.gref("^CrunchCo")
    st = [0, 0, 0]
    for (u,) in list(iris.sql.exec("SELECT i.uid FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid = i.impactedObjectId WHERE i.impactedObjectType = 'SupplyShipment' AND i.triggerObjectId = 'SupplierInboundAtRisk' AND i.status IN ('open','workflow')")) + list(iris.sql.exec("SELECT uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-LOW-' AND status IN ('open','workflow') ORDER BY uid")):
        try:  # one bad issue must not stop the others
            run = g.get(["sim", u])
            if not run:
                if me.Context(u):
                    g.set(["sim", u], me.Start(u))
                    st[0] += 1
                continue
            if g.get(["sim", u, "r"]): continue
            r = json.loads(me.Poll(run))
            if r["status"] in ("Complete", "Resolved"):  # kept as it is: the run is resolved with Sam's choice (Choose), if he makes one
                p = me.Parse(r)
                g.set(["sim", u, "r"], json.dumps(p) if p else "-")
                st[1 if p else 2] += 1
            elif r["status"] == "Error":
                g.set(["sim", u, "r"], "-")
                st[2] += 1
        except Exception as ex:
            st[2] += 1
            print("scenario sweep, issue %s: %s: %s" % (u, type(ex).__name__, str(ex)[:150]))
    return json.dumps(st)
}

/// Called by the Advisor before it reads the options: sweeps, then waits up to "seconds" for the run of this issue to finish (the runs of a fresh load take about a minute),
/// so the numbers are SCO's. Returns at once for an issue without a run (other kinds of issue), or when its result is stored. After the limit the Advisor goes on with its own numbers.
ClassMethod Await(issue As %String, seconds As %Integer = 60) [ Language = python ]
{
    import iris, time
    g, S = iris.gref("^CrunchCo"), iris.cls(__name__)
    end = time.time() + seconds
    while True:
        S.Sweep()
        if not g.get(["sim", issue]) or g.get(["sim", issue, "r"]) or time.time() > end: return
        time.sleep(3)
}

/// Sam chose option number "option" of the issue: resolve its run with the snapshot of that option (1 = wait, 2 = the reorder shown, 3 = the move shown). No result, no snapshot for the option
/// or no option: nothing is recorded (no choice is made up) and the run is left for SCO's DeleteOldSnapshots. Never raises. Returns "resolved", or the reason it did not.
ClassMethod Choose(issue As %String, option As %String = "") As %String [ Language = python ]
{
    import iris, json
    try:
        g = iris.gref("^CrunchCo")
        run, r = g.get(["sim", issue]), g.get(["sim", issue, "r"])
        if not run or not r or r == "-" or option not in ("1", "2", "3"): return "no choice to record"
        r = json.loads(r)
        if option == "1": snap = r["wait"]["snapshot"] if r["wait"] else None
        elif option == "3":
            mv = iris.cls("CrunchCo.Issue.Options").Gather(issue).get("move")
            x = r.get("move", {}).get(mv["id"]) if mv else None
            snap = x["snapshot"] if x else None
        else:
            a = (iris.cls("CrunchCo.Issue.Options").Gather(issue) or {}).get("alt")
            x = r["alt"].get(a["id"]) if a else None
            snap = x["snapshot"] if x else None
        if not snap: return "no snapshot for the option"
        iris.cls(__name__).Resolve(run, snap)
        g.set(["sim", issue, "x"], snap)
        return "resolved"
    except Exception as ex: return "not resolved: %s" % str(ex)[:150]
}

/// Daily SCO task that deletes the snapshots of runs older than 14 days (the runs nobody chose from). Idempotent.
ClassMethod InstallCleanup() As %Status
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT ID FROM %SYS.Task WHERE TaskClass=?","SC.Core.Tasks.DeleteOldSnapshots")
    If rs.%Next() Quit $$$OK
    Set t = ##class(%SYS.Task).%New()
    Set t.Name = "CrunchCo delete old SAM snapshots", t.TaskClass = "SC.Core.Tasks.DeleteOldSnapshots", t.NameSpace = "SC"
    Set t.TimePeriod = 0, t.TimePeriodEvery = 1, t.DailyFrequency = 0, t.DailyStartTime = 4*3600
    Set t.Description = "Delete scenario analysis snapshots older than 14 days"
    Quit t.%Save()
}

/// What the Advisor reads: the stored result of the issue's run for the supplier of the best alternative (pure given the global), None when there is none.
ClassMethod Result(issue, alt, move = "") [ Language = python ]
{
    import iris, json
    r = iris.gref("^CrunchCo").get(["sim", issue, "r"])
    if not r or r == "-": return None
    r = json.loads(r)
    a = r["alt"].get(alt["id"]) if alt else None
    m = r.get("move", {}).get(move["id"]) if move else None
    w = r["wait"] or {}
    return {"waitDays": w.get("days"), "waitCost": w.get("cost"), "moveDays": m["days"] if m else None, "moveCost": m["cost"] if m else None, "altDays": a["days"] if a else None, "altCost": a["cost"] if a else None}
}

}
