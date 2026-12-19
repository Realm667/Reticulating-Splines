extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	root.gui_embed_subwindows = true
	root.size = Vector2i(1000, 480)
	var dialog := (load("res://src/ui/settings/app_settings_dialog.tscn") as PackedScene).instantiate() as AppSettingsDialog
	root.add_child(dialog)
	dialog.popup_centered()
	dialog.tabs.current_tab = dialog.visual_tab.get_index()
	var tab := dialog.visual_tab
	assert(tab.building_mix_panel.get_parent() == tab.pages[-1])
	tab.building_mix_panel.show_values({"enabled": true, "original_weight": 30})
	_check_cloud_settings(tab)
	_check_performance_indicator(tab)
	_check_building_lighting(tab)
	var defaults := VisualEnhancementOptions.normalize({})
	(tab.controls.tree_shadows_enabled as CheckBox).button_pressed = false
	assert(not tab.selected_values().tree_shadows_enabled)
	tab.show_values(defaults)
	assert((tab.controls.tree_shadows_enabled as CheckBox).button_pressed)
	assert((tab.controls.tilt_shift_strength as SpinBox).editable)
	(tab.controls.tilt_shift_enabled as CheckBox).button_pressed = false
	assert(not (tab.controls.tilt_shift_strength as SpinBox).editable)
	(tab.controls.tilt_shift_enabled as CheckBox).button_pressed = true
	assert((tab.controls.tilt_shift_strength as SpinBox).editable)
	(tab.controls.tilt_shift_strength as SpinBox).value = 65.0
	assert(tab.selected_values().tilt_shift_strength == 0.65)
	tab.show_values(defaults)
	assert(tab.terrain_strength_slider.value == 50.0)
	tab.terrain_strength_slider.value = 75.0
	assert(tab.selected_values().nature_terrain_strength == 0.75)
	(tab.controls.nature_terrain_strength as SpinBox).value = 20.0
	assert(tab.terrain_strength_slider.value == 20.0)
	(tab.controls.nature_terrain_enabled as CheckBox).button_pressed = false
	assert(not tab.terrain_strength_slider.editable and not (tab.controls.nature_terrain_strength as SpinBox).editable)
	tab.show_values(defaults)
	assert(tab.terrain_strength_slider.editable and tab.terrain_strength_slider.value == 50.0)
	var custom := VisualEnhancementOptions.normalize({"day_mode": 1, "day_hour": 7.5,
		"night_light_strength": 65.0, "weather_mode": 2, "weather_fixed": 6,
		"lut_folder": "user://profiles", "lut_path": "user://colors.png", "brightmap_folder": "masks"})
	tab.show_values(custom)
	var notifications := [0]
	dialog.settings_changed.connect(func() -> void: notifications[0] += 1)
	var clock := tab.controls.day_hour as VisualTimeEdit
	AppLocalization.select("en")
	assert(clock.text == "7:30 AM" and clock.value == 7.5)
	AppLocalization.select("ko")
	assert(clock.text == "오전 7:30" and clock.value == 7.5)
	clock.text = "오후 9:45"
	assert(clock.pending_value() == 21.75)
	AppLocalization.select("pt_BR")
	assert(clock.text == "07:30" and AppLocalization.date_text(1927, 10, 13) == "13/10/1927")
	assert(DisplayNumberFormat.format(14050) == "14.050")
	AppLocalization.select("en")
	clock.text = "9:45 AM"
	clock.text_submitted.emit(clock.text)
	assert(tab.selected_values().day_hour == 9.75 and notifications[0] == 1)
	clock.focus_exited.emit()
	assert(notifications[0] == 1, "Unchanged focus exit applied settings again")
	for invalid in ["24:00", "12:60", "-1:15", "abc", "12"]:
		clock.text = invalid
		clock.commit()
		assert(clock.value == 9.75 and notifications[0] == 1)
	clock.value = 23.99
	clock.commit()
	assert(clock.value == 23.99, "Displaying HH:MM rounded the stored value")
	clock.value = 0.0
	var up := InputEventKey.new()
	up.keycode = KEY_UP
	up.pressed = true
	clock._gui_input(up)
	assert(clock.value == 0.25)
	custom.tree_growth_enabled = true
	tab.show_values(custom)
	for level in 5:
		notifications[0] = 0
		tab.preset_selector.item_selected.emit(level)
		var values := tab.selected_values()
		assert(notifications[0] == 1)
		assert(values == VisualEnhancementOptions.preset(level, custom))
		assert(values.tree_growth_enabled and values.lut_folder == custom.lut_folder)
		assert(values.lut_path == custom.lut_path and values.brightmap_folder == custom.brightmap_folder)
		assert(tab.preset_selector.selected == level)
		assert(tab.building_mix_panel.options.enabled and tab.building_mix_panel.options.original_weight == 30, "Visual presets must preserve building choices")
	tab._apply_preset(0)
	for field in VisualEnhancementOptions.FIELDS:
		if field[2] == "bool" and field[0] not in VisualEnhancementOptions.PRESET_INDEPENDENT:
			assert(not tab.selected_values()[field[0]])
	tab._apply_preset(4)
	assert(not tab.selected_values().night_daytime_enabled)
	assert(tab.selected_values().day_enabled and tab.selected_values().brightmaps and tab.selected_values().rain_lights_enabled)
	(tab.controls.cloud_enabled as CheckBox).button_pressed = false
	assert(tab.preset_selector.selected == 5, "Manual edits must be shown as custom")
	assert((tab.dependency_hints.cloud_mode as Label).visible)
	assert(not (tab.dependency_hints.weather_mode as Label).visible)
	(tab.controls.season_enabled as CheckBox).button_pressed = false
	assert((tab.dependency_hints.season_water_strength as Label).visible)
	(tab.controls.brightmaps as CheckBox).button_pressed = false
	assert((tab.dependency_hints.night_daytime_enabled as Label).visible)
	tab.show_values(custom)
	tab.select_category(3)
	await process_frame
	await process_frame
	tab.page_scroll.scroll_vertical = 80
	var scroll := tab.page_scroll.scroll_vertical
	assert(scroll > 0, "Fixture must exercise a scrolling category")
	tab.select_category(0)
	await process_frame
	await process_frame
	tab.select_category(3)
	await process_frame
	await process_frame
	assert(tab.page_scroll.scroll_vertical == scroll, "Category scroll position was lost")
	var mix := tab.building_mix_panel
	var applied_mix: Array[Dictionary] = []
	mix.applied.connect(func(value: Dictionary) -> void: applied_mix.append(value))
	var seed: int = mix.options.seed
	(mix.body.get_child(0) as CheckBox).button_pressed = false
	dialog.hide()
	assert(applied_mix.size() == 1 and not applied_mix[0].enabled and applied_mix[0].seed == seed)
	mix.show_values(applied_mix[0])
	dialog.show_values(0.5, 0.5, false)
	assert(not (mix.body.get_child(0) as CheckBox).button_pressed)
	await process_frame
	await process_frame
	assert(dialog.tabs.get_current_tab_control() == tab and tab.selected_category == 3)
	assert(tab.page_scroll.scroll_vertical == scroll)
	# Closing while a category restore is queued must cancel its callback.
	# The earlier short viewport exercises scrolling. Review translated dialog fit
	# at the normal application size, above the settings window's minimum height.
	root.size = Vector2i(1280, 900)
	for locale in AppLocalization.codes():
		AppLocalization.select(locale)
		for category in tab.pages.size():
			tab.select_category(category)
			await process_frame
			await process_frame
			assert(dialog.size.x <= root.size.x and dialog.size.y <= root.size.y, "%s visual settings %s exceed viewport %s" % [locale, dialog.size, root.size])
			for button: Button in tab.category_buttons:
				var text_width := button.get_theme_font("font").get_string_size(tr(button.text), HORIZONTAL_ALIGNMENT_LEFT, -1, button.get_theme_font_size("font_size")).x
				assert(text_width <= button.size.x, "%s category text exceeds button" % locale)
	AppLocalization.select("en")
	tab._schedule_scroll_restore(3)
	dialog.free()
	await process_frame
	print("PASS: visual settings reset scope, undo, time input, dependencies, single notifications and session navigation")
	quit()


