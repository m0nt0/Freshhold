"""Deterministic CrunchCo demo data generator (stdlib only, fixed seed). Run: python3 generate.py (writes demo/*.json)
All timestamps are relative to ANCHOR; Loader shifts them at load time so ANCHOR maps to 'now'
(rounded to the hour). Hence "expires in 5 days" / "live humidity excursion" stay true on any day."""
import json, random, os
from datetime import datetime, timedelta
random.seed(42)
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "demo")
ANCHOR = datetime(2026, 12, 6, 12, 0, 0)
F = "%Y-%m-%dT%H:%M:%SZ"
def t(dt): return dt.strftime(F)
out = {}
def put(name, rows): out[name] = rows

rng2 = random.Random(7)  # warehouse spread only: keeps the main stream (and the Milano data) unchanged
WH = [("CC-WH", "Milano DC", "Milano", "IT"), ("CC-WH-RTM", "Rotterdam Hub", "Rotterdam", "NL"),
      ("CC-WH-LYO", "Lyon Fresh", "Lyon", "FR")]
# (zone code, name, max humidity, warehouse uid); the zone uid is CC-LOC-<code>
zones = [("DRYA", "Dry Storage A", 55, "CC-WH"), ("DRYB", "Dry Storage B", 55, "CC-WH"), ("COLD", "Cold Room", 85, "CC-WH"),
         ("SNCK", "Ambient Snacks", 50, "CC-WH"), ("DOCK", "Loading Dock", 70, "CC-WH"),
         ("RTM-DRY", "Rotterdam Dry Store", 55, "CC-WH-RTM"), ("RTM-COLD", "Rotterdam Cold Store", 85, "CC-WH-RTM"),
         ("RTM-SNCK", "Rotterdam Snack Hall", 50, "CC-WH-RTM"), ("RTM-DOCK", "Rotterdam Quay", 70, "CC-WH-RTM"),
         ("LYO-DRY", "Lyon Dry Cellar", 55, "CC-WH-LYO"), ("LYO-COLD", "Lyon Cold Chamber", 85, "CC-WH-LYO"),
         ("LYO-AMB", "Lyon Ambient Hall", 50, "CC-WH-LYO")]
COORD = {"CC-WH": (45.4642, 9.19), "CC-WH-RTM": (51.9244, 4.4777), "CC-WH-LYO": (45.764, 4.8357)}  # weather lookup (Open-Meteo)
locs = [{"uid": u, "name": n, "type": "warehouse", "status": "active", "city": c, "country": k, "latitude": COORD[u][0], "longitude": COORD[u][1]} for u, n, c, k in WH]
city = {u: (c, k) for u, n, c, k in WH}
for c, n, mh, w in zones:
    locs.append({"uid": "CC-LOC-" + c, "name": n, "type": "zone", "status": "active", "city": city[w][0],
                 "country": city[w][1], "region": w, "maxHumidity": mh})
put("locations", locs)

# behaviour: (name, on_time_prob, max_delay_days, short_prob)
sup = [("Golden Grain Mills", 0.97, 1, 0), ("Pure Peak Dairy", 0.95, 1, 0),
       ("Sunny Fields Co", 0.75, 3, 0), ("Harvest Moon Foods", 0.70, 3, 0), ("Bay Spice Traders", 0.72, 4, 0),
       ("SlowBoat Imports", 0.20, 7, 0), ("Tortoise Snacks Ltd", 0.15, 6, 0),
       ("ShortCut Packaging Foods", 0.85, 1, 0.6)]
S = [{"uid": "CC-SUP-%02d" % (i + 1), "name": s[0], "status": "active"} for i, s in enumerate(sup)]
put("suppliers", S)

