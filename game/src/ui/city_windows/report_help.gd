extends Node
## A help click is consumed before the chart, tax slider or checkbox can edit the city.
## Topics are rebuilt from the current report, including the selected period and language.

const MAP_TIPS := {
	"structures": "vacant", "zones": "density", "roads": "access", "rail": "networks",
	"traffic": "traffic", "power": "power", "water": "water", "density": "density",
	"growth": "demand", "crime": "police", "police_power": "police", "police_stations": "police",
	"pollution": "environment", "land_value": "value", "fire_power": "fire",
	"fire_stations": "fire", "schools": "schools", "colleges": "college",
}
const GROUP_TIPS := ["taxes", "ordinances", "bonds", "police", "fire", "hospital", "education", "traffic"]

var report: Window
var toolbar: CityToolbar
var button: Button
var dialog: AcceptDialog
var topics: OptionButton
var explanation: RichTextLabel
var texts := PackedStringArray()


func attach(window: Window, city_toolbar: CityToolbar, actions: Container = null) -> void:
	report = window
	toolbar = city_toolbar
	name = "ReportHelp"
	window.add_child(self)
	button = Button.new()
	button.text = "?"
	button.name = "ReportHelpButton"
	button.tooltip_text = "Report help"
	button.custom_minimum_size = Vector2(36, 32)
	button.focus_mode = Control.FOCUS_ALL
	button.pressed.connect(open_help)
	if actions != null:
		actions.add_child(button)
	elif window is BudgetDialog:
		window.get_ok_button().get_parent().add_child(button)
	elif window is CityPopulationWindow or window is CityIndustryWindow:
		window.mode_buttons[0].get_parent().add_child(button)
	elif window is CityGraphWindow:
		window.get_node("Background/Margin/Column/Controls").add_child(button)
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	elif window is CityOrdinanceWindow:
		window.ordinance_control.find_child("OrdinanceOK", true, false).get_parent().add_child(button)
	else:
		var parent_control: Control = window.map_control.isometric_check if window is CityMapDialog else window.simnation_control
		parent_control.add_child(button)
		button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
		button.position += Vector2(-4, 0) if window is CityMapDialog else Vector2(-20, 4)
	if window is CityIndustryWindow or window is CityPopulationWindow or window is CityGraphWindow or window is CitySimNationWindow or window is CityMapDialog:
		window.wrap_controls = true
	window.visibility_changed.connect(_visibility_changed)
	_visibility_changed()


func _visibility_changed() -> void:
	set_process_input(report.visible)
	if not report.visible and dialog != null:
		dialog.hide()


func _input(event: InputEvent) -> void:
	if dialog != null and dialog.visible:
		return
	if event is InputEventMouseButton:
		if not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
			return
		if not toolbar.control_bindings.modifier_held("button_help_modifier", event):
			return
		report.set_input_as_handled()
		open_help(event.position)
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F1:
		report.set_input_as_handled()
		open_help()


func _build_dialog() -> void:
	dialog = AcceptDialog.new()
	dialog.name = "ReportExplanation"
	dialog.exclusive = true
	dialog.theme = AppUiTheme.current()
	report.add_child(dialog)
	var column := VBoxContainer.new()
	dialog.add_child(column)
	topics = OptionButton.new()
	topics.fit_to_longest_item = false
	topics.item_selected.connect(_select)
	column.add_child(topics)
	explanation = RichTextLabel.new()
	explanation.custom_minimum_size = Vector2(220, 96)
	explanation.size_flags_vertical = Control.SIZE_EXPAND_FILL
	explanation.selection_enabled = true
	explanation.focus_mode = Control.FOCUS_ALL
	column.add_child(explanation)


func open_help(pointer := Vector2(-1, -1)) -> void:
	if dialog == null:
		_build_dialog()
	var selected := _populate(pointer)
	_select(selected)
	dialog.popup_centered_clamped(Vector2i(500, 300), 0.94)
	topics.grab_focus()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and dialog != null and dialog.visible:
		var selected := topics.selected
		_populate(Vector2(-1, -1))
		_select(selected)


func _select(index: int) -> void:
	topics.select(clampi(index, 0, texts.size() - 1))
	explanation.text = texts[topics.selected]
	explanation.scroll_to_line(0)


func _topic(title: String, description: String, tip := "") -> void:
	var entry := KnowledgeCatalog.entry(tip)
	if not entry.is_empty():
		for i in [2, 3]:
			if not str(entry[i]).is_empty():
				description += "\n\n" + tr(str(entry[i]))
	topics.add_item(title)
	texts.append(description.strip_edges())


func _hit(control: Control, pointer: Vector2) -> bool:
	return control.is_visible_in_tree() and control.get_global_rect().has_point(pointer)


