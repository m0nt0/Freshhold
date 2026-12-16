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

# ---- Part 2 (own RNG, so nothing above changes): values, supplier places, positions, minimum stock, demand plan, products in more than one warehouse.
# Every number below is generated by us (this is our dataset, not the contest's) and the README says so.
import math
rng4 = random.Random(23)
ups = {(r["productId"], r["supplierId"]): r["unitPrice"] for r in PS}
po_sup = {r["uid"]: r["supplierId"] for r in PO}
for r in POL:  # value = quantity x the unit price of the product at that supplier
    r["value"] = round(r["quantity"] * ups[(r["productId"], po_sup[r["purchaseOrderId"]])], 2); r["valueCurrency"] = "EUR"
places = [("Bologna", "IT", 44.4949, 11.3426), ("Bolzano", "IT", 46.4983, 11.3548), ("Valencia", "ES", 39.4699, -0.3763), ("Hamburg", "DE", 53.5511, 9.9937),
          ("Marseille", "FR", 43.2965, 5.3698), ("Shanghai", "CN", 31.2304, 121.4737), ("Gdansk", "PL", 54.352, 18.6466), ("Antwerp", "BE", 51.2194, 4.4025)]
sup_loc = {}
for s, (c, k, la, lo) in zip(S, places):
    sup_loc[s["uid"]] = "CC-SUPLOC-" + s["uid"][-2:]
    locs.append({"uid": sup_loc[s["uid"]], "name": s["name"] + " (" + c + ")", "type": "supplier", "status": "active", "city": c, "country": k, "latitude": la, "longitude": lo})
wh_pt = {u: COORD[u] for u in COORD}
sup_pt = {s["uid"]: (p[2], p[3]) for s, p in zip(S, places)}
def km(a, b):
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 6371.0 * 2 * math.asin(math.sqrt(h))
def mode_for(d, sup_idx):
    if d < 700: return "TRUCK"
    if d < 2200: return rng4.choice(["TRUCK", "RAIL", "RAIL"])
    return "SEA" if sup_idx == 5 else "AIR"
def where(sid, wh, f):
    a, b = sup_pt[sid], wh_pt[wh]
    return "%.4f,%.4f" % (a[0] + (b[0] - a[0]) * f + rng4.uniform(-0.05, 0.05), a[1] + (b[1] - a[1]) * f + rng4.uniform(-0.05, 0.05))
pol_by = {}
for r in POL: pol_by.setdefault(r["purchaseOrderId"], []).append(r)
for r in SH:  # every shipment starts at its supplier's place; the ones on the way have a last known position, and most a mode
    r["originLocationId"] = sup_loc[r["supplierId"]]
    if r["status"] == "InTransit":
        f = rng4.uniform(0.15, 0.9)
        r["latestCoordinate"] = where(r["supplierId"], r["destinationLocationId"], f)
        if rng4.random() < 0.8: r["transportMode"] = mode_for(km(sup_pt[r["supplierId"]], wh_pt[r["destinationLocationId"]]), sids.index(r["supplierId"]))
# more shipments on the way: the three warehouses, some late (the committed day has passed), components of the baskets (the first 24 products)
comp = {p["uid"] for p in P[:24]}
extra = []
for n in range(301, 331):
    sj = rng4.choice([0, 1, 2, 3, 3, 4, 5, 6, 7])
    sid = sids[sj]
    wh = rng4.choices([w[0] for w in WH], [40, 30, 30])[0]
    mine = [p for p in by_sup[sid] if p in comp]
    if not mine: continue
    far = km(sup_pt[sid], wh_pt[wh]) > 2200
    placed = ANCHOR - timedelta(days=rng4.randint(2, 12 if far else 7), hours=rng4.randint(0, 8))
    commit = placed + timedelta(days=rng4.randint(14, 21) if far else rng4.randint(3, 9))
    if rng4.random() < 0.4: commit = ANCHOR - timedelta(days=rng4.randint(1, 4), hours=rng4.randint(0, 10))  # late
    eta = max(commit, ANCHOR + timedelta(days=rng4.randint(1, 4))) if commit < ANCHOR else commit + timedelta(hours=rng4.choice([0, 0, 12, 36]))
    poid, shid = "CC-PO-%03d" % n, "CC-SH-%03d" % n
    PO.append({"uid": poid, "supplierId": sid, "orderStatus": "open", "type": "purchase", "orderPlacedDate": t(placed), "requestedDeliveryDate": t(commit),
               "committedDeliveryDate": t(commit), "shipToLocationId": wh, "orderCurrency": "EUR"})
    f = rng4.uniform(0.2, 0.92)
    sh = {"uid": shid, "supplierId": sid, "purchaseOrder": poid, "type": "inbound", "destinationLocationId": wh, "originLocationId": sup_loc[sid], "requestedTimeOfArrival": t(commit),
          "committedTimeOfArrival": t(commit), "estimatedTimeOfArrival": t(eta), "actualShipDate": t(placed + timedelta(days=1)), "status": "InTransit", "latestCoordinate": where(sid, wh, f)}
    if rng4.random() < 0.85: sh["transportMode"] = mode_for(km(sup_pt[sid], wh_pt[wh]), sj)
    SH.append(sh)
    for k, pid in enumerate(rng4.sample(mine, min(len(mine), rng4.randint(1, 2))), 1):
        q = rng4.choice([60, 100, 150, 200, 300])
        polid = "%s-L%d" % (poid, k)
        POL.append({"uid": polid, "lineNumber": str(k), "purchaseOrderId": poid, "productId": pid, "quantity": q, "unitOfMeasure": "case", "requestedDeliveryDate": t(commit),
                    "shipToLocationId": wh, "status": "open", "value": round(q * ups[(pid, sid)], 2), "valueCurrency": "EUR"})
        SHL.append({"uid": "%s-L%d" % (shid, k), "lineNumber": str(k), "supplyShipmentId": shid, "purchaseOrderId": poid, "purchaseOrderLineId": polid,
                    "purchaseOrderLineNumber": str(k), "productId": pid, "quantityShipped": q})
