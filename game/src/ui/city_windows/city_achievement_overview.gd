class_name CityAchievementOverview
extends QolDialog
## Profile-wide achievements, available from the main menu without a loaded city.

enum SortOrder { STANDARD, ALPHABETICAL, EARNED }

const Ledger = preload("res://src/model/city_achievement_ledger.gd")
const View = preload("res://src/ui/city_windows/city_achievement_presentation.gd")

var _profile: CityAchievementProfile
var _header: BoxContainer
var _total: Label
var _order: OptionButton
var _scroll: ScrollContainer
var _entries: GridContainer
var _cards: Array[Dictionary] = []
var _reset_button: Button
var _reset_confirmation: ConfirmationDialog


func _ready() -> void:
	title = "City achievements"
	wrap_controls = false
	min_size = Vector2i(300, 230)
	_header = BoxContainer.new()
	column.add_child(_header)
	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header.add_child(header)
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
	var sort_row := HBoxContainer.new()
	sort_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_header.add_child(sort_row)
	var sort_label := Label.new()
	sort_label.text = "Sort by"
	sort_row.add_child(sort_label)
	_order = OptionButton.new()
	_order.add_item("Default", SortOrder.STANDARD)
	_order.add_item("Alphabetical", SortOrder.ALPHABETICAL)
	_order.add_item("Status", SortOrder.EARNED)
	_order.item_selected.connect(_sort_entries)
	sort_row.add_child(_order)
	column.add_child(HSeparator.new())

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)
	_entries = GridContainer.new()
	_entries.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entries.add_theme_constant_override("h_separation", 8)
	_entries.add_theme_constant_override("v_separation", 6)
	var inset := MarginContainer.new()
	inset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inset.add_theme_constant_override("margin_right", 12)
	_scroll.add_child(inset)
	inset.add_child(_entries)
	var footer := row()
	footer.alignment = BoxContainer.ALIGNMENT_END
	_reset_button = button(footer, "Reset", _ask_reset)
	button(footer, "Close", hide)
	_reset_confirmation = ConfirmationDialog.new()
	add_child(_reset_confirmation)
	_reset_confirmation.transient = true
	_reset_confirmation.exclusive = true
	_reset_confirmation.get_label().autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reset_confirmation.confirmed.connect(_reset)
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
	_header.vertical = size.x < 550


func _ask_reset() -> void:
	_reset_confirmation.title = tr("Reset achievements")
	_reset_confirmation.ok_button_text = tr("Reset")
	_reset_confirmation.cancel_button_text = tr("Cancel")
	_reset_confirmation.dialog_text = tr("Do you really want to reset all achievements?") + "\n\n" \
		+ tr("This resets the global overview. Achievements stored in your cities are kept.")
	_reset_confirmation.popup_centered(Vector2i(420, 0))
	_reset_confirmation.get_cancel_button().grab_focus()


func _reset() -> void:
	if _profile.reset():
		_refresh()
		return
	var error := AcceptDialog.new()
	add_child(error)
	error.transient = true
	error.exclusive = true
	error.title = tr("Reset achievements")
	error.dialog_text = tr("Could not reset achievements.")
	error.confirmed.connect(error.queue_free)
	error.close_requested.connect(error.queue_free)
	error.popup_centered.call_deferred()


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
	_cards.clear()
	var unlocked := 0
	for id: String in Ledger.IDS:
		if id == "growth":
			for stage in Ledger.POPULATION_GOALS.size():
				unlocked += int(_add_entry(id, stage))
		else:
			unlocked += int(_add_entry(id))
	_total.text = tr("%d of %d achievements") % [unlocked, _entries.get_child_count()]
	_sort_entries(_order.selected)


func _sort_entries(index: int) -> void:
	var cards := _cards.duplicate()
	match _order.get_item_id(index):
		SortOrder.ALPHABETICAL:
			cards.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				var comparison: int = a.title.naturalnocasecmp_to(b.title)
				return a.position < b.position if comparison == 0 else comparison < 0)
		SortOrder.EARNED:
			cards.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				return a.position < b.position if a.earned == b.earned else a.earned)
	for position in cards.size():
		_entries.move_child(cards[position].panel, position)
	_scroll.scroll_vertical = 0


func _add_entry(id: String, stage := -1) -> bool:
	var key := CityAchievementProfile.key_for(id, stage)
	var earned := _profile.earned(key)
	var panel := PanelContainer.new()
	panel.theme_type_variation = "UtilityPanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entries.add_child(panel)
	if earned:
		var box := panel.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
		var light := box.bg_color.get_luminance() > 0.45
		box.bg_color = Color("#e3efdc") if light else Color("#293b2b")
		box.border_color = Color("#76966b") if light else Color("#537d51")
		panel.add_theme_stylebox_override("panel", box)
	var contents := HBoxContainer.new()
	contents.add_theme_constant_override("separation", 10)
	panel.add_child(contents)
	contents.add_child(View.seal(id, 32, earned, false, false, stage, earned))
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 2)
	contents.add_child(text)
	var heading := Label.new()
	heading.theme_type_variation = &"SectionHeading"
	heading.add_theme_font_size_override("font_size", 14)
	heading.text = tr("%s · %s") % [View.label(id), View.population_goal(stage)] if stage >= 0 else View.label(id)
	_cards.append({"panel": panel, "title": heading.text, "earned": earned, "position": _cards.size()})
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