func _populate(pointer: Vector2) -> int:
	dialog.title = tr("Report help")
	topics.clear()
	texts.clear()
	if report is CityIndustryWindow:
		return _industry(report, pointer)
	if report is CityGraphWindow:
		return _graphs(report, pointer)
	if report is CityPopulationWindow:
		var population := report as CityPopulationWindow
		var selected: int = population.population_control.mode
		var descriptions := [
			tr("Each bar shows the share of residents in a five-year age group. The markers indicate ages 20 and 55."),
			tr("Each bar represents the average life expectancy of residents in that age group."),
			tr("Each bar represents the average education quotient of an age group. Compare groups to see how education varies with age."),
		]
		for index in population.mode_buttons.size():
			var choice := population.mode_buttons[index]
			_topic(tr(choice.text), descriptions[index], ["", "hospital", "education"][index])
			if _hit(choice, pointer):
				selected = index
		return selected
	if report is CityMapDialog:
		var view := (report as CityMapDialog).map_control
		var selected := view.current_mode()
		for index in view.mode_buttons.size():
			if _hit(view.mode_buttons[index], pointer):
				selected = CityMapWindowControl.TAB_MODES[view.selected_tab][index]
		for mode: String in CityMapWindowControl.MODE_NAMES:
			_topic(tr(CityMapWindowControl.MODE_NAMES[mode]), tr("Click the map to center the city view. Switch layers to compare the same area."), MAP_TIPS[mode])
		return CityMapWindowControl.MODE_NAMES.keys().find(selected)
	if report is BudgetDialog:
		return _budget(report, pointer)
	if report is CityOrdinanceWindow:
		return _ordinances((report as CityOrdinanceWindow).ordinance_control, pointer)
	if report is QolDialog:
		_topic(tr("Region overview"), tr("Select a city area."), "outside")
		_topic(tr("Buy city area"), tr("Keep one year of administration costs in reserve. Borrowed funds do not increase your purchasing power."), "budget")
		return 0
	_topic(tr("SimNation"), tr("Compare your population with the neighboring cities. The national figure covers all of SimNation."), "outside")
	return 0


func _industry(window: CityIndustryWindow, pointer: Vector2) -> int:
	var chart := window.industry_control
	var mode := chart.mode
	for index in window.mode_buttons.size():
		if _hit(window.mode_buttons[index], pointer):
			mode = index
	var descriptions := [
		tr("Ratios show how much each sector contributes to the industrial mix."),
		tr("Drag a bar to change one sector’s surcharge. Hold Alt while dragging to change all sectors."),
		tr("Demand shows the pressure for each sector to grow. Compare it with the current mix and tax rates."),
	]
	_topic(tr(window.mode_buttons[mode].text), descriptions[mode], "industry")
	var data := IndustryWindowControl.snapshot(chart.city)
	if not data.ok:
		return 0
	var plot := chart._plot_rect()
	var local := pointer - chart.global_position
	for i in IndustryWindowControl.INDUSTRY_COUNT:
		var values := tr("Ratio %d · Surcharge %d%% · Demand %d") % [data.ratios[i], data.tax_rates[i], data.demands[i]]
		_topic(tr(IndustryWindowControl.INDUSTRY_NAMES[i]), values + "\n\n" + descriptions[mode], "taxes")
	if _hit(chart, pointer) and local.y >= plot.position.y and local.y < plot.end.y:
		return 1 + int((local.y - plot.position.y) * IndustryWindowControl.INDUSTRY_COUNT / plot.size.y)
	return 0


func _graphs(window: CityGraphWindow, pointer: Vector2) -> int:
	var chart := window.graph_control
	var selected := 0
	var guide := tr("Read from left to right. The 1, 10 and 100 year views show monthly, half-yearly and five-year samples. Lines can use different scales.")
	_topic(tr("Time Scale"), guide)
	for i in window.series_buttons.size():
		var series := window.series_buttons[i]
		var history := CityGraphControl.history_for_scale(chart.city, i, chart.time_scale)
		var description := guide
		if not history.is_empty():
			description += "\n\n" + tr("Selected period · Low %d · High %d · Latest %d") % [Array(history).min(), Array(history).max(), history[-1]]
		_topic(tr(series.text), description)
		if _hit(series, pointer):
			selected = i + 1
	return selected


func _budget(window: BudgetDialog, pointer: Vector2) -> int:
	var selected := window.tabs.current_tab
	if selected == 3:
		return _ordinances(window.ordinance_control, pointer)
	var guide := tr("Year to date shows recorded amounts. The year-end estimate includes your proposed rates for the remaining months.")
	_topic(tr("Overview"), guide, "budget")
	_topic(tr("Monthly history"), guide)
	_topic(tr("Bonds"), tr("Confirmed bond actions take effect immediately. Cancel does not undo them."), "bonds")
	for i in window.group_controls.size():
		_topic(tr(BudgetReport.GROUP_NAMES[i]), guide, GROUP_TIPS[i])
		var row := window.ytd_labels[i]
		if selected == 0 and row.is_visible_in_tree() and pointer.y >= row.global_position.y and pointer.y < row.global_position.y + row.size.y:
			selected = i + 3
	return selected


func _ordinances(panel: OrdinanceWindowControl, pointer: Vector2) -> int:
	var selected := 0
	_topic(tr("Ordinances"), tr("Ordinance changes take effect immediately. Cancel does not undo them."), "ordinances")
	for check in panel.ordinance_checks:
		if check != null:
			_topic(tr(check.text), check.tooltip_text)
			if _hit(check, pointer):
				selected = texts.size() - 1
	return selected
