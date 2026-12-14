extends RefCounted
## Plan the approaches and reserve continuous land behind a working
## berth. Extend an airfield in strips rather than scattering new zones.
@warning_ignore_start("integer_division")
const G = CityToolIds.Group
const P = CityToolIds.Ports
const H = CityToolIds.Roads
const B = preload("res://src/tools/shared/building_tile_ids.gd")

var ai: RefCounted
var city: CityState
var plan: Dictionary


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan


static func target(air: bool, population: int) -> int:
	if air:
		return 100 if population >= 1000000 else (64 if population >= 100000 else 36)
	return 64 if population >= 1000000 else (32 if population >= 100000 else 16)


func apron(r: Rect2i, tool: int) -> Dictionary:
	if not ai.clear_site(r.position, r.size.x, r.size.y):
		return {}
	var last := r.end - Vector2i.ONE
	var quote := ZoneCommand.preview_rectangle(city, G.PORTS, tool, r.position, last, r.get_area() > 1)
	if not quote.ok or not quote.affordable or quote.changed_tiles != r.get_area():
		return {}
	var land: int = r.get_area() * ai.world.land_price if ai.owner else 0
	if quote.cost + land + ai.reserve() + (500 if tool == P.SEAPORT else 1200) > city.funds():
		return {}
	return ai.build(G.PORTS, tool, r.position, last)


func yard(map: CityState, p: Vector2i) -> bool:
	var lots: Array[Vector2i] = [p]
	var walk := 0
	while walk < lots.size() and lots.size() < 12:
		var q := lots[walk]
		walk += 1
		for dir: Vector2i in RegionRules.DIRECTIONS:
			var next := q + dir
			if next in lots or p.distance_squared_to(next) > 36:
				continue
			var i := map.index_of(next.x, next.y)
			if i < 0 or map.terrain[i] or map.is_water(next.x, next.y) or map.zones[i] & 15:
				continue
			if map.buildings[i] >= B.SMALL_PARK or map.buildings[i] == B.RADIOACTIVE_WASTE:
				continue
			if ai.owner and not ai.available(i):
				continue
			lots.append(next)
	return lots.size() >= 12


func berth(p: Vector2i, sea: Vector2i) -> Dictionary:
	var side := Vector2i(sea.y, sea.x)
	for extent: Vector2i in [Vector2i(6, 4), Vector2i(4, 4), Vector2i(4, 3), Vector2i(3, 4), Vector2i(6, 2)]:
		for shift in extent.x:
			var a := p - side * shift
			var b := a + side * (extent.x - 1) - sea * (extent.y - 1)
			var order := apron(Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE), P.SEAPORT)
			if not order.is_empty():
				return order
	# A feeder can split a rectangular yard. Start an irregular port
	# only if there are at least twelve connected, buildable lots.
	if not yard(city, p):
		return {}
	for dir: Vector2i in [side, -side, -sea]:
		for length in range(5, 0, -1):
			var end := p + dir * length
			var order := apron(Rect2i(p.min(end), (p - end).abs() + Vector2i.ONE), P.SEAPORT)
			if not order.is_empty():
				return order
	return {}


