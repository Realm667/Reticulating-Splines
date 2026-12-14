extends RefCounted
## Compare the cost of a new neighbourhood on the far side of a
## pass with extending a blocked street on the near side.
@warning_ignore_start("integer_division")
const G = CityToolIds.Group
const H = CityToolIds.Roads
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const DIR := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]

var city: CityState
var plan: Dictionary
var ai: RefCounted


func _init(planner: RefCounted) -> void:
	ai = planner
	plan = ai.plan
	city = ai.city


# On steep terrain, repeated small cuts can spend the entire surplus
# before the town can fund a pass. Reserve a limited planning period,
# then return to ordinary infill even if no viable route was found.
func reserve_pass() -> bool:
	if not plan.has("full") or ai.developed < 1100 or city.population() >= 105000 or ai.goal != "endless":
		return false
	if ai.surplus < 300 or ai.own.engine.power_usage_percent >= 97 or ai.day < int(plan.get("valley_due", 0)):
		return false
	if ai.day >= int(plan.get("pass_due", 0)):
		plan.pass_due = ai.day + 15000
		if ai.Districts.new(ai).steep_foundation() and city.rci_demand().x > 500:
			plan.pass_until = ai.day + 9000
	if ai.day >= int(plan.get("pass_until", 0)):
		return false
	return city.funds() < ai.reserve() + (14000 if plan.has("terrace") else 18000)


func annual_return(lots: int) -> int:
	# Spread fixed overhead over the new lots. Charge half the current
	# tax yield for marginal service and network costs.
	var report := BudgetReport.capture(city, BudgetPhase.funding_values(city), false)
	var gross := report.estimated[0] + report.estimated[1] + report.estimated[2]
	var margin := mini(gross, (gross + ai.surplus) / 2)
	return maxi(1, margin * lots / maxi(ai.developed, 1))


