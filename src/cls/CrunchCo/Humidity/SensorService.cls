/// Production item without adapter: POST /humidity/readings hands the validated readings to the Process and waits for its answer.
Class CrunchCo.Humidity.SensorService Extends Ens.BusinessService
{

Method OnProcessInput(pInput As Ens.StringRequest, Output pOutput As Ens.StringResponse) As %Status
{
    Quit ..SendRequestSync("CrunchCo.Humidity.Process",pInput,.pOutput)
}

/// Through the production when it runs, else the same steps inline (HumidityService.Apply). Returns JSON text.
ClassMethod Submit(msg As %String) As %String
{
    If ##class(Ens.Director).IsProductionRunning(),$$$ISOK(##class(Ens.Director).CreateBusinessService("CrunchCo.Humidity.SensorService",.svc)) {
        $$$ThrowOnError(svc.ProcessInput(##class(Ens.StringRequest).%New(msg),.out))
        Quit out.StringValue
    }
    Quit ##class(CrunchCo.Alert.HumidityService).Apply(msg)
}

}
