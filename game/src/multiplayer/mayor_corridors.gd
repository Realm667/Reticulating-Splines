extends RefCounted
## Grow a street along the contour, with two-deep frontage on its inside.
## The two depots of a commuter line bookend the same walkable strip.
@warning_ignore_start("integer_division")

const G = CityToolIds.Group
const R = CityToolIds.Rail
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const D = preload("res://src/multiplayer/mayor_districts.gd")
const MIN_LIMIT := 14
const DIR := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
const ANCHOR := 0
const HEADING := 1
const LENGTH := 2
const BEND := 3
const TRAIN := 4
const ZONE := 5
const BANK := 6
const DONE := 7
const RAMP := 8

var ai: RefCounted
var city: CityState
var plan: Dictionary
var routes: Array


class Strip:
	var a: Vector2i
	var junction: Vector2i
	var rise: int
	var ramp: int
	var forward: Vector2i
	var side: Vector2i
	var length: int
	var bend: int
	var turn: int
	var train: bool
	var bank: bool

	func _init(row: Array, size: int) -> void:
		a = Vector2i(int(row[ANCHOR]) / size, int(row[ANCHOR]) % size)
		forward = DIR[int(row[HEADING]) % 4]
		side = Vector2i(-forward.y, forward.x) * (1 if int(row[HEADING]) % 8 < 4 else -1)
		length = int(row[LENGTH])
		bend = int(row[BEND])
		junction = a
		rise = int(row[RAMP])
		ramp = absi(rise)
		a += forward * ramp
		turn = -1 if row[HEADING] < 8 else 1
		train = bool(row[TRAIN])
		bank = bool(row[BANK])

	func at(x: int, y: int) -> Vector2i:
		return a + x * forward + y * side

	func lot(x: int, depth: int) -> Vector2i:
		return at(x, depth + turn * clampi(x - (3 if turn < 0 else 2), 0, bend))

	func runs(track: bool) -> Array[Vector2i]:
		var start := 3 - turn if track else 3
		var h := 3 if track else 0
		return [at(1, h) if track else junction + forward, at(start, h), at(start + bend, h + turn * bend), at(length, h + turn * bend)]

	func outer_edge() -> Array[Vector2i]:
		# Only the straight section past the bend can take a crossing.
		var first := lot(3 + bend, 0)
		var last := lot(length, 0)
		if Vector2i(forward.y, -forward.x) == -side:
			return [first, last]
		return [last, first]

	func footprint() -> Array[Vector2i]:
		var points: Array[Vector2i] = []
		for x in range(1, length + 1):
			for depth in 3:
				points.append(lot(x, depth))
			if x >= 3 and x < 3 + bend:
				points.append(lot(x, -1))
			if train:
				var first := 3 - turn
				var y := 3 + turn * clampi(x - first, 0, bend)
				points.append(at(x, y))
				if x >= first and x < first + bend:
					points.append(at(x, y + turn))
		return points


static func valid(rows: Variant, size: int) -> bool:
	if not rows is Array or rows.size() > maxi(MIN_LIMIT, size * size / 240):
		return false
	for row: Variant in rows:
		if not row is Array or row.size() != 9 or not CoopWorld.whole_number(row[RAMP], -3, 3):
			return false
		for i in RAMP:
			if not CoopWorld.whole_number(row[i], 0, size * size - 1):
				return false
		if row[HEADING] > 15 or row[LENGTH] < 6 or row[LENGTH] > 14 or row[BEND] < 2 or row[BEND] > 4:
			return false
		if row[TRAIN] > 1 or row[DONE] > 1 or row[BANK] > 1 or row[TRAIN] + row[BANK] > 1:
			return false
		if row[LENGTH] < row[BEND] + (6 if row[TRAIN] else 4) or int(row[ZONE]) not in [G.RESIDENTIAL, G.INDUSTRIAL, G.COMMERCIAL]:
			return false
		var s := Strip.new(row, size)
		var bounds := Rect2i(1, 1, size - 2, size - 2)
		if not bounds.has_point(s.junction) or not bounds.has_point(s.junction + s.side) or not bounds.has_point(s.a + s.side):
			return false
		for p in s.footprint():
			if not bounds.has_point(p):
				return false
	return true


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan
	routes = plan.get("routes", [])


