/// Loads the dataset into SC_Data.* with prepared SQL INSERTs (the REST per-record POST of the first version was ~100x slower).
/// Dataset: CrunchCo.Config.Dataset(), either "official" (src/data/official/*.csv, mapped by mapping.json, dates as they are,
/// business date pinned to 2026-12-11) or "demo" (src/data/demo/*.json, dates shifted so the data anchor is now).
/// Every loaded uid is recorded in ^CrunchCo("loaded",table,uid): the wipe deletes exactly those (plus our own issues), nothing else.
Class CrunchCo.Setup.Loader
{

/// Folder holding src/data and src/kpi: Docker default, or ^CrunchCo("root") (set by the IPM module).
ClassMethod Root() As %String
{
    Quit $get(^CrunchCo("root"),"/home/irisowner/crunchco/")
}

/// Called by module.xml (IPM) after copying src/data and src/kpi under <root>.
ClassMethod SetRoot(root As %String)
{
    Set ^CrunchCo("root") = root
}

/// Called by module.xml (IPM) with the Dataset parameter (default demo): a value other than demo always applies; demo applies only when no dataset was chosen
/// before, so an upgrade does not undo an earlier "install freshhold -DDataset=official".
ClassMethod SetDataset(value As %String)
{
    Set value = $zconvert($zstrip(value,"<>W"),"L")
    If (value '= "official") && (value '= "demo") Throw ##class(%Exception.General).%New("Freshhold", 5001,, "Dataset must be official or demo, got "_value)
    If (value = "demo") && ($get(^CrunchCo("dataset")) '= "") Quit
    Set ^CrunchCo("dataset") = value
}

/// Called by module.xml (IPM): the Analytics pages of the SC web app answer 403 until DeepSeeEnabled is set (iris.script does it for Docker).
ClassMethod EnableAnalytics()
{
    New $namespace
    Set $namespace = "%SYS"
    Kill p
    If ##class(Security.Applications).Get("/csp/sc", .p) {
        Set p("DeepSeeEnabled") = 1
        Do ##class(Security.Applications).Modify("/csp/sc", .p)
    }
}

/// Parent -> child; the wipe runs in reverse. Every table either dataset can fill.
ClassMethod Tables() As %String
{
    Quit "Location,Supplier,Customer,Carrier,Product,ProductSupplier,BOM,ProductInventory,InventoryThreshold,PurchaseOrder,PurchaseOrderLine,SupplyShipment,SupplyShipmentLine,SalesOrder,SalesOrderLine,SalesShipment,SalesShipmentLine,DemandPlan,ShippingCost,RouteLeg"
}

/// Demo JSON files (keys are SCO attribute names already).
ClassMethod DemoFiles() As %String
{
    Quit "Location=locations,Supplier=suppliers,Customer=customers,Product=products,BOM=boms,ProductSupplier=productsuppliers,ProductInventory=productinventories,PurchaseOrder=purchaseorders,PurchaseOrderLine=purchaseorderlines,SupplyShipment=supplyshipments,SupplyShipmentLine=supplyshipmentlines,SalesOrder=salesorders,SalesOrderLine=salesorderlines,InventoryThreshold=inventorythresholds,DemandPlan=demandplans,ShippingCost=shippingcosts,RouteLeg=routelegs,TrackingEvent=trackingevents"
}

/// Load (or skip when the official data is already there), rebuild cubes and KPIs, raise alerts. run(1) forces a reload.
/// Two reloads never overlap: the second one returns an error and touches nothing. Returns %Status.
ClassMethod Run(force As %Boolean = 0) As %Status
{
    If '##class(CrunchCo.Setup.ResetState).Take("reset") Quit $$$ERROR(5001, "another reload is running")
    Try { Set sc = ..Reload(force) } Catch ex { Set sc = ex.AsStatus() }
    Do ##class(CrunchCo.Setup.ResetState).Release("reset")
    Quit sc
}

ClassMethod Reload(force As %Boolean = 0) As %Status [ Language = python ]
{
    import iris, os, time, json
    me = iris.cls(__name__)
    state = iris.cls("CrunchCo.Setup.ResetState")
    t0 = t1 = time.time()
    def step(n, text):  # progress for the page (state.json), and the time the step before took
        nonlocal t1
        if n > 1: print("step %d took %.1fs" % (n - 1, time.time() - t1))
        t1 = time.time()
        state.Set("data", text, n, 7)
    try:
        step(1, "Clearing the old data")
        # marker for the docker healthcheck: present only after a complete load
        if os.path.exists("/tmp/crunchco.loaded"): os.remove("/tmp/crunchco.loaded")
        ds = iris.cls("CrunchCo.Config").Dataset()
        if ds not in ("official", "demo"): raise ValueError("dataset must be official or demo, got " + ds)
        g = iris.gref("^CrunchCo")
        # demo account sam / sam (FRESHHOLD_DEMO_USER=1, Docker), and FRESHHOLD_ADMIN_PASSWORD for the admin accounts on a public deployment (before the first SCO call)
        st = iris.cls("CrunchCo.Setup.DemoUser").Install()
        if st != 1: print("demo user WARNING:", iris.cls("%SYSTEM.Status").GetErrorText(st))
        me.EnsureAttribute()
        # official data is static: reload only when missing or another dataset was loaded; demo dates shift, so it always reloads
        if not force and ds == "official" and g.get(["loadedDataset"]) == ds and me.Present():
            print("official dataset already loaded, skipping reload")
        else:
            print("dataset:", ds)
            if not state.Take("track", 30): raise RuntimeError("the tracking round did not finish in 30 s")  # a round in progress ends before the wipe; the next ones see phase "data" and stop
            state.Release("track")
            me.Wipe()
            step(2, "Loading orders, stock and shipments")
            me.Load(ds)
            if ds == "demo":  # first round of the simulated tracking, before the cubes are built: they must see the updated ETAs
                try: print("tracking round:", iris.cls("CrunchCo.Tracking.Simulator").First())
                except Exception as ex: print("tracking WARNING: %s: %s" % (type(ex).__name__, ex))
            step(3, "Building the cubes")
            me.BuildCubes()
            step(4, "Loading the KPIs")
            me.LoadKpis()
        step(5, "Humidity and alerts")
        # humidity: our items in the SCO production, one weather ingest now (offline: recorded fixtures), then zone alerts (demo)
        try:
            iris.cls("CrunchCo.Humidity.Setup").Install()
            for r in json.loads(iris.cls("CrunchCo.Humidity.Weather").Refresh()): print("weather", r["mode"], r["saved"], "readings,", len(r["alerts"]), "issue action(s)")
            iris.cls("CrunchCo.Alert.HumidityService").Install()
        except Exception as ex:
            print("humidity pipeline WARNING: %s: %s" % (type(ex).__name__, ex))
        print("expiry issues:", iris.cls("CrunchCo.Inventory.ExpiryAlert").Run())
        print("low-stock issues:", iris.cls("CrunchCo.Inventory.LowStockAlert").Run())
        step(6, "Scenario analysis")
        try:  # SCO's scenario analysis for the issues on supplier shipments, started ahead of the Advisor
            iris.cls("CrunchCo.SAM.Sim").Install()
            print("scenario runs [started, collected, failed]:", iris.cls("CrunchCo.SAM.Sim").Sweep())
        except Exception as ex: print("scenario analysis WARNING: %s: %s" % (type(ex).__name__, ex))
        step(7, "Dashboard and views")
        # after the issues exist: the issue cube and the Analytics dashboard
        try: print("BI dashboard:", iris.cls("CrunchCo.BI.Dashboard").Install())
        except Exception as ex: print("BI dashboard WARNING: %s: %s" % (type(ex).__name__, ex))
        # SQL views with Sam's numbers for external BI tools (Superset)
        try: print("SQL views:", iris.cls("CrunchCo.BI.SupplyViews").Install())
        except Exception as ex: print("SQL views WARNING: %s: %s" % (type(ex).__name__, ex))
        # again now that every schema exists, for the demo user's read grants
        iris.cls("CrunchCo.Setup.DemoUser").Install()
        # public demo: FRESHHOLD_DAILY_RESET=1 reloads every night (issues closed by visitors reopen); 0 unschedules; unset leaves it alone
        reset = os.environ.get("FRESHHOLD_DAILY_RESET", "").strip().lower()
        if reset in ("1", "true", "yes"): print("daily reset:", iris.cls("CrunchCo.Setup.ResetTask").Install())
        elif reset: iris.cls("CrunchCo.Setup.ResetTask").Remove()
        with open("/tmp/crunchco.loaded", "w") as f: f.write(iris.cls("CrunchCo.Config").AsOf() + "\n")
        print("step 7 took %.1fs" % (time.time() - t1))
        state.Set("options", "Preparing the options", 0, 0)
        state.Options()
        print("loader done in %.1fs" % (time.time() - t0))
        return 1
    except Exception as ex:
        import traceback
        traceback.print_exc()
        print("LOADER ERROR: %s: %s" % (type(ex).__name__, ex))
        state.Set("failed")
        return iris.cls("%SYSTEM.Status").Error(5001, "%s: %s" % (type(ex).__name__, ex))
}

/// 1 when every table of the last load still has at least the rows loaded.
ClassMethod Present() As %Boolean [ Language = python ]
{
    import iris
    g = iris.gref("^CrunchCo")
    n = 0
    for t in iris.cls(__name__).Tables().split(","):
        want = g.get(["loaded", t]) or 0
        if want and list(iris.sql.exec("SELECT COUNT(*) FROM SC_Data." + t))[0][0] < want: return 0
        n += want
    return 1 if n else 0
}

/// Create Location.maxHumidity (Numeric) via the scmodel API only when the column is missing.
ClassMethod EnsureAttribute() [ Language = python ]
{
    import iris
    if list(iris.sql.exec("SELECT 1 FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA='SC_Data' AND TABLE_NAME='Location' AND COLUMN_NAME='maxHumidity'")): return
    iris.cls(__name__).Call("POST", "scmodel/v1/attributes/Location", '{"name":"maxHumidity","dataType":"Numeric"}')
    print("created attribute maxHumidity")
}

/// State of an issue's latest SCO analysis: "none", "running" (or queued), "written" (options written, SCO's check task, once a minute, has not seen them yet), "waiting" (for Sam's choice) or "ended". ObjectScript: Embedded Python cannot take the empty object of an issue without one.
ClassMethod AnalysisState(issueId As %Integer) As %String
{
    Set a = ##class(SC.Data.Issue).%OpenId(issueId).getLatestAnalysis()
    Quit $select('$isobject(a):"none", $listfind($listbuild("completed","failed","terminated"),a.status):"ended", a.status="workflow":"waiting", (a.status="running custom bp")&&(a.rootCauseAnalysis'=""):"written", 1:"running")
}

