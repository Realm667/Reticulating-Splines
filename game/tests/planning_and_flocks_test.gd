extends SceneTree

const T = preload("res://src/tools/shared/building_tile_ids.gd")
const Doc = preload("res://tests/support/document_state.gd")
const G = CityToolIds.Group


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var doc := EmptyCityTemplate.create(128)
	doc.set_misc_u32(Sc2MiscLayout.START_YEAR, 2000)
	var city := CityState.from_document(doc)
	city.set_funds(500000)
	var p := Vector2i(64, 64)
	var plan := CityPlanningHints.new()
	var built := BuildingCommand.apply(city, G.RAIL, CityToolIds.Rail.RAIL_DEPOT, p, SimLfsrRandom.new(1), SimRandom.new(1))
	assert(built.ok, built.error)
	AppLocalization.select("en")
	assert(CityPlanningHints.station_at(city, p) == "No adjacent rail track")
	assert(city.set_building_id(63, 63, T.RAIL_FIRST))
	assert(CityPlanningHints.station_at(city, p) == "No adjacent rail track")
	assert(city.set_building_id(63, 64, T.RAIL_FIRST))
	assert(CityPlanningHints.station_at(city, p + Vector2i.ONE) == "Adjacent rail track")
	assert(CityDataView.tile_text(city, CityViewMode.Mode.TRAFFIC, p).contains("Adjacent rail track"))
	assert(city.set_building_id(63, 64, 0))
	assert(CityPlanningHints.station_at(city, p) == "No adjacent rail track")
	var corner := Rect2i(0, 0, 1, 1)
	assert(CityPlanningHints.contacts(city, corner, T.BUS_DEPOT).is_empty())
	assert(city.set_building_id(1, 0, T.FIRST_ROAD))
	assert(CityPlanningHints.contacts(city, corner, T.BUS_DEPOT).size() == 1)
	assert(CityPlanningHints.contacts(city, corner, T.SUBWAY_STATION).is_empty())
	assert(city.set_underground_id(0, 1, UndergroundTileIds.SUBWAY_TB))
	assert(CityPlanningHints.contacts(city, corner, T.SUBWAY_STATION).size() == 1)
	plan.select_tool(G.RESIDENTIAL, 0, false)
	plan.inspect_site(city, Vector2i(1, 3), 1, [Vector2i(1, 3), Vector2i(2, 3)])
	assert(plan.warning and plan.cells.keys() == [Vector2i(2, 3)])
	plan.inspect_site(city, Vector2i(1, 3), 1, [])
	assert(not plan.warning and plan.message.ends_with("0 / 1"))
	var large_selection: Array[Vector2i] = []
	large_selection.resize(CityPlanningHints.MAX_ZONE_SAMPLE + 1)
	plan.inspect_site(city, Vector2i(2, 3), 1, large_selection)
	assert(plan.warning and plan.message.begins_with("Cursor tile only") and plan.message.ends_with("1 / 1"))
	assert(city.set_tile_flag(9, 9, Sc2TileFlags.WATER, true))
	assert(city.set_tile_flag(9, 10, Sc2TileFlags.WATER, true))
	assert(city.set_tile_flag(9, 10, Sc2TileFlags.SALT_WATER, true))
	plan.select_tool(G.WATER, CityToolIds.Water.PUMP, false)
	var pump := Vector2i(10, 10)
	doc.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 2)
	doc.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0x115)
	plan.inspect_site(city, pump, 1, [])
	assert(plan.cells.keys() == [Vector2i(9, 9)])
	assert(plan.message == "Fresh water tiles: 1 · +50% over base output\nWith power: 21,600 gallons per month")
	plan.inspect_site(city, Vector2i(15, 15), 1, [])
	assert(plan.warning and plan.message.contains("+0%") and plan.message.contains("14,400"))
	doc.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
	doc.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
	plan.inspect_site(city, pump, 1, [])
	assert(plan.message.contains("No base output") and not plan.message.contains("%") and plan.message.contains("7,200"))
	plan.select_tool(G.WATER, CityToolIds.Water.DESALINIZATION, false)
	plan.inspect_site(city, Vector2i(11, 11), 3, [])
	assert(plan.cells.keys() == [Vector2i(9, 10)] and plan.message == "Salt water tiles: 1\nWith power: 28,800 gallons per month")
	doc.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 15)
	assert(city.set_tile_flag(9, 10, Sc2TileFlags.SALT_WATER, false))
	assert(city.set_tile_flag(9, 11, Sc2TileFlags.WATER, true))
	plan.select_tool(G.WATER, CityToolIds.Water.PUMP, false)
	for locale in AppLocalization.codes():
		AppLocalization.select(locale)
		plan.inspect_site(city, pump, 1, [])
		assert(plan.message.contains("429") and plan.message.count("%") == 1)
		assert(plan.message.contains(DisplayNumberFormat.format(26640)))
		if locale == "de":
			assert(plan.message == "Süßwasserfelder: 3 · +429 % zur Grundmenge\nMit Strom: 26.640 Gallonen pro Monat")
	AppLocalization.select("en")
	for native in [false, true]:
		if native:
			assert(doc.enable_full_resolution_maps())
			city = CityState.from_document(doc)
		var funding := Sc2MiscLayout.BUDGETS + Sc2BudgetLayout.FIRE * Sc2BudgetLayout.RECORD_SIZE + Sc2BudgetLayout.FUNDING
		doc.set_misc_u32(funding, 100)
		plan.select_tool(G.SERVICES, CityToolIds.Services.FIRE_STATION, false)
		plan.inspect_site(city, p, 2, [])
		assert(plan.cells.has(p + Vector2i(4, 0)) and not plan.cells.has(p + Vector2i(16, 0)))
		doc.set_misc_u32(funding, 0)
		plan.inspect_site(city, p, 2, [])
		assert(plan.warning and plan.cells.is_empty())
		plan.select_tool(G.RECREATION, CityToolIds.Recreation.SMALL_PARK, false)
		plan.inspect_site(city, Vector2i.ZERO, 1, [])
		assert(not plan.cells.is_empty() and not plan.cells.has(Vector2i(-1, -1)))
	var prefs := AppPreferences.new()
	assert(not prefs.planning_hints)
	prefs.planning_hints = true
	prefs.visual_enhancements.birds_enabled = false
	var path := "user://planning-roundtrip.cfg"
	assert(AppSettingsStore.save_values(0, 0, false, path, prefs.save_options()) == OK)
	var saved := AppSettingsStore.load_values(path)
	assert(saved.planning_hints and not saved.visual_enhancements.birds_enabled)
	assert(not VisualEnhancementOptions.preset(0, {}).birds_enabled)
	assert(VisualEnhancementOptions.preset(3, {}).birds_enabled)
	var dialog := load("res://src/ui/settings/app_settings_dialog.tscn").instantiate() as AppSettingsDialog
	root.add_child(dialog)
	dialog.planning_hints_check.button_pressed = true
	assert(dialog.selected_values().planning_hints)
	assert(dialog.planning_hints_check.get_parent().get_parent().name == "UI")
	dialog.visual_tab.show_values(VisualEnhancementOptions.preset(4, {}))
	var birds := dialog.visual_tab.controls.birds_enabled as CheckBox
	assert(birds.button_pressed)
	birds.button_pressed = false
	assert(not dialog.selected_values().visual_enhancements.birds_enabled)
	assert(dialog.visual_tab.performance_labels.birds_enabled.text == "0%")
	for locale in AppLocalization.codes():
		AppLocalization.select(locale)
		assert(not CityPlanningHints.station_at(city, p).is_empty())
		assert(dialog.visual_tab.controls.has("birds_enabled"))
	AppLocalization.select("en")
	dialog.queue_free()
	var map := CityMapControl.new()
	map.size = Vector2(920, 580)
	root.add_child(map)
	map.city = city
	map.query_city = city
	map.city_source = CityMapSource.new(CityIsometricRenderer.output_size_for_view(2, 128))
	assert(map.camera.center_on_tile(p))
	for x in range(32, 64):
		for y in range(32, 96):
			city.set_tile_flag(x, y, Sc2TileFlags.WATER, true)
	var before := Doc.capture(doc)
	map.set_edit_enabled(true, "point", 1)
	map.hover_tile = p
	map.planning.select_tool(G.WATER, CityToolIds.Water.PUMP, false)
	await process_frame
	await process_frame
	assert(map.planning.message.is_empty())
	map.planning.enabled = true
	map.queue_redraw()
	map.flocks.advance(map, city, true, 0.1, 0.0)
	assert(map.flocks.visible)
	for flight in map.flocks.flights:
		assert(flight.active)
		var pos := flight.location()
		map.flocks.advance(map, city, true, 0.0, 0.0)
		assert(flight.location() == pos)
		map.flocks.advance(map, city, true, 0.2, 0.0)
		assert(flight.location() != pos)
	await process_frame
	await process_frame
	assert(not map.planning.message.is_empty())
	map.flocks.advance(map, city, true, 0.1, 1.0)
	assert(not map.flocks.visible)
	map.flocks.advance(map, city, false, 0.1, 0.0)
	assert(not map.flocks.visible)
	map.set_data_view(city, CityViewMode.Mode.TRAFFIC)
	await process_frame
	await process_frame
	assert(map.planning._missing.has(p))
	assert(Doc.capture(doc) == before)
	assert(city.set_building_id(63, 64, T.RAIL_FIRST))
	map.queue_redraw()
	await process_frame
	await process_frame
	assert(not map.planning._missing.has(p))
	map.queue_free()
	await process_frame
	print("PASS: station contacts, water, zoning, services, parks, settings, flocks and unchanged city")
	quit()
