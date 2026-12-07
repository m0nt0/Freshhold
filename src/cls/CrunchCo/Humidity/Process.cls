/// Production item: saves the readings of a message (HumidityService.Save), then asks the IssueOperation to evaluate every touched
/// location. Answers {"saved":n,"alerts":[..],"mode":".."}.
Class CrunchCo.Humidity.Process Extends Ens.BusinessProcess
{

Method OnRequest(pRequest As Ens.StringRequest, Output pResponse As Ens.StringResponse) As %Status
{
    Set res = ##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Alert.HumidityService).Save(pRequest.StringValue))
    Set res.alerts = [], res.mode = ##class(%DynamicAbstractObject).%FromJSON(pRequest.StringValue).mode, sc = $$$OK
    Set it = res.locations.%GetIterator()
    While it.%GetNext(,.loc) {
        Set sc = ..SendRequestSync("CrunchCo.Humidity.IssueOperation",##class(Ens.StringRequest).%New(loc),.resp)
        Quit:$$$ISERR(sc)
        Set a = ##class(%DynamicAbstractObject).%FromJSON(resp.StringValue)
        Do:a.action'="none" res.alerts.%Push(a)
    }
    Do res.%Remove("locations")
    Set pResponse = ##class(Ens.StringResponse).%New(res.%ToJSON())
    Quit sc
}

}
