extends "res://tests/support/scene_test_case.gd"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await _check_tiled_ground()
	var viewport := SubViewport.new()
	viewport.size = Vector2i(256, 128)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var pixels := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	pixels.fill(Color(0.55, 0.48, 0.30))
	var mask := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	mask.fill_rect(Rect2i(0, 0, 256, 64), Color(0, 1, 0, 1))
	var sprite := Sprite2D.new()
	sprite.centered = false
	sprite.texture = ImageTexture.create_from_image(pixels)
	var material := ShaderMaterial.new()
	material.shader = preload("res://src/view/map/palette_cycle.gdshader")
	material.set_shader_parameter("environment_has_seasons", true)
	material.set_shader_parameter("environment_season_mask", ImageTexture.create_from_image(mask))
	material.set_shader_parameter("nature_ground", CityNatureArtwork.ground_texture())
	material.set_shader_parameter("nature_terrain_strength", 1.0)
	# One terrain tile spans many pixels. Test seams at actual artwork scale.
	var projection := Basis(Vector3(0.0625, 0, 0), Vector3(0, 0.0625, 0), Vector3(0, 0, 1))
	material.set_shader_parameter("nature_canvas_to_grid", projection)
	sprite.material = material
	viewport.add_child(sprite)
	await process_frame
	await RenderingServer.frame_post_draw
	var classic := viewport.get_texture().get_image()
	material.set_shader_parameter("nature_terrain_enabled", true)
	await RenderingServer.frame_post_draw
	var enhanced := viewport.get_texture().get_image()
	assert(enhanced.get_data() != classic.get_data())
	assert(enhanced.get_region(Rect2i(0, 64, 256, 64)).get_data() == classic.get_region(Rect2i(0, 64, 256, 64)).get_data(),
		"Terrain effect reached buildings, rocks or zone markings")
	for x in range(1, 256):
		var a := enhanced.get_pixel(x - 1, 32)
		var b := enhanced.get_pixel(x, 32)
		assert(absf(a.r - b.r) < 0.065 and absf(a.g - b.g) < 0.065, "Terrain detail exceeds the restrained contrast budget")
	await RenderingServer.frame_post_draw
	assert(viewport.get_texture().get_image().get_data() == enhanced.get_data(), "Static terrain animated")
	material.set_shader_parameter("nature_terrain_strength", 0.0)
	await RenderingServer.frame_post_draw
	assert(viewport.get_texture().get_image().get_data() == classic.get_data(), "Zero overlay did not restore original ground")
	material.set_shader_parameter("nature_terrain_strength", 0.5)
	await RenderingServer.frame_post_draw
	var half_strength := viewport.get_texture().get_image()
	for x in range(0, 256, 7):
		var expected := classic.get_pixel(x, 32).lerp(enhanced.get_pixel(x, 32), 0.5)
		var actual := half_strength.get_pixel(x, 32)
		assert(absf(actual.r - expected.r) < 0.008 and absf(actual.g - expected.g) < 0.008 and absf(actual.b - expected.b) < 0.008,
			"Half overlay strength did not blend original and enhanced ground")
	assert(half_strength.get_region(Rect2i(0, 64, 256, 64)).get_data() == classic.get_region(Rect2i(0, 64, 256, 64)).get_data())
	material.set_shader_parameter("nature_terrain_strength", 1.0)
	# Move the canvas and compensate its world transform, as camera panning does.
	sprite.position.x = 8
	material.set_shader_parameter("nature_canvas_to_grid", Basis(Vector3(0.0625, 0, 0), Vector3(0, 0.0625, 0), Vector3(-0.5, 0, 1)))
	await RenderingServer.frame_post_draw
	var panned := viewport.get_texture().get_image()
	assert(panned.get_region(Rect2i(8, 0, 248, 64)).get_data() == enhanced.get_region(Rect2i(0, 0, 248, 64)).get_data(),
		"Terrain texture moved relative to the map")
	sprite.position.x = 0
	material.set_shader_parameter("nature_canvas_to_grid", projection)
	material.set_shader_parameter("nature_terrain_enabled", false)
	await RenderingServer.frame_post_draw
	assert(viewport.get_texture().get_image().get_data() == classic.get_data())
	# Exercise the same mask contract used by all generated tree variants and
	# terrain aliases. Include an unmasked trunk/building and a shaded field edge.
	mask.fill(Color(0, 0, 0, 0))
	for species in 3:
		mask.fill_rect(Rect2i(species * 64, 0, 64, 64), Color(1, float(species + 1) * 0.1, 0, 1))
	mask.fill_rect(Rect2i(0, 64, 256, 64), Color(0, 1, 0, 1))
	pixels.fill(Color(0.20, 0.48, 0.12))
	pixels.fill_rect(Rect2i(0, 96, 256, 1), Color(0.10, 0.24, 0.06))
	sprite.texture = ImageTexture.create_from_image(pixels)
	material.set_shader_parameter("environment_season_mask", ImageTexture.create_from_image(mask))
	material.set_shader_parameter("nature_forests_enabled", true)
	material.set_shader_parameter("nature_terrain_enabled", true)
	await RenderingServer.frame_post_draw
	var summer := viewport.get_texture().get_image()
	# Seasonal processing must also work on a partially blended overlay.
	material.set_shader_parameter("nature_terrain_strength", 0.5)
	await RenderingServer.frame_post_draw
	summer = viewport.get_texture().get_image()
	material.set_shader_parameter("environment_enabled", true)
	var seasons: Array[Image] = []
	for season in 4:
		var weights := Vector4.ZERO
		weights[season] = 1.0
		material.set_shader_parameter("environment_seasons", weights)
		await RenderingServer.frame_post_draw
		var result := viewport.get_texture().get_image()
		seasons.append(result)
		assert(result.get_region(Rect2i(192, 0, 64, 64)).get_data() == summer.get_region(Rect2i(192, 0, 64, 64)).get_data(),
			"Season color reached unmasked trunks or buildings")
		assert(result.get_pixel(128, 96).get_luminance() < result.get_pixel(128, 95).get_luminance(),
			"Season color erased the field edge shading")
		if season == 1:
			assert(result.get_data() == summer.get_data())
		else:
			for region in [Rect2i(0, 64, 256, 64), Rect2i(0, 0, 64, 64), Rect2i(64, 0, 64, 64), Rect2i(128, 0, 64, 64)]:
				assert(result.get_region(region).get_data() != summer.get_region(region).get_data(),
					"New terrain or tree species ignored the selected season")
	var autumn_pine := seasons[2].get_pixel(32, 32)
	var autumn_oak := seasons[2].get_pixel(96, 32)
	var autumn_birch := seasons[2].get_pixel(160, 32)
	var autumn_ground := seasons[2].get_pixel(128, 80)
	assert(autumn_pine.g > autumn_pine.r, "Evergreen became autumn foliage")
	assert(autumn_oak.r > autumn_oak.g and autumn_birch.g > autumn_oak.g, "Broadleaf autumn species lost their colors")
	assert(autumn_ground.g >= autumn_ground.r * 0.80, "Autumn soil shifted from olive and ochre to red-brown")
	assert(seasons[3].get_pixel(128, 80).get_luminance() > summer.get_pixel(128, 80).get_luminance(), "Winter ground did not receive snow shading")
	# Reference pixels captured before the foliage contrast correction. Snow
	# and autumn broadleaves must retain their approved colors, while spring
	# receives a smaller lift than summer and autumn conifers stay green.
	var original_spring := [Color("1e510c"), Color("326b18"), Color("326b18")]
	var original_winter := [Color("647b6b"), Color("97a1aa"), Color("97a1aa")]
	for species in 3:
		var x := species * 64 + 32
		assert(seasons[1].get_pixel(x, 32).get_luminance() > Color("1d490c").get_luminance() + 0.05)
		assert(seasons[0].get_pixel(x, 32).get_luminance() > original_spring[species].get_luminance() + 0.02)
		assert(_color_distance(seasons[3].get_pixel(x, 32), original_winter[species]) < 0.008,
			"Foliage correction changed the approved winter palette")
	assert(_color_distance(autumn_oak, Color("794514")) < 0.008)
	assert(_color_distance(autumn_birch, Color("726021")) < 0.008)
	assert(autumn_pine.get_luminance() > Color("1c440b").get_luminance() + 0.05)
	material.set_shader_parameter("environment_enabled", false)
	await RenderingServer.frame_post_draw
	assert(viewport.get_texture().get_image().get_data() == summer.get_data(), "Seasons off did not restore the nature artwork")
	await _check_biomes(viewport, material, mask, summer)
	viewport.queue_free()
	await process_frame
	print("PASS: native GPU terrain masks, quiet patches, stationary texture, all tree species and terrain in four seasons, field edges and exact off state")
	await _check_tree_shadow()
	quit()


