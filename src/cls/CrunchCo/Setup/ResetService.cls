/// Production item, every 5 s: starts a reload a visitor asked for and follows the options phase (see CrunchCo.Setup.ResetState).
Class CrunchCo.Setup.ResetService Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    Do ##class(CrunchCo.Setup.ResetState).Tick()
    Quit $$$OK
}

}
