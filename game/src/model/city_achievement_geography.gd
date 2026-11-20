class_name CityAchievementGeography
extends RefCounted
## Cardinal components for islands, shores, parks and residential neighborhoods.

const T = preload("res://src/tools/shared/building_tile_ids.gd")
const LAND := 1
const WATER := 2
const GREEN := 3
const HOMES := 4
const SHORE := 5

var map: CityAchievementMap
var _components: Dictionary = {}
var _shore := PackedByteArray()


func _init(value: CityAchievementMap) -> void:
	map = value


func labels(kind: int) -> PackedInt32Array:
	if _components.has(kind):
		return _components[kind]
	if kind == SHORE:
		_shore.resize(map.zoning.size())
		for i in _shore.size():
			if map.city.tile_flags[i] & Sc2TileFlags.WATER:
				continue
			for d in 4:
				var n := map.neighbor(i, d)
				if n >= 0 and map.city.tile_flags[n] & Sc2TileFlags.WATER:
					_shore[i] = 1
					break
	var result := PackedInt32Array()
	result.resize(map.zoning.size())
	var group := 0
	for i in result.size():
		if result[i] != 0 or not _matches(i, kind):
			continue
		group += 1
		var queue := PackedInt32Array([i])
		result[i] = group
		var head := 0
		while head < queue.size():
			var at := int(queue[head])
			head += 1
			for d in 4:
				var n := map.neighbor(at, d)
				if n >= 0 and result[n] == 0 and _matches(n, kind):
					result[n] = group
					queue.append(n)
	_components[kind] = result
	return result


func _matches(i: int, kind: int) -> bool:
	var wet := bool(map.city.tile_flags[i] & Sc2TileFlags.WATER)
	match kind:
		LAND: return not wet
		WATER: return wet
		GREEN:
			var id := int(map.city.buildings[i])
			return id >= T.TREES_1 and id <= T.SMALL_PARK or id == T.BIG_PARK
		HOMES: return map.zoning[i] == 1
		SHORE: return _shore[i] != 0
	return false


func island_homes() -> int:
	if map.homes.size() < 100 or not _has_bridge(false):
		return 0
	var land := labels(LAND)
	var mainland := {}
	for x in map.edge:
		mainland[land[x]] = true
		mainland[land[x * map.edge]] = true
		mainland[land[(map.edge - 1) * map.edge + x]] = true
		mainland[land[x * map.edge + map.edge - 1]] = true
	var homes := {}
	for i in map.homes:
		homes[land[i]] = int(homes.get(land[i], 0)) + 1
	var best := 0
	for crossing: PackedInt32Array in _crossings(false):
		for i in [1, 2]:
			if not mainland.has(land[crossing[i]]) and mainland.has(land[crossing[3 - i]]):
				best = maxi(best, int(homes.get(land[crossing[i]], 0)))
	return best


func bridges() -> bool:
	if not _has_bridge(false) or not _has_bridge(true):
		return false
	var water := labels(WATER)
	var road := {}
	for crossing: PackedInt32Array in _crossings(false):
		road[water[crossing[0]]] = true
	for crossing: PackedInt32Array in _crossings(true):
		if road.has(water[crossing[0]]):
			return true
	return false


func _has_bridge(rail: bool) -> bool:
	if rail:
		return map.counts[T.RAIL_BRIDGE] + map.counts[T.RAIL_BRIDGE_PYLON] > 0
	for id in range(T.SUSPENSION_BRIDGE_1, T.RAIL_BRIDGE):
		if map.counts[id] > 0:
			return true
	return false


