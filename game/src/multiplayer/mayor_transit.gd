extends RefCounted
## Check both access points and the intervening right of way before
## buying. Reconstruct the next step from live tiles, including on load.
@warning_ignore_start("integer_division")

const B = preload("res://src/tools/shared/building_tile_ids.gd")
const U = preload("res://src/tools/shared/underground_tile_ids.gd")
const G = CityToolIds.Group
const R = CityToolIds.Rail
const H = CityToolIds.Roads
const DIR := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]

var ai: RefCounted
var city: CityState
var plan: Dictionary


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan


static func valid(plan_data: Dictionary, size: int) -> bool:
	if not plan_data.has("line_a"):
		return true
	for key in ["line_a", "line_b"]:
		if not CoopWorld.whole_number(plan_data.get(key), 0, size * size - 1):
			return false
	var a := Vector2i(int(plan_data.line_a) / size, int(plan_data.line_a) % size)
	var b := Vector2i(int(plan_data.line_b) / size, int(plan_data.line_b) % size)
	var length := maxi(absi(a.x - b.x), absi(a.y - b.y))
	return (a.x == b.x or a.y == b.y) and length >= 6 and length <= 36 and CoopWorld.whole_number(plan_data.get("line_side"), -1, 1) and CoopWorld.whole_number(plan_data.get("line_until"), 0, 2147483647)


func finish(delay: int) -> void:
	plan.erase("line_a")
	plan.erase("line_b")
	plan.erase("line_until")
	plan.erase("line_side")
	plan.transit_due = ai.day + delay


func next() -> Dictionary:
	if plan.has("line_a"):
		var a: Vector2i = ai.point(int(plan.line_a))
		var b: Vector2i = ai.point(int(plan.line_b))
		if ai.day < int(plan.line_until):
			var order := freeway(a, b, int(plan.line_side)) if plan.line_side else metro(a, b)
			if not order.is_empty():
				return order
		finish(300)
		return {}
	if ai.day < int(plan.get("transit_due", 0)) or ai.surplus < 400 or city.funds() < ai.reserve() + 4500:
		return {}
	var sites: RefCounted = ai.Sites.new(ai)
	var stations: int = sites.tiles(B.SUBWAY_STATION)
	var ramps := 0
	for tile in range(B.ONRAMP_FIRST, B.ONRAMP_LAST + 1):
		ramps += sites.tiles(tile)
	var trains := stations < mini(16, 2 + ai.developed / 320) and ToolAvailability.is_available(city, G.RAIL, R.SUBWAY_STATION)
	var roads := ramps < 2 and ToolAvailability.is_available(city, G.ROADS, H.ONRAMP)
	if not trains and not roads:
		plan.transit_due = ai.day + 600
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("transit_walk", 0)), 0, total - 1)
	var stop := mini(total, cursor + 256)
	plan.transit_walk = stop % total
	plan.transit_due = ai.day + (150 if stop == total else 5)
	var best := 0
	var choice := []
	var layers: RefCounted = ai.Renewal.new(ai)
	var checks := 0
	var roads_checked := 0
	for k in range(cursor, stop):
		var i := (int(plan.origin) + k) % total
		if city.buildings[i] < B.FIRST_ROAD or city.buildings[i] > B.LAST_ROAD:
			continue
		var road: Vector2i = ai.point(i)
		roads_checked += 1
		if roads_checked > 10:
			plan.transit_walk = k
			break
		var hot := city.traffic_density(road.x, road.y)
		for heading: Vector2i in DIR:
			if roads and heading in [Vector2i.RIGHT, Vector2i.DOWN]:
				var route := tangent(road, heading, hot)
				if not route.is_empty() and route[3] > best:
					choice = route
					best = route[3]
			var a := road + heading
			if not trains or not station_site(a):
				continue
			for axis: Vector2i in DIR:
				for d in range(1, 25):
					var b := a + axis * d
					var j: int = ai.tile(b)
					if j < 0 or (ai.owner and not ai.available(j)):
						break
					var under := city.underground[j]
					if under >= U.PIPE_FIRST and under != (U.PIPE_TB if axis.x else U.PIPE_LR):
						break
					if d < 7 or under or not station_site(b):
						continue
					if not has_road(b):
						continue
					var people: int = layers.local_value("XPOP", a) + layers.local_value("XPOP", b)
					var score := 20 + people + hot + d * 3
					if score > best:
						choice = [a, b, 0]
						best = score
			checks += 1
			if checks >= 6:
				break
		if checks >= 6:
			plan.transit_walk = (k + 1) % total
			break
	if choice.is_empty():
		return {}
	plan.line_a = ai.tile(choice[0])
	plan.line_b = ai.tile(choice[1])
	plan.line_side = choice[2]
	plan.line_until = ai.day + 120
	var project := freeway(choice[0], choice[1], choice[2]) if choice[2] else metro(choice[0], choice[1])
	if project.is_empty():
		finish(10)
	return project


func ordinary_road(p: Vector2i) -> bool:
	var i: int = ai.tile(p)
	return i >= 0 and city.buildings[i] >= B.FIRST_ROAD and city.buildings[i] <= B.LAST_ROAD and (not ai.owner or ai.world.owners[i] == ai.owner)


func has_road(p: Vector2i) -> bool:
	for direction: Vector2i in DIR:
		if ordinary_road(p + direction):
			return true
	return false


func station_site(p: Vector2i) -> bool:
	if not ai.clear_site(p, 1, 1) or city.underground[ai.tile(p)]:
		return false
	for direction: Vector2i in DIR:
		var q := p + direction
		if city.is_powered(q.x, q.y):
			return true
	return false