func search() -> Dictionary:
	if ai.day < int(plan.get("valley_due", 0)) or ai.surplus < 240 or city.funds() < ai.reserve() + (13500 if plan.has("terrace") else 17000):
		return {}
	if plan.streets.size() >= maxi(48, city.buildings.size() / 32):
		return {}
	var express := rail_valley()
	if not express.is_empty():
		return express
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("valley_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + 1024)
	var best := -1
	var value := 100000
	var target := -1
	var pass_index := posmod(int(plan.get("valley_turn", 0)), 12)
	var span := 4 + pass_index * 3 % 11
	var examined := 0
	for i in range(cursor, end):
		if not city.buildings[i] in [B.ROAD_STRAIGHT_1, B.ROAD_STRAIGHT_2, B.ROAD_CURVE_1, B.ROAD_CURVE_2, B.ROAD_CURVE_3, B.ROAD_CURVE_4]:
			continue
		var road: Vector2i = ai.point(i)
		for axis: Vector2i in [Vector2i.UP, Vector2i.DOWN]:
			var p := road + axis * span - Vector2i(4, 7 if axis.y < 0 else 0)
			if p.y == ai.origin.y:
				continue
			var grade: int = ai.grade_score(p, 8)
			if grade >= 100000:
				continue
			var cut := 0
			var steep := 0
			var water := 0
			var blocked := false
			var prev := city.land_altitude(road.x, road.y)
			for k in range(1, span):
				var q := road + axis * k
				var j: int = ai.tile(q)
				if city.buildings[j] >= B.SMALL_PARK or city.zones[j] & 15 or ai.owner and not ai.available(j):
					blocked = true
					break
				var h := city.land_altitude(q.x, q.y)
				cut += absi(prev - h)
				steep += int(city.terrain[j] > 4)
				water += int(city.is_water(q.x, q.y))
				prev = h
			if blocked:
				continue
			examined += 1
			var cost := grade + 10 * span + 45 * steep + cut * 8 + water * 25
			if ai.level == 3:
				# Reserve the next two streets in the comparison. A cheap
				# isolated crossing can require another generator soon.
				cost -= 4 * hinterland(p)
			if cost < value:
				best = ai.tile(p)
				target = i
				value = cost
		if examined >= (10 if ai.level == 3 else 4):
			end = i + 1
			break
	plan.valley_walk = end % total
	if end == total:
		plan.valley_turn = (pass_index + 1) % 12
		plan.valley_due = ai.day + 40
	if best < 0:
		return {}
	var p: Vector2i = ai.point(best)
	var road: Vector2i = ai.point(target)
	var gate := p + Vector2i(4, 7 if road.y > p.y else 0)
	var order := {}
	if not ai.clear_site(p, 8, 8):
		order = ai.grade(p, 8)
		if order.is_empty():
			return {}
	# Price the whole first stage, including the land, feeder, local
	# generator and water. Test the road on the actual resulting grade.
	var copy := CityState.copy_for_edit(city)
	var price := 6500
	if order.get("kind") == "build":
		var path: Array[Vector2i] = []
		for v: Array in order.path:
			path.append(Vector2i(v[0], v[1]))
		var ground := TerrainCommand.apply_path(copy, G.BULLDOZER, order.tool, Vector2i(order.start[0], order.start[1]), path)
		if not ground.ok:
			return {}
		price += ground.cost
	elif not order.is_empty():
		plan.valley_walk = cursor
		return order
	var quote := route(copy, road, gate)
	if quote.is_empty():
		return {}
	price += quote.cost
	var lots := 27 + hinterland(p)
	var annual := annual_return(lots)
	if price * 12 / 10 > annual * 150 or price > city.funds() - ai.reserve() - 3000:
		return {}
	if ai.owner:
		var extra := PackedInt32Array()
		var dir := (gate - road).sign()
		for k in range(1, absi(road.y - gate.y)):
			extra.append(ai.tile(road + dir * k))
		if not ai.acquire(p, Vector2i(8, 8), price, true, extra):
			return {}
		if not ai.purchase.is_empty():
			plan.valley_walk = cursor
			return ai.purchase
	plan.outpost = best
	plan.access_road = target
	plan.outpost_until = ai.day + 600
	return order if not order.is_empty() else resume()


func hinterland(p: Vector2i) -> int:
	var lots := 0
	for dir: Vector2i in DIR:
		var site := p + dir * 8
		if ai.clear_site(site, 8, 8, true):
			lots += 30
	return lots


func route(map: CityState, road: Vector2i, gate: Vector2i) -> Dictionary:
	var dir := (gate - road).sign()
	var start := road + dir
	var distance := absi(gate.y - road.y)
	var bridge := -1
	var tunnel := -1
	for k in range(1, distance):
		var q := road + dir * k
		var b := map.building_id(q.x, q.y)
		if b >= B.TUNNEL_FIRST and b <= B.TUNNEL_LAST:
			tunnel = k
		if map.is_water(q.x, q.y):
			bridge = 3 if distance > 7 else 2
	if tunnel >= 0:
		start = road + dir * (tunnel + 1)
	var test := NetworkCommand.apply(CityState.copy_for_edit(map), G.ROADS, H.ROAD, start, gate, bridge, 0)
	if test.ok and not test.stopped_early and not test.dry_points.is_empty() and test.dry_points.back() == gate:
		return {"tool": H.ROAD, "start": start, "end": gate, "cost": test.cost, "bridge": bridge}
	if tunnel >= 0 or bridge >= 0 or not ToolAvailability.is_available(city, G.ROADS, H.TUNNEL):
		return {}
	# The native dig checks depth, headroom and the opposite portal.
	for k in range(1, mini(5, distance)):
		var p := road + dir * k
		if map.terrain_id(p.x, p.y) not in [1, 2, 3, 4]:
			continue
		var copy := CityState.copy_for_edit(map)
		var dig := TunnelCommand.apply(copy, G.ROADS, H.TUNNEL, p, 1)
		if not dig.ok or (dig.finish - p).sign() != dir or (gate - dig.finish).sign() != dir:
			continue
		var link := NetworkCommand.apply(copy, G.ROADS, H.ROAD, dig.finish + dir, gate, -1, 0)
		if not link.ok or link.stopped_early or link.dry_points.is_empty() or link.dry_points.back() != gate:
			continue
		if k > 1 and not ai.road_at(p - dir):
			var entry := NetworkCommand.apply(copy, G.ROADS, H.ROAD, start, p - dir, -1, 0)
			if not entry.ok or entry.stopped_early or entry.dry_points.is_empty() or entry.dry_points.back() != p - dir:
				continue
			return {"tool": H.ROAD, "start": start, "end": p - dir, "cost": dig.cost + link.cost + entry.cost, "bridge": -1}
		return {"tool": H.TUNNEL, "start": p, "end": p, "cost": dig.cost + link.cost, "bridge": -1}
	return {}


# Look for a short extension to a live line before committing to a
# separate generator and its recurring replacement cost. The new
# street's standard crossbar supplies the other side of the road.
func feeder(p: Vector2i) -> Dictionary:
	if not plan.has("terrace") or ai.own.engine.power_usage_percent > 80:
		return {}
	var cheapest := ToolCatalog.tool(G.POWER, CityToolIds.Power.GAS).cost
	var order := {}
	for dir: Vector2i in DIR:
		var end := p + Vector2i(5 if dir.x > 0 else (1 if dir.y > 0 else 0), 4)
		for distance in range(1, 25):
			var q := end + dir * distance
			var i: int = ai.tile(q)
			if i < 0 or ai.owner and ai.world.owners[i] != ai.owner:
				break
			if not city.tile_flags[i] & Sc2TileFlags.POWERED:
				if city.zones[i] & 15 or city.is_water(q.x, q.y) or city.buildings[i] >= B.DEVELOPED_FIRST:
					break
				continue
			var start := q - dir
			var copy := CityState.copy_for_edit(city)
			var line := NetworkCommand.apply(copy, G.POWER, 0, start, end, -1, 0)
			if not line.ok or line.stopped_early or line.cost <= 0 or line.cost >= cheapest:
				break
			if not PowerPhase.run(copy, SimRandom.new(1)).ok or not copy.is_powered(end.x, end.y):
				break
			if line.cost + 1500 + ai.reserve() > city.funds():
				break
			cheapest = line.cost
			order = ai.build(G.POWER, 0, start, end)
			if order.get("kind") == "build":
				order.limit = cheapest
			break
	return order


func cancel() -> Dictionary:
	plan.erase("feeder_attempt")
	plan.erase("express")
	plan.erase("outpost")
	plan.erase("outpost_until")
	plan.erase("access_road")
	plan.valley_due = ai.day + 150
	return {}


func resume() -> Dictionary:
	var p: Vector2i = ai.point(int(plan.outpost))
	var road: Vector2i = ai.point(int(plan.access_road))
	var gate := p + Vector2i(4, 7 if road.y > p.y else 0)
	if ai.day >= int(plan.outpost_until) or (not plan.has("express") and not ai.road_at(road)):
		return cancel()
	if plan.has("express"):
		var railway := link_valley(road, p + Vector2i(5, int(plan.express)))
		if not railway.is_empty() or not plan.has("outpost"):
			return railway
	elif not ai.road_at(gate):
		var quote := route(city, road, gate)
		if quote.is_empty() or quote.cost + 6000 + ai.reserve() > city.funds():
			return cancel()
		var order: Dictionary = ai.build(G.ROADS, quote.tool, quote.start, quote.end)
		if order.get("kind") == "build":
			order.limit = quote.cost
			if quote.tool == H.TUNNEL:
				order.confirmation = 1
			elif quote.bridge >= 0:
				order.bridge = quote.bridge
		return order if not order.is_empty() else cancel()
	for y in range(8):
		var q := p + Vector2i(4, y)
		if not ai.road_at(q):
			if not ai.clear_site(q, 1, 1):
				return cancel()
			return ai.build(G.ROADS, H.ROAD, q)
	var linked := false
	if plan.has("feeder_attempt"):
		var copy := CityState.copy_for_edit(city)
		if PowerPhase.run(copy, SimRandom.new(1)).ok:
			for dx in [0, 1, 5]:
				linked = linked or copy.is_powered(p.x + dx, p.y + 4)
	elif ai.Sites.plant_tool(city.building_id(p.x, p.y)) < 0 and ai.clear_site(p, 4, 4):
		var cable := feeder(p)
		if not cable.is_empty():
			plan.feeder_attempt = 1
			return cable
	if linked and ai.clear_site(p + Vector2i.RIGHT, 3, 4) and plan.has("blocks") and plan.blocks.size() < city.buildings.size() / 12:
		var area := p + Vector2i.UP
		plan.blocks.append([ai.tile(area), 5, 6, ai.tile(p + Vector2i(1, 4)), G.RESIDENTIAL, 1, 0, 2])
	elif not linked and ai.Sites.plant_tool(city.building_id(p.x, p.y)) < 0:
		if not ai.clear_site(p, 4, 4):
			return cancel()
		var tool := CityToolIds.Power.COAL
		if plan.has("terrace") and ai.own.engine.power_usage_percent <= 80 and ToolAvailability.is_available(city, G.POWER, CityToolIds.Power.GAS):
			tool = CityToolIds.Power.GAS
		else:
			for candidate: int in [CityToolIds.Power.NUCLEAR, CityToolIds.Power.FUSION]:
				if ToolAvailability.is_available(city, G.POWER, candidate) and ToolCatalog.tool(G.POWER, candidate).cost + ai.reserve() + 9000 <= city.funds():
					tool = candidate
		return ai.build(G.POWER, tool, p + Vector2i.ONE)
	if ai.tile(p) + 4 not in plan.streets:
		plan.streets.append(ai.tile(p) + 4)
	plan.satellite = ai.tile(p)
	plan.erase("full")
	plan.erase("route_scan")
	plan.erase("review_blocks")
	plan.front = 0
	plan.walk = 0
	cancel()
	plan.valley_due = ai.day + (2400 if linked else (4500 if plan.has("terrace") else 6000))
	return {}


# If the surface route is impassable, compare a direct subway from
# an existing residential or employment street to a second centre.
func rail_valley() -> Dictionary:
	const R = CityToolIds.Rail
	if not ToolAvailability.is_available(city, G.RAIL, R.SUBWAY_STATION) or ai.day < int(plan.get("express_due", 0)):
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("express_walk", 0)), 0, total - 1)
	var stop := mini(total, cursor + 1024)
	var turn := posmod(int(plan.get("express_turn", 0)), 23)
	var span := 10 + (turn * 11) % 23
	var best := 100000
	var source := Vector2i(-1, -1)
	var town := source
	var checks := 0
	var transit: RefCounted = ai.Transit.new(ai)
	for i in range(cursor, stop):
		if not city.tile_flags[i] & Sc2TileFlags.POWERED or city.terrain[i] or city.underground[i]:
			continue
		if city.zones[i] & 15 not in [1, 2, 3, 4, 5, 6] or city.buildings[i] < B.DEVELOPED_FIRST or city.buildings[i] > B.DEVELOPED_3X3_LAST:
			continue
		var point: Vector2i = ai.point(i)
		if not transit.has_road(point):
			continue
		for dir: Vector2i in DIR:
			var p := point + dir * span - Vector2i(5, 3 if dir.y > 0 else 5)
			if p.y == ai.origin.y:
				continue
			var grade: int = ai.grade_score(p, 8)
			if grade >= 100000:
				continue
			var price := grade - 2 * city.traffic_density(point.x, point.y) - hinterland(p)
			if price < best:
				best = price
				source = point
				town = p
			checks += 1
		if checks >= (12 if ai.level == 3 else 6):
			stop = i + 1
			break
	plan.express_walk = stop % total
	plan.express_due = ai.day + 5
	if stop == total:
		plan.express_turn = (turn + 1) % 23
		plan.express_due = ai.day + 90
	if source.x < 0:
		return {}
	var station := town + Vector2i(5, 3 if source.y < town.y else 5)
	var copy := CityState.copy_for_edit(city)
	var area: Array[Vector2i] = [source]
	var remove := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, area, SimRandom.new(1))
	if not remove.ok:
		return {}
	for j in CoopWorld.changed_tiles(city.document, copy.document):
		if (ai.owner and ai.world.owners[j] != ai.owner) or not city.zones[j] & 15 in [1, 2, 3, 4, 5, 6]:
			return {}
	var line := NetworkCommand.apply(copy, G.RAIL, R.SUBWAY, source, station, -1, 0)
	if not line.ok or line.stopped_early or not BuildingSites.preview_valid(copy, G.RAIL, R.SUBWAY_STATION, source):
		return {}
	if not PowerPhase.run(copy, SimRandom.new(1)).ok or not WaterPhase.run(copy).ok:
		return {}
	for x in range(maxi(0, source.x - 3), mini(city.map_size, source.x + 4)):
		for y in range(maxi(0, source.y - 3), mini(city.map_size, source.y + 4)):
			var i := city.index_of(x, y)
			if copy.buildings[i] == city.buildings[i] and city.tile_flags[i] & ~copy.tile_flags[i] & (Sc2TileFlags.POWERED | Sc2TileFlags.WATERED):
				return {}
	var quote := 6000 + remove.cost + line.cost + 2 * ToolCatalog.tool(G.RAIL, R.SUBWAY_STATION).cost
	var ground := {}
	if not ai.clear_site(town, 8, 8):
		ground = ai.grade(town, 8)
		if ground.is_empty():
			return {}
		if ground.kind == "land_buy":
			plan.express_walk = cursor
			return ground
		quote += int(ground.limit)
	var annual := annual_return(24 + hinterland(town))
	if quote * 12 / 10 > annual * 150 or quote > city.funds() - ai.reserve() - 1500:
		return {}
	if ai.owner:
		var extra := PackedInt32Array()
		for k in span + 1:
			extra.append(ai.tile(source + (station - source).sign() * k))
		if not ai.acquire(town, Vector2i(8, 8), quote, true, extra):
			return {}
		if not ai.purchase.is_empty():
			plan.express_walk = cursor
			return ai.purchase
	plan.outpost = ai.tile(town)
	plan.access_road = ai.tile(source)
	plan.express = station.y - town.y
	plan.outpost_until = ai.day + 750
	return ground if not ground.is_empty() else resume()


