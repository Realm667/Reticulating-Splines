extends SceneTree
## Founding options, one-way conversion, UI dispatch and multiplayer authority.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1280, 850)
	var app := load("res://main.tscn").instantiate() as CityApplication
	preload("res://tests/support/app_fixture.gd").configure(app, true)
	root.add_child(app)
	await process_frame
	app.set_process(false)
	var example: Sc2File = Sc2xDocument.create_empty(64, "Biome").document
	assert(ExpandedRules.enable(example).is_empty())
	assert(CityBiome.read(example) == 0)
	assert(CityBiome.TITLES.size() == CityBiome.Kind.size())
	assert(CityBiome.KEYS.size() == CityBiome.Kind.size())
	for kind in range(1, CityBiome.Kind.size()):
		CityBiome.assign_new_city(example, kind)
		var loaded := Sc2File.new()
		assert(loaded.parse(example.serialize().data))
		assert(CityBiome.read(loaded) == kind)
	example.sc2x_extra_entries[CityBiome.ENTRY] = "unknown".to_ascii_buffer()
	assert(CityBiome.read(example) == 0)
	var dialog := app.city_dialogs.new_city_dialog
	dialog.reset_fields("Test Mayor")
	assert(not dialog.setup_options().expanded)
	assert(dialog.game_type_input.is_item_disabled(1))
	dialog.rules_tabs.current_tab = 1
	assert(dialog.setup_options().expanded and dialog.terrain_options().native_maps)
	assert(not dialog.game_type_input.is_item_disabled(1))
	dialog.game_type_input.select(1)
	dialog.game_type_input.item_selected.emit(1)
	assert(dialog.region_edge() == 3 and dialog.region_size_input.visible)
	dialog.rules_tabs.current_tab = 0
	assert(dialog.region_edge() == 0 and dialog.game_type_input.selected == 0)
	assert(not dialog.region_size_input.visible and dialog.classic_size.visible)
	dialog.set_multiplayer_setup(true, true)
	assert(dialog.setup_options().expanded and dialog.rules_tabs.is_tab_disabled(0))
	assert(not dialog.game_type_input.visible and dialog.region_edge() == 0)
	dialog.reset_fields("Test Mayor")
	dialog.set_multiplayer_setup(false)
	assert(not dialog.setup_options().expanded and not dialog.terrain_options().native_maps)
	assert(not dialog.rules_tabs.is_tab_disabled(0) and not dialog.game_type_input.visible)
	for original: Sc2File in [EmptyCityTemplate.create(128), Sc2xDocument.create_empty(64, "Classic SC2X").document]:
		if original.is_sc2x():
			original.source_path = AppPaths.path("cities/Classic SC2X.sc2x")
		original.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 4000000)
		original.set_misc_i32(Sc2MiscLayout.FUNDS, 1000000)
		assert(app.city_session.activate_document(original))
		app.interface.hide_main_menu()
		app.frame.select_speed(GameSpeedController.Speed.PAUSED)
		app.landmarks.open()
		assert(not is_instance_valid(app.landmarks.window))
		ExpandedCity.open(app)
		await process_frame
		var confirmation: ConfirmationDialog
		for child in app.get_children():
			if child is ConfirmationDialog and child.visible:
				confirmation = child
		assert(confirmation != null and confirmation.size.x <= root.size.x and confirmation.size.y <= root.size.y)
		confirmation.hide()
		confirmation.queue_free()
		var before := original.content_snapshot()
		assert(app.reports.annual_review.city == app.document_state.city, "Classic records its city awards in the chronicle")
		app.regions.pending_edge = 2
		assert(not app.regions.found_region(), "Classic cannot found a region through a stale request")
		app.regions.pending_edge = 0
		ExpandedCity.upgrade(app)
		assert(ExpandedRules.enabled(app.document_state.current_document), "Both legacy and Classic SC2X cities can switch")
		assert(before == original.content_snapshot(), "Conversion must preserve the Classic source")
		assert(app.city_dialogs.city_save_dialog.visible)
		var save := app.city_dialogs.city_save_dialog as CitySaveDialog
		if original.is_sc2x():
			assert(save.current_file.to_lower() != original.source_path.get_file().to_lower())
			assert(not FileAccess.file_exists(save.current_path))
			var reserved := save.current_path
			var collision := ApplicationCityFiles._free_sc2x_path(save.current_dir, reserved.get_file().get_basename(), reserved)
			assert(collision != reserved and collision.get_extension() == "sc2x")
			save.hide()
			app.city_files.on_save_path_selected(original.source_path)
			assert(save.visible and save.source_warning.visible and save.current_path != original.source_path)
			assert(not app.city_files.save_in_progress and not FileAccess.file_exists(original.source_path))
		save.hide()
		assert(app.document_state.current_save_path.is_empty())
		assert(app.reports.annual_review.city == app.document_state.city)
	var city := app.document_state.city
	app.regions.open_overview()
	app.regions.open_conversion()
	var conversion: QolDialog
	for child in app.regions.window.get_children():
		if child is QolDialog and child.visible:
			conversion = child
	assert(conversion != null and conversion.transient and conversion.exclusive,
		"Region creation is owned by and modal above the overview")
	assert(conversion.size.x <= app.regions.window.size.x and conversion.size.y <= app.regions.window.size.y,
		"Region creation fits its actual parent window")
	var engine := app.simulation_state.simulation_engine
	engine.pending_interaction = "annual_budget"
	app.budget.open_budget_dialog(BudgetPhase.funding_values(city), true)
	var budget := app.city_dialogs.budget_dialog
	assert(app.simulation_state.annual_budget_pending and not budget.visible,
		"Annual budget stays pending and waits for the region creation window")
	assert(not app.regions._convert_local(3) and conversion.visible and app.regions.campaign == null,
		"The pending annual budget blocks region creation without closing or changing the region")
	conversion.close_requested.emit()
	await process_frame
	await process_frame
	assert(budget.visible and budget.exclusive and app.simulation_state.annual_budget_pending,
		"The pending annual budget opens after region creation closes")
	budget.hide()
	app.budget.reset_pending_state()
	engine.pending_interaction = ""
	app.regions.window.hide()
	city.set_funds(1000000)
	city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 4000000)
	NativeSimulationBridge.run("expanded.unlock", city, null, null, null)
	for kind in ExpandedRules.NAMES.size():
		var point := Vector2i(24, 32) if kind == ExpandedRules.MALL else Vector2i(6 + kind * 6, 12)
		app.current_tool.select_tool_group(5)
		app.current_tool.select_subtool(9 + kind)
		assert(not NetworkCommand.supports_tool(5, 9 + kind), "Rewards cannot alias road slots")
		var result := app.city_edits.apply_map_selection(point, point, [point], false)
		assert(result.changed and ExpandedRules.at(city, point) == kind, "Actual UI dispatch places reward %d" % kind)
		var query := QueryInfo.inspect(city, point)
		assert(query.ok and query.kind == "expanded" and not query.lines.is_empty())
	engine.refresh_city_status()
	app.landmarks.open()
	await process_frame
	var jury := app.landmarks.window
	assert(jury.visible and app.city_toolbar.landmarks_button.visible)
	var candidate := 0
	while candidate < LandmarkRules.COUNT and not LandmarkRules.available(jury.data, candidate):
		candidate += 1
	assert(candidate < LandmarkRules.COUNT)
	jury.credit = true
	jury._choose(candidate)
	var location := Vector2i(44, 38)
	var project := app.city_edits.apply_map_selection(location, location, [location], false)
	assert(project.changed and LandmarkRules.project(ExpandedRules.data(city)) == candidate, str(project))
	assert(QueryInfo.inspect(city, location).lines.has(LandmarkRules.effect(candidate)))
	app.landmarks.open()
	assert(jury.body.get_child(1) is ProgressBar)
	jury.hide()
	app.city_edits.bulldoze_tile(location)
	assert(jury.cancel_dialog.visible and LandmarkRules.project(ExpandedRules.data(city)) == candidate)
	jury.cancel_dialog.hide()
	jury.cancel_dialog.canceled.emit()
	jury.hide()
	var previous_balance := city.funds()
	var fee := int(LandmarkRules.statement(ExpandedRules.data(city)).penalty)
	app.city_edits.bulldoze_tile(location)
	jury.cancel_dialog.get_ok_button().pressed.emit()
	await process_frame
	assert(LandmarkRules.project(ExpandedRules.data(city)) < 0 and city.funds() == previous_balance - fee, "Confirm only the remaining interest")
	var classic := Sc2xDocument.create_empty(64, "Multiplayer Expanded fixture").document
	assert(ExpandedRules.enable(classic).is_empty())
	var world := CoopWorld.new()
	assert(world.open(classic), world.error)
	world.city.set_funds(1000000)
	world.city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 4000000)
	NativeSimulationBridge.run("expanded.unlock", world.city, null, null, null)
	var request := {"kind": "build", "revision": world.revision, "group": 5, "tool": 16,
		"start": [20, 20], "finish": [20, 20], "path": [[20, 20]], "dragged": false}
	var accepted := world.command("exp-fixture", request)
	assert(accepted.ok, str(accepted))
	assert(ExpandedRules.at(world.city, Vector2i(20, 20)) == 7)
	request.revision = world.revision
	assert(not world.command("exp-fixture", request).ok, "Host enforces uniqueness")
	request.tool = 17
	request.start = [40, 40]
	request.finish = [40, 40]
	request.path = [[40, 40]]
	assert(world.command("mall-fixture", request).ok, "Host accepts Supermall")
	assert(ExpandedRules.at(world.city, Vector2i(46, 44)) == ExpandedRules.MALL)
	request.revision = world.revision
	assert(not world.command("mall-fixture", request).ok, "Host rejects second Supermall")
	world.engine.refresh_city_status()
	var slate := ExpandedRules.data(world.city)
	var finalist := 0
	while finalist < LandmarkRules.COUNT and not LandmarkRules.available(slate, finalist):
		finalist += 1
	assert(finalist < LandmarkRules.COUNT)
	request.tool = 32 + finalist
	request.start = [10, 48]
	request.finish = [10, 48]
	request.path = [[10, 48]]
	var financed := world.command("jury", request)
	assert(financed.ok and LandmarkRules.project(ExpandedRules.data(world.city)) == finalist, str(financed))
	request.revision = world.revision
	assert(not world.command("jury", request).ok, "Host rejects another landmark during construction")
	app.regions.pending_edge = 2
	assert(app.regions.found_region(), "Expanded can found a region")
	assert(ExpandedRules.enabled(app.regions.campaign.template), "New regional cities inherit Expanded")
	await _purchased_city_rename(app)
	app.queue_free()
	await process_frame
	print("PASS: founding options, legacy/SC2X conversion, nine UI tools, query and multiplayer authority")
	quit()


