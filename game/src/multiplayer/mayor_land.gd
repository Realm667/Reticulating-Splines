extends RefCounted
## Reclaim idle lots and price terrain work in the same units as the city
## budget. A proposal is always checked again against the current map.
@warning_ignore_start("integer_division")
const G = CityToolIds.Group
const D = CityToolIds.Bulldozer
const L = CityToolIds.Landscape
const B = preload("res://src/tools/shared/building_tile_ids.gd")

var city: CityState
var plan: Dictionary
var ai: RefCounted


func _init(planner: RefCounted) -> void:
	ai = planner
	plan = ai.plan
	city = ai.city


# On a single-step slope the cheap directional brush may accomplish the
# same job as levelling. Count the spill area as well as the brush area.
func earthworks(start: Vector2i, path: Array[Vector2i], area: Rect2i, shore := false) -> Dictionary:
	var height := city.land_altitude(start.x, start.y)
	var low := 0
	var high := 0
	for p in path:
		var step := city.land_altitude(p.x, p.y) - height
		high = maxi(step, high)
		low = mini(step, low)
	var methods := [D.LEVEL]
	if high - low == 1:
		methods.push_front(D.RAISE if low else D.LOWER)
	var best := {}
	var expense := 2147483647
	for method: int in methods:
		if not ToolAvailability.is_available(city, G.BULLDOZER, method):
			continue
		var copy := CityState.copy_for_edit(city)
		var anchor := start if method == D.LEVEL else path[0]
		var preview := TerrainCommand.apply_path(copy, G.BULLDOZER, method, anchor, path)
		if not preview.ok or preview.skipped_conflicts or preview.skipped_insufficient or preview.cost <= 0:
			continue
		var usable := true
		for x in range(area.position.x, area.end.x):
			for y in range(area.position.y, area.end.y):
				if copy.terrain_id(x, y) or copy.is_water(x, y):
					usable = false
		if not usable:
			continue
		var changed := CoopWorld.changed_tiles(city.document, copy.document)
		var pay := preview.cost
		for i in changed:
			if ai.owner and not ai.available(i):
				usable = false
				break
			if not ai.safe_to_grade(i) and (not shore or not safe_water(i)):
				usable = false
				break
			if ai.owner and ai.world.owners[i] != ai.owner:
				pay += ai.world.land_price
		if usable and pay < expense:
			expense = pay
			best = {"method": method, "start": anchor, "cost": preview.cost, "changed": changed}
	return best


func safe_water(i: int) -> bool:
	var p: Vector2i = ai.point(i)
	if not city.is_water(p.x, p.y) or not city.tile_flags[i] & Sc2TileFlags.SALT_WATER:
		return false
	if city.buildings[i] or city.zones[i] & 15 or city.underground[i]:
		return false
	for x in range(maxi(0, p.x - 2), mini(city.map_size, p.x + 3)):
		for y in range(maxi(0, p.y - 2), mini(city.map_size, p.y + 3)):
			if city.building_id(x, y) in [B.CRANE, B.PIER, B.WATER_PUMP, B.DESALINIZATION, B.MARINA]:
				return false
	return true


