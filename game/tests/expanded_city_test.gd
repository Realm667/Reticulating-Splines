extends SceneTree
## The complete Expanded document, tools, rotation and authored graphics path.

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL: " + message)


func _run() -> void:
	var document := Sc2xDocument.create_empty(64, "Expanded test").document
	var city := CityState.from_document(document)
	check(not ExpandedRules.available(city, 0), "Classic never offers Expanded rewards")
	var before := document.content_snapshot()
	NativeSimulationBridge.run("expanded.unlock", city, null, null, null)
	check(before == document.content_snapshot(), "Classic unlock is a no-op")
	check(ExpandedRules.enable(document).is_empty(), "Expanded conversion")
	city = CityState.from_document(document)
	check(city.is_valid(), city.load_error)
	city.set_funds(1000000)
	_check_landmarks()
	_check_reward_palette(city)
	var legacy := ExpandedRules.data(city).duplicate()
	BinaryData.write_u32_be(legacy, 12, 255)
	document.find_chunk("XEXP").set_decoded_payload(legacy)
	check(ExpandedRules.available(city, ExpandedRules.MALL), "EXP1 unlock from historic peak")
	var old_save := Sc2File.new()
	check(old_save.parse(document.serialize().data) and "rs.supermall.v1" not in old_save.sc2x_metadata.required_features,
		"Unbuilt mall keeps EXP1 compatibility")
	var planner := preload("res://src/multiplayer/mayor_planner.gd").new()
	planner.city = city
	planner.plan = {"origin": 0}
	var sites := planner.Sites.new(planner)
	var edge := city.index_of(22, 63)
	city.tile_flags[edge] |= Sc2TileFlags.POWERED
	var action := sites.place(5, 17, Vector2i(20, 55), 12)
	check(sites.live_edge(Vector2i(20, 55), 12, false, 8) and action.get("start") == [25, 58], "Mayor builds a 12 by 8 site at the powered edge")
	city.tile_flags[edge] &= ~Sc2TileFlags.POWERED
	document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 4000000)
	NativeSimulationBridge.run("expanded.unlock", city, null, null, null)
	var rng := SimRandom.new(123)
	var lfsr := SimLfsrRandom.new(17)
	var positions: Array[Vector2i] = [Vector2i(6, 6), Vector2i(16, 6), Vector2i(26, 6), Vector2i(36, 6),
		Vector2i(6, 20), Vector2i(16, 20), Vector2i(26, 20), Vector2i(36, 20), Vector2i(25, 42)]
	for kind in ExpandedRules.NAMES.size():
		check(ToolAvailability.is_available(city, 5, 9 + kind), "reward unlocked")
		var state := ToolEditState.normal(city, CityViewMode.Mode.CITY, 5, 9 + kind)
		check(state.enabled and state.area == ExpandedRules.AREAS[kind], "tool cursor and dispatch")
		var cost := city.funds()
		var built := BuildingCommand.apply(city, 5, 9 + kind, positions[kind], lfsr, rng)
		check(built.ok, "place %s: %s" % [ExpandedRules.NAMES[kind], built.error])
		check(city.funds() == cost - ExpandedRules.COSTS[kind], "authoritative cost")
		check(built.tile_indices.size() == (96 if kind == ExpandedRules.MALL else ExpandedRules.AREAS[kind] * ExpandedRules.AREAS[kind]), "complete footprint")
		check(not ToolAvailability.is_available(city, 5, 9 + kind), "one instance")
		check(ExpandedRules.at(city, positions[kind]) == kind, "query anywhere in parcel")
		if kind in [7, ExpandedRules.MALL]:
			check(BuildingCommand.undo(city, built, lfsr, rng).ok, "large reward undo")
			check(ExpandedRules.available(city, kind), "undo restores availability")
			check(BuildingCommand.apply(city, 5, 9 + kind, positions[kind], lfsr, rng).ok, "rebuild")
	check(rng.state == 123 and lfsr.state == 17, "placement does not consume Classic RNG")
	check(ExpandedRules.budget(city).annual == 5520, "annual upkeep for nine rewards")
	check(BuildingSites.footprint(positions[8], 12) == Rect2i(20, 39, 12, 8), "mall placement preview")
	var records := ExpandedRules.render_records(city)
	for turn in 4:
		check(CityRotationCommand.apply(city, false).ok, "rotate large rewards")
		check(CityState.from_document(document).is_valid(), "rotated identity matches occupancy")
		var mall := ExpandedRules.site(ExpandedRules.data(city), ExpandedRules.MALL)
		check(mall.size == (Vector2i(8, 12) if turn % 2 == 0 else Vector2i(12, 8)), "mall rotation")
		check(ExpandedRules.at(city, mall.end - Vector2i.ONE) == ExpandedRules.MALL, "last cell belongs to mall")
	check(records == ExpandedRules.render_records(city), "four turns restore footprints")
	var serialized := document.serialize()
	check(serialized.ok, "serialize Expanded SC2X")
	var loaded := Sc2File.new()
	check(loaded.parse(serialized.data), "parse Expanded SC2X")
	check(loaded.find_chunk("XEXP") != null, "extension survives save")
	check("rs.supermall.v1" in loaded.sc2x_metadata.required_features, "old readers must reject mall saves")
	var loaded_city := CityState.from_document(loaded)
	check(loaded_city.is_valid(), loaded_city.load_error)
	check(records == ExpandedRules.render_records(loaded_city), "all nine identities survive load")
	var removed := DemolishCommand.apply_path(city, 0, 0, [Vector2i(31, 46)], rng)
	check(removed.ok and removed.tile_indices.size() == 96, "remove mall from corner")
	check(DemolishCommand.undo(city, removed, rng).ok, "restore mall")
	removed = DemolishCommand.apply_path(city, 0, 0, [positions[7]], rng)
	check(removed.ok and removed.tile_indices.size() == 36, "demolition removes whole parcel")
	check(DemolishCommand.undo(city, removed, rng).ok, "demolition undo restores identity")
	var pack := FixtureGraphics.pack()
	ExpandedGraphics.apply(pack.large_sprites)
	ExpandedGraphics.apply(pack.small_medium_sprites)
	CityBrightmaps.load_archive(pack.large_sprites, "", "large")
	for view in 3:
		var archive := pack.large_sprites if view == 2 else pack.small_medium_sprites
		var builder := CityGpuBuildContext.new()
		var render_error := builder.prepare(city, pack.palette, archive, view)
		check(render_error.is_empty(), "render configured: " + render_error)
		var rendered := builder.builder.build(Rect2i(0, 0, 2112, 1920), -1)
		check(not rendered.has("error"), "native renderer accepts large rewards")
		for kind in ExpandedRules.NAMES.size():
			var id := ExpandedRules.FIRST_SPRITE + view * 500 + kind
			check(archive.find_sprite(id) != null and archive.visual_emission.has(id), "day and emission registered")
	if loaded.find_chunk("XEXP") != null:
		loaded.find_chunk("XEXP").set_decoded_payload(PackedByteArray([1]))
	check(not CityState.from_document(loaded).is_valid(), "malformed extension rejected")
	print("expanded_city_test: %d failures" % failures)
	quit(0 if failures == 0 else 1)


