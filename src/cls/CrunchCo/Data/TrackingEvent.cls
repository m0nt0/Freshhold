/// Something that happens to a tracked shipment: a delay (the vehicle stands still for hours, the ETA slips by as much) or its arrival at the dock. Seeded from the
/// dataset or saved by POST /shipments/:uid/simulate; CrunchCo.Tracking.Service sends it on and marks it done.
Class CrunchCo.Data.TrackingEvent Extends %Persistent
{

Property shipment As %String(MAXLEN = 128) [ Required ];

Property kind As %String(VALUELIST = ",delay,arrive") [ Required ];

Property hours As %Numeric(SCALE = 1);

Property reason As %String(MAXLEN = 200);

/// when it happens (UTC); an event dated before the tracking began is history only
Property eventTime As %TimeStamp [ Required ];

Property done As %Boolean [ InitialExpression = 0 ];

Index Ship On shipment;

Index Pending On done;

}
