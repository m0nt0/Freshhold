"""Writes tableau/Freshhold-Monday-Morning.twb: a Tableau workbook connected live to IRIS over JDBC
(jdbc:IRIS://localhost:1972/SC) with five sheets and the dashboard "Freshhold - Monday Morning".
One data source (one custom SQL over the views CrunchCo_View.*): IRIS Community allows few connections,
and Tableau opens several per data source. Run: python3 tableau/make_workbook.py"""
from pathlib import Path
from xml.sax.saxutils import escape

URL = "jdbc:IRIS://localhost:1972/SC"
DS, CONN = "federated.freshhold", "genericjdbc.freshhold"
V = "CrunchCo_View."
# one long table: chart, label (bar), series (colour), val
SQL = f"""SELECT 'late' AS chart, supplier AS label, 'Late %' AS series, CAST(latePct AS DOUBLE) AS val FROM {V}SupplierDelivery
UNION ALL SELECT 'fill', supplier, 'Delivered %', CAST(deliveredPct AS DOUBLE) FROM {V}FillRate
UNION ALL SELECT 'fill', supplier, 'In transit %', CAST(inTransitPct AS DOUBLE) FROM {V}FillRate
UNION ALL SELECT 'expiry', bucket, bucket, CAST(quantity AS DOUBLE) FROM {V}StockExpiry
UNION ALL SELECT 'orders', customer, status, CAST(1 AS DOUBLE) FROM {V}LateStoreOrders
UNION ALL SELECT 'revenue', basket, 'Revenue', CAST(revenue AS DOUBLE) FROM {V}RevenueByBasket"""

# (title, chart key, colour by series, sort bars by value)
SHEETS = [
    ("Late deliveries by supplier (%)", "late", False, True),
    ("Fill rate by supplier: delivered vs in transit (%)", "fill", True, True),
    ("Stock by days to expiry (units; under 21 days cannot ship)", "expiry", True, False),
    ("Late store orders by customer (orders)", "orders", True, True),
    ("Revenue by gift basket", "revenue", False, True),
]
DASH = "Freshhold - Monday Morning"
CAPTION = {"chart": "Chart", "label": "Item", "series": "Series", "val": "Value"}
COLS = [("chart", "string"), ("label", "string"), ("series", "string"), ("val", "real")]


def q(s):
    return escape(s, {"'": "&apos;", '"': "&quot;"})


def col(c, t):
    role, typ = ("dimension", "nominal") if t == "string" else ("measure", "quantitative")
    return f"<column caption='{CAPTION[c]}' datatype='{t}' name='[{c}]' role='{role}' type='{typ}' />"


DIM = {c: f"<column-instance column='[{c}]' derivation='None' name='[none:{c}:nk]' pivot='key' type='nominal' />" for c in ("chart", "label", "series")}
SUM = "<column-instance column='[val]' derivation='Sum' name='[sum:val:qk]' pivot='key' type='quantitative' />"


def datasource():
    return f"""    <datasource caption='Freshhold (IRIS)' inline='true' name='{DS}' version='18.1'>
      <connection class='federated'>
        <named-connections>
          <named-connection caption='{URL}' name='{CONN}'>
            <connection class='genericjdbc' dbname='' dialect='genericjdbc' jdbcproperties='' jdbcurl='{URL}' port='1972' schema='CrunchCo_View' server='localhost' username='_SYSTEM' warehouse='' />
          </named-connection>
        </named-connections>
        <relation connection='{CONN}' name='Freshhold' type='text'>{escape(SQL)}</relation>
      </connection>
      <aliases enabled='yes' />
      {''.join(col(c, t) for c, t in COLS)}
    </datasource>
"""


