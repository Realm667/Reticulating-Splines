class_name CityAchievementTransport
extends RefCounted
## Network topology for city achievements. Road and rail joins respect tile ports.

const T = preload("res://src/tools/shared/building_tile_ids.gd")
const U = preload("res://src/tools/shared/underground_tile_ids.gd")
const SUBWAY_PORTS := [0, 10, 5, 5, 10, 5, 10, 6, 12, 9, 3, 7, 14, 13, 11, 15]

var map: CityAchievementMap


func _init(value: CityAchievementMap) -> void:
	map = value


static func ports(map_value: CityAchievementMap, index: int, mode: String) -> int:
	var id := int(map_value.city.buildings[index])
	if mode == "subway":
		var under := int(map_value.city.underground[index])
		if under <= U.SUBWAY_LAST:
			return SUBWAY_PORTS[under]
		if under == U.PIPE_TB_SUBWAY_LR:
			return 10
		if under == U.PIPE_LR_SUBWAY_TB:
			return 5
		if under == U.SUBWAY_ENTRANCE:
			return 15
		return 0
	if mode == "rail":
		return AchievementRailNetwork._ports(map_value.city, map_value.point(index))
	if id == T.HIGHWAY_ROAD_CROSSING_1 or id == T.HIGHWAY_ROAD_CROSSING_2:
		var highway := 5 if id == T.HIGHWAY_ROAD_CROSSING_1 else 10
		return highway if mode == "highway" else 15 ^ highway
	if mode == "highway":
		if id >= T.HIGHWAY_STRAIGHT_1 and id <= T.HIGHWAY_POWER_CROSSING_2 \
				or id >= T.HIGHWAY_SLOPE_1 and id <= T.REINFORCED_HIGHWAY_BRIDGE:
			return CityLifePaths.ports(map_value.city, map_value.point(index))
		return 0
	if id == T.RAISING_BRIDGE_OPEN:
		var point := map_value.point(index)
		return 10 if map_value.city.is_flipped(point.x, point.y) else 5
	if not NetworkTileMembership.surface_road(id):
		return 0
	return CityLifePaths.ports(map_value.city, map_value.point(index))


func joined(a: int, b: int, direction: int, mode: String) -> bool:
	var opposite := (direction + 2) % 4
	if (ports(map, a, mode) & (1 << direction)) == 0 or (ports(map, b, mode) & (1 << opposite)) == 0:
		return false
	if mode == "subway":
		return true
	return is_equal_approx(CityLifePaths.edge_height(map.city, map.point(a), direction),
		CityLifePaths.edge_height(map.city, map.point(b), opposite))


static func touches_network(map_value: CityAchievementMap, index: int, mode: String) -> bool:
	var id := int(map_value.city.buildings[index])
	var area := map_value.footprint(index, id)
	if not area.has_area():
		return false
	for x in range(area.position.x, area.end.x):
		for y in range(area.position.y, area.end.y):
			var i := map_value.city.index_of(x, y)
			if mode == "subway" and ports(map_value, i, mode) != 0:
				return true
			for d in 4:
				var n := map_value.neighbor(i, d)
				if n >= 0 and ports(map_value, n, mode) != 0:
					return true
	return false


func transfer() -> bool:
	var buses := map.sites([T.BUS_DEPOT])
	var trains := map.sites([T.RAIL_STATION])
	var metro := map.sites([T.SUBWAY_STATION])
	for bus in buses:
		if not touches_network(map, bus, "road"):
			continue
		for train in trains:
			if distance(bus, train) > 4 or not touches_network(map, train, "rail"):
				continue
			for station in metro:
				if distance(bus, station) <= 4 and distance(train, station) <= 4 and touches_network(map, station, "subway"):
					return true
	return false


func subway_loop() -> int:
	var stations := map.sites([T.SUBWAY_STATION])
	if stations.size() < 6:
		return 0
	var adjacent := {}
	for station in stations:
		var p := map.point(station)
		for x in range(p.x - 1, p.x + 2):
			for y in range(p.y - 1, p.y + 2):
				var index := map.city.index_of(x, y)
				if index >= 0 and ports(map, index, "subway") != 0:
					if not adjacent.has(index):
						adjacent[index] = []
					adjacent[index].append(station)
	var parent := {}
	var depth := {}
	for seed: int in adjacent:
		if parent.has(seed):
			continue
		parent[seed] = -1
		depth[seed] = 0
		var queue := PackedInt32Array([seed])
		var head := 0
		while head < queue.size():
			var i := int(queue[head])
			head += 1
			for d in 4:
				var n := map.neighbor(i, d)
				if n < 0 or not joined(i, n, d, "subway"):
					continue
				if not parent.has(n):
					parent[n] = i
					depth[n] = depth[i] + 1
					queue.append(n)
				elif parent[i] != n and parent[n] != i and _cycle_stations(i, n, parent, depth, adjacent) >= 6:
					return 6
	return 0


static func _cycle_stations(a: int, b: int, parent: Dictionary, depth: Dictionary, adjacent: Dictionary) -> int:
	var stops := {}
	while a != b:
		if depth[a] < depth[b]:
			var swap := a
			a = b
			b = swap
		for stop: int in adjacent.get(a, []):
			stops[stop] = true
		a = int(parent[a])
	for stop: int in adjacent.get(a, []):
		stops[stop] = true
	return stops.size()


