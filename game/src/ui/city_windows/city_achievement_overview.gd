class_name CityAchievementOverview
extends QolDialog
## Profile-wide achievements, available from the main menu without a loaded city.

const Ledger = preload("res://src/model/city_achievement_ledger.gd")
const View = preload("res://src/ui/city_windows/city_achievement_presentation.gd")

var _profile: CityAchievementProfile
var _total: Label
var _entries: GridContainer


func _ready() -> void:
	title = "City achievements"
	wrap_controls = false
	min_size = Vector2i(300, 230)
	var header := row()
	header.add_child(View.seal("mayor", 42, true))
	var heading := VBoxContainer.new()
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading)
	var scope := Label.new()
	scope.text = "Across all your cities"
	scope.theme_type_variation = &"SectionHeading"
	scope.add_theme_font_size_override("font_size", 19)
	scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.add_child(scope)
	_total = Label.new()
	heading.add_child(_total)
	column.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	_entries = GridContainer.new()
	_entries.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entries.add_theme_constant_override("h_separation", 8)
	_entries.add_theme_constant_override("v_separation", 6)
	scroll.add_child(_entries)
	var footer := row()
	footer.alignment = BoxContainer.ALIGNMENT_END
	button(footer, "Close", hide)
	size_changed.connect(_layout)


func open(profile: CityAchievementProfile) -> void:
	_profile = profile
	theme = AppUiTheme.current()
	_refresh()
	var viewport := get_parent().get_viewport().get_visible_rect().size
	popup_centered(Vector2i(mini(870, int(viewport.x * 0.94)), mini(650, int(viewport.y * 0.90))))
	_layout()


func _layout() -> void:
	_entries.columns = 2 if size.x >= 700 else 1


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and visible and _profile != null:
		_refresh()


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		hide()
		set_input_as_handled()


func _refresh() -> void:
	for entry in _entries.get_children():
		_entries.remove_child(entry)
		entry.queue_free()
	var unlocked := 0
	for id: String in Ledger.IDS:
		if id == "growth":
			for stage in Ledger.POPULATION_GOALS.size():
				unlocked += int(_add_entry(id, stage))
		else:
			unlocked += int(_add_entry(id))
	_total.text = tr("%d of %d achievements") % [unlocked, _entries.get_child_count()]


func _add_entry(id: String, stage := -1) -> bool:
	var key := CityAchievementProfile.key_for(id, stage)
	var earned := _profile.earned(key)
	var panel := PanelContainer.new()
	panel.theme_type_variation = "UtilityPanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entries.add_child(panel)
	var contents := HBoxContainer.new()
	contents.add_theme_constant_override("separation", 10)
	panel.add_child(contents)
	contents.add_child(View.seal(id, 32, earned, false, false, stage))
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 2)
	contents.add_child(text)
	var heading := Label.new()
	heading.theme_type_variation = &"SectionHeading"
	heading.add_theme_font_size_override("font_size", 14)
	heading.text = tr("%s · %s") % [View.label(id), View.population_goal(stage)] if stage >= 0 else View.label(id)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(heading)
	if stage < 0:
		var condition := Label.new()
		condition.text = View.rule(id)
		condition.add_theme_font_size_override("font_size", 11)
		condition.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.add_child(condition)
	var status := Label.new()
	if earned:
		var city_name := _profile.first_city(key)
		status.text = tr("First earned in %s") % city_name if not city_name.is_empty() else tr("Already fulfilled")
		status.tooltip_text = status.text
	else:
		status.text = tr("Expanded only") if id in Ledger.EXPANDED_IDS else tr("Not yet earned")
	status.add_theme_font_size_override("font_size", 12)
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(status)
	return earned
