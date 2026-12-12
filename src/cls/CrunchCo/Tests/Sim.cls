/// SCO's scenario analysis for shipment issues (CrunchCo.SAM.Sim): the report parser and the way Options uses a result on synthetic data, and one real run
/// (queue, run, compare with Options' own numbers, resolve: status Resolved, no change in SC_Data, nothing applied).
Class CrunchCo.Tests.Sim Extends %UnitTest.TestCase
{

Method TestParse()
{
    Set run = {"status":"Complete","report":[
        {"snapshotId":"S1","transformationRuleName":"WaitForGoods","impactResultItems":[{"impactName":"TimeDays","impactResult":"2"},{"impactName":"CostAmount","impactResult":"194.96"}]},
        {"snapshotId":"S2","transformationRuleName":"ReorderFromSupplier ( supplierId : SUP-0003 )","impactResultItems":[{"impactName":"TimeDays","impactResult":"5.375"},{"impactName":"CostAmount","impactResult":"1075"}]}]}
    Set p = {}.%FromJSON(##class(CrunchCo.Tests.Sim).ParseJson(run.%ToJSON()))
    Do $$$AssertEquals(p.wait.days,2,"wait days")
    Do $$$AssertEquals(p.wait.snapshot,"S1","wait snapshot")
    Set alt = p.alt."SUP-0003"
    Do $$$AssertEquals(alt.cost,1075,"reorder cost, keyed by supplier")
    Do $$$AssertEquals(alt.days,5.375,"reorder days")
    Set none = {"status":"Error"}.%ToJSON()
    Do $$$AssertEquals(##class(CrunchCo.Tests.Sim).ParseJson(none),"null","a run without report gives nothing")
}

ClassMethod ParseJson(run As %String) As %String [ Language = python ]
{
    import iris, json
    return json.dumps(iris.cls("CrunchCo.SAM.Sim").Parse(json.loads(run)))
}

/// Options takes days and cost from the scenario result when there is one, and keeps its own numbers otherwise.
Method TestOptionsUseResult()
{
    Set d = {"kind":"shipment","supplier":"Acme","late":3,"due":"2026-01-01","main":"Flour","qty":100,"currency":"USD","orders":2,"orderValue":500,"delayDays":2,"etaDays":0,"km":null,"mode":null,"alt":{"id":"S2","supplier":"Beta","onTimePct":90,"shipments":10,"leadDays":1.5,"unitCost":2}}
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Get(0).timeImpact,3,"own numbers: wait = days already late")
    Do $$$AssertEquals(o.options.%Get(1).costImpact,200,"own numbers: qty x unit cost")
    Do $$$AssertTrue(o.options.%Get(0).description'["scenario analysis","own numbers: no mention of SCO")
    Set d.sim = {"waitDays":7,"waitCost":480,"altDays":4.5,"altCost":210}
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Get(0).timeImpact,7,"wait days from the run")
    Do $$$AssertEquals(o.options.%Get(0).costImpact,480,"wait cost from the run")
    Do $$$AssertEquals(o.options.%Get(1).timeImpact,4.5,"reorder days from the run")
    Do $$$AssertEquals(o.options.%Get(1).costImpact,210,"reorder cost from the run")
    Do $$$AssertTrue(o.options.%Get(1).description["scenario analysis","and says where the numbers come from")
}

/// A real run on a shipment issue: same numbers as Options, resolving leaves SC_Data as it was.
Method TestRun()
{
    Set iss = ##class(CrunchCo.Tests.Brief).Scalar("SELECT TOP 1 i.uid FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid=i.impactedObjectId WHERE i.impactedObjectType='SupplyShipment' AND i.triggerObjectId='SupplierInboundAtRisk' AND i.status IN ('open','workflow') ORDER BY i.uid")
    If iss = "" { Do $$$AssertSkipped("no open shipment issue in this dataset") Quit }
    Set r = {}.%FromJSON(..RunOne(iss))
    Do $$$AssertEquals(r.status,"Resolved","the run is resolved: "_r.message)
    Do $$$AssertEquals(r.mismatch,0,"days and cost of every option equal Options' own numbers: "_r.detail)
    Do $$$AssertEquals(r.dataBefore,r.dataAfter,"SC_Data is the same after resolving")
    Do $$$AssertTrue(r.options>=2,"wait and at least one reorder")
}

ClassMethod RunOne(issue As %String) As %String [ Language = python ]
{
    import iris, json, time
    S, O = iris.cls("CrunchCo.SAM.Sim"), iris.cls("CrunchCo.Issue.Options")
    S.Install()
    snap = lambda: json.dumps([list(r) for r in iris.sql.exec("SELECT COUNT(*), SUM(quantity), SUM(value) FROM SC_Data.PurchaseOrderLine")] + [list(r) for r in iris.sql.exec("SELECT COUNT(*) FROM SC_Data.PurchaseOrder")], default=str)
    before = snap()
    run = S.Start(issue)
    x = {"status": "Created"}
    for _ in range(60):
        x = json.loads(S.Poll(run))
        if x["status"] in ("Complete", "Error"): break
        time.sleep(3)
    if x["status"] != "Complete": return json.dumps({"status": x["status"], "message": x.get("message", ""), "mismatch": -1, "detail": "", "dataBefore": before, "dataAfter": "", "options": 0})
    p = S.Parse(x)
    d = O.Gather(issue)
    own = max(d["delayDays"] or 0, d["late"], d.get("etaDays") or 0)
    bad = []
    if abs(p["wait"]["days"] - own) > 0.01 or abs(p["wait"]["cost"] - d["orderValue"]) > 0.01: bad.append("wait %s vs %s/%s" % (p["wait"], own, d["orderValue"]))
    a = d.get("alt")
    if a:
        q = p["alt"].get(a["id"])
        if not q or abs(q["days"] - (a["leadDays"] or 0)) > 0.01 or abs(q["cost"] - (d["qty"] * a["unitCost"] if a["unitCost"] is not None else 0)) > 0.01: bad.append("reorder %s vs %s" % (q, a))
    S.Resolve(run, p["wait"]["snapshot"])
    for _ in range(30):
        x = json.loads(S.Poll(run))
        if x["status"] not in ("Complete", "CallActionTriggered"): break
        time.sleep(2)
    return json.dumps({"status": x["status"], "message": x.get("message", ""), "mismatch": len(bad), "detail": "; ".join(bad), "dataBefore": before, "dataAfter": snap(), "options": 1 + len(p["alt"])})
}

/// Sam's choice is what SCO records: option 2 resolves the run with the reorder's snapshot (not the wait one); no option or an unknown one records nothing.
Method TestChoiceRecorded()
{
    Set iss = ##class(CrunchCo.Tests.Brief).Scalar("SELECT TOP 1 i.uid FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid=i.impactedObjectId WHERE i.triggerObjectId='SupplierInboundAtRisk' AND i.status IN ('open','workflow') ORDER BY i.uid DESC")
    If iss = "" { Do $$$AssertSkipped("no open shipment issue in this dataset") Quit }
    Set r = {}.%FromJSON(..ChooseOne(iss))
    Do $$$AssertEquals(r.status,"Complete","the run is not resolved without a choice")
    Do $$$AssertEquals(r.none,"no choice to record","no option: nothing recorded")
    Do $$$AssertEquals(r.unknown,"no choice to record","unknown option: nothing recorded")
    Do $$$AssertEquals(r.chosen,"resolved","option 2 is recorded")
    Do $$$AssertEquals(r.statusAfter,"Resolved","the run is resolved")
    Do $$$AssertEquals(r.resolution,r.reorderSnapshot,"SCO's resolution is the reorder's snapshot")
    Do $$$AssertTrue(r.resolution'=r.waitSnapshot,"not the wait snapshot")
}

ClassMethod ChooseOne(issue As %String) As %String [ Language = python ]
{
    import iris, json, time
    S = iris.cls("CrunchCo.SAM.Sim")
    g = iris.gref("^CrunchCo")
    old = (g.get(["sim", issue]), g.get(["sim", issue, "r"]))
    run = S.Start(issue)
    x = {"status": "Created"}
    for _ in range(60):
        x = json.loads(S.Poll(run))
        if x["status"] in ("Complete", "Error"): break
        time.sleep(3)
    if x["status"] != "Complete": return json.dumps({"status": x["status"]})
    p = S.Parse(x)
    g.set(["sim", issue], run)
    g.set(["sim", issue, "r"], json.dumps(p))
    out = {"none": S.Choose(issue, ""), "unknown": S.Choose(issue, "7"), "status": json.loads(S.Poll(run))["status"]}
    out["chosen"] = S.Choose(issue, "2")
    for _ in range(30):
        y = json.loads(S.Poll(run))
        if y["status"] == "Resolved": break
        time.sleep(2)
    a = iris.cls("CrunchCo.Issue.Options").Gather(issue)["alt"]
    out.update({"statusAfter": y["status"], "resolution": y.get("resolution"), "reorderSnapshot": p["alt"][a["id"]]["snapshot"], "waitSnapshot": p["wait"]["snapshot"]})
    g.kill(["sim", issue])
    if old[0]: g.set(["sim", issue], old[0])
    if old[1]: g.set(["sim", issue, "r"], old[1])
    return json.dumps(out)
}

/// A run that cannot be read does not stop the sweep: the other issues still get their run.
Method TestSweepSurvivesBadRun()
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 2 i.uid FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid=i.impactedObjectId WHERE i.triggerObjectId='SupplierInboundAtRisk' AND i.status IN ('open','workflow') ORDER BY i.uid")
    Do rs.%Next() Set a = rs.%GetData(1)
    If 'rs.%Next() { Do $$$AssertSkipped("fewer than two open shipment issues") Quit }
    Set b = rs.%GetData(1)
    Set r = {}.%FromJSON(..SweepWithBadRun(a,b))
    Do $$$AssertTrue(r.failed>=1,"the bad run is counted as failed")
    Do $$$AssertTrue(r.bStarted,"the next issue still got its run")
    Do $$$AssertEquals(r.aResult,"","the bad issue has no result")
}

ClassMethod SweepWithBadRun(a As %String, b As %String) As %String [ Language = python ]
{
    import iris, json
    g = iris.gref("^CrunchCo")
    olda, oldb = (g.get(["sim", a]), g.get(["sim", a, "r"])), (g.get(["sim", b]), g.get(["sim", b, "r"]))
    g.kill(["sim", a]); g.kill(["sim", b])
    g.set(["sim", a], "NO-SUCH-RUN")
    st = json.loads(iris.cls("CrunchCo.SAM.Sim").SweepRun())
    out = {"failed": st[2], "bStarted": bool(g.get(["sim", b])), "aResult": g.get(["sim", a, "r"]) or ""}
    g.kill(["sim", a]); g.kill(["sim", b])
    for k, o in ((a, olda), (b, oldb)):
        if o[0]: g.set(["sim", k], o[0])
        if o[1]: g.set(["sim", k, "r"], o[1])
    return json.dumps(out)
}

/// Products under the minimum stock: wait for what is on the way, or reorder; the pure rules on synthetic data, with and without a scenario result.
Method TestLowStockOptions()
{
    Set d = {"kind":"lowstock","productId":"P1","warehouseId":"W1","where":"Dock","product":"Flour","min":100,"have":40,"inbound":80,"etaDays":3,"currency":"USD","alt":{"id":"S2","supplier":"Beta","onTimePct":90,"shipments":10,"leadDays":2,"unitCost":2}}
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Size(),2,"two options")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Options).Rec(o),1,"the arrivals cover the shortfall: wait")
    Do $$$AssertEquals(o.options.%Get(0).timeImpact,3,"wait: days to the first arrival")
    Do $$$AssertEquals(o.options.%Get(1).costImpact,120,"reorder: 60 short x 2")
    Set d.inbound = 10
    Do $$$AssertEquals(##class(CrunchCo.Tests.Options).Rec(##class(CrunchCo.Tests.Options).Compute(d)),2,"arrivals do not cover it: reorder")
    Do d.%Set("etaDays","","null")
    Do d.%Set("alt","","null")
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertTrue(o.options.%Get(0).description["Not feasible","nothing on the way and no one to reorder from: not feasible"_o.options.%Get(0).description)
    Set d.etaDays = 3
    Set d.alt = {"id":"S2","supplier":"Beta","onTimePct":90,"shipments":10,"leadDays":2,"unitCost":2}
    Set d.sim = {"waitDays":4,"waitCost":0,"altDays":1.5,"altCost":99}
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Get(0).timeImpact,4,"wait days from the run")
    Do $$$AssertEquals(o.options.%Get(1).costImpact,99,"reorder cost from the run")
    Do $$$AssertEquals(o.options.%Get(1).timeImpact,1.5,"reorder days from the run")
    Set d.sim = {"waitDays":null,"waitCost":null,"altDays":1.5,"altCost":99}
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Get(0).timeImpact,3,"no wait result (nothing on the way in the snapshot): own days")
}

