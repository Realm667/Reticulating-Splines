extends SceneTree
## UI entry points and accounting through the existing monthly budget settlement.

class HeldPreview extends CityPreviewJob:
	var done := false
	var joined := false

	func finished() -> bool:
		return done

	func join() -> void:
		assert(done, "A map switch must never wait on unfinished preview work")
		joined = true


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.gui_embed_subwindows = true
	await _region_navigation()
	_overview_models()
	await _backdrop_picking()
	await _region_fades()
	_snapshot_recovery()
	await _new_city_fields()
	await _administration_budget()
	_staged_conversion_and_switch()
	print("PASS region UI: game type, compatibility, grid sizes, administration settlement, reload and budget visibility")
	quit()


func _region_navigation() -> void:
	var view := RegionGridView.new()
	root.add_child(view)
	view.size = Vector2(320, 200)
	var state := {"edge": 4, "active": [0, 1], "cells": [{"cell": [0, 1], "own": true, "name": "First"}]}
	for rotation in 4:
		view.configure(state, rotation)
		for x in 4:
			for y in 4:
				var cell := Vector2i(x, y)
				assert(view.pick(view.cell_center(cell)) == cell, "Every rotated diamond selects its own grid cell")
		assert(view.pick(Vector2(-10, -10)).x < 0)
		for index in 4:
			var side := RegionProjection.neighbor_indices(rotation)[index]
			var world_direction: Vector2i = RegionRules.DIRECTIONS[(side + 2) & 3]
			assert(RegionProjection.project(Vector2(world_direction), Vector2(64, 32), rotation)
				== RegionProjection.project(Vector2(RegionRules.DIRECTIONS[index]), Vector2(64, 32)),
				"Region and Neighbors must share compass placement")
	var menu := CityMenuBar.new()
	var chosen: Array[Vector2i] = []
	view.cell_selected.connect(func(cell: Vector2i) -> void: chosen.append(cell))
	var target := Vector2i(1, 1)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = view.cell_center(target)
	press.pressed = true
	view._gui_input(press)
	assert(chosen.is_empty(), "A touch or mouse down cannot switch cities")
	var updated := state.duplicate(true)
	updated["funds"] = 123
	view.configure(updated, 3)
	press.pressed = false
	view._gui_input(press)
	assert(chosen == [target], "A click survives an ordinary summary refresh")
	press.pressed = true
	view._gui_input(press)
	var motion := InputEventMouseMotion.new()
	motion.position = press.position + Vector2(30, 0)
	view._gui_input(motion)
	motion.position = press.position
	view._gui_input(motion)
	press.pressed = false
	view._gui_input(press)
	assert(chosen.size() == 1, "Dragging out and back never activates a region cell")
	press.pressed = true
	view._gui_input(press)
	view.notification(Control.NOTIFICATION_APPLICATION_FOCUS_OUT)
	press.pressed = false
	view._gui_input(press)
	assert(chosen.size() == 1, "Focus loss cancels a pending region click")
	view.selected = target
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_ENTER
	view._gui_input(key)
	assert(chosen.size() == 2 and chosen.back() == target, "Keyboard activation remains available")
	root.add_child(menu)
	await process_frame
	menu.set_scenario_available(false)
	var popup := menu.windows_menu.get_popup()
	var map_index := popup.get_item_index(6)
	assert(popup.get_item_id(map_index + 1) == CityMenuBar.MENU_REGION)
	assert(popup.get_item_index(5) == -1, "Neighbors has one shared region entry point")
	assert(menu.ACTION_ITEMS.window_neighbors[1] == CityMenuBar.MENU_REGION)
	view.configure({"edge": 4, "occupied_only": true, "cells": [{"cell": [0, 0]}, {"cell": [3, 3]}]}, 0)
	view.selected = Vector2i.ZERO
	key.keycode = KEY_RIGHT
	view._gui_input(key)
	assert(view.selected == Vector2i(3, 3), "Keyboard navigation skips empty slots in older multiplayer regions")
	assert(view.pick(view.cell_center(Vector2i(1, 1))).x < 0, "Missing slots are not clickable territory")
	view.queue_free()
	menu.queue_free()
	await process_frame


