extends RefCounted
## Site-dependent investments. Compare reliable grid capacity in
## consumer tiles, not the nameplate rating in the plant chooser.
@warning_ignore_start("integer_division")
const G = CityToolIds.Group
const P = CityToolIds.Power
const W = CityToolIds.Water
const T = preload("res://src/tools/shared/terrain_tile_ids.gd")
const B = preload("res://src/tools/shared/building_tile_ids.gd")

var city: CityState
var plan: Dictionary
var ai: RefCounted


func _init(planner: RefCounted) -> void:
	ai = planner
	plan = ai.plan
	city = ai.city


static func dependable(tool: int, height := 0) -> int:
	match tool:
		P.HYDRO: return 40
		P.WIND: return height / 2
		P.COAL: return 704
		P.GAS: return 176
		P.OIL: return 768
		P.NUCLEAR: return 1776
		P.SOLAR: return 80
		P.MICROWAVE: return 5680
		P.FUSION: return 8880
	return 0


func alternatives() -> Dictionary:
	if ai.day < int(plan.get("source_due", 0)) or city.funds() < ai.reserve() + 1200:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("source_walk", 0)), 0, total - 1)
	var stop := mini(total, cursor + 1024)
	plan.source_walk = stop % total
	plan.source_due = ai.day + (300 if stop == total else 4)
	var height := 0
	var ridge := Vector2i(-1, -1)
	var sites: RefCounted = ai.Sites.new(ai)
	var wind := ToolAvailability.is_available(city, G.POWER, P.WIND)
	for i in range(cursor, stop):
		if city.buildings[i] or city.zones[i] & 15 or ai.owner and not ai.available(i):
			continue
		var point: Vector2i = ai.point(i)
		if city.terrain[i] in [T.FORBIDDEN_COAST, T.WATERFALL] and sites.live_edge(point, 1):
			var order := hydro(point)
			if not order.is_empty():
				return order
		if wind and not city.terrain[i] and city.land_altitude(point.x, point.y) >= maxi(14, height + 1):
			if sites.live_edge(point, 1) and ai.clear_site(point, 1, 1):
				height = city.land_altitude(point.x, point.y)
				ridge = point
	if ridge.x < 0:
		return {}
	if dependable(P.WIND, height) >= 7 and BuildingSites.preview_valid(city, G.POWER, P.WIND, ridge):
		return ai.build(G.POWER, P.WIND, ridge)
	return {}


func hydro(p: Vector2i) -> Dictionary:
	var trial := HydroCommand.apply(CityState.copy_for_edit(city), G.POWER, P.HYDRO, p, SimRandom.new(1))
	if not trial.ok or trial.cost + ai.reserve() > city.funds():
		return {}
	if ai.owner:
		if not ai.acquire(p, Vector2i.ONE, trial.cost, true):
			return {}
		if not ai.purchase.is_empty():
			return ai.purchase
	return ai.build(G.POWER, P.HYDRO, p)


func sea_site(p: Vector2i, marina: bool, uneven := false) -> int:
	if p.x < 1 or p.y < 1 or p.x + 3 >= city.map_size or p.y + 3 >= city.map_size:
		return -1
	var water := 0
	var salt := 0
	for x in range(p.x - 1, p.x + 4):
		for y in range(p.y - 1, p.y + 4):
			var j := city.index_of(x, y)
			var flags := city.tile_flags[j]
			if flags & 5 == 5:
				salt += (3 - absi(p.x + 1 - x)) * (3 - absi(p.y + 1 - y))
			if x < p.x or y < p.y or x >= p.x + 3 or y >= p.y + 3:
				continue
			if city.buildings[j] >= B.SMALL_PARK or city.zones[j] & 15 or city.underground[j] or ai.owner and not ai.available(j):
				return -1
			if flags & Sc2TileFlags.WATER:
				water += 1
			elif city.terrain[j] and not uneven:
				return -1
	if marina:
		return 8 - absi(4 - water) if water > 0 and water < 9 else -1
	return salt * 20 if not water and salt > 0 else -1


