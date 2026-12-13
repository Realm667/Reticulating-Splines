extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	preload("res://tests/support/app_fixture.gd").configure(main, true)
	root.add_child(main)
	await process_frame
	main.new_city.open_new_city_dialog()
	var dialog: NewCityTerrainDialog = main.city_dialogs.new_city_dialog
	main.map_view.zoom_factor = 0.25
	dialog.rules_tabs.current_tab = 1
	# Exercise the workflow with simple terrain; layout algorithms have their own tests.
	dialog.hills_input.value = 0
	dialog.water_input.value = 0
	dialog.trees_input.value = 0
	await process_frame
	await process_frame
	_assert_editor_controls(main, false)
	assert(dialog.get_viewport_rect().grow(1.0).encloses(dialog.panel.get_global_rect()), "New City controls fit the viewport")
	assert(dialog.setup_options().expanded)
	assert(dialog.terrain_options().native_maps)
	assert(dialog.done_button.disabled and main.new_city_state.session.preview_document == null)
	for key in ["bay", "delta", "peninsula", "island", "islands", "meander", "crossing", "branch", "rejoin", "valley", "cliffs"]:
		dialog.reset_features()
		dialog.ocean_input.button_pressed = false
		dialog.river_input.button_pressed = false
		dialog.feature_inputs[key].button_pressed = true
		if key in ["bay", "delta", "peninsula", "island", "islands", "cliffs"]:
			assert(dialog.ocean_input.button_pressed)
		if key in ["delta", "meander", "crossing", "branch", "rejoin", "valley"]:
			assert(dialog.river_input.button_pressed)
		dialog.ocean_input.button_pressed = false
		dialog.river_input.button_pressed = false
		assert(not dialog.feature_inputs[key].button_pressed)
	dialog.reset_features()
	dialog.river_input.button_pressed = true
	dialog.feature_inputs.canyon.button_pressed = true
	assert(not dialog.river_input.button_pressed and dialog.river_input.disabled)
	for key in dialog.RIVER_FEATURES:
		assert(dialog.feature_inputs[key].disabled and not dialog.feature_inputs[key].button_pressed)
	for group in dialog.EXCLUSIVE_GROUPS:
		for selected in group:
			dialog.reset_features()
			dialog.feature_inputs[selected].button_pressed = true
			for other in group:
				if other != selected:
					assert(dialog.feature_inputs[other].disabled)
			dialog.feature_inputs[selected].button_pressed = false
			for other in group:
				assert(not dialog.feature_inputs[other].disabled)
	dialog.reset_features()
	dialog.feature_inputs.branch.button_pressed = true
	dialog.feature_inputs.bay.button_pressed = true
	assert(dialog.selected_features() == ["branch", "bay"])
	dialog.feature_inputs.meander.button_pressed = true
	dialog.feature_inputs.island.button_pressed = true
	assert(dialog.river_input.disabled and not dialog.river_input.button_pressed)
	assert(dialog.feature_inputs.delta.disabled)
	assert(dialog.feature_inputs.meander.disabled and not dialog.feature_inputs.meander.button_pressed)
	assert(dialog.feature_inputs.branch.disabled and not dialog.feature_inputs.branch.button_pressed)
	dialog.feature_inputs.islands.button_pressed = true
	assert(not dialog.feature_inputs.island.button_pressed)
	dialog.reset_features()
	dialog.river_input.button_pressed = false
	var peek := InputEventMouseButton.new()
	peek.position = dialog.panel.get_global_rect().get_center()
	peek.button_index = MOUSE_BUTTON_RIGHT
	peek.pressed = true
	root.push_input(peek, true)
	assert(dialog.panel.modulate.a == 0.0 and dialog.visible)
	_assert_editor_controls(main, false)
	peek.position = Vector2.ZERO
	peek.pressed = false
	root.push_input(peek, true)
	assert(dialog.panel.modulate.a == 1.0)
	dialog.size_input.select(dialog.size_input.get_item_index(512))
	dialog.rules_tabs.current_tab = 0
	dialog.hills_input.value = 0
	dialog.water_input.value = 0
	dialog.trees_input.value = 0
	assert(dialog.size_input.get_selected_id() == 128)
	assert(dialog.size_input.is_item_disabled(dialog.size_input.get_item_index(512)))
	assert(not dialog.terrain_options().native_maps)
	main.audio_controller.application_has_focus = true
	main.audio_controller.wave_sound_gate.stop()
	main.new_city.make_new_city_preview()
	assert(dialog.generating and dialog.done_button.disabled)
	assert(dialog._busy_overlay.city_progress.is_visible_in_tree() and dialog._busy_overlay.city_progress.bar.indeterminate)
	while main.new_city_state.preview_job != null:
		await process_frame
	assert(not dialog.generating)
	assert(not dialog._busy_overlay.is_visible_in_tree())
	assert(main.audio_controller.wave_sound_gate.current_sound_id == 529)
	assert(dialog.candidate_valid and not dialog.done_button.disabled)
	assert(dialog.visual_preview != null and dialog.landscape_background.texture == null)
	var preview_options := dialog.visual_preview.presentation.app.preferences.visual_enhancements
	assert(preview_options.season_fixed == 1 and preview_options.season_mode == 2)
	assert(not preview_options.weather_enabled and not preview_options.cloud_enabled and not preview_options.day_enabled)
	assert(preview_options.nature_forests_enabled and preview_options.nature_terrain_enabled and preview_options.water_waves_enabled)
	assert(NewCityPreviewJob.preview_view_size(128, Vector2(3000, 1800)) == CityIsometricRenderer.VIEW_LARGE)
	assert(NewCityPreviewJob.preview_view_size(512, Vector2(1920, 1080)) == CityIsometricRenderer.VIEW_SMALL)
	assert(dialog.visual_preview.presentation.map.city_source.size.x >= dialog.size.x)
	assert(dialog.visual_preview.presentation.map.layers.environment_parameters.get("nature_terrain_enabled", false), "Enhanced colors are set before the first preview frame")
	assert(dialog.preview_view.texture.get_width() <= 512, "Terrain overview stays bounded")
	var candidate: Sc2File = main.new_city_state.session.preview_document
	var bytes: PackedByteArray = candidate.serialize().data
	var cursor: int = main.new_city_state.session.preview_process_cursor
	var revision := dialog.generation_revision
	dialog.city_name_input.text = "New Cedar Grove"
	dialog.city_name_input.text_changed.emit(dialog.city_name_input.text)
	dialog.mayor_name_input.text = "Cedar Mayor"
	dialog.mayor_name_input.text_changed.emit(dialog.mayor_name_input.text)
	dialog.difficulty_input.select(1)
	dialog.difficulty_input.item_selected.emit(1)
	dialog.year_input.select(1)
	dialog.year_input.item_selected.emit(1)
	dialog._random_name()
	assert(dialog.candidate_valid and not dialog.done_button.disabled)
	assert(dialog.generation_revision == revision)
	assert(main.new_city_state.session.preview_document == candidate)
	assert(candidate.serialize().data == bytes)
	assert(main.new_city_state.session.preview_process_cursor == cursor)
	dialog.hills_input.value += 1
	await create_timer(0.25).timeout
	assert(dialog.done_button.disabled and not dialog.candidate_valid)
	assert(candidate.serialize().data == bytes)
	assert(main.new_city_state.session.preview_process_cursor == cursor)
	main.new_city.create_new_city_unchecked()
	assert(main.document_state.city == null)
	dialog.rules_tabs.current_tab = 1
	dialog.size_input.select(dialog.size_input.get_item_index(128))
	assert(not dialog.size_input.is_item_disabled(dialog.size_input.get_item_index(128)))
	dialog._random_name()
	assert(dialog.city_name_input.text.length() <= 30)
	main.new_city.make_new_city_preview()
	while main.new_city_state.preview_job != null:
		await process_frame
	var generated: Sc2File = main.new_city_state.session.preview_document
	var saved_cursor: int = main.new_city_state.session.preview_process_cursor
	var saved_game: int = main.new_city_state.session.preview_game_cursor
	dialog.biome_input.select(CityBiome.Kind.BOREAL)
	dialog.biome_input.item_selected.emit(CityBiome.Kind.BOREAL)
	while main.new_city_state.preview_job != null:
		await process_frame
	assert(main.new_city_state.session.preview_process_cursor == saved_cursor)
	assert(main.new_city_state.session.preview_game_cursor == saved_game)
	assert(dialog.visual_preview.presentation.app.visual_environment.biome == CityBiome.Kind.BOREAL)
	dialog.city_name_input.text = "New Cedar Grove"
	dialog.city_name_input.text_changed.emit(dialog.city_name_input.text)
	main.new_city.create_new_city_unchecked()
	assert(main.document_state.city.city_name() == "New Cedar Grove")
	assert(main.document_state.city.mayor_name() == "Cedar Mayor")
	assert(main.document_state.city.founding_year() == dialog.year_input.get_selected_id())
	assert(main.document_state.city.difficulty() == dialog.difficulty_input.get_selected_id())
	assert(main.tool_state.landscape_editor)
	assert(main.visual_environment.biome == CityBiome.Kind.BOREAL)
	assert(CityBiome.read(main.document_state.current_document) == CityBiome.Kind.BOREAL)
	var sea_reference := main.city_toolbar.get_node("%SeaLevelReference") as Button
	assert(sea_reference.is_visible_in_tree() and not sea_reference.text.is_empty())
	sea_reference.pressed.emit()
	await process_frame
	assert(main.view_state.overlay_mode == CityViewMode.Mode.HEIGHT)
	main.menus.select_view(CityViewMode.Mode.CITY)
	for id in ["ALTM", "XTER", "XBLD", "XBIT"]:
		assert(main.document_state.current_document.find_chunk(id).decoded_payload == generated.find_chunk(id).decoded_payload)
	await _test_landscape_controls(main)

	var original: PackedByteArray = main.document_state.current_document.serialize().data
	main.new_city.reopen_terrain_dialog()
	assert(dialog.visible and dialog.done_button.disabled)
	_assert_editor_controls(main, false)
	dialog.water_input.value += 1
	main.new_city.cancel_new_city()
	assert(main.document_state.current_document.serialize().data == original and main.tool_state.landscape_editor)
	_assert_editor_controls(main, true)
	main.new_city.reopen_terrain_dialog()
	main.new_city.make_new_city_preview()
	while main.new_city_state.preview_job != null:
		await process_frame
	main.new_city.create_new_city()
	assert(main.tool_state.landscape_editor and not dialog.visible)
	_assert_editor_controls(main, true)
	main.new_city.start_city()
	assert(not main.city_toolbar.regenerate_button.visible)
	assert(main.city_toolbar.toolbar_buttons[CityToolIds.Group.ROADS].visible)
	assert(not main.city_toolbar.hold_menu.visible, "Starting a city does not force a tool menu open")
	assert(ExpandedRules.enabled(main.document_state.current_document))
	await _test_power_menu_after_founding(main)
	main.new_city.open_new_city_dialog()
	main.new_city.make_new_city_preview()
	main.new_city.cancel_new_city()
	while main.new_city_state.preview_job != null:
		await process_frame
	assert(not dialog.visible and main.new_city_state.session.preview_document == null)
	main.new_city.open_new_city_dialog()
	main.new_city.make_new_city_preview()
	dialog.rules_tabs.current_tab = 1
	while main.new_city_state.preview_job != null:
		await process_frame
	assert(not dialog.candidate_valid and main.new_city_state.session.preview_document == null, "A result generated before the tab change cannot found a city")
	main.new_city.cancel_new_city()
	main.queue_free()
	await process_frame
	print("New City workflow checks passed")
	quit()