func _overview_models() -> void:
	var document: Sc2File = Sc2xDocument.create_empty(32, "Local").document
	document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 1234)
	document.set_misc_u32(Sc2MiscLayout.ARCOLOGY_POPULATION, 5000)
	document.set_misc_u32(Sc2MiscLayout.NEIGHBORS, 1)
	document.set_misc_u32(Sc2MiscLayout.NEIGHBORS + 4, 4321)
	document.set_misc_u32(Sc2MiscLayout.NEIGHBORS + CityNeighbors.STRIDE, 0)
	var nearby := RegionOverviewModel.neighbors(CityState.from_document(document))
	assert(nearby.cells.size() == 5 and nearby.cells[0].population == 6234)
	assert(nearby.cells[1].cell == [2, 1] and nearby.cells[1].name == "Oak Creek" and nearby.cells[1].population == 4321)
	assert(nearby.cells[2].name == "Ocean", "Classic ocean and named neighbor records remain visible")
	var state := {"view_owner": "rival", "roster": [
		{"id": "me", "city": "Mine", "name": "Owner", "color": "00ff00", "population": 42},
		{"id": "rival", "city": "Other", "name": "Visitor", "color": "0000ff", "population": 200, "seat_status": "connected"}],
		"starts": {"me": {"slot": 0}, "rival": {"slot": 15}}}
	var model := RegionOverviewModel.multiplayer(state, "me")
	assert(model.edge == 4 and model.active == [3, 3] and model.cells.size() == 2)
	assert(model.cells[0].own and not model.cells[1].own and model.cells[1].color == "0000ff")
	assert(RegionOverviewModel.can_visit(model.cells[1]), "Legacy Region still visits every player's live city")
	state.region_campaign = {"edge": 3, "active": [0, 0], "cells": [
		{"cell": [0, 0], "owner": "me", "own": true, "name": "Mine", "seat_active": true},
		{"cell": [2, 2], "owner": "rival", "own": false, "name": "Other", "seat_active": true},
		{"cell": [2, 1], "owner": "rival", "own": false, "name": "Other archive"}]}
	model = RegionOverviewModel.multiplayer(state, "me")
	assert(model.active == [2, 2] and model.expansion and model.cells[1].player == "Visitor")
	assert(not RegionOverviewModel.can_visit(model.cells[2]), "Inactive rival cells cannot pretend to open another city")
	assert(state.region_campaign.active == [0, 0] and not state.region_campaign.cells[1].has("color"), "Display enrichment never mutates authoritative state")