# Leave a buffer to existing buildings when shore grading at a
# street end would conflict with the road itself. Retain the cost
# and neighbour checks used by ordinary district construction.
func extend_shore() -> Dictionary:
	if ai.day < int(plan.get("fill_due", 0)) or ai.day < int(plan.get("land_due", 0)):
		return {}
	if not plan.has("full") or ai.surplus < 1200 or ai.own.engine.power_usage_percent > 75:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("land_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + 512)
	var turn := posmod(int(plan.get("inlet", 0)), 12)
	var width := 7 + 2 * (turn / 6)
	var gap := 2 + (turn / 3) % 2
	var offset := int([0, width / 2, width - 1][turn % 3])
	var checked := 0
	for i in range(cursor, end):
		if city.buildings[i] < B.FIRST_ROAD or city.buildings[i] > B.LAST_ROAD or (ai.owner and ai.world.owners[i] != ai.owner):
			continue
		var p: Vector2i = ai.point(i)
		for dir: Vector2i in RegionRules.DIRECTIONS:
			if not ai.clear_site(p + dir, 1, 1) or (gap == 3 and not ai.clear_site(p + 2 * dir, 1, 1)):
				continue
			var axis := Vector2i(dir.y, dir.x)
			var start := p + gap * dir - offset * axis
			var stop := start + dir * 6 + axis * (width - 1)
			if ai.tile(stop) < 0 or not city.is_water(stop.x, stop.y):
				continue
			var r := Rect2i(start.min(stop), (start - stop).abs() + Vector2i.ONE)
			if not ai.clear_site(r.position, r.size.x, r.size.y, true, true):
				continue
			var action: Dictionary = ai.grade(r.position, r.size.y, p, r.size.x, true)
			if not action.is_empty():
				plan.land_walk = i if action.kind == "land_buy" else (i + 1) % total
				plan.fill_due = ai.day + (1 if action.kind == "land_buy" else 600)
				return action
			checked += 1
			break
		if checked >= 2:
			end = i + 1
			break
	plan.land_walk = end % total
	plan.land_due = ai.day + 5
	if end == total:
		plan.inlet = (turn + 1) % 12
	return {}


# A street down the middle of a short embankment leaves two rows of
# lots on either side. Both sides must have their own utility source.
func fed(gate: Vector2i, dir: Vector2i) -> bool:
	var side := Vector2i(dir.y, dir.x)
	for p: Vector2i in [gate - dir + side, gate - dir - side]:
		var i: int = ai.tile(p)
		if i < 0 or ai.owner and ai.world.owners[i] != ai.owner:
			return false
		if not city.is_powered(p.x, p.y) or not city.tile_flags[i] & Sc2TileFlags.WATERED:
			return false
	return true


func shore_spur() -> Dictionary:
	if ai.day < int(plan.get("spur_due", 0)) or ai.day < int(plan.get("fill_due", 0)):
		return {}
	if not plan.has("full") or ai.surplus < 1200 or ai.own.engine.power_usage_percent > 75:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("spur_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + 512)
	var length := 8 if plan.get("long_spur", 0) else 6
	var checked := 0
	for i in range(cursor, end):
		if city.buildings[i] < B.FIRST_ROAD or city.buildings[i] > B.LAST_ROAD or ai.owner and ai.world.owners[i] != ai.owner:
			continue
		var p: Vector2i = ai.point(i)
		for dir: Vector2i in RegionRules.DIRECTIONS:
			var junction := p + dir
			if ai.tile(junction) < 0:
				continue
			var direct: bool = ai.clear_site(junction, 1, 1, true, true)
			var gate := junction if direct else junction + dir
			var tip := gate + dir * (length - 1)
			if ai.tile(tip) < 0 or not city.is_water(tip.x, tip.y) or not fed(gate, dir):
				continue
			if not direct and not can_open(junction):
				continue
			var side := Vector2i(dir.y, dir.x) * 2
			var area := Rect2i(gate.min(tip) - side, (tip - gate).abs() + Vector2i.ONE + side * 2)
			if not ai.clear_site(area.position, area.size.x, area.size.y, true, true):
				continue
			var order: Dictionary = ai.grade(area.position, area.size.y, p, area.size.x, true, 0, length * 4 - int(not direct))
			if not order.is_empty():
				plan.spur_walk = i
				if order.kind == "build":
					plan.spur = ai.tile(gate)
					plan.tip = ai.tile(tip)
					plan.fill_due = ai.day + 600
				return order
			checked += 1
			break
		if checked >= 2:
			end = i + 1
			break
	plan.spur_walk = end % total
	plan.spur_due = ai.day + (300 if end == total else 6)
	if end == total:
		plan.long_spur = int(length == 6)
	return {}


func can_open(p: Vector2i) -> bool:
	var i: int = ai.tile(p)
	if i < 0 or ai.owner and ai.world.owners[i] != ai.owner:
		return false
	if city.terrain[i] or city.zones[i] & 15 not in [1, 2, 3, 4, 5, 6]:
		return false
	var id := city.buildings[i]
	return (id < B.SMALL_PARK and id != B.RADIOACTIVE_WASTE) or (id >= B.DEVELOPED_FIRST and id <= B.DEVELOPED_1X1_LAST)


func finish_spur() -> Dictionary:
	var gate: Vector2i = ai.point(int(plan.spur))
	var tip: Vector2i = ai.point(int(plan.tip))
	plan.erase("spur")
	plan.erase("tip")
	var dir := (tip - gate).sign()
	var entry := gate - dir
	var side := Vector2i(dir.y, dir.x)
	var first := gate + dir if ai.road_at(gate) else gate
	var area := Rect2i(first.min(tip) - 2 * side, (tip - first).abs() + Vector2i.ONE + side * 4)
	if not fed(gate, dir) or not ai.clear_site(area.position, area.size.x, area.size.y):
		return {}
	if not ai.road_at(entry):
		if not ai.road_at(entry - dir) or not can_open(entry):
			return {}
		var action: Dictionary = ai.Districts.new(ai).passage(entry, gate, area, ai.tile(gate + side))
		if not action.is_empty():
			plan.spur = ai.tile(gate)
			plan.tip = ai.tile(tip)
		return action
	var join := gate if ai.road_at(gate) else entry
	if ai.owner and ai.world.owners[ai.tile(join)] != ai.owner:
		return {}
	var trial := NetworkCommand.apply(CityState.copy_for_edit(city), G.ROADS, 0, tip, join, -1, 0)
	if not trial.ok or trial.bridge_built or trial.stopped_early:
		return {}
	plan.gap_due = ai.day
	return ai.build(G.ROADS, 0, tip, join)


# Small unzoned pockets enclosed by existing buildings are poor
# construction sites. Keep service paths and longer expansion strips
# available. A tree can be cleared again when the block is redeveloped.
func pocket(p: Vector2i) -> bool:
	var civic := false
	var built := 0
	var residential := 0
	for x in range(p.x - 1, p.x + 2):
		for y in range(p.y - 1, p.y + 2):
			var i := city.index_of(x, y)
			if i < 0:
				return false
			var id := city.buildings[i]
			if id >= B.POWER_LINE_FIRST and id <= B.POWER_LINE_CROSSROADS:
				return false
			civic = civic or ai.Urban.public_space(id)
			built += int(id >= B.SMALL_PARK or city.zones[i] & 15)
			residential += int(city.zones[i] & 15 in [1, 2])
	return built >= 4 and civic or built >= 6 and residential >= 2


# Extend an existing stand along a built frontage, shore or slope.
# A site must have a reason to be green beyond being next to a tree.
# That keeps the strip from spreading into undeveloped countryside.
func green_strip(p: Vector2i) -> bool:
	var edge := false
	var trees := 0
	var frontage := 0
	var civic := false
	var homes := 0
	for x in range(p.x - 1, p.x + 2):
		for y in range(p.y - 1, p.y + 2):
			var i := city.index_of(x, y)
			if i < 0:
				return false
			var id := city.buildings[i]
			if id >= B.POWER_LINE_FIRST and id <= B.POWER_LINE_CROSSROADS:
				return false
			if id >= B.TREES_1 and id <= B.TREES_7:
				if x == p.x or y == p.y:
					trees += 1
			elif city.tile_flags[i] & Sc2TileFlags.WATER:
				edge = true
			elif id >= B.SMALL_PARK:
				frontage += 1
				civic = civic or ai.Urban.public_space(id)
				if city.zones[i] & 15 in [1, 2]:
					homes += 1
	if not trees and not civic:
		return false
	return frontage >= 2 and (civic or homes >= 2 or edge or city.terrain[ai.tile(p)] != 0)


func landscape() -> Dictionary:
	if ai.day < int(plan.get("tree_due", 0)) or ai.developed < 350 or ai.surplus < 500 or city.funds() < ai.reserve() + 3500:
		return {}
	if ai.own.engine.power_usage_percent >= 92 or ai.watered * 10 < ai.developed * 9 or plan.has("site_scan") or plan.has("outpost"):
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("tree_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + 512)
	var extend: bool = ai.surplus >= 5000 and city.funds() >= ai.reserve() + ai.Sites.expansion_fund() and ai.powered >= ai.developed and ai.watered >= ai.developed
	plan.tree_due = ai.day + (300 if end == total else 10)
	plan.tree_walk = end % total
	for k in range(cursor, end):
		var i := posmod(int(plan.origin) + k, total)
		if city.buildings[i] or city.zones[i] & 15 or city.underground[i] or city.tile_flags[i] & Sc2TileFlags.WATER:
			continue
		if ai.owner and ai.world.owners[i] != ai.owner:
			continue
		var p: Vector2i = ai.point(i)
		if p.x < 2 or p.y < 2 or p.x + 2 >= city.map_size or p.y + 2 >= city.map_size:
			continue
		if not (city.buildings[i - 1] or city.buildings[i + 1] or city.buildings[i - city.map_size] or city.buildings[i + city.map_size]):
			continue
		if not pocket(p) and (not extend or not green_strip(p)):
			continue
		var order := plant(p, false)
		if not order.is_empty():
			plan.tree_walk = (k + 1) % total
			plan.tree_due = ai.day + 150
			return order
	return {}


func review() -> Dictionary:
	if city.population() >= 60000 and city.population() < 120000 and city.funds() >= ai.reserve() + 45000:
		var action := shore_spur()
		if not action.is_empty():
			return action
		if city.funds() >= ai.reserve() + ai.Sites.expansion_fund():
			return extend_shore()
	var canopy := landscape()
	if not canopy.is_empty():
		return canopy
	if ai.day < int(plan.get("land_due", 0)) or city.population() < 150000 or ai.surplus < 1200 or city.funds() < ai.reserve() + 4000:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("land_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + 1024)
	plan.land_walk = end % total
	plan.land_due = ai.day + (900 if end == total else 15)
	var trees := int(plan.get("groves", 0))
	var checks := 0
	var layers: RefCounted = ai.Renewal.new(ai)
	for i in range(cursor, end):
		if ai.owner and ai.world.owners[i] != ai.owner:
			continue
		if city.buildings[i] in [B.RAIL_STATION, B.SUBWAY_STATION] and not plan.has("marker"):
			var label := station(ai.point(i))
			if not label.is_empty():
				return label
		if city.buildings[i] > B.RUBBLE_4 or city.underground[i] or city.tile_flags[i] & Sc2TileFlags.WATER:
			continue
		var p: Vector2i = ai.point(i)
		if city.zones[i] & 15:
			if city.zones[i] & 15 <= 6 and ai.day >= int(plan.get("reclaim_due", 0)) and not city.tile_flags[i] & Sc2TileFlags.POWERED:
				var clear := release(p)
				if not clear.is_empty():
					plan.reclaim_due = ai.day + 600
					return clear
			continue
		if trees >= mini(20, ai.zones.x / 100) or not city.terrain[i] or not ai.clear_site(p, 1, 1, true):
			continue
		if maxi(layers.local_value("XPLT", p), layers.local_value("XPOP", p)) < 20:
			continue
		var green := plant(p, trees % 3 == 0)
		if not green.is_empty():
			plan.land_due = ai.day + 300
			return green
		checks += 1
		if checks >= 4:
			break
	return {}


func station(p: Vector2i) -> Dictionary:
	var id := city.building_id(p.x, p.y)
	if id not in [B.RAIL_STATION, B.SUBWAY_STATION] or not city.is_powered(p.x, p.y):
		return {}
	if not CitySignTable.uses_table(city) or not CitySignTable.text_at(city, p).is_empty():
		return {}
	# One route marker per city, on a supplied station only.
	var label := "U1" if id == B.SUBWAY_STATION else "S1"
	if not SignCommand.set_sign(CityState.copy_for_edit(city), p, label).ok:
		return {}
	return {"kind": "sign", "start": [p.x, p.y], "finish": [p.x, p.y], "text": label}


func release(p: Vector2i) -> Dictionary:
	var i: int = ai.tile(p)
	if i < 0 or ai.owner and ai.world.owners[i] != ai.owner or city.zones[i] & 15 not in [1, 2, 3, 4, 5, 6]:
		return {}
	if city.buildings[i] > B.RUBBLE_4 or city.underground[i] or city.tile_flags[i] & Sc2TileFlags.POWERED:
		return {}
	if ai.Access.new(ai).accessible(p, 1):
		return {}
	# A stranded, empty zone beyond road reach can block a future
	# 3x3 utility site. Do not disturb developed or connected property.
	var q := p - Vector2i.ONE
	if q.x < 1 or q.y < 1 or p.x + 2 >= city.map_size or p.y + 2 >= city.map_size:
		return {}
	for x in range(q.x, p.x + 2):
		for y in range(q.y, p.y + 2):
			if Vector2i(x, y) != p and not ai.clear_site(Vector2i(x, y), 1, 1, true):
				return {}
	var preview := ZoneCommand.preview_rectangle(city, G.BULLDOZER, D.DEZONE, p, p, false)
	if not preview.ok or not preview.affordable or preview.changed_tiles != 1:
		return {}
	return ai.build(G.BULLDOZER, D.DEZONE, p)


func plant(p: Vector2i, forest: bool) -> Dictionary:
	var width := 7 if forest else 1
	if not ai.clear_site(p, width, width, true):
		return {}
	# The forest click can select any 8 to 20 tiles of the 7x7 brush.
	# Reserve the maximum without consulting future random numbers.
	var tool := L.FOREST if forest else L.TREES
	var ceiling := ToolCatalog.tool(G.LANDSCAPE, tool).cost * (20 if forest else 1)
	if city.funds() < ai.reserve() + ceiling:
		return {}
	for x in range(p.x, p.x + width):
		for y in range(p.y, p.y + width):
			var i := city.index_of(x, y)
			if city.underground[i] or ai.owner and ai.world.owners[i] != ai.owner:
				return {}
	var points: Array[Vector2i] = [p]
	var check := LandscapeCommand.apply_path(CityState.copy_for_edit(city), G.LANDSCAPE, tool, points, SimRandom.new(1))
	if not check.ok or check.cost <= 0:
		return {}
	var order: Dictionary = ai.build(G.LANDSCAPE, tool, p)
	if order.get("kind") == "build":
		order.limit = ceiling
	return order
