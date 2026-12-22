# Sam's Monday, step by step

[Back to the README](../README.md)

The whole morning on the page, with screenshots, then the same morning on the official contest dataset.

This walk-through uses the default **Freshhold dataset** (three warehouses, real clock), screenshots of 12 and 14 December 2026. Its dates move with the clock, so the stock and order numbers stay about the same on every load, while dates and weather follow the real day. The official contest dataset's numbers are [below](#the-same-morning-on-the-official-contest-dataset).

1. **Sign in.** Open http://localhost:52773/crunchco/ and sign in with the SCO credentials, or as `sam` / `sam`: on the public demo and in Docker they are already filled in. Nothing is shown before that.

   <img src="screenshots/login.jpg" alt="Sign-in screen" width="480">
2. **Read Today.** One sentence and a ranked list: *"10 of 30 late store orders can ship today, 20 wait for stock (30,448 EUR); call Harvest Moon Foods first, its shipment due 12 Dec blocks 9 of them; 22% of stock can no longer ship; humidity peaks at 100% on 16 Dec."* Below it, six actions, each with a priority (Act now / Watch / OK) and the numbers behind it. Under the supplier, expiry, humidity and minimum-stock actions, SCO's options for the issue with the recommended one marked ([details](HOW-IT-WORKS.md#options-on-each-issue)); after a fresh load they appear as SCO works through its queue, about 5 minutes for all. The card on late store orders is a list to pack, not an SCO issue, so it has no options: *See the orders to pack* opens it.

   <img src="screenshots/today-light.jpg" alt="Today brief, light theme" width="760">
