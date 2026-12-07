/// One hourly/instant humidity point. source "sensor": indoor zone reading (location = zone uid, posted via REST);
/// source "weather": Open-Meteo point for a warehouse (location = warehouse uid), forecast=1 when ts is after the business time.
Class CrunchCo.Data.HumidityReading Extends %Persistent
{

/// Location uid (SC.Data.Location)
Property location As %String(MAXLEN = 256) [ Required ];

Property sensorId As %String(MAXLEN = 128);

Property ts As %TimeStamp [ Required ];

Property relativeHumidity As %Numeric(MAXVAL = 100, MINVAL = 0, SCALE = 1);

Property temperature As %Numeric(SCALE = 1);

Property source As %String(VALUELIST = ",sensor,weather") [ InitialExpression = "sensor" ];

Property forecast As %Boolean [ InitialExpression = 0 ];

Index LocTs On (location, ts);

Index SrcLoc On (source, location);

}
