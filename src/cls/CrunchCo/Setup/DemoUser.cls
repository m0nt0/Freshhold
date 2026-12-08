/// Limited demo account for a public deployment: user sam / sam can use the Freshhold page, its API and the BI dashboard,
/// read SCO data and KPIs, close issues through Freshhold; no management portal, no code, no SCO writes.
/// The account is created only when asked: demo=1, or FRESHHOLD_DEMO_USER=1 (set by the Dockerfile), so IPM installs get no account with a known password.
/// FRESHHOLD_ADMIN_PASSWORD (if set) replaces the demo password SYS of _SYSTEM, SuperUser and Admin; the Loader uses it for its SCO calls.
Class CrunchCo.Setup.DemoUser
{

Parameter ROLE = "Freshhold_Demo";

Parameter USER = "sam";

/// Idempotent: (re)creates the role and the user when demo (default: FRESHHOLD_DEMO_USER=1), then applies FRESHHOLD_ADMIN_PASSWORD when set.
ClassMethod Install(demo As %Boolean = "") As %Status
{
    New $Namespace
    If demo = "" Set demo = ($System.Util.GetEnviron("FRESHHOLD_DEMO_USER") = 1)
    Set sc = $$$OK
    If demo Set sc = ..Account()
    If $$$ISERR(sc) Quit sc
    Set $Namespace = "%SYS"
    Set pw = $System.Util.GetEnviron("FRESHHOLD_ADMIN_PASSWORD")
    If pw '= "" {
        Set p("Password") = pw, p("ChangePassword") = 0, p("PasswordNeverExpires") = 1
        For u = "_SYSTEM", "SuperUser", "Admin" { Set sc = ##class(Security.Users).Modify(u, .p) If $$$ISERR(sc) Quit }
    }
    Quit sc
}

/// Role Freshhold_Demo, user sam / sam, read-only SQL on SC_Data and the CrunchCo schemas.
ClassMethod Account() As %Status
{
    New $Namespace
    Set $Namespace = "%SYS"
    Set res = "%DB_SC:RW,%DB_IRISTEMP:RW,%DB_IRISLOCALDATA:R,%DeepSee_Portal:U,%Ens_Portal:U"
    // no SCO API role: SCO's analytics role can also delete KPI definitions; the page reads SCO through /api/crunchco/v1/sco/
    Set granted = ""
    If ##class(Security.Roles).Exists(..#ROLE) {
        Set p("Resources") = res, p("GrantedRoles") = granted
        Set sc = ##class(Security.Roles).Modify(..#ROLE, .p)
    } Else {
        Set sc = ##class(Security.Roles).Create(..#ROLE, "Freshhold public demo user", res, granted)
    }
    If $$$ISERR(sc) Quit sc
    Kill p
    Set p("Roles") = ..#ROLE, p("Password") = "sam", p("ChangePassword") = 0, p("PasswordNeverExpires") = 1
    Set p("FullName") = "Sam (demo)", p("Enabled") = 1
    Set sc = $Select(##class(Security.Users).Exists(..#USER):##class(Security.Users).Modify(..#USER, .p), 1:##class(Security.Users).Create(..#USER, ..#ROLE, "sam", "Sam (demo)"))
    If $$$ISERR(sc) Quit sc
    // read-only SQL on SCO data and ours (cube fact tables included); writes go through the Loader's SCO calls
    Set $Namespace = "SC"
    Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT DISTINCT TABLE_SCHEMA FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_SCHEMA='SC_Data' OR TABLE_SCHEMA %STARTSWITH 'CrunchCo'")
    While rs.%Next() {
        Set g = ##class(%SQL.Statement).%ExecDirect(, "GRANT SELECT ON SCHEMA "_rs.%GetData(1)_" TO "_..#ROLE)
        If g.%SQLCODE < 0 Quit
    }
    If $IsObject($Get(g)), g.%SQLCODE < 0 Quit $$$ERROR($$$SQLError, g.%SQLCODE, g.%Message)
    Quit $$$OK
}

}
