/// One integration run through SCO's Issue Analysis: the master task starts the advisor, the scenarios come back through the REST endpoint.
/// Named to run first in the suite: the Loader and KPI suites reload the data, which queues about 45 new analyses (about 25 minutes) and the new issue would wait behind them.
Class CrunchCo.Tests.Advisor Extends %UnitTest.TestCase
{

/// Open issues that name a process and whose options are not written yet.
ClassMethod Pending() As %Integer
{
    Set n = 0, rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT ID FROM SC_Data.Issue WHERE processName IS NOT NULL AND status IN ('open','workflow')")
    While rs.%Next() {
        If '$listfind($listbuild("ended","waiting"), ##class(CrunchCo.Setup.Loader).AnalysisState(rs.%GetData(1))) Set n = n + 1
    }
    Quit n
}

/// A finished analysis of any advisor issue must have the options, and a new issue is created and awaited (up to 3 minutes) when the queue is empty.
/// An issue is deleted only after its analysis is completed: SCO's queue fails on a deleted issue and stops (FINDINGS, Issue Analysis).
Method TestAnalysisThroughSco()
{
    Set id = ##class(CrunchCo.Tests.Brief).Scalar("SELECT TOP 1 uid FROM SC_Data.Issue WHERE processName IS NOT NULL AND uid<>'CC-HUM-TEST-ANALYSIS' ORDER BY ID")
    If id '= "", ##class(CrunchCo.Tests.Brief).Http("GET","issues/"_id_"/analysis","",.a) = 404 Set id = ""
    If id = "" {
        Do $$$AssertSkipped("SCO has not analysed any issue yet (about 30 s each after a load)")
    } Else {
        Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("GET","issues/"_id_"/analysis","",.a),200,"analysis of an analysed issue")
        Do $$$AssertTrue(a.options.%Size()>=2,"at least two scenarios")
        Do $$$AssertTrue(##class(CrunchCo.Tests.Options).Rec(a)>0,"exactly one recommended scenario")
        Do $$$AssertTrue(a.cause'="","cause set")
    }
    Set uid = "CC-HUM-TEST-ANALYSIS"
    If ..Pending() > 0 {
        Do $$$AssertSkipped("SCO is still working through its queue")
    } Else {
        Set loc = ##class(CrunchCo.Tests.Brief).Scalar("SELECT TOP 1 uid FROM SC_Data.Location WHERE type='Warehouse' OR type='warehouse'")
        // a test issue left by an earlier run is replaced only when its run has ended
        If ##class(CrunchCo.Tests.Brief).Scalar("SELECT COUNT(*) FROM SC_Data.Issue WHERE uid=?",uid) {
            Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/issues/"_uid)
        }
        Do ##class(CrunchCo.Setup.Loader).Call("POST","scdata/v1/issues",{"uid":(uid),"description":"Humidity test","triggerType":"API","triggerObjectId":(loc),"impactedObjectType":"Location","impactedObjectId":(loc),"severity":3,"processName":"CrunchCo.Issue.Advisor"}.%ToJSON())
        Set code = 404, st = "", t = $zhorolog
        While ($zhorolog-t < 180) && (st '= "workflow") {
            Hang 5
            Set code = ##class(CrunchCo.Tests.Brief).Http("GET","issues/"_uid_"/analysis","",.b)
            Set st = $select(code=200:b.analysisStatus, 1:"")
            // options there, SCO's check task not yet passed: a reload must not take it for a run in progress (Loader.Wipe)
            If st = "running custom bp" Do $$$AssertTrue($listfind($listbuild("written","waiting"), ##class(CrunchCo.Setup.Loader).AnalysisState(##class(CrunchCo.Tests.Brief).Scalar("SELECT ID FROM SC_Data.Issue WHERE uid=?",uid))),"options written, not running")
        }
        Do $$$AssertEquals(st,"workflow","a new issue gets its options from SCO's master task within 3 minutes and waits for the choice")
        If st = "workflow" {
            // a run that hung, as SCO leaves it after an hour: the hourly poll starts a new one and the choice is back
            Set i = ##class(SC.Data.Issue).%OpenId(##class(CrunchCo.Tests.Brief).Scalar("SELECT ID FROM SC_Data.Issue WHERE uid=?",uid)), an = i.getLatestAnalysis()
            Set an.status = "failed" Do an.%Save() Set i.status = "open" Do i.%Save() Kill i, an
            Do $$$AssertTrue(##class(CrunchCo.Alert.HumidityService).RetryStalled()[uid,"a stalled analysis is started again")
            Set t = $zhorolog
            Do { Hang 2 Set is = ##class(CrunchCo.Tests.Brief).Scalar("SELECT status FROM SC_Data.Issue WHERE uid=?",uid) } While (is '= "workflow") && ($zhorolog-t < 180)
            Do $$$AssertEquals(is,"workflow","and waits for the choice again")
            Do ##class(CrunchCo.Tests.Brief).Http("GET","issues/"_uid_"/analysis","",.b)
            Do $$$AssertTrue(##class(CrunchCo.Tests.Options).Rec(b)>0,"one recommended scenario")
            Do $$$AssertEquals(b.options.%Get(0).costImpact,0,"moving costs 0")
            Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Scalar("SELECT severity FROM SC_Data.Issue WHERE uid=?",uid),3,"the analysis keeps the severity of the issue")
            Set close = "issues/"_uid_"/close"
            Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("POST",close,"{""option"":9}",.e),400,"an option the analysis does not have")
            Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("POST",close,"{""option"":""x""}",.e),400,"option must be a number")
            Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("POST",close,"{""note"":""Moved"",""option"":1}",.e),200,"the choice closes the issue")
            Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Scalar("SELECT status FROM SC_Data.Issue WHERE uid=?",uid),"closed","closed in SCO")
            Do $$$AssertTrue(##class(CrunchCo.Tests.Brief).Scalar("SELECT resolutionNote FROM SC_Data.Issue WHERE uid=?",uid)["Moved (by _SYSTEM","note and user kept")
            Set sco = {}.%FromJSON(##class(CrunchCo.Setup.Loader).Call("GET","scdata/v1/issues/"_uid))
            Do $$$AssertEquals(sco.latestAnalysis.actionTaken,"1","SCO recorded the chosen option")
            Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("POST",close,"{""option"":1}",.e),409,"already closed")
            Do ##class(CrunchCo.Setup.Loader).Call("DELETE","scdata/v1/issues/"_uid)
        }
    }
    // SCO finds the process of a choice by its message session: two open tasks in one session would both be closed by one choice
    Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Scalar("SELECT COUNT(*)-COUNT(DISTINCT TaskStatus_SessionId) FROM EnsLib_Workflow.TaskResponse WHERE TaskStatus_IsComplete=0 AND TaskStatus_RoleName='CrunchCo.Issue.Decision'"),0,"every open choice has its own session")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Http("GET","issues/NO-SUCH-ISSUE/analysis","",.e),404,"unknown issue: 404")
}

}