func _crossings(rail: bool) -> Array[PackedInt32Array]:
	var out: Array[PackedInt32Array] = []
	var visited := {}
	var ids := PackedInt32Array([T.RAIL_BRIDGE, T.RAIL_BRIDGE_PYLON])
	if not rail:
		ids.clear()
		for id in range(T.SUSPENSION_BRIDGE_1, T.RAIL_BRIDGE):
			ids.append(id)
	for index in map.city.building_indices(ids):
		if visited.has(index) or not map.city.tile_flags[index] & Sc2TileFlags.WATER:
			continue
		var p := map.point(index)
		var ports := CitySurfaceOcclusion._rail_ports(map.city, p) if rail else CityLifePaths.ports(map.city, p)
		var direction := 1 if (ports & 10) == 10 else 2
		if (ports & ((1 << direction) | (1 << ((direction + 2) % 4)))) != ((1 << direction) | (1 << ((direction + 2) % 4))):
			continue
		var banks := PackedInt32Array()
		for d in [direction, (direction + 2) % 4]:
			var last := index
			var n := map.neighbor(last, d)
			while n >= 0 and map.city.tile_flags[n] & Sc2TileFlags.WATER and map.city.buildings[n] in ids:
				var next_position := map.point(n)
				var next_ports := CitySurfaceOcclusion._rail_ports(map.city, next_position) if rail else CityLifePaths.ports(map.city, next_position)
				if (next_ports & (1 << d)) == 0 or (next_ports & (1 << ((d + 2) % 4))) == 0:
					break
				visited[n] = true
				last = n
				n = map.neighbor(last, d)
			if n < 0 or map.city.tile_flags[n] & Sc2TileFlags.WATER:
				break
			var shore := n
			while n >= 0 and map.city.buildings[n] in ids:
				last = n
				n = map.neighbor(last, d)
			if n >= 0:
				var end := map.point(n)
				var previous := map.point(last)
				var next_ports := CitySurfaceOcclusion._rail_ports(map.city, end) if rail else CityLifePaths.ports(map.city, end)
				var opposite: int = (d + 2) % 4
				var connected := (next_ports & (1 << opposite)) != 0
				if rail:
					connected = connected and is_equal_approx(CitySurfaceOcclusion._rail_edge_height(map.city, previous, d),
						CitySurfaceOcclusion._rail_edge_height(map.city, end, opposite))
				else:
					connected = connected and CityLifePaths.connected(map.city, previous, d)
				if connected:
					banks.append(shore)
		if banks.size() == 2:
			out.append(PackedInt32Array([index, banks[0], banks[1]]))
	return out


func _shore_near(index: int) -> int:
	var shore := labels(SHORE)
	var p := map.point(index)
	for distance in range(4):
		for dx in range(-distance, distance + 1):
			var dy := distance - absi(dx)
			for offset in [dy, -dy]:
				var i := map.city.index_of(p.x + dx, p.y + offset)
				if i >= 0 and shore[i] > 0:
					return shore[i]
	return 0


func promenade() -> bool:
	if map.counts[T.MARINA] == 0 or map.parks.is_empty() or map.counts[T.SEAPORT_WAREHOUSE] == 0:
		return false
	var port := map.sites([T.SEAPORT_WAREHOUSE])
	var marina := map.sites([T.MARINA])
	for i in marina:
		var shore := _shore_near(i)
		if shore == 0:
			continue
		for j in port:
			if _shore_near(j) != shore or distance(i, j) > 12:
				continue
			for park in map.parks:
				if distance(park, i) <= 12 and _shore_near(park) == shore:
					return true
	return false


func quay() -> int:
	if map.counts[T.SEAPORT_WAREHOUSE] < 3:
		return 0
	var counts := {}
	for i in map.sites([T.SEAPORT_WAREHOUSE]):
		var shore := _shore_near(i)
		if shore > 0 and CityAchievementTransport.touches_network(map, i, "road"):
			counts[shore] = int(counts.get(shore, 0)) + 1
	var best := 0
	for total: int in counts.values():
		best = maxi(best, total)
	return best


func distance(a: int, b: int) -> int:
	var delta := map.point(a) - map.point(b)
	return absi(delta.x) + absi(delta.y)


func green_link() -> int:
	if map.homes.is_empty() or map.parks.size() + map.trees.size() < 50:
		return 0
	var green := labels(GREEN)
	var neighborhoods := labels(HOMES)
	var shared := {}
	for i in map.homes:
		for d in 4:
			var n := map.neighbor(i, d)
			if n < 0 or green[n] == 0:
				continue
			if not shared.has(green[n]):
				shared[green[n]] = neighborhoods[i]
			elif shared[green[n]] != neighborhoods[i]:
				shared[green[n]] = -1
	var sizes := {}
	var best := 0
	for g in green:
		if shared.get(g) == -1:
			var count := int(sizes.get(g, 0)) + 1
			best = maxi(best, count)
			sizes[g] = count
	return best
