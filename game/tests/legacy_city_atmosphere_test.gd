extends SceneTree

const AppFixture = preload("res://tests/support/app_fixture.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var original := EmptyCityTemplate.create()
	assert(not original.is_sc2x())
	assert(original.set_misc_u32(Sc2MiscLayout.CITY_DAYS, 0))
	assert(original.set_misc_u32(Sc2MiscLayout.WEATHER_TREND, 9))
	var legacy_path := "user://legacy-atmosphere-%d.sc2" % OS.get_process_id()
	var extended_path := "user://saved-atmosphere-%d.sc2x" % OS.get_process_id()
	assert(CityFileStore.save_copy(original, legacy_path, "").ok)
	var converted := Sc2xDocument.from_legacy(original)
	assert(converted.ok and CityFileStore.save_copy(converted.document, extended_path, "").ok)
	var original_hash := FileAccess.get_sha256(legacy_path)
	var extended_hash := FileAccess.get_sha256(extended_path)

	var app := load("res://main.tscn").instantiate() as CityApplication
	AppFixture.configure(app, true)
	root.add_child(app)
	await process_frame
	app.set_process(false)
	var options := VisualEnhancementOptions.normalize({})
	options.merge({"season_enabled": true, "season_mode": 0, "weather_enabled": true, "weather_mode": 0}, true)
	app.preferences.visual_enhancements = options
	var environment := app.visual_environment
	var weather := environment.weather
	weather.random.seed = 1234567
	var seen_seasons := {}
	var seen_weather := {}
	app.city_files.load_city(legacy_path)
	var load_deadline := Time.get_ticks_msec() + 30000
	while app.city_files.load_in_progress:
		assert(Time.get_ticks_msec() < load_deadline, "Legacy city load timed out")
		await process_frame
	assert(app.city_files.last_load_result.ok)
	for attempt in range(8):
		if attempt > 0:
			app.city_files._load_city_unchecked(legacy_path)
		assert(app.document_state.current_document.source_path == legacy_path)
		app.simulation_state.speed_controller.speed = GameSpeedController.Speed.PAUSED
		var city := app.document_state.city
		var engine := app.simulation_state.simulation_engine
		var randoms := [engine.random.state, engine.lfsr_random.state, engine.game_random.state]
		var snapshot := city.document.content_snapshot()
		environment.process(0.0)
		var seasons: Vector4 = app.map_view.layers.environment_parameters.environment_seasons
		var season := int(environment.season_phase)
		assert(seasons[season] > 0.99)
		assert(weather.uses_opening_front)
		if season != 3:
			assert(weather.kind not in [CityVisualWeather.Kind.LIGHT_SNOW, CityVisualWeather.Kind.HEAVY_SNOW])
		assert(city.age_in_days() == 0 and city.weather_type() == 9)
		assert(city.document.content_snapshot() == snapshot)
		assert([engine.random.state, engine.lfsr_random.state, engine.game_random.state] == randoms)
		seen_seasons[season] = true
		seen_weather[weather.kind] = true
	assert(seen_seasons.size() > 1 and seen_weather.size() > 1)

	# The normal weather source takes over by the next month, even if its trend repeats.
	var city := app.document_state.city
	assert(city.set_age_in_days(CityCalendar.DAYS_PER_MONTH))
	environment.process(0.0)
	assert(not weather.uses_opening_front)

	# A reopened RS save uses its calendar and stored trend after any legacy city.
	app.city_files._load_city_unchecked(extended_path)
	assert(app.document_state.current_document.is_sc2x())
	app.simulation_state.speed_controller.speed = GameSpeedController.Speed.PAUSED
	environment.process(0.0)
	assert(not weather.uses_opening_front and weather.kind == CityVisualWeather.Kind.HEAVY_SNOW)
	assert(app.map_view.layers.environment_parameters.environment_seasons.w > 0.99)

	# Explicit environment preferences also apply when opening a legacy file.
	options.season_mode = 2
	options.season_fixed = 1
	options.weather_mode = 2
	options.weather_fixed = CityVisualWeather.Kind.DRY_STORM
	app.city_files._load_city_unchecked(legacy_path)
	environment.process(0.0)
	assert(weather.kind == CityVisualWeather.Kind.DRY_STORM and not weather.uses_opening_front)
	assert(app.map_view.layers.environment_parameters.environment_seasons.y > 0.99)
	assert(FileAccess.get_sha256(legacy_path) == original_hash and FileAccess.get_sha256(extended_path) == extended_hash)

	app.queue_free()
	await process_frame
	print("PASS: Legacy city atmosphere varies on reload, remains visual, and preserves SC2X and fixed settings")
	quit()
