extends SceneTree

@warning_ignore_start("integer_division")


func _initialize() -> void:
	var doc := EmptyCityTemplate.create()
	assert(NewCityTerrain.generate(doc, false, false, 0, 0, 0, SimRandom.new(1), GameLcgRandom.new(1)).ok)
	var city := CityState.from_document(doc)

	for index in CityState.TILE_COUNT:
		city.set_land_altitude(index / 128, index % 128, maxi(0, 16 - ((index / 128) / 4)))

	# lowering the sea from level 1 to 0 retiles the whole slope
	doc.set_misc_u32(0x0e40, 1)
	assert(LandscapeEditorCommand.apply(city, CityToolIds.Group.BULLDOZER, CityToolIds.Bulldozer.LOWER_SEA, Vector2i.ZERO,
		SimRandom.new(1)).ok)
	city.set_water_altitude(126, 2, 2)
	city.set_terrain_id(126, 2, 0x30)
	city.set_tile_flag(126, 2, Sc2TileFlags.WATER, true)
	var before: PackedByteArray = doc.serialize().data
	var rng := SimRandom.new(22)
	var result := LandscapeEditorCommand.apply(city, 1, 2, Vector2i(40, 64), rng)
	assert(result.ok)
	assert(city.terrain_id(40, 64) == 0x3e, "Stream tool must save a waterfall on the descending slope")

	for index in CityState.TILE_COUNT:
		if not city.tile_flags[index] & 4:
			continue

		var point := Vector2i(index / 128, index % 128)

		if CityIsometricRenderer.surface_terrain_id(city, point.x, point.y) == 0x3e:
			assert(city.terrain[index] == 0x3e, "Edited slope still needs display repair")

	var stream_bytes: PackedByteArray = doc.serialize().data
	var inland: Dictionary[Vector2i, Vector2i] = {}
	for index in CityState.TILE_COUNT:
		var point := Vector2i(index / 128, index % 128)
		if city.is_water(point.x, point.y) and city.land_altitude(point.x, point.y) >= 1:
			inland[point] = Vector2i(city.terrain_id(point.x, point.y), city.water_altitude(point.x, point.y))
	assert(inland.has(Vector2i(40, 64)) and inland.size() > 1)
	var raise_sea := LandscapeEditorCommand.apply(city, CityToolIds.Group.BULLDOZER, CityToolIds.Bulldozer.RAISE_SEA,
		Vector2i.ZERO, rng)
	assert(raise_sea.ok and city.sea_level() == 1 and city.is_water(127, 0))
	assert(city.terrain_id(126, 2) == 0x30 and city.water_altitude(126, 2) == 2)
	var lower_sea := LandscapeEditorCommand.apply(city, CityToolIds.Group.BULLDOZER, CityToolIds.Bulldozer.LOWER_SEA,
		Vector2i.ZERO, rng)
	assert(lower_sea.ok and city.sea_level() == 0 and not city.is_water(127, 0))
	assert(city.terrain_id(126, 2) == 0x30 and city.water_altitude(126, 2) == 2)
	for point in inland:
		assert(city.is_water(point.x, point.y))
		assert(Vector2i(city.terrain_id(point.x, point.y), city.water_altitude(point.x, point.y)) == inland[point])
	assert(TerrainCommand.undo(city, lower_sea, rng).ok)
	assert(TerrainCommand.undo(city, raise_sea, rng).ok and doc.serialize().data == stream_bytes)
	assert(TerrainCommand.undo(city, result, rng).ok)
	assert(doc.serialize().data == before and rng.state == 22)
	print("PASS: sea-level changes preserve elevated streams and waterfalls, with exact Undo")
	quit()