func highway_links() -> int:
	var starts := {}
	var marker := OverlayData.find(map.city.text_overlays, Sc2OverlayLayout.CONNECTION_MARKER)
	while marker >= 0:
		var p := map.point(marker)
		var highway := ports(map, marker, "highway")
		var sides := 0
		if p.y < CityNeighbors.EDGE_REACH: sides |= highway & 1
		if p.x >= map.edge - CityNeighbors.EDGE_REACH: sides |= highway & 2
		if p.y >= map.edge - CityNeighbors.EDGE_REACH: sides |= highway & 4
		if p.x < CityNeighbors.EDGE_REACH: sides |= highway & 8
		if sides != 0:
			starts[marker] = sides
		marker = OverlayData.find(map.city.text_overlays, Sc2OverlayLayout.CONNECTION_MARKER, marker + 1)
	if starts.size() < 2:
		return 0
	var searched := {}
	for seed: int in starts:
		if searched.has(seed):
			continue
		var sides := 0
		var queue := PackedInt32Array([seed])
		var head := 0
		searched[seed] = true
		while head < queue.size():
			var i := int(queue[head])
			head += 1
			sides |= int(starts.get(i, 0))
			if (sides & (sides - 1)) != 0:
				return 2
			for d in 4:
				var n := map.neighbor(i, d)
				if n >= 0 and not searched.has(n) and joined(i, n, d, "highway"):
					searched[n] = true
					queue.append(n)
	return 0


func airport() -> bool:
	if map.counts[T.RUNWAY] + map.counts[T.RUNWAY_CROSSING] == 0:
		return false
	for origin in map.sites([T.AIRPORT_BUILDING_1, T.AIRPORT_BUILDING_2]):
		if not touches_network(map, origin, "road"):
			continue
		var visited := {origin: true}
		var queue := PackedInt32Array([origin])
		var head := 0
		while head < queue.size():
			var i := int(queue[head])
			head += 1
			if map.city.buildings[i] in [T.RUNWAY, T.RUNWAY_CROSSING]:
				return true
			for d in 4:
				var n := map.neighbor(i, d)
				if n >= 0 and not visited.has(n) and (map.city.zones[n] & Sc2ZoneLayout.TYPE_MASK) == 8:
					visited[n] = true
					queue.append(n)
	return false


func tunnel() -> int:
	var portals := map.city.building_indices(PackedInt32Array([T.TUNNEL_ENTRANCE_1, T.TUNNEL_ENTRANCE_2]))
	for origin in portals:
		var axis := CityLifePaths.ports(map.city, map.point(origin))
		for d in 4:
			if (axis & (1 << d)) == 0:
				continue
			var approach := map.neighbor(origin, (d + 2) % 4)
			if approach < 0 or not joined(origin, approach, (d + 2) % 4, "road"):
				continue
			var index := map.neighbor(origin, d)
			var length := 1
			while index >= 0:
				var id := int(map.city.buildings[index])
				if id in [T.TUNNEL_ENTRANCE_1, T.TUNNEL_ENTRANCE_2]:
					var exit_tile := map.neighbor(index, d)
					if length >= 10 and id == map.city.buildings[origin] and exit_tile >= 0 and joined(index, exit_tile, d, "road"):
						return length
					break
				var point := map.point(index)
				if map.city.tunnel_levels(point.x, point.y) == 0:
					break
				length += 1
				index = map.neighbor(index, d)
	return 0


func detour() -> bool:
	if map.homes.size() < 2:
		return false
	var neighborhoods := CityAchievementGeography.new(map).labels(CityAchievementGeography.HOMES)
	var gateways := {}
	for i in map.homes:
		for d in 4:
			var n := map.neighbor(i, d)
			if n >= 0 and ports(map, n, "road") != 0:
				if not gateways.has(neighborhoods[i]):
					gateways[neighborhoods[i]] = {}
				gateways[neighborhoods[i]][n] = true
	if gateways.size() < 2:
		return false
	var groups := gateways.keys()
	for i in groups.size() - 1:
		var starts: Dictionary = gateways[groups[i]]
		var destinations := {}
		for j in range(i + 1, groups.size()):
			var goals: Dictionary = gateways[groups[j]]
			for gate: int in goals:
				if not starts.has(gate):
					destinations[gate] = j
		var first := _path(starts, destinations, {})
		if first.is_empty():
			continue
		var goal_group := int(destinations[first[first.size() - 1]])
		var pair: Dictionary = gateways[groups[goal_group]].duplicate()
		for gate: int in starts:
			pair.erase(gate)
		var used := {}
		for segment in first.size() - 1:
			used[Vector2i(first[segment], first[segment + 1])] = true
		if not _path(starts, pair, used).is_empty():
			return true
	return false


func _path(starts: Dictionary, goals: Dictionary, used: Dictionary) -> PackedInt32Array:
	var queue := PackedInt32Array(starts.keys())
	var parents := {}
	for start in queue:
		parents[start] = -1
	var head := 0
	while head < queue.size():
		var i := int(queue[head])
		head += 1
		if goals.has(i):
			var path := PackedInt32Array()
			while i >= 0:
				path.append(i)
				i = int(parents[i])
			path.reverse()
			return path
		for d in 4:
			var n := map.neighbor(i, d)
			if n >= 0 and not parents.has(n) and not used.has(Vector2i(i, n)) and joined(i, n, d, "road"):
				queue.append(n)
				parents[n] = i
	return PackedInt32Array()


func distance(a: int, b: int) -> int:
	var delta := map.point(a) - map.point(b)
	return absi(delta.x) + absi(delta.y)