/// Cancel the open tasks of CrunchCo.Issue.Decision, so the processes waiting on issues about to be deleted end.
ClassMethod CancelDecisions()
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT ID FROM EnsLib_Workflow.TaskResponse WHERE TaskStatus_IsComplete=0 AND TaskStatus_RoleName='CrunchCo.Issue.Decision'")
    While rs.%Next() { Set sc = ##class(EnsLib.Workflow.Engine).CompleteTask(##class(EnsLib.Workflow.TaskResponse).%OpenId(rs.%GetData(1)), "Cancelled") }
}

/// Wipe what the last load inserted (uids in ^CrunchCo("loaded")), our own issues, what the tracking simulator wrote to SCO, and the humidity readings.
ClassMethod Wipe() [ Language = python ]
{
    import iris
    g = iris.gref("^CrunchCo")
    def delete(st, *args):  # a DELETE that finds no row raises SQLCODE 100
        try: st.execute(*args)
        except Exception as e:
            if getattr(e, "sqlcode", None) != 100: raise
    iris.cls(__name__).DropKpis()  # or SCO's master task would raise issues from the old cubes while the tables are empty
    iris.cls(__name__).CancelDecisions()
    iris.cls("CrunchCo.Tracking.Simulator").Clear()  # through the SCO Data API, before the shipments and locations it refers to go
    g.kill(["sim"])  # scenario runs of the issues deleted below
    # KPI issues have GUID uids; ours (humidity, expiry) start with CC-. An issue whose options are not written yet stays: deleting it
    # makes SCO's "Run Issue Analysis" fail every 30 s on the missing issue and blocks the queue (the next wipe removes it).
    # "written" must go: CancelDecisions ended its choice, kept it would show options nobody can choose.
    st = iris.sql.prepare("DELETE FROM SC_Data.Issue WHERE ID = ?")
    for r in list(iris.sql.exec("SELECT ID, processName FROM SC_Data.Issue WHERE triggerType='KPI' OR uid %STARTSWITH 'CC-'")):
        if not r[1] or iris.cls(__name__).AnalysisState(r[0]) != "running": delete(st, r[0])
    tables = iris.cls(__name__).Tables().split(",")
    # first run after the REST-based loader (no record yet): it owned the CC-* uids of these tables
    legacy = g.get(["loadedDataset"]) is None
    for t in reversed(tables):
        if legacy and t in ("Location", "Supplier", "Product", "ProductSupplier", "ProductInventory", "PurchaseOrder", "PurchaseOrderLine", "SupplyShipment", "SupplyShipmentLine"):
            delete(iris.sql.prepare("DELETE FROM SC_Data." + t + " WHERE uid %STARTSWITH 'CC-'"))
        st = iris.sql.prepare("DELETE FROM SC_Data." + t + " WHERE uid = ?")
        k = g.order(["loaded", t, ""])
        while k is not None:
            delete(st, k)
            k = g.order(["loaded", t, k])
        g.kill(["loaded", t])
    g.kill(["loadedDataset"])
    for c in ("HumidityReading", "UndoneDecision"): iris.cls("CrunchCo.Data." + c)._KillExtent()
}