func metro(a: Vector2i, b: Vector2i) -> Dictionary:
	var axis := (b - a).sign()
	var missing := false
	var p := a
	while true:
		var i: int = ai.tile(p)
		if i < 0 or (ai.owner and not ai.available(i)) or city.underground[i] == U.MISSILE_SILO:
			return {}
		if not NetworkTileMembership.subway(city.underground[i]):
			missing = true
		if p == b:
			break
		p += axis
	if missing:
		if not station_site(a) or not station_site(b):
			return {}
		var copy := CityState.copy_for_edit(city)
		var preview := NetworkCommand.apply(copy, G.RAIL, R.SUBWAY, a, b, -1, 0)
		if not preview.ok or preview.stopped_early or preview.cost + 800 + ai.reserve() > city.funds():
			return {}
		for end: Vector2i in [a, b]:
			if not BuildingSites.preview_valid(copy, G.RAIL, R.SUBWAY_STATION, end):
				return {}
		var order: Dictionary = ai.build(G.RAIL, R.SUBWAY, a, b)
		if order.get("kind") == "build":
			order.limit = preview.cost
		return order
	for end: Vector2i in [a, b]:
		if city.building_id(end.x, end.y) != B.SUBWAY_STATION and ai.clear_site(end, 1, 1) and BuildingSites.preview_valid(city, G.RAIL, R.SUBWAY_STATION, end):
			return ai.build(G.RAIL, R.SUBWAY_STATION, end)
	return {}


# Look for a tangent between two separate streets. Both stubs run
# perpendicular to the highway. Their length is part of the estimate.
func tangent(road: Vector2i, axis: Vector2i, hot: int) -> Array:
	var result := []
	var best := 0
	for side: int in [1, -1]:
		var normal := side * Vector2i(-axis.y, axis.x)
		for offset in 6:
			var start := road + normal * offset
			if offset and not ai.clear_site(start, 1, 1):
				break
			var a := start + axis
			var highway := a + normal
			var first := HighwayCommand.snap_anchor(highway)
			if Vector2(highway - first).dot(Vector2(normal)) != (0 if normal.x + normal.y > 0 else -1):
				continue
			if not ai.clear_site(a, 1, 1) or not ai.clear_site(first, 2, 2):
				continue
			for length in range(10, 33):
				var b := a + axis * length
				var last := HighwayCommand.snap_anchor(b + normal)
				if not ai.clear_site(last, 2, 2):
					break
				if not ai.clear_site(b, 1, 1):
					continue
				var link := spur(b + axis, normal)
				if link.x < 0:
					continue
				var score := 350 + length * 6 + hot + city.traffic_density(link.x, link.y) - (offset + maxi(absi(b.x + axis.x - link.x), absi(b.y + axis.y - link.y))) * 15
				if score > best and ai.clear_site(first, last.x - first.x + 2, last.y - first.y + 2):
					result = [a, b, side, score]
					best = score
	return result


func spur(end: Vector2i, normal: Vector2i) -> Vector2i:
	for depth in 6:
		var p := end - normal * depth
		if ordinary_road(p):
			return p
		if not ai.clear_site(p, 1, 1):
			break
	return Vector2i(-1, -1)


func freeway(a: Vector2i, b: Vector2i, side: int) -> Dictionary:
	var axis := (b - a).sign()
	var normal := side * Vector2i(-axis.y, axis.x)
	var first := HighwayCommand.snap_anchor(a + normal)
	var last := HighwayCommand.snap_anchor(b + normal)
	var extent := last - first + Vector2i(2, 2)
	if mini(extent.x, extent.y) != 2:
		return {}
	if ai.clear_site(first, extent.x, extent.y):
		var copy := CityState.copy_for_edit(city)
		var extra := PackedInt32Array([ai.tile(a), ai.tile(b)])
		var stubs := []
		var cost := 100
		for end: Vector2i in [a - axis, b + axis]:
			var road := spur(end, normal)
			if road.x < 0:
				return {}
			if road == end:
				continue
			var start := road + normal
			var test := NetworkCommand.apply(copy, G.ROADS, H.ROAD, start, end, -1, 0)
			if not test.ok or test.stopped_early or test.bridge_built:
				return {}
			cost += test.cost
			stubs.append([start, end])
			for q in test.dry_points:
				extra.append(ai.tile(q))
		var preview := HighwayCommand.apply(copy, G.ROADS, H.HIGHWAY, first, last, 0)
		if not preview.ok or preview.stopped_early or preview.cost + cost + ai.reserve() > city.funds():
			return {}
		for ramp: Vector2i in [a, b]:
			if not ai.clear_site(ramp, 1, 1) or not OnrampCommand.apply(copy, G.ROADS, H.ONRAMP, ramp).ok:
				return {}
		if ai.owner:
			if not ai.acquire(first, extent, preview.cost + cost, false, extra):
				return {}
			if not ai.purchase.is_empty():
				return ai.purchase
		if not stubs.is_empty():
			return ai.build(G.ROADS, H.ROAD, stubs[0][0], stubs[0][1])
		var order: Dictionary = ai.build(G.ROADS, H.HIGHWAY, first, last)
		if order.get("kind") == "build":
			order.limit = preview.cost
		return order
	for ramp: Vector2i in [a, b]:
		if ai.clear_site(ramp, 1, 1) and OnrampCommand.apply(city, G.ROADS, H.ONRAMP, ramp, false, true).ok:
			return ai.build(G.ROADS, H.ONRAMP, ramp)
	return {}
