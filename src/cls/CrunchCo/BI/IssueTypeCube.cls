/// Open issues by kind (late supplier shipment, inbound at risk, expiry, humidity): SCO's own IssueCube has no such grouping and its build is slow.
/// An issue waiting for Sam's choice (status workflow) counts as open.
Class CrunchCo.BI.IssueTypeCube Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.Issue ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="IssueTypeCube" displayName="Issues by type" sourceClass="SC.Data.Issue" countMeasureName="%COUNT">
  <dimension name="kind" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(CrunchCo.BI.IssueTypeCube).Kind(%source.uid,%source.triggerObjectId)"/>
    </hierarchy>
  </dimension>
  <dimension name="status" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="$case(%source.status,&quot;workflow&quot;:&quot;open&quot;,:%source.status)" nullReplacement="Unknown"/>
    </hierarchy>
  </dimension>
</cube>
}

ClassMethod Kind(uid As %String, trigger As %String) As %String [ Language = python ]
{
    uid, t = uid or "", (trigger or "").upper()
    if uid.startswith("CC-HUM"): return "Humidity"
    if uid.startswith("CC-EXP"): return "Expiry"
    return "Late supplier shipment" if "LATE" in t else "Inbound at risk" if "RISK" in t else "Other"
}

}
