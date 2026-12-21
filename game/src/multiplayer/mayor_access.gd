extends RefCounted
## Repair approaches to outlying districts. Search one band at a time
## and keep the original network and land ownership authoritative.
@warning_ignore_start("integer_division")
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const G = CityToolIds.Group
const P = CityToolIds.Ports
const DIR := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]

var city: CityState
var plan: Dictionary
var ai: RefCounted


func _init(planner: RefCounted) -> void:
	ai = planner
	plan = ai.plan
	city = ai.city


# Waiting for an empty construction queue can take decades in a town
# with little outside trade. Look for harbour land before the shoreline
# fills up. Continue other work if there is no suitable quay in this band.
func trade(sites: RefCounted) -> Dictionary:
	if ai.day < int(plan.get("port_due", 0)) or ai.developed < 300 or ai.surplus < 150:
		return {}
	if city.funds() < ai.reserve() + 800 or sites.tiles(B.CRANE) or ai.own.engine.industry_connections:
		return {}
	if sites.workers(5) < 500 or not ToolAvailability.is_available(city, G.PORTS, P.SEAPORT):
		return {}
	return port()


func check(sites: RefCounted) -> Dictionary:
	if city.funds() < ai.reserve() + 1800 or ai.surplus < 150:
		return {}
	if city.population() >= 2300000:
		var campus := outreach(sites)
		if not campus.is_empty():
			return campus
	if ai.day >= int(plan.get("port_due", 0)) and ai.own.engine.industry_connections and not sites.tiles(B.CRANE) and sites.workers(5) >= 500 and ToolAvailability.is_available(city, G.PORTS, P.SEAPORT):
		var dock := port()
		if not dock.is_empty():
			return dock
	var gateway: RefCounted = ai.Gateways.new(ai)
	var project: Dictionary = gateway.enlarge(sites)
	if not project.is_empty():
		return project
	project = gateway.outlets(sites)
	if not project.is_empty():
		return project
	project = gateway.edge_lots()
	if not project.is_empty():
		return project
	if ai.day >= int(plan.get("access_due", 0)) and (sites.tiles(B.RUNWAY) or sites.tiles(B.CRANE) or ai.developed >= 600):
		return approach()
	return {}


# A powered campus beyond the last street cannot serve a neighbourhood.
# Audit in slices. Before replacing occupied lots, allow an inspection
# cycle to reconnect the existing public building by a cheaper approach.
func outreach(sites: RefCounted) -> Dictionary:
	if ai.day < int(plan.get("study_due", 0)) or ai.surplus < 3000 or city.funds() < ai.reserve() + 15000:
		return {}
	var total := city.buildings.size()
	var first := clampi(int(plan.get("study_walk", 0)), 0, total - 1)
	var end := mini(total, first + 2048)
	var covered := int(plan.get("study_mask", 0)) if first else 0
	var buildings := [B.SCHOOL, B.COLLEGE, B.LIBRARY, B.MUSEUM]
	for i in range(first, end):
		var id := buildings.find(city.buildings[i])
		if id < 0 or covered & (1 << id) or not city.tile_flags[i] & Sc2TileFlags.POWERED:
			continue
		var point: Vector2i = ai.point(i)
		if accessible(point, 1):
			covered |= 1 << id
	plan.study_mask = covered
	plan.study_walk = end % total
	plan.study_due = ai.day + 5
	if end < total:
		return {}
	plan.study_due = ai.day + 600
	var missing := 15 ^ covered
	var need := int(plan.get("coverage_gap", 0)) & missing
	plan.coverage_gap = missing
	if not need or sites.spare_records() <= 5:
		return {}
	for id in buildings.size():
		if not need & (1 << id) or not ToolAvailability.is_available(city, G.EDUCATION, id):
			continue
		var action: Dictionary = ai.Renewal.new(ai).prepare(G.EDUCATION, id)
		if not action.is_empty():
			return action
		plan.study_due = ai.day + 30
	return {}