# products in more than one warehouse: 12 components get lots in the other warehouses too
zone_of = {w[0]: [z for z, n_, mh, zw in zones if zw == w[0] and "COLD" not in z and "DOCK" not in z] for w in WH}
wh_of_zone = {"CC-LOC-" + z: zw for z, n_, mh, zw in zones}
n_inv = len(INV)
for pid in [p["uid"] for p in P[:24]][::2]:
    homes = {wh_of_zone[i["siteLocationId"]] for i in INV if i["productId"] == pid}
    for w in [w[0] for w in WH if w[0] not in homes][: rng4.randint(1, 2)]:
        n_inv += 1
        INV.append({"uid": "CC-INV-%03d" % n_inv, "productId": pid, "siteLocationId": "CC-LOC-" + rng4.choice(zone_of[w]), "lotNumber": "LOT-%04d" % (1000 + n_inv),
                    "expirationDate": t(ANCHOR + timedelta(days=rng4.randint(40, 200))), "quantity": rng4.choice([80, 120, 200, 300]), "quantityUom": "case", "status": "available",
                    "locationNumber": "B%02d" % rng4.randint(1, 40)})
put("locations", locs); put("purchaseorders", PO); put("purchaseorderlines", POL); put("supplyshipments", SH); put("supplyshipmentlines", SHL); put("productinventories", INV)
# minimum stock per warehouse and component: stock that can still ship (21 days of life) against the minimum
ship_by = ANCHOR + timedelta(days=21)
have = {}
for i in INV:
    if i["quantity"] > 0 and i["expirationDate"] >= t(ship_by) and i["productId"] in comp: have[wh_of_zone[i["siteLocationId"]], i["productId"]] = have.get((wh_of_zone[i["siteLocationId"]], i["productId"]), 0) + i["quantity"]
inbound = {}
for s_ in SH:
    if s_["status"] == "InTransit":
        for l in SHL:
            if l["supplyShipmentId"] == s_["uid"]: inbound[s_["destinationLocationId"], l["productId"]] = inbound.get((s_["destinationLocationId"], l["productId"]), 0) + l["quantityShipped"]
