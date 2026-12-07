"""Live smoke test against a running IRIS (env IRIS_HOST/PORT/NAMESPACE/USER/PASSWORD, defaults: the demo container)."""
import os

from iris_bi import IrisBI

E = os.environ.get
bi = IrisBI(E("IRIS_HOST", "localhost"), E("IRIS_PORT", "52773"), E("IRIS_NAMESPACE", "SC"), E("IRIS_USER", "_SYSTEM"), E("IRIS_PASSWORD", "SYS"))
assert "Freshhold/Monday Morning" in bi.dashboards()
ws = bi.dashboard("Freshhold/Monday Morning")["widgets"]
assert len(ws) == 7
for w in ws:
    df, mdx = bi.widget(w)
    assert not df.empty and mdx, w["title"]
    print(f"ok  {w['title']}: {df.shape}")
late = bi.pivot("Freshhold/Late sales orders")
print("late store orders:", late.iloc[:, 0].sum())
print(bi.mdx("SELECT {[Measures].[FillRate],[Measures].[InTransitRate]} ON 0, NON EMPTY [supplier].[H1].[name].Members ON 1 FROM [FillRateCube] %FILTER [inScope].[H1].[flag].&[Yes]").round(2))
