/// Progress of a data reload, for the page and for the API. ^CrunchCo("reset", phase|step|n|of|at|finished|request): phase is starting (asked, the task manager has not started the reload yet: up to a minute), data (wipe and load),
/// options (SCO prepares the options of the issues), ready or failed. On the public demo (FRESHHOLD_DEMO_USER=1) every change is also written to
/// state.json in the folder of the /crunchco web app, which is served without login: it holds no user, address or error text.
/// A visitor only asks (POST /demo/reset writes "request"); CrunchCo.Setup.ResetService starts CrunchCo.Setup.ResetTask, so sam needs no new permission.
Class CrunchCo.Setup.ResetState
{

ClassMethod Take(name As %String, wait As %Integer = 0) As %Boolean
{
    Lock +^CrunchCo("lock",name):wait
    Quit $Test
}

ClassMethod Release(name As %String)
{
    Lock -^CrunchCo("lock",name)
}

/// FRESHHOLD_DAILY_RESET=1: the public demo, where visitors may reload the data.
ClassMethod Enabled() As %Boolean [ Language = python ]
{
    import os
    return 1 if os.environ.get("FRESHHOLD_DAILY_RESET", "").strip().lower() in ("1", "true", "yes") else 0
}

ClassMethod Phase() As %String
{
    Quit $Get(^CrunchCo("reset","phase"))
}

/// Folder the /crunchco web app serves (Docker: the image's web folder; IPM: the deploy folder), "" if unknown.
ClassMethod WebDir() As %String
{
    New $Namespace
    Set $Namespace = "%SYS"
    Quit $Select(##class(Security.Applications).Get("/crunchco",.p):$Get(p("Path")), 1:"")
}

ClassMethod Set(phase As %String, step As %String = "", done As %Integer = 0, total As %Integer = 0) [ Language = python ]
{
    import iris, os, time, json
    g, now = iris.gref("^CrunchCo"), time.time()
    if phase == "options" and g.get(["reset", "phase"]) != "options": g["reset", "finished"] = now  # the 15 minutes between reloads count from here
    if phase == "failed": g.kill(["reset", "finished"])
    for k, v in (("phase", phase), ("step", step), ("n", done), ("of", total), ("at", now)): g["reset", k] = v
    if os.environ.get("FRESHHOLD_DEMO_USER") != "1": return
    try:
        d = iris.cls(__name__).WebDir()
        if not d: raise RuntimeError("web folder of /crunchco not found")
        doc = {"demo": True, "canReset": bool(iris.cls(__name__).Enabled()), "phase": phase, "step": step, "n": done, "of": total, "updatedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now))}
        with open(os.path.join(d, "state.json.tmp"), "w") as f: json.dump(doc, f)
        os.replace(os.path.join(d, "state.json.tmp"), os.path.join(d, "state.json"))
    except Exception as e: print("state.json WARNING: %s: %s" % (type(e).__name__, e))
}

/// Options phase: how many of the issues SCO analyses are ready for a choice (waiting or ended); ready when all are, or 10 minutes after the load.
ClassMethod Options() [ Language = python ]
{
    import iris, time
    me, g = iris.cls(__name__), iris.gref("^CrunchCo")
    ids = [r[0] for r in iris.sql.exec("SELECT ID FROM SC_Data.Issue WHERE processName='CrunchCo.Issue.Advisor' AND status IN ('open','workflow')")]
    ready = sum(1 for i in ids if iris.cls("CrunchCo.Setup.Loader").AnalysisState(i) in ("waiting", "ended"))
    if ready >= len(ids) or time.time() - float(g.get(["reset", "finished"]) or 0) > 600: me.Set("ready")
    else: me.Set("options", "Preparing the options", ready, len(ids))
}

/// Starts the reload as a scheduled task run now: the reload must not run inside the production, which it updates.
ClassMethod Start() As %Status
{
    Set id = ##class(%SYS.Task).FindId(##class(CrunchCo.Setup.ResetTask).#TaskName)
    If id = "" Quit $$$ERROR(5001, "reset task not installed")
    Quit ##class(%SYS.Task).RunNow(id)
}

/// One pass of CrunchCo.Setup.ResetService (every 5 s): a request starts the reload; "starting" or "data" silent for 3 minutes with no loader holding the lock is a failure.
ClassMethod Tick() [ Language = python ]
{
    import iris, time
    me, g = iris.cls(__name__), iris.gref("^CrunchCo")
    phase = g.get(["reset", "phase"])
    if g.get(["reset", "request"]):
        me.Set("starting", "Reset requested", 0, 7)  # before the request goes, so a second one always finds one of the two
        g.kill(["reset", "request"])
        st = me.Start()
        if st != 1:
            print("reset not started:", iris.cls("%SYSTEM.Status").GetErrorText(st))
            me.Set("failed")
    elif phase == "options": me.Options()
    elif phase in ("starting", "data") and time.time() - float(g.get(["reset", "at"]) or 0) > 180 and me.Take("reset"):  # no loader holds the lock: it died
        me.Release("reset")
        me.Set("failed")
}

/// POST /demo/presence: this tab is open now. Returns {"active": n, "others": n-1}; tabs silent for 45 seconds are forgotten.
ClassMethod Presence(tab As %String) As %String [ Language = python ]
{
    import iris, time, json
    g, now = iris.gref("^CrunchCo"), time.time()
    g["seen", tab] = now
    n, k = 0, g.order(["seen", ""])
    while k is not None:
        nxt = g.order(["seen", k])
        if now - float(g.get(["seen", k])) > 45: g.kill(["seen", k])
        else: n += 1
        k = nxt
    return json.dumps({"active": n, "others": n - 1})
}

/// POST /demo/reset: {"status": 202} when the reload is requested, else 409 with the reason (and "others"). Checks and request under one lock: two clicks give one reload.
/// force: reload even with other people on the demo or within the 15 minutes, never over a reload in progress.
ClassMethod Request(tab As %String, force As %Boolean = 0) As %String [ Language = python ]
{
    import iris, time, json, math
    me, g = iris.cls(__name__), iris.gref("^CrunchCo")
    no = lambda msg, **kw: json.dumps({"status": 409, "error": msg, **kw})
    if not me.Take("request", 5): return no("Another reset request is being handled, try again in a moment.")
    try:
        others = json.loads(me.Presence(tab))["others"]
        if g.get(["reset", "request"]) or g.get(["reset", "phase"]) in ("starting", "data"): return no("A reset is already in progress.")
        if others and not force: return no("%d other %s using the demo." % (others, "person is" if others == 1 else "people are"), others=others)
        wait = float(g.get(["reset", "finished"]) or 0) + 900 - time.time()  # no "finished" after a failed reload: no wait
        if wait > 0 and not force: return no("The data was reloaded a moment ago: try again in %d minute(s)." % math.ceil(wait / 60))
        g["reset", "request"] = time.time()
        return json.dumps({"status": 202})
    finally: me.Release("request")
}

}