def worksheet(title, chart, color, sort):
    deps = "".join(col(c, t) for c, t in COLS) + "".join(DIM.values()) + SUM
    flt = (f"<filter class='categorical' column='[{DS}].[none:chart:nk]'>"
           f"<groupfilter function='member' level='[none:chart:nk]' member='&quot;{chart}&quot;' user:ui-domain='database' user:ui-enumeration='inclusive' user:ui-marker='enumerate' />"
           "</filter>")
    srt = f"<sort class='computed' column='[{DS}].[none:label:nk]' direction='DESC' using='[{DS}].[sum:val:qk]' />" if sort else ""
    enc = f"<encodings><color column='[{DS}].[none:series:nk]' /></encodings>" if color else ""
    return f"""    <worksheet name='{q(title)}'>
      <layout-options><title><formatted-text><run bold='true'>{escape(title)}</run></formatted-text></title></layout-options>
      <table>
        <view>
          <datasources><datasource caption='Freshhold (IRIS)' name='{DS}' /></datasources>
          <datasource-dependencies datasource='{DS}'>{deps}</datasource-dependencies>
          {flt}
          {srt}
          <slices><column>[{DS}].[none:chart:nk]</column></slices>
          <aggregation value='true' />
        </view>
        <style />
        <panes>
          <pane selection-relaxation-option='selection-relaxation-allow'>
            <view><breakdown value='auto' /></view>
            <mark class='Bar' />
            {enc}
          </pane>
        </panes>
        <rows>[{DS}].[none:label:nk]</rows>
        <cols>[{DS}].[sum:val:qk]</cols>
      </table>
    </worksheet>
"""


def dashboard():
    # title on top, then a 2 x 3 grid
    top, rowh, colw = 7000, 31000, 50000
    zones = "".join(f"<zone h='{rowh}' id='{10 + i}' name='{q(s[0])}' w='{colw}' x='{(i % 2) * colw}' y='{top + (i // 2) * rowh}' />"
                    for i, s in enumerate(SHEETS))
    title = ("<zone h='7000' id='3' type-v2='text' w='100000' x='0' y='0'><formatted-text>"
             f"<run bold='true' fontsize='18'>{DASH}</run><run>Æ&#10;</run>"
             "<run fontsize='10'>Live from InterSystems IRIS: Supply Chain Orchestrator data through the SQL views CrunchCo_View.* (business date 2026-12-11).</run>"
             "</formatted-text></zone>")
    return f"""  <dashboards>
    <dashboard name='{DASH}'>
      <style />
      <size maxheight='860' maxwidth='1400' minheight='860' minwidth='1400' />
      <zones>
        <zone h='100000' id='2' type-v2='layout-basic' w='100000' x='0' y='0'>{title}{zones}</zone>
      </zones>
    </dashboard>
  </dashboards>
"""


def actions():
    # click a bar: the same supplier / customer / basket lights up in every chart
    return f"""  <actions>
    <action caption='Highlight the same item' name='[Action1]'>
      <activation type='on-select' />
      <source dashboard='{DASH}' type='sheet' />
      <command command='tsc:brush'>
        <param name='field-captions' value='Item' />
        <param name='target' value='{DASH}' />
      </command>
    </action>
  </actions>
"""


CARDS = ("<cards><edge name='left'><strip size='160'><card type='pages' /><card type='filters' /><card type='marks' /></strip></edge>"
         "<edge name='top'><strip size='2147483647'><card type='columns' /></strip><strip size='2147483647'><card type='rows' /></strip>"
         "<strip size='31'><card type='title' /></strip></edge></cards>")


def windows():
    w = "".join(f"    <window class='worksheet' hidden='true' maximized='true' name='{q(s[0])}'>{CARDS}</window>\n" for s in SHEETS)
    vp = "".join(f"<viewpoint name='{q(s[0])}' />" for s in SHEETS)
    w += f"    <window class='dashboard' maximized='true' name='{DASH}'><viewpoints>{vp}</viewpoints><active id='-1' /></window>\n"
    return "  <windows source-height='30'>\n" + w + "  </windows>\n"


xml = ("<?xml version='1.0' encoding='utf-8' ?>\n"
       "<workbook original-version='18.1' source-build='2026.3.2 (20263.26.1120.1648)' source-platform='mac' version='18.1' xmlns:user='http://www.tableausoftware.com/xml/user'>\n"
       "  <datasources>\n" + datasource() + "  </datasources>\n"
       + actions()
       + "  <worksheets>\n" + "".join(worksheet(*s) for s in SHEETS) + "  </worksheets>\n"
       + dashboard() + windows() + "</workbook>\n")
out = Path(__file__).with_name("Freshhold-Monday-Morning.twb")
out.write_text(xml)
print("wrote", out)