func enlarge(sites: RefCounted) -> Dictionary:
	# Complete the cargo yard even if the first crane has yet to open.
	# Roads, utilities and other ownership remain off limits.
	var wharf := int(plan.get("wharf", -1))
	if wharf >= 0 and (wharf >= city.buildings.size() or city.zones[wharf] & 15 != 9 or ai.owner and ai.world.owners[wharf] != ai.owner):
		plan.erase("wharf")
		wharf = -1
	if ai.day < int(plan.get("port_review", 0)):
		return {}
	if ai.surplus < (150 if wharf >= 0 else 500) or city.funds() < ai.reserve() + (1600 if wharf >= 0 else 5500):
		return {}
	var docks: bool = wharf >= 0 or sites.tiles(B.CRANE) > 0
	var air: bool = sites.tiles(B.RUNWAY) > 0 and city.population() >= 100000
	if not docks and not air:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("port_strip", 0)), 0, total - 1)
	if wharf >= 0:
		cursor = wharf
	var end := mini(total, cursor + 2048)
	plan.port_strip = end % total
	plan.port_review = ai.day + (900 if end == total else 15)
	for i in range(cursor, end):
		var id := city.buildings[i]
		var airport := id == B.RUNWAY
		if i != wharf and not ((airport and air) or (id == B.CRANE and docks)):
			continue
		var zone := 8 if airport else 9
		if city.zones[i] & 15 != zone or ai.owner and ai.world.owners[i] != ai.owner:
			continue
		var tool := P.AIRPORT if airport else P.SEAPORT
		var cap := target(airport, city.population())
		var queue: Array[Vector2i] = [ai.point(i)]
		var seen := {i: true}
		var bounds := Rect2i(queue[0], Vector2i.ONE)
		var walk := 0
		while walk < queue.size() and queue.size() < cap:
			var point := queue[walk]
			walk += 1
			for dir: Vector2i in RegionRules.DIRECTIONS:
				var p := point + dir
				var j: int = ai.tile(p)
				if j < 0 or seen.has(j) or city.zones[j] & 15 != zone or ai.owner and ai.world.owners[j] != ai.owner:
					continue
				seen[j] = true
				queue.append(p)
				bounds = bounds.merge(Rect2i(p, Vector2i.ONE))
		# Advance past this component even if a large airfield has
		# dozens of runway tiles in the same scan band.
		plan.port_strip = (i + 1) % total
		if airport:
			plan.port_strip = mini(total, bounds.end.x * city.map_size) % total
		plan.port_review = ai.day + 150
		if queue.size() >= cap:
			plan.erase("wharf")
			return {}
		var preferred := Vector2i.RIGHT if bounds.size.x <= bounds.size.y else Vector2i.DOWN
		var other := Vector2i(preferred.y, preferred.x)
		for dir: Vector2i in [preferred, -preferred, other, -other]:
			var along := Vector2i(absi(dir.y), absi(dir.x))
			var span := bounds.size.x if along.x else bounds.size.y
			if span > 12:
				continue
			var a := bounds.position + dir.max(Vector2i.ZERO) * bounds.size + dir.min(Vector2i.ZERO)
			for depth: int in [2, 1]:
				var b := a + dir * (depth - 1) + along * (span - 1)
				var order := apron(Rect2i(a.min(b), (b - a).abs() + Vector2i.ONE), tool)
				if not order.is_empty():
					plan.port_strip = i
					plan.port_review = ai.day + (3 if order.kind == "land_buy" or wharf >= 0 else 300)
					return order
		if not airport:
			for p in queue:
				for dir: Vector2i in RegionRules.DIRECTIONS:
					var a := p + dir
					if not ai.clear_site(a, 1, 1):
						continue
					for length in range(3, 0, -1):
						var b := p + dir * length
						var order := apron(Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE), tool)
						if not order.is_empty():
							plan.port_strip = i
							plan.port_review = ai.day + (3 if order.kind == "land_buy" or wharf >= 0 else 60)
							return order
		plan.erase("wharf")
		return {}
	return {}


# Roads for commerce and a limited number of regional highway links.
# Railheads are chosen separately by the freight planner.
func outlets(sites: RefCounted) -> Dictionary:
	if ai.day < int(plan.get("edge_due", 0)) or ai.developed < 650 or ai.surplus < 600 or city.funds() < ai.reserve() + 4500:
		return {}
	var n := city.map_size
	var ramps := 0
	for tile in range(B.ONRAMP_FIRST, B.ONRAMP_LAST + 1):
		ramps += sites.tiles(tile)
	var freeway: bool = ramps >= 2 and ai.traffic >= 16 and city.population() >= 60000
	var existing: Array[Vector2i] = []
	var roads := 0
	var motorways := 0
	var overlays := city.text_overlays
	var index := OverlayData.find(overlays, Sc2OverlayLayout.CONNECTION_MARKER)
	while index >= 0:
		existing.append(ai.point(index))
		var id := city.buildings[index]
		if id in [B.HIGHWAY_STRAIGHT_1, B.HIGHWAY_STRAIGHT_2] or (id >= B.HIGHWAY_SLOPE_FIRST and id <= B.HIGHWAY_INTERSECTION):
			motorways += 1
		elif ai.road_at(ai.point(index)):
			roads += 1
		index = OverlayData.find(overlays, Sc2OverlayLayout.CONNECTION_MARKER, index + 1)
	var street := roads < mini(4, 1 + sites.workers(3) / 800)
	freeway = freeway and motorways < 2
	if not street and not freeway:
		plan.edge_due = ai.day + 900
		return {}
	var cursor := clampi(int(plan.get("edge_walk", 0)), 0, 4 * n - 1)
	var end := mini(4 * n, cursor + 12)
	plan.edge_due = ai.day + (900 if end == 4 * n else 9)
	plan.edge_walk = end % (4 * n)
	for k in range(cursor, end):
		var dir: Vector2i = RegionRules.DIRECTIONS[k / n]
		var along := Vector2i(absi(dir.y), absi(dir.x))
		var border := dir.max(Vector2i.ZERO) * (n - 1) + along * (k % n)
		var close := false
		for other in existing:
			if border.distance_squared_to(other) < 225:
				close = true
				break
		if close:
			continue
		for distance in range(1, mini(n / 2, 52)):
			var q := border - dir * distance
			var j: int = ai.tile(q)
			if ai.owner and not ai.available(j):
				break
			var id := city.buildings[j]
			var express := id in [B.HIGHWAY_STRAIGHT_1, B.HIGHWAY_STRAIGHT_2]
			if (street and ai.road_at(q)) or (express and freeway):
				if not express and (distance > 22 or not ai.road_at(q - dir)):
					break
				var order := connect_edge(q, border, express)
				plan.edge_walk = (k + 1) % (4 * n)
				if not order.is_empty():
					plan.edge_due = ai.day + (3 if order.kind == "land_buy" else 450)
					if order.kind == "land_buy":
						plan.edge_walk = k
					return order
				return {}
			if id >= B.SMALL_PARK or city.zones[j] & 15 or city.is_water(q.x, q.y):
				break
	return {}


