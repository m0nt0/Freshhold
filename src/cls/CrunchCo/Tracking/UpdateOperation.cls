/// Production item: writes a CrunchCo.Tracking.Simulator.Pending message to SCO's tracking objects through the SCO Data API (Simulator.Apply). Request: Ens.StringRequest with the JSON.
/// Answer: Apply's report as JSON. A shipment that fails is reported in the event log and tried again at the next round.
Class CrunchCo.Tracking.UpdateOperation Extends Ens.BusinessOperation
{

Method OnMessage(pRequest As %Library.Persistent, Output pResponse As %Library.Persistent) As %Status
{
    Set res = ##class(CrunchCo.Tracking.Simulator).Apply(pRequest.StringValue)
    Set errors = ##class(%DynamicAbstractObject).%FromJSON(res).errors
    If errors.%Size() Do ##class(Ens.Util.Log).LogWarning($classname(), "OnMessage", errors.%ToJSON())
    Set pResponse = ##class(Ens.StringResponse).%New(res)
    Quit $$$OK
}

}
