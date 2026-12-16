/// Production item, every 10 s: sends what the simulated provider has to say (CrunchCo.Tracking.Simulator.Pending: a shipment with a new event, or last sent 5 minutes ago, or all of them while the simulated clock runs faster than 1x) to
/// CrunchCo.Tracking.UpdateOperation, as one message with only those shipments. Holds the "track" lock while it runs, and does nothing during a data reset (phase "data"), so a reload never meets a write.
Class CrunchCo.Tracking.Service Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    If '##class(CrunchCo.Setup.ResetState).Take("track") Quit $$$OK
    Set sc = $$$OK
    Try {
        If ##class(CrunchCo.Setup.ResetState).Phase() = "data" Quit
        Set msg = ##class(CrunchCo.Tracking.Simulator).Pending()
        If msg '= "" Set sc = ..SendRequestSync("CrunchCo.Tracking.UpdateOperation", ##class(Ens.StringRequest).%New(msg), .resp)
    } Catch ex { Set sc = ex.AsStatus() }
    Do ##class(CrunchCo.Setup.ResetState).Release("track")
    Quit sc
}

}
