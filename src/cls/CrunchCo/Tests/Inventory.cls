Class CrunchCo.Tests.Inventory Extends %UnitTest.TestCase
{

/// GET over HTTP; returns status code, body parsed in .json
ClassMethod Get(qs As %String, Output json) As %Integer
{
    Set r = ##class(%Net.HttpRequest).%New()
    Set r.Server = "localhost", r.Port = 52773, r.Username = "_SYSTEM", r.Password = "SYS"
    $$$ThrowOnError(r.Get("/api/crunchco/v1/inventory/"_qs))
    Set txt = r.HttpResponse.Data.Read(10000000)
    Set json = $select(txt="":"",1:##class(%DynamicAbstractObject).%FromJSON(txt))
    Quit r.HttpResponse.StatusCode
}

Method TestFEFOAndStatus()
{
    Do $$$AssertEquals(..Get("next-expiring?days=30&limit=1000",.a),200,"200")
    Do $$$AssertTrue(a.%Size()>0,"rows")
    Set it = a.%GetIterator(), prev = "", ok = 1, okS = 1
    While it.%GetNext(,.r) {
        Set key = r.expirationDate_"|"_r.lotNumber
        If prev'="",key']prev { Set ok = 0 }
        Set prev = key
        Set d = r.daysToExpiry
        Set exp = $select(d<0:"expired",d<=7:"critical",1:"warning")
        If (r.status'=exp)||(r.quantity'>0)||(d>30) { Set okS = 0 }
    }
    Do $$$AssertTrue(ok,"FEFO order")
    Do $$$AssertTrue(okS,"status buckets, qty>0, days<=30")
    Do $$$AssertTrue(a.%Get(0).status="expired","first is expired")
    // days are counted from the business date, not from the real clock
    Set asof = ##class(CrunchCo.Config).AsOf(), r = a.%Get(0)
    Set secs = $system.SQL.Functions.DATEDIFF("second",asof,$translate($piece(r.expirationDate,"Z")_"","T"," "))
    Do $$$AssertEquals(r.daysToExpiry,$select(secs<0:-((-secs+86399)\86400),1:secs\86400),"daysToExpiry relative to AsOf")
    If ##class(CrunchCo.Config).Dataset()="official" { Do $$$AssertEquals(r.daysToExpiry,-21,"official: first lot expired 21 days before Dec 11") }
}

Method TestDaysFilterAndZeroQty()
{
    Do ..Get("next-expiring?days=0&limit=1000",.a0)
    Do ..Get("next-expiring?days=30&limit=1000",.a30)
    Do $$$AssertTrue(a0.%Size()<a30.%Size(),"days=0 narrower than days=30")
    Set it = a0.%GetIterator()
    While it.%GetNext(,.r) { If r.daysToExpiry>0 { Set bad = 1 } }
    Do $$$AssertTrue(+$get(bad)=0,"days=0 has nothing in the future")
    // quantity 0 lots must be absent
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE quantity>0 AND expirationDate<DATEADD('day',31,?)",##class(CrunchCo.Config).AsOf())
    Do rs.%Next()
    Do $$$AssertEquals(a30.%Size(),rs.%GetData(1),"count matches quantity>0 rows only")
}

Method TestLimitAndFilters()
{
    Do ..Get("next-expiring?days=3650&limit=3",.a)
    Do $$$AssertEquals(a.%Size(),3,"limit")
    Set loc = a.%Get(0).locationId
    Do ..Get("next-expiring?days=3650&limit=1000&location="_loc,.b)
    Set it = b.%GetIterator(), ok = (b.%Size()>0)
    While it.%GetNext(,.r) { If r.locationId'=loc { Set ok = 0 } }
    Do $$$AssertTrue(ok,"location filter")
    Do ..Get("next-expiring?product=nope%27%20OR%201%3D1",.c)
    Do $$$AssertEquals(c.%Size(),0,"injection attempt matches nothing")
}

Method TestValidation()
{
    For q = "days=-1","limit=0","days=abc","limit=1001","days=3651" {
        Do $$$AssertEquals(..Get("next-expiring?"_q,.j),400,q_" -> 400")
        Do $$$AssertTrue(j.%IsDefined("error"),q_" error body")
    }
}

Method TestSummary()
{
    Do ..Get("expiry-summary",.s)
    Do ..Get("next-expiring?days=30&limit=1000",.a)
    Set it = a.%GetIterator()
    While it.%GetNext(,.r) { Set n(r.status) = $get(n(r.status))+1 }
    Do $$$AssertEquals(s.expired,+$get(n("expired")),"expired")
    Do $$$AssertEquals(s.critical,+$get(n("critical")),"critical")
    Do $$$AssertEquals(s.warning,+$get(n("warning")),"warning")
    Set it = s.byLocation.%GetIterator(), t = 0
    While it.%GetNext(,.l) { Set t = t+l.expired+l.critical+l.warning }
    Do $$$AssertEquals(t,a.%Size(),"byLocation totals")
}

Method TestExpiryAlertNoDuplicates()
{
    Do ..Get("next-expiring?days=7&limit=1000",.a)
    Set expected = a.%Size()
    Do $$$AssertTrue(expected>0,"there are critical/expired lots")
    Set c1 = ##class(CrunchCo.Inventory.ExpiryAlert).Run()
    Set c2 = ##class(CrunchCo.Inventory.ExpiryAlert).Run()
    Do $$$AssertEquals(c2,0,"second run creates nothing")
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) FROM SC_Data.Issue WHERE uid LIKE 'CC-EXP-%' AND status IN ('open','workflow')")
    Do rs.%Next()
    Do $$$AssertEquals(rs.%GetData(1),expected,"one open issue per lot")
}

/// A lot that expires while its issue is open gets the options; an issue Sam closed stays closed and does not stop the job.
Method TestExpiryAlertExistingIssue()
{
    Do ##class(CrunchCo.Inventory.ExpiryAlert).Run()
    Do ..Get("next-expiring?days=7&limit=1000",.a)
    Set lot = "", it = a.%GetIterator()
    While it.%GetNext(,.x) { If x.status = "expired" { Set lot = x.inventoryId Quit } }
    If lot = "" { Do $$$AssertSkipped("no expired lot in this dataset") Quit }
    Set uid = "CC-EXP-"_lot
    Set was = ##class(CrunchCo.Tests.Brief).Scalar("SELECT status FROM SC_Data.Issue WHERE uid=?",uid)
    // SQL on our own issue: the state before the lot expired
    Do ##class(%SQL.Statement).%ExecDirect(,"UPDATE SC_Data.Issue SET processName=NULL, severity=3, status='open' WHERE uid=?",uid)
    Do $$$AssertEquals(##class(CrunchCo.Inventory.ExpiryAlert).Run(),0,"nothing new")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Scalar("SELECT processName||'/'||severity FROM SC_Data.Issue WHERE uid=?",uid),"CrunchCo.Issue.Advisor/4","expired: advisor and severity set")
    Do ##class(%SQL.Statement).%ExecDirect(,"UPDATE SC_Data.Issue SET status='closed' WHERE uid=?",uid)
    Do $$$AssertEquals(##class(CrunchCo.Inventory.ExpiryAlert).Run(),0,"closed issue: the job goes on, nothing new")
    Do $$$AssertEquals(##class(CrunchCo.Tests.Brief).Scalar("SELECT status FROM SC_Data.Issue WHERE uid=?",uid),"closed","it stays closed")
    Do ##class(%SQL.Statement).%ExecDirect(,"UPDATE SC_Data.Issue SET status=? WHERE uid=?",was,uid)
}

/// Last run already created the issues; the test leaves them in place.
Method OnAfterAllTests() As %Status
{
    Do ##class(CrunchCo.Inventory.ExpiryAlert).Run()
    Quit $$$OK
}

}