func survey() -> void:
	for row: Array in routes:
		var s := Strip.new(row, city.map_size)
		for x in range(1, s.length + 1):
			var p := s.lot(x, 1)
			ai.count_lots(Rect2i(p.min(p + s.side), s.side.abs() + Vector2i.ONE))
			if s.bank and x > s.length - 3:
				ai.reliable_water += ai.pump_yield(p)


func candidates() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for row: Array in routes:
		var s := Strip.new(row, city.map_size)
		result.append(s.lot(s.length, 0))
	var districts := D.new(ai)
	for row: Array in districts.blocks:
		if row[D.FRONTAGE]:
			continue
		var corners := districts.rim(districts.rect(row))
		for edge in 4:
			var a := corners[edge]
			var b := corners[edge + 1]
			result.append(a)
			result.append((a + b) / 2)
	result.append(ai.origin + Vector2i(4, 0))
	result.append(ai.origin + Vector2i(4, 7))
	# A short branch may leave the last straight even when the end
	# of the street is already against a cliff.
	for row: Array in routes:
		var s := Strip.new(row, city.map_size)
		if plan.has("full") and ai.developed < 1200:
			for k in range(1, s.length - 1):
				result.append(s.lot(k, 0))
		if s.length > s.bend + 4:
			result.append(s.lot(s.length - 1, 0))
	return result


func connected(s: Strip) -> bool:
	if not ai.road_at(s.junction) or ai.wire(city.building_id(s.junction.x, s.junction.y)):
		return false
	var p := s.junction + s.side
	if ai.road_at(p):
		var id := city.building_id(p.x, p.y)
		if not ai.feed_possible(p) or (id not in [B.ROAD_STRAIGHT_1, B.ROAD_STRAIGHT_2] and not ai.wire(id)):
			return false
		p -= s.forward
	return city.is_powered(p.x, p.y) and not ai.road_at(p)


# A cluster of freight depots on the boundary may not have a
# passenger service. Look for an independent line while there is
# still enough frontage for two stops, before the last blocks fill.
func reserve_line() -> bool:
	var capacity := maxi(MIN_LIMIT, city.buildings.size() / 240)
	if routes.size() < capacity * 3 / 5 or routes.size() >= capacity or ai.own.engine.rail_passengers:
		return false
	if ai.day < int(plan.get("train_due", 0)) or ai.surplus < 300:
		return false
	for row: Array in routes:
		if row[TRAIN]:
			return false
	var transit: RefCounted = ai.Transit.new(ai)
	var i := city.buildings.find(B.RAIL_STATION)
	while i >= 0:
		if transit.has_road(ai.point(i)):
			return false
		i = city.buildings.find(B.RAIL_STATION, i + 1)
	# Give the railway up to ten years to accumulate its budget
	# and find a site. Resume ordinary expansion if no line fits.
	if not plan.has("train_until"):
		plan.train_until = ai.day + 10 * CityCalendar.DAYS_PER_YEAR
	if ai.day < int(plan.train_until):
		return true
	plan.erase("train_until")
	plan.train_due = ai.day + 10 * CityCalendar.DAYS_PER_YEAR
	return false


