extends "res://tests/support/scene_test_case.gd"
## Actual reward quads and brightmaps in both tilesets and all three views.

@warning_ignore_start("integer_division")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	assert(DisplayServer.get_name() != "headless")
	var document := Sc2xDocument.create_empty(64, "Expanded GPU fixture").document
	assert(ExpandedRules.enable(document).is_empty())
	document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 4000000)
	var city := CityState.from_document(document)
	city.set_funds(1000000)
	var cells := PackedInt32Array()
	for kind in ExpandedRules.NAMES.size():
		var point := Vector2i(8 + (kind % 4) * 12, 12 + (kind / 4) * 18)
		var built := BuildingCommand.apply(city, 5, 9 + kind, point, SimLfsrRandom.new(1), SimRandom.new(1))
		assert(built.ok, built.error)
		cells.append_array(built.tile_indices)
	var engine := SimulationEngine.new(city)
	engine.refresh_city_status()
	var design := 0
	while design < LandmarkRules.COUNT and (LandmarkRules.width(design) != 4 or not LandmarkRules.available(ExpandedRules.data(city), design)):
		design += 1
	assert(design < LandmarkRules.COUNT)
	var landmark := BuildingCommand.apply(city, 5, 18 + design, Vector2i(32, 48), SimLfsrRandom.new(1), SimRandom.new(1))
	assert(landmark.ok, landmark.error)
	cells.append_array(landmark.tile_indices)
	var original := FixtureGraphics.pack()
	var rs := GraphicsPack.load_root("res://../packs/standalone-graphics/graphics")
	assert(rs.error.is_empty(), rs.error)
	var mixer := BuildingVariants.new()
	mixer.packs = [{"large": rs.large_sprites, "small": rs.small_medium_sprites, "weight": 50, "families": {}}]
	var options := BuildingVariants.normalize({"enabled": true, "categories": [8]})
	mixer.prepare_families(original.large_sprites, original.small_medium_sprites, options)
	var mixed := mixer.apply_to(original.large_sprites, options)
	_check_site(city, design, rs.large_sprites, 0)
	_check_site(city, design, original.large_sprites, 0)
	for turn in 4:
		_check_site(city, design, mixed, 2)
		assert(CityRotationCommand.apply(city, false).ok)
	var finish: int = city.age_in_days() + LandmarkRules.YEARS[design] * 300
	city.set_age_in_days(finish)
	engine.refresh_city_status()
	var state := ExpandedRules.data(city)
	assert(LandmarkRules.built(state, design))
	assert(LandmarkOverlay.celebrating(state, design, finish + 6) and not LandmarkOverlay.celebrating(state, design, finish + 7))
	for index in cells:
		city.tile_flags[index] |= Sc2TileFlags.POWERED
	city.document.find_chunk("XBIT").set_decoded_payload(city.tile_flags)
	for pack in [original, rs]:
		for view in 3:
			var archive: Sc2SpriteArchive = pack.large_sprites if view == 2 else pack.small_medium_sprites
			ExpandedGraphics.apply(archive)
			for kind in ExpandedRules.NAMES.size() + LandmarkRules.COUNT:
				var entry := archive.find_sprite(ExpandedRules.FIRST_SPRITE + view * 500 + kind)
				var decoded := entry.decode_indices()
				assert(decoded.ok)
				for index in decoded.pixels:
					assert(not (index >= 171 and index <= 219) and not (index >= 224 and index <= 239),
						"Reward %d view %d uses reserved animation index %d" % [kind, view, index])
			CityBrightmaps.load_archive(archive, "", "large" if view == 2 else "small_medium")
			var context := CityGpuBuildContext.new()
			assert(context.prepare(city, Sc2Palette.index_encoding(), archive, view).is_empty())
			for kind in ExpandedRules.NAMES.size():
				await _check(city, pack.palette, archive, context, kind, view)
			await _check(city, pack.palette, archive, context, LandmarkRules.FIRST + design, view)
		for turn in 3:
			assert(CityRotationCommand.apply(city, false).ok)
			var rotated := CityGpuBuildContext.new()
			assert(rotated.prepare(city, Sc2Palette.index_encoding(), pack.large_sprites, 2).is_empty())
			await _check(city, pack.palette, pack.large_sprites, rotated, ExpandedRules.MALL, 2)
		assert(CityRotationCommand.apply(city, false).ok)
	print("PASS: all nine reward GPU quads, day/night/power, RS/SC2K and three views")
	quit()


