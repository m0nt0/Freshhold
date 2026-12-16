/// Adds our items to SCO's own production (only one production runs per namespace) and makes sure it runs. Idempotent.
Class CrunchCo.Humidity.Setup
{

/// Hourly poll; override with ^CrunchCo("weatherInterval") before Install, or in the production page afterwards.
ClassMethod Install() [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    P = iris.cls("Ens.Config.Production")._OpenId("SC.Core.BP.SCDefaultProduction")
    have = {P.Items.GetAt(i).Name for i in range(1, P.Items.Count() + 1)}
    items = [("CrunchCo.Humidity.WeatherService", 1, [("Adapter", "CallInterval", str(iris.gref("^CrunchCo").get(["weatherInterval"]) or 3600)), ("Host", "Source", iris.cls("CrunchCo.Config").WeatherSource())]),
             ("CrunchCo.Humidity.SensorService", 1, []), ("CrunchCo.Humidity.Process", 1, []), ("CrunchCo.Humidity.IssueOperation", 1, []), ("CrunchCo.Issue.Advisor", 1, []), ("CrunchCo.Issue.Decision", 1, []),
             ("CrunchCo.Setup.ResetService", 1, [("Adapter", "CallInterval", "5")]),
             ("CrunchCo.Tracking.Service", 1, [("Adapter", "CallInterval", "10")]), ("CrunchCo.Tracking.UpdateOperation", 1, [])]
    # the workflow task needs a role with at least one user; the choice itself comes from the page through SCO's API
    role, user = iris.cls("EnsLib.Workflow.RoleDefinition"), iris.cls("EnsLib.Workflow.UserDefinition")
    if not role._ExistsId("CrunchCo.Issue.Decision"): role.CreateRole("CrunchCo.Issue.Decision")
    if not user._ExistsId("SuperUser"): user.CreateUser("SuperUser")
    role.AddUserToRole("CrunchCo.Issue.Decision", "SuperUser")
    new = [i for i in items if i[0] not in have]
    for name, pool, settings in new:
        it = iris.cls("Ens.Config.Item")._New()
        it.Name, it.ClassName = name, "EnsLib.Workflow.Operation" if name == "CrunchCo.Issue.Decision" else name
        it.PoolSize, it.Enabled, it.Category = pool, 1, "Freshhold"
        for tgt, k, v in settings:
            s = iris.cls("Ens.Config.Setting")._New()
            s.Target, s.Name, s.Value = tgt, k, v
            it.Settings.Insert(s)
        P.Items.Insert(it)
    # SCO starts one analysis per tick of this service: every 5 s instead of 30 a fresh load (46 issues) has its options in about 5 minutes, not 25.
    # Never widen the pool of "Run Issue Analysis" instead: analyses that run together get the same workflowId, and one choice then closes all their issues (FINDINGS).
    tick = [s for i in (P.Items.GetAt(k) for k in range(1, P.Items.Count() + 1)) if i.Name == "Queue Issue Analysis"
        for s in (i.Settings.GetAt(j) for j in range(1, i.Settings.Count() + 1)) if s.Name == "CallInterval" and s.Value != "5"]
    for s in tick: s.Value = "5"
    if new or tick:
        st = P._Save()
        if not iris.cls("%SYSTEM.Status").IsOK(st): raise RuntimeError(iris.cls("%SYSTEM.Status").GetErrorText(st))
        print("production updated:", ", ".join([i[0] for i in new] + ["Queue Issue Analysis every 5 s"] * len(tick)))
    D = iris.cls("Ens.Director")
    if D.IsProductionRunning():
        if new or tick: D.UpdateProduction()
    else:
        st = D.StartProduction("SC.Core.BP.SCDefaultProduction")
        if not iris.cls("%SYSTEM.Status").IsOK(st): raise RuntimeError(iris.cls("%SYSTEM.Status").GetErrorText(st))
        print("production started")
}

}
