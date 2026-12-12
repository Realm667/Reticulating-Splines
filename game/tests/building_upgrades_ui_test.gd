extends SceneTree

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	root.size = Vector2i(1280, 850)
	var app := load("res://main.tscn").instantiate() as CityApplication
	preload("res://tests/support/app_fixture.gd").configure(app, true)
	root.add_child(app)
	await process_frame
	app.set_process(false)
	var document := Sc2xDocument.create_empty(64, "Upgrade UI").document
	assert(ExpandedRules.enable(document).is_empty())
	document.set_misc_u32(Sc2MiscLayout.START_YEAR, 1950)
	document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 100000)
	var city := CityState.from_document(document)
	city.set_funds(1000000)
	var built := BuildingCommand.apply(city, 13, 0, Vector2i(12, 12), SimLfsrRandom.new(1), SimRandom.new(1))
	assert(built.ok, built.error)
	assert(app.city_session.activate_document(document))
	app.interface.hide_main_menu()
	app.frame.select_speed(GameSpeedController.Speed.PAUSED)
	city = app.document_state.city
	# Loaded-city census may replace a synthetic population; retain the real saved peak gate.
	var bytes := document.find_chunk("XEXP").decoded_payload.duplicate()
	BinaryData.write_u32_be(bytes, 4, 100000)
	document.find_chunk("XEXP").set_decoded_payload(bytes)
	_check_upkeep(city)
	var query := app.city_dialogs.query_dialog
	for locale: String in AppLocalization.codes():
		AppLocalization.select(locale)
		app.query_choices.open_query(Vector2i(12, 12))
		await process_frame
		var button := app.city_dialogs.query_dialog.upgrade_button
		assert(button.visible and not button.disabled, "upgrade available " + locale)
		assert(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(button.get_global_rect()), "upgrade reachable " + locale)
	root.size = Vector2i(960, 600)
	root.content_scale_factor = 2.0
	for locale: String in AppLocalization.codes():
		AppLocalization.select(locale)
		app.query_choices.open_query(Vector2i(12, 12))
		for frame in 4:
			await process_frame
		var area := Rect2(Vector2.ZERO, Vector2(root.size) / root.content_scale_factor)
		for control: Control in [query.upgrade_button, query.rename_button, query.ok_button, query.title_label, query.tabs]:
			assert(area.encloses(control.get_global_rect()), "Query control outside compact viewport " + locale)
		assert(query.ok_button.has_focus() and query.tabs.size.y > 0)
		app.query_choices.close_query(false)

	root.content_scale_factor = 1.0
	root.size = Vector2i(1280, 850)
	app.query_choices.open_query(Vector2i(12, 12))
	await process_frame
	assert(query.neighborhood_view.is_visible_in_tree() and query.neighborhood_view.global_position.x > query.tabs.global_position.x)
	app.city_dialogs.query_dialog.upgrade_button.pressed.emit()
	assert(BuildingUpgrades.info(city, Vector2i(12, 12)).target == 1, "real UI action")
	assert(app.city_dialogs.query_dialog.upgrade_button.disabled, "construction blocks second request")
	app.map_view.presentation.set_upgrade_city(city)
	assert(app.map_view.presentation.upgrade_markers.size() == 1)
	app.query_choices.close_query(false)
	document.set_misc_u32(Sc2MiscLayout.CITY_DAYS, 75)
	NativeSimulationBridge.run("milestones", city, null, null, null)
	app.map_view.presentation.set_upgrade_city(city)
	assert(int(app.map_view.presentation.upgrade_markers[0][3]) == 1, "completion updates marker without sprite changes")
	# A Shared snapshot keeps this city and its XUPG revision when only a foreign star changes.
	document.sc2x_metadata = document.sc2x_metadata.copy()
	document.sc2x_metadata.extensions["upgrade_view_markers"] = [[20, 20, BuildingTileIds.POLICE_STATION, 1, 0], ["bad", 0, 0, 0, 0]]
	app.map_view.presentation.set_upgrade_city(city)
	assert(app.map_view.presentation.upgrade_markers.size() == 2, "foreign snapshot invalidates marker cache; malformed metadata ignored")
	document.sc2x_metadata = document.sc2x_metadata.copy()
	document.sc2x_metadata.extensions["upgrade_view_markers"] = []
	app.map_view.presentation.set_upgrade_city(city)
	assert(app.map_view.presentation.upgrade_markers.size() == 1, "removed foreign marker does not persist")
	app.query_choices.open_query(Vector2i(12, 12))
	var funds := city.funds()
	var removed := DemolishCommand.apply_path(city, 0, 0, [Vector2i(12, 12)], SimRandom.new(1))
	assert(removed.ok)
	app.query_choices.run_upgrade()
	assert(city.funds() == funds - removed.cost, "stale query cannot spend on replaced parcel")
	var other := Sc2xDocument.create_empty(64, "Classic").document
	assert(app.city_session.activate_document(other))
	var snapshot := other.content_snapshot()
	app.query_choices.run_upgrade()
	assert(other.content_snapshot() == snapshot and other.find_chunk("XUPG") == null, "Old action cannot affect a new city")
	app.query_choices.open_query(Vector2i(12, 12))
	assert(not app.city_dialogs.query_dialog.upgrade_button.visible, "Classic has no upgrade action")
	app.queue_free()
	await process_frame
	print("building_upgrades_ui_test: PASS")
	quit()


func _check_upkeep(source: CityState) -> void:
	var point := Vector2i(12, 12)
	for funding: int in [50, 100]:
		var city := CityState.from_document(source.document.duplicate_document())
		var police := Sc2MiscLayout.BUDGETS + Sc2BudgetLayout.POLICE * Sc2BudgetLayout.RECORD_SIZE
		city.document.set_misc_i32(police + Sc2BudgetLayout.FUNDING, funding)
		for annual in [false, true]:
			if annual:
				var result := MicrosimAnnualPhase.run(city, 0, 0, 0, SimRandom.new(1), SimLfsrRandom.new(1))
				assert(result.ok and result.updated_police_records == 1)
			var quote := BuildingUpgrades.info(city, point)
			assert(quote.upkeep == funding * 1000 and quote.next_upkeep == funding * 1500)
			var info := QueryInfo.inspect(city, point)
			var raw := QueryText.format_text(info)
			var overview := QueryText.upgrade_overview(raw, quote)
			assert(raw.contains(info.lines[-1]) and not overview.contains(info.lines[-1]))
			assert(overview.count("$%.2f" % float(funding)) == 1)
			assert(overview.count("$%.2f" % (funding * 1.5)) == 1)
