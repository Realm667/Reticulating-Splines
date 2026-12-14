extends RefCounted
## Join scattered towns as the regional economy can pay for a mountain road.
## Check every straight section on one copy before committing the first one.
@warning_ignore_start("integer_division")

const B = preload("res://src/tools/shared/building_tile_ids.gd")
const G = CityToolIds.Group
const H = CityToolIds.Roads
const DIR = NetworkConstants.DIRECTIONS
const PORTS := [5, 10, 10, 5, 10, 5, 3, 6, 12, 9, 11, 7, 14, 13, 15]

var ai: RefCounted
var city: CityState
var plan: Dictionary
var labels := PackedInt32Array()
var groups: Array[PackedInt32Array] = []


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan


static func ports(tile: int) -> int:
	if tile >= B.FIRST_ROAD and tile <= B.LAST_ROAD:
		return PORTS[tile - B.FIRST_ROAD]
	match tile:
		B.ROAD_RAIL_CROSSING_1, B.ROAD_POWER_CROSSING_1, B.HIGHWAY_ROAD_CROSSING_2: return 5
		B.ROAD_RAIL_CROSSING_2, B.ROAD_POWER_CROSSING_2, B.HIGHWAY_ROAD_CROSSING_1: return 10
	return 0


func survey() -> void:
	var buildings := city.buildings
	labels.resize(buildings.size())
	labels.fill(-1)
	groups.clear()
	var kinds := PackedInt32Array(range(B.FIRST_ROAD, B.LAST_ROAD + 1))
	kinds.append_array(PackedInt32Array([B.ROAD_POWER_CROSSING_1, B.ROAD_POWER_CROSSING_2, B.ROAD_RAIL_CROSSING_1, B.ROAD_RAIL_CROSSING_2, B.HIGHWAY_ROAD_CROSSING_1, B.HIGHWAY_ROAD_CROSSING_2]))
	for index in city.building_indices(kinds):
		if labels[index] >= 0:
			continue
		var queue := PackedInt32Array([index])
		var next := 0
		labels[index] = groups.size()
		while next < queue.size():
			var i := queue[next]
			var p: Vector2i = ai.point(i)
			next += 1
			var mask := ports(buildings[i])
			for d in 4:
				if not mask & (1 << d):
					continue
				var j: int = ai.tile(p + DIR[d])
				if j >= 0 and labels[j] < 0 and ports(buildings[j]) & (1 << (d ^ 2)):
					labels[j] = groups.size()
					queue.append(j)
		groups.append(queue)


# A flat stretch of street can become a junction. Curves on a slope
# and turns on top of existing tracks or wires remain excluded.
static func axis(tile: int, shape: int) -> int:
	if tile in [B.RAIL_STRAIGHT_1, B.POWER_LINE_STRAIGHT_1]:
		return 10 if shape == 0 else 0
	if tile in [B.RAIL_STRAIGHT_2, B.POWER_LINE_STRAIGHT_2]:
		return 5 if shape == 0 else 0
	if tile >= B.SMALL_PARK and (tile < B.FIRST_ROAD or tile > B.LAST_ROAD):
		return 0
	if shape == 0:
		return 15
	if shape <= 4:
		return 10 if shape & 1 else 5
	return 0


func route(id: int, frontage := PackedInt32Array(), purchase := false) -> PackedInt32Array:
	var spur := not frontage.is_empty()
	var queue := frontage if spur else groups[id].duplicate()
	var parent := PackedInt32Array()
	var buildings := city.buildings
	var terrain := city.terrain
	var zones := city.zones
	var flags := city.tile_flags
	parent.resize(labels.size())
	parent.fill(-1)
	for i in queue:
		parent[i] = i
	var next := 0
	var avoid := int(plan.get("detour_tile", -1))
	var budget := 2300 if spur else maxi(7000, 20 * groups[id].size())
	while next < queue.size() and next < budget:
		var i := queue[next]
		next += 1
		var p: Vector2i = ai.point(i)
		if ai.owner and ai.world.owners[i] != ai.owner and (not purchase or not ai.available(i)):
			continue
		var mask := axis(buildings[i], terrain[i])
		for d in 4:
			if not mask & (1 << d):
				continue
			var j: int = ai.tile(p + DIR[d])
			if j < 0 or parent[j] >= 0 or ai.owner and ai.world.owners[j] != ai.owner and (not purchase or not ai.available(j)) or j == avoid or flags[j] & Sc2TileFlags.WATER:
				continue
			if not axis(buildings[j], terrain[j]) & (1 << d):
				continue
			if labels[j] >= 0:
				if (labels[j] != id if spur else groups[labels[j]].size() < groups[id].size() or parent[i] == i):
					continue
				var result := PackedInt32Array([j, i])
				var k := i
				while parent[k] != k:
					k = parent[k]
					result.append(k)
				if not spur:
					result.reverse()
				return result
			if zones[j] & 15:
				continue
			parent[j] = i
			queue.append(j)
	return PackedInt32Array()