func _test_power_menu_after_founding(main: CityApplication) -> void:
	main.city_dialogs.newspaper_dialog.hide()
	await process_frame
	var toolbar := main.city_toolbar
	var button := toolbar.toolbar_buttons[CityToolIds.Group.POWER]
	var motion := InputEventMouseMotion.new()
	motion.position = button.get_global_transform_with_canvas() * (button.size / 2.0)
	Input.parse_input_event(motion)
	await process_frame
	var press := InputEventMouseButton.new()
	press.position = motion.position
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	# The headless display may update the button mask without routing to GUI.
	Input.parse_input_event(press)
	if toolbar._hold_group < 0:
		root.push_input(motion, true)
		root.push_input(press, true)
	await create_timer(CityToolbar.HOLD_SECONDS + 0.1, true, false, true).timeout
	assert(toolbar.hold_menu.visible, "Holding Power must open the menu after founding an Expanded city")
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	Input.parse_input_event(release)
	await process_frame
	assert(toolbar.hold_menu.visible, "Releasing Power must leave the plant menu open")
	var coal := toolbar.child_tool_buttons[CityToolIds.Power.COAL] as Button
	assert(coal != null and not coal.disabled, "A newly founded city can select a coal plant")
	coal.pressed.emit()
	assert(main.tool_state.selected_subtool == CityToolIds.Power.COAL and not toolbar.hold_menu.visible)