# Ordinary blocks need space on all sides for a street. A frontage at
# the map boundary can use the existing street on the inland side.
func edge_lots() -> Dictionary:
	if ai.day < int(plan.get("rim_due", 0)) or ai.developed < 400 or ai.surplus < 300:
		return {}
	var n := city.map_size
	var cursor := clampi(int(plan.get("rim_walk", 0)), 0, 4 * n - 1)
	var end := mini(4 * n, cursor + 32)
	plan.rim_due = ai.day + (1200 if end == 4 * n else 30)
	plan.rim_walk = end % (4 * n)
	for k in range(cursor, end):
		var dir: Vector2i = RegionRules.DIRECTIONS[k / n]
		var along := Vector2i(absi(dir.y), absi(dir.x))
		var p := dir.max(Vector2i.ZERO) * (n - 1) + along * (k % n)
		if not ai.clear_site(p, 1, 1, false, false, true):
			continue
		var anchor := p - dir
		if not city.is_powered(anchor.x, anchor.y) or not city.tile_flags[ai.tile(anchor)] & Sc2TileFlags.WATERED:
			continue
		if not ai.road_at(anchor) and not ai.road_at(anchor - dir) and not ai.road_at(p - along):
			continue
		var group: int = ai.zone_type(false)
		for length in range(3, 1, -1):
			var last := p + along * (length - 1)
			var extent := last - p + Vector2i.ONE
			if not ai.clear_site(p, extent.x, extent.y, false, false, true):
				continue
			var quote := ZoneCommand.preview_rectangle(city, group, 1, p, last, true)
			if quote.ok and quote.affordable and quote.changed_tiles == length:
				var order: Dictionary = ai.build(group, 1, p, last)
				if order.get("kind") == "land_buy":
					plan.rim_walk = k
					plan.rim_due = ai.day + 3
				return order
	return {}


func connect_edge(p: Vector2i, border: Vector2i, express: bool) -> Dictionary:
	var tool := H.HIGHWAY if express else H.ROAD
	var copy := CityState.copy_for_edit(city)
	var test := HighwayCommand.apply(copy, G.ROADS, tool, p, border, 1) if express else NetworkCommand.apply(copy, G.ROADS, tool, p, border, -1, 1)
	if not test.ok or not test.connection_built or test.stopped_early or test.bridge_built or test.cost + ai.reserve() + 1500 > city.funds():
		return {}
	var changed := CoopWorld.changed_tiles(city.document, copy.document)
	for j in changed:
		if city.zones[j] & 15 or ai.owner and not ai.available(j):
			return {}
	if ai.owner:
		if not ai.acquire(p.min(border), (p - border).abs() + Vector2i.ONE, test.cost, false, changed):
			return {}
		if not ai.purchase.is_empty():
			return ai.purchase
	var order: Dictionary = ai.build(G.ROADS, tool, p, border)
	if order.get("kind") == "build":
		order.connection = 1
		order.limit = test.cost
	return order
