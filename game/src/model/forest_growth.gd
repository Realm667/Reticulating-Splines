class_name ForestGrowth
extends RefCounted
## Optional saved forest growth. Uses only calendar/coordinates and the previous
## year's tile state, never the simulation's random generators.

@warning_ignore_start("integer_division")


static func due(city: CityState, previous_age: int, enabled: bool) -> bool:
	return enabled and city != null and previous_age >= 0 and city.age_in_days() / CityCalendar.DAYS_PER_YEAR > previous_age / CityCalendar.DAYS_PER_YEAR


static func advance(city: CityState, previous_age: int, enabled: bool) -> PackedInt32Array:
	var changed := PackedInt32Array()
	if not due(city, previous_age, enabled):
		return changed
	var first_year := previous_age / CityCalendar.DAYS_PER_YEAR + 1
	var last_year := city.age_in_days() / CityCalendar.DAYS_PER_YEAR
	for elapsed_year in range(first_year, last_year + 1):
		var before := city.buildings
		var grown := NativeSimulation.forest_changed_tiles(city.map_size, city.founding_year() + elapsed_year,
			before, city.tile_flags, city.terrain, city.zones, city.underground)
		if grown.is_empty():
			continue
		var after := before.duplicate()
		var counts := PackedInt64Array()
		counts.resize(256)
		for index in grown:
			var tile := int(before[index])
			var next := BuildingTileIds.TREE_FIRST if tile == 0 else tile + 1
			after[index] = next
			counts[tile] -= 1
			counts[next] += 1
		_commit_buildings(city, after, counts)
		changed.append_array(grown)
	return changed


static func apply_buildings(city: CityState, after: PackedByteArray) -> void:
	var counts := PackedInt64Array()
	counts.resize(256)
	for index in after.size():
		if city.buildings[index] != after[index]:
			counts[city.buildings[index]] -= 1
			counts[after[index]] += 1
	_commit_buildings(city, after, counts)


static func _commit_buildings(city: CityState, after: PackedByteArray, counts: PackedInt64Array) -> void:
	var mask := 0xffff if city.map_size == 128 else 0xffffffff
	for tile in counts.size():
		if counts[tile] != 0:
			var offset := Sc2MiscLayout.TILE_COUNTS + tile * 4
			city.document.set_misc_u32(offset, (city.document.misc_u32(offset) + counts[tile]) & mask)
	city.document.find_chunk("XBLD").set_decoded_payload(after)
	city.resync_mirrors(["XBLD"])