TH = []
for (w, pid), h in sorted(have.items()):
    TH.append({"uid": "CC-TH-%s-%s" % (w[-3:], pid[-2:]), "siteLocationId": w, "productId": pid, "quantityLowerThreshold": int(h * 0.5) // 10 * 10, "quantityUpperThreshold": int(h * 3) // 10 * 10})
byk = {(r["siteLocationId"], r["productId"]): r for r in TH}
covered = [k for k in sorted(inbound) if k in byk and inbound[k] >= 40][:3]
for k in covered: byk[k]["quantityLowerThreshold"] = int(have[k] + inbound[k] // 2) // 10 * 10  # short, but the shipment on the way covers it
bare = [k for k in sorted(have) if k not in inbound and k not in covered][:3]
for k in bare: byk[k]["quantityLowerThreshold"] = int(have[k] + 80) // 10 * 10  # short, nothing on the way
shared = sorted({pid for (w, pid) in have if sum(1 for (w2, p2) in have if p2 == pid) >= 2})
moves = []
for pid in shared:
    ws = sorted(w for (w, p2) in have if p2 == pid and (w, p2) not in covered)
    if len(ws) >= 2: moves.append((pid, ws))
if moves:  # the first shared product: the first warehouse is short, the second has plenty (moving helps); the second one: the giver would fall below its own minimum
    pid, ws = moves[0]
    byk[ws[0], pid]["quantityLowerThreshold"] = int(have[ws[0], pid] + 60) // 10 * 10
    byk[ws[1], pid]["quantityLowerThreshold"] = int(have[ws[1], pid] * 0.3) // 10 * 10
if len(moves) > 1:
    pid, ws = moves[1]
    byk[ws[0], pid]["quantityLowerThreshold"] = int(have[ws[0], pid] + 120) // 10 * 10
    byk[ws[1], pid]["quantityLowerThreshold"] = int(have[ws[1], pid] * 0.9) // 10 * 10
put("inventorythresholds", TH)
# demand plan on the baskets (the BOM turns it into component demand), 30 days from three days ago
DP = []
for b in baskets:
    for w in [x[0] for x in WH]:
        DP.append({"uid": "CC-DP-%s-%s" % (b["uid"][-2:], w[-3:]), "productId": b["uid"], "locationId": w, "startDate": t(ANCHOR - timedelta(days=3)), "timeFrameDays": 30,
                   "quantity": rng4.choice([600, 900, 1200, 1800]) * (2 if w == "CC-WH" else 1), "quantityUom": "each"})
put("demandplans", DP)
# moving goods between our warehouses: what it costs per case (ShippingCost) and how many days the road takes (RouteLeg), from the distance
SC_, RL = [], []
code = {"CC-WH": "MIL", "CC-WH-RTM": "RTM", "CC-WH-LYO": "LYO"}
for a in [x[0] for x in WH]:
    for b in [x[0] for x in WH]:
        if a == b: continue
        d_ = km(wh_pt[a], wh_pt[b])
        RL.append({"uid": "CC-RL-%s-%s" % (code[a], code[b]), "startLocationId": a, "endLocationId": b, "leadTime": max(1, math.ceil(d_ / 600.0)), "leadTimeUom": "day", "mode": "TRUCK"})
        for p in [p for p in P if p["uid"].startswith("CC-PRD-")]:
            SC_.append({"uid": "CC-SC-%s-%s-%s" % (code[a], code[b], p["uid"][-2:]), "originLocationId": a, "destinationLocationId": b, "productId": p["uid"],
                        "unitCost": round(d_ * 0.0007 + rng4.uniform(0.05, 0.25), 2), "costCurrency": "EUR", "transportationMode": "TRUCK"})
put("shippingcosts", SC_); put("routelegs", RL)

# ---- Simulated tracking (CrunchCo.Tracking.Simulator): a shipment moves in a straight line from its position to the warehouse, with a stop halfway, reaching it at its ETA, so the position must be reachable by then at the
# km per day of its mode (the table of Simulator.Speed). Positions that are not (an Asian sea leg due in four days) are brought closer along the same line. A correction after the extraction above:
# the random sequence and every other file stay as they were. A shipment without ETA is measured against its promised date, so the ETA the simulator derives does not make it newly late.
SPEED = {"TRUCK": 600, "RAIL": 700, "SEA": 800, "AIR": 5000}
fixed = 0
for r in SH:
    if r["status"] != "InTransit" or not r.get("latestCoordinate"): continue
    days = (datetime.strptime(r.get("estimatedTimeOfArrival") or r["committedTimeOfArrival"], F) - ANCHOR).total_seconds() / 86400
    if days <= 0: continue
    a, b = tuple(float(x) for x in r["latestCoordinate"].split(",")), wh_pt[r["destinationLocationId"]]
    left, can = km(a, b), 0.9 * SPEED[r.get("transportMode") or "TRUCK"] * days
    if left > can:
        f = can / left
        r["latestCoordinate"] = "%.4f,%.4f" % (b[0] + (a[0] - b[0]) * f, b[1] + (a[1] - b[1]) * f); fixed += 1
# one shipment already at the dock (its truck stands at the warehouse, the goods are not received yet), and the events of the others: a few delays that already happened (their effect is in the
# data's ETA: they are history), and one that comes a few hours after the load. A delay after the load goes to a shipment that is late anyway, so no issue appears or disappears by itself.
dock = next(r for r in SH if r["uid"] == "CC-SH-301")
dock["latestCoordinate"] = "%.4f,%.4f" % wh_pt[dock["destinationLocationId"]]
dock["estimatedTimeOfArrival"] = t(ANCHOR - timedelta(minutes=90))
EV = [("CC-SH-301", "arrive", 0, "", -90 / 60), ("CC-SH-318", "delay", 5, "Driver rest period at the border", -9), ("CC-SH-309", "delay", 8, "Rail yard congestion", -20),
      ("CC-SH-329", "delay", 12, "Customs inspection", -30), ("CC-SH-194", "delay", 6, "Vehicle breakdown, replacement dispatched", -5), ("CC-SH-312", "delay", 4, "Detour after a road closure", 4)]
put("trackingevents", [{"shipment": u, "kind": k, "hours": h, "reason": w, "eventTime": t(ANCHOR + timedelta(hours=o))} for u, k, h, w, o in EV])
print("tracking: %d positions brought closer" % fixed)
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
