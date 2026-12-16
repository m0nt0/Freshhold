/// Call action of the scenario template: resolving a scenario places no order; it only reports success to SCO. The purchase order of a "Reorder from" choice is created by Brief.CloseIssue, not by the scenario.
Class CrunchCo.SAM.NoAction Extends Ens.BusinessProcess
{

Method OnRequest(request As SC.Core.BP.Message.CallActionRequest, Output response As Ens.Response) As %Status
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Core_Analytics_SAM_Data.ScenarioAnalysis WHERE contextId = ?", request.contextId)
    If 'rs.%Next() Quit $$$OK
    Quit ##class(SC.Core.Analytics.SAM.API.ScenarioAnalysisApiImpl).CallActionStatus(rs.%GetData(1), $$$OK, "no order placed by the scenario")
}

}