func build(line: PackedInt32Array, spur := false, purchase := false) -> Dictionary:
	var last := line.size() - (1 if spur else 2)
	if last < 1 or last > (32 if spur else 100):
		return {}
	var copy := CityState.copy_for_edit(city)
	var first := {}
	var index := 0
	var price := 0
	while index < last:
		var finish := index + 1
		var delta := line[finish] - line[index]
		while finish < last and line[finish + 1] - line[finish] == delta:
			finish += 1
		var start: Vector2i = ai.point(line[index])
		var end: Vector2i = ai.point(line[finish])
		var test := NetworkCommand.apply(copy, G.ROADS, H.ROAD, start, end, -1, 0)
		if not test.ok or test.stopped_early or test.cost <= 0 or test.bridge_built:
			plan.detour_tile = line[index + 1]
			return {}
		price += test.cost
		if index == 0 and not purchase:
			first = ai.build(G.ROADS, H.ROAD, start, end)
			if first.get("kind") != "build":
				return {}
			first.limit = test.cost
		index = finish
	if price > mini(ai.surplus, city.funds() - ai.reserve() - 4000):
		return {}
	for k in range(1, line.size()):
		var d := DIR.find(ai.point(line[k]) - ai.point(line[k - 1]))
		if not ports(copy.buildings[line[k - 1]]) & (1 << d) or not ports(copy.buildings[line[k]]) & (1 << (d ^ 2)):
			plan.detour_tile = line[mini(k, last)]
			return {}
	if purchase:
		# Buy the whole continuous strip only after the actual road
		# tools have verified every curve, slope and crossing. Replan
		# from the new titles on the next host decision.
		var gap := PackedInt32Array()
		for i in line:
			if ai.world.owners[i] != ai.owner:
				gap.append(i)
		if gap.is_empty() or gap.size() > 40 or price + gap.size() * ai.world.land_price > ai.surplus:
			return {}
		var anchor: Vector2i = ai.point(line[0])
		if not ai.acquire(anchor, Vector2i.ONE, price + 4000, false, gap):
			return {}
		return ai.purchase
	return first


func connect_towns(outlying := false) -> Dictionary:
	if ai.day < int(plan.get("join_towns_due", 0)) or ai.surplus < 1500 or city.funds() < ai.reserve() + 10000:
		return {}
	plan.join_towns_due = ai.day + 300
	survey()
	var ids := []
	for id in groups.size():
		if groups[id].size() >= (12 if outlying else 3):
			ids.append(id)
	if ids.is_empty() or outlying and ids.size() < 2:
		plan.join_towns_due = ai.day + 3000
		return {}
	ids.sort_custom(func(a: int, b: int) -> bool: return groups[a].size() > groups[b].size() if groups[a].size() != groups[b].size() else a < b)
	if not outlying and city.population() >= 150000 and ai.day >= int(plan.get("approach_due", 0)):
		var spur := approach(ids[0])
		if not spur.is_empty():
			plan.join_towns_due = ai.day + 15
			return spur
	if ids.size() == 1:
		return {}
	var turn := posmod(int(plan.get("town_turn", 0)), ids.size() - 1)
	var id: int = ids[turn + 1]
	var order := build(route(id))
	if order.is_empty() and ai.owner and groups[id].size() >= 12 and city.population() >= 200000:
		order = build(route(id, PackedInt32Array(), true), false, true)
	if order.is_empty() and outlying and groups[id].size() >= 100 and ai.surplus >= 5000:
		order = reopen_road(id, ids[0])
		if order.is_empty():
			plan.join_towns_due = ai.day + 1500
	if not order.is_empty():
		plan.join_towns_due = ai.day + 15
	else:
		plan.town_turn = turn + 1
	return order