func _assert_editor_controls(main: Node, expected: bool) -> void:
	for control in [main.city_menu_bar, main.city_toolbar, main.city_status_bar]:
		assert(control.is_visible_in_tree() == expected)
	assert(main.map_view.is_visible_in_tree())


func _test_landscape_controls(main: CityApplication) -> void:
	assert(main.city_toolbar.regenerate_button.visible)
	assert(not main.city_toolbar.hold_menu.visible, "The terrain editor closes the tool menu")
	assert(main.city_toolbar.landscape_buttons.size() == 12)
	assert(not main.city_toolbar.landscape_buttons.has(Vector2i(16, 1)))
	assert(not main.city_toolbar.view_mode_buttons[CityViewMode.Mode.UNDERGROUND].visible)
	assert(main.city_toolbar.view_mode_buttons[CityViewMode.Mode.HEIGHT].visible)
	assert(not main.city_toolbar.data_view_input.visible)
	for key in main.city_toolbar.view_visibility_checks:
		assert(main.city_toolbar.view_visibility_checks[key].visible == (key in ["water", "trees"]))
	main.city_toolbar.view_mode_buttons[CityViewMode.Mode.HEIGHT].pressed.emit()
	assert(main.view_state.overlay_mode == CityViewMode.Mode.HEIGHT)
	await process_frame
	main.city_toolbar.view_mode_buttons[CityViewMode.Mode.CITY].pressed.emit()
	main.current_tool.select_tool_group(16)
	main.current_tool.select_subtool(1)
	assert(main.tool_state.selected_subtool == 0)
	await process_frame
	main.current_tool.select_tool_group(1)
	main.current_tool.select_subtool(0)
	await process_frame
	await process_frame
	assert(main.map_view.continuous_placement and main.map_view.landscape_brush)
	assert(main.city_toolbar.brush_controls.visible)
	assert(main.city_toolbar.brush_shape_input.selected == 1 and main.map_view.brush_round)
	var wheel := InputEventMouseButton.new()
	wheel.position = main.city_toolbar.brush_size_input.get_global_rect().get_center()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	root.push_input(wheel, true)
	assert(main.city_toolbar.brush_size_input.value == 2)
	root.push_input(wheel, true)
	assert(main.city_toolbar.brush_size_input.value == 2)
	var wheel_time := Time.get_ticks_msec()
	while Time.get_ticks_msec() - wheel_time < 60:
		await process_frame
	wheel.position = main.city_toolbar.brush_size_input.get_global_rect().get_center()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	root.push_input(wheel, true)
	assert(main.city_toolbar.brush_size_input.value == 1)
	main.current_tool.select_tool_group(1)
	main.current_tool.select_subtool(0)

	main.city_toolbar.brush_size_input.value = 5
	main.city_toolbar.brush_shape_input.select(1)
	main.city_toolbar.brush_shape_input.item_selected.emit(1)
	var brush: Array[Vector2i] = main.map_view.selection.brush_tiles(Vector2i(8, 8))
	assert(brush.size() == 21)
	main.current_tool.select_subtool(1)
	assert(main.map_view.brush_size == 5 and main.map_view.brush_round)
	main.current_tool.select_subtool(2)
	assert(not main.city_toolbar.brush_controls.visible)
	main.current_tool.select_subtool(3)
	assert(main.city_toolbar.brush_controls.visible)
	assert(main.map_view.brush_size == 5)
	for tool in 4:
		var expected := TerrainToolIcons.terrain_action(
			main.asset_state.asset_source.assets.city_ui_graphics,
			["tree", "water", "stream", "forest"][tool],
		)
		assert(PixelArtTexture.unwrap(main.camera_input.tool_button_icon(1, tool)).get_image().get_data()
			== expected.get_image().get_data())