func _backdrop_picking() -> void:
	var map := CityMapControl.new()
	root.add_child(map)
	map.size = Vector2(1000, 800)
	var document: Sc2File = Sc2xDocument.create_empty(32, "Active").document
	var city := CityState.from_document(document)
	map.set_city_view(city, CityMapSource.new(CityIsometricRenderer.output_size_for_view(CityIsometricRenderer.VIEW_LARGE, 32)))
	var image := Image.create(8, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.GRAY)
	var backdrop := map.region_backdrop
	var state := {"edge": 2, "active": [0, 0], "cells": [{"cell": [1, 0], "own": true}]}
	var chosen: Array[Vector2i] = []
	backdrop.requested = func(cell: Vector2i) -> void: chosen.append(cell)
	for rotation in 4:
		backdrop.configure(state, {}, null, rotation)
		backdrop.textures[Vector2i(1, 0)] = ImageTexture.create_from_image(image)
		var shape := backdrop.polygon(Vector2i(1, 0))
		var center := (shape[0] + shape[2]) * 0.5
		var scale := map.camera._view_scale()
		var screen := center * scale + map.camera._draw_offset(scale)
		assert(backdrop.pick(screen) == Vector2i(1, 0), "Frozen city picking follows all compass rotations")
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.position = screen
		press.pressed = true
		assert(backdrop.handle_button(press))
		press.pressed = false
		assert(backdrop.handle_button(press))
		await process_frame
		assert(chosen.back() == Vector2i(1, 0))
		var count := chosen.size()
		press.pressed = true
		backdrop.handle_button(press)
		press.pressed = false
		press.position += Vector2(30, 0)
		backdrop.handle_button(press)
		await process_frame
		assert(chosen.size() == count, "Dragging over a frozen city cannot switch maps")
		map.selection_start = Vector2i(3, 3)
		assert(not backdrop.handle_button(press), "A tool drag cannot trigger a city switch")
		map.selection_start = Vector2i(-1, -1)
	var delayed := HeldPreview.new()
	delayed.image = image
	backdrop.job = delayed
	backdrop.clear()
	assert(delayed.cancelled() and not delayed.joined, "Switching retires unfinished work without joining")
	backdrop.poll()
	assert(backdrop.textures.is_empty(), "Canceled previews cannot reappear in another city")
	delayed.done = true
	backdrop.poll()
	assert(delayed.joined and backdrop.textures.is_empty(), "Finished canceled work is reaped without publication")
	var cells: Array[Vector2i] = [Vector2i(3, 3), Vector2i(1, 0), Vector2i(2, 2), Vector2i(0, 1)]
	CityRegionBackdrop.prioritize(cells, Vector2i.ZERO)
	assert(cells[0].length_squared() == 1 and cells[1].length_squared() == 1)
	assert(cells.back() == Vector2i(3, 3), "Nearby city previews precede distant ones")
	map.queue_free()
	await process_frame


