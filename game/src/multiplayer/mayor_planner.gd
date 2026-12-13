extends RefCounted
## A short street carries two three-deep blocks. Poll the real tile planes on
## each turn. The checkpoint stores sites and deadlines, never pending edits.
@warning_ignore_start("integer_division")

const G = CityToolIds.Group
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const PERIOD := [0, 15, 7, 3]
const RESERVE := [0, 900, 1500, 2200]
const MAX_STREETS := 48

var city: CityState
var own: CoopWorld
var actor: String
var plan: Dictionary
var level: int
var day: int
var origin: Vector2i
var goal: String
var behind := false
var surplus := 0
var developed := 0
var powered := 0
var watered := 0
var zones := Vector3i.ZERO
var traffic := 0
var reason := ""
var pending := -1
var world: SharedWorld
var owner := 0
var center: Vector2i
var purchase: Dictionary = {}


static func valid(value: Variant, size: int) -> bool:
	if not value is Dictionary or value.size() > 40 or size < 10:
		return false
	for key: Variant in value:
		if key == "streets":
			if not value[key] is Array or value[key].size() > MAX_STREETS:
				return false
			for index: Variant in value[key]:
				if not CoopWorld.whole_number(index, 0, size * size - 1) or int(index) / size + 8 >= size or int(index) % size + 4 >= size:
					return false
		elif not CoopWorld.whole_number(value[key], -2147483648, 2147483647):
			return false
	for field in ["best", "aux"]:
		if value.has(field) and not CoopWorld.whole_number(value[field], -1 if field == "best" else 0, size * size - 1):
			return false
	if value.has("origin"):
		return value.has("streets") and not value.streets.is_empty() and CoopWorld.whole_number(value.origin, 0, size * size - 1) and int(value.origin) + 4 == int(value.streets[0])
	return true


func choose(session: CoopSession, key: String, municipality: CoopWorld, member: Dictionary) -> Dictionary:
	own = municipality
	city = own.city
	world = session.world
	actor = key
	if not world is RegionWorld:
		owner = world.actors.find(actor) + 1
		var placement: Array = session.starts.positions.get(actor, {}).get("point", [])
		if placement.size() != 2:
			return {}
		center = Vector2i(int(placement[0]), int(placement[1]))
	level = int(member.ai_level)
	plan = member.plan
	day = city.age_in_days()
	if own.engine.active_disaster_type != 0:
		return emergency()
	if plan.has("dispatch"):
		plan.erase("dispatch")
		plan.next = day
		if not own.dispatch_owners.is_empty():
			return {"kind": "recall"}
	var annual := own.engine.pending_interaction == "annual_budget"
	if not annual and day < int(plan.get("next", 0)):
		return {}
	plan.next = day + PERIOD[level]
	if not annual and (city.document.sc2x_metadata.extensions.has("multiplayer_military") or own.engine.pending_interaction in ["military_proposal", "military_notice"]):
		return {"kind": "decision", "accept": false}
	goal = session.goal.kind
	if goal != "endless":
		var score := session.goal.world_value(world, actor, session.loans)
		for other: String in world.actors:
			if other != actor and session.members[other].get("ranked", true) and session.goal.world_value(world, other, session.loans) > score:
				behind = true
				break
	plan["behind"] = int(behind)
	if not annual and plan.has("switch_cell"):
		return regional()
	var budget := finance(annual)
	if annual or not budget.is_empty():
		return budget
	if plan.has("quote_cell"):
		return regional()
	if not plan.has("origin"):
		if owner != 0:
			if not locate_shared():
				return purchase
		elif not locate():
			return {}
	origin = point(int(plan.origin))
	survey()
	var repair := utilities()
	if not repair.is_empty() or reason == "wait":
		return repair
	if city.funds() < RESERVE[level] or (surplus < 0 and city.funds() + surplus * level < RESERVE[level]):
		return {}
	if day < int(plan.get("verify", 0)):
		return {}
	var expansion := regional()
	if not expansion.is_empty():
		return expansion
	return develop()