/// Load every table of the dataset, verify row counts, record uids and the business date.
ClassMethod Load(ds As %String) [ Language = python ]
{
    import iris, json, time
    from datetime import datetime, timedelta, timezone
    me = iris.cls(__name__)
    g = iris.gref("^CrunchCo")
    delta = 0
    if ds == "official":
        g["asOf"] = "2026-12-11 23:59:59"  # end of the snapshot day: everything up to Dec 11 has happened
    else:
        g.kill(["asOf"])  # AsOf() = real clock
        now = datetime.now(timezone.utc)
        delta = int((now.replace(minute=0, second=0, microsecond=0) - datetime(2026, 12, 6, 12, tzinfo=timezone.utc)).total_seconds())
    def cell(v, dtype):  # one value for an INFORMATION_SCHEMA column type; empty -> NULL
        if v is None or v == "": return None
        if dtype == "timestamp":
            s = str(v).strip().replace("T", " ").rstrip("Z")
            return s + " 00:00:00" if len(s) == 10 else s
        if dtype in ("numeric", "double", "decimal"): return float(v)
        if dtype in ("integer", "bigint", "smallint"): return int(float(v))
        if dtype == "bit": return 1 if str(v).strip().upper() in ("1", "YES", "TRUE", "Y") else 0
        return str(v)
    report = []
    for t in me.Tables().split(","):
        rows = me.Rows(ds, t, delta)
        if not rows: continue
        meta = {r[0]: r[1] for r in iris.sql.exec("SELECT COLUMN_NAME, DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA='SC_Data' AND TABLE_NAME=?", t)}
        attrs = list(dict.fromkeys(a for r in rows for a in r))
        bad = [a for a in attrs if a not in meta]
        if bad: raise ValueError(t + ": not SC_Data columns: " + ", ".join(bad))
        stmts = {}  # one INSERT per set of non-empty columns: SQL NULL is rejected by SCO's DateTime validation, an omitted column is not
        before = list(iris.sql.exec("SELECT COUNT(*) FROM SC_Data." + t))[0][0]
        iris.sql.exec("START TRANSACTION")
        try:
            for r in rows:
                v = {a: cell(r.get(a), meta[a]) for a in attrs}
                cols = tuple(a for a in attrs if v[a] is not None)
                if cols not in stmts:
                    stmts[cols] = iris.sql.prepare('INSERT INTO SC_Data.%s (%s) VALUES (%s)' % (t, ",".join('"%s"' % a for a in cols), ",".join("?" * len(cols))))
                stmts[cols].execute(*[v[a] for a in cols])
            iris.sql.exec("COMMIT")
        except Exception:
            iris.sql.exec("ROLLBACK")
            raise
        after = list(iris.sql.exec("SELECT COUNT(*) FROM SC_Data." + t))[0][0]
        if after - before != len(rows): raise RuntimeError("%s: loaded %d rows, expected %d" % (t, after - before, len(rows)))
        for r in rows: g["loaded", t, r["uid"]] = ""
        g["loaded", t] = len(rows)
        report.append("%-20s %6d rows" % (t, len(rows)))
    if ds == "demo":
        report.append("%-20s %6d rows" % ("HumidityReading", me.LoadHumidity(delta)))
        iris.cls("CrunchCo.Tracking.Simulator").Seed(delta)
    g["loadedDataset"] = ds
    for line in report: print(line)
}

