/// GET /lots/next: the in-stock lot that expires next and is not too close to expiry. Works on both datasets (dates are derived from the data).
Class CrunchCo.Tests.Lots Extends %UnitTest.TestCase
{

/// GET over HTTP; returns the status code, body parsed in .json
ClassMethod Get(qs As %String, Output json) As %Integer
{
    Set r = ##class(%Net.HttpRequest).%New()
    Set r.Server = "localhost", r.Port = 52773, r.Username = "_SYSTEM", r.Password = "SYS"
    $$$ThrowOnError(r.Get("/api/crunchco/v1/lots/next?"_qs))
    Set json = ##class(%DynamicAbstractObject).%FromJSON(r.HttpResponse.Data.Read(10000000))
    Quit r.HttpResponse.StatusCode
}

/// uid of a product with at least 3 lots in stock that have an expiration date, and the day of its earliest lot (Output day, $horolog days)
ClassMethod Product(Output day As %Integer) As %String
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT TOP 1 productId, MIN(expirationDate) FROM SC_Data.ProductInventory WHERE quantity>0 AND expirationDate IS NOT NULL GROUP BY productId HAVING COUNT(*)>=3 ORDER BY COUNT(*) DESC, productId")
    Do rs.%Next()
    Set day = $zdateh($piece(rs.%GetData(2)," "),3)
    Quit rs.%GetData(1)
}

Method TestBoundaryDay21()
{
    Set p = ..Product(.d0)
    // the second lot (by expiration) of the product is the boundary lot: asOf is set so that it expires exactly 21 days out
    Do ..Get("item="_p_"&asOf="_$zdate(d0,3)_"&minDays=0",.a)
    Set ex = $piece(a.lot.expirationDate,"T"), dx = $zdateh(ex,3)
    Set asof = $zdate(dx-21,3)
    Do $$$AssertEquals(..Get("item="_p_"&asOf="_asof,.b),200,"200")
    Do $$$AssertEquals(b.cutoff,ex,"cutoff = asOf + 21 days")
    Do $$$AssertEquals(b.minDays,21,"default minDays")
    Do $$$AssertTrue(b.lot'="","a lot is returned")
    Do $$$AssertTrue(b.lot.daysLeft>=21,"every returned lot has at least 21 days left")
    // a lot expiring exactly on day 21 still ships; one day later asOf it no longer does
    Do ..Get("item="_p_"&asOf="_asof_"&minDays=21",.b)
    Set it = b.skipped.%GetIterator(), found = 0
    While it.%GetNext(,.s) { If s.inventoryId=a.lot.inventoryId { Set found = 1 } }
    Do $$$AssertTrue('found,"lot at exactly 21 days is not skipped")
    Do ..Get("item="_p_"&asOf="_$zdate(dx-20,3)_"&minDays=21",.c)
    Set it = c.skipped.%GetIterator(), why = ""
    While it.%GetNext(,.s) { If s.inventoryId=a.lot.inventoryId { Set why = s.reason } }
    Do $$$AssertEquals(why,"expires within 21 days","lot at 20 days is skipped")
}

Method TestExpiredSkipped()
{
    Set p = ..Product(.d0)
    // asOf the day after the earliest lot: that lot is expired and must not come back
    Do $$$AssertEquals(..Get("item="_p_"&asOf="_$zdate(d0+1,3)_"&minDays=0",.a),200,"200")
    Set it = a.skipped.%GetIterator(), why = ""
    While it.%GetNext(,.s) { If s.daysLeft<0 { Set why = s.reason } }
    Do $$$AssertEquals(why,"expired","expired lot skipped with reason")
    Do $$$AssertTrue(a.lot.daysLeft>=0,"returned lot is not expired")
    // earliest eligible wins: the next lot is no earlier than any skipped one
    Do $$$AssertTrue(a.lot.expirationDate]a.skipped.%Get(0).expirationDate,"FEFO: returned lot expires after the skipped ones")
}

Method TestByNameAndWarehouse()
{
    Set p = ..Product()
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT name FROM SC_Data.Product WHERE uid=?",p)
    Do rs.%Next()
    Set name = $zconvert(rs.%GetData(1),"O","URL")
    Do ..Get("item="_p_"&minDays=0",.a)
    Do ..Get("item="_name_"&minDays=0",.b)
    Do $$$AssertEquals(b.item,p,"resolved by exact name")
    Do $$$AssertEquals(b.lot.inventoryId,a.lot.inventoryId,"same lot by id and by name")
    If a.lot.warehouseId'="" {
        Do $$$AssertEquals(..Get("item="_p_"&minDays=0&warehouse="_a.lot.warehouseId,.c),200,"warehouse filter")
        Do $$$AssertEquals(c.warehouse,a.lot.warehouseId,"warehouse echoed")
    }
}