func finance(annual: bool) -> Dictionary:
	var rates := BudgetPhase.funding_values(city)
	var report := BudgetReport.capture(city, rates, false)
	surplus = report.estimated_cash
	var crisis: bool = city.funds() < RESERVE[level] or city.funds() + surplus * level < RESERVE[level]
	var save := goal == "wealth" and behind
	var tax := 12 if crisis else (9 + level if save else 7)
	if behind and goal == "population" and not crisis and city.funds() > RESERVE[level] * 2:
		tax = 7 - level
	var changed := false
	for index in rates.size():
		if index in [3, 4]:
			continue
		var value := tax if index < 3 else (65 if crisis else 100)
		changed = changed or rates[index] != value
		rates[index] = value
	if annual or (changed and day >= int(plan.get("budget", 0))):
		plan.budget = day + (PERIOD[level] if crisis else 50)
		return {"kind": "budget", "values": Array(rates), "auto": true}
	var bonds := city.document.misc_u32(Sc2MiscLayout.BONDS)
	if bonds > 0 and city.funds() > BondCommand.BOND_VALUE + RESERVE[level] + 4500 and day >= int(plan.get("debt", 0)):
		plan.debt = day + CityCalendar.DAYS_PER_YEAR
		return {"kind": "repay"}
	if crisis and bonds == 0 and surplus > 0 and day >= int(plan.get("debt", 0)):
		plan.debt = day + CityCalendar.DAYS_PER_YEAR
		var quote := BondCommand.issue(CityState.copy_for_edit(city))
		if quote.confirmation_required and surplus > BondCommand.BOND_VALUE * quote.rate / 100 + 500:
			return {"kind": "bond"}
	return {}


func emergency() -> Dictionary:
	# Disasters can suspend the calendar. Dispatch once per incident.
	if plan.has("dispatch"):
		return {}
	var target := DisasterFocus.find_point(city)
	if target.x < 0:
		return {}
	# A marker occupies the burning tile. Suppression acts from an adjacent
	# tile, and a unit cannot share an overlay with the incident itself.
	var order := [CityToolIds.Dispatch.FIRE, CityToolIds.Dispatch.MILITARY, CityToolIds.Dispatch.POLICE]
	if own.engine.active_disaster_type in [3, 13]:
		order.reverse()
	for radius in range(1, 7):
		for direction: Vector2i in RegionRules.DIRECTIONS:
			var site := target + direction * radius
			if tile(site) < 0 or (owner != 0 and world.owners[tile(site)] != owner) or city.is_water(site.x, site.y) or city.text_overlay_id(site.x, site.y) != 0:
				continue
			for tool in order:
				if own.engine.dispatch_capacity[tool] > 0:
					plan.dispatch = day
					return build(G.DISPATCH, tool, site)
	return {}


func point(index: int) -> Vector2i:
	return Vector2i(index / city.map_size, index % city.map_size)


func tile(p: Vector2i) -> int:
	return city.index_of(p.x, p.y)


func clear_site(p: Vector2i, width: int, height: int) -> bool:
	if p.x < 1 or p.y < 1 or p.x + width >= city.map_size or p.y + height >= city.map_size:
		return false
	for x in range(p.x, p.x + width):
		for y in range(p.y, p.y + height):
			var i := x * city.map_size + y
			if owner != 0 and not available(i):
				return false
			if city.terrain[i] != 0 or city.tile_flags[i] & Sc2TileFlags.WATER or city.buildings[i] >= B.POWER_LINE_FIRST or city.buildings[i] == B.RADIOACTIVE_WASTE or city.zones[i] & 15:
				return false
	return true


func available(index: int) -> bool:
	return world.owners[index] == owner or (world.owners[index] == 0 and world.protection[index] in [0, owner])