# Test only part of the street network per host step. Compare the height
# of each prospective building lot with the connecting street, rewarding
# long usable stretches that run around a hill instead of through it.
func search(rush: bool, passenger := false) -> Dictionary:
	if routes.size() >= maxi(MIN_LIMIT, city.map_size * city.map_size / 240) or ai.day < int(plan.get("route_due", 0)):
		return {}
	var anchors: Array[Vector2i] = []
	var cursor := int(plan.get("train_walk" if passenger else "route_scan", 0))
	var next_band := 0
	if passenger:
		# Freight lines may have occupied the original junctions. Check
		# the live street frontage a bounded strip at a time.
		next_band = clampi(cursor, 0, city.buildings.size())
		var limit := mini(next_band + 512, city.buildings.size())
		while next_band < limit and anchors.size() < 12:
			var p: Vector2i = ai.point(next_band)
			next_band += 1
			if ai.road_at(p):
				anchors.append(p)
		cursor = 0
	else:
		anchors = candidates()
		cursor = clampi(cursor, 0, anchors.size())
	var stop := anchors.size() if passenger else mini(cursor + 3, anchors.size())
	var rail: bool = ToolAvailability.is_available(city, G.RAIL, R.RAIL_DEPOT) and city.funds() >= ai.reserve() + 3000
	rail = rail and (ai.developed >= 60 or not plan.has("terrace"))
	var has_line := false
	for previous: Array in routes:
		if previous[TRAIN]:
			has_line = true
	var options: Array = []
	var bank: bool = ai.reliable_water < ai.developed + (125 if ai.developed > 450 else 68)
	var attempt := clampi(int(plan.get("climb", 0)), 0, 6)
	var high := attempt if attempt <= 3 else 3 - attempt
	var zone: int = ai.zone_type(rush)
	for i in range(cursor, stop):
		var p := anchors[i]
		var height := city.land_altitude(p.x, p.y) + high
		for heading in 16:
			var row := [ai.tile(p), heading, 10, 3, 0, zone, 0, 0, high]
			var s := Strip.new(row, city.map_size)
			if not ai.clear_site(s.at(1, 0), 1, 1, true) or not connected(s) or not ramp_space(s):
				continue
			# Once a railway exists, only extend from a live railhead.
			var tracks := rail and (not has_line or railhead(s))
			for length: int in ([11, 9, 8, 6] if tracks else [10, 8, 6]):
				s.length = length
				s.train = tracks and length >= 9
				if passenger and not s.train:
					continue
				s.bend = mini(length - 4, 3)
				var slope := terrain_cost(s, height)
				if slope < 0:
					continue
				var estimate := slope * 10 + (1600 if s.train else 650)
				if estimate + ai.reserve() > city.funds():
					continue
				var value := 10 * length + (120 if s.train else 0) - 2 * slope
				var choice := [row[ANCHOR], heading, length, s.bend, int(s.train), zone, int(bank and not s.train), 0, high]
				options.append([value, choice, options.size()])
	# A more distant slope can also move during levelling. Try a short
	# alternative if the best estimate fails the actual tool preview.
	options.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0] if a[0] != b[0] else a[2] < b[2])
	for i in mini(options.size(), 4):
		var best: Array = options[i][1]
		var prepare := prepare_site(Strip.new(best, city.map_size))
		if prepare.is_empty():
			continue
		if prepare.get("kind") == "land_buy":
			if not passenger:
				plan.route_scan = cursor
			return prepare
		routes.append(best)
		plan.routes = routes
		plan.erase("climb")
		plan.erase("route_scan")
		plan.erase("full")
		return construct() if prepare.has("ready") else prepare
	if passenger:
		plan.train_walk = next_band % city.buildings.size()
		if not plan.train_walk:
			plan.train_due = ai.day + 3 * CityCalendar.DAYS_PER_YEAR
		return {}
	if stop < anchors.size():
		plan.route_scan = stop
		plan.next = ai.day
	elif attempt < 6 and (routes.size() < 7 or (plan.has("full") and ai.developed < 1200)):
		plan.route_scan = 0
		plan.climb = attempt + 1
		plan.next = ai.day
	else:
		plan.erase("climb")
		plan.erase("route_scan")
		plan.route_due = ai.day + 300
	return {}


func terrain_cost(s: Strip, height: int) -> int:
	var slope := 0
	for point in s.footprint():
		if not ai.clear_site(point, 1, 1, true):
			return -1
		slope += absi(city.land_altitude(point.x, point.y) - height) * 2 + int(city.terrain_id(point.x, point.y) != 0)
	return slope


func ramp_space(s: Strip) -> bool:
	for i in s.ramp:
		for side in 2:
			if not ai.clear_site(s.junction + s.forward * (i + 1) + s.side * side, 1, 1, true):
				return false
	return true


func passable(copy: CityState, s: Strip) -> bool:
	for group: int in [G.ROADS, G.POWER, G.WATER]:
		var offset := Vector2i.ZERO if group == G.ROADS else s.side
		var end := s.a + offset
		var test := NetworkCommand.apply(copy, group, 0, s.junction + s.forward + offset, end, -1, 0)
		if not test.ok or test.stopped_early or test.dry_points.is_empty() or test.dry_points.back() != end:
			return false
	return true


