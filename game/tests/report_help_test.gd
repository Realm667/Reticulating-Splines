extends SceneTree

const AppFixture = preload("res://tests/support/app_fixture.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1280, 900)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as CityApplication
	AppFixture.configure(main)
	root.add_child(main)
	await process_frame
	main.city_files._load_city_unchecked(GeneratedCityFixture.path(128))
	main.frame.select_speed(GameSpeedController.Speed.PAUSED)
	var reports := main.city_dialogs
	main.regions._build_window()
	var languages := ["de", "fr", "it", "es", "ko", "pt_BR", "en"]
	for pair in [
		[main.reports._open_industry_window, reports.industry_window],
		[main.reports._open_population_window, reports.population_window],
		[main.reports._open_graph_window, reports.graph_window],
		[reports.simnation_window.show_city.bind(main.document_state.city), reports.simnation_window],
		[main.reports._open_simnation_window, main.regions.window],
		[main.reports.city_map.open_window, reports.city_map_window],
		[main.reports._open_ordinance_window, reports.ordinance_window],
		[main.budget.open_manual_budget, reports.budget_dialog],
	]:
		pair[0].call()
		await process_frame
		await process_frame
		await process_frame
		var window := pair[1] as Window
		assert(window.visible, str(window.name))
		var helper = window.get_node("ReportHelp")
		assert(helper.button.is_visible_in_tree() and helper.button.size.x > 0)
		assert(Rect2(Vector2.ZERO, Vector2(window.size)).encloses(helper.button.get_global_rect()), str(window.name, window.size, helper.button.get_global_rect()))
		if window is CityIndustryWindow:
			var chart := reports.industry_window.industry_control
			chart.set_mode(IndustryWindowControl.Mode.TAX_RATES)
			var before := main.document_state.current_document.content_snapshot()
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.position = chart.global_position + chart._plot_rect().get_center()
			event.shift_pressed = true
			event.pressed = true
			window.push_input(event, true)
			await process_frame
			assert(not chart.dragging_tax and helper.topics.selected > 0)
			assert(main.document_state.current_document.content_snapshot() == before)
		else:
			helper.button.pressed.emit()
		assert(helper.dialog.visible and not helper.explanation.text.is_empty())
		await process_frame
		await process_frame
		if not languages.is_empty():
			AppLocalization.select(languages.pop_front())
			await process_frame
		assert(helper.dialog.title == TranslationServer.translate("Report help"))
		assert(helper.explanation.size.x > 0 and helper.explanation.size.y > 0)
		helper.dialog.hide()
		window.hide()
		await process_frame
	main.queue_free()
	await process_frame
	print("PASS: report help and non-editing help clicks")
	quit()