func locate_shared() -> bool:
	# Search expanding rings around the assigned parcel. A paid site needs
	# a legal edge connection from the parcel, even on a narrow coast.
	var cursor := clampi(int(plan.get("scan", 0)), 0, 4095)
	var best := int(plan.get("best", -1))
	var quality := int(plan.get("quality", -100000))
	for n in mini(24, 4096 - cursor):
		var radius := ceili((sqrt(float(cursor + 1)) - 1) * 0.5)
		var offset := Vector2i.ZERO
		if radius > 0:
			var step := cursor - (radius * 2 - 1) ** 2
			var edge := step / (2 * radius)
			var along := step % (2 * radius) - radius
			offset = [Vector2i(along, -radius), Vector2i(radius, along),
				Vector2i(-along, radius), Vector2i(-radius, -along)][edge]
		cursor += 1
		var p := center - Vector2i(4, 4) + offset
		if clear_site(p, 8, 8):
			var score := 0
			for dx in 8:
				for dy in 8:
					score += int(world.owners[tile(p + Vector2i(dx, dy))] == owner)
			# Paying for a few more tiles can avoid a dead end at the coast.
			for row in level:
				if not clear_site(p + Vector2i(0, 8 + row * 4), 8, 4):
					break
				score += 14 * level
			if level > 1 and clear_site(p + Vector2i(8, 0), 8, 8):
				score += 18 * level
			score -= radius
			if score > quality and acquire(p, Vector2i(8, 8), 5000, true):
				best = tile(p)
				quality = score
		if best >= 0 and radius >= level * 3:
			break
	plan.scan = cursor % 4096
	plan.next = day if cursor < 4096 else day + 100
	if best >= 0 and cursor >= (level * 6 - 1) ** 2:
		var site := point(best)
		plan.erase("best")
		plan.erase("quality")
		if clear_site(site, 8, 8) and acquire(site, Vector2i(8, 8), 5000, true):
			plan.next = day + PERIOD[level]
			if not purchase.is_empty():
				plan.best = best
				plan.quality = quality
				return false
			plan.origin = best
			plan.streets = [best + 4]
			return true
	else:
		plan.best = best
		plan.quality = quality
	purchase.clear()
	return false


func acquire(p: Vector2i, extent: Vector2i, investment: int, founding := false) -> bool:
	purchase = {}
	var selected: Array[int] = []
	for dx in extent.x:
		for dy in extent.y:
			var i := tile(p + Vector2i(dx, dy))
			if i < 0 or not available(i):
				return false
			if world.owners[i] != owner:
				selected.append(i)
	if selected.is_empty():
		return true
	var allowed := MultiplayerLandRules.purchasable(city, world.owners, world.protection, owner, selected, false)
	if allowed.size() != selected.size() and founding:
		var near := center.clamp(p, p + extent - Vector2i.ONE)
		var link := near
		while link != center and selected.size() < 140:
			link += Vector2i(signi(center.x - link.x), 0) if link.x != center.x else Vector2i(0, signi(center.y - link.y))
			var i := tile(link)
			if i < 0 or not available(i):
				return false
			if world.owners[i] == owner:
				break
			if i not in selected:
				selected.append(i)
		allowed = MultiplayerLandRules.purchasable(city, world.owners, world.protection, owner, selected, true)
	if allowed.size() != selected.size() or city.funds() < selected.size() * world.land_price + investment + RESERVE[level]:
		return false
	purchase = {"kind": "land_buy", "tiles": allowed, "include_water": founding,
		"start": [p.x, p.y], "finish": [p.x + extent.x - 1, p.y + extent.y - 1]}
	return true


func locate() -> bool:
	# Visit a repeatable, dispersed sample. A large map never triggers a
	# full-map pass on one frame. Prefer room for future service corridors.
	var span := city.map_size - 9
	var count := span * span
	var cursor := maxi(0, int(plan.get("scan", 0)))
	var best := int(plan.get("best", -1))
	if best >= 0 and not clear_site(point(best), 8, 8):
		best = -1
	var quality := int(plan.get("quality", -1)) if best >= 0 else -1
	for n in 64:
		var i := (cursor * (span + 1) + count / 2) % count
		cursor += 1
		var p := Vector2i(1 + i / span, 1 + i % span)
		if clear_site(p, 8, 8):
			var score := 0
			for direction: Vector2i in [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.LEFT]:
				for length in range(1, level + 1):
					if not clear_site(p + direction * length * 8, 8, 8):
						break
					score += 1
			if score > quality:
				quality = score
				best = tile(p)
			if quality >= level * 2:
				break
		if cursor >= count:
			break
	if best >= 0 and (quality >= level * 2 or cursor >= mini(count, level * 256)):
		plan.origin = best
		plan.streets = [best + 4]
		return true
	plan.scan = cursor % count
	plan.best = best
	plan.quality = quality
	if cursor < count:
		plan.next = day
	else:
		plan.next = day + 100
	return false