func _check_biomes(viewport: SubViewport, material: ShaderMaterial, mask: Image, standard: Image) -> void:
	mask.fill_rect(Rect2i(0, 0, 64, 64), Color(1, 0, 0, 1))
	mask.fill_rect(Rect2i(128, 0, 64, 64), Color(0, 0.45, 0, 1))
	mask.fill_rect(Rect2i(0, 64, 32, 64), Color(0, 1, 0, 0.55))
	# Force exposed basalt on the flat ground as well as the masked rock face.
	var exposed := Image.create(1, 1, false, Image.FORMAT_RGB8)
	exposed.fill(Color.BLACK)
	var exposed_texture := ImageTexture.create_from_image(exposed)
	material.set_shader_parameter("environment_season_mask", ImageTexture.create_from_image(mask))
	var emission := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	emission.fill_rect(Rect2i(240, 0, 16, 16), Color(1, 0.8, 0.4, 1))
	material.set_shader_parameter("environment_emission", ImageTexture.create_from_image(emission))
	material.set_shader_parameter("environment_has_emission", true)
	var samples := {}
	var autumn_samples := {}
	for kind in range(1, CityBiome.Kind.size()):
		var volcanic := kind == CityBiome.Kind.VOLCANIC
		material.set_shader_parameter("nature_ground", exposed_texture if volcanic else CityNatureArtwork.ground_texture())
		material.set_shader_parameter("environment_biome", kind)
		material.set_shader_parameter("environment_enabled", false)
		material.set_shader_parameter("environment_night", 0.0)
		material.set_shader_parameter("environment_tint", Vector3.ONE)
		material.set_shader_parameter("nature_forests_enabled", false)
		await RenderingServer.frame_post_draw
		var day := viewport.get_texture().get_image()
		samples[day.get_pixel(80, 80).to_rgba32()] = true
		assert(day.get_pixel(210, 32) == standard.get_pixel(210, 32))
		assert(day.get_pixel(160, 32) != day.get_pixel(210, 32), "Lawn stayed the color of the facade")
		assert(day.get_pixel(32, 32) != day.get_pixel(210, 32), "Original tree ignored biome")
		material.set_shader_parameter("nature_forests_enabled", true)
		material.set_shader_parameter("environment_enabled", true)
		var phases := {}
		for i in 4:
			var weights := Vector4.ZERO
			weights[i] = 1.0
			material.set_shader_parameter("environment_seasons", weights)
			await RenderingServer.frame_post_draw
			var result := viewport.get_texture().get_image()
			var seasonal_ground := result.get_pixel(160, 32) if volcanic else result.get_pixel(80, 80)
			phases[seasonal_ground.to_rgba32()] = true
			if i == 2:
				autumn_samples[seasonal_ground.to_rgba32()] = true
			assert(result.get_pixel(210, 32) == day.get_pixel(210, 32))
			if i == 2 and volcanic:
				for x in [16, 80]:
					assert(result.get_pixel(x, 80) == day.get_pixel(x, 80), "Autumn tinted volcanic basalt")
				var lawn := result.get_pixel(160, 32)
				assert(_color_distance(lawn, day.get_pixel(160, 32)) >= 0.02 and lawn.g > lawn.b,
					"Lawn lost its grassy autumn tint")
			if i == 0 and kind == CityBiome.Kind.STEPPE:
				var summer_green := day.get_pixel(80, 80).g
				assert(seasonal_ground.g > summer_green and seasonal_ground.g < summer_green * 1.07,
					"Steppe spring should add only a little green")
			if i == 2 and kind == CityBiome.Kind.BOREAL:
				var pine := result.get_pixel(96, 32)
				assert(pine.g > pine.r)
		assert(phases.size() == 4)
		material.set_shader_parameter("environment_seasons", Vector4(0, 1, 0, 0))
		material.set_shader_parameter("environment_tint", Vector3(0.20, 0.24, 0.41))
		material.set_shader_parameter("environment_night", 1.0)
		await RenderingServer.frame_post_draw
		var night := viewport.get_texture().get_image()
		assert(night.get_pixel(80, 80).get_luminance() < day.get_pixel(80, 80).get_luminance())
		assert(night.get_pixel(248, 8).r > 0.85, "Biome changed window emission")
	assert(samples.size() == CityBiome.Kind.size() - 1)
	assert(autumn_samples.size() == samples.size(), "Autumn collapsed different biomes into the same ground color")