func prepare_site(s: Strip) -> Dictionary:
	var cells := s.footprint()
	var target := city.land_altitude(s.junction.x, s.junction.y) + s.rise
	var reference := s.junction if s.ramp == 0 else Vector2i(-1, -1)
	var selected := PackedInt32Array()
	var brush := {}
	var level := false
	for i in s.ramp:
		selected.append(ai.tile(s.junction + s.forward * (i + 1)))
		selected.append(ai.tile(s.junction + s.forward * (i + 1) + s.side))
	for p in cells:
		selected.append(ai.tile(p))
		level = level or city.terrain_id(p.x, p.y) != 0 or city.land_altitude(p.x, p.y) != target
		for x in range(p.x - 1, p.x + 2):
			for y in range(p.y - 1, p.y + 2):
				var h := city.land_altitude(x, y)
				if h == target and reference.x < 0 and ai.clear_site(Vector2i(x, y), 1, 1, true):
					reference = Vector2i(x, y)
				var count := absi(h - target) if h > target or p == Vector2i(x, y) else 0
				if count:
					brush[Vector2i(x, y)] = count
	var allowance := 2200 if s.train else 850
	var order := {}
	if level:
		if reference.x < 0:
			return {}
		selected.append(ai.tile(reference))
		var path: Array[Vector2i] = []
		for p: Vector2i in brush:
			for n in int(brush[p]):
				path.append(p)
		if path.is_empty() or path.size() > 256:
			return {}
		var copy := CityState.copy_for_edit(city)
		var preview := TerrainCommand.apply_path(copy, G.BULLDOZER, CityToolIds.Bulldozer.LEVEL, reference, path)
		if not preview.ok or preview.skipped_conflicts or preview.skipped_insufficient:
			return {}
		# When boxed in, compare net serviced frontage with the tax
		# base. A large balance alone is no reason to level a mountain.
		var ceiling: int = 4000 + 500 * ai.level
		if plan.has("full") and ai.surplus > 150 and ai.developed > 80:
			var lots := s.length * 2 - (8 if s.train else 6 if s.bank else 0)
			var return_per_lot: int = clampi(ai.surplus * 100 / ai.developed, 30, 200)
			ceiling = maxi(ceiling, mini(city.funds() / 3, lots * return_per_lot * 300 / 100))
		if preview.cost > ceiling or preview.cost + allowance + ai.reserve() > city.funds():
			return {}
		for p in cells:
			if copy.terrain_id(p.x, p.y) != 0 or copy.is_water(p.x, p.y):
				return {}
		var changed := CoopWorld.changed_tiles(city.document, copy.document)
		for index in changed:
			if not ai.safe_to_grade(index):
				return {}
		selected.append_array(changed)
		for p: Vector2i in brush:
			selected.append(ai.tile(p))
		if s.ramp and not passable(copy, s):
			return {}
		order = {"path": path.map(func(q: Vector2i) -> Array: return [q.x, q.y]), "limit": preview.cost}
		allowance += preview.cost
	elif s.ramp and not passable(CityState.copy_for_edit(city), s):
		return {}
	if ai.owner != 0:
		if not ai.acquire(s.junction, Vector2i.ONE, allowance, false, selected):
			return {}
		if not ai.purchase.is_empty():
			return ai.purchase
	if order.is_empty():
		return {"ready": true}
	var command: Dictionary = ai.build(G.BULLDOZER, CityToolIds.Bulldozer.LEVEL, reference)
	if command.get("kind") == "build":
		command.merge(order, true)
	return command


func railhead(s: Strip) -> bool:
	var p := s.junction + 3 * s.side
	return s.ramp == 0 and ai.tile(p) >= 0 and is_track(p)


func is_track(p: Vector2i) -> bool:
	var id := city.building_id(p.x, p.y)
	return id >= B.RAIL_FIRST and id <= B.RAIL_LAST


func extend_line(s: Strip, track: bool) -> Dictionary:
	var points := s.runs(track)
	for i in 3:
		var start := points[i]
		var finish := points[i + 1]
		# The native drag takes the Y step first on a tie. Reverse the
		# diagonal for a north/south street so it stays on the saved lots.
		if i == 1 and s.forward.y:
			start = points[2]
			finish = points[1]
		var p := start
		var missing := false
		while true:
			if not (is_track(p) if track else ai.road_at(p)):
				missing = true
				break
			if p == finish:
				break
			var d := finish - p
			p += Vector2i(signi(d.x), 0) if absi(d.x) > absi(d.y) else Vector2i(0, signi(d.y))
		if missing:
			var group := G.RAIL if track else G.ROADS
			var copy := CityState.copy_for_edit(city)
			var preview := NetworkCommand.apply(copy, group, 0, start, finish, -1, 0)
			if preview.bridge_selection_required:
				return ai.build(group, 0, p)
			if not preview.ok or preview.stopped_early or preview.bridge_built or preview.dry_points.is_empty() or preview.dry_points.back() != finish:
				return {"blocked": true}
			for q in preview.dry_points:
				if ai.owner != 0 and ai.world.owners[ai.tile(q)] != ai.owner:
					return {"blocked": true}
			# The host checks the entire drag rectangle in Shared.
			# Build the bend tile by tile if its corners aren't ours.
			if ai.owner != 0 and i == 1:
				for x in range(mini(start.x, finish.x), maxi(start.x, finish.x) + 1):
					for y in range(mini(start.y, finish.y), maxi(start.y, finish.y) + 1):
						if ai.world.owners[city.index_of(x, y)] != ai.owner:
							return ai.build(group, 0, p)
			return ai.build(group, 0, start, finish)
	return {}