func survey() -> void:
	for index: Variant in plan.streets:
		var p := point(int(index))
		if tile(p + Vector2i(7, 3)) < 0:
			continue
		traffic = maxi(traffic, city.traffic_density(p.x + 4, p.y + 2))
		for x in range(p.x + 1, p.x + 8):
			for y in range(p.y + 1, p.y + 4):
				var i := city.index_of(x, y)
				var zone := city.zones[i] & 15
				if zone < 1 or zone > 6:
					continue
				zones[(zone - 1) / 2] += 1
				if city.buildings[i] >= B.DEVELOPED_FIRST:
					developed += 1
					powered += int(city.is_powered(x, y))
					watered += int(city.is_watered(x, y))


func utilities() -> Dictionary:
	var plant := origin + Vector2i.ONE
	if city.buildings[tile(plant)] != B.COAL_POWER:
		if clear_site(origin, 4, 4):
			return build(G.POWER, CityToolIds.Power.COAL, plant)
		reason = "wait"
		return {}
	var first := origin + Vector2i(0, 4)
	if plan.has("aux"):
		var auxiliary := point(int(plan.aux))
		if city.buildings[tile(auxiliary)] != B.COAL_POWER and clear_site(auxiliary - Vector2i.ONE, 4, 4):
			return build(G.POWER, CityToolIds.Power.COAL, auxiliary)
	var road := origin + Vector2i(4, 0)
	if not road_at(road):
		return build(G.ROADS, 0, road, road + Vector2i(0, 3))
	for index: Variant in plan.streets:
		var p := point(int(index))
		var end := p + Vector2i(7, 3)
		if tile(end) < 0:
			continue
		var street := p + Vector2i(4, 0)
		if p.y == first.y and p.x != first.x and not road_at(street + Vector2i.UP):
			return build(G.ROADS, 0, street - Vector2i(0, 3), street + Vector2i(0, 3))
		for y in 4:
			if not road_at(street + Vector2i(0, y)):
				return build(G.ROADS, 0, street + Vector2i(0, y), street + Vector2i(0, 3))
		for x in 8:
			var cable := p + Vector2i(x, 0)
			var id := city.buildings[tile(cable)]
			if not wire(id):
				return build(G.POWER, 0, p, p + Vector2i(7, 0))
		var pump := p + Vector2i(0, 1)
		if city.buildings[tile(pump)] != B.WATER_PUMP:
			return build(G.WATER, CityToolIds.Water.PUMP, pump)
		if not city.is_piped(p.x + 7, p.y):
			return build(G.WATER, 0, p, p + Vector2i(7, 0))
		# Additional powered pumps form a continuous trunk. Dry cities with
		# low groundwater need more sources, particularly as density rises.
		var demand := developed + 16 + level * 3
		var capacity := maxi(1, city.document.misc_u32(Sc2MiscLayout.WATER_LEVEL) * 5 + 6)
		var pumps := city.document.misc_u32(Sc2MiscLayout.TILE_COUNTS + B.WATER_PUMP * 4)
		for dy in [2, 3]:
			var trunk := p + Vector2i(0, dy)
			if city.buildings[tile(trunk)] == B.WATER_PUMP:
				continue
			if developed >= 9 and (capacity * pumps < demand or watered * 10 < developed * (5 + level)) and city.funds() >= RESERVE[level] + 100 and clear_site(trunk, 1, 1):
				return build(G.WATER, CityToolIds.Water.PUMP, trunk)
			if tile(p + Vector2i(0, 4)) in plan.streets:
				if not wire(city.buildings[tile(trunk)]):
					return build(G.POWER, 0, trunk)
				if not city.is_piped(trunk.x, trunk.y):
					return build(G.WATER, 0, trunk)
	if own.engine.power_usage_percent >= 100 - 6 * level and not plan.has("aux") and city.funds() >= RESERVE[level] + 4000:
		for index: Variant in plan.streets:
			var extra := point(int(index)) + Vector2i(0, 4)
			if clear_site(extra, 4, 4):
				plan.aux = tile(extra + Vector2i.ONE)
				return build(G.POWER, CityToolIds.Power.COAL, extra + Vector2i.ONE)
	if developed > 15 and watered < developed and city.funds() >= RESERVE[level] + 250:
		var tower := origin + Vector2i(5, 2)
		if clear_site(tower, 2, 2):
			return build(G.WATER, CityToolIds.Water.TOWER, tower)
	if developed > 4 and powered * 4 < developed * 3:
		reason = "wait"
	return {}


