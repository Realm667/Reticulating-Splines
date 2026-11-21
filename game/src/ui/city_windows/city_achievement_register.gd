class_name CityAchievementRegister
extends QolDialog
## Two-column register with details for the selected city achievement.

const View = preload("res://src/ui/city_windows/city_achievement_presentation.gd")
const Ledger = preload("res://src/model/city_achievement_ledger.gd")

var _source: CityAchievements
var _selected := "budget"
var _header: Label
var _city_context: Label
var _total: Label
var _body: BoxContainer
var _roster_scroll: ScrollContainer
var _roster: VBoxContainer
var _detail: VBoxContainer
var _rows: Dictionary[String, Button] = {}


func _ready() -> void:
	title = "City achievements"
	wrap_controls = false
	min_size = Vector2i(300, 250)
	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 12)
	column.add_child(header_row)
	header_row.add_child(View.seal("mayor", 40, true))
	var headings := VBoxContainer.new()
	headings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	headings.add_theme_constant_override("separation", 1)
	header_row.add_child(headings)
	_header = _label("", 20)
	_header.theme_type_variation = &"SectionHeading"
	headings.add_child(_header)
	_city_context = _label("", 12)
	headings.add_child(_city_context)
	_total = _label("", 13)
	_total.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_total.custom_minimum_size.x = 125
	header_row.add_child(_total)
	column.add_child(HSeparator.new())
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	_body = BoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 12)
	scroll.add_child(_body)
	var roster_panel := PanelContainer.new()
	roster_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	roster_panel.size_flags_stretch_ratio = 1.42
	_body.add_child(roster_panel)
	_roster_scroll = ScrollContainer.new()
	_roster_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_roster_scroll.follow_focus = true
	roster_panel.add_child(_roster_scroll)
	_roster = VBoxContainer.new()
	_roster.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roster.add_theme_constant_override("separation", 2)
	_roster_scroll.add_child(_roster)
	var detail_panel := PanelContainer.new()
	detail_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	detail_panel.theme_type_variation = "UtilityPanel"
	_body.add_child(detail_panel)
	_detail = VBoxContainer.new()
	_detail.add_theme_constant_override("separation", 8)
	detail_panel.add_child(_detail)
	size_changed.connect(_layout)
	_layout()


func open(source: CityAchievements, id: String) -> void:
	_source = source
	if id in Ledger.IDS:
		_selected = id
	theme = AppUiTheme.current()
	refresh()
	var viewport_size := get_parent().get_viewport().get_visible_rect().size
	popup_centered(Vector2i(mini(850, int(viewport_size.x * 0.94)), mini(528, int(viewport_size.y * 0.90))))
	_layout()


func detach() -> void:
	hide()
	_source = null
	_selected = "budget"


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and visible and _source != null:
		refresh()


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		hide()
		set_input_as_handled()


func _layout() -> void:
	_body.vertical = size.x < 625
	_roster_scroll.custom_minimum_size.y = 168 if _body.vertical else 0


func refresh() -> void:
	if _source == null or not _source.available():
		return
	var ledger := _source.ledger
	var expanded := ExpandedRules.enabled(_source.city.document)
	var total := 0
	for id: String in Ledger.IDS:
		if ledger.qualifies(id) and (expanded or id not in Ledger.EXPANDED_IDS):
			total += 1
	_header.text = tr("City register of %s") % _source.display_name()
	_city_context.text = tr("%s · %s") % [tr("Expanded") if expanded else tr("Classic"),
		View.date(_source.city.founding_year(), _source.city.age_in_days())]
	_total.text = tr("%d of %d achievements") % [total, Ledger.IDS.size() if expanded else Ledger.IDS.size() - Ledger.EXPANDED_IDS.size()]
	_clear(_roster)
	_rows.clear()
	for id: String in Ledger.IDS:
		_build_row(id, expanded, ledger)
	_select(_selected)


func _build_row(id: String, expanded: bool, ledger: CityAchievementLedger) -> void:
	var select := Button.new()
	select.custom_minimum_size.y = 47
	select.toggle_mode = true
	select.tooltip_text = View.label(id)
	select.pressed.connect(_select.bind(id))
	_roster.add_child(select)
	_rows[id] = select
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 9
	row.offset_right = -9
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	select.add_child(row)
	row.add_child(View.seal(id, 29, ledger.qualifies(id) and (expanded or id not in Ledger.EXPANDED_IDS)))
	var name := _label(View.label(id), 14)
	name.theme_type_variation = &"SectionHeading"
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.autowrap_mode = TextServer.AUTOWRAP_OFF
	name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(name)
	var state := _label(_summary(id, expanded, ledger), 12)
	state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	state.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	state.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(state)


func _summary(id: String, expanded: bool, ledger: CityAchievementLedger) -> String:
	if not expanded and id in Ledger.EXPANDED_IDS:
		return tr("Expanded only")
	if id == "growth" and ledger.qualifies(id):
		return tr("Tier %d of %d") % [ledger.growth_days.size(), Ledger.POPULATION_GOALS.size()]
	if ledger.qualifies(id):
		return View.date(_source.city.founding_year(), ledger.earned[id])
	match id:
		"budget": return tr("%d of %d years") % [ledger.budget_streak, 3]
		"utilities": return tr("%d of %d months") % [ledger.utility_streak, 12]
		"centres": return tr("%d of %d areas") % [_source.populated_area_count(), 2]
		"rail_hub": return tr("%d of %d stations") % [_source.rail_station_count, AchievementRailNetwork.STATION_GOAL]
		"education": return tr("%d of %d years") % [int(ledger.civic_years.get(_source.area_id(), {}).get("education_years", 0)), Ledger.EDUCATION_YEARS]
		"jubilee": return tr("%d of %d years") % [_completed_city_years(), Ledger.JUBILEE_YEARS]
	return tr("In progress")


