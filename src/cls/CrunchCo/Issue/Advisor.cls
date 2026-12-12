/// SCO Issue Analysis process for Freshhold issues (set as the issue's processName, or as the KPI's analysisService). SCO's master task starts it;
/// it asks CrunchCo.Issue.Options for the options and writes them as action scenarios through SCO's own IssueContext methods
/// (createNewScenario / addScenarioToAnalysis / saveWorkflowAnalysisToIssue). Then it opens a workflow task and waits: the issue stays in status
/// "workflow" until Sam picks an option on the page (scbi completeissueworkflow) or closes it without one. Nothing here touches SCO's tables directly.
Class CrunchCo.Issue.Advisor Extends Ens.BusinessProcessBPL [ ClassType = persistent, ProcedureBlock ]
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' height='2000' width='2000' contextsuperclass='SC.Core.BP.IssueContext'>
<context><property name='actions' type='%String' instantiate='0' /><property name='choice' type='%String' instantiate='0' /></context>
<sequence>
<assign name='load issue' property='context.issueId' value='request.issueId' action='set'/>
<code name='write options'><![CDATA[
  // SCO's scenario analysis of shipment and low-stock issues: start the runs, wait up to 60 s for this issue's run (the others run meanwhile); later, our own numbers
  try { do ##class(CrunchCo.SAM.Sim).Await(request.issueId, 60) } catch {}
  set o = {}.%FromJSON(##class(CrunchCo.Issue.Options).Build(request.issueId))
  // fill the run SCO started (the issue's latest analysis), so SCO's issue API shows the options; the context does the saving
  set a = context.issue.getLatestAnalysis()
  if $isobject(a), a.%Id() = request.issueAnalysisId { set context.analysis = a } else { set a = context.analysis }
  set a.processName = request.targetProcess
  // the save copies the severity back to the issue: left empty, it would clear the one the issue has
  set a.severity = context.issue.severity
  set a.rootCauseAnalysis = o.cause, a.impactAnalysis = o.impact, a.recommendation = o.recommendation, a.urgency = o.urgency
  set it = o.options.%GetIterator()
  while it.%GetNext(,.x) {
    $$$ThrowOnError(context.createNewScenario())
    set s = context.newScenario
    set s.optionNumber = x.number, s.optionName = x.name, s.description = x.description, s.costImpact = x.costImpact
    set s.timeImpact = x.timeImpact, s.feasibility = x.feasibility, s.recommended = x.recommended
    $$$ThrowOnError(context.addScenarioToAnalysis())
    set context.actions = context.actions_$select(context.actions="":"", 1:",")_x.number
  }
  // a lot or shipment that is gone has no options: nothing to choose
  if context.actions = "" { set a.status = "completed" $$$ThrowOnError(context.saveAnalysisToIssue()) } else { $$$ThrowOnError(context.saveWorkflowAnalysisToIssue()) }
]]></code>
<if name='any option' condition='context.actions&apos;=""'>
<true>
<call name='Ask Sam' target='CrunchCo.Issue.Decision' async='1'>
<request type='EnsLib.Workflow.TaskRequest'>
<assign property='callrequest.%Actions' value='context.actions' action='set'/>
<assign property='callrequest.%Subject' value='"Choose an option for issue "_request.issueId' action='set'/>
</request>
<response type='EnsLib.Workflow.TaskResponse'>
<assign property='context.choice' value='callresponse.%Action' action='set'/>
</response>
</call>
<sync name='wait for the choice' calls='Ask Sam' type='all'/>
<code name='confirm'><![CDATA[
  // do not open the issue here: SCO then refuses the confirmation and the issue stays in "workflow action triggered"
  if context.choice > 0 { $$$ThrowOnError(##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, 1)) }
]]></code>
</true>
</if>
</sequence>
</process>
}

}