func approach() -> Dictionary:
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("access_walk", 0)), 0, total - 1)
	var stop := mini(cursor + 1024, total)
	plan.access_walk = stop % total
	plan.access_due = ai.day + (150 if stop == total else 7)
	var count := 0
	for i in range(cursor, stop):
		var kind := city.buildings[i]
		if kind in [B.RUBBLE_1, B.RUBBLE_2, B.RUBBLE_3, B.RUBBLE_4, B.SMALL_PARK]:
			var repair := close_gap(ai.point(i), kind == B.SMALL_PARK)
			if not repair.is_empty():
				plan.access_walk = (i + 1) % total
				return repair
		if kind >= B.DEVELOPED_FIRST and kind != B.WATER_PUMP and city.tile_flags[i] & 192 == 128 and ai.day >= int(plan.get("verify", 0)):
			# Shared facilities can have over a hundred separate sites.
			# Inspect a perimeter cell even if the RCI census is green.
			var dark: Vector2i = ai.point(i)
			for axis: Vector2i in DIR:
				if not ai.clear_site(dark + axis, 1, 1, true):
					continue
				var connection := wire(dark)
				plan.access_walk = i if connection.get("kind") == "land_buy" else (i + 1) % total
				if not connection.is_empty():
					return connection
				count += 1
				break
			if count >= 3:
				return {}
			continue
		if kind == B.WATER_PUMP and not city.tile_flags[i] & Sc2TileFlags.POWERED:
			if ai.day >= int(plan.get("verify", 0)) and not plan.has("bank_site"):
				plan.access_walk = (i + 1) % total
				var pump: Vector2i = ai.point(i)
				var link := wire(pump)
				if not link.is_empty():
					return link
				return retire_pump(pump)
			continue
		var airport := kind in [B.CONTROL_TOWER_1, B.CONTROL_TOWER_2, B.RUNWAY, B.RUNWAY_CROSSING, B.AIRPORT_BUILDING_1, B.AIRPORT_BUILDING_2]
		var civic := kind in [B.MUSEUM, B.LIBRARY, B.LLAMA_DOME, B.HOSPITAL, B.MARINA, B.ZOO, B.COLLEGE, B.STADIUM, B.CITY_HALL, B.MAYOR_HOUSE]
		if not civic and not airport and kind != B.CRANE and (kind < B.PLYMOUTH_ARCOLOGY or kind > B.LAUNCH_ARCOLOGY):
			continue
		var point: Vector2i = ai.point(i)
		if not airport and (city.building_id(point.x - 1, point.y) == kind or city.building_id(point.x, point.y - 1) == kind):
			continue
		var width := 1 if airport or kind == B.CRANE else 4
		if kind in [B.MUSEUM, B.CITY_HALL, B.HOSPITAL, B.MARINA]:
			width = 3
		elif kind in [B.MAYOR_HOUSE, B.LIBRARY]:
			width = 2
		var action := {}
		if not city.is_powered(point.x, point.y):
			action = wire(point)
		elif (kind not in [B.AIRPORT_BUILDING_1, B.AIRPORT_BUILDING_2]) and not accessible(point, width):
			action = driveway(point, width)
			if action.is_empty() and kind in [B.CONTROL_TOWER_1, B.CONTROL_TOWER_2, B.LLAMA_DOME, B.CITY_HALL, B.COLLEGE, B.MUSEUM, B.MAYOR_HOUSE, B.CRANE, B.HOSPITAL]:
				action = detour(point, width)
			if action.is_empty() and airport and (kind in [B.RUNWAY, B.RUNWAY_CROSSING] or (ai.surplus >= 1500 and city.funds() >= ai.reserve() + 15000)):
				action = driveway(point, 1, true)
				if action.is_empty() and kind in [B.CONTROL_TOWER_1, B.CONTROL_TOWER_2] and city.population() >= 4000000:
					action = airfield_access(point)
		if not action.is_empty():
			if action.kind == "land_buy":
				plan.access_walk = i
				plan.access_due = ai.day
			return action
		count += 1
		if count == 3:
			plan.access_walk = (i + 1) % total
			return {}
	return {}


# Decommission an isolated, idle source only after a grid pass,
# and only if the other pumps cover a dry season without this tile.
func retire_pump(p: Vector2i) -> Dictionary:
	if ai.own.engine.power_usage_percent >= 90 or (ai.owner and ai.world.owners[ai.tile(p)] != ai.owner):
		return {}
	for index: Variant in plan.streets:
		var offset: Vector2i = p - ai.point(int(index))
		if offset.x == 0 and offset.y in [1, 2, 3]:
			return {}
	for axis: Vector2i in DIR:
		var contact := p + axis
		if city.is_powered(contact.x, contact.y):
			return {}
	var copy := CityState.copy_for_edit(city)
	var path: Array[Vector2i] = [p]
	var removal := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, path, SimRandom.new(1))
	if not removal.ok or copy.building_id(p.x, p.y) == B.WATER_PUMP:
		return {}
	for i in CoopWorld.changed_tiles(city.document, copy.document):
		if i != ai.tile(p):
			return {}
	copy.document.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
	copy.document.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
	var dry := WaterPhase.run(copy)
	if not dry.ok or dry.supply * 100 < dry.consumers * 105 or dry.watered_consumers < dry.consumers:
		return {}
	return ai.build(G.BULLDOZER, 0, p)


