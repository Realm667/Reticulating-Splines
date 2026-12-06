class_name CityAchievementMap
extends RefCounted
## Read-only measurements of a city area. Coordinates use the active map rotation.

@warning_ignore_start("integer_division")

const T = preload("res://src/tools/shared/building_tile_ids.gd")
const DIR := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const REWARDS := [T.MAYOR_HOUSE, T.CITY_HALL, T.STATUE, T.LLAMA_DOME,
	T.PLYMOUTH_ARCOLOGY, T.FOREST_ARCOLOGY, T.DARCO_ARCOLOGY, T.LAUNCH_ARCOLOGY]

var city: CityState
var edge: int
var zoning := PackedByteArray()
var homes := PackedInt32Array()
var parks := PackedInt32Array()
var trees := PackedInt32Array()
var counts := PackedInt32Array()
var developed := 0
var dry := 0
var zone_counts := PackedInt32Array([0, 0, 0])
var heights := {}
var wet_heights := {}
var covered := 0
var town_hall := -1


func _init(value: CityState, details := true) -> void:
	city = value
	edge = city.map_size
	var fire := city.document.find_chunk("XFIR")
	var coverage := fire.decoded_payload if fire != null else PackedByteArray()
	var coverage_edge := CityDataGrid.edge(coverage, edge)
	var layout := PackedInt32Array([T.DEVELOPED_FIRST, T.WAREHOUSE_3X3, T.SMALL_PARK, T.BIG_PARK,
		T.TREES_1, T.TREES_7, T.CITY_HALL, Sc2TileFlags.WATER, Sc2TileFlags.WATERED,
		Sc2ZoneLayout.TYPE_MASK, Sc2AltitudeLayout.LAND_MASK])
	var snapshot := NativeCityArrays.achievement_stats(city.buildings, city.tile_flags, city.zones,
		city.altitude_words, coverage, edge, coverage_edge, layout, details)
	if not snapshot.is_empty():
		zoning = snapshot.zoning
		counts = snapshot.counts
		zone_counts = snapshot.zone_counts
		homes = snapshot.homes
		parks = snapshot.parks
		trees = snapshot.trees
		dry = snapshot.dry
		developed = snapshot.developed
		covered = snapshot.covered
		town_hall = snapshot.town_hall
		heights = snapshot.heights
		wet_heights = snapshot.wet_heights
		return
	counts.resize(256)
	zoning.resize(city.buildings.size())
	var coverage_scale := edge / maxi(1, coverage_edge)
	var buildings := city.buildings
	var tile_flags := city.tile_flags
	var zones := city.zones
	var altitudes := city.altitude_words
	for i in buildings.size():
		var id := int(buildings[i])
		counts[id] += 1
		var flags := int(tile_flags[i])
		if not flags & Sc2TileFlags.WATER:
			dry += 1
		if id == T.SMALL_PARK or id == T.BIG_PARK:
			parks.append(i)
		elif id >= T.TREES_1 and id <= T.TREES_7:
			trees.append(i)
		if id == T.CITY_HALL and town_hall < 0:
			town_hall = i
		if not built(id):
			continue
		developed += 1
		var zone := usage(id, zones[i])
		zoning[i] = zone
		if zone > 0:
			zone_counts[zone - 1] += 1
		if not details:
			continue
		var height := int(altitudes[i]) & Sc2AltitudeLayout.LAND_MASK
		if zone == 1:
			homes.append(i)
			heights[height] = int(heights.get(height, 0)) + 1
		if flags & Sc2TileFlags.WATERED:
			wet_heights[height] = int(wet_heights.get(height, 0)) + 1
		if coverage_edge > 0:
			var cell := (i / edge / coverage_scale) * coverage_edge + (i % edge) / coverage_scale
			covered += int(coverage[cell] >= 128)


static func built(id: int) -> bool:
	return id >= T.DEVELOPED_FIRST and id != T.SMALL_PARK and id != T.BIG_PARK


static func usage(id: int, zone_byte: int) -> int:
	if id < T.DEVELOPED_FIRST or id > T.WAREHOUSE_3X3:
		return 0
	var zone := zone_byte & Sc2ZoneLayout.TYPE_MASK
	return (zone + 1) / 2 if zone >= 1 and zone <= 6 else 0


