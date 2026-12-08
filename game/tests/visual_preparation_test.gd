extends SceneTree

const DocumentState = preload("res://tests/support/document_state.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	# Exercise the production GPU region banks even under a headless test host.
	OS.set_environment("OPENSC2K_CITY_RENDERER", "gpu")
	OS.set_environment("OPENSC2K_GRAPHICS_PACK", ProjectSettings.globalize_path("res://../ext/graphics"))
	OS.set_environment("OPENSC2K_DATA_PACK", ProjectSettings.globalize_path("res://../ext/data"))
	OS.set_environment("OPENSC2K_ASSET_SOURCE", "folder")
	var main := (load("res://main.tscn") as PackedScene).instantiate() as CityApplication
	root.add_child(main)
	await process_frame
	main.set_process(false)
	main.main_menu.city_background.set_process(false)
	var fixture := load("res://tests/city_life_test.gd").fixture() as CityState
	for y in range(12, 20):
		fixture.set_building_id(12, y, BuildingTileIds.ROAD_STRAIGHT_1)
	assert(main.city_session.activate_document(fixture.document))
	main.preferences.visual_enhancements = VisualEnhancementOptions.normalize({"day_mode": 1, "day_hour": 0.0, "detail_lights_min_zoom": 0})
	main.visual_environment.configure()
	var city := main.document_state.city
	main.frame.select_speed(GameSpeedController.Speed.PAUSED)
	var before := DocumentState.capture(city.document)
	var engine := main.simulation_state.simulation_engine
	var random_before := [engine.random.state, engine.lfsr_random.state, engine.game_random.state]
	var prepare := main.visual_preparation
	main.preferences.use_classic_zoom_graphics = true
	main.preferences.zoom_graphics = [0, 1, 2, 2, 2, 2]
	assert(prepare.required_variants() == [0, 3, 5], "Preload only the variants reachable at configured zooms")
	assert(prepare.required_light_views() == [0, 1, 2])
	main.preferences.visual_enhancements.detail_lights_min_zoom = 2
	assert(prepare.required_light_views() == [1, 2], "Do not prepare lights in graphics sizes below the lighting threshold")
	main.preferences.visual_enhancements.night_ground = 0.0
	assert(prepare.required_light_views().is_empty())
	main.preferences.visual_enhancements.night_ground = 45.0
	main.preferences.visual_enhancements.detail_lights_min_zoom = 0
	main.preferences.zoom_graphics = [1, 2, 2, 2, 2, 2]
	assert(prepare.required_variants() == [0, 2, 5])
	main.preferences.visual_enhancements.life_cars_enabled = false
	assert(prepare.required_variants() == [0, 2, 4])
	main.preferences.visual_enhancements.life_cars_enabled = true
	main.asset_state.large_sprites.visual_tree_shadows_enabled = false
	for view in 3:
		var original := main.static_render.original_archive_for_view(view)
		var id := view * 500 + 112
		original.visual_registration[id] = Vector3i(original.find_sprite(id).width, 0, 0)
		original.parcel_styles[id] = PackedInt64Array([0x077300ff, 2])
	assert(not prepare.process())
	for index in prepare.VARIANTS:
		var original := main.static_render.original_archive_for_view(index / 2)
		assert(is_same(prepare.archives[index].visual_registration, original.visual_registration), "Preparation dropped pack canvas registration")
		assert(is_same(prepare.archives[index].parcel_styles, original.parcel_styles), "Preparation dropped pack parcel metadata")
		assert(prepare.archives[index].visual_tree_shadows_enabled == original.visual_tree_shadows_enabled)
	assert(prepare.busy and not main.frame._simulation_suspended())
	assert(prepare.owns(main.render_caches.region_cache), "Visible renderer must use the preparation bank before preload completes")
	assert(main.static_render.sprite_archive_for_view(main.static_render.city_view_size()) == prepare.archive_for_view(main.static_render.city_view_size()),
		"Visible renderer decoded a separate archive during preparation")
	assert(main.city_dialogs.visual_preparation_progress.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	var strip := main.city_dialogs.visual_preparation_progress
	strip.show_progress("Lighting", "Scanning streets", strip.bar.value)
	assert(strip.title_label.text.contains("Scanning streets"), "Bottom progress strip exposes the work being done")
	for window_size in [Vector2i(1280, 800), Vector2i(1024, 720)]:
		root.size = window_size
		await process_frame
		await process_frame
		var panel := main.city_dialogs.visual_preparation_progress.get_node("Center/Panel") as Control
		assert(panel.get_global_rect().end.y <= main.city_status_bar.get_global_rect().position.y,
			"Background progress covers the status bar")
	main.frame.select_speed(GameSpeedController.Speed.PAUSED)
	var edited_during_load := false
	var continuous_repaints := 0
	var progress := 0.0
	var started := Time.get_ticks_msec()
	while not prepare.ready:
		if prepare.stage == 0 and prepare.banks[0].covered():
			# Keep publishing traffic generations while lights are prepared.
			# Waiting for every region to match the latest generation starves this.
			continuous_repaints += 1
			var repaint := city.document.find_chunk("XTRF")
			var repaint_payload := repaint.decoded_payload.duplicate()
			repaint_payload.fill(255 if continuous_repaints % 2 else 0)
			assert(repaint.set_decoded_payload(repaint_payload, true))
			before = DocumentState.capture(city.document)
			main.map_render.refresh_map(false)
		if prepare.stage > 0 and not edited_during_load:
			edited_during_load = true
			city.set_building_id(12, 17, BuildingTileIds.EMPTY)
			before = DocumentState.capture(city.document)
			var retained := prepare.banks[0]
			for zoom in [0.25, 0.5]:
				main.map_view.zoom_factor = zoom
				main.camera_input.on_city_zoom_changed(roundi(zoom * 100))
				assert(main.render_caches.region_cache == prepare.selected_cache(main.static_render.city_view_size()), "Loading zoom used a disposable cache")
			main.map_render.refresh_map(false)
			assert(prepare.busy and prepare.banks[0] == retained, "Zoom restarted background preparation")
		main.frame.process(0.016)
		assert(prepare.preparing_view == -1 and prepare.preparing_traffic == -1, "Background context leaked into the visible renderer")
		assert(prepare.failure.is_empty())
		var value := main.city_dialogs.visual_preparation_progress.bar.value
		assert(value >= progress, "Preparation progress moved backwards")
		if prepare.busy and prepare.lighting_started:
			var graphics_complete := (prepare.stage + prepare.GRAPHICS_FRACTION) / prepare.total
			assert(value >= graphics_complete, "Lighting discovery must report that the graphics stage finished")
		progress = value
		assert(Time.get_ticks_msec() - started < 60000, "City preparation did not finish")
		await process_frame
	assert(edited_during_load and continuous_repaints > 0)
	for archive in prepare.archives:
		assert(archive.visual_nature_enabled and archive.visual_terrain_enabled, "Prepared view dropped nature options")
		assert(not archive.visual_nature.is_empty(), "Prepared view dropped nature artwork")
		assert(not archive.visual_nature_masks.is_empty(), "Prepared view dropped nature masks")
	await _settle(main)
	assert(not prepare.busy and not main.city_dialogs.visual_preparation_progress.visible)
	assert(DocumentState.capture(city.document) == before, "Precache advanced or edited the city")
	assert([engine.random.state, engine.lfsr_random.state, engine.game_random.state] == random_before)
	for index in prepare.banks.size():
		if index not in prepare.stages:
			assert(prepare.banks[index].entries.is_empty(), "Initial preparation built an unused variant")
	# Selecting already warm graphics must not close banks or cancel their work.
	var retained_banks := prepare.banks.duplicate()
	var retained_archives := prepare.archives.duplicate()
	main.preferences.visual_enhancements.detail_lights_min_zoom = 2
	prepare.prepared_light_views.clear()
	await _finish_preparation(main)
	assert(prepare.prepared_light_views.keys() == [2], "Skipped light views must remain available for later preparation")
	main.preferences.visual_enhancements.detail_lights_min_zoom = 0
	await _finish_preparation(main)
	assert(prepare.prepared_light_views.size() == 3, "Changing the threshold must warm newly reachable lights")
	assert(prepare.banks == retained_banks and prepare.archives == retained_archives)
	main.preferences.zoom_graphics = [2, 2, 2, 2, 2, 2]
	await _finish_preparation(main)
	main.preferences.zoom_graphics = [1, 2, 2, 2, 2, 2]
	await _finish_preparation(main)
	assert(prepare.banks == retained_banks and prepare.archives == retained_archives,
		"A zoom assignment rebuilt unchanged graphics variants")
	main.preferences.visual_enhancements.life_cars_enabled = false
	await _finish_preparation(main)
	assert(prepare.banks == retained_banks and prepare.archives == retained_archives, "Traffic choice destroyed reusable banks")
	main.preferences.visual_enhancements.life_cars_enabled = true
	await _finish_preparation(main)
	assert(prepare.banks == retained_banks and prepare.archives == retained_archives, "Returning to traffic rebuilt warm banks")
	await _settle(main)
	main.frame.select_speed(GameSpeedController.Speed.PAUSED)
	var lights := main.visual_environment.night_lighting
	var snapshots := {}
	for view in 3:
		var ground := lights.ground_views[view]
		assert(ground.cache.has(Vector2i(12, 18)), "Offscreen streets were not prepared")
		assert(ground.cache.has(Vector2i(64, 64)))
		snapshots[view] = ground.cache.duplicate()
	for index in prepare.banks.size():
		var cache := prepare.banks[index]
		assert(index not in prepare.stages or cache.prefetch_ready())
	main.preferences.zoom_graphics = [1, 2, 2, 2, 2, 2]
	for zoom in [0.25, 0.1, 0.5, 0.25]:
		main.map_view.zoom_factor = zoom
		main.camera_input.on_city_zoom_changed(roundi(zoom * 100))
		main.map_view.center_on_tile(Vector2i(12, 18))
		var expected_bank := main.static_render.city_view_size() * 2 + int(zoom >= 0.5)
		assert(main.render_caches.region_cache == prepare.banks[expected_bank],
			"Zoom selected last frame's traffic bank before the next frame")
		assert(main.render_caches.region_cache.ready(), "Immediate zoom selected an unprepared bank")
		main.frame.process(0.016)
		var view := main.static_render.city_view_size()
		assert(main.render_caches.region_cache.ready(), "Zoom exposed a cold region")
		assert(lights.ground.pending.is_empty(), "A camera-only change scheduled light work")
		for tile in snapshots[view]:
			assert(is_same(snapshots[view][tile], lights.ground.cache[tile]), "Zoom rebuilt prepared lights")
		assert(main.visual_environment.clouds.layer != null)
		assert(lights.ground.get_index() < main.visual_environment.clouds.layer.get_index())
		assert(lights.output.get_index() < main.visual_environment.clouds.layer.get_index())
	# Finish camera alignment in hidden variants before isolating traffic work.
	for view in 3:
		prepare.light_rescan[view] = true
	await _settle(main)
	# Traffic repaints must not rediscover every road in each prepared variant.
	# The first update may align a hidden receiver's viewport after the zooms.
	for density in [64, 255]:
		var collections := []
		for view in 3:
			collections.append(lights.ground_views[view].collection)
		var traffic := city.document.find_chunk("XTRF")
		var payload := traffic.decoded_payload.duplicate()
		payload.fill(density)
		assert(traffic.set_decoded_payload(payload, true))
		main.map_render.refresh_map(false)
		await _settle(main)
		if density == 255:
			for view in 3:
				assert(lights.ground_views[view].collection == collections[view], "Traffic triggered a road discovery scan")
	# An edit outside the current camera must reach every retained variant.
	var before_building := city.building_id(64, 64)
	city.set_building_id(64, 64, BuildingTileIds.EMPTY)
	var added := Vector2i(100, 100)
	for view in 3:
		assert(not lights.ground_views[view].cache.has(added))
	city.set_building_id(added.x, added.y, BuildingTileIds.ROAD_CROSSROADS)
	assert(prepare.banks[0].source_payloads["XBLD"][64 * 128 + 64] == before_building, "Native edit mutated the cached before-image")
	main.map_render.refresh_map(false)
	await _settle(main)
	for view in 3:
		var ground := lights.ground_views[view]
		assert(ground.cache[Vector2i(64, 64)].texture.get_image().is_invisible(), "Removed street retained its light")
		assert(ground.cache.has(added) and not ground.cache[added].texture.get_image().is_invisible(), "New offscreen street was not prepared")
		assert(is_same(snapshots[view][Vector2i(12, 18)], ground.cache[Vector2i(12, 18)]), "Local edit rebuilt a distant light")
	# Memory pressure may retire hidden banks, but must keep the active view.
	var active_cache := main.render_caches.region_cache
	prepare._trim_banks(0)
	assert(active_cache.ready() and not active_cache.entries.is_empty())
	assert(not prepare.evicted_banks.is_empty())
	var retired: int = prepare.evicted_banks.keys()[0]
	prepare.preparing_traffic = retired % 2
	assert(prepare.selected_cache(retired / 2) == prepare.banks[retired])
	prepare.preparing_traffic = -1
	prepare._configure(retired)
	var restored := prepare.banks[retired]
	restored.update_viewport(main.map_view.visible_source_rect())
	var restore_started := Time.get_ticks_msec()
	while not restored.covered():
		prepare.work_budget.begin_frame(0.016)
		restored.tick()
		await process_frame
		assert(Time.get_ticks_msec() - restore_started < 10000, "Retired bank did not reload")
	var old_layout := prepare._layout()
	main.asset_state.large_sprites.visual_nature_enabled = false
	assert(prepare._layout() != old_layout, "Nature switch retained stale prepared views")
	main.asset_state.large_sprites.visual_nature_enabled = true
	# A layout change after completion must attach a live renderer immediately.
	main.view_state.surface_visibility.trees = not main.view_state.surface_visibility.trees
	prepare.process()
	assert(prepare.busy and not main.frame._simulation_suspended())
	assert(main.render_caches.region_cache != null or main.static_render_state.pending
		or main.static_render_state.task != null or main.render_caches.static_city_image != null)
	# Large cities prepare a camera-sized working set instead of all map regions.
	var large := CityState.from_document(EmptyCityTemplate.create(512))
	large.set_building_id(256, 256, BuildingTileIds.ROAD_CROSSROADS)
	large.set_building_id(10, 10, BuildingTileIds.ROAD_CROSSROADS)
	assert(main.city_session.activate_document(large.document))
	main.map_view.zoom_factor = 1.0
	main.map_view.center_on_tile(Vector2i(256, 256))
	prepare.process()
	assert(not prepare._prepare_whole_city())
	prepare.work_budget.begin_frame(0.016)
	main.frame.process(0.016)
	for index in prepare.stages:
		prepare._configure(index)
		var bank := prepare.banks[index]
		bank.update_viewport(main.map_view.visible_source_rect())
		var whole := ceili(float(bank.native_size.x) / bank.region_edge) * ceili(float(bank.native_size.y) / bank.region_edge)
		assert(not bank.prepare_entire_city and bank.wanted.size() * 4 < whole,
			"Large-city startup queued the entire map")
	await _finish_preparation(main)
	for ground in main.visual_environment.night_lighting.ground_views.values():
		assert(not ground.discovery_active and not ground.resident,
			"Large-city lighting started a city-wide discovery")
		assert(not ground.cache.has(Vector2i(10, 10)), "Large-city preparation built distant lights")
	# Teardown cancels in-flight workers; a replacement document cannot inherit banks.
	var old_banks := prepare.banks.duplicate()
	assert(main.city_session.activate_document(EmptyCityTemplate.create(128)))
	assert(prepare.banks.is_empty())
	for cache in old_banks:
		assert(cache.entries.is_empty() and cache.gpu_workers.is_empty())
	prepare.process()
	main.frame.select_speed(GameSpeedController.Speed.CHEETAH)
	var ticks := main.palette_clock.cycle_ticks
	main.frame.process(0.25)
	assert(prepare.busy and not main.frame._simulation_suspended())
	assert(main.palette_clock.cycle_ticks > ticks, "Background preload froze the game frame")
	prepare.reset()
	assert(not prepare.busy and prepare.preparing_view == -1 and prepare.archives.is_empty())
	var region := RegionCampaign.new()
	var regional_document: Sc2File = Sc2xDocument.from_legacy(main.document_state.current_document).document
	assert(region.initialize_at(regional_document, 2, 17, "local", Vector2i.ZERO).is_empty())
	main.regions.campaign = region
	prepare.process()
	assert(prepare.stages == [prepare._index(main.static_render.city_view_size())], "Regional entry must not wait for unused zoom banks")
	await _finish_preparation(main)
	main.map_view.zoom_factor = 0.25
	main.camera_input.on_city_zoom_changed(25)
	prepare.process()
	await _finish_preparation(main)
	assert(prepare.banks[prepare._index(main.static_render.city_view_size())].prefetch_covered(), "A new regional zoom must prepare its own bank")
	prepare.reset()
	main.queue_free()
	await process_frame
	print("PASS: full-city visual preparation, all zoom variants, cloud order, edits and zoom during background loading, playable frames and cancellation")
	quit()


func _finish_preparation(main: CityApplication) -> void:
	var started := Time.get_ticks_msec()
	while true:
		main.frame.process(0.016)
		assert(Time.get_ticks_msec() - started < 60000)
		if main.visual_preparation.ready:
			return
		await process_frame


func _settle(main: CityApplication) -> void:
	var started := Time.get_ticks_msec()
	while true:
		main.frame.process(0.016)
		var complete := main.visual_preparation.light_rescan.is_empty()
		for index in main.visual_preparation.stages:
			complete = complete and main.visual_preparation.banks[index].prefetch_ready()
		for ground in main.visual_environment.night_lighting.ground_views.values():
			complete = complete and ground.pending.is_empty()
		if complete:
			return
		assert(Time.get_ticks_msec() - started < 60000, "Hidden variants did not receive a city edit")
		await process_frame