func accessible(p: Vector2i, width: int) -> bool:
	for x in range(-3, width + 3):
		for y in range(-3, width + 3):
			if maxi(0, maxi(-x, x - width + 1)) + maxi(0, maxi(-y, y - width + 1)) <= 3 and ai.road_at(p + Vector2i(x, y)):
				return true
	return false


func wire(p: Vector2i) -> Dictionary:
	# Leave runways, locks and the cells reserved for aircraft alone.
	for dir: Vector2i in DIR:
		var start := p + dir
		if not ai.clear_site(start, 1, 1, true):
			continue
		for side: Vector2i in DIR:
			if side == -dir:
				continue
			for length in 10:
				var q := start + side * length
				if not ai.clear_site(q, 1, 1, true):
					break
				for axis: Vector2i in DIR:
					var contact := q + axis
					if not city.is_powered(contact.x, contact.y):
						continue
					var copy := CityState.copy_for_edit(city)
					var test := NetworkCommand.apply(copy, G.POWER, 0, start, q, -1, 0)
					if not test.ok or test.stopped_early or not PowerPhase.run(copy, SimRandom.new(1)).ok:
						return {}
					if copy.is_powered(p.x, p.y):
						return ai.build(G.POWER, 0, start, q)
					return {}
	return {}


# Only consider a vacant strip of airport land as a last resort.
# Never pave a runway, a terminal or a neighbouring development.
func vacant(p: Vector2i, apron: bool) -> bool:
	if ai.clear_site(p, 1, 1):
		return true
	if not apron:
		return false
	var i: int = ai.tile(p)
	if i < 0 or ai.owner and ai.world.owners[i] != ai.owner:
		return false
	return city.zones[i] & 15 == 8 and city.buildings[i] < B.SMALL_PARK and city.buildings[i] != B.RADIOACTIVE_WASTE and not city.terrain[i] and not city.is_water(p.x, p.y)


# The spur must meet a street and end within walking distance of
# the actual target. Limit airport encroachment to a short service road.
func driveway(p: Vector2i, width: int, apron := false) -> Dictionary:
	var cost := 8 if apron else 18
	var start := Vector2i(-1, -1)
	var end := start
	for dir: Vector2i in DIR:
		var axis := Vector2i(absi(dir.y), absi(dir.x))
		for distance in range(1, 4):
			for shift in range(distance - 3, width + 3 - distance):
				var q := p + dir.max(Vector2i.ZERO) * (width - 1) + dir * distance + axis * shift
				if not vacant(q, apron):
					continue
				for side: Vector2i in [dir, axis, -axis]:
					for length in range(1, cost):
						var r := q + side * length
						if ai.road_at(r) and not ai.wire(city.building_id(r.x, r.y)):
							start = r - side
							end = q
							cost = length
							break
						if not vacant(r, apron):
							break
	if start.x < 0:
		return {}
	var copy := CityState.copy_for_edit(city)
	var test := NetworkCommand.apply(copy, G.ROADS, 0, start, end, -1, 0)
	if not test.ok or test.stopped_early or test.dry_points.is_empty() or test.dry_points.back() != end:
		return {}
	return ai.build(G.ROADS, 0, start, end)