# Underfunding can remove individual road tiles, including the
# crossing feeding a station. Only replace the missing links.
func repair() -> Dictionary:
	for row: Array in routes:
		if not row[DONE]:
			continue
		var s := Strip.new(row, city.map_size)
		var feed := s.junction + s.side
		var id := city.building_id(feed.x, feed.y)
		if id in [B.ROAD_STRAIGHT_1, B.ROAD_STRAIGHT_2] and not city.is_powered(feed.x, feed.y):
			return ai.build(G.POWER, 0, feed)
		for p in street_tiles(s):
			if not ai.road_at(p) and ai.clear_site(p, 1, 1, true):
				return ai.build(G.ROADS, 0, p)
		if s.train:
			var order := extend_line(s, true)
			if not order.is_empty() and not order.has("blocked"):
				return order
	return {}


func street_tiles(s: Strip) -> Array[Vector2i]:
	var tiles: Array[Vector2i] = [s.junction]
	for i in s.ramp:
		tiles.append(s.junction + (i + 1) * s.forward)
	for x in range(1, s.length + 1):
		tiles.append(s.lot(x, 0))
		if x >= 3 and x < 3 + s.bend:
			tiles.append(s.lot(x, -1))
	return tiles


func construct() -> Dictionary:
	var row: Array = routes.back()
	var s := Strip.new(row, city.map_size)
	var feed := s.junction + s.side
	if ai.road_at(feed):
		if not ai.wire(city.building_id(feed.x, feed.y)):
			return ai.build(G.POWER, 0, feed)
		if not city.is_piped(feed.x, feed.y):
			return ai.build(G.WATER, 0, feed)
	if s.ramp:
		var end := s.a + s.side
		if not ai.wire(city.building_id(end.x, end.y)):
			return ai.build(G.POWER, 0, feed + s.forward, end)
		if not city.is_piped(end.x, end.y):
			return ai.build(G.WATER, 0, feed + s.forward, end)
	var order := extend_line(s, false)
	if order.has("blocked"):
		row[DONE] = 1
		return {}
	if not order.is_empty():
		return order
	if s.train:
		order = extend_line(s, true)
		if order.has("blocked"):
			row[DONE] = 1
			return {}
		if not order.is_empty():
			return order
		var extension := railhead(s)
		for x: int in ([s.length - 1] if extension else [1, s.length - 1]):
			var corner := s.lot(x, 1).min(s.lot(x + 1, 2))
			if ai.clear_site(corner, 2, 2):
				return ai.build(G.RAIL, R.RAIL_DEPOT, corner)
	var x := 1
	while x <= s.length:
		var p := s.lot(x, 1)
		if not ai.clear_site(p, 1, 1):
			x += 1
			continue
		if s.bank and x > s.length - 3:
			return ai.build(G.WATER, CityToolIds.Water.PUMP, p)
		var last := x
		while last < s.length and (not s.bank or last < s.length - 3) and s.lot(last + 1, 1) == s.lot(last, 1) + s.forward and ai.clear_site(s.lot(last + 1, 1), 1, 1):
			last += 1
		var end := s.lot(last, 2)
		return ai.build(int(row[ZONE]), int(ai.level > 1 or ai.developed >= 650 and plan.has("terrace")), p.min(end), p.max(end))
	if s.bank:
		for i in range(s.length - 3, s.length):
			var pond := s.lot(i + 1, 2)
			if ai.clear_site(pond, 1, 1) and ai.pond_allowed(pond):
				return ai.build(G.LANDSCAPE, CityToolIds.Landscape.WATER, pond)
	row[DONE] = 1
	plan.route_due = ai.day + 600 - ai.level * 70
	return {}