# Only after both surface routes fail, consider a short street through
# ordinary development to reconnect a substantial satellite district.
func reopen_road(id: int, main: int) -> Dictionary:
	if id == main:
		return {}
	var options: Array[Vector3i] = []
	for i in groups[id]:
		var start: Vector2i = ai.point(i)
		for d in 4:
			for step in range(1, 8):
				var j: int = ai.tile(start + DIR[d] * step)
				if j < 0 or ai.owner and ai.world.owners[j] != ai.owner:
					break
				if labels[j] == main and step >= 3:
					options.append(Vector3i(step, i, d))
					break
				var zone := city.zones[j] & 15
				if not zone or zone > 6 or city.terrain[j] or city.underground[j] or city.tile_flags[j] & Sc2TileFlags.WATER:
					break
				if city.buildings[j] < B.DEVELOPED_FIRST or city.buildings[j] > B.DEVELOPED_3X3_LAST:
					break
	options.sort()
	for k in mini(options.size(), 3):
		var option := options[k]
		var line: Array[Vector2i] = []
		for step in range(1, option.x):
			line.append(ai.point(option.y) + DIR[option.z] * step)
		var order: Dictionary = ai.Access.new(ai).clear_road(line, true)
		if not order.is_empty():
			return order
	return {}


# Two existing approaches at the same elevation can justify a cut
# across a fold of terrain. Price both ramps and all road work before
# reserving the corridor, even when the land needs only one brush.
func bypass(sites: RefCounted) -> Dictionary:
	if ai.owner or ai.day < int(plan.get("cut_due", 0)) or plan.has("line_a") or ai.surplus < 4000 or city.funds() < ai.reserve() + 30000:
		return {}
	plan.cut_due = ai.day + 30
	for tile in range(B.ONRAMP_FIRST, B.ONRAMP_LAST + 1):
		if sites.tiles(tile):
			plan.cut_due = ai.day + 3000
			return {}
	if not ToolAvailability.is_available(city, G.ROADS, H.ONRAMP):
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("cut_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + 512)
	plan.cut_walk = end % total
	if end == total:
		plan.cut_due = ai.day + 900
		plan.cut_turn = (int(plan.get("cut_turn", 0)) + 1) % 4
	var axis: Vector2i = [Vector2i.RIGHT, Vector2i.DOWN][int(plan.get("cut_turn", 0)) % 2]
	var side := 1 if int(plan.get("cut_turn", 0)) < 2 else -1
	var normal := side * Vector2i(-axis.y, axis.x)
	var attempts := 0
	for i in range(cursor, end):
		if city.terrain[i] or city.buildings[i] < B.FIRST_ROAD or city.buildings[i] > B.LAST_ROAD:
			continue
		var p: Vector2i = ai.point(i)
		for offset in range(1, 6):
			var stub := p + normal * offset
			if not ai.clear_site(stub, 1, 1, true):
				break
			var a := stub + axis
			var first := HighwayCommand.snap_anchor(a + normal)
			if Vector2(a + normal - first).dot(Vector2(normal)) != (0 if normal.x + normal.y > 0 else -1):
				continue
			for length in range(10, 25):
				var b := a + length * axis
				var last := HighwayCommand.snap_anchor(b + normal)
				var extent := last - first + Vector2i(2, 2)
				if not ai.clear_site(first, extent.x, extent.y, true):
					break
				var exit := b + axis
				for depth in range(1, 6):
					var q := exit - normal * depth
					if not ai.road_at(q):
						continue
					if city.terrain_id(q.x, q.y) or city.land_altitude(q.x, q.y) != city.land_altitude(p.x, p.y):
						break
					var area := Rect2i(first, extent).expand(stub).expand(exit)
					if not ai.clear_site(area.position, area.size.x, area.size.y, true):
						break
					var cut: Dictionary = ai.grade(area.position, area.size.y, p, area.size.x)
					if cut.get("kind") == "build" and quote(cut, first, last, p, q, stub, exit, axis):
						plan.line_a = ai.tile(a)
						plan.line_b = ai.tile(b)
						plan.line_side = side
						plan.line_until = ai.day + 450
						return cut
					attempts += 1
					if attempts >= 3:
						plan.cut_walk = (i + 1) % total
						return {}
					break
	return {}


func quote(cut: Dictionary, first: Vector2i, last: Vector2i, p: Vector2i, q: Vector2i, stub: Vector2i, exit: Vector2i, axis: Vector2i) -> bool:
	var copy := CityState.copy_for_edit(city)
	var path: Array[Vector2i] = []
	for v: Array in cut.path:
		path.append(Vector2i(v[0], v[1]))
	var grade := TerrainCommand.apply_path(copy, G.BULLDOZER, cut.tool, Vector2i(cut.start[0], cut.start[1]), path)
	if not grade.ok or grade.cost != cut.limit:
		return false
	var price := grade.cost
	for pair: Array in [[p, stub], [q, exit]]:
		var test := NetworkCommand.apply(copy, G.ROADS, H.ROAD, pair[0] + (pair[1] - pair[0]).sign(), pair[1], -1, 0)
		if not test.ok or test.stopped_early or test.bridge_built:
			return false
		price += test.cost
	var road := HighwayCommand.apply(copy, G.ROADS, H.HIGHWAY, first, last, 0)
	if not road.ok or road.stopped_early:
		return false
	price += road.cost
	for ramp: Vector2i in [stub + axis, exit - axis]:
		var entry := OnrampCommand.apply(copy, G.ROADS, H.ONRAMP, ramp)
		if not entry.ok:
			return false
		price += entry.cost
	return price <= mini(ai.surplus * 2, city.funds() - ai.reserve() - 15000)

# A road by a freight terminal may itself be isolated. Find the
# shortest feasible approach from the main street network, following
# the contour when a straight driveway would cut through a building.
func approach(main: int) -> Dictionary:
	var types := PackedInt32Array([B.CONTROL_TOWER_1, B.CONTROL_TOWER_2, B.RUNWAY, B.RUNWAY_CROSSING, B.CRANE, B.PLYMOUTH_ARCOLOGY, B.FOREST_ARCOLOGY, B.DARCO_ARCOLOGY, B.LAUNCH_ARCOLOGY])
	var sites := city.building_indices(types)
	plan.approach_due = ai.day + 90
	if sites.is_empty():
		return {}
	var cursor := posmod(int(plan.get("approach_site", 0)), sites.size())
	var checked := 0
	for k in mini(sites.size(), 160):
		var index := (cursor + k) % sites.size()
		var i := sites[index]
		plan.approach_site = (index + 1) % sites.size()
		var p: Vector2i = ai.point(i)
		var id := city.buildings[i]
		var width := 4 if id >= B.PLYMOUTH_ARCOLOGY else 1
		if width > 1 and (city.building_id(p.x - 1, p.y) == id or city.building_id(p.x, p.y - 1) == id):
			continue
		var reached := false
		var options := PackedInt32Array()
		for x in range(-3, width + 3):
			var reach := 3 - maxi(0, maxi(-x, x - width + 1))
			for y in range(-reach, width + reach):
				var q := p + Vector2i(x, y)
				var j: int = ai.tile(q)
				if j < 0:
					continue
				if labels[j] == main:
					reached = true
					break
				if city.terrain[j] or j == plan.get("detour_tile", -1):
					continue
				if ai.clear_site(q, 1, 1) and (not ai.owner or ai.world.owners[j] == ai.owner):
					options.append(j)
			if reached:
				break
		if reached or options.is_empty():
			continue
		var order := build(route(main, options), true)
		if not order.is_empty():
			plan.approach_site = index
			plan.approach_due = ai.day + 7
			return order
		checked += 1
		if checked >= 2:
			break
	return {}
