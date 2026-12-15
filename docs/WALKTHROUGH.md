# Sam's Monday, step by step

[Back to the README](../README.md)

The whole morning on the page, with screenshots, then the same morning on the official contest dataset.

This walk-through uses the default **Freshhold dataset** (three warehouses, real clock), screenshots of 12 and 14 December 2026. Its dates move with the clock, so the stock and order numbers stay about the same on every load, while dates and weather follow the real day. The official contest dataset's numbers are [below](#the-same-morning-on-the-official-contest-dataset).

1. **Sign in.** Open http://localhost:52773/crunchco/ and sign in with the SCO credentials, or as `sam` / `sam`: on the public demo and in Docker they are already filled in. Nothing is shown before that.

   <img src="screenshots/login.jpg" alt="Sign-in screen" width="480">
2. **Read Today.** One sentence and a ranked list: *"10 of 30 late store orders can ship today, 20 wait for stock (30,448 EUR); call Harvest Moon Foods first, its shipment due 12 Dec blocks 9 of them; 22% of stock can no longer ship; humidity peaks at 100% on 16 Dec."* Below it, six actions, each with a priority (Act now / Watch / OK) and the numbers behind it. Under the supplier, expiry, humidity and minimum-stock actions, SCO's options for the issue with the recommended one marked ([details](HOW-IT-WORKS.md#options-on-each-issue)); after a fresh load they appear as SCO works through its queue, about 5 minutes for all.

   <img src="screenshots/today-light.jpg" alt="Today brief, light theme" width="760">
3. **Compare the ways out.** Crunchy Potato Chips are under the minimum in Milano (200 of 260). SCO simulates each option on its own copy of the data ([scenario analysis](HOW-IT-WORKS.md#scenario-analysis-sco-scsam)): waiting is not feasible (nothing is on the way), a reorder takes 4.4 days and 622 EUR, moving stock from Rotterdam takes 2 days and 41 EUR and leaves Rotterdam above its own minimum: recommended.
4. **Act.** Pick an option (the recommended one is preselected), press **Called**, **Checked**, **Pulled** or **Decided** and confirm. SCO's workflow records the choice and closes the Issue, and the note, user and time are stored in its resolution note. Before the options are there, the same button just closes the Issue. The list refreshes.
5. **See what is on the way.** 38 supplier shipments, 15 late, with the last known position and the km left; pick one to see which store orders wait for it ([In transit](HOW-IT-WORKS.md#in-transit)).

   <img src="screenshots/in-transit.jpg" alt="A shipment picked on the map, with the 9 late store orders that wait for it" width="760">
6. **Pick a lot.** *Next to expire* lists lots first-expired-first-out. For one product, `GET /lots/next?item=CC-PRD-03` returns the lot to pack ([21-day rule](HOW-IT-WORKS.md#definitions-that-matter)) and why the others were skipped.

   <img src="screenshots/overview-dark.jpg" alt="Overview tiles and gauges, dark theme" width="760">
7. **Check suppliers.** Late rate, average delay and fill rate, as **delivered** and including what is **in transit**.

   <img src="screenshots/suppliers-fillrate.jpg" alt="Supplier late rate and fill rate, delivered and in transit" width="480">
8. **Look ahead at humidity.** Sensors in 12 zones (2 in alert here) and the live 72-hour Open-Meteo forecast of each warehouse. An SCO Issue is opened for a zone over its limit and for a damp spell; where no sensitive stock is at risk, the advice is to do nothing.

   <img src="screenshots/humidity-forecast.jpg" alt="Humidity of the last 24 hours in the zones of the three warehouses" width="480">
9. **Open the BI dashboard** (link in the page header): the SCO Analytics dashboard *Freshhold / Monday Morning* with the pivots behind the KPIs (screenshot: official contest dataset).

   <img src="screenshots/bi-dashboard.jpg" alt="IRIS BI dashboard Freshhold / Monday Morning" width="760">
10. **Open the user menu** (Sam's face, top right). It holds the time of the last update (the page refreshes by itself every 10 seconds; the dot on the face is green while that works, red when some data could not be loaded) and the dark / light switch.

   <img src="screenshots/user-menu.jpg" alt="User menu: last update, theme, Reset demo data, other people on the demo, Reset anyway" width="320">

   On the public demo it also has **Reset demo data**: Monday morning again, for everyone. It says when other people are using the demo; *Reset anyway* goes ahead all the same. After the confirmation a card at the top shows how far the server is, and the page stays usable while SCO prepares the options again ([rules and times](INSTALL.md#public-demo)).

   <img src="screenshots/reset-progress.jpg" alt="Card at the top of the page: preparing the options after a data reset" width="760">

## The same morning on the official contest dataset

Start the app with `FRESHHOLD_DATASET=official` (see [Datasets](INSTALL.md#datasets)); the business date is pinned to **Friday 11 December 2026**, so these numbers are the same on every run:

- Today: *"94 of 97 late store orders can ship today, 3 wait for stock (195 USD); call Cocoa Ridge Chocolatiers first, its shipment due 9 Dec blocks 3 of them; 54% of stock can no longer ship; humidity peaks at 98% on 14 Dec."* 8 expired lots to pull (5,091 units), 4 products below their minimum stock, all covered by shipments on the way.
- Next lot: `GET /lots/next?item=PART003`.
- Suppliers: on-time rate Cocoa Ridge 68%, North Pole 56%; fill rate Cocoa Ridge 91.4% delivered, 7.8% still on the road, 99.2% projected.
- Humidity: peak 98% on 14 Dec 07:00 UTC, a spell of 22 hours at or above 85% starting 14 Dec 02:00, with an SCO Issue listing the sensitive products.