func road_at(p: Vector2i) -> bool:
	var id := city.buildings[tile(p)]
	return (id >= B.FIRST_ROAD and id <= B.LAST_ROAD) or id in [B.ROAD_POWER_CROSSING_1, B.ROAD_POWER_CROSSING_2]


func wire(id: int) -> bool:
	return (id >= B.POWER_LINE_FIRST and id <= B.POWER_LINE_LAST) or id in [B.ROAD_POWER_CROSSING_1, B.ROAD_POWER_CROSSING_2]


func develop() -> Dictionary:
	var total := zones.x + zones.y + zones.z
	var rush := goal == "population" and behind
	if total >= 18 and developed * 100 < total * (55 - level * 11):
		return {}
	if goal == "wealth" and behind and total >= 36 and surplus < 50 * level:
		return {}
	var service := service_needed()
	if service >= 0:
		var spare := origin + Vector2i(5, 1)
		if clear_site(spare, 3, 3):
			return build(G.SERVICES if service < 3 else G.EDUCATION, service % 3, spare + Vector2i.ONE)
	for index: Variant in plan.streets:
		var p := point(int(index))
		for side in [1, 5]:
			var lot := p + Vector2i(side, 1)
			if not clear_site(lot, 3, 3):
				continue
			if service >= 0:
				return build(G.SERVICES if service < 3 else G.EDUCATION, service % 3, lot + Vector2i.ONE)
			var group := zone_type(rush)
			var dense := total >= (4 - level) * 9 and (watered * 3 >= developed or rush or level == 3)
			return build(group, int(dense), lot, lot + Vector2i(2, 2))
	if plan.streets.size() >= MAX_STREETS:
		plan.full = 1
		return {}
	if level == 1 and day / 75 % 3 == 2:
		return {}
	var options: Array[Vector2i] = []
	for index: Variant in plan.streets:
		var p := point(int(index))
		if traffic < 120 or p.y > origin.y + 4:
			options.append(p + Vector2i(0, 4))
		if p.y == origin.y + 4:
			options.append(p + Vector2i(8, 0))
			options.append(p - Vector2i(8, 0))
			if traffic >= 120:
				options.append(p + Vector2i(0, 4))
	for p in options:
		if not clear_site(p, 8, 4):
			continue
		if p.y == origin.y + 4:
			var root := Vector2i(p.x + 4, origin.y)
			var direction := signi(p.x - origin.x)
			if not clear_site(root, 1, 4):
				continue
			var start := root - Vector2i(7 * direction, 0)
			if not clear_site(Vector2i(mini(start.x, root.x), root.y), 8, 1):
				continue
			if owner != 0:
				if not acquire(p - Vector2i(0, 4), Vector2i(8, 8), 550):
					continue
				if not purchase.is_empty():
					return purchase
			pending = tile(p)
			return build(G.ROADS, 0, start, root)
		if owner != 0:
			if not acquire(p, Vector2i(8, 4), 450):
				continue
			if not purchase.is_empty():
				return purchase
		plan.streets.append(tile(p))
		return utilities()
	plan.full = 1
	return {}


func service_needed() -> int:
	if surplus < 100 or city.funds() < RESERVE[level] + 1000:
		return -1
	var ids := [B.FIRE_STATION, B.POLICE_STATION, B.SCHOOL, B.HOSPITAL]
	for i in ids.size():
		if city.population() >= (i + 1) * (1100 - 120 * level) and city.document.misc_u32(Sc2MiscLayout.TILE_COUNTS + int(ids[i]) * 4) == 0:
			return [1, 0, 3, 2][i]
	return -1


