/// Daily reset for a public demo: reloads the dataset, so issues closed by visitors reopen.
/// Opt-in: do ##class(CrunchCo.Setup.ResetTask).Install() in namespace SC. Remove(): unschedule.
Class CrunchCo.Setup.ResetTask Extends %SYS.Task.Definition
{

Parameter TaskName = "Freshhold daily demo reset";

Method OnTask() As %Status
{
    Quit ##class(CrunchCo.Setup.Loader).Run(1)
}

/// Idempotent: schedules the reset every day at the given hour (system time, default 03:00).
ClassMethod Install(hour As %Integer = 3) As %Status
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT ID FROM %SYS.Task WHERE TaskClass=?",..%ClassName(1))
    If rs.%Next() Quit $$$OK
    Set t = ##class(%SYS.Task).%New()
    Set t.Name = ..#TaskName, t.TaskClass = ..%ClassName(1), t.NameSpace = $Namespace
    Set t.TimePeriod = 0, t.TimePeriodEvery = 1, t.DailyFrequency = 0, t.DailyStartTime = hour*3600
    Set t.Description = "Reload the Freshhold dataset (closed issues reopen)"
    Quit t.%Save()
}

ClassMethod Remove() As %Status
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(,"SELECT ID FROM %SYS.Task WHERE TaskClass=?",..%ClassName(1))
    While rs.%Next() { Set sc = ##class(%SYS.Task).%DeleteId(rs.ID) If $$$ISERR(sc) Quit }
    Quit $$$OK
}

}
