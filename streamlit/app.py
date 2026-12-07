"""Freshhold BI (Streamlit): any saved IRIS BI dashboard, rendered generically (widget -> pivot -> live result)."""
import os

import streamlit as st

from iris_bi import IrisBI

E = os.environ.get
bi = IrisBI(E("IRIS_HOST", "localhost"), E("IRIS_PORT", "52773"), E("IRIS_NAMESPACE", "SC"), E("IRIS_USER", "_SYSTEM"), E("IRIS_PASSWORD", "SYS"))

# what Sam does with each Freshhold pivot; other dashboards simply show no caption
CAPTIONS = {
    "Supplier on-time": "Call the suppliers at the bottom of the chart before Monday's receiving.",
    "Fill rate": "Delivered vs still in transit: a low delivered share with little in transit means a short shipment to chase.",
    "Expiry buckets": "Units that need to move first (FEFO): put the left-most buckets on promotion or pick them first.",
    "Late sales orders": "Customers to call first: the stores whose orders are already past their ship date.",
    "Revenue by basket": "Baskets that pay the bills: keep their ingredients in stock before the rest.",
    "Humidity by hour": "Peaks near 85% mean moving humidity-sensitive stock before the spell.",
    "Open issues by type": "What the team still has to close, by kind.",
}

st.set_page_config(page_title="Freshhold BI", layout="wide")
c1, c2 = st.columns([1, 6], vertical_alignment="center")
c1.image("logo.png", width=120)
c2.title("Freshhold BI (Streamlit)")
st.caption("The IRIS BI dashboards of the warehouse, read live over the IRIS BI REST API (Community idea DPI-I-710). Every widget runs its saved pivot when the page loads.")

try:
    names = bi.dashboards()
except Exception as e:  # IRIS down or wrong credentials: say so instead of a stack trace
    st.error(f"IRIS BI is not reachable at {bi.base}: {e}")
    st.stop()
default = names.index("Freshhold/Monday Morning") if "Freshhold/Monday Morning" in names else 0
name = st.sidebar.selectbox("Dashboard", names, index=default)
if st.sidebar.button("Refresh"):
    st.rerun()

dash = bi.dashboard(name)
st.header(dash.get("title") or name)
if dash.get("description"):
    st.caption(dash["description"])

widgets = dash["widgets"]
cols = st.columns(2)
for i, w in enumerate(widgets):
    with cols[i % 2].container(border=True):
        st.subheader(w["title"] or w["name"])
        try:
            res = bi.widget(w)
        except Exception as e:
            st.warning(f"{e}")
            continue
        if res is None:
            st.info(f"Widget type '{w['type']}' has no pivot to run.")
            continue
        df, mdx = res
        kind = w.get("subtype", "pivot")
        pivot = os.path.basename(w["dataSource"]).removesuffix(".pivot")
        if df.empty:
            st.info("No data.")
        elif kind in ("barChart", "hbarChart"):
            st.bar_chart(df, horizontal=True)
        elif kind in ("columnChart", "stackedColumnChart"):
            st.bar_chart(df)
        elif kind in ("lineChart", "areaChart"):
            st.line_chart(df)
        elif kind == "pieChart":
            first = df.iloc[:, 0].rename("value").rename_axis("label").reset_index()
            st.vega_lite_chart(first, {"mark": {"type": "arc", "innerRadius": 40}, "encoding": {
                "theta": {"field": "value", "type": "quantitative"},
                "color": {"field": "label", "type": "nominal", "scale": {"range": ["#4B23D9", "#8F7BEA", "#FFB547", "#FF8A8A", "#0F123B"]}}}}, use_container_width=True)
        else:
            st.dataframe(df, use_container_width=True)
        if pivot in CAPTIONS:
            st.caption(CAPTIONS[pivot])
        with st.expander("MDX"):
            st.code(mdx, language="sql")
            st.dataframe(df, use_container_width=True)