# Once a terminal is surrounded, a small piece of an ordinary block
# can still give it a street entrance. Only displace existing lots if
# none of the control towers has access and free routes have failed.
func airfield_access(tower: Vector2i) -> Dictionary:
	for id in [B.CONTROL_TOWER_1, B.CONTROL_TOWER_2]:
		var i := city.buildings.find(id)
		while i >= 0:
			if accessible(ai.point(i), 1):
				return {}
			i = city.buildings.find(id, i + 1)
	for length in range(2, 5):
		for dir: Vector2i in DIR:
			for shift in range(-2, 3):
				var end := tower + dir * (3 - absi(shift)) + Vector2i(dir.y, dir.x) * shift
				var street := end + dir * length
				if not ai.road_at(street) or ai.wire(city.building_id(street.x, street.y)):
					continue
				if ai.owner and ai.world.owners[ai.tile(street)] != ai.owner:
					continue
				var route: Array[Vector2i] = []
				for n in range(1, length + 1):
					var p := street - dir * n
					var j: int = ai.tile(p)
					if j < 0 or ai.owner and ai.world.owners[j] != ai.owner:
						break
					var zone := city.zones[j] & 15
					if not zone or zone > 6 or city.terrain[j] or city.underground[j] or city.is_water(p.x, p.y):
						break
					var b := city.buildings[j]
					if b < B.DEVELOPED_FIRST or b > B.DEVELOPED_3X3_LAST:
						break
					route.append(p)
				if route.size() == length:
					var action := clear_road(route)
					if not action.is_empty():
						return action
	return {}


func clear_road(route: Array[Vector2i], through := false) -> Dictionary:
	var copy := CityState.copy_for_edit(city)
	var edit := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, route, SimRandom.new(1))
	if not edit.ok or not edit.cost:
		return {}
	var lost := 0
	for i in CoopWorld.changed_tiles(city.document, copy.document):
		var zone := city.zones[i] & 15
		if not zone or zone > 6 or ai.owner and ai.world.owners[i] != ai.owner:
			return {}
		if city.underground[i] != copy.underground[i] or (ai.point(i) not in route and copy.zones[i] & 15 != zone):
			return {}
		lost += 1
	# Allow small buildings to overhang the line. A through road
	# can cross two small lots but must connect both existing ends.
	if lost > (10 if through else 6):
		return {}
	var first: Vector2i = route.front()
	var last: Vector2i = route.back()
	# When the same clearance frees a second tile along the terminal,
	# keep a short frontage for baggage and passenger traffic.
	var step := (last - first).sign()
	var side := Vector2i(step.y, step.x)
	var frontage := -1
	for q: Vector2i in ([] if through else [last + side, last - side]):
		var j: int = ai.tile(q)
		if j < 0 or ai.owner and ai.world.owners[j] != ai.owner:
			continue
		if city.buildings[j] < B.DEVELOPED_FIRST or copy.buildings[j] >= B.SMALL_PARK or city.underground[j]:
			continue
		var next: Vector2i = q + step
		var k: int = ai.tile(next)
		if k < 0 or city.zones[k] & 15 != 8:
			continue
		var extended := route.duplicate()
		extended.append(q)
		var trial := CityState.copy_for_edit(city)
		var extra := DemolishCommand.apply_path(trial, G.BULLDOZER, 0, extended, SimRandom.new(1))
		if extra.ok and trial.buildings[j] < B.SMALL_PARK:
			route = extended
			edit = extra
			copy = trial
			frontage = j
			break
	var road := NetworkCommand.apply(copy, G.ROADS, 0, first, last, -1, 0)
	if not road.ok or road.stopped_early or road.dry_points.is_empty() or road.dry_points.back() != last:
		return {}
	if through:
		var direction := NetworkConstants.DIRECTIONS.find(step)
		if direction < 0:
			return {}
		var at := first - step
		for k in route.size() + 1:
			var next := at + step
			if not ai.Passes.ports(copy.building_id(at.x, at.y)) & (1 << direction) or not ai.Passes.ports(copy.building_id(next.x, next.y)) & (1 << (direction ^ 2)):
				return {}
			at = next
	var price: int = edit.cost + road.cost
	if frontage >= 0:
		var extension := NetworkCommand.apply(copy, G.ROADS, 0, last, ai.point(frontage), -1, 0)
		if not extension.ok or extension.stopped_early:
			return {}
		price += extension.cost
	if price + ai.reserve() > city.funds():
		return {}
	var grid := PowerPhase.run(copy, SimRandom.new(1))
	var water := WaterPhase.run(copy)
	if not grid.ok or not water.ok or grid.supplied_consumers < grid.consumers or water.watered_consumers < water.consumers:
		return {}
	var order: Dictionary = ai.build(G.BULLDOZER, 0, first, last)
	if order.get("kind") != "build":
		return {}
	order.path = route.map(func(q: Vector2i) -> Array: return [q.x, q.y])
	order.limit = edit.cost
	plan.passage = ai.tile(first)
	plan.exit_tile = ai.tile(last)
	if frontage >= 0:
		plan.frontage = frontage
	return order


