/// "Today" brief for the warehouse manager: one headline and 3-5 ranked actions, computed from data SCO already holds. Deterministic:
/// no randomness, no clock other than Config.AsOf(), every tie broken by uid. Gather() reads SCO tables, Compute() is a pure function
/// of what Gather() returns (the unit tests feed it small synthetic datasets), CloseIssue() is the write side (POST /issues/:uid/close).
///
/// Rules (all explained in the action text, nothing is hidden in a score):
///  - Late store orders = open/partly shipped with something still to ship (a stale header on a fully shipped order does not count), committed ship date (else requested) before asOf. Each is exploded through the BOM (single level,
///    non-alternate rows; a product without BOM is its own component) over the quantity not yet shipped, and allocated against shippable stock
///    (lots with at least Config.ShipDays() days left) oldest committed date first, order by order: an order is packed only if every component is
///    covered, otherwise it waits and takes nothing (a later, smaller order may still fit). Stock is pooled over the warehouses in scope.
///  - Call first = the overdue in-transit shipment (committed date before asOf) that carries a component some waiting order is short of, the one
///    that blocks most waiting orders; else the supplier with most inbound-at-risk shipments; else the supplier with the worst on-time rate. A shipment the tracking provider reports
///    at the dock is not called: when it carries a component waiting orders are short of, the card is "Unload <supplier> first" (button Unload) instead. The ETA is the updated one when the provider gave one.
///  - Priority: act-now = something that blocks work today (a late shipment that holds back store orders which could otherwise ship; store orders that can be
///    packed today; expired lots to pull; a humidity spell starting within 24 h where sensitive stock is). watch = a decision or a risk within days (humidity spell in 24-72 h, lots expiring
///    within 7 days or stock that can no longer ship and needs a markdown decision, inbound shipments at risk with no order waiting, products below the minimum stock of the data). ok = nothing to do in that area.
///  - Done = an issue somebody closed from the page (its note ends with who and when). What was acted on leaves the cards and the next one takes its place
///    (next shipment to call, next lots to pull); orders, stock and percentages stay what the data says until the data changes. "done" lists the last ones,
///    "undone" the last decisions taken back (ReopenIssue): their issues are open again, so they are back on the cards.
///  - Pack first = the shippable lot with the least life left; cannot ship = quantity expired or under Config.ShipDays() days.
Class CrunchCo.Brief
{

/// JSON of GET /brief[?warehouse=uid]: the brief and, in "options", SCO's analysis of the issues its actions are about (none while SCO has not analysed one yet).
ClassMethod BriefJson(wh As %String = "") As %String [ Language = python ]
{
    import iris, json
    me = iris.cls(__name__)
    out = me.Compute(me.Gather(wh), wh)
    an = {u: json.loads(iris.cls("CrunchCo.API.Today").AnalysisJson(u)) for u in sorted({x["issueId"] for a in out["actions"] for x in a["actions"] if x.get("issueId")})}
    out["options"] = {u: a for u, a in an.items() if a.pop("status") == 200}
    return json.dumps(out, separators=(",", ":"))
}

/// Issues closed by a person from the page, latest first: CloseIssue ends the note with "(by user, yyyy-mm-dd hh:mm UTC)"; a close by the humidity rule has no such note.
ClassMethod Done() [ Language = python ]
{
    import iris, re
    out, po = [], {u for (u,) in iris.sql.exec("SELECT uid FROM SC_Data.PurchaseOrder WHERE uid %STARTSWITH 'CC-PO-'")}  # the purchase order of a reorder is named after its issue
    for u, t, o, n in iris.sql.exec("SELECT uid, impactedObjectType, impactedObjectId, resolutionNote FROM SC_Data.Issue WHERE status='closed' AND resolutionNote LIKE '%(by % UTC)'"):
        m = re.fullmatch(r"(.*) \(by (.*), (\d{4}-\d\d-\d\d \d\d:\d\d) UTC\)", n or "", re.S)
        if m: out.append({"issueId": u, "type": t, "objectId": o, "note": m.group(1), "user": m.group(2), "at": m.group(3), **({"order": "CC-PO-" + u} if "CC-PO-" + u in po else {})})
    return sorted(out, key=lambda x: (x["at"], x["issueId"]), reverse=True)
}

/// Decisions taken back, latest first (CrunchCo.Data.UndoneDecision).
ClassMethod Undone() [ Language = python ]
{
    import iris
    cols = ("issueId", "type", "objectId", "note", "user", "at", "order", "undoneBy", "undoneAt")
    rows = iris.sql.exec("SELECT issueId, objectType, objectId, note, decidedBy, decidedAt, purchaseOrder, undoneBy, undoneAt FROM CrunchCo_Data.UndoneDecision ORDER BY ID DESC")
    return [{k: str(v)[:16] if k in ("at", "undoneAt") else v for k, v in zip(cols, r) if v not in (None, "")} for r in rows]
}

/// Compute() on a JSON dataset (for the unit tests).
ClassMethod ComputeJson(data As %String) As %String [ Language = python ]
{
    import iris, json
    return json.dumps(iris.cls(__name__).Compute(json.loads(data), ""), separators=(",", ":"))
}

/// Everything Compute() needs, as plain dicts and lists. Dates are "YYYY-MM-DD HH:MM:SS" strings, so they compare as text.
ClassMethod Gather(wh As %String = "") [ Language = python ]
{
    import iris, json
    from datetime import date, timedelta
    asof = iris.cls("CrunchCo.Config").AsOf()
    st = ",".join("'%s'" % s for s in iris.cls("CrunchCo.Config").OpenStatuses().split(","))
    # the same lots the expiry API reads (zone lots belong to their warehouse), a decade window = everything that has an expiration date
    lots = [{"uid": r["uid"], "productId": r["productId"], "name": r["productName"], "lot": r["lotNumber"] or "", "qty": r["quantity"], "exp": r["expirationDate"][:10],
             "expired": r["status"] == "expired", "where": r["locationName"], "wh": r["warehouseName"]} for r in iris.cls("CrunchCo.Inventory.Expiry").Query(3650, "", "", 0, wh)]
    names = {u: n for u, n in iris.sql.exec("SELECT uid, name FROM SC_Data.Product")}
    bom = {}
    for p, i, q in iris.sql.exec("SELECT productId, itemId, quantity FROM SC_Data.BOM WHERE COALESCE(isAlternate,0)=0 ORDER BY uid"): bom.setdefault(p, []).append([i, float(q)])
    due = "COALESCE(o.committedShipDate, o.requestedShipDate)"
    orders = {u: {"uid": u, "customer": c or cid or "", "status": s, "due": str(d)[:19], "placed": str(pl or "")[:19], "value": 0.0, "lines": []}
        for u, cid, c, s, d, pl in iris.sql.exec("SELECT o.uid, o.customerId, c.name, o.orderStatus, %s, o.orderPlacedDate FROM SC_Data.SalesOrder o LEFT JOIN SC_Data.Customer c ON c.uid=o.customerId"
            " WHERE o.orderStatus IN (%s) AND %s < ?" % (due, st, due), asof)}
    for o, p, q, v, shipped in iris.sql.exec("SELECT l.salesOrderId, l.productId, l.quantity, l.value, (SELECT COALESCE(SUM(s.quantityShipped),0) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId=l.uid)"
            " FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid=l.salesOrderId WHERE o.orderStatus IN (%s) AND %s < ? ORDER BY l.uid" % (st, due), asof):
        left = float(q) - float(shipped)
        if o in orders and left > 0:
            orders[o]["lines"].append([p, left])
            orders[o]["value"] += float(v or 0) * left / float(q)
    orders = {u: o for u, o in orders.items() if o["lines"]}  # the header status alone is not trusted: late means something is still to ship
    # in-transit shipments: no arrival yet (or after asOf); due = own committed date, else requested (shortcut: the PO dates the cube also falls back to are not read)
    ships = {}
    sql = ("SELECT s.uid, u.name, COALESCE(s.committedTimeOfArrival, s.requestedTimeOfArrival), COALESCE(s.updatedEta, s.estimatedTimeOfArrival), s.destinationLocationId, l.productId, l.quantityShipped FROM SC_Data.SupplyShipment s"
           " JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId=s.uid LEFT JOIN SC_Data.Supplier u ON u.uid=s.supplierId WHERE (s.actualTimeOfArrival IS NULL OR s.actualTimeOfArrival > ?)")
    args = [asof]
    if wh: sql, args = sql + " AND s.destinationLocationId = ?", [asof, wh]
    for u, sup, d, eta, to, p, q in iris.sql.exec(sql + " ORDER BY s.uid, l.uid", *args):
        x = ships.setdefault(u, {"uid": u, "supplier": sup or "Unknown supplier", "due": str(d or "")[:19], "eta": str(eta or "")[:19], "wh": to or "", "items": {}})
        x["items"][p] = x["items"].get(p, 0) + float(q or 0)
    for r in iris.cls("CrunchCo.API.InTransit").Compute(iris.cls("CrunchCo.API.InTransit").Gather(wh)):  # last known position, from the data or the tracking provider
        t = r["tracking"] or {}
        if r["uid"] in ships: ships[r["uid"]].update(km=r["kmLeft"], mode=r["transportMode"], track=("simulated" if t["simulated"] else "provider") if t else "",
            dock=next((m["at"] for m in t["milestones"] if m["code"] == "X1"), "") if t.get("atDock") else "")
    # minimum stock (InventoryThreshold) per warehouse and component; what counts is stock that can still ship. Assembled baskets (they have a BOM) are not stocked.
    have, due_in = {}, {}
    last = (date.fromisoformat(asof[:10]) + timedelta(days=iris.cls("CrunchCo.Config").ShipDays())).isoformat()
    for p, w, q in iris.sql.exec("SELECT i.productId, COALESCE(NULLIF(l.region,''),l.uid), i.quantity FROM SC_Data.ProductInventory i JOIN SC_Data.Location l ON l.uid=i.siteLocationId"
        " WHERE i.expirationDate IS NULL OR i.expirationDate >= ?", last + " 00:00:00"): have[w, p] = have.get((w, p), 0) + float(q or 0)
    for x in ships.values():
        for p, q in x["items"].items(): due_in[x["wh"], p] = due_in.get((x["wh"], p), 0) + q
    minimum = [{"productId": p, "warehouseId": w, "min": float(lo), "have": have.get((w, p), 0), "inbound": due_in.get((w, p), 0)}
        for p, w, lo in iris.sql.exec("SELECT productId, siteLocationId, quantityLowerThreshold FROM SC_Data.InventoryThreshold WHERE quantityLowerThreshold > 0 ORDER BY uid") if p not in bom and wh in ("", w)]
    sup = {u: n for u, n in iris.sql.exec("SELECT uid, name FROM SC_Data.Supplier")}  # GROUP BY name would upper-case it
    ontime = {sup.get(u, u): [int(b), int(a)] for u, a, b in iris.sql.exec("SELECT supplierId, COUNT(*), SUM(CASE WHEN actualTimeOfArrival <= COALESCE(committedTimeOfArrival, requestedTimeOfArrival) THEN 1 ELSE 0 END)"
        " FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival <= ? GROUP BY supplierId", asof)}  # supplier -> [on time, delivered]
    # humidity: the forecast of the warehouse in scope, or the one that needs Sam most
    fc = json.loads(iris.cls("CrunchCo.Humidity.Weather").Forecast(wh, 72) or "null")
    home = {u: w for u, w in iris.sql.exec("SELECT uid, COALESCE(NULLIF(region,''),uid) FROM SC_Data.Location")}
    done = [x for x in iris.cls(__name__).Done() if x["type"] != "Location" or wh in ("", home.get(x["objectId"]))]
    checked = {x["objectId"] for x in done if x["type"] == "Location"}
    seen = lambda f: f["warehouseId"] in checked and not f.get("openIssueId")  # somebody checked it and nothing new was raised
    fcs = [f for f in (fc if isinstance(fc, list) else [fc]) if f and f.get("points")]
    for f in fcs:
        f["seen"] = seen(f)
        f["risk"] = [[n, q] for n, q in iris.cls("CrunchCo.Alert.HumidityService").AtRiskItems(f["warehouseId"], 1)]
    fc = iris.cls(__name__).WorstForecast(fcs)
    lot_issue = {r[0]: r[1] for r in iris.sql.exec("SELECT impactedObjectId, uid FROM SC_Data.Issue WHERE impactedObjectType='ProductInventory' AND status IN ('open','workflow')")}
    low_issue = {r[0]: r[0] for r in iris.sql.exec("SELECT uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'CC-LOW-' AND status IN ('open','workflow')")}
    ship_issue = {}
    for sid, u in iris.sql.exec("SELECT impactedObjectId, uid FROM SC_Data.Issue WHERE impactedObjectType='SupplyShipment' AND status IN ('open','workflow') ORDER BY uid"): ship_issue.setdefault(sid, u)
    cur = next((r[0] for r in iris.sql.exec("SELECT TOP 1 valueCurrency FROM SC_Data.SalesOrderLine WHERE valueCurrency IS NOT NULL")), "")
    return {"asof": asof, "currency": cur or "", "minDays": iris.cls("CrunchCo.Config").ShipDays(), "lots": lots, "names": names, "bom": bom, "orders": list(orders.values()), "ships": list(ships.values()),
            "ontime": ontime, "humidity": fc, "lotIssue": lot_issue, "shipIssue": ship_issue, "lowIssue": low_issue, "minimum": minimum, "done": done,
            "undone": [x for x in iris.cls(__name__).Undone() if x["type"] != "Location" or wh in ("", home.get(x["objectId"]))]}
}

/// The forecast to show for all warehouses: not checked yet, then damp air where sensitive stock is, then the highest peak, then the one that starts first. None when there is none.
ClassMethod WorstForecast(fcs) [ Language = python ]
{
    first = sorted(fcs, key=lambda f: ((f["spell"] or {}).get("start") or f["peakAt"], f["warehouseId"]))
    return max(first, key=lambda f: (not f["seen"], f["state"] != "ok" and bool(f["risk"]), f["peak"]), default=None)  # of equals, max takes the first
}

/// Allocate stock {product: qty} to orders [{uid, due, placed, lines:[[product, qty]]}] through bom {product: [[item, qty]]}, oldest committed first.
/// Returns {"packed": [uid], "waiting": [{"uid", "short": {item: missing qty}}]}, both in allocation order.
ClassMethod Allocate(orders, bom, stock) [ Language = python ]
{
    rem = dict(stock)
    packed, waiting = [], []
    for o in sorted(orders, key=lambda o: (o["due"], o.get("placed", ""), o["uid"])):
        need = {}
        for p, q in o["lines"]:
            for item, k in bom.get(p) or [[p, 1]]: need[item] = need.get(item, 0) + q * k
        short = {i: n - rem.get(i, 0) for i, n in sorted(need.items()) if n > rem.get(i, 0)}
        if short: waiting.append({"uid": o["uid"], "short": short})
        else:
            for i, n in need.items(): rem[i] = rem.get(i, 0) - n
            packed.append(o["uid"])
    return {"packed": packed, "waiting": waiting}
}

/// The brief from a Gather() dataset (pure). wh is only echoed.
ClassMethod Compute(d, wh = "") [ Language = python ]
{
    import iris
    from datetime import date, datetime, timedelta
    A = iris.cls(__name__).Allocate
    day = date.fromisoformat(d["asof"][:10])
    N = lambda x: format(int(round(x)), ",")
    nm = lambda p: d["names"].get(p, p)
    daysBetween = lambda t: (day - date.fromisoformat(t[:10])).days  # > 0: t is in the past
    dm = lambda t: "%d %s" % (int(t[8:10]), date.fromisoformat(t[:10]).strftime("%b"))  # "9 Dec"
    # readable names, never a uid: a real lot number if the data has one (official data: lotNumber = uid, so product + best-before day + quantity)
    lotName = lambda l: ("%s lot %s" % (l["name"], l["lot"])) if l["lot"] and l["lot"] != l["uid"] else "%s - best before %s - %s pcs" % (l["name"], dm(l["exp"]), N(l["qty"]))
    shipName = lambda s: "%s, due %s%s - %s%s" % (s["supplier"], dm(s["due"]) if s["due"] else "no date", " (%d d late)" % s["late"] if s["late"] > 0 else "",
        "%s %s" % (nm(max(s["items"], key=lambda p: (s["items"][p], p))), N(max(s["items"].values()))), " (+%d items)" % (len(s["items"]) - 1) if len(s["items"]) > 1 else "")
    lots = sorted(d["lots"], key=lambda l: (l["exp"], -l["qty"], l["uid"]))
    for l in lots: l["left"] = (date.fromisoformat(l["exp"]) - day).days
    ship = [l for l in lots if l["left"] >= d["minDays"]]
    dead = [l for l in lots if l["left"] < d["minDays"]]
    onhand, deadQty = sum(l["qty"] for l in lots), sum(l["qty"] for l in dead)
    stock = {}
    for l in ship: stock[l["productId"]] = stock.get(l["productId"], 0) + l["qty"]
    acts = []
    minimum = d.get("minimum", [])
    lowUid = lambda m: "CC-LOW-%s-%s" % (m["warehouseId"], m["productId"])
    # acted on from the page, in scope: it leaves the cards
    scope = {"SupplyShipment": {s["uid"] for s in d["ships"]}, "ProductInventory": {l["uid"] for l in lots}}
    lowAll = {lowUid(m) for m in minimum}
    done, undone = ([x for x in d.get(k, []) if x["type"] == "Location" or x["objectId"] in scope.get(x["type"], ()) or x["issueId"] in lowAll] for k in ("done", "undone"))
    did = {x["objectId"] for x in done if x["type"] in scope} | {x["issueId"] for x in done}

    # ---- late store orders
    orders = {o["uid"]: o for o in d["orders"]}
    res = A(d["orders"], d["bom"], stock)
    waiting = {w["uid"]: w for w in res["waiting"]}
    for o in orders.values(): o["late"] = daysBetween(o["due"])
    ships = sorted(d["ships"], key=lambda s: (s["due"] or "9", s["uid"]))
    for s in ships: s["late"] = daysBetween(s["due"]) if s["due"] and s["due"][:19] < d["asof"] else 0
    carriers = {}  # component -> shipments carrying it, overdue first then earliest due
    for s in ships:
        for p in s["items"]: carriers.setdefault(p, []).append(s)
    block = {}  # component -> orders it blocks (the biggest shortfall of each waiting order), short qty
    for w in res["waiting"]:
        p = max(w["short"], key=lambda i: (w["short"][i], i))
        w["blocker"] = p
        b = block.setdefault(p, {"productId": p, "name": nm(p), "orders": 0, "shortQty": 0.0})
        b["orders"] += 1
        b["shortQty"] += w["short"][p]
    byid0 = {s["uid"]: s for s in ships}
    blocking = sorted(block.values(), key=lambda b: (-b["orders"], -b["shortQty"], b["productId"]))
    for b in blocking:
        c = carriers.get(b["productId"], [])
        s = c[0] if c else None
        b["inbound"] = {"shipment": s["uid"], "supplier": s["supplier"], "due": s["due"][:10], "daysLate": s["late"], "qty": s["items"][b["productId"]], "covers": s["items"][b["productId"]] >= b["shortQty"]} if s else None
        b["shortQty"] = round(b["shortQty"], 2)
    for b in blocking:
        if b["inbound"]: b["inbound"]["label"] = shipName(byid0[b["inbound"]["shipment"]]); b["inbound"]["dueLabel"] = dm(b["inbound"]["due"]) if b["inbound"]["due"] else ""
    ordName = lambda o: "%s, ship by %s, %s%s" % (o["customer"], dm(o["due"]), N(o["value"]), (" " + d["currency"]) if d.get("currency") else "")
    M, P = len(orders), len(res["packed"])
    lo = {"currency": d.get("currency", ""), "total": M, "packNow": P, "waiting": len(waiting), "valueWaiting": round(sum(orders[u]["value"] for u in waiting), 2),
          "pack": [{"order": u, "label": ordName(orders[u]), "customer": orders[u]["customer"], "due": orders[u]["due"][:10], "daysLate": orders[u]["late"], "value": round(orders[u]["value"], 2)} for u in res["packed"][:8]],
          "wait": [{"order": w["uid"], "label": ordName(orders[w["uid"]]), "customer": orders[w["uid"]]["customer"], "due": orders[w["uid"]]["due"][:10], "daysLate": orders[w["uid"]]["late"], "value": round(orders[w["uid"]]["value"], 2),
                    "component": nm(w["blocker"]), "componentId": w["blocker"], "missing": round(w["short"][w["blocker"]], 2)} for w in res["waiting"][:8]],
          "blocking": blocking[:5],
          # shipment -> the waiting orders short of something it carries (late or not), oldest committed first; shipments nobody waits for are left out
          "byShipment": {s["uid"]: L for s in ships for L in [[{"order": w["uid"], "label": ordName(orders[w["uid"]]), "daysLate": orders[w["uid"]]["late"],
              "short": [{"productId": p, "name": nm(p), "missing": round(q, 2)} for p, q in w["short"].items() if p in s["items"]]} for w in res["waiting"] if any(p in s["items"] for p in w["short"])]] if L}}

    # ---- who to call first
    blocked = {}  # shipment -> waiting orders short of something it carries
    for s in ships:
        if s["late"] > 0 and not s.get("dock"): blocked[s["uid"]] = [w["uid"] for w in res["waiting"] if any(p in s["items"] for p in w["short"])]  # at the dock: unload, do not call
    byid = {s["uid"]: s for s in ships}
    risk = lambda s: s["due"] and (s["late"] > 0 or (s["eta"] and s["eta"] > s["due"]))
    items = lambda s: ", ".join("%s %s" % (nm(p), N(q)) for p, q in sorted(s["items"].items(), key=lambda x: (-x[1], x[0]))[:3]) + (" +%d more" % (len(s["items"]) - 3) if len(s["items"]) > 3 else "")
    def where(s):
        if s.get("km") is None: return ""
        mode = " (%s)" % s["mode"] if s.get("mode") else ""
        if not s.get("track"): return " Last known position in the data: %s km from the warehouse%s." % (N(s["km"]), mode)
        return " Tracked position%s: %s km from the warehouse%s%s." % (" (simulated)" if s["track"] == "simulated" else "", N(s["km"]), mode, (", expected %s %s" % (dm(s["eta"]), s["eta"][11:16])) if s.get("eta") else "")
    best = max(((len(v), byid[u]["late"], u) for u, v in blocked.items() if v and u not in did), default=None)
    if best:
        s = byid[best[2]]
        title = "Call %s first: its shipment due %s is %d day%s late" % (s["supplier"], dm(s["due"]), s["late"], "" if s["late"] == 1 else "s")
        detail = "It blocks %d of the %d late store orders that wait for stock; it carries %s. Ask for a delivery time today.%s" % (best[0], len(waiting), items(s), where(s))
        prio, shp = "act-now", s  # it blocks store orders that could otherwise ship today
    else:
        per = {}
        for s in ships:
            if risk(s) and s["uid"] not in did and not s.get("dock"): per.setdefault(s["supplier"], []).append(s)
        if per:
            sup = max(per, key=lambda k: (len(per[k]), -len(k), k))
            s = max(per[sup], key=lambda s: (s["late"], s["uid"]))
            n = len(per[sup])
            title = "Call %s first: %d inbound shipment%s at risk" % (sup, n, "" if n == 1 else "s")
            detail = "Worst is the shipment due %s, %s; it carries %s. No late store order is waiting for it yet, so this is about next week's baskets.%s" % (
                dm(s["due"]) if s["due"] else "(no date)", "%d days past its committed date" % s["late"] if s["late"] > 0 else "ETA after its committed date", items(s), where(s))
            prio, shp = "watch", s  # nothing waits for it yet
        else:
            rate = {k: 100.0 * a / b for k, (a, b) in d["ontime"].items() if b}
            shp = None
            if rate and not any(risk(s) for s in ships):  # shipments at risk, but every supplier was called: nothing to add
                sup = min(rate, key=lambda k: (rate[k], k))
                title, prio = "Call %s: the lowest on-time rate" % sup, "watch"
                detail = "%s of its %d delivered shipments arrived on time. Nothing is overdue right now; agree next week's delivery dates." % ("%.0f%%" % rate[sup], d["ontime"][sup][1])
            else: title = None
    if title:
        iss = d["shipIssue"].get(shp["uid"]) if shp else None
        acts.append({"priority": prio, "area": "supplier", "title": title, "detail": detail, "ref": iss or ("SupplyShipment/" + shp["uid"] if shp else ""),
                     "actions": [{"label": "Called", "issueId": iss, "target": shipName(shp), "note": "Called %s about its shipment due %s" % (shp["supplier"], dm(shp["due"]) if shp["due"] else "(no date)")}] if iss else []})

    # ---- at the dock: the truck stands there, the goods are not in yet
    docked = {s["uid"]: [w["uid"] for w in res["waiting"] if any(p in s["items"] for p in w["short"])] for s in ships if s.get("dock")}
    unl = max(((len(v), u) for u, v in docked.items() if v and u not in did), default=None)
    if unl:
        s = byid[unl[1]]
        iss = d["shipIssue"].get(s["uid"])
        acts.append({"priority": "act-now", "area": "supplier", "title": "Unload %s first: at the dock since %s" % (s["supplier"], (dm(s["dock"]) + " " if s["dock"][:10] != d["asof"][:10] else "") + s["dock"][11:16]),
            "detail": "It holds back %d of the %d late store orders that wait for stock; it carries %s. The truck stands at the dock: unload it before anything else." % (unl[0], len(waiting), items(s)),
            "ref": iss or "SupplyShipment/" + s["uid"],
            "actions": [{"label": "Unload", "issueId": iss, "target": shipName(s), "note": "Unloaded %s shipment due %s" % (s["supplier"], dm(s["due"]) if s["due"] else "(no date)")}] if iss else []})

    # ---- late store orders
    if M:
        first = blocking[0] if blocking else None
        bits = []
        for b in blocking[:2]:
            i = b["inbound"]
            bits.append("%s short %s blocks %d order%s%s" % (b["name"], N(b["shortQty"]), b["orders"], "" if b["orders"] == 1 else "s",
                " (inbound: %s shipment due %s%s)" % (i["supplier"], i["dueLabel"], ", %d days late" % i["daysLate"] if i["daysLate"] > 0 else "") if i else " (no inbound shipment)"))
        acts.append({"priority": "act-now" if P else "watch", "area": "orders", "title": "Pack %d of %d late store orders today" % (P, M),
            "detail": ("Oldest committed first, against stock with at least %d days of life. " % d["minDays"]) + (("%d wait for a component: " % len(waiting)) + "; ".join(bits) + ". " if waiting else "None waits for stock. ")
                + "Order value waiting: %s%s." % (N(lo["valueWaiting"]), (" " + d["currency"]) if d.get("currency") else ""), "ref": "SalesOrder/" + (res["packed"][0] if res["packed"] else res["waiting"][0]["uid"]), "actions": []})
    else:
        acts.append({"priority": "ok", "area": "orders", "title": "No late store orders", "detail": "Every open store order is still within its committed ship date.", "ref": "", "actions": []})

    # ---- humidity
    h = d.get("humidity")
    if h and not h.get("seen"):
        lo_, hi_ = h["thresholds"]["watching"], h["thresholds"]["warning"]
        until = (datetime.strptime(d["asof"], "%Y-%m-%d %H:%M:%S") + timedelta(hours=24)).strftime("%Y-%m-%d %H:%M:%S")
        soon = bool(h["spell"]) and h["spell"]["start"].replace("T", " ")[:19] <= until  # spell starts within 24 h
        when = datetime.strptime(h["peakAt"][:16], "%Y-%m-%dT%H:%M").strftime("%d %b %H:%M")
        risk_ = ", ".join("%s %s" % (n, N(q)) for n, q in h["risk"][:3])
        if h["state"] == "ok":
            acts.append({"priority": "ok", "area": "humidity", "title": "Humidity forecast is fine: peak %g%%" % h["peak"], "detail": "Below the %g%% watching level for the next 72 hours at %s." % (lo_, h["warehouseName"]), "ref": "Location/" + h["warehouseId"], "actions": []})
        else:
            sp = h["spell"]
            detail = "Peak %g%% RH at %s UTC at %s" % (h["peak"], when, h["warehouseName"]) + ((", %d h at or above %g%% from %s" % (sp["hoursAbove"], hi_, datetime.strptime(sp["start"][:16], "%Y-%m-%dT%H:%M").strftime("%d %b %H:%M"))) if sp else "") + ". "
            detail += ("Move these lots away from the dock: %s." % risk_) if risk_ else "No humidity-sensitive stock there."
            iss = h.get("openIssueId") or None
            acts.append({"priority": "act-now" if soon and h["risk"] else "watch", "area": "humidity", "title": "Humidity will peak at %g%% on %s" % (h["peak"], when[:6]), "detail": detail,
                "ref": iss or "Location/" + h["warehouseId"], "actions": [{"label": "Checked", "issueId": iss, "note": "Checked the lots at risk from humidity"}] if iss else []})

    # ---- expiry: expired lots to pull
    gone = sorted([l for l in lots if l["expired"] and l["uid"] not in did], key=lambda l: (-l["qty"], l["uid"]))
    soon7 = [l for l in lots if not l["expired"] and l["left"] <= 7]
    if gone:
        top = gone[:3]
        acts.append({"priority": "act-now", "area": "expiry", "title": "Pull %d expired lot%s (%s units)" % (len(gone), "" if len(gone) == 1 else "s", N(sum(l["qty"] for l in gone))),
            "detail": "Biggest: " + "; ".join(("%s, at %s" if " - best before " in lotName(l) else "%s, " + N(l["qty"]) + " units, at %s") % (lotName(l), l["where"]) for l in top) + (". Another %d lot%s expire within 7 days." % (len(soon7), "" if len(soon7) == 1 else "s") if soon7 else "."),
            "ref": d["lotIssue"].get(top[0]["uid"]) or "ProductInventory/" + top[0]["uid"],
            "actions": [{"label": "Pulled", "issueId": d["lotIssue"][l["uid"]], "target": lotName(l), "note": "Pulled expired lot: %s" % lotName(l)} for l in top if l["uid"] in d["lotIssue"]]})
    elif soon7: acts.append({"priority": "watch", "area": "expiry", "title": "%d lot%s expire within 7 days" % (len(soon7), "" if len(soon7) == 1 else "s"), "detail": "Pack them first; none is expired yet.", "ref": "ProductInventory/" + soon7[0]["uid"], "actions": []})
    else: acts.append({"priority": "ok", "area": "expiry", "title": "No expired lots" + (" left to pull" if any(l["expired"] for l in lots) else ""), "detail": "Nothing to pull today.", "ref": "", "actions": []})

    # ---- pack first, and what can no longer ship
    pct = 100.0 * deadQty / onhand if onhand else 0.0
    if ship:
        l = ship[0]
        more = ""
        if deadQty:
            worst = {}
            for x in dead: worst[x["name"]] = worst.get(x["name"], 0) + x["qty"]
            more = " %s units (%.0f%% of stock, %d lots) can no longer ship, expired or under %d days: decide markdown or write-off (most: %s)." % (
                N(deadQty), pct, len(dead), d["minDays"], ", ".join("%s %s" % (k, N(v)) for k, v in sorted(worst.items(), key=lambda x: (-x[1], x[0]))[:3]))
        acts.append({"priority": "watch" if deadQty or l["left"] <= d["minDays"] + 14 else "ok", "area": "pack", "title": "Pack first: %s (%d days left)" % (lotName(l), l["left"]),
            "detail": "%s units at %s expire on %s, the least life of any lot that can still ship.%s" % (N(l["qty"]), l["where"], l["exp"], more), "ref": "ProductInventory/" + l["uid"], "actions": []})

    # ---- below the minimum stock
    low = sorted([m for m in minimum if m["have"] < m["min"] and lowUid(m) not in did], key=lambda m: (m["have"] / m["min"], m["productId"], m["warehouseId"]))
    if low:
        gap = [m for m in low if m["have"] + m["inbound"] < m["min"]]
        li = lambda m: d.get("lowIssue", {}).get(lowUid(m))
        acts.append({"priority": "watch", "area": "stock", "title": "%d product%s below the minimum stock" % (len(low), " is" if len(low) == 1 else "s are"),
            "detail": "Counting only lots with at least %d days of life: " % d["minDays"] + ", ".join("%s %s of %s (%s on the way)" % (nm(m["productId"]), N(m["have"]), N(m["min"]), N(m["inbound"])) for m in low[:4]) + (" +%d more" % (len(low) - 4) if len(low) > 4 else "") + ". "
                + ("Not covered by what is on the way, reorder: %s." % ", ".join(nm(m["productId"]) for m in gap[:4]) if gap else "What is on the way covers every gap: chase those shipments, no new order needed."),
            "ref": "Product/" + low[0]["productId"],
            # the ones nothing on the way covers come first: they need a decision
            "actions": [{"label": "Decided", "issueId": li(m), "target": nm(m["productId"]), "note": "Decided for %s, below its minimum" % nm(m["productId"])} for m in sorted(low, key=lambda m: m not in gap) if li(m)][:3]})

    order = {"act-now": 0, "watch": 1, "ok": 2}
    area = {"supplier": 0, "orders": 1, "humidity": 2, "expiry": 3, "stock": 4, "pack": 5}
    acts.sort(key=lambda a: (order[a["priority"]], area[a["area"]]))

    # ---- headline
    parts = []
    if M: parts.append("%d of %d late store orders can ship today%s" % (P, M, (", %d wait for stock (%s%s)" % (len(waiting), N(lo["valueWaiting"]), (" " + d["currency"]) if d.get("currency") else "")) if waiting else ""))
    else: parts.append("no store order is late")
    if best: parts.append("call %s first, its shipment due %s blocks %d of them" % (byid[best[2]]["supplier"], dm(byid[best[2]]["due"]), best[0]))
    if unl: parts.append("unload %s first, its truck is at the dock" % byid[unl[1]]["supplier"])
    if deadQty: parts.append("%.0f%% of stock can no longer ship" % pct)
    if h and h["state"] != "ok": parts.append("humidity peaks at %g%% on %s" % (h["peak"], datetime.strptime(h["peakAt"][:16], "%Y-%m-%dT%H:%M").strftime("%d %b")))
    a = datetime.strptime(d["asof"][:10], "%Y-%m-%d")
    return {"asOf": d["asof"], "warehouse": wh or None, "headline": "%s %d %s: %s." % (a.strftime("%A"), a.day, a.strftime("%b"), "; ".join(parts)), "actions": acts[:6],
            "done": [{k: x[k] for k in ("issueId", "note", "user", "at", "order") if k in x} for x in done[:10]],
            "undone": [{k: v for k, v in x.items() if k not in ("type", "objectId")} for x in undone[:5]], "lateOrders": lo, "stock": {"onHand": round(onhand, 2), "cannotShip": round(deadQty, 2), "cannotShipPct": round(pct, 1), "lots": len(lots), "cannotShipLots": len(dead)}}
}

/// Close an open SCO issue with a note. Returns JSON {"status": 200|400|404|409|502, ...}; the REST route maps status to HTTP.
/// With option (a number of the issue's analysis) the choice goes to SCO's workflow, which records it and closes the issue; without, the issue is just closed.
/// The note (and who/when) is SCO's close comment, stored in resolutionNote; resolutionUser and the note are written right after.
/// The "Reorder from <supplier>" option also creates a purchase order CC-PO-<issue uid> (one line) in SCO first, see PlaceOrder: undone if SCO refuses the choice, kept once SCO has it.
/// One close per issue at a time: the second caller gets 409 at once.
ClassMethod CloseIssue(uid As %String, note As %String, user As %String, option As %String = "") As %String
{
    Lock +^CrunchCo("lock","close",uid):0
    If '$test Quit {"status":409,"error":"this issue is being closed already"}.%ToJSON()
    Try { Set r = ..CloseRun(uid, note, user, option) } Catch ex { Lock -^CrunchCo("lock","close",uid)  Throw ex }
    Lock -^CrunchCo("lock","close",uid)
    Quit r
}

/// Creates the purchase order of a reorder option (od = Options.Order()) through the SCO data API: header CC-PO-<issue>, line <header>-L1. Registered in ^CrunchCo("loaded") so a data reload deletes it.
/// What exists already (an interrupted try) is kept, the line is completed if missing. Returns [[path, table, uid], ...] of what it created; on an error it removes that and raises.
ClassMethod PlaceOrder(uid, od) [ Language = python ]
{
    import iris, json
    from datetime import datetime, timedelta
    call, g = iris.cls("CrunchCo.Setup.Loader").Call, iris.gref("^CrunchCo")
    no = "CC-PO-" + uid
    asof = datetime.strptime(iris.cls("CrunchCo.Config").AsOf(), "%Y-%m-%d %H:%M:%S")
    iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
    due = {"requestedDeliveryDate": iso(asof + timedelta(days=od["days"]))} if od["days"] is not None else {}  # no lead time known: no date; committed date stays empty, nobody promised it
    cur = {"valueCurrency": od["currency"]} if od["currency"] else {}
    # status, type and unit of measure as the orders already in the data have them
    h = list(iris.sql.exec("SELECT TOP 1 orderStatus, type FROM SC_Data.PurchaseOrder ORDER BY ID"))
    l = list(iris.sql.exec("SELECT TOP 1 status, unitOfMeasure FROM SC_Data.PurchaseOrderLine WHERE productId=? ORDER BY ID", od["productId"])) or list(iris.sql.exec("SELECT TOP 1 status, unitOfMeasure FROM SC_Data.PurchaseOrderLine ORDER BY ID"))
    keep = lambda row, *k: {a: v for a, v in zip(k, row[0] if row else ()) if v not in (None, "")}
    head = {"uid": no, "supplierId": od["supplierId"], "shipToLocationId": od["warehouseId"], "orderPlacedDate": iso(asof), "orderCurrency": od["currency"], **due, **keep(h, "orderStatus", "type")}
    line = {"uid": no + "-L1", "lineNumber": "1", "purchaseOrderId": no, "productId": od["productId"], "quantity": od["qty"], "shipToLocationId": od["warehouseId"], **due, **cur,
            **({"value": od["value"]} if od["value"] is not None else {}), **keep(l, "status", "unitOfMeasure")}
    made = []
    try:
        for path, table, row in (("scdata/v1/purchaseorders", "PurchaseOrder", head), ("scdata/v1/purchaseorderlines", "PurchaseOrderLine", line)):
            if list(iris.sql.exec("SELECT 1 FROM SC_Data.%s WHERE uid=?" % table, row["uid"])): continue
            call("POST", path, json.dumps({a: v for a, v in row.items() if v != ""}))
            g["loaded", table, row["uid"]] = ""
            made.append([path, table, row["uid"]])
    except Exception:
        iris.cls(__name__).Unplace(made)
        raise
    return made
}

/// Deletes what PlaceOrder created, line first. A delete that fails stays registered, so the next data reload removes it.
ClassMethod Unplace(made) [ Language = python ]
{
    import iris
    g = iris.gref("^CrunchCo")
    for path, table, u in reversed(made):
        try: iris.cls("CrunchCo.Setup.Loader").Call("DELETE", path + "/" + u)
        except RuntimeError: continue
        g.kill(["loaded", table, u])
}

ClassMethod CloseRun(uid As %String, note As %String, user As %String, option As %String = "") As %String [ Language = python ]
{
    import iris, json, time
    from datetime import datetime, timezone
    out = lambda code, **k: json.dumps(dict(status=code, **k))
    note = (note or "").strip() or "Closed from the dashboard"
    if len(note) > 200: return out(400, error="note must be at most 200 characters")
    row = list(iris.sql.exec("SELECT status FROM SC_Data.Issue WHERE uid=?", uid))
    if not row: return out(404, error="unknown issue")
    state = str(row[0][0]).lower()
    if state not in ("open", "workflow"): return out(409, error="issue is not open")
    call = iris.cls("CrunchCo.Setup.Loader").Call
    text = ("%s (by %s, %s UTC)" % (note, user or "unknown", datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M")))[:250]
    option = str(option or "")
    made, od = [], None
    try:
        if option:
            if state != "workflow": return out(409, error="issue is not waiting for a choice")
            a = json.loads(call("GET", "scdata/v1/issues/" + uid)).get("latestAnalysis") or {}
            sc = next((s for s in a.get("scenarios") or [] if str(s.get("optionNumber")) == option), None)
            if not sc: return out(400, error="unknown option")
            if sc["optionName"].startswith("Reorder from ") and sc["feasibility"] > 1:  # the option that orders: read the data now, SCO resolves its scenario after the choice
                try: od = iris.cls("CrunchCo.Issue.Options").Order(iris.cls("CrunchCo.Issue.Options").Gather(uid))
                except IndexError: od = None  # lot, shipment or location gone
                if not od or od["qty"] <= 0 or sc["optionName"] != od["name"] or not sc["description"].startswith(od["head"]): return out(409, error="the data changed since SCO prepared this option")
                made = iris.cls(__name__).PlaceOrder(uid, od)
            call("POST", "scbi/v1/completeissueworkflow/" + uid, json.dumps({"selectedOption": option, "comment": text}))
            for _ in range(120):  # the process confirms the choice, then SCO closes the issue: two polls of 5 s, so up to 10 s; the page does not wait for it
                if list(iris.sql.exec("SELECT status FROM SC_Data.Issue WHERE uid=?", uid))[0][0] == "closed": break
                time.sleep(0.25)
            else: return out(502, error="the choice was sent, but SCO has not closed the issue yet")
        else: call("POST", "scbi/v1/closeissue/" + uid, json.dumps({"comment": text}))
    except RuntimeError as e:
        iris.cls(__name__).Unplace(made)  # SCO did not take the choice: no order stays
        return out(409 if "already closed" in str(e) else 502, error=str(e)[:200])
    if option: iris.cls("CrunchCo.SAM.Sim").Choose(uid, option)  # records the choice in SCO's scenario run; a failure there does not undo the close
    try: call("PATCH", "scdata/v1/issues/" + uid, json.dumps({"resolutionUser": user or "unknown", "resolutionNote": text}))  # the note again: now and then SCO closes with its own "Issue closed through workflow ui" instead, and Done() would lose the issue
    except RuntimeError: pass  # closed all the same
    try: iris.cls("CrunchCo.BI.Dashboard").Refresh()  # keep the BI "open issues" pivot current
    except Exception: pass
    return out(200, uid=uid, closed=True, resolutionNote=text, **({"option": int(option)} if option else {}), **({"order": "CC-PO-" + uid} if od else {}))
}

/// Takes back a close made from the page: the same SCO issue opens again and SCO analyses it again (new options, after a few minutes). Returns JSON {"status": 200|404|409|502, ...}.
/// A purchase order the decision created goes first: if SCO does not delete it nothing else changes, and trying again goes on from there. The decision stays on record (CrunchCo.Data.UndoneDecision).
/// Same lock as CloseIssue: one close or undo per issue at a time.
ClassMethod ReopenIssue(uid As %String, user As %String) As %String
{
    Lock +^CrunchCo("lock","close",uid):0
    If '$test Quit {"status":409,"error":"this issue is being changed already"}.%ToJSON()
    Try { Set r = ..ReopenRun(uid, user) } Catch ex { Lock -^CrunchCo("lock","close",uid)  Throw ex }
    Lock -^CrunchCo("lock","close",uid)
    Quit r
}

ClassMethod ReopenRun(uid As %String, user As %String) As %String [ Language = python ]
{
    import iris, json
    from datetime import datetime, timezone
    out = lambda code, **k: json.dumps(dict(status=code, **k))
    me, call, one = iris.cls(__name__), iris.cls("CrunchCo.Setup.Loader").Call, lambda sql, *a: list(iris.sql.exec(sql, *a))
    row = one("SELECT processName, impactedObjectType, impactedObjectId, triggerObjectId, COALESCE(issueRegion,'') FROM SC_Data.Issue WHERE uid=?", uid)
    if not row: return out(404, error="unknown issue")
    was = next((x for x in me.Done() if x["issueId"] == uid), None)
    if not was: return out(409, error="this issue is not one closed from the page")
    # a newer issue about the same thing (the next damp spell) is the one to act on
    if one("SELECT TOP 1 1 FROM SC_Data.Issue WHERE status IN ('open','workflow') AND impactedObjectType=? AND impactedObjectId=? AND triggerObjectId=? AND COALESCE(issueRegion,'')=?", *row[0][1:]):
        return out(409, error="there is a newer open issue about the same thing")
    now, user = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S"), user or "unknown"
    have = lambda t, u: bool(one("SELECT 1 FROM SC_Data.%s WHERE uid=?" % t, u))
    made = [[p, t, u] for p, t, u in (("scdata/v1/purchaseorders", "PurchaseOrder", "CC-PO-" + uid), ("scdata/v1/purchaseorderlines", "PurchaseOrderLine", "CC-PO-" + uid + "-L1")) if have(t, u)]
    me.Unplace(made)
    if any(have(t, u) for _, t, u in made): return out(502, error="SCO did not delete the purchase order, the issue stays closed")
    note = "Undone by %s, %s UTC. It was: %s" % (user, now[:16], was["note"])
    try: call("PATCH", "scdata/v1/issues/" + uid, json.dumps({"status": "open", "closeTime": None, "resolutionType": "", "resolutionUser": "", "resolutionNote": note[:250]}))
    except RuntimeError as e: return out(502, error=str(e)[:200])
    d = iris.cls("CrunchCo.Data.UndoneDecision")._New()  # an object, not SQL: the demo user may only read our tables with SQL
    for k, v in (("issueId", uid), ("objectType", was["type"]), ("objectId", was["objectId"]), ("note", was["note"]), ("decidedBy", was["user"]), ("decidedAt", was["at"] + ":00"),
                 ("purchaseOrder", was.get("order", "")), ("undoneBy", user), ("undoneAt", now)): setattr(d, k, v)
    iris.check_status(d._Save())
    iris.gref("^CrunchCo").kill(["sim", uid])  # its scenario run is resolved with the old choice: the next sweep starts a new one
    if row[0][0]:
        try: call("POST", "scbi/v1/runissueanalysis/" + uid, json.dumps({"processName": row[0][0]}))
        except RuntimeError: pass  # SCO is still finishing the last run: HumidityService.RetryStalled asks again within the hour
    try: iris.cls("CrunchCo.BI.Dashboard").Refresh()
    except Exception: pass
    return out(200, uid=uid, reopened=True, **({"orderRemoved": was["order"]} if was.get("order") else {}))
}

}