func metrics(earned: Dictionary = {}) -> Dictionary:
	var pop := city.population()
	var skyline := 0
	for id in range(T.RESIDENTIAL_3X3_FIRST, T.COMMERCIAL_3X3_LAST + 1):
		skyline += int(counts[id] > 0)
	var roads := CityAchievementTransport.new(self)
	var geography := CityAchievementGeography.new(self)
	var nearby := neighborhood(town_hall, 12)
	return {"population": pop, "dry": dry, "built": developed, "parks": parks.size(), "skyline": skyline,
		"center_homes": nearby.x, "center_shops": nearby.y, "home_heights": levels(heights, 10),
		"wet_heights": levels(wet_heights, 100), "island_homes": 0 if earned.has("island") else geography.island_homes(),
		"promenade": not earned.has("promenade") and geography.promenade(),
		"bus_homes": 0 if earned.has("bus_city") else nearby_homes(sites([T.BUS_DEPOT]), 6),
		"homes": homes.size(), "loop_stations": 0 if earned.has("metro_loop") else roads.subway_loop(),
		"transfer": not earned.has("transfer") and roads.transfer(),
		"bridges": not earned.has("bridges") and geography.bridges(),
		"highway": 0 if earned.has("highway") else roads.highway_links(),
		"quay": 0 if earned.has("quay") else geography.quay(),
		"airport": not earned.has("airport") and roads.airport(),
		"tunnel": 0 if earned.has("tunnel") else roads.tunnel(), "detour": not earned.has("detour") and roads.detour(),
		"green_link": 0 if earned.has("green_link") else geography.green_link(),
		"park_homes": 0 if earned.has("park_access") else nearby_homes(parks, 6),
		"hospitals": 0 if earned.has("hospitals") else supplied_hospitals(),
		"health_funding": BudgetPhase.funding_values(city)[Sc2BudgetLayout.HEALTH],
		"fire_cover": covered, "landmarks": _landmark_count()}


func point(index: int) -> Vector2i:
	return Vector2i(index / edge, index % edge)


func neighbor(index: int, direction: int) -> int:
	var p: Vector2i = point(index) + DIR[direction]
	return city.index_of(p.x, p.y)


func canonical(index: int) -> int:
	var p := point(index)
	for turn in city.compass_rotation():
		p = CityRotationCommand.rotate_point(p, edge, false)
	return p.x * edge + p.y


func index_at_identity(identity: int) -> int:
	var p := point(identity)
	for turn in city.compass_rotation():
		p = CityRotationCommand.rotate_point(p, edge, true)
	return p.x * edge + p.y


func sites(ids: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for id: int in ids:
		if counts[id] == 0:
			continue
		for index in city.building_indices(PackedInt32Array([id])):
			var bounds := footprint(index, id)
			if bounds.has_area() and bounds.position == point(index):
				out.append(index)
	return out


func footprint(index: int, id: int) -> Rect2i:
	return NativeCityTools.find_building_site(city.buildings, city.zones, point(index), id,
		NativeCityTools.building_area(id), city.compass_rotation(), edge)


func neighborhood(index: int, limit: int) -> Vector2i:
	var result := Vector2i.ZERO
	if index < 0:
		return result
	var center := point(index)
	for x in range(maxi(0, center.x - limit), mini(edge, center.x + limit + 1)):
		var vertical := limit - absi(x - center.x)
		for y in range(maxi(0, center.y - vertical), mini(edge, center.y + vertical + 1)):
			match zoning[x * edge + y]:
				1: result.x += 1
				2: result.y += 1
	return result


func nearby_homes(origins: PackedInt32Array, distance: int) -> int:
	if homes.is_empty() or origins.is_empty():
		return 0
	var mask := PackedByteArray()
	mask.resize(zoning.size())
	var queue := origins.duplicate()
	for i in origins:
		mask[i] = 1
	var head := 0
	while head < queue.size():
		var i := int(queue[head])
		head += 1
		if mask[i] > distance:
			continue
		for direction in 4:
			var n := neighbor(i, direction)
			if n >= 0 and mask[n] == 0:
				mask[n] = mask[i] + 1
				queue.append(n)
	var covered_homes := 0
	for i in homes:
		covered_homes += int(mask[i] > 0)
	return covered_homes


func supplied_hospitals() -> int:
	var result := 0
	for index in sites([T.HOSPITAL]):
		var area := footprint(index, T.HOSPITAL)
		var power := false
		var water := false
		for x in range(area.position.x, area.end.x):
			for y in range(area.position.y, area.end.y):
				power = power or city.is_powered(x, y)
				water = water or city.is_watered(x, y)
		result += int(power and water)
	return result


func _landmark_count() -> int:
	var records := ExpandedRules.render_records(city)
	var out := records.size() / 4
	var expanded_statuary := 0
	for offset in range(0, records.size(), 4):
		expanded_statuary += records[offset + 3] * records[offset + 3]
	for id: int in REWARDS:
		out += int(counts[id] > (expanded_statuary if id == T.STATUE else 0))
	return out


static func levels(values: Dictionary, minimum: int) -> int:
	var result := 0
	for value: int in values.values():
		result += int(value >= minimum)
	return result
