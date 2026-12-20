# API reference

[Back to the README](../README.md)

The Freshhold API with an example for every route, and the SCO APIs behind it.

Base `http://localhost:52773/api/crunchco/v1`, Basic auth (no credentials gives 401). Full spec: [`docs/openapi.yaml`](openapi.yaml), 19 operations, one per route below. Every example was run against the official dataset; output is trimmed.

```bash
A="curl -s -u _SYSTEM:SYS"; B=http://localhost:52773/api/crunchco/v1; S=http://localhost:52773/api/SC
```

Every row that names a lot, shipment or order carries a readable `label`; ids stay in the JSON (`order`, `shipment`, `inventoryId`, `issueId`) for tooltips and calls.

**`GET /shipments/in-transit[?warehouse=uid]`**: supplier shipments not yet arrived at the data's date: `uid`, `supplier`, `warehouseId`, `warehouse`, `origin` `{name, city, latitude, longitude}`, `destination` and `latestCoordinate` `{latitude, longitude}`, `kmLeft` and `kmTotal` (straight line), `transportMode` (null when the data has none), `promised`, `late`, `daysLate`, `eta`, `components[]`, `issueId` (the open issue of the shipment, if any), `nearlyThere` (under 50 km), `tracking`. `eta` is the updated ETA (`updatedEta`) when there is one. `tracking` is `null` without tracking (always, on the official dataset), else `{provider, simulated, status (Active|Closed), updated, eta, atDock, message, milestones: [{code, text, at}]}` with UTC ISO times; `message` is what the provider says now ("On the way", "Customs clearance until 17 Dec 08:00", "Delayed: ..."); `atDock` means the provider reports the truck at the dock, the shipment is not received. Late first, then `kmLeft` ascending (null last). 404 for an unknown warehouse.

**`POST /shipments/:uid/simulate`** (Freshhold dataset): body `{"event": "delay"}` (the vehicle stands for 12 hours, the ETA slips by as much) or `{"event": "arrive"}` (at the dock now). Answers 202 once the event is saved; the production's tracking service sends it to SCO within about 10 seconds. 400 invalid body or event, 404 unknown shipment, a shipment of another tracking provider, or the official dataset, 409 already at the dock, an event still waiting, or 3 delays already, 503 while the data reloads. Needs no SCO role: it only saves a `CrunchCo.Data.TrackingEvent`.

**`POST /tracking/speed`** (Freshhold dataset): body `{"speed": 100}`, one of 1, 100, 200, 500: how many times faster than real time the simulated shipments move, for everybody, for 30 minutes, 10 at 500x (then 1x again). Answers 200 with `{speed, speeds, now, simulated, updated}` (UTC ISO: server time, simulated time, last round sent to SCO), the same object as `tracking` in `GET /page`. 400 another value, 404 the official dataset, 503 while the data reloads.
```bash
$A "$B/shipments/in-transit" | head -c 400
```

**`GET /brief[?warehouse=uid]`**: the Today brief. `actions[]` = `{priority, area, title, detail, ref, actions:[{label, issueId, target, note}]}`; `lateOrders` holds the allocation (`packNow`, `waiting`, `pack[]`, `wait[]`, `blocking[]` with the inbound shipment). `done[]` lists the issues closed from the page (note, user, time, and `order` when the choice created a purchase order): what they are about is left out of the cards and the next one takes its place, while orders and stock stay what the data says. `undone[]` lists the last 5 decisions taken back (`issueId`, `note`, `user`, `at`, `undoneBy`, `undoneAt`, and `order` when a purchase order was deleted). The page moves an action to *Done* at once and shows "saving in SCO" until SCO has closed the issue (5 to 10 s: SCO checks every 5 s).
```bash
$A $B/brief
```
```json
{"headline":"Friday 11 Dec: 94 of 97 late store orders can ship today, 3 wait for stock (195 USD); call Cocoa Ridge Chocolatiers first, its shipment due 9 Dec blocks 3 of them; 54% of stock can no longer ship; humidity peaks at 98% on 14 Dec.",
 "actions":[{"priority":"act-now","area":"supplier","title":"Call Cocoa Ridge Chocolatiers first: its shipment due 9 Dec is 2 days late","detail":"It blocks 3 of the 3 late store orders that wait for stock; it carries Candy Canes (12 ct) 440, Peppermint Bark (8 oz) 370, Chocolate Covered Pretzels (8 oz) 60. Ask for a delivery time today.","actions":[{"label":"Called","issueId":"6DB5391E-...","target":"Cocoa Ridge Chocolatiers, due 9 Dec (2 d late) - Candy Canes (12 ct) 440 (+2 items)","note":"Called Cocoa Ridge Chocolatiers about its shipment due 9 Dec"}]}, ...],
 "lateOrders":{"total":97,"packNow":94,"waiting":3,"valueWaiting":194.96,"currency":"USD","pack":[{"label":"Hearthside Gifts, ship by 5 Dec, 40 USD", ...}], "blocking":[{"name":"Candy Canes (12 ct)","orders":3,"shortQty":8,"inbound":{"supplier":"Cocoa Ridge Chocolatiers","dueLabel":"9 Dec","daysLate":2,"covers":true, ...}}]}}
```

