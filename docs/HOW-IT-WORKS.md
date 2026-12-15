# How Freshhold works

[Back to the README](../README.md)

The contest tasks and the code behind each, the rules behind every number, the options SCO proposes, and the architecture.

## Contest tasks

| Task | What Freshhold does | SCO features used | Code |
|---|---|---|---|
| **1. Supplier performance KPI** | On-time rate per supplier from purchase orders and supply shipments (`SupplierOnTimeRate`, thresholds 90/80), plus late rate, average delay, fill rate (delivered vs in transit), inbound at risk. KPI issues name each late or at-risk shipment. | Analytics Cube, Business KPI (`scbi/v1/kpi/*`, `kpiissues`), Issue Management | `BI/SupplierDeliveryCube.cls`, `BI/FillRateCube.cls`, `src/kpi/Supplier*.json`, `API/Warehouse.cls` |
| **2. Next-expiring lot API** | `GET /lots/next?item=` returns the in-stock lot that expires next, skipping expired lots and lots expiring within 21 days; optional pick plan for a quantity. FEFO list and expiry summary; a daily task opens an Issue per expired or critical lot. | SCO inventory data (`SC.Data.ProductInventory`), IRIS REST API, Issue Management | `API/Inventory.cls`, `Inventory/Expiry.cls`, `Inventory/ExpiryAlert.cls` |
| **3. Humidity alerts** | Hourly Open-Meteo forecast for the warehouse coordinates is pulled by a production, the next-72-hour peak is a Business KPI, and a forecast at or above 85% opens an Issue with the peak, the spell and the products at risk. Closes below 75%. | Data Integration (Business Service, Process, Operation in SCO's own production), Business KPI `WarehouseHumidityPeak72h`, Issue Management | `Humidity/*.cls`, `Alert/HumidityService.cls`, `BI/HumidityCube.cls`, `src/kpi/WarehouseHumidityPeak72h.json` |
| **4. Warehouse dashboard** | One page: Today brief, KPI tiles (% expiring inventory, late store orders, revenue by gift basket, late deliveries, humidity, issues), suppliers, FEFO table, humidity chart, issues. Plus the Analytics dashboard. | Analytics Cube, Business KPI, Dashboard (DeepSee) | `web/`, `API/Today.cls`, `Brief.cls`, `BI/StockExpiryCube.cls`, `BI/OrderBookCube.cls`, `BI/RevenueCube.cls`, `BI/Dashboard.cls` |
| **Options on each issue** | For humidity, expiry and inbound-at-risk issues SCO runs its own Issue Analysis, with our process `CrunchCo.Issue.Advisor`: cause, impact, urgency and 2 action scenarios (cost, time, feasibility, one recommended). The Today card lists them ([details](#options-on-each-issue)). | Issue Management, Issue Analysis (action scenarios, `SC.Core.BP.IssueContext`), Business KPI `analysisService`, Data Integration (BPL in the production) | `Issue/Options.cls`, `Issue/Advisor.cls`, `API/Today.cls` |

KPIs of Task 4: `ExpiringInventoryPct` 53.98%, `LateSalesOrders` 97, `RevenueByProduct` 361,968.39 USD over 8 baskets.

## Contest requirements

- [x] Uses `intersystems/supplychainorchestrator-community:2026.1-1.7.3` (Dockerfile `ARG IMAGE`)
- [x] Open source on GitHub, GPL v3: https://github.com/m0nt0/Freshhold
- [x] Task 1: supplier on-time KPI (Analytics Cube, Business KPI)
- [x] Task 2: next-expiring lot API (`/lots/next`, IRIS REST)
- [x] Task 3: humidity alerts (Data Integration production, Business KPI, Issue Management)
- [x] Task 4: warehouse dashboard (Analytics Cube, Business KPI, Dashboard)
- [x] Works from a clean clone with `docker compose up -d --build`
- [x] Automated tests (`%UnitTest`)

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
- **Today priorities** (rules in `CrunchCo.Brief`, no score). *Act now*: a late shipment that holds back store orders that could otherwise ship; store orders that can be packed today; expired lots to pull; a humidity spell starting within 24 h where sensitive stock is. *Watch*: a spell 24-72 h ahead; stock that can no longer ship or lots expiring within 7 days; inbound shipments at risk while no order waits. *OK*: nothing to do in that area. Act now first, then by area.
- **Late sales order.** Status open or partly shipped, something still to ship (a line with ordered quantity above the sum of its `SalesShipmentLine.quantityShipped`), and its committed ship date (else requested) before asOf. Status alone is not trusted: an order counts as late only if something is still to ship (12 official orders keep a stale open/partly-shipped header although every line is shipped). Official: 97 (17 open, 80 partly shipped). The brief explodes them through the bill of materials over what is still unshipped, oldest committed date first, against lots with at least 21 days of life; an order is packed only if every component is covered, otherwise it waits and takes nothing.

## Options on each issue

SCO analyses an issue when the issue names a process. Freshhold names its own, `CrunchCo.Issue.Advisor` (a BPL in SCO's production), on the humidity issues (`processName` in the POST), on the expired lots (the ones the brief acts on), and on the `SupplierInboundAtRisk` KPI (`analysisService`, which SCO copies into every KPI issue). SCO's master task starts the analysis within about two minutes; the advisor asks `CrunchCo.Issue.Options` (Embedded Python) and writes the answer only through SCO's `IssueContext` methods (`createNewScenario`, `addScenarioToAnalysis`, `saveWorkflowAnalysisToIssue`). `GET /issues/{uid}/analysis` reads it back and the Today card shows it under the text, the recommended option marked.

**Sam decides, SCO records it.** After writing the options the advisor opens a workflow task (`CrunchCo.Issue.Decision`, an `EnsLib.Workflow.Operation`) and waits; the issue is in SCO status `workflow`. Sam picks an option on the card and confirms: `POST /issues/{uid}/close` with `option` calls SCO's `completeissueworkflow`, the advisor confirms with `WorkflowActionStatus`, and SCO closes the issue with the option in `actionTaken`. An option that is not feasible cannot be picked. Closing without an option still works and ends the task. When a new forecast changes an open humidity issue, Freshhold asks SCO for a new analysis, so the options follow the forecast. The choice is a record of the decision: Freshhold does not place orders or move stock.

Every number comes from the data. A value that is not there counts 0 and the text says "value not in the data". Nothing is estimated: no expedite fee, no markdown, no disposal cost. Moving stock inside the warehouse costs 0 and only counts as urgency.

| Issue | Option 1 | Option 2 | Recommended |
|---|---|---|---|
| Humidity (`CC-HUM-*`) | **Move the sensitive lots away from the dock.** cost 0; time = hours until the forecast spell starts (0 for sensor alerts) | **Do nothing.** amount = value at risk: the sensitive lots in stock there (quantity x unit cost) | 1; urgency 4 ("urgent") when the spell starts within 24 h, else 3 |
| Lot (`CC-EXP-*`) | **Use it first in the baskets.** cost 0 (the saved value is in the text); time = days left | **Withdraw the lot.** amount = lot value, already lost when the lot has expired (the card says "value lost"); time = days left | 1 if the lot is not expired and the demand plan x bill of materials uses it, net of lots expiring earlier, before expiry minus 21 days; else 2 |
| Inbound shipment at risk (`SupplierInboundAtRisk`) | **Call and wait for the shipment.** amount = value of the store orders it holds back; time = the longest of the supplier's median historical delay, the days already late and the ETA past the committed date | **Reorder from the most punctual other supplier that already delivered the main component.** cost = quantity x its unit cost; time = its median lead time (order date to arrival) | the one with fewer days of delay, 1 when no order waits or nobody else delivered it |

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

The Today card of the supplier and the description of the option "Call and wait for the shipment" repeat the figure ("Last known position in the data: 56 km from the warehouse"), and the advice does not change. Nothing is invented: no speed, no new ETA, no cost; a shipment without a mode says "mode not in the data" (55 of 110 on the official data; 30 Truck, 25 Rail), one without coordinates has null km. Nothing is written to SCO's tracking objects.

## Scenario analysis (SCO `scsam`)

Step-by-step article on the Developer Community: [What if? Scenario analysis in Supply Chain Orchestrator, step by step](https://community.intersystems.com/post/what-if-scenario-analysis-supply-chain-orchestrator-step-step).

Two kinds of issue are simulated with SCO's scenario analysis module (`scsam/v1`, template `FreshholdSupply`, `CrunchCo.SAM.Supply`): the shipments at risk (SCO's `SupplierInboundAtRisk`; 37 on the official data), and the products under their minimum stock (`CC-LOW-<warehouse>-<product>`, raised by `CrunchCo.Inventory.LowStockAlert`; 4 on the official data, 6 on the Freshhold dataset). Transformations: *wait* (for the shipment, or for what is on the way to the warehouse), *reorder from* each other supplier that already delivered the component, and *move from another warehouse* (one per warehouse that holds shippable stock of the product). They add a purchase order or only record the mode in the snapshot; nothing is applied. Validations: the supplier is active and has a lead time in the data; the giving warehouse stays at or above its own minimum (shippable stock only) and the data has the road (`RouteLeg`). Impacts: days and cost, from the data only (`Issue.Options` has the same definitions; the road's days come from `RouteLeg`, its cost per unit from `ShippingCost`; a missing cost counts 0 and the text says "value not in the data"). A rule class recommends fewer days, then lower cost. The move option exists only where the dataset has more than one warehouse with the product, so it never appears on the official dataset.

`CrunchCo.SAM.Sim.Sweep()` starts one run per issue (at load, daily with the expiry task, and from the Advisor) and keeps the finished numbers with their snapshot ids; the run stays *Complete*. The Advisor waits up to 60 s for the run of the issue it analyses (`Sim.Await`), then reads the stored numbers: the option text says "Days and cost from SCO's scenario analysis". After a clean load all of them show SCO's numbers (official data: 37 shipments and 4 low-stock products; Freshhold dataset: 25 and 6), and SCO's queue is empty about 5 minutes after the load. An issue whose run finished with nothing valid or failed (no supplier delivered the product, nothing on the way) shows the numbers of `Issue.Options`, which are the same by construction (the suite compares them).

**Sam's choice is what SCO records.** When Sam picks an option on the page, `Brief.CloseIssue` resolves the run (`resolvescenarioanalysis`, status *Resolved*, resolution = the snapshot of that option; SCO deletes the snapshots that were not chosen) after the issue is confirmed closed. Closing without an option, or an option with no snapshot, records nothing: the run stays *Complete* and SCO's `DeleteOldSnapshots` task (scheduled daily at 04:00 by `Sim.InstallCleanup`) removes its snapshots after 14 days. A failure while resolving never makes the close fail. The call action `CrunchCo.SAM.NoAction` places no order and writes nothing to `SC_Data` (the suite compares the order tables before and after, and checks that option 2 resolves with the reorder's snapshot).

Production settings: `Queue Scenario Analysis` polls every 5 s (default 30), `Run Scenario Analysis` has pool size 8. Measured on the 37 shipments, one run each, started together: pool 1: 320 s, 2: 191 s, 4: 98 s, 8: 49 s, 0 errors, and every run had the numbers of its own shipment (compared with `Issue.Options`, 37 of 37). Pool 16 was not measured. `Run Issue Analysis` and both queue services stay at pool 1 (a wider `Run Issue Analysis` mixes issues up, see [FINDINGS](datamodel/FINDINGS.md)). A resolved run keeps the tables of its chosen snapshot (about 12 tables).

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
 |                                       |-- humidity/*                        (status, forecast, readings, refresh)
 |                                       `-- demo/presence, demo/reset         (public demo: ask for a data reload)
 |
 |-- Production SC.Core.BP.SCDefaultProduction (our 7 items added by the Loader)
 |      WeatherService (Open-Meteo, hourly) --> Process --> IssueOperation --> HumidityService (rule) --> SCO Issue
 |      SensorService <-- POST /humidity/readings
 |      ResetService (every 5 s) --> task ResetTask --> Loader --> web/state.json (progress, read by the page)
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