/// The issues of products under the minimum: one per product and warehouse, raised once, analysed with options and simulated (official data: the minimum stock rows are the contest's).
Method TestLowStockIssues()
{
    Set n = ##class(CrunchCo.Tests.Brief).Scalar("SELECT COUNT(*) FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-LOW-' AND status IN ('open','workflow')")
    Set low = ..LowCount()
    Do $$$AssertEquals(n,low,"one open issue for each product under its minimum")
    Do $$$AssertEquals(##class(CrunchCo.Inventory.LowStockAlert).Run(),0,"a second run raises nothing")
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 1 uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-LOW-' AND status IN ('open','workflow') ORDER BY uid")
    If rs.%Next() {
        Set o = {}.%FromJSON(##class(CrunchCo.Issue.Options).Build(rs.%GetData(1)))
        If ##class(CrunchCo.Config).Dataset()="official" { Do $$$AssertEquals(o.options.%Size(),2,"one warehouse: wait or reorder, never a move") }
        Else { Do $$$AssertTrue((o.options.%Size()>=2)&&(o.options.%Size()<=3),"wait, reorder, and a move when a warehouse can give") }
        Do $$$AssertTrue(##class(CrunchCo.Tests.Options).Rec(o)>0,"one recommended")
    }
}

ClassMethod LowCount() As %Integer [ Language = python ]
{
    import iris
    return sum(1 for m in iris.cls("CrunchCo.Brief").Gather("")["minimum"] if m["have"] < m["min"])
}

/// The Advisor does not wait for issues that have no scenario run, nor for one whose result is already stored.
Method TestAwaitDoesNotWaitNeedlessly()
{
    Set t0 = $zh
    Do ##class(CrunchCo.SAM.Sim).Await("CC-NO-SUCH-ISSUE", 60)
    Do $$$AssertTrue(($zh-t0)<20,"an issue without a run: back in "_($zh-t0)_" s")
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 1 uid FROM SC_Data.Issue WHERE triggerObjectId='SupplierInboundAtRisk' AND status IN ('open','workflow') ORDER BY uid")
    If 'rs.%Next() { Do $$$AssertSkipped("no open shipment issue in this dataset") Quit }
    Set u = rs.%GetData(1), oldRun = $get(^CrunchCo("sim",u)), oldR = $get(^CrunchCo("sim",u,"r"))
    Set ^CrunchCo("sim",u) = "X", ^CrunchCo("sim",u,"r") = "-"
    Set t0 = $zh
    Do ##class(CrunchCo.SAM.Sim).Await(u, 60)
    Do $$$AssertTrue(($zh-t0)<20,"a stored result: back in "_($zh-t0)_" s")
    Kill ^CrunchCo("sim",u)
    If oldRun'="" { Set ^CrunchCo("sim",u) = oldRun }
    If oldR'="" { Set ^CrunchCo("sim",u,"r") = oldR }
}

/// "Move from another warehouse": a third option only when the data gives a giver; days and cost from the data, a missing cost counts 0 and says so.
Method TestMoveOption()
{
    Set d = {"kind":"lowstock","productId":"P1","warehouseId":"W1","where":"Dock","product":"Flour","min":100,"have":40,"inbound":0,"etaDays":null,"currency":"USD","alt":{"id":"S2","supplier":"Beta","onTimePct":90,"shipments":10,"leadDays":5,"unitCost":2}}
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Size(),2,"no giver in the data: two options (the official dataset has one warehouse)")
    Set d.move = {"id":"W2","name":"Lyon","days":2,"unitCost":0.5,"have":300,"min":100}
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Size(),3,"with a giver: three options")
    Do $$$AssertEquals(o.options.%Get(2).name,"Move from Lyon","named after the giver")
    Do $$$AssertEquals(o.options.%Get(2).costImpact,30,"60 short x 0.5 per unit")
    Do $$$AssertEquals(o.options.%Get(2).timeImpact,2,"the road's days")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Options).Rec(o),3,"two days beat the five of the reorder")
    Do $$$AssertTrue(o.options.%Get(2).description["stays above","says the giver stays above its minimum")
    Set d.move.days = 9
    Do $$$AssertEquals(##class(CrunchCo.Tests.Options).Rec(##class(CrunchCo.Tests.Options).Compute(d)),2,"a slower road does not win")
    Do d.move.%Set("unitCost","","null")
    Set o = ##class(CrunchCo.Tests.Options).Compute(d)
    Do $$$AssertEquals(o.options.%Get(2).costImpact,0,"no cost in the data: 0")
    Do $$$AssertTrue(o.options.%Get(2).description["value not in the data","and the text says so")
}

/// Freshhold dataset: a move is offered only when the giving warehouse stays at or above its own minimum, and the data has at least one case of each.
Method TestMoveRulesOnData()
{
    If ##class(CrunchCo.Config).Dataset()'="demo" { Do $$$AssertSkipped("Freshhold dataset only: the official one has a single warehouse") Quit }
    Set r = {}.%FromJSON(..MoveCases())
    Do $$$AssertTrue(r.offered>=1,"at least one low-stock issue gets a move: "_r.offered)
    Do $$$AssertTrue(r.refused>=1,"at least one has a holder that would fall below its own minimum, so no move: "_r.refused)
    Do $$$AssertEquals(r.violations,0,"no offered move leaves the giver under its minimum")
}

ClassMethod MoveCases() As %String [ Language = python ]
{
    import iris, json
    O = iris.cls("CrunchCo.Issue.Options")
    asof = iris.cls("CrunchCo.Config").AsOf()
    out = {"offered": 0, "refused": 0, "violations": 0}
    for (u,) in list(iris.sql.exec("SELECT uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-LOW-' AND status IN ('open','workflow')")):
        d = O.Gather(u)
        short = max(d["min"] - d["have"], 0)
        mv = d.get("move")
        if mv:
            out["offered"] += 1
            if mv["have"] - short < mv["min"]: out["violations"] += 1
        elif O.Holders(d["productId"], d["warehouseId"], asof): out["refused"] += 1
    return json.dumps(out)
}

/// On the data: every product under its minimum that was delivered before gets a supplier to reorder from, and no recommended option is an unfeasible one.
Method TestRecommendedIsFeasible()
{
    Set r = {}.%FromJSON(..Recommended())
    Do $$$AssertTrue(r.issues>0,"issues under the minimum: "_r.issues)
    Do $$$AssertEquals(r.noReorder,0,"a product that was delivered before always has a supplier to reorder from")
    Do $$$AssertEquals(r.badRec,0,"the recommended option is feasible")
}

ClassMethod Recommended() As %String [ Language = python ]
{
    import iris, json
    O = iris.cls("CrunchCo.Issue.Options")
    n = no = bad = 0
    for u, p in list(iris.sql.exec("SELECT uid, impactedObjectId FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-LOW-' AND status IN ('open','workflow')")):
        n += 1
        opts = json.loads(O.Build(u))["options"]
        came = list(iris.sql.exec("SELECT COUNT(*) FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId=s.uid WHERE l.productId=? AND s.actualTimeOfArrival <= ?", p, iris.cls("CrunchCo.Config").AsOf()))[0][0]
        no += came > 0 and opts[1]["feasibility"] < 2
        bad += any(o["recommended"] and o["feasibility"] < 2 for o in opts)
    return json.dumps({"issues": n, "noReorder": no, "badRec": bad})
}

}
