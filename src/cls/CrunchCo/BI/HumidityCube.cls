/// Cube on the humidity readings: warehouse, location, hour and source; PeakRH / AvgRH. `window` flags the readings of the
/// next 72 h from the business time (Config.AsOf) as of the cube build, which Weather.Ingest repeats after every ingest.
Class CrunchCo.BI.HumidityCube Extends %DeepSee.CubeDefinition [ DependsOn = CrunchCo.Data.HumidityReading ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="HumidityCube" displayName="Humidity" sourceClass="CrunchCo.Data.HumidityReading" countMeasureName="%COUNT">
  <dimension name="warehouse" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.Humidity.Weather).WarehouseName(%source.location)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
  <dimension name="location" hasAll="false">
    <hierarchy name="H1">
      <level name="uid" sourceExpression="%source.location"/>
    </hierarchy>
  </dimension>
  <dimension name="hour" hasAll="false">
    <hierarchy name="H1">
      <level name="hour" sourceExpression="$extract(%source.ts,1,13)"/>
    </hierarchy>
  </dimension>
  <dimension name="source" hasAll="false">
    <hierarchy name="H1">
      <level name="source" sourceExpression="%source.source"/>
    </hierarchy>
  </dimension>
  <dimension name="window" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(CrunchCo.Humidity.Weather).WindowFlag(%source.ts)"/>
    </hierarchy>
  </dimension>
  <measure name="PeakRH" displayName="Peak RH" sourceProperty="relativeHumidity" aggregate="MAX" type="number" scale="1"/>
  <measure name="AvgRH" displayName="Average RH" sourceProperty="relativeHumidity" aggregate="AVG" type="number" scale="1"/>
</cube>
}

}
