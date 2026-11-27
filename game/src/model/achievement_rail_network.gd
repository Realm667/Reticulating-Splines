class_name AchievementRailNetwork
extends RefCounted
## Counts complete station footprints served by one rail network that reaches a neighbor.

@warning_ignore_start("integer_division")

const Tiles = preload("res://src/tools/shared/building_tile_ids.gd")
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const STATION_GOAL := 3


static func connected_stations(city: CityState) -> int:
	if not city.buildings.has(Tiles.RAIL_STATION):
		return 0
	var best := 0
	var visited := {}
	var marker := OverlayData.find(city.text_overlays, Sc2OverlayLayout.CONNECTION_MARKER)
	while marker >= 0:
		var point := Vector2i(marker / city.map_size, marker % city.map_size)
		if not visited.has(point) and _reaches_edge(point, city.map_size, _ports(city, point)):
			best = maxi(best, _count_component(city, point, visited))
			if best >= STATION_GOAL:
				return best
		marker = OverlayData.find(city.text_overlays, Sc2OverlayLayout.CONNECTION_MARKER, marker + 1)
	return best


static func _count_component(city: CityState, start: Vector2i, visited: Dictionary) -> int:
	var queue: Array[Vector2i] = [start]
	var stations := {}
	var cursor := 0
	visited[start] = true
	while cursor < queue.size():
		var point := queue[cursor]
		cursor += 1
		var ports := _ports(city, point)
		for direction in DIRECTIONS.size():
			var neighbor: Vector2i = point + DIRECTIONS[direction]
			var tile := city.building_id(neighbor.x, neighbor.y)
			if tile == Tiles.RAIL_STATION:
				var site := NativeCityTools.find_building_site(city.buildings, city.zones, neighbor,
					tile, NativeCityTools.building_area(tile), city.compass_rotation(), city.map_size)
				if site.has_area():
					stations[site.position] = true
					if stations.size() >= STATION_GOAL:
						return stations.size()
			var opposite := (direction + 2) % 4
			if not visited.has(neighbor) and (ports & (1 << direction)) \
					and (_ports(city, neighbor) & (1 << opposite)) \
					and is_equal_approx(_height(city, point, direction), _height(city, neighbor, opposite)):
				visited[neighbor] = true
				queue.append(neighbor)
	return stations.size()


static func _reaches_edge(point: Vector2i, edge: int, ports: int) -> bool:
	return (point.y < CityNeighbors.EDGE_REACH and (ports & 1)) \
		or (point.x >= edge - CityNeighbors.EDGE_REACH and (ports & 2)) \
		or (point.y >= edge - CityNeighbors.EDGE_REACH and (ports & 4)) \
		or (point.x < CityNeighbors.EDGE_REACH and (ports & 8))


static func _ports(city: CityState, point: Vector2i) -> int:
	var id := city.building_id(point.x, point.y)
	if id in [Tiles.HIGHWAY_RAIL_CROSSING_1, Tiles.HIGHWAY_RAIL_CROSSING_2]:
		return 10 if id == Tiles.HIGHWAY_RAIL_CROSSING_1 else 5
	# A subway entrance changes transport mode and terminates this surface line.
	return CitySurfaceOcclusion._rail_ports(city, point)


static func _height(city: CityState, point: Vector2i, direction: int) -> float:
	if city.building_id(point.x, point.y) in [Tiles.HIGHWAY_RAIL_CROSSING_1, Tiles.HIGHWAY_RAIL_CROSSING_2]:
		return city.land_altitude(point.x, point.y)
	return CitySurfaceOcclusion._rail_edge_height(city, point, direction)