func channel(map: CityState, p: Vector2i, dir: Vector2i) -> bool:
	if (p.y if dir.x else p.x) % 2:
		return false
	for distance in range(1, 6):
		var q := p + dir * distance
		var i := map.index_of(q.x, q.y)
		if i < 0 or map.buildings[i] != B.EMPTY or not map.is_water(q.x, q.y) or (ai.owner and not ai.available(i)):
			return false
		if distance == 5 and map.water_altitude(q.x, q.y) < map.land_altitude(q.x, q.y) + 2:
			return false
	return true


func port() -> Dictionary:
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("port_walk", 0)), 0, total - 1)
	var stop := mini(cursor + 1024, total)
	plan.port_walk = stop % total
	plan.port_due = ai.day + (1500 if stop == total else 10)
	var tested := 0
	for i in range(cursor, stop):
		if not city.tile_flags[i] & Sc2TileFlags.WATER or city.buildings[i]:
			continue
		var sea: Vector2i = ai.point(i)
		for dir: Vector2i in DIR:
			var p := sea - dir
			if not ai.clear_site(p, 1, 1, true) or not channel(city, p, dir):
				continue
			if not nearby(p):
				continue
			plan.shipping_until = ai.day + 6000
			var action := quay(p, dir)
			if not action.is_empty():
				if action.kind == "build" and action.group == G.PORTS:
					plan.port_due = ai.day + 3000
					plan.wharf = ai.tile(p)
					plan.port_review = ai.day + 5
				else:
					plan.port_walk = i
					plan.port_due = ai.day + 7
				return action
			tested += 1
			if tested >= 2:
				plan.port_walk = (i + 1) % total
				return {}
	return {}


func nearby(p: Vector2i) -> bool:
	for x in range(maxi(0, p.x - 12), mini(city.map_size, p.x + 13)):
		for y in range(maxi(0, p.y - 12), mini(city.map_size, p.y + 13)):
			if absi(x - p.x) + absi(y - p.y) <= 12 and ai.road_at(Vector2i(x, y)):
				return true
	return false


func quay(p: Vector2i, dir: Vector2i) -> Dictionary:
	var copy := CityState.copy_for_edit(city)
	var path: Array[Vector2i] = []
	var price := 0
	var extra := PackedInt32Array()
	for distance in range(1, 5):
		extra.append(ai.tile(p + distance * dir))
	if city.terrain[ai.tile(p)]:
		# Cut the landward bank down to the height of the quay. Never
		# flatten the five water cells, or sacrifice an existing asset.
		var height := city.land_altitude(p.x, p.y)
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				var q := p + Vector2i(dx, dy)
				if city.is_water(q.x, q.y):
					continue
				for k in maxi(0, city.land_altitude(q.x, q.y) - height):
					path.append(q)
		if path.is_empty():
			return {}
		var grade := TerrainCommand.apply_path(copy, G.BULLDOZER, CityToolIds.Bulldozer.LEVEL, p, path)
		if not grade.ok or grade.skipped_conflicts or grade.skipped_insufficient or grade.cost > 1000 or not channel(copy, p, dir):
			return {}
		for i in CoopWorld.changed_tiles(city.document, copy.document):
			if not ai.safe_to_grade(i) and not (city.tile_flags[i] & Sc2TileFlags.WATER and copy.tile_flags[i] & Sc2TileFlags.WATER and not city.buildings[i] and not city.underground[i]):
				return {}
			extra.append(i)
		price = grade.cost
	# Start at the exact crane cell. Most shorelines provide only one
	# flat berth even when the apron inland is extensive.
	var trial := ZoneCommand.apply_rectangle(CityState.copy_for_edit(copy), G.PORTS, P.SEAPORT, p, p, false)
	if not trial.ok or ai.tile(p) not in trial.tile_indices:
		return {}
	var road := []
	if not accessible(p, 1):
		road = port_road(copy, p, dir)
		if road.is_empty():
			return {}
		var street := NetworkCommand.apply(copy, G.ROADS, 0, road[0], road[1], -1, 0)
		if not street.ok or street.stopped_early:
			return {}
		for cell: Vector2i in street.dry_points:
			extra.append(ai.tile(cell))
	if not ai.Gateways.new(ai).yard(copy, p):
		return {}
	var line := feeder(copy, p, dir)
	if line.is_empty():
		return {}
	var a: Vector2i = line[0]
	var b: Vector2i = line[1]
	if a != p:
		var step := (b - a).sign()
		for k in range(1 + maxi(absi(b.x - a.x), absi(b.y - a.y))):
			extra.append(ai.tile(a + step * k))
	# Keep the approach clear of the cargo yard. Test it on the map
	# with the proposed road and the last leg of the power line.
	if a != p:
		var trial_line := NetworkCommand.apply(copy, G.POWER, 0, b, a, -1, 0)
		if not trial_line.ok or trial_line.stopped_early:
			return {}
	if not ai.Gateways.new(ai).yard(copy, p) or price + ai.reserve() + 700 > city.funds():
		return {}
	if ai.owner:
		if not ai.acquire(p, Vector2i.ONE, price + 1000, true, extra):
			return {}
		if not ai.purchase.is_empty():
			return ai.purchase
	if price:
		var command: Dictionary = ai.build(G.BULLDOZER, CityToolIds.Bulldozer.LEVEL, p)
		if command.get("kind") == "build":
			command.path = path.map(func(q: Vector2i) -> Array: return [q.x, q.y])
			command.limit = price
		return command
	if not road.is_empty():
		return ai.build(G.ROADS, 0, road[0], road[1])
	if a != p:
		return ai.build(G.POWER, 0, b, a)
	return ai.Gateways.new(ai).berth(p, dir)


