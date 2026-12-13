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


func check(sites: RefCounted) -> Dictionary:
	if city.funds() < ai.reserve() + 1800 or ai.surplus < 150:
		return {}
	if ai.day >= int(plan.get("port_due", 0)) and not sites.tiles(B.CRANE) and sites.workers(5) >= 500 and ToolAvailability.is_available(city, G.PORTS, P.SEAPORT):
		var dock := port()
		if not dock.is_empty():
			return dock
	if ai.day >= int(plan.get("access_due", 0)) and (sites.tiles(B.RUNWAY) or sites.tiles(B.CRANE) or ai.developed >= 600):
		return approach()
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


# Find the shortest straight spur meeting an existing street. The end
# must be within walking distance of the building, not just its zone.
func driveway(p: Vector2i, width: int) -> Dictionary:
	var cost := 18
	var start := Vector2i(-1, -1)
	var end := start
	for dir: Vector2i in DIR:
		var axis := Vector2i(absi(dir.y), absi(dir.x))
		for distance in range(1, 4):
			for shift in range(distance - 3, width + 3 - distance):
				var q := p + dir.max(Vector2i.ZERO) * (width - 1) + dir * distance + axis * shift
				if not ai.clear_site(q, 1, 1):
					continue
				for side: Vector2i in [dir, axis, -axis]:
					for length in range(1, cost):
						var r := q + side * length
						if ai.road_at(r) and not ai.wire(city.building_id(r.x, r.y)):
							start = r - side
							end = q
							cost = length
							break
						if not ai.clear_site(r, 1, 1):
							break
	if start.x < 0:
		return {}
	var copy := CityState.copy_for_edit(city)
	var test := NetworkCommand.apply(copy, G.ROADS, 0, start, end, -1, 0)
	if not test.ok or test.stopped_early or test.dry_points.is_empty() or test.dry_points.back() != end:
		return {}
	return ai.build(G.ROADS, 0, start, end)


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
			var action := quay(p, dir)
			if not action.is_empty():
				if action.kind == "build" and action.group == G.PORTS:
					plan.port_due = ai.day + 3000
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
	var line := feeder(copy, p, dir)
	if line.is_empty():
		return {}
	var a: Vector2i = line[0]
	var b: Vector2i = line[1]
	if a != p:
		var step := (b - a).sign()
		for k in range(1 + maxi(absi(b.x - a.x), absi(b.y - a.y))):
			extra.append(ai.tile(a + step * k))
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
	return ai.build(G.PORTS, P.SEAPORT, p)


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
				var j: int = ai.tile(end)
				if j < 0 or map.buildings[j] >= B.SMALL_PARK or map.is_water(end.x, end.y) or not ai.clear_site(end, 1, 1, true):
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
	return selected
