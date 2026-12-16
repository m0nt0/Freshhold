/// The clock of the simulated tracking provider, one row: at realAt the simulated time was simAt and from then on it runs speed times as fast (CrunchCo.Tracking.Simulator.SimTime).
/// No row = real time. UTC timestamps.
Class CrunchCo.Data.TrackingClock Extends %Persistent
{

Property speed As %Integer [ Required ];

Property realAt As %TimeStamp [ Required ];

Property simAt As %TimeStamp [ Required ];

}
