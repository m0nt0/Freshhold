/// Recommendation of the supply template: fewer days, then less cost (CrunchCo.SAM.Functions.SupplyBetter).
Class CrunchCo.SAM.SupplyRule Extends Ens.Rule.Definition
{

Parameter RULECONTEXT = "SC.Core.BP.Message.ComparatorContext";

XData RuleDefinition [ XMLNamespace = "http://www.intersystems.com/rule" ]
{
<ruleDefinition alias="" context="SC.Core.BP.Message.ComparatorContext" production="">
<ruleSet name="" effectiveBegin="" effectiveEnd="">
<rule name="fewerDaysThenCost" disabled="false">
<when condition="1">
<return>SupplyBetter(optionA,optionB)</return>
</when>
</rule>
</ruleSet>
</ruleDefinition>
}

}