func _check_landmarks() -> void:
	var doc := Sc2xDocument.create_empty(64, "Jury").document
	doc.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 50000)
	check(ExpandedRules.enable(doc).is_empty(), "Expanded competition")
	var city := CityState.from_document(doc)
	var engine := SimulationEngine.new(city)
	engine.refresh_city_status()
	var data := ExpandedRules.data(city)
	var selected: Array[int] = []
	for i in LandmarkRules.COUNT:
		if LandmarkRules.available(data, i):
			selected.append(i)
	check(selected.size() == 3, "Three designs at 50,000")
	if selected.is_empty():
		return
	var i := selected.front() as int
	var point := Vector2i(12, 13)
	var rng := SimRandom.new(9)
	city.set_funds(500000)
	var placement := BuildingCommand.apply(city, 5, 32 + i, point, SimLfsrRandom.new(9), rng)
	check(placement.ok, "Mixed financing placement: " + placement.error)
	if not placement.ok:
		return
	data = ExpandedRules.data(city)
	var bill := LandmarkRules.statement(data)
	check(city.funds() == 500000 - bill.paid and bill.remaining == 4 * bill.paid, "20% initial payment")
	check(ExpandedRules.at(city, point) == 9 + i and not LandmarkRules.built(data, i), "Query construction site")
	city.set_age_in_days(LandmarkRules.value(data, LandmarkRules.NEXT))
	engine.refresh_city_status()
	data = ExpandedRules.data(city)
	check(city.funds() == 500000 - bill.paid - bill.rate, "Installment matches the quote")
	var save := Sc2File.new()
	check(save.parse(doc.serialize().data) and "rs.landmarks.v1" in save.sc2x_metadata.required_features, "EXP3 feature")
	var loaded := CityState.from_document(save)
	check(loaded.is_valid() and ExpandedRules.data(loaded) == data, "Restore construction and interest")
	var funds := loaded.funds()
	var removed := DemolishCommand.apply_path(loaded, 0, 0, [point], rng)
	check(removed.ok and loaded.funds() == funds - LandmarkRules.statement(data).penalty, "Only future interest is due")
	check(DemolishCommand.undo(loaded, removed, rng).ok and ExpandedRules.data(loaded) == data and loaded.funds() == funds, "Restore loan on undo")
	loaded.set_age_in_days(LandmarkRules.value(data, LandmarkRules.START) + 25 * LandmarkRules.value(data, LandmarkRules.TERM))
	SimulationEngine.new(loaded).refresh_city_status()
	check(LandmarkRules.built(ExpandedRules.data(loaded), i), "Completion after restore")
	loaded.document.sc2x_extra_entries[LandmarkRules.NAME_ENTRY] = JSON.stringify({str(i): "Skyline"}).to_utf8_buffer()
	var named := Sc2File.new()
	check(named.parse(loaded.document.serialize().data), "Named landmark save")
	var restored := CityState.from_document(named)
	check(LandmarkRules.title(restored, i) == "Skyline" and LandmarkRules.built(ExpandedRules.data(restored), i), "Name and benefit survive loading")
	# Isolate the forecast from the draw order. A discount must never erase the only bond.
	var projection := ExpandedRules.data(restored).duplicate()
	for index: int in [3, 4, 10]:
		BinaryData.write_u32_be(projection, LandmarkRules.record(index) + 12, 1)
	restored.document.find_chunk("XEXP").set_decoded_payload(projection)
	restored.set_age_in_days(0)
	var rates := PackedInt32Array()
	rates.resize(Sc2BudgetLayout.COUNT)
	for category: int in [Sc2BudgetLayout.BONDS, Sc2BudgetLayout.ROAD, Sc2BudgetLayout.COMMERCIAL]:
		var bonds := category == Sc2BudgetLayout.BONDS
		restored.document.set_misc_i32(BudgetPhase.MISC_BUDGETS + category * Sc2BudgetLayout.RECORD_SIZE, 1 if bonds else 100)
		rates[category] = 50000 if bonds else 7
	var forecast := BudgetReport.capture(restored, rates)
	check(forecast.history_costs[Sc2BudgetLayout.BONDS][11] == 1 and forecast.history_rates[Sc2BudgetLayout.BONDS][11] == 45000, "Discount the rate, preserve principal")
	check(forecast.history_costs[Sc2BudgetLayout.ROAD][11] == 85 and forecast.history_costs[Sc2BudgetLayout.COMMERCIAL][11] == 105, "Transport and tax forecasts")