Method TestBadInput()
{
    Do $$$AssertEquals(..Get("item=NO-SUCH-ITEM",.a),404,"unknown item 404")
    Do $$$AssertTrue(a.error'="","error body")
    Do $$$AssertEquals(..Get("",.a),400,"item required")
    Set p = ..Product()
    Do $$$AssertEquals(..Get("item="_p_"&warehouse=NOPE",.a),404,"unknown warehouse 404")
    For q = "minDays=-1","minDays=366","minDays=x","asOf=2026-02-30","asOf=yesterday","quantity=0","quantity=abc" {
        Do $$$AssertEquals(..Get("item="_p_"&"_q,.a),400,q_" gives 400")
        Do $$$AssertTrue(a.error'="",q_" error body")
    }
}

Method TestPickPlan()
{
    Set p = ..Product()
    Do ..Get("item="_p_"&minDays=0",.a)
    Set total = ..EligibleQty(p,a.asOf)
    Do $$$AssertTrue(total>0,"eligible stock")
    // one unit: a single lot (the one returned) and no shortfall
    Do ..Get("item="_p_"&minDays=0&quantity=1",.b)
    Do $$$AssertEquals(b.pickPlan.lots.%Size(),1,"one lot for one unit")
    Do $$$AssertEquals(b.pickPlan.lots.%Get(0).inventoryId,a.lot.inventoryId,"first pick is the next-expiring lot")
    Do $$$AssertEquals(b.pickPlan.shortfall,0,"no shortfall")
    // more than there is: every eligible lot is picked, the rest is the shortfall
    Do ..Get("item="_p_"&minDays=0&quantity="_(total+5),.c)
    Do $$$AssertEquals(c.pickPlan.shortfall,5,"shortfall")
    Set it = c.pickPlan.lots.%GetIterator(), sum = 0
    While it.%GetNext(,.l) { Set sum = sum+l.quantity }
    Do $$$AssertEquals(sum,total,"picks add up to the eligible stock")
    Do $$$AssertTrue('a.%IsDefined("pickPlan"),"no pickPlan without quantity")
}

ClassMethod EligibleQty(p As %String, asof As %String) As %Numeric
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT SUM(quantity) FROM SC_Data.ProductInventory WHERE productId=? AND quantity>0 AND expirationDate IS NOT NULL AND expirationDate>=?",p,asof)
    Do rs.%Next()
    Quit rs.%GetData(1)
}

/// Official snapshot (asOf 2026-12-11): the known cases.
Method TestOfficialItems()
{
    If ##class(CrunchCo.Config).Dataset()'="official" { Do $$$AssertSkipped("official dataset only") Quit }
    Do $$$AssertEquals(..Get("item=PART003",.a),200,"PART003")
    Do $$$AssertEquals(a.lot.inventoryId,"111f92ef-a269-4ef6-8e60-475015b0d418","PART003 next lot")
    Do $$$AssertEquals($piece(a.lot.expirationDate,"T"),"2027-01-11","PART003 expires 2027-01-11")
    Do $$$AssertEquals(a.skipped.%Size(),5,"PART003 skips 5 lots")
    Do $$$AssertEquals(a.cutoff,"2027-01-01","cutoff")
    Do ..Get("item=PART004",.b)
    Do $$$AssertEquals($piece(b.lot.expirationDate,"T"),"2027-01-01","PART004 boundary lot ships on day 21")
    Do $$$AssertEquals(b.lot.daysLeft,21,"PART004 daysLeft 21")
}

}