func _color_distance(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


func _check_tree_shadow() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(32,32)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var ground := ColorRect.new()
	ground.size = Vector2(32,32)
	ground.color = Color(0.6,0.5,0.3)
	viewport.add_child(ground)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector2Array([Vector2(0,0),Vector2(32,0),Vector2(32,32),Vector2(0,32)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0,0),Vector2(1,0),Vector2(1,1),Vector2(0,1)])
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray([Color8(56,0,0),Color8(56,0,0),Color8(56,0,0),Color8(56,0,0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0,1,2,0,2,3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var node := MeshInstance2D.new()
	node.mesh=mesh
	var silhouette := Image.create(32,32,false,Image.FORMAT_RGBA8)
	# An asymmetric canopy with a trunk and an interior gap: an oval would
	# darken the gap and miss the branch. Verify the actual atlas silhouette.
	silhouette.fill_rect(Rect2i(8,6,20,16), Color.WHITE)
	silhouette.fill_rect(Rect2i(15,22,3,9), Color.WHITE)
	silhouette.fill_rect(Rect2i(20,10,4,4), Color.TRANSPARENT)
	node.texture = ImageTexture.create_from_image(silhouette)
	var material := ShaderMaterial.new()
	material.shader=preload("res://src/view/map/palette_cycle.gdshader")
	node.material=material
	viewport.add_child(node)
	await RenderingServer.frame_post_draw
	var off := viewport.get_texture().get_image()
	material.set_shader_parameter("nature_forests_enabled",true)
	await RenderingServer.frame_post_draw
	var on := viewport.get_texture().get_image()
	assert(on.get_pixel(16,16).r < off.get_pixel(16,16).r-0.1,"Tree shadows must darken the actual ground")
	assert(on.get_pixel(0,0).is_equal_approx(off.get_pixel(0,0)),"Outside the canopy must stay transparent")
	assert(on.get_pixel(22,12).is_equal_approx(off.get_pixel(22,12)),"Silhouette gap was filled")
	assert(on.get_pixel(16,28).r < off.get_pixel(16,28).r - 0.1,"Trunk shadow is detached")
	material.set_shader_parameter("tree_shadows_enabled",false)
	await RenderingServer.frame_post_draw
	assert(viewport.get_texture().get_image().get_data()==off.get_data(),"Shadows off must restore exact ground pixels")
	material.set_shader_parameter("tree_shadows_enabled",true)
	material.set_shader_parameter("environment_enabled",true)
	material.set_shader_parameter("environment_night",1.0)
	await RenderingServer.frame_post_draw
	assert(viewport.get_texture().get_image().get_data() == on.get_data(), "Daytime artificial lighting must retain tree shadows")
	material.set_shader_parameter("environment_ambient_night",1.0)
	await RenderingServer.frame_post_draw
	var night := viewport.get_texture().get_image()
	assert(night.get_pixel(16,16).r > on.get_pixel(16,16).r,"Sun shadows must recede at night")
	material.shader=preload("res://src/view/environment/night_emission.gdshader")
	var white := Image.create(1,1,false,Image.FORMAT_RGBA8)
	white.fill(Color.WHITE)
	node.texture=ImageTexture.create_from_image(white)
	material.set_shader_parameter("emission",node.texture)
	material.set_shader_parameter("has_emission",true)
	await RenderingServer.frame_post_draw
	assert(viewport.get_texture().get_image().get_data()==off.get_data(),"Shadow geometry must not contribute or erase brightmap emission")
	viewport.queue_free()
	await process_frame
	print("PASS: projected tree-shadow shading, night attenuation, clear canopy edges and emission exclusion")


func _check_tiled_ground() -> void:
	# Neighboring render regions must sample the same world-space ground. Draw
	# independent materials so a stale per-draw sampler binding cannot hide.
	var viewport := SubViewport.new()
	viewport.size = Vector2i(256, 128)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var image := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.55, 0.48, 0.30))
	var mask := image.duplicate() as Image
	mask.fill(Color(0, 1, 0, 1))
	var material := ShaderMaterial.new()
	material.shader = preload("res://src/view/map/palette_cycle.gdshader")
	material.set_shader_parameter("environment_has_seasons", true)
	material.set_shader_parameter("environment_season_mask", ImageTexture.create_from_image(mask))
	material.set_shader_parameter("nature_ground", CityNatureArtwork.ground_texture())
	material.set_shader_parameter("nature_terrain_enabled", true)
	material.set_shader_parameter("nature_terrain_strength", 1.0)
	material.set_shader_parameter("nature_canvas_to_grid", Basis(Vector3(0.0625, 0, 0), Vector3(0, 0.0625, 0), Vector3(0, 0, 1)))
	var whole := Sprite2D.new()
	whole.centered = false
	whole.texture = ImageTexture.create_from_image(image)
	whole.material = material
	viewport.add_child(whole)
	var tiles := Node2D.new()
	tiles.hide()
	viewport.add_child(tiles)
	for y in 2:
		for x in 2:
			var tile := Sprite2D.new()
			tile.centered = false
			tile.position = Vector2(x * 128, y * 64)
			tile.texture = ImageTexture.create_from_image(image.get_region(Rect2i(0, 0, 128, 64)))
			tile.material = material.duplicate()
			tiles.add_child(tile)
	await process_frame
	for season in [Vector4(0, 1, 0, 0), Vector4(0, 0, 1, 0)]:
		material.set_shader_parameter("environment_enabled", true)
		material.set_shader_parameter("environment_seasons", season)
		for tile: Sprite2D in tiles.get_children():
			var tile_material := tile.material as ShaderMaterial
			tile_material.set_shader_parameter("environment_enabled", true)
			tile_material.set_shader_parameter("environment_seasons", season)
		whole.show()
		tiles.hide()
		await RenderingServer.frame_post_draw
		var expected := viewport.get_texture().get_image()
		whole.hide()
		tiles.show()
		for frame in 2:
			await RenderingServer.frame_post_draw
			assert(viewport.get_texture().get_image().get_data() == expected.get_data(),
				"Independent ground regions must not introduce rectangular brightness boundaries")
	viewport.queue_free()
	await process_frame