names = ["Crunchy Potato Chips", "Sea Salt Pretzels", "Cheddar Puffs", "Honey Granola Bar", "Roasted Almonds",
         "Cashew Mix", "Spicy Corn Nuts", "Rice Crackers", "Trail Mix", "Peanut Butter Cups", "Dark Choc Cookies",
         "Oat Crunch Cereal", "Veggie Straws", "Popcorn Butter", "Popcorn Caramel", "Kale Chips", "Apple Chips",
         "Banana Chips", "Coconut Clusters", "Sesame Sticks", "Tortilla Chips", "Salsa Dip", "Hummus Cup",
         "Greek Yogurt Pot", "Cheese Sticks", "Beef Jerky", "Turkey Jerky", "Protein Crisps", "Muesli Bar",
         "Fruit Leather", "Dried Mango", "Raisin Box", "Pistachios", "Hazelnut Spread", "Crispbread",
         "Breadsticks", "Wasabi Peas", "Seaweed Snack", "Lentil Chips", "Energy Bites"]
cats = ["Chips", "Nuts", "Bars", "Dairy", "Dried Fruit", "Cereal", "Meat Snacks", "Dips"]
P = []
for i, n in enumerate(names):
    cold = n in ("Salsa Dip", "Hummus Cup", "Greek Yogurt Pot", "Cheese Sticks")
    P.append({"uid": "CC-PRD-%02d" % (i + 1), "name": n, "productCategory": cats[i % 8], "productBrand": "CrunchCo",
              "type": "finished good", "status": "active", "defaultUom": "case", "shelfLife": 90 if cold else 270,
              "shelfLifeUom": "day"})
put("products", P)
cold_ids = {p["uid"] for p in P if p["name"] in ("Salsa Dip", "Hummus Cup", "Greek Yogurt Pot", "Cheese Sticks")}

PS = []; by_sup = {s["uid"]: [] for s in S}
for i, p in enumerate(P):
    ss = {i % 8, (i * 3 + 1) % 8}
    for j in sorted(ss):
        sid = S[j]["uid"]; by_sup[sid].append(p["uid"])
        PS.append({"uid": "CC-PS-%s-%s" % (p["uid"][-2:], sid[-2:]), "productId": p["uid"], "supplierId": sid,
                   "leadTime": random.choice([3, 5, 7, 10]), "leadTimeUnit": "day", "unitPrice": round(random.uniform(4, 30), 2),
                   "currency": "EUR"})
put("productsuppliers", PS)

PO, POL, SH, SHL = [], [], [], []
sids = [s["uid"] for s in S]
for n in range(1, 201):
    sid = sids[random.choice([0, 1, 2, 2, 3, 3, 4, 5, 5, 6, 6, 7, 7, 0, 4, 1])] if n > 1 else sids[0]
    sj = sids.index(sid); _, ontime, maxd, shortp = sup[sj]
    placed = ANCHOR - timedelta(days=180 * (1 - (n - 1) / 200.0) + random.random(), hours=random.randint(0, 8))
    if n > 195: placed = ANCHOR - timedelta(days=random.randint(1, 3))  # recent => in transit
    lead = random.choice([3, 5, 7, 10])
    commit = placed + timedelta(days=lead)
    wh = rng2.choices([w[0] for w in WH], [55, 25, 20])[0]
    poid = "CC-PO-%03d" % n
    PO.append({"uid": poid, "supplierId": sid, "orderStatus": "open", "type": "purchase", "orderPlacedDate": t(placed),
               "requestedDeliveryDate": t(commit), "committedDeliveryDate": t(commit), "shipToLocationId": wh,
               "orderCurrency": "EUR"})
    transit = commit > ANCHOR
    if random.random() < ontime: delay = timedelta(hours=-random.randint(0, 20))
    else: delay = timedelta(days=random.randint(1, maxd), hours=random.randint(0, 12))
    # per-warehouse reliability on top of the supplier persona: Rotterdam worse, Lyon better
    if wh == "CC-WH-RTM" and delay <= timedelta(0) and rng2.random() < 0.15: delay = timedelta(days=rng2.randint(1, 3), hours=rng2.randint(0, 12))
    if wh == "CC-WH-LYO" and delay > timedelta(0) and rng2.random() < 0.5: delay = timedelta(hours=-rng2.randint(0, 20))
    actual = commit + delay
    if actual > ANCHOR: transit = True
    shid = "CC-SH-%03d" % n
    SH.append({"uid": shid, "supplierId": sid, "purchaseOrder": poid, "type": "inbound", "destinationLocationId": wh, "requestedTimeOfArrival": t(commit),
               "committedTimeOfArrival": t(commit), "actualShipDate": t(placed + timedelta(days=1)),
               "status": "InTransit" if transit else "Delivered"})
    if not transit:
        SH[-1]["actualTimeOfArrival"] = t(actual); SH[-1]["deliveredDateTime"] = t(actual)
        SH[-1]["hoursDelayed"] = max(0, round((actual - commit).total_seconds() / 3600, 1))
    for k, pid in enumerate(random.sample(by_sup[sid], min(len(by_sup[sid]), random.randint(1, 3))), 1):
        q = random.choice([20, 40, 60, 100, 150, 200])
        polid = "%s-L%d" % (poid, k)
        POL.append({"uid": polid, "lineNumber": str(k), "purchaseOrderId": poid, "productId": pid, "quantity": q,
                    "unitOfMeasure": "case", "requestedDeliveryDate": t(commit), "shipToLocationId": wh, "status": "open"})
        qs = q
        if random.random() < shortp: qs = int(q * random.uniform(0.5, 0.85))
        SHL.append({"uid": "%s-L%d" % (shid, k), "lineNumber": str(k), "supplyShipmentId": shid, "purchaseOrderId": poid,
                    "purchaseOrderLineId": polid, "purchaseOrderLineNumber": str(k), "productId": pid, "quantityShipped": qs})