/// Records of one table as dicts {SCO attribute: raw value}; [] when the dataset has no such table.
ClassMethod Rows(ds, table, delta = 0) [ Language = python ]
{
    import iris, json, csv, os, re
    from datetime import datetime, timedelta
    d = os.path.join(iris.cls(__name__).Root(), "src", "data", ds)
    def read(f): return list(csv.DictReader(open(os.path.join(d, f), newline="", encoding="utf-8-sig")))
    if ds == "demo":
        f = dict(x.split("=") for x in iris.cls(__name__).DemoFiles().split(",")).get(table)
        if not f: return []
        iso = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$")
        shift = lambda v: (datetime.strptime(v, "%Y-%m-%dT%H:%M:%SZ") + timedelta(seconds=delta)).strftime("%Y-%m-%d %H:%M:%S") if isinstance(v, str) and iso.match(v) else v
        return [{k: shift(v) for k, v in r.items()} for r in json.load(open(os.path.join(d, f + ".json")))]
    spec = json.load(open(os.path.join(d, "mapping.json")))["tables"].get(table)
    if not spec: return []
    idx = {}
    def value(m, r):
        if isinstance(m, str): return r[m]
        if "const" in m: return m["const"]
        if "col" in m:
            p = r[m["col"]].split(m["split"])
            return p[m["i"]].strip() if len(p) > m["i"] else None
        l = m["lookup"]
        k = (l["file"], l["key"], l["val"])
        if k not in idx: idx[k] = {x[l["key"]]: x[l["val"]] for x in read(l["file"])}
        return idx[k].get(r[l["by"]])
    return [{a: value(m, r) for a, m in spec["map"].items()} for r in read(spec["file"])]
}