func zone_type(rush: bool) -> int:
	if zones.x == 0:
		return G.RESIDENTIAL
	if zones.z == 0:
		return G.INDUSTRIAL
	var demand := city.rci_demand()
	if zones.x < zones.y + zones.z or (rush and zones.x < zones.y + zones.z + level * 9):
		return G.RESIDENTIAL
	if zones.y == 0 or demand.y - zones.y * 5 > demand.z - zones.z * 5:
		return G.COMMERCIAL
	return G.INDUSTRIAL


func regional() -> Dictionary:
	if not world is RegionWorld or world.campaign == null:
		return {}
	var campaign: RegionCampaign = world.campaign
	if plan.has("switch_cell"):
		var id := int(plan.switch_cell)
		return {"kind": "region_switch", "cell": [id / campaign.edge, id % campaign.edge]}
	if plan.has("quote_cell"):
		var id := int(plan.quote_cell)
		return {"kind": "region_buy", "cell": [id / campaign.edge, id % campaign.edge],
			"quote_revision": int(plan.get("quote_revision", -1))}
	if not plan.has("full") or goal == "wealth" or day < int(plan.get("review", 0)):
		return {}
	var cost := RegionRules.ANNUAL_ADMINISTRATION * campaign.own_count(actor)
	if city.population() < 500 or city.funds() < RESERVE[level] + 6000 + cost * 3:
		return {}
	plan.review = day + CityCalendar.DAYS_PER_YEAR
	for n in campaign.edge * campaign.edge:
		var id := (n + int(plan.get("area", 0))) % (campaign.edge * campaign.edge)
		var cell := Vector2i(id / campaign.edge, id % campaign.edge)
		if campaign.available_to(actor, cell):
			plan.area = id + 1
			return {"kind": "region_offer", "cell": [cell.x, cell.y]}
	return {}


func build(group: int, tool: int, start: Vector2i, finish := Vector2i(-1, -1)) -> Dictionary:
	if finish.x < 0:
		finish = start
	var catalog := ToolCatalog.tool(group, tool)
	if catalog == null or not ToolAvailability.is_available(city, group, tool):
		return {}
	var cost := catalog.cost * (absi(finish.x - start.x) + 1) * (absi(finish.y - start.y) + 1)
	if owner != 0:
		var size := maxi(1, catalog.area)
		var corner := start - Vector2i.ONE if size > 2 else start.min(finish)
		var extent := Vector2i.ONE * size if size > 1 else start.max(finish) - corner + Vector2i.ONE
		if not acquire(corner, extent, cost):
			return {}
		if not purchase.is_empty():
			return purchase
	if cost > city.funds() and group != G.DISPATCH:
		return {}
	return {"kind": "build", "group": group, "tool": tool, "start": [start.x, start.y],
		"finish": [finish.x, finish.y], "path": [], "dragged": start != finish, "connection": 0}


func complete(command: Dictionary, result: Dictionary) -> void:
	if not result.ok:
		plan.erase("quote_cell")
		var signature := hash([command.kind, command.get("start"), command.get("group"), command.get("tool")]) & 0x7fffffff
		var failures := int(plan.get("failures", 0)) + 1 if plan.get("failure") == signature else 1
		plan.failure = signature
		plan.failures = mini(failures, 6)
		plan.next = day + 50 * int(plan.failures)
		return
	if pending >= 0:
		plan.streets.append(pending)
	if command.kind == "build" and command.group == G.POWER and developed > 0:
		plan.verify = day + 15
	if command.kind == "region_offer":
		var campaign: RegionCampaign = world.campaign
		var offer: Dictionary = result.region_offer
		var count := campaign.own_count(actor)
		var check := RegionRules.purchase_check(campaign.own_funds(actor), campaign.own_debt(actor),
			campaign.commitments(actor), offer.price, count)
		var reserve: int = RESERVE[level] + 6000 + 2 * count * RegionRules.ANNUAL_ADMINISTRATION
		if check.ok and check.available - check.required >= reserve and offer.flat >= 256:
			plan.quote_cell = int(plan.area) - 1
			plan.quote_revision = offer.quote_revision
	elif command.kind == "region_buy":
		plan.switch_cell = plan.quote_cell
		plan.erase("quote_cell")
	elif command.kind == "region_switch":
		plan.clear()