put("purchaseorders", PO); put("purchaseorderlines", POL); put("supplyshipments", SH); put("supplyshipmentlines", SHL)

INV = []
dz = ["CC-LOC-DRYA", "CC-LOC-DRYB", "CC-LOC-SNCK"]
for i in range(150):
    p = P[i % 40]["uid"]
    z = "CC-LOC-COLD" if p in cold_ids else random.choice(dz)
    w = ["CC-WH"] * 6 + ["CC-WH-RTM"] * 2 + ["CC-WH-LYO"] * 2  # by lot index, so every expiry bucket hits every warehouse
    w = w[i % 10]
    if w != "CC-WH":
        mine = [c for c, n, mh, zw in zones if zw == w]
        z = "CC-LOC-" + (rng2.choice([c for c in mine if "COLD" in c]) if p in cold_ids
                         else rng2.choice([c for c in mine if "COLD" not in c and "DOCK" not in c]))
    if i < 12: d = -random.randint(1, 40)
    elif i < 27: d = random.randint(1, 7)
    elif i < 52: d = random.randint(8, 30)
    else: d = random.randint(31, 300)
    q = random.choice([10, 24, 48, 80, 120, 200])
    if i in (60, 75, 90, 105, 120, 140): q = 0
    INV.append({"uid": "CC-INV-%03d" % (i + 1), "productId": p, "siteLocationId": z, "lotNumber": "LOT-%04d" % (1000 + i),
                "expirationDate": t(ANCHOR + timedelta(days=d)), "quantity": q, "quantityUom": "case", "status": "available",
                "locationNumber": "B%02d" % random.randint(1, 40)})
put("productinventories", INV)

# Sales side (own RNG: the streams above, and so the supply/inventory data, stay unchanged).
# Gift baskets are made of our products (BOM); customers order baskets. Against the business date (ANCHOR = now after
# the loader's shift) some orders are late (committed delivery passed, still open), some are open, the rest closed.
rng3 = random.Random(11)
basket_names = ["Movie Night Basket", "Savory Crunch Basket", "Nutty Deluxe Basket", "Sweet and Salty Basket", "Healthy Snacker Basket", "Party Mix Basket"]
price = [24.9, 29.9, 39.9, 34.9, 27.9, 44.9]
baskets = [{"uid": "CC-BSK-%02d" % (i + 1), "name": n, "productCategory": "Gift Basket", "productBrand": "CrunchCo", "type": "finished good",
            "status": "active", "defaultUom": "each"} for i, n in enumerate(basket_names)]
