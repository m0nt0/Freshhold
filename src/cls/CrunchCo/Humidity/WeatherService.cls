/// Production item: polls Open-Meteo (see CrunchCo.Humidity.Weather) every CallInterval seconds and sends one message per warehouse
/// to the Process. Settings: Source (live = API with automatic fallback to the recorded fixture, recorded = fixture only), BaseUrl.
Class CrunchCo.Humidity.WeatherService Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Parameter SETTINGS = "Source:Basic,BaseUrl:Basic";

Property Source As %String(VALUELIST = ",live,recorded") [ InitialExpression = "live" ];

Property BaseUrl As %String(MAXLEN = 300) [ InitialExpression = "https://api.open-meteo.com/v1/forecast" ];

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    Set out = [], sc = $$$OK
    Set it = ##class(%DynamicAbstractObject).%FromJSON(##class(CrunchCo.Humidity.Weather).Fetch(..Source,..BaseUrl)).%GetIterator()
    While it.%GetNext(,.m) {
        Set sc = ..SendRequestSync("CrunchCo.Humidity.Process",##class(Ens.StringRequest).%New(m),.resp)
        Quit:$$$ISERR(sc)
        Do out.%Push(##class(%DynamicAbstractObject).%FromJSON(resp.StringValue))
    }
    Do ##class(CrunchCo.Humidity.Weather).Rebuild()
    // the hourly poll also restarts the analyses that ended without options to choose from; a failure there must not fail the weather
    Try { Do ##class(CrunchCo.Alert.HumidityService).RetryStalled() } Catch ex { $$$LOGWARNING("retry of stalled analyses: "_ex.DisplayString()) }
    Set pOutput = ##class(Ens.StringResponse).%New(out.%ToJSON())
    Quit sc
}

/// One poll now (POST /humidity/refresh, Loader); throws when the production is not running.
ClassMethod Trigger() As %String
{
    $$$ThrowOnError(##class(Ens.Director).CreateBusinessService("CrunchCo.Humidity.WeatherService",.svc))
    $$$ThrowOnError(svc.ProcessInput("",.out))
    Quit out.StringValue
}

}
