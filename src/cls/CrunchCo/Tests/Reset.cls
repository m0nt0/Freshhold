/// "Reset demo data": the 409 reasons, presence of tabs, 400/404/503 answers, one reload for two requests, the lock, the stale "data" phase and state.json.
/// ^CrunchCo("reset") and ^CrunchCo("seen") are saved and put back. Needs the production idle of reload requests: it is run with the queue empty like the others.
Class CrunchCo.Tests.Reset Extends %UnitTest.TestCase
{

ClassMethod Now() As %Double [ Language = python ]
{
    import time
    return time.time()
}

ClassMethod Env(name As %String, value As %String) [ Language = python ]
{
    import os
    os.environ[name] = str(value)
}

Method OnBeforeAllTests() As %Status
{
    Kill ^IRIS.Temp.ResetTest
    Merge ^IRIS.Temp.ResetTest("reset") = ^CrunchCo("reset"), ^IRIS.Temp.ResetTest("seen") = ^CrunchCo("seen")
    Quit $$$OK
}

Method OnAfterAllTests() As %Status
{
    Do ..Clean()
    // state.json as it was, then the globals as they were
    Do ##class(CrunchCo.Setup.ResetState).Set($Get(^IRIS.Temp.ResetTest("reset","phase"),"ready"), $Get(^IRIS.Temp.ResetTest("reset","step")), +$Get(^IRIS.Temp.ResetTest("reset","n")), +$Get(^IRIS.Temp.ResetTest("reset","of")))
    Kill ^CrunchCo("reset"), ^CrunchCo("seen")
    Merge ^CrunchCo("reset") = ^IRIS.Temp.ResetTest("reset"), ^CrunchCo("seen") = ^IRIS.Temp.ResetTest("seen")
    Kill ^IRIS.Temp.ResetTest
    Quit $$$OK
}

/// Empty state; the reload requested is taken back at once (the production would start it within 5 s).
ClassMethod Clean()
{
    Kill ^CrunchCo("reset"), ^CrunchCo("seen")
    Set ^CrunchCo("reset","phase") = "ready", ^CrunchCo("reset","at") = ..Now()
}

ClassMethod Tab(n As %Integer) As %String
{
    Quit "00000000-0000-4000-8000-00000000000"_n
}

ClassMethod Ask(tab As %String, force As %Boolean = 0) As %DynamicObject
{
    Set res = {}.%FromJSON(##class(CrunchCo.Setup.ResetState).Request(tab, force))
    Kill ^CrunchCo("reset","request")
    Quit res
}

/// Answer of a route as the REST dispatcher would produce it: the status line.
ClassMethod Status(class As %String, method As %String, body As %String, args... As %String) As %String
{
    New %request, %response
    Set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    Set %request.Content = ##class(%CSP.CharacterStream).%New()
    Do %request.Content.Write(body)
    Do $classmethod(class, method, args...)
    Quit %response.Status
}

Method TestPresenceCountsOthers()
{
    Do ..Clean()
    Set a = {}.%FromJSON(##class(CrunchCo.Setup.ResetState).Presence(..Tab(1)))
    Do $$$AssertEquals(a.others, 0, "alone: no others")
    Set b = {}.%FromJSON(##class(CrunchCo.Setup.ResetState).Presence(..Tab(2)))
    Do $$$AssertEquals(b.active, 2, "two tabs active")
    Do $$$AssertEquals(b.others, 1, "the other one counts")
}

Method TestOldEntriesIgnoredAndRemoved()
{
    Do ..Clean()
    Set ^CrunchCo("seen",..Tab(2)) = ..Now()-46
    Set a = {}.%FromJSON(##class(CrunchCo.Setup.ResetState).Presence(..Tab(1)))
    Do $$$AssertEquals(a.others, 0, "a tab silent for 46 s is gone")
    Do $$$AssertNotTrue($Data(^CrunchCo("seen",..Tab(2))), "and its entry removed")
}

Method TestOtherTabBlocksThenExpires()
{
    Do ..Clean()
    Set ^CrunchCo("seen",..Tab(2)) = ..Now()-10
    Set r = ..Ask(..Tab(1))
    Do $$$AssertEquals(r.status, 409, "another tab in use: 409")
    Do $$$AssertEquals(r.others, 1, "says how many")
    Do $$$AssertTrue(r.error [ "1 other person is using the demo", "singular")
    Set ^CrunchCo("seen",..Tab(3)) = ..Now()-10
    Do $$$AssertTrue(..Ask(..Tab(1)).error [ "2 other people are using the demo", "plural")
    Set ^CrunchCo("seen",..Tab(2)) = ..Now()-46, ^CrunchCo("seen",..Tab(3)) = ..Now()-46
    Do $$$AssertEquals(..Ask(..Tab(1)).status, 202, "their session expired after 45 s: accepted")
}

Method TestInProgress()
{
    Do ..Clean()
    For phase = "starting", "data" {
        Set ^CrunchCo("reset","phase") = phase
        Set r = ..Ask(..Tab(1))
        Do $$$AssertEquals(r.status, 409, phase_": 409")
        Do $$$AssertTrue(r.error [ "already in progress", phase_": reason")
    }
    Set ^CrunchCo("reset","phase") = "ready", ^CrunchCo("reset","request") = ..Now()
    Do $$$AssertEquals({}.%FromJSON(##class(CrunchCo.Setup.ResetState).Request(..Tab(1))).status, 409, "a request already waiting: 409")
    Kill ^CrunchCo("reset","request")
}

Method TestPauseAfterReload()
{
    Do ..Clean()
    Set ^CrunchCo("reset","finished") = ..Now()-300
    Set r = ..Ask(..Tab(1))
    Do $$$AssertEquals(r.status, 409, "5 minutes after the last reload: 409")
    Do $$$AssertTrue(r.error [ "10 minute(s)", "says how long: "_r.error)
    Set ^CrunchCo("reset","finished") = ..Now()-901
    Do $$$AssertEquals(..Ask(..Tab(1)).status, 202, "after 15 minutes: accepted")
    Set ^CrunchCo("reset","phase") = "failed"
    Kill ^CrunchCo("reset","finished")
    Do $$$AssertEquals(..Ask(..Tab(1)).status, 202, "after a failed reload: no pause")
}

Method TestForce()
{
    Do ..Clean()
    Set ^CrunchCo("seen",..Tab(2)) = ..Now()-10
    Do $$$AssertEquals(..Ask(..Tab(1)).status, 409, "another person, no force: 409")
    Do $$$AssertEquals(..Ask(..Tab(1), 1).status, 202, "another person, forced: accepted")
    Set ^CrunchCo("reset","finished") = ..Now()-300
    Do $$$AssertEquals(..Ask(..Tab(1), 1).status, 202, "within the 15 minutes, forced: accepted")
    Set ^CrunchCo("reset","phase") = "data"
    Do $$$AssertEquals(..Ask(..Tab(1), 1).status, 409, "a reload in progress cannot be forced")
    // over the API: only a JSON true forces
    Set old = $System.Util.GetEnviron("FRESHHOLD_DAILY_RESET")
    Do ..Env("FRESHHOLD_DAILY_RESET", 1)
    For f = "false", """true""", "1", "true" {
        Do ..Clean()
        Set ^CrunchCo("seen",..Tab(2)) = ..Now()-10
        Set status = ..Status("CrunchCo.API.Demo", "Reset", "{""tab"":"""_..Tab(1)_""",""force"":"_f_"}")
        Kill ^CrunchCo("reset","request")
        Do $$$AssertEquals(status, $Select(f="true":"202 Accepted", 1:"409 Conflict"), "force "_f)
    }
    Do ..Env("FRESHHOLD_DAILY_RESET", old)
}

Method TestDoubleRequestIsOneReload()
{
    Do ..Clean()
    Set a = {}.%FromJSON(##class(CrunchCo.Setup.ResetState).Request(..Tab(1)))
    Set when = $Get(^CrunchCo("reset","request"))
    Set b = {}.%FromJSON(##class(CrunchCo.Setup.ResetState).Request(..Tab(1)))
    Do $$$AssertEquals(a.status, 202, "first accepted")
    Do $$$AssertEquals(b.status, 409, "second refused")
    Do $$$AssertEquals($Get(^CrunchCo("reset","request")), when, "one request, untouched")
    Kill ^CrunchCo("reset","request")
}

Method TestBadTabAndNotTheDemo()
{
    Set old = $System.Util.GetEnviron("FRESHHOLD_DAILY_RESET")
    Do ..Env("FRESHHOLD_DAILY_RESET", 1)
    For bad = "{""tab"":""nope""}", "{""tab"":5}", "{}", "[]", "not json", "{""tab"":{""a"":1}}" {
        Do $$$AssertEquals(..Status("CrunchCo.API.Demo", "Reset", bad), "400 Bad Request", "reset with "_bad)
        Do $$$AssertEquals(..Status("CrunchCo.API.Demo", "Presence", bad), "400 Bad Request", "presence with "_bad)
    }
    Do ..Env("FRESHHOLD_DAILY_RESET", 0)
    Do $$$AssertEquals(..Status("CrunchCo.API.Demo", "Reset", "{""tab"":"""_..Tab(1)_"""}"), "404 Not Found", "reset outside the public demo: 404")
    Do $$$AssertEquals(..Status("CrunchCo.API.Demo", "Presence", "{""tab"":"""_..Tab(1)_"""}"), "404 Not Found", "presence outside the public demo: 404")
    Do ..Env("FRESHHOLD_DAILY_RESET", old)
    Do $$$AssertNotTrue($Data(^CrunchCo("reset","request")), "nothing was requested")
}

Method TestWritesAnswer503WhileDataIsReloaded()
{
    Do ..Clean()
    Set ^CrunchCo("reset","phase") = "data"
    Do $$$AssertEquals(..Status("CrunchCo.API.Today", "Close", "{}", "x"), "503 Service Unavailable", "close an issue")
    Do $$$AssertEquals(..Status("CrunchCo.API.Humidity", "PostReadings", "[]"), "503 Service Unavailable", "post readings")
    Do $$$AssertEquals(..Status("CrunchCo.API.Humidity", "PostRefresh", ""), "503 Service Unavailable", "refresh the weather")
    Set ^CrunchCo("reset","phase") = "options"
    Do $$$AssertNotEquals(..Status("CrunchCo.API.Today", "Close", "{}", "x"), "503 Service Unavailable", "in the options phase issues can be closed")
}

Method TestStateFileHasOnlyTheState()
{
    Do ..Clean()
    Set dir = ##class(CrunchCo.Setup.ResetState).WebDir()
    Do $$$AssertTrue(dir '= "", "the web folder of /crunchco is found")
    If $System.Util.GetEnviron("FRESHHOLD_DEMO_USER") '= 1 Do $$$LogMessage("skipped: no state.json without FRESHHOLD_DEMO_USER=1") Quit
    Do ##class(CrunchCo.Setup.ResetState).Set("data", "Loading orders", 2, 7)
    Set f = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(f.LinkToFile(dir_"state.json"))
    Set j = {}.%FromJSON(f.Read(10000))
    Set it = j.%GetIterator(), n = 0, odd = ""
    While it.%GetNext(.k) { Set n = n+1 If '$listfind($lb("canReset","demo","n","of","phase","step","updatedAt"), k) Set odd = odd_k }
    Do $$$AssertEquals(n_"/"_odd, "7/", "exactly the 7 state fields")
    Do $$$AssertEquals(j.phase_"/"_j.step_"/"_j.n_"/"_j.of, "data/Loading orders/2/7", "values")
    Do $$$AssertTrue(j.updatedAt ? 4N1"-"2N1"-"2N1"T"2N1":"2N1":"2N1"Z", "UTC time")
    Do ##class(CrunchCo.Setup.ResetState).Set("failed")
    Do $$$AssertNotTrue($Data(^CrunchCo("reset","finished")), "a failed reload leaves no pause")
}

/// Holds the reload lock for a few seconds, as a running reload would.
ClassMethod Hold()
{
    If '##class(CrunchCo.Setup.ResetState).Take("reset") Quit
    Hang 6
    Do ##class(CrunchCo.Setup.ResetState).Release("reset")
}

Method TestLockAndStalePhase()
{
    Do ..Clean()
    Job ..Hold()
    Hang 1.5
    Set ^CrunchCo("reset","phase") = "data", ^CrunchCo("reset","at") = ..Now()-200, ^CrunchCo("reset","step") = "Loading the KPIs"
    Set sc = ##class(CrunchCo.Setup.Loader).Run(1)
    Do $$$AssertTrue($$$ISERR(sc), "a second reload does not start while one holds the lock")
    Do $$$AssertEquals(^CrunchCo("reset","phase")_"/"_^CrunchCo("reset","step"), "data/Loading the KPIs", "and leaves the state alone")
    Do ##class(CrunchCo.Setup.ResetState).Tick()
    Do $$$AssertEquals(^CrunchCo("reset","phase"), "data", "silent for 3 minutes but the loader holds the lock: still data")
    Hang 6
    Do ##class(CrunchCo.Setup.ResetState).Tick()
    Do $$$AssertEquals(^CrunchCo("reset","phase"), "failed", "silent, no lock: failed")
}

}