BOM = []
for b in baskets:
    for k, item in enumerate(rng3.sample(P[:24], rng3.randint(3, 5)), 1):
        BOM.append({"uid": "%s-%d" % (b["uid"].replace("BSK", "BOM"), k), "productId": b["uid"], "itemId": item["uid"],
                    "quantity": rng3.randint(1, 3), "unitOfMeasure": "each", "isAlternate": False})
put("boms", BOM)
cust = ["Corner Market", "Northside Grocers", "Giftbox Online", "Hilltop Deli", "City Fresh Foods", "Harbor Supermarket", "Greenfield Stores", "Festive Hampers Co"]
C = [{"uid": "CC-CUST-%02d" % (i + 1), "name": n, "type": "ecommerce" if "Online" in n or "Hampers" in n else "retailer", "status": "active"} for i, n in enumerate(cust)]
put("customers", C)
SO, SOL = [], []
for n in range(1, 301):
    placed = ANCHOR - timedelta(days=rng3.uniform(0, 25), hours=rng3.randint(0, 8))
    commit = placed + timedelta(days=rng3.randint(4, 40), hours=rng3.randint(0, 10))
    late = commit < ANCHOR
    state = "closed" if late and rng3.random() < 0.8 else "open"  # open + commit in the past = late
    soid = "CC-SO-%03d" % n
    total = 0
    for k, bi in enumerate(rng3.sample(range(len(baskets)), rng3.randint(1, 3)), 1):
        q = rng3.choice([5, 10, 20, 40, 60])
        v = round(q * price[bi], 2); total += v
        SOL.append({"uid": "%s-L%d" % (soid, k), "salesOrderId": soid, "lineNumber": str(k), "productId": baskets[bi]["uid"], "quantity": q,
                    "unitOfMeasure": "each", "value": v, "valueCurrency": "EUR", "status": state})
    SO.append({"uid": soid, "customerId": rng3.choice(C)["uid"], "orderStatus": state, "orderPlacedDate": t(placed),
               "requestedShipDate": t(commit - timedelta(days=2)), "committedShipDate": t(commit - timedelta(days=2)),
               "requestedDeliveryDate": t(commit - timedelta(days=rng3.randint(0, 2))), "committedDeliveryDate": t(commit),
               "orderValue": round(total, 2), "orderCurrency": "EUR"})
put("salesorders", SO); put("salesorderlines", SOL)
put("products", P + baskets)

for k, v in out.items():
    json.dump(v, open(os.path.join(OUT, k + ".json"), "w"), indent=0)

# humidity: hourly for 30 days ending at ANCHOR; excursions (zone, hours-before-anchor start, length)
exc = {("DRYA", 4): 5, ("DRYB", 20 * 24): 6, ("COLD", 9 * 24 + 3): 4,  # DRYA: live (ends at anchor)
       ("RTM-DRY", 3): 4, ("RTM-SNCK", 11 * 24): 5,  # RTM-DRY live, RTM-SNCK past
       ("LYO-AMB", 6 * 24 + 5): 5}  # past only
H = []
for c, n, mh, w in zones:
    base = mh - 8 if "COLD" in c else mh - 12
    for h in range(30 * 24, -1, -1):
        v = base + random.uniform(-4, 4); tmp = (4 if "COLD" in c else 20) + random.uniform(-1.5, 1.5)
        for (zc, start), ln in exc.items():
            if zc == c and start - ln < h <= start: v = mh + 4 + random.uniform(0, 8)
        H.append({"location": "CC-LOC-" + c, "sensorId": "SNS-" + c, "ts": t(ANCHOR - timedelta(hours=h)),
                  "relativeHumidity": round(v, 1), "temperature": round(tmp, 1)})
json.dump(H, open(os.path.join(OUT, "humidity.json"), "w"), separators=(",", ":"))
print({k: len(v) for k, v in out.items()}, len(H))
