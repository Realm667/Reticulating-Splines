class_name LandmarkWindow
extends QolDialog
## The jury's shortlist and the permanent city register share one window.

@warning_ignore_start("integer_division")

var app: CityApplication
var city: CityState
var data: PackedByteArray
var body: VBoxContainer
var list: ScrollContainer
var catalog := false
var credit := false
var headline: Label
var tabs: HBoxContainer
var host_name: Label
var host_note: Label
var cancel_dialog: ConfirmationDialog


func _ready() -> void:
	title = tr("Landmarks")
	wrap_controls = false
	min_size = Vector2i(320, 250)
	tabs = row()
	headline = label("", "SectionHeading")
	headline.custom_minimum_size.x = 0
	list = ScrollContainer.new()
	list.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(list)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	list.add_child(body)
	var footer := row()
	var seal := PanelContainer.new()
	seal.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var stamp := StyleBoxFlat.new()
	stamp.bg_color = Color("#473261")
	stamp.set_corner_radius_all(5)
	stamp.set_content_margin_all(5)
	seal.add_theme_stylebox_override("panel", stamp)
	footer.add_child(seal)
	var emblem := TextureRect.new()
	emblem.texture = preload("res://src/ui/city_windows/icons/achievements/landmarks.svg")
	seal.add_child(emblem)
	var note := VBoxContainer.new()
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.add_theme_constant_override("separation", 2)
	footer.add_child(note)
	host_name = _text(note, "", true)
	host_name.mouse_filter = Control.MOUSE_FILTER_PASS
	host_note = _text(note, "")
	button(footer, tr("Close"), hide).size_flags_vertical = Control.SIZE_SHRINK_CENTER


func present(application: CityApplication) -> void:
	app = application
	city = app.document_state.city
	catalog = false
	credit = false
	var viewport := Vector2i(app.get_viewport_rect().size)
	size = Vector2i(940, 670).min(viewport - Vector2i(32, 90))
	refresh()
	popup_centered(size)


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		set_input_as_handled()
		hide()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		title = tr("Landmarks")
		if visible and city != null:
			refresh.call_deferred()


func _text(parent: Control, message: String, heading := false) -> Label:
	var item := Label.new()
	item.text = message
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if heading:
		item.theme_type_variation = "SectionHeading"
	parent.add_child(item)
	return item


func _switch(show_all: bool) -> void:
	catalog = show_all
	list.scroll_vertical = 0
	refresh()


func _clear(parent: Control) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


func _update_host(current: int, round_day: int, mask: int, complete: bool) -> void:
	var artist := tr("SCURK artwork by Wren M. Weburg")
	host_name.tooltip_text = artist
	host_name.text = artist if catalog else tr("Wren M. Weburg · Competition director")
	if catalog:
		host_note.text = tr("They all fit on my drawing board. Your city will need a little more room.")
	elif current >= 0:
		host_note.text = tr("I’ll save you a spot at the ribbon cutting.")
	elif round_day < 0:
		host_note.text = tr("I’m sharpening my pencils. Where would you put your first landmark?")
	elif complete:
		host_note.text = tr("All 14! I’ll need a wider sheet of paper to sketch your skyline.")
	elif mask != 0:
		host_note.text = tr("Which building belongs on your city’s next postcard?")
	else:
		host_note.text = tr("The next designs are still under wraps.")


func refresh() -> void:
	if city == null or app.document_state.city != city:
		hide()
		return
	data = ExpandedRules.data(city)
	_clear(body)
	_clear(tabs)
	for caption: String in [tr("Competition"), tr("Landmarks")]:
		var full := tabs.get_child_count() == 1
		var tab := button(tabs, caption, _switch.bind(full))
		tab.disabled = catalog == full
	var current := LandmarkRules.project(data)
	var round_day := LandmarkRules.value(data, LandmarkRules.ROUND) - 1
	var mask := LandmarkRules.value(data, LandmarkRules.OFFERS) | LandmarkRules.value(data, LandmarkRules.RESTORE)
	var completed: Array[int] = []
	var remaining: Array[int] = []
	for i in LandmarkRules.COUNT:
		if LandmarkRules.built(data, i):
			completed.append(i)
		else:
			remaining.append(i)
	_update_host(current, round_day, mask, remaining.is_empty())
	if catalog:
		headline.text = tr("Permanent benefit") + "  ·  %d / %d" % [completed.size(), LandmarkRules.COUNT]
	elif current >= 0:
		headline.text = LandmarkRules.title(city, current)
		_project(current)
		if mask == 0:
			return
		_text(body, tr("International architecture competition"), true)
		_text(body, tr("After completion"))
		mask &= LandmarkRules.value(data, LandmarkRules.OFFERS)
	elif round_day < 0:
		headline.text = tr("International architecture competition")
		_text(body, tr("The first competition opens at 50,000 residents. A new shortlist is drawn every ten years."))
		return
	else:
		headline.text = tr("International architecture competition")
		if remaining.is_empty():
			_text(body, tr("All landmarks completed."))
			return
		_text(body, tr("Next competition · %s") % LandmarkRules.date(city, round_day + 3000))
		if mask == 0:
			return
		_text(body, tr("Choose one design or wait. Placing the building confirms your choice."))
		var payments := OptionButton.new()
		payments.add_item(tr("A · Pay in full"))
		payments.add_item(tr("C · 20% down, 4% annual interest on the balance"))
		payments.fit_to_longest_item = false
		payments.selected = int(credit)
		payments.item_selected.connect(_finance)
		body.add_child(payments)
	var grid := GridContainer.new()
	grid.columns = clampi((size.x - 60) / 260, 1, 3)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	body.add_child(grid)
	for i: int in completed + remaining:
		if catalog or (mask & (1 << i)) != 0:
			_card(grid, i)