func port_road(map: CityState, p: Vector2i, sea: Vector2i) -> Array:
	var axis := Vector2i(absi(sea.y), absi(sea.x))
	var best := []
	var length := 16
	for along: int in [0, -1, 1, -2, 2]:
		var outside := p + axis * along - sea * (3 - absi(along))
		for direction: Vector2i in [-sea, axis, -axis]:
			for offset in length:
				var q := outside + direction * offset
				if ai.road_at(q) and offset > 0 and not ai.wire(city.building_id(q.x, q.y)):
					var test := NetworkCommand.apply(CityState.copy_for_edit(map), G.ROADS, 0, q - direction, outside, -1, 0)
					if test.ok and not test.stopped_early and not test.dry_points.is_empty() and test.dry_points.back() == outside:
						best = [q - direction, outside]
						length = offset
					break
				if not ai.clear_site(q, 1, 1, true):
					break
	return best


func feeder(map: CityState, p: Vector2i, sea: Vector2i) -> Array:
	for side: Vector2i in DIR:
		var q := p + side
		if map.is_powered(q.x, q.y):
			return [p, p]
	var shortest := 17
	var selected := []
	for side: Vector2i in DIR:
		if side == sea:
			continue
		var start := p + side
		for heading: Vector2i in DIR:
			if heading == -side or heading == sea:
				continue
			for i in shortest:
				var end := start + heading * i
				if not cable_lot(map, end):
					break
				var source := false
				for d: Vector2i in DIR:
					var contact := end + d
					source = source or map.is_powered(contact.x, contact.y)
				if not source:
					continue
				var state := CityState.copy_for_edit(map)
				var test := NetworkCommand.apply(state, G.POWER, 0, end, start, -1, 0)
				if test.ok and not test.stopped_early and PowerPhase.run(state, SimRandom.new(1)).ok and state.is_powered(start.x, start.y):
					selected = [start, end]
					shortest = i
				break
	if selected.is_empty():
		return corner_feeder(map, p, sea)
	return selected


func cable_lot(map: CityState, p: Vector2i) -> bool:
	var j: int = ai.tile(p)
	if j < 0 or map.is_water(p.x, p.y) or map.zones[j] & 15 or ai.owner and not ai.available(j):
		return false
	var id := map.buildings[j]
	return id in [B.ROAD_STRAIGHT_1, B.ROAD_STRAIGHT_2] or (id < B.SMALL_PARK and id != B.RADIOACTIVE_WASTE)