func coastal(marina: bool) -> Dictionary:
	var group := G.RECREATION if marina else G.WATER
	var tool: int = CityToolIds.Recreation.MARINA if marina else W.DESALINIZATION
	var due := "marina_due" if marina else "salt_due"
	var key := "marina_walk" if marina else "salt_walk"
	if ai.day < int(plan.get(due, 0)) or not ToolAvailability.is_available(city, group, tool):
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get(key, 0)), 0, total - 1)
	var end := mini(total, cursor + 1024)
	var best := -1
	var chosen := Vector2i(-1, -1)
	var sites: RefCounted = ai.Sites.new(ai)
	var slopes: Array[Vector2i] = []
	var remote: Array[Vector2i] = []
	var approach: RefCounted = ai.Access.new(ai)
	for i in range(cursor, end):
		if not city.tile_flags[i] & Sc2TileFlags.WATER:
			continue
		var point: Vector2i = ai.point(i)
		if not marina and not city.tile_flags[i] & Sc2TileFlags.SALT_WATER:
			continue
		for dir: Vector2i in RegionRules.DIRECTIONS:
			if city.is_water(point.x + dir.x, point.y + dir.y):
				continue
			for offset in [0, -1, 1]:
				var p: Vector2i = point - Vector2i.ONE + dir * (1 if marina else 2) + Vector2i(dir.y, dir.x) * offset
				var value := sea_site(p, marina, true)
				if value <= best:
					continue
				if not sites.live_edge(p, 3, true):
					if not marina and value >= 100 and remote.size() < 12 and p not in remote:
						remote.append(p)
					continue
				if marina and (not approach.accessible(p, 3) or ai.Urban.incompatible(city, Rect2i(p, Vector2i(3, 3)))):
					continue
				if BuildingSites.preview_valid(city, group, tool, p + Vector2i.ONE):
					best = value
					chosen = p
				elif slopes.size() < 3 and p not in slopes and (marina or value >= 100):
					slopes.append(p)
	plan[key] = end % total
	plan[due] = ai.day + (3000 if end == total else 5)
	if best < (1 if marina else 60):
		for p in slopes:
			var grade := terrace(p, marina, group, tool, sea_site(p, marina, true))
			if not grade.is_empty():
				plan[key] = cursor
				plan[due] = ai.day + 1
				return grade
		if not marina:
			var quotes := 0
			for p in remote:
				var tie := feed(p)
				if tie.is_empty():
					continue
				var next := {}
				if BuildingSites.preview_valid(city, group, tool, p + Vector2i.ONE):
					next = ai.build(tie.group, 0, tie.start, tie.edge)
				else:
					next = terrace(p, false, group, tool, sea_site(p, false, true))
				if not next.is_empty():
					plan[key] = cursor
					plan[due] = ai.day + 20
					return next
				quotes += 1
				if quotes >= 2:
					break
		return {}
	if ai.owner:
		if not ai.acquire(chosen, Vector2i(3, 3), 1000, true):
			return {}
		if not ai.purchase.is_empty():
			plan[key] = cursor
			plan[due] = ai.day + 1
			return ai.purchase
	var order: Dictionary = ai.build(group, tool, chosen + Vector2i.ONE)
	if order.get("kind") == "build":
		plan[due] = ai.day + 300
	return order


