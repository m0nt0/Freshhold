/// Function set for CrunchCo.SAM.SupplyRule (a rule expression cannot call a class directly).
Class CrunchCo.SAM.Functions Extends Ens.Rule.FunctionSet
{

/// "A" when option A has fewer days, or the same days and less cost; "B" the other way round; else "equal". The options carry the impact rule names as keys.
ClassMethod SupplyBetter(a As %DynamicObject, b As %DynamicObject) As %String
{
    If a.TimeDays '= b.TimeDays Quit $select(a.TimeDays < b.TimeDays:"A", 1:"B")
    If a.CostAmount '= b.CostAmount Quit $select(a.CostAmount < b.CostAmount:"A", 1:"B")
    Quit "equal"
}

}