func _finance(mode: int) -> void:
	credit = mode == 1
	refresh.call_deferred()


func _portrait(parent: Control, i: int, height: int) -> void:
	var image := TextureRect.new()
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	image.texture = ExpandedGraphics.landmark_texture(i)
	image.custom_minimum_size.y = height
	parent.add_child(image)


func _card(grid: GridContainer, i: int) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := StyleBoxFlat.new()
	box.bg_color = Color("#9851cb38") if LandmarkRules.built(data, i) else Color("#713d9820")
	box.border_color = Color("#b17add")
	box.border_width_top = 3
	box.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", box)
	grid.add_child(panel)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 6)
	panel.add_child(stack)
	_portrait(stack, i, 116 if catalog else clampi(size.y - 440, 110, 190))
	var title_label := _text(stack, LandmarkRules.title(city, i), true)
	title_label.tooltip_text = LandmarkRules.NAMES[i]
	_text(stack, "%d × %d" % [LandmarkRules.width(i), LandmarkRules.width(i)])
	var effect := _text(stack, LandmarkRules.effect(i))
	effect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if LandmarkRules.built(data, i):
		_text(stack, tr("Opened %s") % LandmarkRules.date(city, LandmarkRules.value(data, LandmarkRules.record(i) + 12) - 1))
		if not app.coop.active():
			var name_field := LineEdit.new()
			name_field.placeholder_text = LandmarkRules.NAMES[i]
			name_field.max_length = 48
			name_field.text = str(LandmarkRules.names(city).get(str(i), ""))
			name_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			stack.add_child(name_field)
			button(stack, tr("Rename"), _rename.bind(i, name_field))
		return
	if LandmarkRules.project(data) == i:
		_text(stack, tr("Under construction"))
		return
	if LandmarkRules.value(data, LandmarkRules.RESTORE) & (1 << i):
		_text(stack, tr("Rebuild at half cost and time"))
	var cost := LandmarkRules.price(data, i)
	var term := LandmarkRules.months(data, i)
	_text(stack, tr("$%d · %d months") % [cost, term])
	if catalog:
		if LandmarkRules.available(data, i):
			button(stack, tr("Competition"), _switch.bind(false))
		return
	if LandmarkRules.project(data) >= 0:
		return
	var initial := cost
	if credit:
		initial = int(cost * 0.2)
		var total := LandmarkRules.interest(cost, term, term)
		_text(stack, tr("Down payment $%d · Interest $%d · Total $%d") % [initial, total, cost + total])
	var choose := button(stack, tr("Build"), _choose.bind(i))
	choose.disabled = city.funds() < initial or (app.coop.active() and app.coop.session.latest.get("visiting", false))
	if city.funds() < initial:
		_text(stack, tr("Insufficient funds."))


func _rename(i: int, field: LineEdit) -> void:
	if city != app.document_state.city or app.coop.active():
		return
	var names := LandmarkRules.names(city)
	var new_name := field.text.strip_edges()
	if new_name.is_empty():
		names.erase(str(i))
	else:
		names[str(i)] = new_name
	city.document.sc2x_extra_entries[LandmarkRules.NAME_ENTRY] = JSON.stringify(names).to_utf8_buffer()
	refresh.call_deferred()


func _choose(i: int) -> void:
	if city != app.document_state.city or not LandmarkRules.available(ExpandedRules.data(city), i):
		return
	hide()
	app.current_tool.select_tool_group(5)
	app.current_tool.select_subtool(LandmarkRules.TOOL + i + (LandmarkRules.COUNT if credit else 0))


func _project(i: int) -> void:
	_portrait(body, i, 140)
	var progress := ProgressBar.new()
	progress.custom_minimum_size.y = 24
	progress.value = floorf(LandmarkRules.progress(data, city.age_in_days()) * 100.0)
	body.add_child(progress)
	for line in LandmarkRules.detail(city, i):
		_text(body, line)
	if LandmarkRules.value(data, LandmarkRules.PAUSED):
		_text(body, tr("Insufficient funds."))
	var cancel := button(body, tr("Cancel construction"), _confirm_cancel.bind(i))
	cancel.disabled = app.coop.active() and app.coop.session.latest.get("visiting", false)


func _confirm_cancel(i: int) -> void:
	var fee := int(LandmarkRules.statement(data).penalty)
	var expected := LandmarkRules.value(data, LandmarkRules.START)
	cancel_dialog = ConfirmationDialog.new()
	cancel_dialog.title = tr("Cancel construction")
	cancel_dialog.dialog_autowrap = true
	cancel_dialog.ok_button_text = tr("Cancel construction")
	cancel_dialog.cancel_button_text = tr("Close")
	cancel_dialog.dialog_text = tr("Payments are not refunded. Remaining principal is waived. Cancellation fee: $%d.") % fee
	if city.funds() < fee:
		cancel_dialog.dialog_text += "\n" + tr("Insufficient funds.")
		cancel_dialog.get_ok_button().disabled = true
	add_child(cancel_dialog)
	cancel_dialog.confirmed.connect(func() -> void:
		var live := ExpandedRules.data(city)
		if app.document_state.city == city and LandmarkRules.project(live) == i and LandmarkRules.value(live, LandmarkRules.START) == expected and LandmarkRules.statement(live).penalty == fee:
			hide()
			if app.view_state.overlay_mode == CityViewMode.Mode.UNDERGROUND:
				app.menus.set_overlay(CityViewMode.Mode.CITY)
			app.city_edits.bulldoze_tile(LandmarkRules.site(live, i).position, true)
		cancel_dialog.queue_free())
	cancel_dialog.canceled.connect(cancel_dialog.queue_free)
	cancel_dialog.popup_centered(Vector2i(mini(460, size.x - 20), 180))