func _check_site(city: CityState, design: int, archive: Sc2SpriteArchive, expected_rs: int) -> void:
	ExpandedGraphics.apply(archive)
	var context := CityGpuBuildContext.new()
	assert(context.prepare(city, Sc2Palette.index_encoding(), archive, 2).is_empty())
	var origin := LandmarkRules.site(ExpandedRules.data(city), design).position
	var tiles: Array[int] = []
	var alternatives := 0
	for delta: Vector2i in [Vector2i(0, 1), Vector2i(0, 3), Vector2i(2, 1), Vector2i(2, 3)]:
		var p := origin + delta
		var records: PackedInt64Array = context.builder.tile_draws(PackedInt32Array([p.x, p.y])).records
		for at in range(0, records.size(), CityGpuBuildContext.RECORD_SIZE):
			var id := records[at + 5]
			if id % 500 in [166, 167, 168, 169]:
				tiles.append(id % 500)
				alternatives += int(id >= BuildingVariants.FIRST)
	tiles.sort()
	assert(tiles == [166, 167, 168, 169] and alternatives == expected_rs, str([tiles, alternatives]))


func _check(city: CityState, palette: Sc2Palette, archive: Sc2SpriteArchive, context: CityGpuBuildContext,
		kind: int, view: int) -> void:
	var site := ExpandedRules.site(ExpandedRules.data(city), kind)
	var anchor := Vector2i(site.position.x, site.end.y - 1)
	var records: PackedInt64Array = context.builder.tile_draws(PackedInt32Array([anchor.x, anchor.y])).records
	var position := Vector2i.ZERO
	var found := false
	for at in range(0, records.size(), CityGpuBuildContext.RECORD_SIZE):
		if records[at + 5] == ExpandedRules.FIRST_SPRITE + view * 500 + kind:
			position = Vector2i(records[at], records[at + 1])
			found = true
	assert(found, "Missing reward draw %d view %d" % [kind, view])
	var bounds := Rect2i(position - Vector2i(8, 8), Vector2i(336, 184) if kind == ExpandedRules.MALL else Vector2i(216, 144))
	var result := context.render(city, Sc2Palette.index_encoding(), archive, bounds, view, CityViewMode.Mode.CITY, true, true, 0, -1, true, true)
	assert(result.ok, result.error)
	var viewport := SubViewport.new()
	viewport.size = bounds.size
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var mesh := MeshInstance2D.new()
	var geometry := ArrayMesh.new()
	geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, result.gpu_arrays, [], {}, Mesh.ARRAY_FLAG_USE_2D_VERTICES)
	mesh.mesh = geometry
	mesh.texture = ImageTexture.create_from_image(result.atlas_image)
	mesh.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var material := ShaderMaterial.new()
	material.shader = CityMapControl.PALETTE_CYCLE_SHADER
	material.set_shader_parameter("palette_lookup_all", true)
	material.set_shader_parameter("palette_cycle_enabled", true)
	material.set_shader_parameter("animated_palette", ImageTexture.create_from_image(palette.animation_image(0)))
	material.set_shader_parameter("artwork_view_divisor", float(4 >> view))
	material.set_shader_parameter("environment_emission", ImageTexture.create_from_image(result.emission_image))
	material.set_shader_parameter("environment_has_emission", true)
	mesh.material = material
	viewport.add_child(mesh)
	await RenderingServer.frame_post_draw
	var day := viewport.get_texture().get_image()
	assert(not day.is_invisible())
	for tick in [1, 7, 8, 15, 16]:
		material.set_shader_parameter("animated_palette", ImageTexture.create_from_image(palette.animation_image(tick)))
		await RenderingServer.frame_post_draw
		assert(day.get_data() == viewport.get_texture().get_image().get_data(),
			"Reward %d view %d changes color at palette tick %d" % [kind, view, tick])
	material.set_shader_parameter("environment_enabled", true)
	material.set_shader_parameter("environment_night", 1.0)
	material.set_shader_parameter("environment_tint", Vector3(0.28, 0.34, 0.52))
	await RenderingServer.frame_post_draw
	var night := viewport.get_texture().get_image()
	assert(day.get_data() != night.get_data(), "Day/night must differ")
	material.set_shader_parameter("environment_has_emission", false)
	await RenderingServer.frame_post_draw
	var unlit := viewport.get_texture().get_image()
	assert(night.get_data() != unlit.get_data(), "Reward brightmap produced no GPU light")
	viewport.queue_free()
	await process_frame