func _region_fades() -> void:
	var map := CityMapControl.new()
	root.add_child(map)
	map.size = Vector2(1000, 800)
	map.zoom_factor = 0.25
	var document: Sc2File = Sc2xDocument.create_empty(32, "Fade fixture").document
	map.set_city_view(CityState.from_document(document), CityMapSource.new(CityIsometricRenderer.output_size_for_view(CityIsometricRenderer.VIEW_LARGE, 32)))
	var backdrop := map.region_backdrop
	var state := {"edge": 2, "active": [0, 0], "cells": [{"cell": [0, 0], "own": true}, {"cell": [1, 0], "own": true}]}
	backdrop.configure(state, {}, null, 0)
	var image := Image.create(8, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	var texture := ImageTexture.create_from_image(image)
	var target := Vector2i(1, 0)
	var spacing := RegionProjection.project(Vector2(32 + 16, 0),
		Vector2(CityIsometricRenderer.HALF_WIDTH, CityIsometricRenderer.HALF_HEIGHT), 0)
	assert(backdrop.displacement(target) == spacing)
	backdrop.textures[target] = texture
	var polygon := backdrop.polygon(target)
	var point := (polygon[0] + polygon[2]) * 0.5 * map.camera._view_scale() + map.camera._draw_offset(map.camera._view_scale())
	backdrop.advance(0.5, point)
	assert(is_equal_approx(backdrop.opacity[target], 0.495), "Hover takes a full second to rise from 33 to 66 percent")
	backdrop.advance(0.5, point)
	assert(is_equal_approx(backdrop.opacity[target], 0.66))
	backdrop.advance(1.0, Vector2(-100, -100))
	assert(is_equal_approx(backdrop.opacity[target], 0.33), "Leaving returns smoothly to 33 percent")
	backdrop._switch_source = Vector2i.ZERO
	backdrop._switch_target = target
	backdrop._switch_compass = 0
	backdrop._prepared = {Vector2i.ZERO: texture, target: texture}
	backdrop._activation_expected = true
	var switched := state.duplicate(true)
	switched.active = [1, 0]
	var ready := [false]
	backdrop.live_ready = func() -> bool: return ready[0]
	backdrop.configure(switched, {}, null, 0)
	backdrop.advance(0.5, Vector2(-100, -100))
	assert(map.modulate.a == 0.0 and backdrop._fade_time == 0.0, "Keep the incoming frozen view until live graphics are ready")
	ready[0] = true
	backdrop.advance(0.5, Vector2(-100, -100))
	assert(is_equal_approx(map.modulate.a, 0.5) and backdrop._incoming != null)
	backdrop.advance(0.5, Vector2(-100, -100))
	assert(map.modulate.a == 1.0 and backdrop._incoming == null and not backdrop.busy())
	assert(backdrop.textures.has(Vector2i.ZERO), "The city being left remains a frozen neighbor after the crossfade")
	map.queue_free()
	await process_frame


func _snapshot_recovery() -> void:
	var regions := ApplicationRegions.new(null)
	regions._snapshot_queue = [Vector2i(2, 1)]
	regions._snapshot_request = Vector2i(1, 1)
	regions._snapshot_command = 12
	regions._command_resolved(11, {"ok": false})
	assert(regions._snapshot_request == Vector2i(1, 1), "An unrelated rejection cannot cancel a preview")
	regions._command_resolved(12, {"ok": false})
	assert(regions._snapshot_request.x < 0 and regions._snapshot_queue == [Vector2i(2, 1)],
		"Rejected previews release the queue and retain remaining cities")
	regions._snapshot_request = Vector2i(1, 1)
	regions._snapshot_command = 14
	regions._snapshot_started_msec = 100
	regions._expire_snapshot_request(100 + ApplicationRegions.SNAPSHOT_TIMEOUT_MSEC - 1)
	assert(regions._snapshot_command == 14)
	regions._expire_snapshot_request(100 + ApplicationRegions.SNAPSHOT_TIMEOUT_MSEC)
	assert(regions._snapshot_request.x < 0, "An absent response cannot stall the queue indefinitely")
	regions._snapshot_request = Vector2i(2, 1)
	regions._snapshot_command = 15
	regions._command_resolved(14, {"ok": true, "region_snapshot": {"cell": [1, 1]}})
	assert(regions._snapshot_request == Vector2i(2, 1), "A late reply cannot replace the next preview")
	regions._command_resolved(15, {"ok": true, "region_snapshot": {"cell": [9, 9]}})
	assert(regions._snapshot_request.x < 0, "Malformed coordinates release the queue without publishing")


func _new_city_fields() -> void:
	var dialog := preload("res://src/ui/startup/new_city_terrain_dialog.tscn").instantiate() as NewCityTerrainDialog
	root.add_child(dialog)
	await process_frame
	assert(dialog.region_edge() == 0)
	assert(not dialog.region_size_input.visible and dialog.classic_size.visible)
	assert(dialog.game_type_input.get_index() < dialog.city_name_input.get_parent().get_index())
	dialog.rules_tabs.current_tab = 1
	dialog.game_type_input.select(1)
	dialog.game_type_input.item_selected.emit(1)
	assert(not dialog.classic_size.visible)
	assert(dialog.region_size_input.visible and dialog.terrain_options().native_maps)
	for index in 3:
		dialog.region_size_input.select(index)
		assert(dialog.region_edge() == index + 2)
	dialog.reset_fields("Region test")
	assert(dialog.region_edge() == 0 and dialog.classic_size.visible)
	dialog.set_region_purchase(64, PackedInt32Array([0]), RegionTerrain.EdgeWater.SEA | RegionTerrain.EdgeWater.FRESH_WATER)
	assert(dialog.ocean_input.button_pressed and dialog.ocean_input.disabled)
	assert(dialog.river_input.button_pressed and dialog.river_input.disabled)
	assert(not dialog.terrain_options().ocean and not dialog.terrain_options().river)
	dialog.feature_inputs.canyon.button_pressed = true
	assert(dialog.feature_inputs.canyon.button_pressed and dialog.river_input.button_pressed,
		"The inherited river does not prevent a different interior landform")
	assert(dialog.terrain_options().size == 64 and dialog.terrain_options().smooth_slopes)
	assert(not dialog.rules_tabs.visible and not dialog.city_name_input.get_parent().get_parent().visible)
	assert(dialog.feature_inputs.canyon.visible and dialog.feature_inputs.ridge.visible)
	assert(dialog.done_button.disabled)
	dialog.candidate_valid = true
	dialog.show_region_purchase_quote({"price": 3900, "remaining": 6050, "administration": 1200,
		"flat": 20, "slope": 30, "water": 45}, false)
	assert(dialog.done_button.disabled and dialog._purchase_info.theme_type_variation == &"ErrorLabel")
	dialog.show_region_purchase_quote({"price": 3900, "remaining": 6050, "administration": 1200,
		"flat": 20, "slope": 30, "water": 45}, true)
	assert(not dialog.done_button.disabled and dialog._purchase_info.visible)
	dialog.invalidate()
	assert(dialog.done_button.disabled and not dialog._purchase_info.visible)
	dialog.reset_fields("Region test")
	assert(dialog.rules_tabs.visible and dialog.city_name_input.get_parent().get_parent().visible)
	assert(dialog.terrain_options().size == 128)
	assert(not dialog.ocean_input.disabled and not dialog.river_input.disabled)
	dialog.queue_free()
	await process_frame


func _staged_conversion_and_switch() -> void:
	var first := Sc2xDocument.create_empty(128, "First").document
	first.set_misc_i32(Sc2MiscLayout.FUNDS, 40000)
	var converted := ApplicationRegions.conversion_document(first)
	assert(converted.ok and converted.document != first, "Existing SC2X cities can enter a region")
	converted.document.set_misc_i32(Sc2MiscLayout.FUNDS, 1)
	assert(first.misc_i32(Sc2MiscLayout.FUNDS) == 40000, "Conversion preparation is isolated")
	assert(ApplicationRegions.conversion_document(EmptyCityTemplate.create()).ok, "Legacy single cities remain convertible")
	var region := RegionCampaign.new()
	assert(region.initialize_at(first, 2, 81, "local", Vector2i.ZERO).is_empty())
	var second := Sc2xDocument.create_empty(128, "Second").document
	second.set_misc_i32(Sc2MiscLayout.FUNDS, 2000)
	region.documents["1,0"] = second
	region.owners["1,0"] = "local"
	region.acquired["1,0"] = 0
	region.settled["1,0"] = 0
	assert(region.pack(first).is_empty())
	# A live edit after an earlier archive must remain in the city being left.
	first.set_misc_i32(Sc2MiscLayout.FUNDS, 39000)
	var staged := RegionCampaign.new()
	assert(staged.restore(first.duplicate_document(true)).is_empty())
	var result := ApplicationRegions.prepare_activation(staged, "1,0", "user://region-test.sc2x")
	assert(result.ok and result.document.misc_i32(Sc2MiscLayout.FUNDS) == 41000)
	assert(result.document.source_path == "user://region-test.sc2x")
	assert(region.active_cells.local == "0,0" and first.misc_i32(Sc2MiscLayout.FUNDS) == 39000)
	assert(second.misc_i32(Sc2MiscLayout.FUNDS) == 2000, "Preparing a switch cannot move live money")
	var restored := RegionCampaign.new()
	assert(restored.restore(result.document.duplicate_document(true)).is_empty())
	assert(restored.active_cells.local == "1,0" and restored.own_funds("local") == 41000)
	var rejected := RegionCampaign.new()
	assert(rejected.restore(first.duplicate_document(true)).is_empty())
	rejected.documents["0,0"].set_misc_i32(Sc2MiscLayout.FUNDS, 2147483647)
	var old_cell := rejected.active_cells.local
	assert(not ApplicationRegions.prepare_activation(rejected, "1,0", "").ok)
	assert(rejected.active_cells.local == old_cell, "Treasury overflow cannot publish a different active city")
	assert(not ApplicationRegions.prepare_activation(rejected, "9,9", "").ok)


func _administration_budget() -> void:
	var primary := Sc2xDocument.create_empty(128, "Primary").document
	primary.set_misc_u32(Sc2MiscLayout.CITY_DAYS, 150)
	primary.set_misc_i32(Sc2MiscLayout.FUNDS, 50000)
	var secondary := Sc2xDocument.create_empty(128, "Secondary").document
	secondary.set_misc_u32(Sc2MiscLayout.CITY_DAYS, 150)
	secondary.set_misc_i32(Sc2MiscLayout.FUNDS, 50000)
	var region := RegionCampaign.new()
	assert(region.initialize_at(primary, 2, 71, "local", Vector2i.ZERO).is_empty())
	region.documents["1,0"] = secondary
	region.owners["1,0"] = "local"
	region.acquired["1,0"] = 150
	region.settled["1,0"] = 150
	region.update_administration("1,0", 150)
	var baseline := CityState.from_document(secondary.duplicate_document(true))
	baseline.document.sc2x_extra_entries.erase(RegionCampaign.ADMIN_ENTRY)
	var random := SimRandom.new(secondary.sc2x_metadata.process_random)
	for day in range(175, 276, 25):
		baseline.set_age_in_days(day)
		assert(BudgetPhase.run(baseline, random, true).ok)
		# The application advances the active city before settling the region.
		primary.set_misc_u32(Sc2MiscLayout.CITY_DAYS, day)
		region.advance(day)
		assert(secondary.misc_i32(Sc2MiscLayout.FUNDS) == baseline.funds() - (day - 150) * 4,
			"Inactive ordinary budgets and daily administration must each settle exactly once")
	assert(secondary.misc_u32(Sc2MiscLayout.YEAR_END) == 1, "The native budget marks year end during December")
	var report := RegionCampaign.administration_report(secondary)
	assert(report.ytd == 500 and report.remaining == 100,
		"December retains the last month's unpaid administration costs")
	var dialog := preload("res://src/ui/city_windows/budget_dialog.tscn").instantiate() as BudgetDialog
	root.add_child(dialog)
	dialog.set_city(CityState.from_document(secondary))
	dialog.open_budget(BudgetPhase.funding_values(dialog.city), false, true)
	await process_frame
	assert(dialog.administration_nodes[0].visible)
	assert((dialog.administration_nodes[2] as Label).text == BudgetReport.currency(-500))
	assert(dialog.total_labels[3].text == BudgetReport.currency(dialog.city.funds() + dialog.report.ytd_cash - 100),
		"Forecast deducts only the remaining fee, not already paid administration")
	dialog.hide()
	assert(region.pack(primary).is_empty())
	var restored := RegionCampaign.new()
	assert(restored.restore(primary.duplicate_document(true)).is_empty())
	for day in [300, 325]:
		baseline.set_age_in_days(day)
		assert(BudgetPhase.run(baseline, random, true).ok)
		primary.set_misc_u32(Sc2MiscLayout.CITY_DAYS, day)
		restored.documents[restored.active_cells.local].set_misc_u32(Sc2MiscLayout.CITY_DAYS, day)
		region.advance(day)
		restored.advance(day)
		assert(secondary.misc_i32(Sc2MiscLayout.FUNDS) == baseline.funds() - (day - 150) * 4)
		assert(restored.own_funds("local") == region.own_funds("local"), "Reloading preserves settlement dates")
		var before := region.own_funds("local")
		region.advance(day)
		assert(region.own_funds("local") == before, "Repeated processing cannot charge fees twice")
		if day == 300:
			assert(RegionCampaign.administration_report(secondary).ytd == 0)
	dialog.set_city(CityState.from_document(primary))
	dialog.open_budget(BudgetPhase.funding_values(dialog.city), false, true)
	assert(not dialog.administration_nodes[0].visible, "The first city has no administration charge")
	dialog.queue_free()
	await process_frame