func link_valley(a: Vector2i, b: Vector2i) -> Dictionary:
	const R = CityToolIds.Rail
	if city.building_id(a.x, a.y) >= B.DEVELOPED_FIRST and city.building_id(a.x, a.y) != B.SUBWAY_STATION:
		if city.building_id(a.x, a.y) > B.DEVELOPED_3X3_LAST or not city.zones[ai.tile(a)] & 15 in [1,2,3,4,5,6]:
			return cancel()
		return ai.build(G.BULLDOZER, 0, a)
	if not NetworkTileMembership.subway(city.underground[ai.tile(b)]):
		var copy := CityState.copy_for_edit(city)
		var line := NetworkCommand.apply(copy, G.RAIL, R.SUBWAY, a, b, -1, 0)
		if not line.ok or line.stopped_early or line.cost + ai.reserve() + 6000 > city.funds():
			return cancel()
		for site: Vector2i in [a, b]:
			if not BuildingSites.preview_valid(copy, G.RAIL, R.SUBWAY_STATION, site):
				return cancel()
		return ai.build(G.RAIL, R.SUBWAY, a, b)
	for site: Vector2i in [a, b]:
		if city.building_id(site.x, site.y) != B.SUBWAY_STATION:
			if not BuildingSites.preview_valid(city, G.RAIL, R.SUBWAY_STATION, site):
				return cancel()
			return ai.build(G.RAIL, R.SUBWAY_STATION, site)
	return {}