func _check_cloud_settings(tab: VisualEnhancementsTab) -> void:
	for enabled in [false, true]:
		var migrated := VisualEnhancementOptions.normalize({"cloud_enabled": enabled, "weather_fog_enabled": not enabled})
		assert(migrated.cloud_enabled == enabled and migrated.cloud_mode == 0)
		assert(not migrated.has("weather_fog_enabled"), "Retired fog switch must not survive normalization")
	assert(VisualEnhancementOptions.normalize({"cloud_mode": -1}).cloud_mode == 0)
	assert(VisualEnhancementOptions.normalize({"cloud_mode": 9}).cloud_mode == 6)
	assert(VisualEnhancementOptions.normalize({"cloud_mode": "Fog"}).cloud_mode == 0)
	assert(not tab.controls.has("weather_fog_enabled"))
	var choice := tab.controls.cloud_mode as OptionButton
	assert(choice.item_count == 7)
	var notifications := [0]
	var count_change := func() -> void: notifications[0] += 1
	tab.changed.connect(count_change)
	for mode in range(7):
		tab.show_values({"cloud_mode": (mode + 1) % 7, "day_hour": 7.5})
		notifications[0] = 0
		choice.select(mode)
		choice.item_selected.emit(mode)
		var selected := tab.selected_values()
		assert(selected.cloud_mode == mode and notifications[0] == 1)
		tab.show_values(selected)
		assert(choice.selected == mode, "Cloud selection did not survive reopening")
		(tab.controls.weather_enabled as CheckBox).button_pressed = false
		assert(not choice.disabled and tab.selected_values().cloud_mode == mode)
		assert((tab.dependency_hints.cloud_mode as Label).visible == (mode == 0))
		(tab.controls.cloud_enabled as CheckBox).button_pressed = false
		assert(choice.disabled and (tab.dependency_hints.cloud_mode as Label).visible)
		for key in ["cloud_density", "cloud_shadow_strength", "cloud_speed"]:
			assert(not (tab.controls[key] as SpinBox).editable)
		(tab.controls.cloud_enabled as CheckBox).button_pressed = true
		assert(not choice.disabled and tab.selected_values().cloud_mode == mode)
		for key in ["cloud_density", "cloud_shadow_strength", "cloud_speed"]:
			assert((tab.controls[key] as SpinBox).editable)
	(tab.controls.weather_enabled as CheckBox).button_pressed = true
	assert((tab.dependency_hints.cloud_mode as Label).visible)
	(tab.controls.fog_density as SpinBox).value = 100.0
	(tab.controls.cloud_density as SpinBox).value = 15.0
	assert(tab.selected_values().fog_density == 1.0 and tab.selected_values().cloud_density == 0.15)
	tab.changed.disconnect(count_change)