/// Demo humidity readings (shifted like the rest); returns the row count.
ClassMethod LoadHumidity(delta As %Integer) As %Integer [ Language = python ]
{
    import iris, json, os
    from datetime import datetime, timedelta
    rows = json.load(open(os.path.join(iris.cls(__name__).Root(), "src", "data", "demo", "humidity.json")))
    st = iris.sql.prepare("INSERT INTO CrunchCo_Data.HumidityReading (location, sensorId, ts, relativeHumidity, temperature) VALUES (?,?,?,?,?)")
    iris.sql.exec("START TRANSACTION")
    for r in rows:
        ts = (datetime.strptime(r["ts"], "%Y-%m-%dT%H:%M:%SZ") + timedelta(seconds=delta)).strftime("%Y-%m-%d %H:%M:%S")
        st.execute(r["location"], r["sensorId"], ts, r["relativeHumidity"], r["temperature"])
    iris.sql.exec("COMMIT")
    return len(rows)
}

/// Rows each table must have after a load of the current dataset, as JSON {"Table":n}.
ClassMethod Expected() As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    ds = iris.cls("CrunchCo.Config").Dataset()
    n = {t: len(me.Rows(ds, t, 0)) for t in me.Tables().split(",")}
    return json.dumps({t: c for t, c in n.items() if c})
}

/// Rebuild the cubes behind the supplier KPIs.
ClassMethod BuildCubes() [ Language = python ]
{
    import iris
    S = iris.cls("%SYSTEM.Status")
    for c in ("SupplyShipmentCube", "SupplierDeliveryCube", "FillRateCube", "HumidityCube", "StockExpiryCube", "OrderBookCube", "RevenueCube"):
        st = iris.cls("%DeepSee.Utils")._BuildCube(c, 0, 0)
        if not S.IsOK(st): raise RuntimeError("cube " + c + ": " + S.GetErrorText(st))
        print("built cube", c)
}

/// The src/kpi/*.json definitions.
ClassMethod KpiFiles() [ Language = python ]
{
    import iris, os, json, glob
    return [json.load(open(f)) for f in sorted(glob.glob(os.path.join(iris.cls(__name__).Root(), "src", "kpi", "*.json")))]
}

