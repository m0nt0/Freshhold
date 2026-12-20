<p align="center"><img src="web/img/logo.png" alt="Freshhold" width="96"></p>

# Freshhold

**Try every choice before you make it.**

**TL;DR** Freshhold is Sam's Monday-morning brief for CrunchCo Distribution, built on InterSystems Supply Chain Orchestrator (SCO). It ranks what needs a decision today. For a late shipment or a product running low, SCO first tries each way out on its own copy of the data: wait, reorder or, for low stock, move units from another warehouse. Sam sees the days and the cost of each, picks one, and the choice becomes real in SCO: the issue is closed and a reorder creates the purchase order. A choice can be taken back with **Undo**: the order is deleted, the issue opens again and the undo stays on record. Install with `docker compose up -d --build`, or open the demo.

- **Try it online:** [freshhold.developer.iris-cloud.app/crunchco/index.html](https://freshhold.developer.iris-cloud.app/crunchco/index.html), user and password (**`sam` / `sam`**) are already filled in, just press *Sign in*. Want a fresh Monday morning? *Reset demo data* in the user menu, top right (the data is also reset every night at 03:00 UTC)
- **Demo video (3:00):** [Freshhold: Sam's Monday morning on YouTube](https://youtu.be/3NU1GutWDqU)
- **Open Exchange:** [openexchange.intersystems.com/package/Freshhold](https://openexchange.intersystems.com/package/Freshhold)

<img src="docs/screenshots/today-light.jpg" alt="Today: one sentence and a ranked list of actions, with the options from SCO" width="760">

## The problem, in Sam's words

> "It is December. Candy canes are late again and I find out when the pickers stand idle. Half my chocolate is a week from its date and nobody told me which pallet to pack first. And when a storm rolls in, the cookies next to the dock go stale before I even know it was damp."

Freshhold turns the data already in SCO into one ranked list of things to do. Everything it shows is a threshold (*fresh + threshold*): a supplier's on-time rate, the days a lot has left, the humidity at which cookies go soft.

## A three-minute tour

Open the [demo](https://freshhold.developer.iris-cloud.app/crunchco/index.html) and press *Sign in*. The demo is shared: if a card is already closed, press *Undo* next to it under *Done*, or use *Reset demo data* in the user menu for a whole new Monday (about 2 minutes, then the options come back over about 5 more).

1. **Read Today (30 seconds).** One sentence and a ranked list: who to call, what to unload, pack and pull, where the damp air arrives. Each action has a priority and the numbers behind it.
2. **Compare, then decide (1 minute).** Find *products are below the minimum stock* and look at **Crunchy Potato Chips**. SCO has tried the options: waiting is not feasible, a reorder and a move from Rotterdam each have their days and cost. Pick **Reorder from ...**, press **Decided**, then **Yes, create it**. *Done* shows the number of the purchase order, now in SCO. Nothing is sent to the supplier. Changed your mind? **Undo** deletes the order, opens the issue again and keeps a record of both.
3. **See what is on the way (1 minute).** In *In transit*, pick a late shipment on the map to see which store orders wait for it. Set *Simulated tracking* to 500x and watch the trips move.
4. **Pack the right lot (30 seconds).** In *Expiry*, the lot that expires first goes first, if it has at least 21 days left. The API also says why the other lots were skipped:

   ```bash
   curl -u sam:sam "https://freshhold.developer.iris-cloud.app/api/crunchco/v1/lots/next?item=CC-PRD-03"
   ```

In *Humidity*, a 72-hour forecast per warehouse and indoor sensors: an SCO Issue opens before the damp air arrives.

<img src="docs/screenshots/in-transit.jpg" alt="A late shipment picked on the map, with the 9 store orders that wait for it" width="600">

## What is interesting inside

- **Each option runs on its own copy of the data.** SCO's scenario analysis takes a snapshot per option, checks that it is possible (is the supplier active, does the other warehouse stay above its minimum) and measures days and cost. Code: [`SAM/Supply.cls`](https://github.com/m0nt0/Freshhold/blob/main/src/cls/CrunchCo/SAM/Supply.cls).
- **The answers are ready before Sam asks.** On the official dataset, 37 simulations took 320 seconds one at a time and 49 seconds eight at a time, and every run kept the numbers of its own shipment ([measures](https://github.com/m0nt0/Freshhold/blob/main/docs/HOW-IT-WORKS.md#scenario-analysis-sco-scsam)).
- **A choice is checked again before it is carried out.** If the data changed after Sam saw the option, no order is made. If SCO refuses the choice, the order is removed. Code: [`Brief.cls`](https://github.com/m0nt0/Freshhold/blob/main/src/cls/CrunchCo/Brief.cls).
- **No invented numbers.** A value missing from the data is shown as missing. Options for expired lots and humidity come from the same data, without a simulation.

<img src="docs/screenshots/overview-dark.jpg" alt="Overview: KPI tiles, on-time delivery, fill rate and stock by days to expiry, dark theme" width="760">

**Choose a theme** in the user menu: *System* (the default, it follows your device), *Light*, *Dark*, *Xmas* or *Nakatomi*. Xmas and Nakatomi add falling snow or paper, with an on/off button, and draw the shipments on the map as sleighs or couriers' vans and the warehouses as houses or lit towers. Nakatomi is a tribute to *Die Hard*, which is clearly an Xmas movie: scroll down to follow Hans along the tower, from John on the roof to the plaza. All drawings are our own cartoons; this is a fan tribute, not connected with or approved by the owners of the film.

<img src="docs/screenshots/theme-xmas.jpg" alt="The Xmas theme: green page, snow, sleighs on the map" width="370"> <img src="docs/screenshots/theme-nakatomi.jpg" alt="The Nakatomi theme: the tower beside the page, John with a Santa hat on the roof, Hans falling" width="370">

The full walk-through, with every screen and the numbers on the official contest dataset: [Sam's Monday, step by step](https://github.com/m0nt0/Freshhold/blob/main/docs/WALKTHROUGH.md).

## Quick start

Prerequisite: Docker with Compose.

```bash
git clone https://github.com/m0nt0/Freshhold.git
cd Freshhold
docker compose up -d --build
docker inspect -f '{{.State.Health.Status}}' crunchco-iris     # wait for: healthy
```

| Open | Address | Sign in |
|---|---|---|
| Freshhold | http://localhost:52773/crunchco/ | `_SYSTEM` / `SYS`, or the limited `sam` / `sam` |
| IRIS BI in Streamlit | http://localhost:8501 | none |
| Apache Superset | http://localhost:8088 | `admin` / `admin` |

After a fresh load SCO works through its queue: all the options are on the cards after about 5 minutes. Stop with `docker compose down`.

**Datasets.** The default is our own: three warehouses (Milano, Rotterdam, Lyon), indoor sensors, values generated by us, on the real clock. For the official contest dataset, pinned to 11 December 2026:

```bash
FRESHHOLD_DATASET=official docker compose up -d --build
```

**IPM.** `zpm "install freshhold"` in the `SC` namespace. The SCO image comes without IPM and needs a few steps first: [IPM install](https://github.com/m0nt0/Freshhold/blob/main/docs/INSTALL.md#ipm-install).

## Contest tasks

| Task | What Freshhold does | SCO features used |
|---|---|---|
| **1. Supplier performance KPI** | On-time rate per supplier, late rate, average delay, fill rate delivered and in transit | Analytics Cube, Business KPI, Issue Management |
| **2. Next-expiring lot API** | `GET /lots/next?item=`: the lot to pack next, with the 21-day rule and an optional pick plan | SCO inventory data, IRIS REST API, Issue Management |
| **3. Humidity alerts** | Hourly Open-Meteo forecast; an Issue opens at 85% with the peak, the spell and the products at risk | Data Integration, Business KPI, Issue Management |
| **4. Warehouse dashboard** | One page with the brief, KPIs, suppliers, lots, humidity and issues, plus an IRIS BI dashboard | Analytics Cube, Business KPI, Dashboard |
| **Beyond the tasks** | Options on each issue, simulated by SCO where the data allows it; simulated shipment tracking (a stand-in provider writes SCO's tracking objects, Freshhold dataset only); a reorder choice creates a purchase order in SCO through its data API | Issue Analysis, Scenario Analysis, Workflow, Data Integration |

The code behind each task: [How Freshhold works](https://github.com/m0nt0/Freshhold/blob/main/docs/HOW-IT-WORKS.md#contest-tasks).

## Documentation

| Document | What is in it |
|---|---|
| [Walk-through](https://github.com/m0nt0/Freshhold/blob/main/docs/WALKTHROUGH.md) | Sam's Monday screen by screen, on both datasets |
| [How it works](https://github.com/m0nt0/Freshhold/blob/main/docs/HOW-IT-WORKS.md) | Definitions of every number, issue options, scenario analysis, architecture |
| [API reference](https://github.com/m0nt0/Freshhold/blob/main/docs/API.md) | Every route with an example; also as [OpenAPI](https://github.com/m0nt0/Freshhold/blob/main/docs/openapi.yaml) |
| [BI dashboards](https://github.com/m0nt0/Freshhold/blob/main/docs/BI.md) | Streamlit, Tableau and Superset on IRIS |
| [Install, configure, test](https://github.com/m0nt0/Freshhold/blob/main/docs/INSTALL.md) | Datasets, public demo and its data reset, weather source, IPM, test suite |
| [Limitations](https://github.com/m0nt0/Freshhold/blob/main/docs/LIMITATIONS.md) | Known issues and SCO behaviour we work around |
| [Data sources and licenses](https://github.com/m0nt0/Freshhold/blob/main/docs/DATA-SOURCES.md) | Data, map, weather, font, tools |

## Bonus table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Freshhold dataset (the default): three warehouses, generator `src/data/generate.py`, data in `src/data/demo/`; the official contest dataset is an install option ([Quick start](https://github.com/m0nt0/Freshhold/blob/main/docs/INSTALL.md#datasets)) | + |
| Business Intelligence Visualization | Tableau dashboard *Freshhold - Monday Morning* connected live to IRIS over JDBC: `tableau/Freshhold-Monday-Morning.twb`, [how to open it, with screenshot](https://github.com/m0nt0/Freshhold/blob/main/docs/BI.md#tableau). Nice to have, not the proof of this bonus: IRIS BI dashboard *Freshhold / Monday Morning* on seven cubes: `src/cls/CrunchCo/BI/`; the same dashboard rendered in a Streamlit app: `streamlit/` ([IRIS BI in Streamlit](https://github.com/m0nt0/Freshhold/blob/main/docs/BI.md#iris-bi-in-streamlit-community-idea-dpi-i-710)); Apache Superset connected to IRIS over SQL with a six-chart dashboard: `superset/` ([External BI](https://github.com/m0nt0/Freshhold/blob/main/docs/BI.md#external-bi-apache-superset)) | + |
| Embedded Python | Loader, Today brief, expiry and lot picking, humidity rules, weather, cube helpers ([Architecture](https://github.com/m0nt0/Freshhold/blob/main/docs/HOW-IT-WORKS.md#architecture)) | + |
| Docker Container Usage | `docker compose up -d --build`, healthcheck: `Dockerfile`, `docker-compose.yml` | + |
| IPM Package Deployment | `module.xml` 1.6.0, install verified on the SCO image with 1.5.0 ([IPM install](https://github.com/m0nt0/Freshhold/blob/main/docs/INSTALL.md#ipm-install)) | + |
| Online Demo | [https://freshhold.developer.iris-cloud.app/crunchco/index.html](https://freshhold.developer.iris-cloud.app/crunchco/index.html) on InterSystems Developer Cloud, `sam` / `sam` already filled in (limited demo account, data reset daily or on request from the user menu; see [Public demo](https://github.com/m0nt0/Freshhold/blob/main/docs/INSTALL.md#public-demo)) | + |
| Implement an InterSystems Community Idea | [DPI-I-710](https://ideas.intersystems.com/ideas/DPI-I-710) Run IRIS BI from Streamlit: reusable `streamlit/iris_bi.py` (MDX, saved pivots, any saved dashboard over the IRIS BI REST API) and the Streamlit app for Sam ([section](https://github.com/m0nt0/Freshhold/blob/main/docs/BI.md#iris-bi-in-streamlit-community-idea-dpi-i-710)) | + |
| Find a Bug in Supply Chain Orchestrator | [#36](https://github.com/intersystems-community/sco-bug-reports/issues/36) Data API `POST /bulkupload` always answers 400; [#37](https://github.com/intersystems-community/sco-bug-reports/issues/37) `kpiissues` uses cube fact IDs as base-object IDs; [#58](https://github.com/intersystems-community/sco-bug-reports/issues/58) the guide's example body of `resolvescenarioanalysis` (`scenarioAnalysisId`) is refused, the API reference spells the field `scenarioanalysisId`; [#59](https://github.com/intersystems-community/sco-bug-reports/issues/59) with a larger `Run Issue Analysis` pool one workflow choice closes other issues. Also a confirmed workaround on [#33](https://github.com/intersystems-community/sco-bug-reports/issues/33#issuecomment-7476735271) (IPM on the SCO image) | + |
| Complete the Survey | Submitted by the author on 2026-12-07 | + |
| First Article on Developer Community | [Installing IPM on the Supply Chain Orchestrator Community image (and packaging an SCO app with it)](https://community.intersystems.com/post/installing-ipm-supply-chain-orchestrator-community-image-and-packaging-sco-app-it) | + |
| Second Article on Developer Community | [Building a Monday-morning brief on SCO: KPIs, Data Integration and Embedded Python](https://community.intersystems.com/post/building-monday-morning-brief-sco-kpis-data-integration-and-embedded-python) | + |
| Third Article on Developer Community | [What if? Scenario analysis in Supply Chain Orchestrator, step by step](https://community.intersystems.com/post/what-if-scenario-analysis-supply-chain-orchestrator-step-step). Not a listed bonus, just for sport | + |
| Video | [youtu.be/3NU1GutWDqU](https://youtu.be/3NU1GutWDqU), 3:00 | + |

## License

GNU General Public License v3.0, see [LICENSE](https://github.com/m0nt0/Freshhold/blob/main/LICENSE). Official dataset: MIT, © 2026 InterSystems Corporation. Map © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). Weather by [Open-Meteo.com](https://open-meteo.com/) (CC BY 4.0).
