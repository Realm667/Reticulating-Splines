extends SceneTree

const DocumentState = preload("res://tests/support/document_state.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var city := fixture()
	_check_cached_connections(city)
	_check_paths(city)
	_check_network_sections()
	_check_density(city)
	_check_occlusion()
	_check_bridge_tower()
	_check_bridge_tower(GraphicsPack.load_root("res://../packs/standalone-graphics/graphics"))
	preload("res://tests/support/moving_surface_checks.gd").check_life(FixtureGraphics.pack())
	preload("res://tests/support/moving_surface_checks.gd").check_life(GraphicsPack.load_root("res://../packs/standalone-graphics/graphics"))
	_check_sloped_atlas()
	_check_spacing()
	_check_vehicle_mix()
	_check_incremental_spawn(city)
	var before := DocumentState.capture(city.document)
	var app := CityApplication.new()
	var life := app.city_life
	life._viewport = Rect2i(0, 0, 5000, 4000)
	for x in range(58, 71):
		for y in range(58, 71):
			if CityLifePaths.ports(city, Vector2i(x, y)) > 0:
				life.tiles.append(Vector2i(x, y))
	var options := VisualEnhancementOptions.normalize({})
	for step in 30:
		life._spawn(city, options)
		life._advance(city, 0.08)
	assert(not life.figures.is_empty())
	var cars := 0
	var people := 0
	for figure in life.figures:
		if figure.walking:
			people += 1
		else:
			cars += 1
	assert(cars > 0 and people > 0, "Both density-driven figure types must spawn")
	var figure: CityLifeController.Figure = life.figures[0]
	var initial_tile := figure.tile
	var original_variant := figure.variant
	var original_kind := figure.vehicle_kind
	life.figures = [figure]
	figure.wait = 0.0
	for step in 100:
		life._advance(city, 0.08)
	assert(figure.tile != initial_tile, "Figures must cross tile boundaries")
	assert(figure.variant == original_variant, "A figure must keep its appearance")
	assert(figure.vehicle_kind == original_kind, "Vehicles must keep their type across tiles")
	assert(DocumentState.capture(city.document) == before, "City life wrote saved city data")
	# Zero density does not seed decorative traffic. Amount controls remain local.
	life.figures.clear()
	city.document.find_chunk("XTRF").decoded_payload.fill(0)
	city.document.find_chunk("XPOP").decoded_payload.fill(0)
	for step in 10:
		life._spawn(city, options)
	assert(life.figures.is_empty())
	app.free()
	await _check_application()
	print("PASS: city life topology, continuous lanes, local density, shared artwork, occlusion and unchanged city data")
	quit()


func _check_incremental_spawn(city: CityState) -> void:
	var whole_app := CityApplication.new()
	var sliced_app := CityApplication.new()
	var whole := whole_app.city_life
	var sliced := sliced_app.city_life
	var options := VisualEnhancementOptions.normalize({})
	for life: CityLifeController in [whole, sliced]:
		life._viewport = Rect2i(0, 0, 5000, 4000)
		for x in range(58, 71):
			for y in range(58, 71):
				if CityLifePaths.ports(city, Vector2i(x, y)) > 0:
					life.tiles.append(Vector2i(x, y))
	for wave in 5:
		assert(whole._spawn(city, options))
		var portions := 0
		while true:
			var before := sliced.figures.size()
			var complete := sliced._spawn(city, options, 3)
			assert(sliced.figures.size() - before <= 6, "A spawn portion exceeded its tile budget")
			portions += 1
			if complete:
				break
			assert(portions <= sliced.tiles.size(), "Incremental spawn did not make progress")
		assert(portions > 1 and sliced._spawn_cursor == -1)
		assert(whole.random.state == sliced.random.state, "Spawn portions changed the decorative RNG stream")
		assert(whole.figures.size() == sliced.figures.size())
		for i in whole.figures.size():
			var a := whole.figures[i]
			var b := sliced.figures[i]
			assert([a.tile, a.enter, a.exit, a.walking, a.vehicle_kind, a.variant, a.position, a.speed, a.lifetime] ==
				[b.tile, b.enter, b.exit, b.walking, b.vehicle_kind, b.variant, b.position, b.speed, b.lifetime],
				"Incremental spawn changed an unchanged candidate")
	# Catch-up substeps must preserve positions, lane decisions and local RNG.
	for frame in 40:
		var prepare := true
		for step in [0.08, 0.08, 0.013]:
			whole._advance(city, step)
			sliced._advance(city, step, prepare)
			prepare = false
			assert(whole.random.state == sliced.random.state)
			for i in whole.figures.size():
				var a := whole.figures[i]
				var b := sliced.figures[i]
				assert([a.tile, a.enter, a.exit, a.position, a.progress, a.distance, a.age, a.wait, a.retiring, a.direction, a.diagonal] ==
					[b.tile, b.enter, b.exit, b.position, b.progress, b.distance, b.age, b.wait, b.retiring, b.direction, b.diagonal],
					"Shared substep preparation changed figure movement")
	# A pending wave must also terminate safely if its candidate set disappears.
	sliced.figures.clear()
	assert(not sliced._spawn(city, options, 1))
	sliced.tiles.clear()
	assert(sliced._spawn(city, options, 1) and sliced._spawn_cursor == -1)
	whole_app.free()
	sliced_app.free()


func _check_bridge_tower(graphics: GraphicsPack = null) -> void:
	if graphics == null:
		graphics = FixtureGraphics.pack()
	assert(graphics.error.is_empty(), graphics.error)
	var app := CityApplication.new()
	app.map_view = CityMapControl.new()
	app.map_view.zoom_factor = 2.0
	app.asset_state.large_sprites = graphics.large_sprites
	app.asset_state.palette = graphics.palette
	app.asset_state.palette_index_encoding = Sc2Palette.index_encoding()
	var city := CityState.from_document(EmptyCityTemplate.create(128))
	app.document_state.city = city
	var tile := Vector2i(64, 64)
	city.set_building_id(tile.x, tile.y, BuildingTileIds.RAISING_BRIDGE_TOWER)
	city.set_land_altitude(tile.x, tile.y, 0)
	city.set_water_altitude(tile.x, tile.y, 3)
	city.set_tile_flag(tile.x, tile.y, Sc2TileFlags.WATER, true)
	for flipped in [false, true]:
		var step := Vector2i.RIGHT if flipped else Vector2i.DOWN
		for offset in [-1, 1]:
			var neighbor: Vector2i = tile + step * offset
			city.set_building_id(neighbor.x, neighbor.y, BuildingTileIds.ROAD_BRIDGE)
			city.set_land_altitude(neighbor.x, neighbor.y, 0)
			city.set_water_altitude(neighbor.x, neighbor.y, 3)
			city.set_tile_flag(neighbor.x, neighbor.y, Sc2TileFlags.WATER, true)
			city.set_tile_flag(neighbor.x, neighbor.y, Sc2TileFlags.FLIPPED, flipped)
		city.set_tile_flag(tile.x, tile.y, Sc2TileFlags.FLIPPED, flipped)
		var context := CityGpuBuildContext.new()
		assert(context.prepare(city, Sc2Palette.index_encoding(), graphics.large_sprites,
			CityIsometricRenderer.VIEW_LARGE, CityViewMode.Mode.CITY, true, true, true, 0, false).is_empty())
		var records := context.draw_records(Rect2i(1900, 1400, 400, 300))
		var commands := CityGpuBuildContext.foreground_commands(records.records)
		app.moving_sprites.set_static_occlusion_commands(commands, CityIsometricRenderer.VIEW_LARGE)
		var tower: CityStaticCommand
		for command in commands:
			if command.sprite_id == 1086:
				tower = command
		assert(tower != null)
		var canvas := CityLifeCanvas.new()
		var front := Vector2i(11 if flipped else 20, 24) + tower.position
		var roof := Vector2i(17 if flipped else 14, 12) + tower.position
		var opening := Vector2i(24 if flipped else 7, 23) + tower.position
		for offset in [-1, 0, 1]:
			var masks := canvas._candidates(app, tile + step * offset, 1 if flipped else 0)
			assert(CityLifeCanvas.hidden_at(front, masks), "The front pier must hide cars and pedestrians on its own and neighboring decks")
			assert(CityLifeCanvas.hidden_at(roof, masks), "Matching road colors must never punch holes in the tower roof")
			assert(not CityLifeCanvas.hidden_at(opening, masks), "Figures must remain visible in the tower's road opening")
		canvas.free()
	app.map_view.free()
	app.free()


func _check_application() -> void:
	var graphics_override := OS.get_environment("OPENSC2K_GRAPHICS_PACK")
	var data_override := OS.get_environment("OPENSC2K_DATA_PACK")
	var app := (load("res://main.tscn") as PackedScene).instantiate() as CityApplication
	preload("res://tests/support/app_fixture.gd").configure(app, true)
	root.add_child(app)
	await process_frame
	OS.set_environment("OPENSC2K_GRAPHICS_PACK", graphics_override)
	OS.set_environment("OPENSC2K_DATA_PACK", data_override)
	app.set_process(false)
	app.main_menu.city_background.set_process(false)
	assert(app.city_session.activate_document(fixture().document))
	app.map_view.zoom_factor = 2.0
	app.map_view.center_on_tile(Vector2i(64, 64))
	var deadline := Time.get_ticks_msec() + 10000
	while app.map_view.city_source == null and Time.get_ticks_msec() < deadline:
		app.static_render.poll_static_render()
		app.static_render.start_pending_static_render()
		await process_frame
	assert(app.map_view.city_source != null, "Test city must finish its static render")
	_check_fades(app)
	var city := app.document_state.city
	var before := DocumentState.capture(city.document)
	var engine := app.simulation_state.simulation_engine
	var random_before := [engine.random.state, engine.lfsr_random.state, engine.game_random.state]
	app.preferences.visual_enhancements.pause_freezes = false
	for step in 20:
		app.city_life.process(0.08)
	assert(app.city_life.canvas != null and not app.city_life.figures.is_empty())
	assert(app.city_life.canvas.texture != null and app.city_life.canvas.visible, "Rendering must progress even when every frame advances the cosmetic figures")
	# An empty GPU view must wait for road pixels, retaining existing figures.
	var prior_cache := app.render_caches.region_cache
	var empty_cache := CityRegionCache.new()
	empty_cache.gpu_enabled = true
	var prior_figures := app.city_life.figures.duplicate()
	var prior_random := app.city_life.random.state
	app.render_caches.region_cache = empty_cache
	app.city_life.process(0.0)
	assert(not app.city_life.canvas.visible and app.city_life.figures == prior_figures)
	assert(app.city_life.random.state == prior_random, "An empty map started unnecessary figure work")
	app.render_caches.region_cache = prior_cache
	app.city_life.process(0.0)
	assert(app.city_life.canvas.visible, "Figures must resume when a drawable map returns")
	# A rebuilt coordinate space separates lane collection from publication,
	# but must not wait for another movement tick before showing the new figures.
	app.city_life._geometry_signature.clear()
	app.city_life.process(0.0)
	assert(not app.city_life.canvas.visible)
	app.city_life.process(0.0)
	assert(app.city_life.canvas.visible, "Rebuilt figures did not publish on the next frame")
	_check_lazy_occlusion_resource(app)
	_check_budgeted_preparation(app)
	_check_moving_preparation(app)
	_check_running_cache(app)
	_check_day_emission(app)
	_check_day_light_budget(app)
	await _check_light_publication(app)
	assert(app.asset_state.large_sprites.visual_city_life_traffic)
	app.preferences.visual_enhancements.pause_freezes = true
	app.simulation_state.speed_controller.speed = GameSpeedController.Speed.PAUSED
	var figure: CityLifeController.Figure = app.city_life.figures[0]
	var position := figure.position
	app.city_life.process(1.0)
	assert(figure.position == position, "Pause must freeze figure movement")
	var original_size := app.map_view.size
	app.map_view.size = Vector2(10000, 10000)
	app.city_life.process(0.0)
	assert(not app.asset_state.large_sprites.visual_city_life_traffic and not app.city_life.canvas.visible,
		"A viewport outside the drawing budget must retain classic traffic")
	app.map_view.size = original_size
	app.city_life.process(0.0)
	assert(app.asset_state.large_sprites.visual_city_life_traffic)
	app.preferences.visual_enhancements.life_people_enabled = false
	app.city_life.process(0.0)
	assert(app.city_life.figures.all(func(f: CityLifeController.Figure) -> bool: return not f.walking))
	# Disabling both categories must cancel a partially visited spawn wave.
	app.city_life.figures.clear()
	app.city_life._spawn_cursor = -1
	assert(not app.city_life._spawn(city, app.preferences.visual_enhancements, 1))
	app.preferences.visual_enhancements.life_cars_enabled = false
	app.city_life.process(0.0)
	assert(app.city_life._spawn_cursor == -1)
	assert(not app.asset_state.large_sprites.visual_city_life_traffic and not app.city_life.canvas.visible)
	assert(DocumentState.capture(city.document) == before)
	assert([engine.random.state, engine.lfsr_random.state, engine.game_random.state] == random_before)
	app.queue_free()
	await process_frame


func _check_running_cache(app: CityApplication) -> void:
	if app.render_caches.region_cache == null:
		return
	var canvas := app.city_life.canvas
	var key := Vector3i(-1, -1, 0)
	# Track an existing-cache entry across a traffic-only publication. Geometry
	# invalidation and pixels are exercised by the separate occlusion tests.
	canvas._occluders[key] = []
	app.document_state.city.document.find_chunk("XTRF").mark_mutated()
	app.map_render.refresh_map(false)
	canvas.render(app, app.city_life.figures, app.city_life.sprites)
	assert(canvas._occluders.has(key), "Traffic-density updates discarded unchanged city-life silhouettes")
	var bounds := Rect2i(100, 100, 20, 20)
	canvas._occluder_bounds[key] = bounds
	var changes: Array[Rect2i] = [bounds]
	var unchanged: Array[Rect2i] = []
	app.map_render._invalidate_region_foregrounds(changes, changes, unchanged)
	assert(canvas._occluders.has(key), "Resident camera visibility must retain unchanged figure masks")
	app.map_render._invalidate_region_foregrounds(changes, changes, changes)
	assert(not canvas._occluders.has(key), "Actual resident publications must invalidate figure masks")
	canvas._occluders[key] = []
	app.render_caches.region_cache._layout_generation += 1
	canvas.render(app, app.city_life.figures, app.city_life.sprites)
	assert(not canvas._occluders.has(key), "A replacement region layout must discard old masks")
	app.render_caches.region_cache._layout_generation -= 1


func _check_day_emission(app: CityApplication) -> void:
	var canvas := app.city_life.canvas
	var saved_night := app.visual_environment.night
	app.visual_environment.night = 1.0
	canvas.render(app, app.city_life.figures, app.city_life.sprites)
	assert(canvas.emission != null and canvas._emission_active and canvas.road_layer.visible)
	var texture := canvas.emission_texture
	var pixels := canvas.emission.get_data()
	app.visual_environment.night = 0.0
	canvas.render(app, [], app.city_life.sprites)
	assert(not canvas._emission_active and not canvas.road_layer.visible)
	assert(canvas.emission.get_data() == pixels and canvas.emission_texture == texture,
		"Day rendering must leave the unused emission image and texture alone")
	app.visual_environment.night = 1.0
	canvas.render(app, [], app.city_life.sprites)
	assert(canvas.emission_texture == texture and canvas._emission_active)
	var clear := Image.create(canvas.emission.get_width(), canvas.emission.get_height(), false, Image.FORMAT_RGBA8)
	clear.fill(Color.TRANSPARENT)
	assert(canvas.emission.get_data() == clear.get_data(), "Night reactivation retained stale lamp pixels")
	app.visual_environment.night = saved_night


func _check_fades(app: CityApplication) -> void:
	var city := app.document_state.city
	var life := app.city_life
	var options := app.preferences.visual_enhancements
	options.pause_freezes = false
	options.speed_link = true
	app.simulation_state.speed_controller.speed = GameSpeedController.Speed.AFRICAN_SWALLOW
	life.process(0.0)
	life.figures.clear()
	var tracked: Array[CityLifeController.Figure] = []
	for kind in 4:
		var figure := CityLifeController.Figure.new()
		figure.id = 10000 + kind
		figure.walking = kind == 3
		figure.vehicle_kind = mini(kind, 2)
		figure.tile = Vector2i(64, 61 + kind)
		figure.enter = 0
		figure.exit = 2
		figure.direction = 2
		figure.progress = 0.5
		figure.speed = 0.0
		figure.lifetime = 100.0
		figure.position = CityLifePaths.point(city, figure.tile, 0, 2, 0.5, figure.walking)
		tracked.append(figure)
		life.figures.append(figure)
	for step in 4:
		life.process(0.08)
	for figure in tracked:
		assert(figure.opacity() > 0.3 and figure.opacity() < 0.7,
			"African Swallow must not compress a readable fade-in into one frame")
		assert(is_equal_approx(figure.age, 0.96), "Movement time must retain its selected speed")
	# Frequent density and unrelated building updates must preserve figure identity and opacity.
	var opacity := tracked[0].opacity()
	var traffic := city.document.find_chunk("XTRF")
	var population := city.document.find_chunk("XPOP")
	var traffic_before := traffic.decoded_payload.duplicate()
	var population_before := population.decoded_payload.duplicate()
	for step in 4:
		city.set_building_id(0, 0, 0x74 if step % 2 == 0 else 0)
		traffic.decoded_payload.fill(0 if step % 2 == 0 else 200)
		population.decoded_payload.fill(0 if step % 2 == 0 else 160)
		traffic.mark_mutated()
		population.mark_mutated()
		life.process(0.0)
		for figure in tracked:
			assert(figure in life.figures and not figure.retiring, "A remote update reset valid city-life figures")
			assert(is_equal_approx(figure.opacity(), opacity), "A data refresh restarted a fade")
	traffic.set_decoded_payload(traffic_before)
	population.set_decoded_payload(population_before)
	for step in 5:
		life.process(0.08)
	for figure in tracked:
		assert(figure.opacity() == 1.0)
	# A removed lane fades its occupants only; natural expiry uses the same transition.
	var removed := tracked[0]
	var road_id := city.building_id(removed.tile.x, removed.tile.y)
	city.set_building_id(removed.tile.x, removed.tile.y, 0)
	life.process(0.0)
	assert(removed in life.figures and removed.retiring and removed.opacity() == 1.0)
	assert(not tracked[1].retiring)
	for figure in tracked.slice(1):
		figure.lifetime = figure.age
	life.process(0.08)
	for figure in tracked:
		assert(figure in life.figures and figure.retiring and figure.opacity() > 0.9,
			"Expired cars, trucks, buses and pedestrians must remain visible for their fade-out")
	options.pause_freezes = true
	app.simulation_state.speed_controller.speed = GameSpeedController.Speed.PAUSED
	opacity = removed.opacity()
	life.process(0.5)
	assert(removed.opacity() == opacity, "Pause must freeze the fade when configured")
	app.simulation_state.speed_controller.speed = GameSpeedController.Speed.AFRICAN_SWALLOW
	for step in 5:
		life.process(0.08)
	for figure in tracked:
		assert(figure in life.figures and figure.opacity() > 0.2 and figure.opacity() < 0.6)
	for step in 6:
		life.process(0.08)
	for figure in tracked:
		assert(figure not in life.figures and figure.opacity() == 0.0, "Remove a figure only after its fade ends")
	city.set_building_id(removed.tile.x, removed.tile.y, road_id)
	options.pause_freezes = false
	app.simulation_state.speed_controller.speed = GameSpeedController.Speed.PAUSED
	print("PASS: real-time city-life fades at African Swallow, density/geometry continuity and pause")


static func fixture() -> CityState:
	var city := CityState.from_document(EmptyCityTemplate.create(128))
	for x in range(58, 71):
		for y in range(58, 71):
			var tile := Vector2i(x, y)
			city.set_land_altitude(x, y, 0)
			city.set_terrain_id(x, y, 0)
			if x % 3 == 1 or y % 3 == 1:
				var id := 0x2b if x % 3 == 1 and y % 3 == 1 else (0x1d if x % 3 == 1 else 0x1e)
				city.set_building_id(tile.x, tile.y, id)
	city.document.find_chunk("XTRF").decoded_payload.fill(200)
	city.document.find_chunk("XPOP").decoded_payload.fill(160)
	return city


static func _check_cached_connections(city: CityState) -> void:
	var app := CityApplication.new()
	var life := app.city_life
	var tile := Vector2i(64, 64)
	# Editing the far end of an edge must invalidate both cached lane types.
	for road in [0x1d, 0x1e, 0x1d]:
		city.set_building_id(64, 63, road)
		life._advance(city, 0.08)
		for walking in [false, true]:
			assert(life._connected(city, tile, 0, walking) == (road == 0x1d))
	app.free()


static func _check_paths(city: CityState) -> void:
	assert(CityLifePaths.ports(city, Vector2i(0, 0)) == 0)
	assert(CityLifePaths.ports(city, Vector2i(-1, 64)) == 0)
	var tile := Vector2i(64, 64)
	for direction in 4:
		assert(CityLifePaths.connected(city, tile, direction))
		var next: Vector2i = tile + CityLifePaths.DIRECTIONS[direction]
		for walking in [true, false]:
			var a := CityLifePaths.point(city, tile, (direction + 2) % 4, direction, 1.0, walking)
			var b := CityLifePaths.point(city, next, (direction + 2) % 4, direction, 0.0, walking)
			assert(a.is_equal_approx(b), "Lane endpoints must join without jumps")
	city.set_building_id(64, 63, 0x1e)
	assert(not CityLifePaths.connected(city, tile, 0), "Adjacent roads must have reciprocal ports")
	city.set_building_id(64, 63, 0x1d)
	city.set_land_altitude(64, 63, 2)
	assert(not CityLifePaths.connected(city, tile, 0), "Figures cannot cross an unconnected height step")
	city.set_land_altitude(64, 63, 0)
	city.set_building_id(64, 64, 0x49)
	assert(not CityLifePaths.walkable(city, tile), "No pedestrians on highways")
	city.set_building_id(64, 64, 0x2b)


static func _check_density(city: CityState) -> void:
	var traffic := city.document.find_chunk("XTRF").decoded_payload
	var population := city.document.find_chunk("XPOP").decoded_payload
	assert(CityDataGrid.edge(traffic, 128) == 64 and CityDataGrid.edge(population, 128) == 32)
	for walking in [false, true]:
		assert(CityLifePaths.target(0, 1.0, walking) == 0.0)
		var previous := 0.0
		for density_value in [1, 16, 64, 128, 192, 255]:
			var target := CityLifePaths.target(density_value, 1.0, walking)
			assert(target > previous)
			assert(CityLifePaths.target(density_value, 2.0, walking) > target)
			previous = target
	assert(CityLifePaths.density(city, Vector2i(64, 64), false) == 200)
	assert(CityLifePaths.density(city, Vector2i(64, 64), true) == 160)
	var expanded := city.document.duplicate_document(true)
	expanded.find_chunk("XTRF").decoded_payload = CityDataGrid.expand(traffic, city.map_size)
	expanded.find_chunk("XPOP").decoded_payload = CityDataGrid.expand(population, city.map_size)
	var full := CityState.from_document(expanded)
	assert(CityLifePaths.density(full, Vector2i(64, 64), false) == 200)
	assert(CityLifePaths.density(full, Vector2i(64, 64), true) == 160)
	for sample_city: CityState in [city, full]:
		var grid := CityLifePaths.ActivityGrid.new(sample_city, true)
		for x in [-1, 0, 1, 62, 63, 64, 65, 66, 67, 68, 127, 128]:
			for y in [-1, 0, 63, 64, 67, 68, 127, 128]:
				var expected := 0
				for offset: Vector2i in [Vector2i.ZERO, Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
					var index := CityDataGrid.index(grid.data, 128, x + offset.x, y + offset.y)
					if index >= 0:
						expected = maxi(expected, grid.data[index])
				assert(grid.sample(Vector2i(x, y)) == expected)


static func _check_occlusion() -> void:
	var destination := Image.create(3, 1, false, Image.FORMAT_RGBA8)
	var sprite := Image.create(3, 1, false, Image.FORMAT_RGBA8)
	sprite.fill(Color.RED)
	var mask := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	mask.set_pixel(0, 0, Color.WHITE)
	CityLifeCanvas.stamp(destination, Vector2i.ZERO, sprite, Vector2i.ZERO, [{"origin": Vector2i(1, 0), "image": mask}])
	assert(destination.get_pixel(0, 0) == Color.RED)
	assert(destination.get_pixel(1, 0).a == 0.0)
	assert(destination.get_pixel(2, 0) == Color.RED, "Transparent foreground pixels cannot hide a figure")


static func _check_spacing() -> void:
	var life := CityLifeController.new(CityApplication.new())
	var a := CityLifeController.Figure.new()
	var b := CityLifeController.Figure.new()
	a.enter = 2
	a.exit = 0
	b.enter = 0
	b.exit = 2
	b.position = Vector2(0, 4)
	life.figures = [a, b]
	life._rebuild_buckets()
	assert(not life._crowded(a, Vector2.ZERO, false), "Opposite lanes cannot block each other")
	b.enter = 2
	b.exit = 0
	b.position = Vector2(3, -1.5)
	assert(life._crowded(a, Vector2.ZERO, false), "Cars must yield to a car ahead")
	b.position = Vector2(-3, 1.5)
	assert(not life._crowded(a, Vector2.ZERO, false), "A following car cannot block the leader")
	b.vehicle_kind = CityLifeSprites.Vehicle.BUS
	b.position = Vector2(5, -2.5)
	life._rebuild_buckets()
	assert(life._crowded(a, Vector2.ZERO, false), "A longer vehicle needs more following space")
	life.app.free()
	_check_crowding_search()


static func _check_crowding_search() -> void:
	var life := CityLifeController.new(CityApplication.new())
	var random := RandomNumberGenerator.new()
	random.seed = 17423
	for i in 120:
		var figure := CityLifeController.Figure.new()
		figure.id = i
		figure.walking = i % 4 == 0
		figure.vehicle_kind = i % 3
		figure.enter = i % 4
		figure.exit = (i + 2) % 4
		figure.progress = random.randf()
		figure.position = Vector2(random.randf_range(-32.0, 32.0), random.randf_range(-32.0, 32.0))
		if i % 5 == 0:
			figure.position = Vector2((i % 4 - 2) * 16, (i % 3 - 1) * 16)
		figure.age = figure.lifetime if i % 13 == 0 else 0.0
		life.figures.append(figure)
	life._rebuild_buckets()
	for figure in life.figures:
		for spawning in [false, true]:
			for shift in [Vector2.ZERO, Vector2(7.999, -8.001), Vector2(-0.001, 0.001)]:
				var position: Vector2 = figure.position + shift
				assert(life._crowded(figure, position, spawning) == _all_figure_blockers(life.figures, figure, position, spawning),
					"Bucket bounds must preserve all distance, lane, age and right-of-way decisions, including negative coordinates")
	life.app.free()


static func _all_figure_blockers(figures: Array[CityLifeController.Figure], figure: CityLifeController.Figure, position: Vector2, spawning: bool) -> bool:
	# Independent exhaustive search: no buckets or search-radius shortcut.
	var heading := figure.heading()
	var world := CityLifePaths.forward(heading)
	var forward := Vector2((world.x - world.y) * 16, (world.x + world.y) * 8)
	for other in figures:
		if other == figure or other.walking != figure.walking or other.age >= other.lifetime:
			continue
		var spacing := 3.0 if spawning or figure.walking else 5.0
		if not figure.walking:
			spacing += figure.extra_spacing() + other.extra_spacing()
		var difference := other.position - position
		if difference.length_squared() >= spacing * spacing:
			continue
		if not spawning:
			if CityLifePaths.opposite(heading) == other.heading():
				continue
			if heading == other.heading() and difference.dot(forward) <= 0.0:
				continue
			if heading != other.heading() and figure.id < other.id:
				continue
		return true
	return false


static func _check_vehicle_mix() -> void:
	var city := fixture()
	var app := CityApplication.new()
	var life := app.city_life
	var near := Vector2i(64, 64)
	life._refresh_bus_area(city)
	var trucks := 0
	for sample in 2000:
		var kind := life._vehicle_kind(near)
		assert(kind != CityLifeSprites.Vehicle.BUS, "No bus may appear without a nearby station")
		trucks += int(kind == CityLifeSprites.Vehicle.TRUCK)
	assert(trucks > 0 and trucks < 200, "Trucks must remain a small part of traffic")
	city.set_building_id(62, 62, BuildingTileIds.BUS_DEPOT)
	life._refresh_bus_area(city)
	assert(life._bus_tiles.has(near))
	assert(life._bus_tiles.has(Vector2i(62, 70)), "Roads at the station radius boundary are eligible")
	assert(not life._bus_tiles.has(Vector2i(70, 70)), "Distant roads cannot show local buses")
	var buses := 0
	for sample in 2000:
		buses += int(life._vehicle_kind(near) == CityLifeSprites.Vehicle.BUS)
		assert(life._vehicle_kind(Vector2i(70, 70)) != CityLifeSprites.Vehicle.BUS)
	assert(buses > 0 and buses < 120, "Buses must remain rarer than ordinary cars")
	# A local bus must turn or retire before it leaves the station area.
	var bus := CityLifeController.Figure.new()
	bus.vehicle_kind = CityLifeSprites.Vehicle.BUS
	bus.tile = Vector2i(62, 70)
	bus.enter = 0
	assert(life._exit(city, bus) == -1)
	life._viewport = Rect2i(0, 0, 5000, 4000)
	life._collect_tiles(city)
	var before := DocumentState.capture(city.document)
	var options := VisualEnhancementOptions.normalize({})
	var spawned_bus := false
	var spawned_truck := false
	for step in 100:
		life.figures.clear()
		life._spawn(city, options)
		for figure in life.figures:
			if figure.walking:
				assert(figure.vehicle_kind == CityLifeSprites.Vehicle.CAR)
				continue
			if figure.vehicle_kind == CityLifeSprites.Vehicle.BUS:
				spawned_bus = true
				assert(life._bus_tiles.has(figure.tile))
				for tick in 60:
					life._advance(city, 0.08)
					assert(life._bus_tiles.has(figure.tile), "A bus left its station neighborhood")
			spawned_truck = spawned_truck or figure.vehicle_kind == CityLifeSprites.Vehicle.TRUCK
	assert(spawned_bus and spawned_truck, "Density-driven traffic must include both rare vehicle types")
	assert(DocumentState.capture(city.document) == before, "Vehicle diversity cannot alter saved city data")
	city.set_building_id(62, 62, 0)
	life._refresh_bus_area(city)
	assert(life._bus_tiles.is_empty(), "Removing a station must invalidate its display area")
	city.set_building_id(0, 0, BuildingTileIds.BUS_DEPOT)
	life._refresh_bus_area(city)
	assert(life._bus_tiles.is_empty(), "An isolated boundary station does not create traffic on distant roads")
	var sprites := CityLifeSprites.new()
	for direction in 4:
		var car := sprites.sprite(false, 0, direction, 0)
		for kind in [CityLifeSprites.Vehicle.TRUCK, CityLifeSprites.Vehicle.BUS]:
			var image := sprites.sprite(false, 0, direction, 0, kind)
			assert(image.get_width() > car.get_width() and not image.is_invisible())
			assert(image == sprites.sprite(false, 0, direction, 1, kind), "Vehicle artwork must share its cache")
	app.free()


static func _check_network_sections() -> void:
	var city := CityState.from_document(EmptyCityTemplate.create(128))
	var tile := Vector2i(64, 64)
	# Every surface that previously received a car-pattern overlay has a lane.
	for id in range(BuildingTileIds.ROAD_STRAIGHT_1, BuildingTileIds.REINFORCED_HIGHWAY_BRIDGE + 1):
		var variant: int = IsometricConstants.TRAFFIC_TILE_VARIANTS[id - BuildingTileIds.ROAD_STRAIGHT_1]
		if variant == 0:
			continue
		city.set_building_id(64, 64, id)
		if id >= BuildingTileIds.HIGHWAY_CURVE_1 and id <= BuildingTileIds.HIGHWAY_CURVE_4:
			var occupied := 0
			for corner in [0x10, 0x20, 0x40, 0x80]:
				city.set_building_corners(64, 64, corner)
				if CityLifePaths.ports(city, tile) > 0:
					occupied += 1
			assert(occupied == 3, "A composite curve has three occupied footprint cells")
		else:
			assert(CityLifePaths.ports(city, tile) > 0, "Missing individual lanes for tile %02x" % id)
	city.set_building_corners(64, 64, 0)
	city.set_building_id(64, 64, BuildingTileIds.ROAD_STRAIGHT_1)
	for terrain in [0, 1, 2, 3, 4]:
		city.document.find_chunk("XTER").decoded_payload[64 * 128 + 64] = terrain
		for enter in 4:
			var exit := (enter + 2) % 4
			var shear := CityLifePaths.sprite_shear(city, tile, enter, exit)
			var start := CityLifePaths.point(city, tile, enter, exit, 0.0, false)
			var finish := CityLifePaths.point(city, tile, enter, exit, 1.0, false)
			var rise := CityLifePaths.edge_height(city, tile, exit) - CityLifePaths.edge_height(city, tile, enter)
			assert(is_equal_approx(shear * (finish.x - start.x), -12.0 * rise), "Vehicle baseline must follow the road rise")
			assert(is_equal_approx(shear, CityLifePaths.sprite_shear(city, tile, exit, enter)), "Opposite traffic follows the same incline")
	city.document.find_chunk("XTER").decoded_payload[64 * 128 + 64] = 0
	for flipped in [false, true]:
		city.set_tile_flag(64, 64, Sc2TileFlags.FLIPPED, flipped)
		for id in range(BuildingTileIds.SUSPENSION_BRIDGE_1, BuildingTileIds.RAISING_BRIDGE_CLOSED + 1):
			city.set_building_id(64, 64, id)
			city.set_tile_flag(64, 64, Sc2TileFlags.WATER, true)
			city.set_water_altitude(64, 64, 3)
			assert(CityLifePaths.ports(city, tile) == (10 if flipped else 5))
			assert(CityLifePaths.edge_height(city, tile, 0) == 4.0)
			assert(CityLifePaths.walkable(city, tile))
		city.set_tile_flag(64, 64, Sc2TileFlags.WATER, false)
		for id in range(BuildingTileIds.HIGHWAY_ONRAMP_1, BuildingTileIds.HIGHWAY_ONRAMP_4 + 1):
			city.set_building_id(64, 64, id)
			var high := CityLifePaths.ramp_highway_direction(city, tile)
			var road := CityLifePaths.ramp_road_direction(city, tile)
			assert(CityLifePaths.edge_height(city, tile, high) == 1.0)
			assert(CityLifePaths.edge_height(city, tile, road) == 0.0)
			assert(not CityLifePaths.walkable(city, tile))
			var highway_tile: Vector2i = tile + CityLifePaths.DIRECTIONS[high]
			var road_tile: Vector2i = tile + CityLifePaths.DIRECTIONS[road]
			city.set_building_id(highway_tile.x, highway_tile.y, 0x49 if high % 2 == 0 else 0x4a)
			city.set_building_id(road_tile.x, road_tile.y, 0x1d if road % 2 == 0 else 0x1e)
			for direction in [high, road]:
				assert(CityLifePaths.connected(city, tile, direction))
				var next: Vector2i = tile + CityLifePaths.DIRECTIONS[direction]
				var endpoint := CityLifePaths.point(city, tile, road if direction == high else high, direction, 1.0, false)
				var startpoint := CityLifePaths.point(city, next, (direction + 2) % 4, direction, 0.0, false)
				assert(endpoint.is_equal_approx(startpoint), "Ramp endpoints must meet both road levels without jumps")
	# Real composite curves have one inside bend and one three-cell outside bend.
	for shape in 4:
		var id := BuildingTileIds.HIGHWAY_CURVE_1 + shape
		for y in 2:
			for x in 2:
				city.set_building_id(64 + x, 64 + y, id)
				city.set_tile_flag(64 + x, 64 + y, Sc2TileFlags.FLIPPED, false)
				city.set_building_corners(64 + x, 64 + y, [[0x10, 0x20], [0x80, 0x40]][y][x])
		for y in 2:
			for x in 2:
				var current := Vector2i(64 + x, 64 + y)
				assert(CityLifePaths.section_origin(city, current) == tile)
				for direction in 4:
					var next: Vector2i = current + CityLifePaths.DIRECTIONS[direction]
					if next.x < 64 or next.x > 65 or next.y < 64 or next.y > 65:
						continue
					if CityLifePaths.ports(city, current) & (1 << direction):
						assert(CityLifePaths.connected(city, current, direction), "Composite bend lanes must be reciprocal")
	city.set_building_id(64, 64, BuildingTileIds.HIGHWAY_ROAD_CROSSING_1)
	assert(CityLifePaths.edge_height(city, tile, 0) == 1.0 and CityLifePaths.edge_height(city, tile, 1) == 0.0)
	assert(not CityLifePaths.can_turn(city, tile, 0, 1), "Crossings must not connect a road directly to its overhead highway")
	var source := Image.create(3, 30, false, Image.FORMAT_RGBA8)
	source.fill(Color.WHITE)
	var deck := CityLifeCanvas.deck_foreground(source, Vector2i.ZERO, Vector2(1, 20), 0.5)
	assert(deck.get_pixel(1, 10).a == 1.0 and deck.get_pixel(1, 20).a == 0.0,
		"Towers must remain foreground while the deck beneath a car is removed")
	assert(source.get_pixel(1, 20) == Color.WHITE)


func _check_budgeted_preparation(app: CityApplication) -> void:
	var canvas := app.city_life.canvas
	var figures := app.city_life.figures
	var sprites := app.city_life.sprites
	assert(canvas.render(app, figures, sprites))
	var expected := canvas.image.get_data()
	canvas._occlusion_signature.clear()
	var completed := false
	var deferred_frames := 0
	for step in figures.size() * 4 + 64:
		completed = canvas.render(app, figures, sprites, 1)
		if completed:
			break
		deferred_frames += 1
		assert(canvas.image.get_data() == expected, "Cold preparation must preserve the previous complete draw")
	assert(deferred_frames > 0 and completed, "Budgeted preparation must defer cold work and eventually publish")
	assert(canvas.image.get_data() == expected, "Budgeting must not remove figures or change their pixels")


func _check_moving_preparation(app: CityApplication) -> void:
	var canvas := CityLifeCanvas.new()
	canvas.gpu_enabled = true
	root.add_child(canvas)
	var saved_night := app.visual_environment.night
	app.visual_environment.night = 1.0
	var figures: Array[CityLifeController.Figure] = []
	var sampled: Dictionary[int, Vector2] = {}
	for source: CityLifeController.Figure in app.city_life.figures:
		var figure := CityLifeController.Figure.new()
		figure.copy_render_pose(source)
		figures.append(figure)
		sampled[figure.id] = figure.position
	assert(not figures.is_empty())
	var published := false
	for step in figures.size() * 4 + 64:
		if canvas.render(app, figures, app.city_life.sprites, 1):
			published = true
			break
		for figure in figures:
			figure.position.x += 0.25
	assert(published and not canvas.has_pending_poses(), "Moving actors must finish a cold sample under a one-microsecond budget")
	assert(not canvas._entries.is_empty())
	for index in canvas._entries.size():
		var entry := canvas._entries[index]
		assert(entry.figure.position == sampled[entry.figure.id], "One draw mixed input positions from different simulation ticks")
		var lane := Vector3i(entry.figure.tile.x, entry.figure.tile.y, entry.figure.enter % 2)
		if entry.occluders.is_empty():
			assert(canvas.gpu._mask_layers[index] == -1, "An empty silhouette must not bind a mask")
			assert(canvas.gpu._mask_origins[index] == Vector2.ZERO)
		else:
			var origin: Vector2i = canvas.gpu.cropped[lane].origin
			assert(canvas.gpu._mask_layers[index] == canvas.gpu.cropped[lane].slot)
			assert(canvas.gpu._mask_origins[index] == Vector2(origin))
			assert(origin == entry.mask_origin, "A staged silhouette lost its world-space origin")
	for figure in figures:
		if not figure.walking:
			assert((canvas.road_layer as CityLifeHeadlights).slots.has(figure.id), "A prepared car lost its headlight slot")
	assert(canvas.render(app, figures, app.city_life.sprites))
	for entry in canvas._entries:
		assert(entry.figure.position != sampled[entry.figure.id], "A new sample must use the live position")
	app.visual_environment.night = saved_night
	canvas.free()


func _check_lazy_occlusion_resource(app: CityApplication) -> void:
	var archive := app.asset_state.large_sprites
	var image_only := app.moving_sprites.dynamic_sprite_resource(archive, 1001, true, 1, 3, true)
	assert(image_only != null and image_only.image != null and image_only.texture == null)
	var pixels := image_only.image.get_data()
	var drawable := app.moving_sprites.dynamic_sprite_resource(archive, 1001, true, 1, 3)
	assert(drawable == image_only and drawable.texture != null and drawable.index_texture == drawable.texture)
	assert(drawable.image.get_data() == pixels and drawable.texture.get_image().get_data() == pixels,
		"A mask-only cache hit must become drawable without changing its pixels or flip")


static func _check_sloped_atlas() -> void:
	var sprite := Image.create(5, 3, false, Image.FORMAT_RGBA8)
	sprite.set_pixel(0, 2, Color.RED)
	sprite.set_pixel(2, 2, Color.GREEN)
	sprite.set_pixel(4, 2, Color.BLUE)
	var lamps := Image.create(5, 3, false, Image.FORMAT_RGBA8)
	lamps.set_pixel(0, 2, Color.WHITE)
	var foreground := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	foreground.fill(Color.WHITE)
	var atlas := CityLifeAtlas.new()
	var entries: Array[Dictionary] = [{"sprite": sprite, "lamps": lamps, "origin": Vector2i(20, 20),
		"shear": 1.0, "opacity": 1.0, "occluders": [{"image": foreground, "origin": Vector2i(24, 24)}]}]
	atlas.compose(Rect2i(0, 0, 64, 64), entries, true)
	assert(atlas.image.get_pixel(20, 20) == Color.RED, "The rear wheel must rise with the road")
	assert(atlas.image.get_pixel(22, 22) == Color.GREEN, "The center anchor must stay on its route")
	assert(atlas.image.get_pixel(24, 24).a == 0.0, "Foreground masks must still cover inclined vehicles")
	assert(atlas.emission.get_pixel(20, 20).a > 0.0, "Headlights must tilt with the artwork")
	assert(sprite.get_pixel(0, 2) == Color.RED and sprite.get_size() == Vector2i(5, 3), "Tilting must not modify shared source artwork")


func _check_day_light_budget(app: CityApplication) -> void:
	var canvas := CityLifeCanvas.new()
	canvas.gpu_enabled = true
	root.add_child(canvas)
	var saved_night := app.visual_environment.night
	app.visual_environment.night = 0.0
	assert(canvas.render(app, [], app.city_life.sprites))
	var headlights := canvas.road_layer as CityLifeHeadlights
	headlights._add_group()
	var figures: Array = []
	for i in 40:
		var figure := CityLifeController.Figure.new()
		figure.id = i + 10000
		figure.tile = Vector2i(64, 64)
		figure.enter = 0
		figure.exit = 2
		figure.direction = 2
		figures.append(figure)
	var uploaded := 0
	var receiver_bytes := 96 * 96 * 16
	var max_transfers := ceili(float(CityLifeHeadlights.PREPARE_UPLOAD_BYTES) / receiver_bytes)
	for step in 12:
		canvas.prepare_lights(app, figures, 1000000)
		var ready := headlights.images.size() - headlights.images.count(null)
		assert(ready - uploaded <= max_transfers, "Day preparation must cap transferred bytes even when its CPU budget has room")
		uploaded = ready
		if uploaded == figures.size():
			break
	assert(uploaded == figures.size(), "Bounded preparation must progress past the warm prefix")
	assert(not headlights._published and not headlights._pending_upload,
		"Day preparation must not publish visible light geometry")
	app.visual_environment.night = saved_night
	canvas.free()


func _check_light_publication(app: CityApplication) -> void:
	var canvas := CityLifeCanvas.new()
	canvas.gpu_enabled = true
	root.add_child(canvas)
	var saved_night := app.visual_environment.night
	var saved_smoothing: bool = app.preferences.visual_enhancements.traffic_vehicles_enabled
	app.preferences.visual_enhancements.traffic_vehicles_enabled = true
	app.visual_environment.night = 1.0
	canvas.interpolation = 0.0
	assert(canvas.render(app, app.city_life.figures, app.city_life.sprites))
	var headlights := canvas.road_layer as CityLifeHeadlights
	assert(headlights._pending_upload and not headlights._published, "The first smoothed light batch must leave the body publication frame")
	canvas.sync_view(app)
	assert(headlights._pending_upload, "Same-frame view synchronization cannot flush the staged first batch")
	await process_frame
	canvas.sync_view(app)
	assert(not headlights._pending_upload and headlights._published, "First lights must be complete on the next presentation frame")
	app.preferences.visual_enhancements.traffic_vehicles_enabled = false
	assert(canvas.render(app, app.city_life.figures, app.city_life.sprites))
	assert(not headlights._pending_upload, "Unsmoothed vehicles and headlights must publish together")
	app.preferences.visual_enhancements.traffic_vehicles_enabled = true
	canvas.interpolation = 1.0
	assert(canvas.render(app, app.city_life.figures, app.city_life.sprites))
	assert(not headlights._pending_upload, "Paused endpoint publication cannot delay the lights")
	canvas.interpolation = 0.0
	assert(canvas.render(app, app.city_life.figures, app.city_life.sprites))
	assert(headlights._pending_upload, "Interpolated GPU bodies leave the next frame for light uploads")
	app.preferences.visual_enhancements.traffic_vehicles_enabled = saved_smoothing
	app.visual_environment.night = saved_night
	canvas.free()
