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
             ("CrunchCo.Humidity.SensorService", 1, []), ("CrunchCo.Humidity.Process", 1, []), ("CrunchCo.Humidity.IssueOperation", 1, [])]
    new = [i for i in items if i[0] not in have]
    for name, pool, settings in new:
        it = iris.cls("Ens.Config.Item")._New()
        it.Name = it.ClassName = name
        it.PoolSize, it.Enabled, it.Category = pool, 1, "Freshhold"
        for tgt, k, v in settings:
            s = iris.cls("Ens.Config.Setting")._New()
            s.Target, s.Name, s.Value = tgt, k, v
            it.Settings.Insert(s)
        P.Items.Insert(it)
    if new:
        st = P._Save()
        if not iris.cls("%SYSTEM.Status").IsOK(st): raise RuntimeError(iris.cls("%SYSTEM.Status").GetErrorText(st))
        print("production items added:", ", ".join(i[0] for i in new))
    D = iris.cls("Ens.Director")
    if D.IsProductionRunning():
        if new: D.UpdateProduction()
    else:
        st = D.StartProduction("SC.Core.BP.SCDefaultProduction")
        if not iris.cls("%SYSTEM.Status").IsOK(st): raise RuntimeError(iris.cls("%SYSTEM.Status").GetErrorText(st))
        print("production started")
}

}
