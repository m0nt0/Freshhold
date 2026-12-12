/// %SYS.Task wrapper (kept apart from ExpiryAlert: a Run method inside a %SYS.Task.Definition subclass fails to compile).
Class CrunchCo.Inventory.ExpiryTask Extends %SYS.Task.Definition
{

Parameter TaskName = "CrunchCo expiry alert";

Method OnTask() As %Status
{
    Try { Do ##class(CrunchCo.Inventory.ExpiryAlert).Run(), ##class(CrunchCo.Inventory.LowStockAlert).Run(), ##class(CrunchCo.SAM.Sim).Sweep() } Catch e { Return e.AsStatus() }
    Quit $$$OK
}

}
