/// A supplier shipment the simulated tracking provider follows: where it was and what its ETA was when tracking began (t0), the base the simulator moves it from, and what was sent
/// to SCO last. Our own state, never SCO's. UTC timestamps, "lat,lon" strings as in SupplyShipment.latestCoordinate.
Class CrunchCo.Data.TrackedShipment Extends %Persistent
{

/// SupplyShipment uid
Property shipment As %String(MAXLEN = 128) [ Required ];

Property basePos As %String(MAXLEN = 64);

/// ETA in the data at t0; empty = the simulator derives it from the distance
Property baseEta As %TimeStamp;

Property t0 As %TimeStamp [ Required ];

Property departed As %TimeStamp;

/// promised date (committed, else requested)
Property due As %TimeStamp;

Property dest As %String(MAXLEN = 64);

Property mode As %String(MAXLEN = 32);

/// what the last round wrote to SCO (JSON), so an unchanged shipment costs no call
Property sent As %String(MAXLEN = "");

Property lastSent As %TimeStamp;

/// 1 when the shipment was at risk (ETA after its promised date, or past it) at the last round
Property atRisk As %Boolean;

Property riskChanged As %TimeStamp;

Index Ship On shipment [ Unique ];

}