# At a coast a single high neighbour makes a level parcel unusable.
# Price minor cuts and fills on the existing bank. A change to the shape
# of a shore tile is acceptable, a change to the water body is not.
func terrace(p: Vector2i, marina: bool, group: int, tool: int, benefit: int) -> Dictionary:
	# Imported maps can have MISC sea level zero even at a high
	# coast. Derive the target from adjacent land samples.
	var height := 31
	for x in range(p.x, p.x + 3):
		for y in range(p.y, p.y + 3):
			if not city.is_water(x, y):
				height = mini(height, city.land_altitude(x, y))
	var path: Array[Vector2i] = []
	var down := false
	var up := false
	var anchor := Vector2i(-1, -1)
	for x in range(p.x - 1, p.x + 4):
		for y in range(p.y - 1, p.y + 4):
			if city.is_water(x, y):
				continue
			var h := city.land_altitude(x, y)
			if h == height:
				anchor = Vector2i(x, y)
				continue
			if not ai.safe_to_grade(city.index_of(x, y)):
				return {}
			down = down or h > height
			up = up or h < height
			for n in absi(h - height):
				path.append(Vector2i(x, y))
	if path.is_empty() or path.size() > 14 or anchor.x < 0:
		return {}
	var method := CityToolIds.Bulldozer.LEVEL
	if up != down:
		method = CityToolIds.Bulldozer.LOWER if down else CityToolIds.Bulldozer.RAISE
		anchor = path[0]
	var copy := CityState.copy_for_edit(city)
	var test := TerrainCommand.apply_path(copy, G.BULLDOZER, method, anchor, path)
	if not test.ok or test.skipped_conflicts or test.skipped_insufficient or test.cost <= 0:
		return {}
	if test.cost > (400 if marina else benefit * 4) or city.funds() < ai.reserve() + test.cost + 1500:
		return {}
	if not BuildingSites.preview_valid(copy, group, tool, p + Vector2i.ONE):
		return {}
	var changed := CoopWorld.changed_tiles(city.document, copy.document)
	for i in changed:
		if city.buildings[i] >= B.SMALL_PARK or city.zones[i] & 15 or city.underground[i]:
			return {}
		if city.tile_flags[i] & Sc2TileFlags.WATER and not copy.tile_flags[i] & Sc2TileFlags.WATER:
			return {}
	if ai.owner:
		if not ai.acquire(p, Vector2i(3, 3), 1000 + test.cost, true, changed):
			return {}
		if not ai.purchase.is_empty():
			return ai.purchase
	var order: Dictionary = ai.build(G.BULLDOZER, method, anchor)
	if order.get("kind") == "build":
		order.path = path.map(func(q: Vector2i) -> Array: return [q.x, q.y])
		order.limit = test.cost
	return order


# Pipes and wires may follow the same short spur, including a legal
# crossing under the nearest road. Quote both before buying the site.
func feed(p: Vector2i) -> Dictionary:
	for dir: Vector2i in RegionRules.DIRECTIONS:
		var along := Vector2i(absi(dir.y), absi(dir.x))
		for shift in [0, -1, 1]:
			var edge: Vector2i = p + Vector2i.ONE + dir * 2 + along * shift
			for length in range(1, 19):
				var point := edge + dir * length
				var j := city.index_of(point.x, point.y)
				if j < 0 or ai.owner and not ai.available(j):
					break
				if city.tile_flags[j] & 80 != 80:
					if city.buildings[j] >= B.DEVELOPED_FIRST or city.is_water(point.x, point.y):
						break
					continue
				var start := point - dir
				var copy := CityState.copy_for_edit(city)
				var wires := not city.is_powered(edge.x, edge.y)
				var pipes := not city.is_piped(edge.x, edge.y)
				if not wires and not pipes:
					break
				if wires:
					var power := NetworkCommand.apply(copy, G.POWER, P.WIRES, start, edge, -1, 0)
					if not power.ok or power.stopped_early or power.dry_points.is_empty() or power.dry_points.back() != edge:
						break
				if pipes:
					var water := NetworkCommand.apply(copy, G.WATER, W.PIPES, start, edge, -1, 0)
					if not water.ok or water.stopped_early or not copy.is_piped(edge.x, edge.y):
						break
				if city.funds() - copy.funds() > 350:
					break
				return {"start": start, "edge": edge, "group": G.POWER if wires else G.WATER}
	return {}