func _check_performance_indicator(tab: VisualEnhancementsTab) -> void:
	tab._apply_preset(0)
	assert(tab.performance_bar.value == 0.0, "Vanilla has no extra graphics load")
	(tab.controls.tree_shadows_enabled as CheckBox).button_pressed = true
	assert(tab.performance_bar.value == 0.0, "Shadows require enhanced forests")
	(tab.controls.nature_forests_enabled as CheckBox).button_pressed = true
	assert(tab.performance_bar.value > 0.0)
	(tab.controls.nature_forests_enabled as CheckBox).button_pressed = false
	var reflections := tab.controls.water_reflections as OptionButton
	reflections.select(1)
	reflections.item_selected.emit(1)
	var reflection_cost := tab.performance_bar.value
	assert(reflection_cost > 0.0)
	(tab.controls.brightmaps as CheckBox).button_pressed = true
	assert(tab.performance_bar.value == reflection_cost, "Inactive lighting adds no load")
	(tab.controls.night_daytime_enabled as CheckBox).button_pressed = true
	assert(tab.performance_bar.value > reflection_cost)
	(tab.controls.tilt_shift_enabled as CheckBox).button_pressed = true
	var with_blur := tab.performance_bar.value
	(tab.controls.tilt_shift_strength as SpinBox).value = 0.0
	assert(tab.performance_bar.value < with_blur, "Zero blur strength disables the blur pass")
	tab._apply_preset(4)
	assert(tab.performance_bar.value == 100.0)
	var displayed_total := 0
	for label: Label in tab.performance_labels.values():
		displayed_total += int(label.text.trim_suffix("%"))
	assert(displayed_total == 100, "The options add up to the displayed total")
	var with_clouds := tab.performance_bar.value
	(tab.controls.cloud_enabled as CheckBox).button_pressed = false
	assert(tab.performance_bar.value < with_clouds)
	for key in ["cloud_enabled", "cloud_shadow_strength", "fog_density"]:
		assert(tab.performance_labels[key].text == "0%")
	var fixed_fog := tab.selected_values()
	fixed_fog.merge({"cloud_enabled": true, "cloud_mode": VisualEnhancementOptions.FIXED_FOG_MODE,
		"weather_enabled": false}, true)
	tab.show_values(fixed_fog)
	assert(tab.performance_labels.cloud_enabled.text == "0%" and tab.performance_labels.cloud_shadow_strength.text == "0%")
	assert(tab.performance_labels.fog_density.text != "0%")


func _check_building_lighting(tab: VisualEnhancementsTab) -> void:
	tab._apply_preset(0)
	assert(not tab.selected_values().spill_enabled and not tab.spill_slider.editable)
	tab._apply_preset(4)
	assert(tab.selected_values().spill_enabled and tab.spill_slider.editable)
	assert(tab.spill_slider.value == 70.0 and tab.selected_values().spill_quality == 2)
	var high := tab.performance_bar.value
	tab.spill_slider.value = 35.0
	assert(tab.selected_values().spill_strength == 35.0)
	var quality := tab.controls.spill_quality as OptionButton
	quality.select(0)
	quality.item_selected.emit(0)
	assert(tab.performance_bar.value == high - 2)
	(tab.controls.spill_enabled as CheckBox).button_pressed = false
	assert(not tab.spill_slider.editable and quality.disabled and tab.performance_bar.value == high - 3)
	tab._apply_preset(4)
	(tab.controls.brightmaps as CheckBox).button_pressed = false
	assert(not tab.spill_slider.editable and quality.disabled)
	tab._apply_preset(4)