func _purchased_city_rename(app: CityApplication) -> void:
	var regions := app.regions
	var original := RegionRules.cell(regions.campaign.active_cells[ApplicationRegions.LOCAL_OWNER])
	var target := Vector2i(-1, -1)
	for direction in RegionRules.DIRECTIONS:
		var point: Vector2i = original + direction
		if point.x >= 0 and point.y >= 0 and point.x < regions.campaign.edge and point.y < regions.campaign.edge:
			target = point
			break
	assert(target.x >= 0)
	regions.open_overview()
	regions._select(target)
	assert(not regions.buy_button.disabled)
	app.set_process(true)
	regions.buy_button.pressed.emit()
	var designer := app.city_dialogs.new_city_dialog
	assert(designer.visible)
	var deadline := Time.get_ticks_msec() + 40000
	while not designer.candidate_valid and Time.get_ticks_msec() < deadline:
		await process_frame
	assert(designer.candidate_valid and not designer.done_button.disabled, designer.preview_status.text)
	designer.build_requested.emit()
	assert(app.city_dialogs.city_rename_dialog.visible)
	app.city_dialogs.city_rename_dialog.hide()
	assert(regions.campaign.own_count(ApplicationRegions.LOCAL_OWNER) == 2)
	assert(regions.campaign.active_cells[ApplicationRegions.LOCAL_OWNER] == RegionRules.key(target))
	regions.open_overview()
	regions.grid.cell_selected.emit(target)
	app.city_files.open_rename_dialog()
	regions._sync_navigation()
	var preview := regions.preview.texture
	var revision := regions.campaign.revision
	var quote := regions.quote.duplicate(true)
	var document := app.document_state.current_document
	var expected := document.duplicate_document(true)
	expected.add_city_name_chunk()
	assert(expected.set_city_name("QOL Island"))
	var rename := app.city_dialogs.city_rename_dialog
	rename.name_input.text = "QOL Island"
	rename.get_ok_button().pressed.emit()
	assert(regions.selected == target and regions.grid.selected == target, "Rename preserves the purchased-area selection")
	assert(regions.grid.state.cells.any(func(item: Dictionary) -> bool: return item.cell == [target.x, target.y] and item.name == document.city_name()),
		"The open overview shows the renamed area without another selection")
	assert(regions.details.text.begins_with(document.city_name()), "Selected owned-city details show the new name")
	assert(regions.neighbor_details.text.begins_with(document.city_name()), "Current-city summary follows rename")
	regions._sync_navigation()
	assert(regions.mini_grid.state.cells.any(func(item: Dictionary) -> bool: return item.cell == [target.x, target.y] and item.name == document.city_name()),
		"The sidebar mini-grid follows rename while paused")
	assert(regions.preview.texture == preview and regions.quote == quote, "Rename retains preview and purchase state")
	assert(regions.campaign.revision == revision and regions.campaign.owners[RegionRules.key(target)] == ApplicationRegions.LOCAL_OWNER,
		"Presentation refresh cannot change regional ownership or revision")
	assert(document.serialize().data == expected.serialize().data, "Only the intended name edit changes saved city data")
	regions._select(original)
	var inspected := regions.details.text
	preview = regions.preview.texture
	app.city_files.open_rename_dialog()
	rename.name_input.text = "QOL Island Again"
	rename.get_ok_button().pressed.emit()
	assert(regions.selected == original and regions.grid.selected == original, "Renaming the active city preserves an inspected other city")
	assert(regions.details.text == inspected and regions.preview.texture == preview,
		"The inspected city's details and preview remain intact")
	assert(regions.neighbor_details.text.begins_with(document.city_name()))
	regions.window.hide()
	await process_frame