`options` holds the analysis of every issue the actions are about, by issue id, in the form of the next route.

**`GET /page[?warehouse=uid]`**: everything the page shows besides the brief, in one answer: what the single routes below answer, plus the open issues and the KPI thresholds. A part that fails is left out and its message is in `errors`.
```bash
$A $B/page | head -c 400
```

**`GET /issues/{uid}/analysis`**: the options SCO's Issue Analysis wrote for the issue (its latest run): `{issueId, analysisStatus, cause, impact, recommendation, urgency, updated, options:[{number, name, description, costImpact, timeImpact, feasibility, recommended, order}]}`; `404` until SCO has analysed it. `order` is true on the option whose confirmation creates a purchase order in SCO (the feasible *Reorder from <supplier>*). `timeImpact` is hours for humidity, days otherwise. It reads `latestAnalysis` of SCO's own `GET scdata/v1/issues/{uid}`.

**`POST /issues/{uid}/reopen`** (no body): takes back a close made from the page. It deletes the purchase order the choice had created, sets the same SCO issue to `open` through SCO's data API, records the undone decision in `CrunchCo_Data.UndoneDecision` and asks SCO for a new analysis, so the options come back after a few minutes. The answer has `orderRemoved` when there was an order. `404` unknown, `409` not closed from the page, being changed by another request, or a newer open issue about the same thing; `502` SCO did not delete the order or did not open the issue (it stays closed: try again).
```bash
$A -X POST $B/issues/CC-EXP-e8df585d-7a65-4cfa-8c0c-ad79a49d7bdd/reopen
```

**`POST /issues/{uid}/close`** (body `{"note":"...","option":1}`, both optional, note max 200 characters): with `option` it sends the choice to SCO's workflow (`scbi/v1/completeissueworkflow`), which closes the Issue; without, it just closes it (`scbi/v1/closeissue`). The note goes to `resolutionNote` with the user and the time. `404` unknown, `409` not open, not waiting for a choice, being closed by another request, or (reorder) the data changed since SCO prepared the option, `400` bad body or unknown option.

The feasible *Reorder from <supplier>* option on a shipment or a low stock issue also creates a purchase order in SCO, through its data API (`purchaseorders`, `purchaseorderlines`), before the choice is sent: number `CC-PO-` + the issue uid, one line `-L1`, so the same reorder cannot be created twice. The server works out supplier, product, quantity, warehouse, cost and dates from the data (the browser sends only `option`); the answer then has `order` with the number. An unknown cost or lead time is left out, never 0. If SCO refuses the choice, or the order cannot be made, no order is left and the answer is `502`; if SCO took the choice but has not closed the issue yet (`502` after the wait), the order stays. Nothing is sent to the supplier. A data reload removes these orders.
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

**`GET /lots/next?item=<product uid or exact name>`** (optional `asOf` YYYY-MM-DD, `minDays` 0-365 default 21, `warehouse`, `quantity`): the lot to pack next ([21-day rule](HOW-IT-WORKS.md#definitions-that-matter)). With `quantity` the answer adds a `pickPlan` and the `shortfall`. `400` invalid parameters, `404` unknown item or warehouse.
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

**`POST /demo/presence`** and **`POST /demo/reset`**: the public demo only (`FRESHHOLD_DAILY_RESET=1`, otherwise `404`). `tab` is a random UUID of the browser tab (`400` if it is not one). Presence says the tab is in use now and counts the others; a tab silent for 45 seconds is forgotten. Reset asks for the data to be reloaded: `202` when accepted; `409` with the reason while a reload is in progress, when other tabs are in use, or within 15 minutes of the last reload. `"force": true` skips the last two. Progress is in `/crunchco/state.json`, no login: `phase` is `starting`, `data`, `options`, `ready` or `failed`. During `data`, the calls that write answer `503`. Rules and times: [Public demo](INSTALL.md#public-demo).
```bash
T='{"tab":"11111111-1111-4111-8111-111111111111"}'
$A -X POST $B/demo/presence -H 'Content-Type: application/json' -d "$T"   # {"active": 2, "others": 1}
$A -X POST $B/demo/reset -H 'Content-Type: application/json' -d "$T"      # {"error":"1 other person is using the demo.","others":1}   (409)
curl -s http://localhost:52773/crunchco/state.json
# {"demo": true, "canReset": true, "phase": "options", "step": "Preparing the options", "n": 12, "of": 48, "updatedAt": "2026-12-14T14:19:04Z"}
```

## SCO APIs behind the page (`/api/SC`)

The page asks only Freshhold's API, which reads the KPIs from SCO and keeps each answer until the cubes or a KPI definition change. `GET /sco/<path>` reads them directly (a read-only pass-through that accepts exactly `scdata/v1/issues`, `supplyshipments`, `suppliers`, `scbi/v1/kpi/values/<KPI>` and `scbi/v1/kpi/definitions/<KPI>`, and answers 403 to anything else), so the demo account needs no SCO API role: SCO's analytics role, required for `scbi`, can also delete KPI definitions.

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