# A street along the shore may separate the berth from the city grid.
# Test the whole bend, including a legal crossing. Build only the first
# leg and check the new power source again on the next visit.
func corner_feeder(map: CityState, p: Vector2i, sea: Vector2i) -> Array:
	var trials := 0
	var best := 25
	var chosen := []
	var gateway: RefCounted = ai.Gateways.new(ai)
	for side: Vector2i in DIR:
		if side == sea:
			continue
		var start := p + side
		if not cable_lot(map, start):
			continue
		for heading: Vector2i in DIR:
			if heading == -side or heading == sea:
				continue
			var axis := Vector2i(heading.y, heading.x)
			for k in range(1, mini(best, 14)):
				var turn := start + heading * k
				if not cable_lot(map, turn):
					break
				if map.building_id(turn.x, turn.y) >= B.SMALL_PARK:
					continue
				for signum: int in [1, -1]:
					for span in range(1, mini(18, best - k)):
						var end := turn + axis * span * signum
						if end == p or not cable_lot(map, end):
							break
						var contact := false
						for d: Vector2i in DIR:
							var q := end + d
							if ai.tile(q) >= 0 and map.is_powered(q.x, q.y):
								contact = true
								break
						if not contact:
							continue
						trials += 1
						var test := CityState.copy_for_edit(map)
						var first := NetworkCommand.apply(test, G.POWER, 0, end, turn, -1, 0)
						if first.ok and not first.stopped_early and first.cost > 0:
							var last := NetworkCommand.apply(test, G.POWER, 0, turn, start, -1, 0)
							if last.ok and not last.stopped_early and gateway.yard(test, p):
								if PowerPhase.run(test, SimRandom.new(1)).ok and test.is_powered(start.x, start.y):
									best = k + span
									chosen = [turn, end, start]
						if trials >= 3:
							return chosen
						break
	return chosen


# Price a second leg around obstacles and a short crossing before
# considering any removal of fresh surface water. Do not disturb an
# inlet, a pump intake, a route underground or another city's land.
func detour(p: Vector2i, width: int) -> Dictionary:
	if ai.day < int(plan.get("bend_due", 0)) or city.funds() < ai.reserve() + 2000:
		return {}
	plan.bend_due = ai.day + 5
	var best := 19
	var turn := Vector2i(-1, -1)
	var start := turn
	var finish := turn
	var cut: Array[Vector2i] = []
	var bank := turn
	var far := turn
	var crossing := 8
	for dir: Vector2i in DIR:
		var axis := Vector2i(absi(dir.y), absi(dir.x))
		for shift in width + 4:
			var offset := shift - 2
			var distance := 3 - maxi(0, maxi(-offset, offset - width + 1))
			var q: Vector2i = p + dir.max(Vector2i.ZERO) * (width - 1) + dir * distance + axis * offset
			if not ai.clear_site(q, 1, 1):
				continue
			for way: Vector2i in [dir, axis, -axis]:
				var side := Vector2i(absi(way.y), absi(way.x))
				var pond: Array[Vector2i] = []
				for n in range(1, mini(best, 14)):
					var r := q + way * n
					var j: int = ai.tile(r)
					if j < 0:
						break
					if ai.road_at(r):
						if n < crossing and not pond.is_empty() and not ai.wire(city.buildings[j]):
							cut = pond
							bank = r - way
							far = q
							crossing = n
						break
					if city.is_water(r.x, r.y):
						if pond.size() == 5 or city.buildings[j] or city.underground[j] or city.zones[j] & 15 or ai.owner and ai.world.owners[j] != ai.owner:
							break
						pond.append(r)
						continue
					if not ai.clear_site(r, 1, 1):
						break
					if not pond.is_empty():
						continue
					for sign_value: int in [-1, 1]:
						var across := side * sign_value
						for k in range(1, best - n):
							var anchor := r + across * k
							if ai.road_at(anchor) and not ai.wire(city.building_id(anchor.x, anchor.y)):
								best = n + k
								start = anchor - across
								turn = r
								finish = q
								break
							if not ai.clear_site(anchor, 1, 1):
								break
	if turn.x >= 0:
		var copy := CityState.copy_for_edit(city)
		var a := NetworkCommand.apply(copy, G.ROADS, 0, start, turn, -1, 0)
		var b := NetworkCommand.apply(copy, G.ROADS, 0, turn, finish, -1, 0)
		if a.ok and b.ok and not a.stopped_early and not b.stopped_early and a.cost > 0 and b.cost > 0:
			# The next inspection can now use a straight connection.
			return ai.build(G.ROADS, 0, start, turn)
	if cut.is_empty():
		return {}
	var copy := CityState.copy_for_edit(city)
	var span := NetworkCommand.apply(copy, G.ROADS, 0, bank, far, 2, 0)
	if span.ok and span.bridge_built and not span.stopped_early and span.cost < 500 and not span.dry_points.is_empty() and span.dry_points.back() == far:
		if ai.owner:
			if not ai.acquire(bank.min(far), (bank - far).abs() + Vector2i.ONE, span.cost, true):
				return {}
			if not ai.purchase.is_empty():
				return ai.purchase
		var road: Dictionary = ai.build(G.ROADS, 0, bank, far)
		if road.get("kind") == "build":
			road.bridge = 2
			road.limit = span.cost
		return road
	if crossing > 4 or cut.size() > 3:
		return {}
	for q in cut:
		var j: int = ai.tile(q)
		if city.tile_flags[j] & Sc2TileFlags.SALT_WATER or city.terrain[j] < 48 or city.terrain[j] >= 62:
			return {}
		for x in range(q.x - 1, q.x + 2):
			for y in range(q.y - 1, q.y + 2):
				if city.building_id(x, y) in [B.WATER_PUMP, B.MARINA, B.CRANE, B.PIER]:
					return {}
	copy = CityState.copy_for_edit(city)
	var fill := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, cut, SimRandom.new(1))
	if not fill.ok or not fill.cost:
		return {}
	for i in CoopWorld.changed_tiles(city.document, copy.document):
		if ai.owner and ai.world.owners[i] != ai.owner:
			return {}
		if city.buildings[i] != copy.buildings[i] or city.underground[i] != copy.underground[i] or city.zones[i] != copy.zones[i]:
			return {}
	var link := NetworkCommand.apply(copy, G.ROADS, 0, bank, far, -1, 0)
	if not link.ok or link.stopped_early or link.cost + fill.cost > 160 or link.dry_points.is_empty() or link.dry_points.back() != far:
		return {}
	var order: Dictionary = ai.build(G.BULLDOZER, 0, cut.front(), cut.back())
	if order.get("kind") != "build":
		return {}
	order.path = cut.map(func(q: Vector2i) -> Array: return [q.x, q.y])
	order.limit = fill.cost
	plan.passage = ai.tile(bank)
	plan.exit_tile = ai.tile(far)
	return order