func _select(id: String) -> void:
	_selected = id
	for key: String in _rows:
		_rows[key].set_pressed_no_signal(key == id)
	_reveal_selection.call_deferred()
	_clear(_detail)
	var ledger := _source.ledger
	var unavailable := id in Ledger.EXPANDED_IDS and not ExpandedRules.enabled(_source.city.document)
	var attained := ledger.qualifies(id) and not unavailable
	var heading := HBoxContainer.new()
	_detail.add_child(heading)
	heading.add_child(View.seal(id, 58, attained))
	var status := _label(_summary(id, not unavailable, ledger), 13)
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	heading.add_child(status)
	var name := _label(View.label(id), 21)
	name.theme_type_variation = &"SectionHeading"
	_detail.add_child(name)
	_detail.add_child(_label(View.rule(id), 12))
	if unavailable:
		return
	if attained and id != "growth":
		_detail.add_child(HSeparator.new())
		_detail.add_child(_label(tr("Awarded to this city"), 13))
		return
	_add_progress(id, ledger)


func _reveal_selection() -> void:
	# The replacement rows need their final offsets before the scroll target is calculated.
	await get_tree().process_frame
	await get_tree().process_frame
	if visible and _rows.has(_selected):
		_roster_scroll.ensure_control_visible(_rows[_selected])


func _add_progress(id: String, ledger: CityAchievementLedger) -> void:
	match id:
		"growth":
			var stage := ledger.growth_days.size()
			if stage < Ledger.POPULATION_GOALS.size():
				_meter(tr("Next population milestone"), _source.total_population(), Ledger.POPULATION_GOALS[stage])
			for index in stage:
				_detail.add_child(_label(tr("%s · %s") % [View.population_goal(index),
					View.date(_source.city.founding_year(), ledger.growth_days[index])], 13))
		"budget":
			_meter(tr("Consecutive budget surpluses"), ledger.budget_streak, 3)
			for index in ledger.budget_balances.size():
				var year := ledger.budget_year - ledger.budget_balances.size() + 1 + index
				_detail.add_child(_label(tr("%d · %s") % [year, MultiplayerScoreboard.signed_number(ledger.budget_balances[index], true)], 13))
		"debt":
			_detail.add_child(_label(tr("Outstanding bonds: %d") % _source.outstanding_bonds(), 13))
		"utilities":
			_meter(tr("Consecutive months of coverage"), ledger.utility_streak, 12)
			if ledger.power_coverage >= 0 and ledger.water_coverage >= 0:
				_detail.add_child(_label(tr("Power %d%% · Water %d%%") % [ledger.power_coverage, ledger.water_coverage], 13))
		"recovery":
			var target: Dictionary = ledger.recoveries.get(_source.area_id(), {})
			if target.get("damage", false):
				_meter(tr("Built-up area"), CityAchievements.built_area(_source.city.buildings), target.area)
				_meter(tr("Population"), _source.city.population(), target.population)
			else:
				_detail.add_child(_label(tr("No building damage recorded for this area."), 13))
		"expansion":
			_meter(tr("City areas owned"), _source.area_count(), 2)
		"centres":
			_meter(tr("Areas with at least 5,000 residents"), _source.populated_area_count(), 2)
		"rail_hub":
			_meter(tr("Stations connected to a neighbor"), _source.rail_station_count, AchievementRailNetwork.STATION_GOAL)
		"education":
			var latest: Dictionary = ledger.civic_years.get(_source.area_id(), {})
			_meter(tr("Qualifying years in a row"), int(latest.get("education_years", 0)), Ledger.EDUCATION_YEARS)
			if not latest.is_empty():
				_detail.add_child(_label(tr("Last education index: %d") % int(latest.education), 13))
		"clean_air":
			var latest: Dictionary = ledger.civic_years.get(_source.area_id(), {})
			if int(latest.get("baseline_pollution", 0)) <= 0:
				_detail.add_child(_label(tr("Waiting for the first annual pollution baseline."), 13))
			else:
				_detail.add_child(_label(tr("Air pollution: %s → %s") % [MultiplayerScoreboard.number(latest.baseline_pollution),
					MultiplayerScoreboard.number(latest.pollution)], 13))
				_detail.add_child(_label(tr("Population: %s → %s") % [MultiplayerScoreboard.number(latest.baseline_population),
					MultiplayerScoreboard.number(latest.population)], 13))
		"jubilee":
			_meter(tr("Completed city years"), _completed_city_years(), Ledger.JUBILEE_YEARS)


func _completed_city_years() -> int:
	return _source.city.current_year() - _source.city.founding_year()


func _meter(caption: String, value: int, goal: int) -> void:
	_detail.add_child(_label(tr("%s · %s / %s") % [caption, MultiplayerScoreboard.number(value), MultiplayerScoreboard.number(goal)], 13))
	var meter := ProgressBar.new()
	meter.custom_minimum_size.y = 6
	meter.show_percentage = false
	meter.max_value = maxi(1, goal)
	meter.value = value
	meter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(meter)


static func _clear(container: Container) -> void:
	for control in container.get_children():
		container.remove_child(control)
		control.queue_free()


static func _label(value: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = value
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", font_size)
	return label