ClassMethod DropKpis() [ Language = python ]
{
    import iris
    me = iris.cls(__name__)
    for d in me.KpiFiles():
        try: me.Call("DELETE", "scbi/v1/kpi/definitions/" + d["name"])
        except Exception: pass
}

/// (Re)create every KPI definition. The two with issueKpi (late deliveries, inbound at risk) raise one issue per shipment: SCO's master task
/// does it every minute, so this only waits for it. Forcing it with kpiissues at the same moment makes SCO close valid issues (sco-bug-reports #19).
ClassMethod LoadKpis() [ Language = python ]
{
    import iris, json, time
    me = iris.cls(__name__)
    me.DropKpis()
    for d in me.KpiFiles():
        me.Call("POST", "scbi/v1/kpi/definitions", json.dumps(d))
        print("loaded kpi", d["name"])
    count = lambda: list(iris.sql.exec("SELECT COUNT(*), COUNT(DISTINCT triggerObjectId) FROM SC_Data.Issue WHERE triggerType='KPI'"))[0]
    t, last = time.time(), [0, 0]
    while time.time() - t < 150:
        time.sleep(3)
        now = list(count())
        if now[1] == 2 and now == last: break
        last = now
    print("kpi issues raised by SCO:", last[0], "in %.0fs" % (time.time() - t))
}

/// What the KPI answers depend on: the last build or sync of the cubes behind them, the KPI definitions, and the day. Embedded SQL: the demo user has no right on SCO's definitions. "" in the minute after one (a build may still be running): nothing is kept then.
ClassMethod CubeStamp() As %String
{
    Set s = +$horolog, now = $horolog*86400+$piece($horolog,",",2)
    For c = "SUPPLIERDELIVERYCUBE","FILLRATECUBE","STOCKEXPIRYCUBE","ORDERBOOKCUBE","REVENUECUBE" {
        Set t = $get(^DeepSee.Update("cubes",c,"lastDataUpdate"))
        If (t = "") || (now-(t*86400+$piece(t,",",2)) < 60) Return ""
        Set s = s_";"_t
    }
    &sql(DECLARE K CURSOR FOR SELECT ID, status, warningThreshold, watchingThreshold INTO :id, :st, :warning, :watching FROM SC_Core_Analytics_KPI.KpiDefinition ORDER BY ID)
    &sql(OPEN K)
    For { &sql(FETCH K) Quit:SQLCODE  Set s = s_";"_id_","_st_","_warning_","_watching }
    If SQLCODE < 0 Set s = ""
    &sql(CLOSE K)
    Return s
}

/// GET of scbi/v1/kpi/<path>, asked to SCO again only after the cubes or a KPI definition changed. A KPI that SCO cannot compute (<DIVIDE>) is remembered too.
ClassMethod Kpi(path As %String) As %String [ Language = python ]
{
    import iris, json
    me, g = iris.cls(__name__), iris.gref("^CrunchCo")
    stamp = me.CubeStamp()
    kept = json.loads(g.get(["kpi", path]) or "[0, 0, 0]")
    if not stamp or kept[0] != stamp:
        try: kept = [stamp, 1, me.Call("GET", "scbi/v1/kpi/" + path)]
        except RuntimeError as e:
            if "DIVIDE" not in str(e): raise
            kept = [stamp, 0, str(e)]
        if stamp: g["kpi", path] = json.dumps(kept)
    if not kept[1]: raise RuntimeError(kept[2])
    return kept[2]
}

/// HTTP call to the local SCO REST API (/api/SC/<path>); raises on non-2xx (with body). Returns the response body text ("" if none).
ClassMethod Call(method As %String, path As %String, body As %String = "") As %String [ Language = python ]
{
    import base64, os, urllib.request, urllib.error
    auth = ("_SYSTEM:" + (os.environ.get("FRESHHOLD_ADMIN_PASSWORD") or "SYS")).encode()
    req = urllib.request.Request("http://localhost:52773/api/SC/" + path, data=body.encode() if body else None, method=method,
        headers={"Content-Type": "application/json", "Authorization": "Basic " + base64.b64encode(auth).decode()})
    try:
        with urllib.request.urlopen(req, timeout=600) as r: return r.read().decode()
    except urllib.error.HTTPError as e:
        raise RuntimeError("HTTP %d %s %s: %s" % (e.code, method, path, e.read().decode()))
}

}