# On a busy street a single missing square can cut off several blocks.
# Check both approaches before repurposing an infill park or rubble.
func close_gap(p: Vector2i, park: bool) -> Dictionary:
	var i: int = ai.tile(p)
	if city.zones[i] & 15 or city.terrain[i] or city.underground[i] or ai.owner and ai.world.owners[i] != ai.owner:
		return {}
	for axis: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
		var id := B.ROAD_STRAIGHT_1 if axis.y else B.ROAD_STRAIGHT_2
		if city.building_id(p.x - axis.x, p.y - axis.y) != id or city.building_id(p.x + axis.x, p.y + axis.y) != id:
			continue
		if not ai.road_at(p - axis * 2) or not ai.road_at(p + axis * 2):
			continue
		# Don't pave over a park if the two ends already meet nearby.
		var visited := {p - axis: true}
		var queue: Array[Vector2i] = [p - axis]
		var cursor := 0
		while cursor < mini(64, queue.size()):
			var r := queue[cursor]
			for dir: Vector2i in DIR:
				var q := r + dir
				if not visited.has(q) and ai.road_at(q):
					queue.append(q)
					visited[q] = true
			cursor += 1
		if visited.has(p + axis):
			continue
		var copy := CityState.copy_for_edit(city)
		var price := 0
		if park:
			var cells: Array[Vector2i] = [p]
			var removal := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, cells, SimRandom.new(1))
			if not removal.ok or copy.building_id(p.x, p.y) >= B.SMALL_PARK:
				return {}
			price = removal.cost
			var flow := WaterPhase.run(copy)
			if not flow.ok or flow.consumers > flow.watered_consumers:
				return {}
		var trial := NetworkCommand.apply(copy, G.ROADS, 0, p, p, -1, 0)
		if not trial.ok or trial.stopped_early or copy.building_id(p.x, p.y) != id or trial.cost + price > 60:
			return {}
		if park:
			# This query is the same read-only reach analysis shown in the
			# trip overlay. A parallel bus route may already reach every
			# destination. Keep the park if neither side benefits.
			var gain := 0
			for from: Vector2i in [p - axis, p + axis]:
				var before := TripReachAnalysis.inspect(city, from)
				var after := TripReachAnalysis.inspect(copy, from)
				if not before.ok or not after.ok:
					return {}
				gain += after.destinations.size() - before.destinations.size()
			if gain <= 0:
				continue
			var order: Dictionary = ai.build(G.BULLDOZER, 0, p)
			if order.get("kind") == "build":
				order.limit = price
				plan.mend = i
			return order
		return ai.build(G.ROADS, 0, p)
	return {}
