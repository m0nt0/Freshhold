/// Production item: applies the humidity rule to one location (HumidityService.Evaluate), which raises, refreshes or closes the SCO Issue
/// through the SCO Data API. Request: Ens.StringRequest with the location uid. Response: the evaluation result as JSON.
Class CrunchCo.Humidity.IssueOperation Extends Ens.BusinessOperation
{

Method OnMessage(pRequest As %Library.Persistent, Output pResponse As %Library.Persistent) As %Status
{
    Set pResponse = ##class(Ens.StringResponse).%New(##class(CrunchCo.Alert.HumidityService).Evaluate(pRequest.StringValue))
    Quit $$$OK
}

}