func _check_reward_palette(city: CityState) -> void:
	var palette := CityChildToolPalette.new()
	root.add_child(palette)
	palette.build()
	palette.show_tool_group(5, city)

	for step in ExpandedRules.ORDER.size():
		var kind: int = ExpandedRules.ORDER[step]
		var index := ExpandedRules.FIRST_TOOL + kind
		var button := palette.buttons[index] as Button
		var tool := ToolCatalog.tool(5, index)
		if kind == ExpandedRules.MALL:
			check("12 x 8" in button.tooltip_text, "Supermall footprint in palette")
		check(tool.cost == ExpandedRules.COSTS[kind] and tool.area == ExpandedRules.AREAS[kind], "Palette cost and area")
		city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, ExpandedRules.THRESHOLDS[kind] - 1)
		NativeSimulationBridge.run("expanded.unlock", city, null, null, null)
		palette.refresh_availability(city, 5, index, false)
		check(button.visible and button.disabled, "Next reward visible below threshold")
		if step + 1 < ExpandedRules.ORDER.size():
			check(not palette.buttons[ExpandedRules.FIRST_TOOL + ExpandedRules.ORDER[step + 1]].visible, "Later reward stays hidden")

		city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, ExpandedRules.THRESHOLDS[kind])
		NativeSimulationBridge.run("expanded.unlock", city, null, null, null)
		palette.refresh_availability(city, 5, index, false)
		check(button.visible and not button.disabled, "Unlock at threshold")
		var tooltip := button.tooltip_text
		check(palette.show_tool_group(5, city, Callable(), index) == index, "Preserve available selection")
		check(palette.buttons[index].tooltip_text == tooltip and not palette.buttons[index].disabled, "Refresh matches reopen")

	palette.queue_free()