3. **Compare the ways out.** Crunchy Potato Chips are under the minimum in Milano (200 of 260). SCO simulates each option on its own copy of the data ([scenario analysis](HOW-IT-WORKS.md#scenario-analysis-sco-scsam)): waiting is not feasible (nothing is on the way), a reorder takes 4.4 days and 622 EUR, moving stock from Rotterdam takes 2 days and 41 EUR and leaves Rotterdam above its own minimum: recommended.
4. **Act.** Pick an option (the recommended one is preselected), press **Called**, **Checked**, **Pulled** or **Decided** and answer **Yes** to the question, which names the item and the option ("Peanut Butter Cups lot LOT-1009: withdraw the lot?"). SCO's workflow records the choice and closes the Issue, and the note, user and time are stored in its resolution note. If you picked **Reorder from <supplier>**, the question says that this creates the purchase order in SCO and sends nothing to the supplier; *Done* then shows "Purchase order CC-PO-...". Before the options are there, the same button just closes the Issue. **Undo**, next to each line of *Done*, takes the decision back: the order is deleted, the Issue opens again, its options return after a few minutes, and the undone decision stays in the list, crossed out. The list refreshes.

   <img src="screenshots/confirm.jpg" alt="The question before an expired lot is withdrawn, with Cancel and Yes" width="760">
5. **See what is on the way.** 38 supplier shipments, 15 late, with the last known position and the km left; the icon on the map is the transport mode (truck, train, ship, plane); pick one to see which store orders wait for it ([In transit](HOW-IT-WORKS.md#in-transit)). On the Freshhold dataset the positions come from a **simulated** tracking provider: a truck is already at the dock (the Today card says *Unload*), and *Try it* under a picked shipment delays it 12 hours or brings it to the dock; the page updates within about 20 seconds. The menu *Simulated tracking* runs the trips at 100x, 200x or 500x, with a new position every 10 seconds: a truck drives at 60 km/h, stops halfway for customs clearance (the row says until when) and leaves in time for its expected arrival. The stop is part of the simulation: we added it so that the vehicles move at a realistic speed and still arrive on the date in the data.

   <img src="screenshots/in-transit.jpg" alt="A shipment picked on the map, with the 9 late store orders that wait for it" width="760">
6. **Pick a lot.** *Next to expire* lists lots first-expired-first-out. For one product, `GET /lots/next?item=CC-PRD-03` returns the lot to pack ([21-day rule](HOW-IT-WORKS.md#definitions-that-matter)) and why the others were skipped.

   <img src="screenshots/overview-dark.jpg" alt="Overview tiles and gauges, dark theme" width="760">
7. **Check suppliers.** Late rate, average delay and fill rate, as **delivered** and including what is **in transit**.

   <img src="screenshots/suppliers-fillrate.jpg" alt="Supplier late rate and fill rate, delivered and in transit" width="480">
8. **Look ahead at humidity.** Sensors in 12 zones (2 in alert here) and the live 72-hour Open-Meteo forecast of each warehouse. An SCO Issue is opened for a zone over its limit and for a damp spell; where no sensitive stock is at risk, the advice is to do nothing.

   <img src="screenshots/humidity-forecast.jpg" alt="Humidity of the last 24 hours in the zones of the three warehouses" width="480">
9. **Open the BI dashboard** (link in the page header): the SCO Analytics dashboard *Freshhold / Monday Morning* with the pivots behind the KPIs (screenshot: official contest dataset). IRIS asks you to sign in again, with the same credentials: the Analytics portal is kept behind IRIS's own login on purpose, not opened to anonymous visitors.

   <img src="screenshots/bi-dashboard.jpg" alt="IRIS BI dashboard Freshhold / Monday Morning" width="760">
10. **Open the user menu** (Sam's face, top right). It holds the time of the last update (the page refreshes by itself every 10 seconds; the dot on the face is green while that works, red when some data could not be loaded) and the **Theme** choice: *System* (the default, it follows the device, also when the device switches between light and dark), *Light*, *Dark*, *Xmas* and *Nakatomi*. The choice is kept in the browser.

   <img src="screenshots/user-menu.jpg" alt="User menu: last update, theme choice, Reset demo data, Sign out" width="320">

   The last two themes are for fun and keep every text and number as it is. **Xmas** has a green page, falling snow, a hat on the logo, a string of lights under the header and candy stripes on the distance bars; on the *In transit* map each shipment is a sleigh with Santa and a reindeer, looking towards its warehouse (a house with a snowy roof). A sleigh at the dock is parked beside the house with its gifts on the ground. **Nakatomi** is a tribute to *Die Hard*: the tower stands beside the page and scrolls with it, John is on the roof with a Santa hat, Hans gets darker as you scroll down until he is gone, and at the bottom there is Nakatomi Plaza (on narrow screens the tower stands behind the cards). It has a dark blue page, orange buttons, paper falling instead of snow, courier vans for the shipments and lit towers for the warehouses. The ring around each icon says the same as the dot colours of the other themes: light for on time, red for late, green for at the dock, and the table still says it in words. The *Snow* or *Falling paper* button in the menu switches the falling pieces off, and the choice is remembered. They also stop by themselves when the tab is hidden or the device asks for reduced motion.

   <img src="screenshots/theme-xmas.jpg" alt="The Xmas theme: green page, snow, sleighs on the map" width="760">

   <img src="screenshots/theme-nakatomi.jpg" alt="The Nakatomi theme: the tower beside the page, John with a Santa hat on the roof, Hans falling" width="760">

   <img src="screenshots/theme-nakatomi-plaza.jpg" alt="The end of the page in the Nakatomi theme: Nakatomi Plaza and a Die Hard cinema sign" width="760">

   On the public demo it also has **Reset demo data**: Monday morning again, for everyone. It says when other people are using the demo; *Reset anyway* goes ahead all the same. After the confirmation a card at the top shows how far the server is, and the page stays usable while SCO prepares the options again ([rules and times](INSTALL.md#public-demo)).

   <img src="screenshots/reset-progress.jpg" alt="Card at the top of the page: preparing the options after a data reset" width="760">

## The same morning on the official contest dataset

Start the app with `FRESHHOLD_DATASET=official` (see [Datasets](INSTALL.md#datasets)); the business date is pinned to **Friday 11 December 2026**, so these numbers are the same on every run:

- Today: *"94 of 97 late store orders can ship today, 3 wait for stock (195 USD); call Cocoa Ridge Chocolatiers first, its shipment due 9 Dec blocks 3 of them; 54% of stock can no longer ship; humidity peaks at 98% on 14 Dec."* 8 expired lots to pull (5,091 units), 4 products below their minimum stock, all covered by shipments on the way.
- Next lot: `GET /lots/next?item=PART003`.
- Suppliers: on-time rate Cocoa Ridge 68%, North Pole 56%; fill rate Cocoa Ridge 91.4% delivered, 7.8% still on the road, 99.2% projected.
- Humidity: peak 98% on 14 Dec 07:00 UTC, a spell of 22 hours at or above 85% starting 14 Dec 02:00, with an SCO Issue listing the sensitive products.
