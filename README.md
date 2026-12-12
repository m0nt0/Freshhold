<p align="center"><img src="web/img/logo.png" alt="Freshhold" width="96"></p>

# Freshhold

**Sam's Monday-morning brief for CrunchCo Distribution, built on InterSystems Supply Chain Orchestrator (SCO): who to call, what to pack first, what to pull, and when the damp air arrives.**

**Demo video (3:19):** [Freshhold: Sam's Monday morning on YouTube](https://youtu.be/YYrn2_97tr0)

**Open Exchange:** [openexchange.intersystems.com/package/Freshhold](https://openexchange.intersystems.com/package/Freshhold)

**Try it online:** [freshhold.developer.iris-cloud.app/crunchco/index.html](https://freshhold.developer.iris-cloud.app/crunchco/index.html), sign in as **`sam` / `sam`** (InterSystems Developer Cloud; data reset every night at 03:00 UTC).

*Freshhold = fresh + threshold.* Everything it shows is a threshold: a supplier's on-time rate, the days a lot has left, the humidity at which cookies go soft.

## The problem, in Sam's words

> "It is December. Candy canes are late again and I find out when the pickers stand idle. Half my chocolate is a week from its date and nobody told me which pallet to pack first. And when a storm rolls in, the cookies next to the dock go stale before I even know it was damp."

Late suppliers, expiring stock and humidity. Freshhold turns the SCO data that already exists into one ranked list of things to do, three KPIs per problem, an API the pickers can call, and SCO Issues that Sam closes with one click.

## Sam's Monday

This walk-through uses the default **Freshhold dataset** (three warehouses, real clock), screenshots of 12 December 2026. Its dates move with the clock, so the stock and order numbers stay about the same on every load, while dates and weather follow the real day. The official contest dataset's numbers are [below](#the-same-morning-on-the-official-contest-dataset).

1. **Sign in.** Open http://localhost:52773/crunchco/ and sign in with the SCO credentials. Nothing is shown before that.

   <img src="docs/screenshots/login.jpg" alt="Sign-in screen" width="480">
2. **Read Today.** One sentence and a ranked list: *"10 of 30 late store orders can ship today, 20 wait for stock; call Harvest Moon Foods first, its shipment due 10 Dec blocks 9 of them; 22% of stock can no longer ship; humidity peaks at 99% on 14 Dec."* Below it, six actions, each with a priority (Act now / Watch / OK) and the numbers behind it. Under the supplier, expiry, humidity and minimum-stock actions, SCO's options for the issue with the recommended one marked ([details](#options-on-each-issue)); after a fresh load they appear as SCO works through its queue, about 5 minutes for all.

   <img src="docs/screenshots/today-light.jpg" alt="Today brief, light theme" width="760">
3. **Compare the ways out.** Crunchy Potato Chips are under the minimum in Milano (200 of 260). SCO simulates each option on its own copy of the data ([scenario analysis](#scenario-analysis-sco-scsam)): waiting is not feasible (nothing is on the way), a reorder takes 4.4 days and 622 EUR, moving stock from Rotterdam takes 2 days and 41 EUR and leaves Rotterdam above its own minimum: recommended.
4. **Act.** Pick an option (the recommended one is preselected), press **Called**, **Checked**, **Pulled** or **Decided** and confirm. SCO's workflow records the choice and closes the Issue, and the note, user and time are stored in its resolution note. Before the options are there, the same button just closes the Issue. The list refreshes.
5. **See what is on the way.** 38 supplier shipments, 15 late, with the last known position and the km left; pick one to see which store orders wait for it ([In transit](#in-transit)).

   <img src="docs/screenshots/in-transit.jpg" alt="A shipment picked on the map, with the 9 late store orders that wait for it" width="760">
6. **Pick a lot.** *Next to expire* lists lots first-expired-first-out. For one product, `GET /lots/next?item=CC-PRD-03` returns the lot to pack (21-day rule below) and why the others were skipped.

   <img src="docs/screenshots/overview-dark.jpg" alt="Overview tiles and gauges, dark theme" width="760">
7. **Check suppliers.** Late rate, average delay and fill rate, as **delivered** and including what is **in transit**.

   <img src="docs/screenshots/suppliers-fillrate.jpg" alt="Supplier late rate and fill rate, delivered and in transit" width="480">
8. **Look ahead at humidity.** Sensors in 12 zones (2 in alert here) and the live 72-hour Open-Meteo forecast of each warehouse. An SCO Issue is opened for a zone over its limit and for a damp spell; where no sensitive stock is at risk, the advice is to do nothing.

   <img src="docs/screenshots/humidity-forecast.jpg" alt="Humidity of the last 24 hours in the zones of the three warehouses" width="480">
9. **Open the BI dashboard** (link in the page header): the SCO Analytics dashboard *Freshhold / Monday Morning* with the pivots behind the KPIs (screenshot: official contest dataset).

   <img src="docs/screenshots/bi-dashboard.jpg" alt="IRIS BI dashboard Freshhold / Monday Morning" width="760">

### The same morning on the official contest dataset

Start the app with `FRESHHOLD_DATASET=official` (see [Datasets](#quick-start)); the business date is pinned to **Friday 11 December 2026**, so these numbers are the same on every run:

- Today: *"94 of 97 late store orders can ship today, 3 wait for stock; call Cocoa Ridge Chocolatiers first, its shipment due 9 Dec blocks 3 of them; 54% of stock can no longer ship; humidity peaks at 98% on 14 Dec."* 8 expired lots to pull (5,091 units), 4 products below their minimum stock, all covered by shipments on the way.
- Next lot: `GET /lots/next?item=PART003`.
- Suppliers: on-time rate Cocoa Ridge 68%, North Pole 56%; fill rate Cocoa Ridge 91.4% delivered, 7.8% still on the road, 99.2% projected.
- Humidity: peak 98% on 14 Dec 07:00 UTC, a spell of 22 hours at or above 85% starting 14 Dec 02:00, with an SCO Issue listing the sensitive products.

## Contest tasks

| Task | What Freshhold does | SCO features used | Code |
|---|---|---|---|
| **1. Supplier performance KPI** | On-time rate per supplier from purchase orders and supply shipments (`SupplierOnTimeRate`, thresholds 90/80), plus late rate, average delay, fill rate (delivered vs in transit), inbound at risk. KPI issues name each late or at-risk shipment. | Analytics Cube, Business KPI (`scbi/v1/kpi/*`, `kpiissues`), Issue Management | `BI/SupplierDeliveryCube.cls`, `BI/FillRateCube.cls`, `src/kpi/Supplier*.json`, `API/Warehouse.cls` |
| **2. Next-expiring lot API** | `GET /lots/next?item=` returns the in-stock lot that expires next, skipping expired lots and lots expiring within 21 days; optional pick plan for a quantity. FEFO list and expiry summary; a daily task opens an Issue per expired or critical lot. | SCO inventory data (`SC.Data.ProductInventory`), IRIS REST API, Issue Management | `API/Inventory.cls`, `Inventory/Expiry.cls`, `Inventory/ExpiryAlert.cls` |
| **3. Humidity alerts** | Hourly Open-Meteo forecast for the warehouse coordinates is pulled by a production, the next-72-hour peak is a Business KPI, and a forecast at or above 85% opens an Issue with the peak, the spell and the products at risk. Closes below 75%. | Data Integration (Business Service, Process, Operation in SCO's own production), Business KPI `WarehouseHumidityPeak72h`, Issue Management | `Humidity/*.cls`, `Alert/HumidityService.cls`, `BI/HumidityCube.cls`, `src/kpi/WarehouseHumidityPeak72h.json` |
| **4. Warehouse dashboard** | One page: Today brief, KPI tiles (% expiring inventory, late store orders, revenue by gift basket, late deliveries, humidity, issues), suppliers, FEFO table, humidity chart, issues. Plus the Analytics dashboard. | Analytics Cube, Business KPI, Dashboard (DeepSee) | `web/`, `API/Today.cls`, `Brief.cls`, `BI/StockExpiryCube.cls`, `BI/OrderBookCube.cls`, `BI/RevenueCube.cls`, `BI/Dashboard.cls` |
| **Options on each issue** | For humidity, expiry and inbound-at-risk issues SCO runs its own Issue Analysis, with our process `CrunchCo.Issue.Advisor`: cause, impact, urgency and 2 action scenarios (cost, time, feasibility, one recommended). The Today card lists them ([details](#options-on-each-issue)). | Issue Management, Issue Analysis (action scenarios, `SC.Core.BP.IssueContext`), Business KPI `analysisService`, Data Integration (BPL in the production) | `Issue/Options.cls`, `Issue/Advisor.cls`, `API/Today.cls` |

KPIs of Task 4: `ExpiringInventoryPct` 53.98%, `LateSalesOrders` 97, `RevenueByProduct` 361,968.39 USD over 8 baskets.

## Quick start

Prerequisite: Docker with Compose.

```bash
git clone https://github.com/m0nt0/Freshhold.git
cd Freshhold
docker compose up -d --build
docker inspect -f '{{.State.Health.Status}}' crunchco-iris     # wait for: healthy
```

The image is `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3` (the same as `intersystems/supplychainorchestrator-community:2026.1-1.7.3`; override with `--build-arg IMAGE=...` if you mirror it). Healthy means the dataset, KPIs and alerts are loaded (a few seconds for the official dataset).

- Dashboard: **http://localhost:52773/crunchco/**, credentials **`_SYSTEM` / `SYS`** (also `SuperUser` / `SYS`). The same credentials work for every API. Or the limited demo account **`sam` / `sam`**: the page, its API and the BI dashboard, read-only on data; no management portal, no code, no SCO API writes.
- IRIS BI in Streamlit: **http://localhost:8501** (starts with the dashboard; see [IRIS BI in Streamlit](#iris-bi-in-streamlit-community-idea-dpi-i-710)).
- External BI, Apache Superset: **http://localhost:8088**, login **`admin` / `admin`** (demo only). First start takes about a minute; see [External BI: Apache Superset](#external-bi-apache-superset).
- Stop: `docker compose down`.

**Datasets.** Default: the **Freshhold dataset** (name inside the app: `demo`): three warehouses (Milano, Rotterdam, Lyon), 12 humidity zones, indoor sensors, a generator (`src/data/generate.py`, fixed seed) and values generated by us, on the real clock (its dates are shifted to now at every load). The **official contest dataset** (name inside the app: `official`; one warehouse, 6 suppliers, 24 products, about 30,000 rows, business date pinned to 2026-12-11) is an install option:

```bash
FRESHHOLD_DATASET=official docker compose up -d --build      # the default again: unset it
```

On IPM installs the option is a module parameter: `zpm "install freshhold -DDataset=official"` (default `demo`; it sets `^CrunchCo("dataset")`, and a later `install` or upgrade without the parameter keeps the dataset chosen before; any other value is an error). Setting `^CrunchCo("dataset")` by hand before `Loader.Run()` works too (the global wins over the variable). Switching wipes what the previous dataset loaded and nothing else. Both datasets are tested; the full suite passes on each.

**Public demo.** Two settings for a deployment open to anyone (both read at every start of the loader):

- `FRESHHOLD_DAILY_RESET=1` schedules `CrunchCo.Setup.ResetTask` every day at 03:00 container time (UTC in the InterSystems image): it reloads the dataset, so the issues visitors close with Called / Checked / Pulled / Decided reopen. `0` (the default in Compose) removes the task. On IPM installs: `do ##class(CrunchCo.Setup.ResetTask).Install()`.
- `FRESHHOLD_ADMIN_PASSWORD=...` replaces the demo password `SYS` of `_SYSTEM`, `SuperUser` and `Admin`; the loader uses it for its SCO calls. Visitors sign in as `sam` / `sam` (role `Freshhold_Demo`, created by `CrunchCo.Setup.DemoUser` at every load in Docker, where the Dockerfile sets `FRESHHOLD_DEMO_USER=1`; IPM installs get no demo account unless you run `do ##class(CrunchCo.Setup.DemoUser).Install(1)` in `SC`). Streamlit and Superset keep `_SYSTEM` / `SYS`, so they are for local use only.

On InterSystems Developer Cloud: project from this repository (the root `Dockerfile`), IRIS init method `SC:##class(CrunchCo.Setup.Loader).Run()`, variables `FRESHHOLD_DAILY_RESET=1` and `FRESHHOLD_ADMIN_PASSWORD`.

**Weather source.** The official dataset is a snapshot pinned to 2026-12-11, so its forecast comes from the recorded Open-Meteo response in `src/data/weather/` (98% peak on 14 Dec, same numbers on every run and offline). The Freshhold dataset (default) runs on the real clock and asks Open-Meteo live, falling back to the recorded response within 8 seconds when offline. Override with `set ^CrunchCo("weatherSource")="live"` (or `"recorded"`) before the loader runs, or in the WeatherService `Source` setting of the production. `dataSource` in the forecast says `open-meteo` or `recorded`. **Offline.** The only external request of the dashboard is the map background of *In transit*: the browser asks tile.openstreetmap.org for the tiles of the area shown, and the page works without them (font and logo are local); build and start do not need the network beyond pulling the InterSystems image.

## Definitions that matter

- **asOf.** The official dataset is a snapshot at **2026-12-11**; the business "now" is pinned to 2026-12-11 23:59:59 (`CrunchCo.Config.AsOf()`). Demo dataset: the real clock.
- **On time.** A delivered shipment is on time if `actualTimeOfArrival` is on or before its committed arrival date (else the purchase order's committed, then requested date). `SupplierOnTimeRate` = on-time delivered shipments / delivered shipments, per supplier and warehouse. In-transit shipments are not in the base. Official: 994 of 1,667 delivered (60%; 41% late). SCO rounds percentages up.
- **Fill rate.** Quantities are summed first and divided once (never an average of percentages), per purchase order line, then per supplier and warehouse.
  - *Fill rate delivered* = quantity delivered / quantity ordered. Goods still on the road are not delivered.
  - *In transit* = quantity of shipments that have not arrived by asOf / quantity ordered.
  - *Projected* = delivered + in transit, what the supplier reaches if everything on the road arrives.
  - Example: ordered 100, 40 delivered, 40 in transit gives fill 40%, in transit 40%, projected 80%.
  - Quantity-weighted: a line of 1,000 pieces counts ten times a line of 100. A line counts if it has a shipment line, or if it was never shipped and its date has passed (overdue lines count as ordered, not delivered). SCO has no "received" quantity, so `quantityShipped` is used. Official: 92.84% delivered, 6.77% in transit, 99.61% projected.
- **Next lot (21-day rule).** A lot is eligible if quantity > 0, it has an expiration date, and its expiration **day is on or after asOf + 21 days**. The boundary day ships: asOf 2026-12-11 gives a cutoff of 2027-01-01, and a lot expiring on 2027-01-01 is returned. Earliest expiration wins; ties go to the bigger lot. Skipped lots are listed with the reason (`expired`, `expires within 21 days`, `no expiration date`).
- **Humidity.** Peak = highest hourly relative humidity in the next 72 hours from asOf. At or above **85%** (warning) open one Issue per warehouse (severity 3, 4 from 95%). Below **75%** (watching) close it; between 75 and 85 an open Issue stays open (hysteresis). The *spell* is the run of consecutive hours at or above 85% around the peak. Thresholds live in the KPI definition `WarehouseHumidityPeak72h`, the rule reads them from SCO. Indoor sensors (demo): 3 consecutive readings above a zone's `maxHumidity` open an Issue.
- **Today priorities** (rules in `CrunchCo.Brief`, no score). *Act now*: a late shipment that holds back store orders that could otherwise ship; store orders that can be packed today; expired lots to pull; a humidity spell starting within 24 h. *Watch*: a spell 24-72 h ahead; stock that can no longer ship or lots expiring within 7 days; inbound shipments at risk while no order waits. *OK*: nothing to do in that area. Act now first, then by area.
- **Late sales order.** Status open or partly shipped, something still to ship (a line with ordered quantity above the sum of its `SalesShipmentLine.quantityShipped`), and its committed ship date (else requested) before asOf. Status alone is not trusted: an order counts as late only if something is still to ship (12 official orders keep a stale open/partly-shipped header although every line is shipped). Official: 97 (17 open, 80 partly shipped). The brief explodes them through the bill of materials over what is still unshipped, oldest committed date first, against lots with at least 21 days of life; an order is packed only if every component is covered, otherwise it waits and takes nothing.

## Options on each issue

SCO analyses an issue when the issue names a process. Freshhold names its own, `CrunchCo.Issue.Advisor` (a BPL in SCO's production), on the humidity issues (`processName` in the POST), on the expired lots (the ones the brief acts on), and on the `SupplierInboundAtRisk` KPI (`analysisService`, which SCO copies into every KPI issue). SCO's master task starts the analysis within about two minutes; the advisor asks `CrunchCo.Issue.Options` (Embedded Python) and writes the answer only through SCO's `IssueContext` methods (`createNewScenario`, `addScenarioToAnalysis`, `saveWorkflowAnalysisToIssue`). `GET /issues/{uid}/analysis` reads it back and the Today card shows it under the text, the recommended option marked.

**Sam decides, SCO records it.** After writing the options the advisor opens a workflow task (`CrunchCo.Issue.Decision`, an `EnsLib.Workflow.Operation`) and waits; the issue is in SCO status `workflow`. Sam picks an option on the card and confirms: `POST /issues/{uid}/close` with `option` calls SCO's `completeissueworkflow`, the advisor confirms with `WorkflowActionStatus`, and SCO closes the issue with the option in `actionTaken`. An option that is not feasible cannot be picked. Closing without an option still works and ends the task. When a new forecast changes an open humidity issue, Freshhold asks SCO for a new analysis, so the options follow the forecast. The choice is a record of the decision: Freshhold does not place orders or move stock.

Every number comes from the data. A value that is not there counts 0 and the text says "value not in the data". Nothing is estimated: no expedite fee, no markdown, no disposal cost. Moving stock inside the warehouse costs 0 and only counts as urgency.

| Issue | Option 1 | Option 2 | Recommended |
|---|---|---|---|
| Humidity (`CC-HUM-*`) | **Move the sensitive lots away from the dock.** cost 0; time = hours until the forecast spell starts (0 for sensor alerts) | **Do nothing.** amount = value at risk: the sensitive lots in stock there (quantity x unit cost) | 1; urgency 4 ("urgent") when the spell starts within 24 h, else 3 |
| Lot (`CC-EXP-*`) | **Use it first in the baskets.** cost 0 (the saved value is in the text); time = days left | **Withdraw the lot.** amount = lot value, already lost when the lot has expired (the card says "value lost"); time = days left | 1 if the lot is not expired and the demand plan x bill of materials uses it, net of lots expiring earlier, before expiry minus 21 days; else 2 |
| Inbound shipment at risk (`SupplierInboundAtRisk`) | **Wait for the shipment.** amount = value of the store orders it holds back; time = the longest of the supplier's median historical delay, the days already late and the ETA past the committed date | **Reorder from the most punctual other supplier that already delivered the main component.** cost = quantity x its unit cost; time = its median lead time (order date to arrival) | the one with fewer days of delay, 1 when no order waits or nobody else delivered it |

Where the numbers come from:
- **Unit cost** = weighted average `Value / Quantity` of the product's purchase order lines (of the supplier's lines for option 2 of a shipment). **Lot value** = quantity x unit cost.
- **Expected consumption** = demand plan (`DemandPlan`, per day) x bill of materials (single level, non-alternate rows), from today to the day the lot can no longer ship, minus the lots of the same product that expire earlier.
- **Delay and lead time** = median over the supplier's delivered shipments: actual vs committed arrival, actual arrival vs `orderPlacedDate`.
- **Store orders held back** = the late store orders of the Today brief that the brief's allocation leaves waiting for a component the shipment carries.
- Feasibility 1-5 (5 = Sam does it today on his own): moving lots 5 (4 when the spell is under 2 h away), using a lot first 5, withdrawing 5, waiting 4, reordering 3, "not possible" 1.

## In transit

*In transit* (menu entry, section on the page) lists the supplier shipments that have not arrived at the data's date (110 on the official data, 27 of them past their promised date). For each one: supplier, destination, mode, promised date, days late, the components, and **how far the last position the data holds is from the warehouse, in straight-line km** (`SupplyShipment.latestCoordinate`, haversine, never a route). A small SVG map shows the positions, the warehouse and a line to it, late ones in red; the background is made of OpenStreetMap tiles, with no map library; without a connection the points stay on a plain background. The map can be moved and zoomed: drag, pinch or Ctrl + scroll, the buttons, or the arrow, plus and minus keys; the last button goes back to the whole view. On a phone one finger scrolls the page until the map is zoomed. The table lists late shipments first, then fewest km left, with "Show all". Under 50 km (constant `NearKm`) a row says "nearly there". The bar shows the share of the origin-to-destination distance already covered; what counts is the km.

The whole page works on a phone: the menu is a bar that stays on top, each table row becomes a block with its labels, buttons are at least 44 px high.

**Pick a shipment** (its row, or its point on the map) to see its trip on the map, what it carries, how late it is, and **which late store orders wait for what it carries**, with the quantity each one misses. The orders are the ones of the Today brief (same allocation, `lateOrders.byShipment` in `GET /brief`), so the numbers agree with the cards. If two shipments carry the missing component, the order is listed under both.

The Today card of the supplier and the description of the option "Wait for the shipment" repeat the figure ("Last known position in the data: 56 km from the warehouse"), and the advice does not change. Nothing is invented: no speed, no new ETA, no cost; a shipment without a mode says "mode not in the data" (55 of 110 on the official data; 30 Truck, 25 Rail), one without coordinates has null km. Nothing is written to SCO's tracking objects.

## Scenario analysis (SCO `scsam`)

Step-by-step article on the Developer Community: [What if? Scenario analysis in Supply Chain Orchestrator, step by step](https://community.intersystems.com/post/what-if-scenario-analysis-supply-chain-orchestrator-step-step).

Two kinds of issue are simulated with SCO's scenario analysis module (`scsam/v1`, template `FreshholdSupply`, `CrunchCo.SAM.Supply`): the shipments at risk (SCO's `SupplierInboundAtRisk`; 37 on the official data), and the products under their minimum stock (`CC-LOW-<warehouse>-<product>`, raised by `CrunchCo.Inventory.LowStockAlert`; 4 on the official data, 6 on the Freshhold dataset). Transformations: *wait* (for the shipment, or for what is on the way to the warehouse), *reorder from* each other supplier that already delivered the component, and *move from another warehouse* (one per warehouse that holds shippable stock of the product). They add a purchase order or only record the mode in the snapshot; nothing is applied. Validations: the supplier is active and has a lead time in the data; the giving warehouse stays at or above its own minimum (shippable stock only) and the data has the road (`RouteLeg`). Impacts: days and cost, from the data only (`Issue.Options` has the same definitions; the road's days come from `RouteLeg`, its cost per unit from `ShippingCost`; a missing cost counts 0 and the text says "value not in the data"). A rule class recommends fewer days, then lower cost. The move option exists only where the dataset has more than one warehouse with the product, so it never appears on the official dataset.

`CrunchCo.SAM.Sim.Sweep()` starts one run per issue (at load, daily with the expiry task, and from the Advisor) and keeps the finished numbers with their snapshot ids; the run stays *Complete*. The Advisor waits up to 60 s for the run of the issue it analyses (`Sim.Await`), then reads the stored numbers: the option text says "Days and cost from SCO's scenario analysis". After a clean load all of them show SCO's numbers (official data: 37 shipments and 4 low-stock products; Freshhold dataset: 25 and 6), and SCO's queue is empty about 5 minutes after the load. An issue whose run finished with nothing valid or failed (no supplier delivered the product, nothing on the way) shows the numbers of `Issue.Options`, which are the same by construction (the suite compares them).

**Sam's choice is what SCO records.** When Sam picks an option on the page, `Brief.CloseIssue` resolves the run (`resolvescenarioanalysis`, status *Resolved*, resolution = the snapshot of that option; SCO deletes the snapshots that were not chosen) after the issue is confirmed closed. Closing without an option, or an option with no snapshot, records nothing: the run stays *Complete* and SCO's `DeleteOldSnapshots` task (scheduled daily at 04:00 by `Sim.InstallCleanup`) removes its snapshots after 14 days. A failure while resolving never makes the close fail. The call action `CrunchCo.SAM.NoAction` places no order and writes nothing to `SC_Data` (the suite compares the order tables before and after, and checks that option 2 resolves with the reorder's snapshot).

Production settings: `Queue Scenario Analysis` polls every 5 s (default 30), `Run Scenario Analysis` has pool size 8. Measured on the 37 shipments, one run each, started together: pool 1: 320 s, 2: 191 s, 4: 98 s, 8: 49 s, 0 errors, and every run had the numbers of its own shipment (compared with `Issue.Options`, 37 of 37). Pool 16 was not measured. `Run Issue Analysis` and both queue services stay at pool 1 (a wider `Run Issue Analysis` mixes issues up, see FINDINGS). A resolved run keeps the tables of its chosen snapshot (about 12 tables).

Lots that expire are not simulated: the option "use it first" is feasible only when the lot has more than the 21 days it needs to ship, and issues are raised only for lots with 7 days left or less, so it was feasible for 0 of 30 lots on the official data and 0 of 28 on the Freshhold dataset (by construction, not by data). Expiry options stay with `Issue.Options`.

## Architecture

```
 Browser (web/: HTML + vanilla JS + SVG, no build step; only map tiles come from outside)
        |  Basic auth
        v
 IRIS 2026.1 + SCO 1.7.3  (namespace SC, port 52773)
 |
 |-- /api/crunchco/v1  CrunchCo.API.REST --- brief, kpis, issues/{uid}/close|analysis   (Brief, Issue.Options: Embedded Python)
 |                                       |-- warehouses, suppliers             (KPI values via scbi)
 |                                       |-- shipments/in-transit              (API.InTransit: last known position, haversine km)
 |                                       |-- lots/next, inventory/*            (FEFO on SC.Data.ProductInventory)
 |                                       `-- humidity/*                        (status, forecast, readings, refresh)
 |
 |-- Production SC.Core.BP.SCDefaultProduction (our 6 items added by the Loader)
 |      WeatherService (Open-Meteo, hourly) --> Process --> IssueOperation --> HumidityService (rule) --> SCO Issue
 |      SensorService <-- POST /humidity/readings
 |
 |-- /api/SC/scbi/v1   SCO KPI + issue workflow, on our DeepSee cubes:
 |      SupplierDeliveryCube (shipment)  FillRateCube (PO line)  HumidityCube  StockExpiryCube (lot)
 |      OrderBookCube (sales order)  RevenueCube (order line)  IssueTypeCube
 |-- /api/SC/scdata/v1  SCO Data API  (issues; suppliers, shipments for the page)
 |-- /csp/sc  DeepSee dashboard Freshhold / Monday Morning (CrunchCo.BI.Dashboard)
 |-- /api/deepsee/v3/SC  IRIS BI REST API  <--  Streamlit app (service bi, port 8501, streamlit/iris_bi.py)
 |-- SQL port 1972, views CrunchCo_View.* (BI/SupplyViews)  <--  Apache Superset (service superset, port 8088, superset/)
 |                                                       <--  Tableau Desktop over JDBC (tableau/Freshhold-Monday-Morning.twb)
 `-- SC.Data.* tables  <-- Loader (prepared SQL INSERTs from src/data/official CSV or src/data/demo JSON)
```

**Embedded Python** carries the logic: `Setup.Loader` (mapping-driven SQL load, wipe, cubes, KPIs), `Config`, `Brief` (allocation through the BOM, ranking, issue close), `Issue.Options` (issue options), `Inventory.Expiry` and `ExpiryAlert`, `Humidity.Weather` (Open-Meteo fetch, parse, forecast), `Humidity.Setup`, `Alert.HumidityService` (rules, issues), `API.Today` and `API.Warehouse`, the per-fact helpers of the cubes and `BI.Dashboard`. It is used because the work is data shaping (CSV, JSON, HTTP, dictionaries) where Python is shorter and testable on plain dicts. **ObjectScript remains** where IRIS requires it: the REST dispatch class and its UrlMap, the DeepSee cube definitions (XData), the `%SYS.Task` wrapper, the persistent `HumidityReading` class, the BPL `Issue.Advisor` and the thin production host classes (`OnProcessInput`, `OnRequest`, `OnMessage`) that call Python.

## API reference

Base `http://localhost:52773/api/crunchco/v1`, Basic auth (no credentials gives 401). Full spec: [`docs/openapi.yaml`](docs/openapi.yaml), 16 operations, one per route below. Every example was run against the official dataset; output is trimmed.

```bash
A="curl -s -u _SYSTEM:SYS"; B=http://localhost:52773/api/crunchco/v1; S=http://localhost:52773/api/SC
```

Every row that names a lot, shipment or order carries a readable `label`; ids stay in the JSON (`order`, `shipment`, `inventoryId`, `issueId`) for tooltips and calls.

**`GET /shipments/in-transit[?warehouse=uid]`**: supplier shipments not yet arrived at the data's date: `uid`, `supplier`, `warehouseId`, `warehouse`, `origin` `{name, city, latitude, longitude}`, `destination` and `latestCoordinate` `{latitude, longitude}`, `kmLeft` and `kmTotal` (straight line), `transportMode` (null when the data has none), `promised`, `late`, `daysLate`, `eta`, `components[]`, `issueId` (the open issue of the shipment, if any), `nearlyThere` (under 50 km). Late first, then `kmLeft` ascending (null last). 404 for an unknown warehouse.
```bash
$A "$B/shipments/in-transit" | head -c 400
```

**`GET /brief[?warehouse=uid]`**: the Today brief. `actions[]` = `{priority, area, title, detail, ref, actions:[{label, issueId, target, note}]}`; `lateOrders` holds the allocation (`packNow`, `waiting`, `pack[]`, `wait[]`, `blocking[]` with the inbound shipment). `done[]` lists the issues closed from the page (note, user, time): what they are about is left out of the cards and the next one takes its place, while orders and stock stay what the data says. The page moves an action to *Done* at once and shows "saving in SCO" until SCO has closed the issue (5 to 10 s: SCO checks every 5 s).
```bash
$A $B/brief
```
```json
{"headline":"Friday 11 Dec: 94 of 97 late store orders can ship today, 3 wait for stock; call Cocoa Ridge Chocolatiers first, its shipment due 9 Dec blocks 3 of them; 54% of stock can no longer ship; humidity peaks at 98% on 14 Dec.",
 "actions":[{"priority":"act-now","area":"supplier","title":"Call Cocoa Ridge Chocolatiers first: its shipment due 9 Dec is 2 days late","detail":"It blocks 3 of the 3 late store orders that wait for stock; it carries Candy Canes (12 ct) 440, Peppermint Bark (8 oz) 370, Chocolate Covered Pretzels (8 oz) 60. Ask for a delivery time today.","actions":[{"label":"Called","issueId":"6DB5391E-...","target":"Cocoa Ridge Chocolatiers, due 9 Dec (2 d late) - Candy Canes (12 ct) 440 (+2 items)","note":"Called Cocoa Ridge Chocolatiers about its shipment due 9 Dec"}]}, ...],
 "lateOrders":{"total":97,"packNow":94,"waiting":3,"valueWaiting":194.96,"currency":"USD","pack":[{"label":"Hearthside Gifts, ship by 5 Dec, 40 USD", ...}], "blocking":[{"name":"Candy Canes (12 ct)","orders":3,"shortQty":8,"inbound":{"supplier":"Cocoa Ridge Chocolatiers","dueLabel":"9 Dec","daysLate":2,"covers":true, ...}}]}}
```

**`GET /issues/{uid}/analysis`**: the options SCO's Issue Analysis wrote for the issue (its latest run): `{issueId, analysisStatus, cause, impact, recommendation, urgency, updated, options:[{number, name, description, costImpact, timeImpact, feasibility, recommended}]}`; `404` until SCO has analysed it. `timeImpact` is hours for humidity, days otherwise. It reads `latestAnalysis` of SCO's own `GET scdata/v1/issues/{uid}`.

**`POST /issues/{uid}/close`** (body `{"note":"...","option":1}`, both optional, note max 200 characters): with `option` it sends the choice to SCO's workflow (`scbi/v1/completeissueworkflow`), which closes the Issue; without, it just closes it (`scbi/v1/closeissue`). The note goes to `resolutionNote` with the user and the time. `404` unknown, `409` not open or not waiting for a choice, `400` bad body or unknown option.
```bash
$A -X POST $B/issues/CC-EXP-e8df585d-7a65-4cfa-8c0c-ad79a49d7bdd/close -H 'Content-Type: application/json' -d '{"note":"Pulled expired lot"}'
# {"uid":"CC-EXP-e8df585d-...","closed":true,"resolutionNote":"Pulled expired lot (by _SYSTEM, 2026-12-07 09:53 UTC)"}
# again: {"error":"issue is not open"} 409
```

**`GET /kpis[?warehouse=uid]`**: Task 4 KPIs, read through the SCO KPI framework.
```bash
$A $B/kpis
```
```json
{"expiringInventoryPct":53.98,"lateSalesOrders":97,"revenueTotal":361968.39,"currency":"USD","revenueByProduct":[{"product":"Winter Wonderland Grand Basket","revenue":79641.15},{"product":"Chocolate Deluxe Basket","revenue":53091.15}, ...]}
```

**`GET /warehouses`**: one KPI row per warehouse (late rate, delay, fill rate delivered / in transit / projected, quantities, expiry buckets, humidity zones, open issues).
```bash
$A $B/warehouses
```
```json
[{"warehouseId":"LOC-WARE-001","name":"CrunchCo Distribution Center","city":"Harrisburg","country":"USA","zones":0,"zonesInAlert":0,"expired":8,"critical":22,"warning":49,"lateRate":41.0,"avgDelayDays":-0.32,"fillRate":92.84,"inTransitRate":6.77,"projectedFillRate":99.61,"orderedQty":721260.0,"deliveredQty":669620.0,"inTransitQty":48855.0,"openIssues":741}]
```

**`GET /suppliers[?warehouse=uid]`**: per supplier late rate, on-time rate, average delay, fill rate, in transit, projected, quantities. A supplier without delivered shipments in the slice gets `null` rates instead of 0.
```bash
$A $B/suppliers
```
```json
[{"supplier":"Cocoa Ridge Chocolatiers","lateRate":33,"onTimeRate":68,"avgDelayDays":-0.6557971014492754,"fillRate":91.38784067085953,"inTransitRate":7.840670859538784,"projectedFillRate":99.23,"orderedQty":119250,"deliveredQty":108980,"inTransitQty":9350},
 {"supplier":"Golden Oven Bakery","lateRate":44,"onTimeRate":57,"fillRate":93.87096774193549, ...}, ...]
```

**`GET /lots/next?item=<product uid or exact name>`** (optional `asOf` YYYY-MM-DD, `minDays` 0-365 default 21, `warehouse`, `quantity`): the lot to pack next (rule above). With `quantity` the answer adds a `pickPlan` and the `shortfall`. `400` invalid parameters, `404` unknown item or warehouse.
```bash
$A "$B/lots/next?item=PART003"
```
```json
{"item":"PART003","itemName":"Butter Sugar Cookies (12 ct)","asOf":"2026-12-11","minDays":21,"cutoff":"2027-01-01","warehouse":null,"lot":{"inventoryId":"111f92ef-a269-4ef6-8e60-475015b0d418","locationName":"CrunchCo Distribution Center","quantity":2960,"expirationDate":"2027-01-11T14:26:00Z","daysLeft":31},"skipped":[{"quantity":1690,"expirationDate":"2026-12-14T11:53:00Z","daysLeft":3,"reason":"expires within 21 days"}, ...4 more]}
```
The boundary, with a pick plan: `$A "$B/lots/next?item=PART004&quantity=100"` returns the lot of 70 expiring 2027-01-01 (`daysLeft` 21, it ships), skips 1 expired and 3 near lots, and plans `70 + 30` with `shortfall` 0.

**`GET /inventory/next-expiring`** (`days` 0-3650 default 30, `limit` 1-1000 default 50, optional `location`, `product`, `warehouse`): FEFO list, expired lots included. Status `expired` (< 0 days), `critical` (0-7), `warning` (8-30). `?days=-1` gives `400 {"error":"days must be between 0 and 3650"}`.
```bash
$A "$B/inventory/next-expiring?days=30&limit=2"
```
```json
[{"productId":"PART015","productName":"Chocolate Covered Pretzels (8 oz)","locationName":"CrunchCo Distribution Center","quantity":230,"expirationDate":"2026-11-21T12:01:00Z","daysToExpiry":-21,"status":"expired","warehouseName":"CrunchCo Distribution Center","inventoryId":"364c0237-587f-47e1-821e-b92595de7cc7", ...}, ...]
```

**`GET /inventory/expiry-summary`**: counts per bucket, total and per location.
```bash
$A $B/inventory/expiry-summary
```
```json
{"expired":8,"critical":22,"warning":49,"byLocation":[{"locationId":"LOC-WARE-001","locationName":"CrunchCo Distribution Center","expired":8,"critical":22,"warning":49}]}
```

**`GET /humidity/forecast?warehouse=<uid>&hours=72`** (`hours` 1-168): the weather forecast of a warehouse (without `warehouse`, one entry each), with thresholds from the KPI definition, peak, spell, open issue, `dataSource` and hourly `points`.
```bash
$A "$B/humidity/forecast?warehouse=LOC-WARE-001"
```
```json
{"warehouseId":"LOC-WARE-001","warehouseName":"CrunchCo Distribution Center","asOf":"2026-12-11 23:59:59","hours":72,"thresholds":{"watching":75.0,"warning":85.0},"peak":98.0,"peakAt":"2026-12-14T07:00:00Z","state":"alert","spell":{"start":"2026-12-14T02:00:00Z","end":"2026-12-14T23:00:00Z","hoursAbove":22},"openIssueId":"CC-HUM-LOC-WARE-001-20261214T020000","dataSource":"recorded","points":[{"ts":"2026-12-12T00:00:00Z","relativeHumidity":71.0,"temperature":3.1}, ...]}
```

**`POST /humidity/refresh`**: one weather ingest now (what the hourly poll does) and the alert rule. Idempotent: the points of a warehouse are replaced.
```bash
$A -X POST $B/humidity/refresh
```
```json
[{"saved":96,"alerts":[],"mode":"live"}]
```
`mode` is `live` or `recorded` (the official dataset uses `recorded`; live falls back to it when offline).

**`GET /humidity/status[?warehouse=uid]`**: last indoor reading and state per zone (`alert` = open Issue, `warning` = within 90% of the limit). The official dataset has no indoor zones, so it returns `[]`; the demo dataset returns 12 zones.
```bash
$A $B/humidity/status          # official: []
```

**`GET /humidity/readings?location=<uid>&hours=24`** (`hours` 1-720): readings, ascending. On the official dataset the location can be the warehouse, which holds the weather points; `404` for an unknown location.
```bash
$A "$B/humidity/readings?location=LOC-WARE-001&hours=1"
```
```json
[{"ts":"2026-12-11T23:00:00Z","relativeHumidity":73,"temperature":4},{"ts":"2026-12-12T00:00:00Z","relativeHumidity":71,"temperature":3.1}, ...]
```

**`POST /humidity/readings`**: one reading or an array (max 1,000), `relativeHumidity` 0-100, `ts` default now. Returns the issue actions this call caused. Demo example: three consecutive readings above the zone limit open an Issue.
```bash
$A -X POST $B/humidity/readings -H 'Content-Type: application/json' -d '{"location":"LOC-WARE-001","relativeHumidity":150}'
# {"error":"reading[0]: location and sensorId (strings) required"}   (400)
```
Demo dataset: `{"location":"CC-LOC-DRYB","sensorId":"S-DRYB-1","relativeHumidity":72.5}` three times answers `{"saved":1,"alerts":[{"action":"created", ...}]}` on the third call.

### SCO APIs the page reads (`/api/SC`)

The page reads them through `GET /sco/<path>` (a read-only pass-through that accepts exactly `scdata/v1/issues`, `supplyshipments`, `suppliers`, `scbi/v1/kpi/values/<KPI>` and `scbi/v1/kpi/definitions/<KPI>`, and answers 403 to anything else), so the demo account needs no SCO API role: SCO's analytics role, required for `scbi`, can also delete KPI definitions.

```bash
K=$S/scbi/v1/kpi/values
$A "$K/SupplierOnTimeRate?expandDimension=supplier"   # {"label":"Cocoa Ridge Chocolatiers","value":68,"details":{"rawValue":185,"baseValue":276}}, ...
$A "$K/SupplierFillRate?expandDimension=supplier"     # {"label":"Cocoa Ridge Chocolatiers","value":91.39}, ...
$A "$K/SupplierInboundAtRisk"                          # {"label":"kpi","value":34,"details":{"rawValue":37,"baseValue":110}}
$A "$K/WarehouseHumidityPeak72h?expandDimension=warehouse"   # {"label":"CrunchCo Distribution Center","value":98}
$A "$K/LateSalesOrders"; $A "$K/ExpiringInventoryPct"; $A "$K/RevenueByProduct"
$A "$S/scbi/v1/kpi/definitions"                        # our 13 definitions, see src/kpi/
$A "$S/scdata/v1/issues?status=open&pageSize=1000"
```

## IRIS BI in Streamlit (Community idea DPI-I-710)

Implements the Community idea [DPI-I-710 Run IRIS BI from Streamlit](https://ideas.intersystems.com/ideas/DPI-I-710): "Support to run IRIS BI analyses and dashboards into Streamlit apps".

<img src="docs/screenshots/streamlit-bi.jpg" alt="IRIS BI dashboard rendered in Streamlit" width="760">

**Open it.** `docker compose up -d --build` also starts the `bi` service: **http://localhost:8501** (no login; it reads IRIS with `_SYSTEM` / `SYS`, override with `IRIS_HOST`, `IRIS_PORT`, `IRIS_NAMESPACE`, `IRIS_USER`, `IRIS_PASSWORD`).

**How it helps Sam.** The page shows the IRIS BI dashboard *Freshhold / Monday Morning* as a Streamlit app: every widget runs its saved pivot live (suppliers to call, fill rate, stock by days to expiry, late store orders by customer, revenue by basket, humidity, open issues), each chart has a line saying what Sam does with it, and an *MDX* expander shows the query behind it and its numbers. Sam can open any other saved dashboard from the sidebar, and a data person can reuse the same cubes and pivots in Streamlit without rebuilding them. The numbers are the IRIS ones (late store orders add up to 97; Cocoa Ridge Chocolatiers 91.39% delivered, 7.84% in transit).

**The reusable module** is [`streamlit/iris_bi.py`](streamlit/iris_bi.py) (needs `requests` and `pandas`). It runs IRIS BI from any Python over the REST API `/api/deepsee/v3/<namespace>/` with Basic auth and returns pandas DataFrames (axes as index and columns, empty cells as NaN):

```python
from iris_bi import IrisBI
bi = IrisBI("localhost", 52773, "SC", "_SYSTEM", "SYS")
bi.mdx("SELECT {[Measures].[Revenue]} ON 0, NON EMPTY [product].[H1].[name].Members ON 1 FROM [RevenueCube]")
bi.pivot("Freshhold/Fill rate")                        # a saved pivot, by name
for w in bi.dashboard("Freshhold/Monday Morning")["widgets"]:
    df, mdx = bi.widget(w)                              # any dashboard: widgets -> pivots -> results
```

Endpoints used: `POST Data/MDXExecute`, `POST Data/PivotExecute`, `GET Data/GetPivot/<pivot>.pivot`, `GET Data/GetDashboard/<dashboard>.dashboard`, `GET Info/Dashboards`. The `/api/deepsee` web application ships with IRIS and needs no change. Widgets that are not pivots (KPI, meters) are not rendered.

Tests: `pip install -r streamlit/requirements-dev.txt && cd streamlit && pytest` (parsing, on JSON responses captured from IRIS) and, with IRIS running, `python smoke.py` (live). The Streamlit app is Docker-only: it is not part of the IPM module.

## Tableau

[Tableau Desktop](https://www.tableau.com/products/desktop) reads IRIS live over JDBC: the workbook `tableau/Freshhold-Monday-Morning.twb` holds the dashboard **Freshhold - Monday Morning**, five charts on the SCO data Sam acts on.

<img src="docs/screenshots/tableau.jpg" alt="Tableau dashboard Freshhold - Monday Morning, live on IRIS" width="760">

*Screenshot: Freshhold dataset (the default).*

**Open it.**
1. Start the stack (`docker compose up -d --build`): IRIS publishes its SQL port 1972.
2. Put the InterSystems JDBC driver where Tableau looks for drivers. It ships in the IRIS image: `docker cp crunchco-iris:/usr/irissys/dev/java/lib/1.8/intersystems-jdbc-3.10.5.jar ~/Library/Tableau/Drivers/` (macOS; on Windows `C:\Program Files\Tableau\Drivers`). Restart Tableau after copying it.
3. Open `tableau/Freshhold-Monday-Morning.twb` and sign in as `_SYSTEM` / `SYS`. The connection is *Other Databases (JDBC)*, URL `jdbc:IRIS://localhost:1972/SC`, dialect SQL92.

**What Sam sees.** Late-delivery rate per supplier, fill rate per supplier (delivered vs in transit), stock by days to expiry (what is under 21 days cannot ship), late store orders by customer (30 in all on the default dataset, 97 on the official one, by status) and revenue by gift basket: the numbers of the Freshhold page and of the IRIS BI dashboard. Click a bar and the same supplier, customer or basket is highlighted in every chart; hover for the values; Sam can drag any field of the data source into a new sheet.

**How it reads IRIS.** One data source, one custom SQL query over the views `CrunchCo_View.*` (`src/cls/CrunchCo/BI/SupplyViews.cls`, recreated by the Loader at the business date) in long form: chart, item, series, value. One data source instead of five because the IRIS Community license allows 8 connections and Tableau opens several per data source; with five, IRIS answers *License Violation*. The first version of the workbook was generated by `tableau/make_workbook.py` (plain XML, no Tableau API); the file in the repository was then adjusted and saved in Tableau Desktop, so running the script again replaces those adjustments. Tableau Desktop is commercial software (a 14-day trial is enough to open the workbook) and is not part of the Docker stack or the IPM module.

## External BI: Apache Superset

[Apache Superset](https://superset.apache.org/) is connected to IRIS as a second, open-source BI tool that runs inside the Docker stack, with no licence to buy.

<img src="docs/screenshots/superset.jpg" alt="Apache Superset dashboard on IRIS" width="760">

**Open it.** `docker compose up -d --build` also starts the `superset` service: **http://localhost:8088**, login **`admin` / `admin`** (demo credentials, set `SUPERSET_ADMIN_USER`, `SUPERSET_ADMIN_PASSWORD` and `SUPERSET_SECRET_KEY` for anything else). The first start takes about a minute: Superset initialises its SQLite metadata inside the container, then `superset/provision.py` (idempotent, over the Superset REST API) creates the database connection `iris://_SYSTEM:SYS@iris:1972/SC`, one dataset per SQL view and the dashboard **Freshhold - Sam's Monday**. Data lives in the container: `docker compose down` resets it and the next start recreates it.

**What Sam sees.** Six charts on the same numbers as the Freshhold page: late-delivery rate per supplier, fill rate (delivered vs in transit) per supplier, stock by days to expiry, late store orders by customer (and their total, 97), revenue by gift basket. The charts read the SQL views `CrunchCo_View.*` (`src/cls/CrunchCo/BI/SupplyViews.cls`), which the Loader recreates at every start with the same rules as the cubes and the business date (asOf). Sam can also build charts on them in SQL Lab.

**Build notes.** `superset/Dockerfile` is the pinned `apache/superset:4.1.2` plus `sqlalchemy-iris` 0.20.0. That release targets SQLAlchemy 2.0, so `superset/superset_config.py` carries three small workarounds for Superset 4.1 (SQLAlchemy 1.4): it hands the dialect its driver, passes the host name the driver reads, and skips the select-star preview Superset cannot parse for IRIS. Superset shows customer and supplier names in upper case (the IRIS column collation). Superset is Docker-only, not part of the IPM module.

## Running the tests

Run inside the container, against whichever dataset is loaded (checks that fit only one dataset report *skipped* on the other):

```bash
docker exec -i crunchco-iris iris session IRIS <<'EOF'
zn "SC"
set ^UnitTestRoot="/home/irisowner/crunchco/src/cls/"
do ##class(%UnitTest.Manager).RunTest("CrunchCo/Tests","/nodelete/noload")
halt
EOF
```

Suites: Advisor (a new issue analysed through SCO's own queue; it runs first because the Loader and KPI suites reload the data and queue about 45 new analyses, about 5 minutes, so run the suite when the queue is empty; it also makes the choice and checks that SCO recorded it), Options (issue options on synthetic data, and issues whose data is gone), Brief (allocation through the BOM, ranking, minimum stock, issue close, BI dashboard widgets), InTransit (km, ordering and "nearly there" on synthetic data, the endpoint against SQL, the km in the Today card and the option text), Humidity (sensor rule, Open-Meteo parsing, spells, issue dedupe/refresh/close, KPI, offline fallback, forecast and refresh), Inventory, Lots (21-day rule and boundary), KPI, Loader, Warehouse. On the **official** dataset the four demo-only tests skip (`TestLateSuppliersRankWorse`, `TestDemoData`, `TestHumidityExcursion`, `TestWarehousePersonas`) and the demo-only parts of the Loader, KPI and Warehouse suites; with `FRESHHOLD_DATASET=demo` the official-only checks skip instead. The loader tests re-run the loader (about a minute each: they wait for SCO to raise the KPI issues).

Last run, official dataset: `All PASSED`: 87 tests (82 passed, 5 skipped as Freshhold-dataset-only, 0 failed). Freshhold dataset (default): `All PASSED`: 87 tests (81 passed, 6 skipped as official-only or without the case in the data, 0 failed). The Advisor test needs SCO's analysis queue empty and skips itself otherwise; both runs started with it empty.

## IPM install

`module.xml` is the package `freshhold` 1.3.1: classes, both web apps, the datasets (`src/data/official`, `demo`, `weather`), the KPI definitions (`src/kpi`), the Analytics switch (`DeepSeeEnabled` on `/csp/sc`) and the daily expiry task. It needs a namespace that has SCO, so install it in `SC`.

Step by step: [Installing IPM on the Supply Chain Orchestrator Community image (and packaging an SCO app with it)](https://community.intersystems.com/post/installing-ipm-supply-chain-orchestrator-community-image-and-packaging-sco-app-it).

The SCO image does not include IPM and pre-maps `%IPM.*` to `IRISSYS` from `SC` and `USER`; running the IPM installer inside `SC` fails. Install IPM **in `%SYS`** and map it into `SC`:

```
zn "%SYS"
set r=##class(%Net.HttpRequest).%New(),r.Server="pm.community.intersystems.com",r.SSLConfiguration="ISC.FeatureTracker.SSL.Config"
do r.Get("/packages/zpm/latest/installer"),$system.OBJ.LoadStream(r.HttpResponse.Data,"c")
zpm "enable -map -ns SC"

zn "SC"
zpm "repo -r -n registry -url https://pm.community.intersystems.com/"
zpm "install freshhold"
do ##class(CrunchCo.Setup.Loader).Run()
```

The mapping shares the IPM code with `SC` but not its repository list, so `SC` starts with no registry ("No repositories are configured and enabled in this namespace"): the `repo` line adds the public one. From a clone, use `zpm "load /path/to/Freshhold -v"` instead of `install`.

Dataset option: `zpm "load /path/to/Freshhold -DDataset=official"` (or `install freshhold -DDataset=official`) selects the official contest dataset; without it the Freshhold dataset is used. Verified with a real install in a throwaway container (pristine SCO image, IPM from the public installer, container removed afterwards): `-DDataset=official` leaves `^CrunchCo("dataset")="official"`; a second load without the parameter keeps it; after `kill ^CrunchCo("dataset")` a load without the parameter gives `demo`; `Loader.Run()` then loads three warehouses. A published registry version cannot be tried before it is published: the registry's 1.2.0 has no such parameter.

Verified (throwaway container from the pristine `supplychainorchestrator-community:2026.1-1.7.3` image, IPM 0.10.11): IPM install in `%SYS`, `enable -map -ns SC`, `zpm "install freshhold"` from the public registry (1.3.0, 12 December 2026) and `zpm "load ..."` from a clone (1.3.0, re-run for the issue options: the BPL compiles, `CrunchCo.Issue.Advisor` joins the production, `GET /issues/{uid}/analysis` answers) (Compile, Configure, Activate all SUCCESS), then `Loader.Run()`; the API routes answer 200, the page is served and the BI dashboard viewer answers 200. The module sets no passwords: **before `Loader.Run()` set the `_SYSTEM` password to `SYS`** (`iris.script` does it for Docker, and the Loader calls the SCO APIs as `_SYSTEM`; without it the loader stops with HTTP 401). The Docker flow does not use IPM; `Loader.Root()` finds the data folder (`/home/irisowner/crunchco/` in Docker, or `^CrunchCo("root")` set by the module). On an IPM install `/crunchco/` has no redirect: open `/crunchco/index.html`.

## Limitations and known issues

- **Demo credentials.** `iris.script` sets `_SYSTEM`, `SuperUser` and `Admin` to `SYS` because the community image ships with unusable passwords. Basic auth over plain HTTP: do not expose it as is; for a public demo set `FRESHHOLD_ADMIN_PASSWORD` and share `sam` / `sam` (see Quick start). `Admin` cannot call SCO APIs. The demo account cannot post humidity readings or run a weather refresh (403: both need the SQL insert privilege). Compose publishes its ports on `127.0.0.1` only; edit `docker-compose.yml` to reach them from another machine.
- **Loading is SQL, not REST.** SCO's bulk upload answers "Upload type not supported" in the community edition, so the Loader inserts with prepared SQL into `SC_Data.*` (REST only for the custom attribute, KPI definitions and issues). SCO lists return at most 1,000 rows per page (`pageSize`, `pageIndex`).
- **SCO KPI quirks.** Percentage KPIs are rounded up. A percentage KPI split by supplier answers HTTP 500 (`<DIVIDE>`) when one supplier in the slice has no delivered shipment, and an unknown `kpiFilter` value also gives 500; `GET /suppliers` works around the first. SCO never evaluates KPI thresholds, so "lower is worse" for on-time and fill rate is our convention, applied by the page. `kpiissues` raises one Issue per late shipment (673 on the official data), not one per supplier.
- **No received quantity in SCO**: fill rate uses `quantityShipped`.
- **Store orders carry no warehouse**, so `?warehouse=` on the brief filters stock and inbound shipments only. A lot without expiration date is left out of the brief.
- **Cube build speed.** `SupplierDeliveryCube` and `FillRateCube` call a Python helper per fact; fine at 3,000 rows (a few seconds), slow for millions.
- **Humidity.** The forecast covers the next 72 hours only; weather older than 24 hours before the business time is not kept. A warehouse needs coordinates and, for offline use, a recorded fixture. `HumidityCube` is rebuilt after each weather ingest, indoor sensor readings enter it at the next one. The official dataset has no indoor zones, so the zone rule is exercised only on the demo dataset.
- **Official data has no lot numbers.** Lots are named by product, best-before day and quantity (114 of 120 are unique by product and day; the quantity separates the rest).
- **Superset** runs with demo credentials and one IRIS account (`_SYSTEM`), keeps its metadata in the container, and its views are fixed at the business date of the last load (rebuilt by the Loader).
- **Streamlit app** shows pivot widgets only; it has no login of its own and uses one IRIS account for every visitor, so keep port 8501 on a trusted network.
- **BI dashboard** needs `DeepSeeEnabled` on `/csp/sc` (set by `iris.script` and, for IPM, by the module). Its pivots are static snapshots of the cubes at load time, except the issue pivot, which is rebuilt when an issue is closed from the page.
- **Issue options arrive in a queue.** SCO runs one analysis at a time. Freshhold shortens the call interval of SCO's `Queue Issue Analysis` service from 30 to 5 seconds, so after a fresh load (46 issues name the advisor: 8 expired lots, 37 inbound at risk, 1 humidity) the options are all there in about 5 minutes; before its turn a card has no option list. Lots that only expire soon get no options until they expire. Late-delivery KPI issues are not analysed.
- **Items in SCO's production.** Only one production runs per namespace, so our 6 items and that interval are set in SCO's own `SC.Core.BP.SCDefaultProduction` instead of replacing it. An SCO upgrade that restores its production drops them; running the Loader again puts them back.
- **Scenario analysis covers shipments at risk and products below the minimum stock; lots and predicted inventory are left out**, see FINDINGS ("Phase 7 trials"). A run that Sam's choice resolves keeps the tables of its chosen snapshot (about 12 tables); the others are removed by SCO's `DeleteOldSnapshots` task after 14 days. Lots keep `CrunchCo.Issue.Options` (the simulation could never say anything but "withdraw"). Moves between warehouses are recorded as a choice only: nothing is moved. SCO's inventory forecast can be fed with the components' demand, but its result is readable only through an internal table or a route that the guide does not describe.
- **In transit distances are straight lines** from the last position in the data; the position can be older than the data's date, and no speed or ETA is derived from it.
- **Minimum stock** comes from the dataset's `InventoryThreshold` rows. It counts only lots that can still ship and compares with what is on the way; it does not forecast consumption.
- **IPM on the SCO image** must be installed in `%SYS` and mapped (see above).
- The Docker health check and the loader assume the default port 52773.

## Data sources and licenses

- **Official dataset**: the contest's CrunchCo "Holiday Rush" data, MIT License, Copyright (c) 2026 InterSystems Corporation, commit `90f15b9` (see `src/data/official/README.md`). The CSV files are loaded unchanged; `mapping.json` maps their columns to SCO attributes.
- **Map**: © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) (data under ODbL), tiles from tile.openstreetmap.org under its [usage policy](https://operations.osmfoundation.org/policies/tiles/).
- **Weather**: [Open-Meteo.com](https://open-meteo.com/), licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The recorded fixtures in `src/data/weather/` are Open-Meteo responses (official: Harrisburg, recorded 2026-12-07 for 2026-12-10..15); keep the attribution when redistributing.
- **Demo dataset**: generated by `src/data/generate.py` (fixed seed), our own work.
- **Font**: Plus Jakarta Sans, SIL Open Font License 1.1 (`web/fonts/OFL.txt`).
- **Tableau Desktop** (commercial, not distributed) opens `tableau/Freshhold-Monday-Morning.twb`; the InterSystems JDBC driver it needs is copied from the IRIS image, not shipped in this repository.
- **Apache Superset** (Apache License 2.0), **sqlalchemy-iris** (MIT) and its driver `intersystems-irispython` (InterSystems license, installed from PyPI into the Superset image only), used by the optional `superset` service.
- **Streamlit** (Apache License 2.0) and **pandas** (BSD 3-Clause), used by the optional `bi` service (`streamlit/requirements.txt`), with `requests` (Apache 2.0).
- **Freshhold code**: GNU General Public License v3.0, see [LICENSE](LICENSE).

## Contest requirements

- [x] Uses `intersystems/supplychainorchestrator-community:2026.1-1.7.3` (Dockerfile `ARG IMAGE`)
- [x] Open source on GitHub, GPL v3: https://github.com/m0nt0/Freshhold
- [x] Task 1: supplier on-time KPI (Analytics Cube, Business KPI)
- [x] Task 2: next-expiring lot API (`/lots/next`, IRIS REST)
- [x] Task 3: humidity alerts (Data Integration production, Business KPI, Issue Management)
- [x] Task 4: warehouse dashboard (Analytics Cube, Business KPI, Dashboard)
- [x] Works from a clean clone with `docker compose up -d --build`
- [x] Automated tests (`%UnitTest`)

## Bonus table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Freshhold dataset (the default): three warehouses, generator `src/data/generate.py`, data in `src/data/demo/`; the official contest dataset is an install option ([Quick start](#quick-start)) | + |
| Business Intelligence Visualization | Tableau dashboard *Freshhold - Monday Morning* connected live to IRIS over JDBC: `tableau/Freshhold-Monday-Morning.twb`, [screenshot](docs/screenshots/tableau.jpg) ([Tableau](#tableau)). Nice to have, not the proof of this bonus: IRIS BI dashboard *Freshhold / Monday Morning* on seven cubes: `src/cls/CrunchCo/BI/`, [screenshot](docs/screenshots/bi-dashboard.jpg); the same dashboard rendered in a Streamlit app: `streamlit/` ([IRIS BI in Streamlit](#iris-bi-in-streamlit-community-idea-dpi-i-710)); Apache Superset connected to IRIS over SQL with a six-chart dashboard: `superset/` ([External BI](#external-bi-apache-superset)) | + |
| Embedded Python | Loader, Today brief, expiry and lot picking, humidity rules, weather, cube helpers ([Architecture](#architecture)) | + |
| Docker Container Usage | `docker compose up -d --build`, healthcheck: `Dockerfile`, `docker-compose.yml` | + |
| IPM Package Deployment | `module.xml` 1.3.1, install verified on the SCO image ([IPM install](#ipm-install)) | + |
| Online Demo | [https://freshhold.developer.iris-cloud.app/crunchco/index.html](https://freshhold.developer.iris-cloud.app/crunchco/index.html) on InterSystems Developer Cloud, sign in as `sam` / `sam` (limited demo account, data reset daily; see [Public demo](#quick-start)) | + |
| Implement an InterSystems Community Idea | [DPI-I-710](https://ideas.intersystems.com/ideas/DPI-I-710) Run IRIS BI from Streamlit: reusable `streamlit/iris_bi.py` (MDX, saved pivots, any saved dashboard over the IRIS BI REST API) and the Streamlit app for Sam ([section](#iris-bi-in-streamlit-community-idea-dpi-i-710)) | + |
| Find a Bug in Supply Chain Orchestrator | [#36](https://github.com/intersystems-community/sco-bug-reports/issues/36) Data API `POST /bulkupload` always answers 400; [#37](https://github.com/intersystems-community/sco-bug-reports/issues/37) `kpiissues` uses cube fact IDs as base-object IDs; [#58](https://github.com/intersystems-community/sco-bug-reports/issues/58) the guide's example body of `resolvescenarioanalysis` (`scenarioAnalysisId`) is refused, the API reference spells the field `scenarioanalysisId`; [#59](https://github.com/intersystems-community/sco-bug-reports/issues/59) with a larger `Run Issue Analysis` pool one workflow choice closes other issues. Also a confirmed workaround on [#33](https://github.com/intersystems-community/sco-bug-reports/issues/33#issuecomment-7476735271) (IPM on the SCO image) | + |
| Complete the Survey | Submitted by the author on 2026-12-07 | + |
| First Article on Developer Community | [Installing IPM on the Supply Chain Orchestrator Community image (and packaging an SCO app with it)](https://community.intersystems.com/post/installing-ipm-supply-chain-orchestrator-community-image-and-packaging-sco-app-it) | + |
| Second Article on Developer Community | [Building a Monday-morning brief on SCO: KPIs, Data Integration and Embedded Python](https://community.intersystems.com/post/building-monday-morning-brief-sco-kpis-data-integration-and-embedded-python) | + |
| Third Article on Developer Community | [What if? Scenario analysis in Supply Chain Orchestrator, step by step](https://community.intersystems.com/post/what-if-scenario-analysis-supply-chain-orchestrator-step-step). Not a listed bonus, just for sport | + |
| Video | [youtu.be/YYrn2_97tr0](https://youtu.be/YYrn2_97tr0), 3:19 | + |
