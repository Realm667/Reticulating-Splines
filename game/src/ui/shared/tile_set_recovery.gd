extends ConfirmationDialog
## Graphics preferences belong to this profile. Never rewrite a foreign XFIX
## chunk or put a replacement path in a city shared with another player.

signal replace_requested(index: int, path: String, remember: bool)
signal defaults_requested(remember: bool)
signal list_requested

const SETTINGS := "scurk-recovery.cfg"
const FileDialogs = preload("res://src/ui/shared/file_dialog_factory.gd")

var scope := ""
var choices := ConfigFile.new()
var missing := ItemList.new()
var remember := CheckBox.new()
var picker: FileDialog
var use_list: Button
var resetting := false
var pending := -1
var note := Label.new()


func _init() -> void:
	name = "tile_set_recovery"
	exclusive = true
	dialog_hide_on_ok = false
	var column := VBoxContainer.new()
	add_child(column)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(note)
	missing.size_flags_vertical = Control.SIZE_EXPAND_FILL
	missing.custom_minimum_size = Vector2(180, 90)
	missing.item_activated.connect(func(_index: int) -> void: _confirm())
	column.add_child(missing)
	remember.text = "Remember for this city on this device"
	column.add_child(remember)
	confirmed.connect(_confirm)
	canceled.connect(hide)
	use_list = add_button(tr("Use saved list"), true, "saved")
	custom_action.connect(func(action: StringName) -> void:
		if action == &"saved":
			hide()
			list_requested.emit())


func begin_city(document: Sc2File, paths: PackedStringArray) -> void:
	hide()
	if picker != null:
		picker.hide()
	pending = -1
	missing.clear()
	scope = ""
	choices.clear()
	if document == null or paths.is_empty() or document.source_path.is_empty():
		return
	scope = (document.source_path.simplify_path() + JSON.stringify(paths)).sha256_text()
	choices.load(AppPaths.path(SETTINGS))


func defaults() -> bool:
	return not scope.is_empty() and choices.get_value(scope, "defaults", false) == true


func replacement(index: int) -> String:
	return str(choices.get_value(scope, str(index), "")) if not scope.is_empty() else ""


func save_choice(key: String, value: Variant) -> void:
	if scope.is_empty():
		return
	choices.set_value(scope, key, value)
	if choices.save(AppPaths.path(SETTINGS)) != OK:
		var warning := AcceptDialog.new()
		warning.dialog_text = tr("Could not save the local graphics preference.")
		get_parent().add_child(warning)
		warning.visibility_changed.connect(func() -> void:
			if not warning.visible:
				warning.queue_free())
		warning.popup_centered()


func show_options(reset: bool) -> void:
	resetting = reset
	title = tr("SCURK tile sets")
	use_list.visible = reset
	use_list.text = tr("Use saved list")
	missing.visible = not reset
	remember.visible = not scope.is_empty()
	remember.button_pressed = false
	get_cancel_button().text = tr("Cancel") if reset else tr("Continue")
	get_ok_button().text = tr("Restore defaults") if reset else tr("Locate file…")
	note.text = tr("Use the original graphics instead of this city’s tile sets?") if reset else tr("Select a missing or invalid tile set to replace it. Continue to keep only the available graphics.")
	if not reset:
		missing.select(0)
	if not visible:
		popup_centered_clamped(Vector2i(530, 190 if reset else 350), 0.94)


func _confirm() -> void:
	if resetting:
		hide()
		defaults_requested.emit(remember.visible and remember.button_pressed)
		return
	var selected := missing.get_selected_items()
	if selected.is_empty():
		return
	pending = int(missing.get_item_metadata(selected[0]))
	if picker == null:
		picker = FileDialogs.tile_set_open()
		picker.exclusive = true
		add_child(picker)
		picker.file_selected.connect(_picked)
	picker.popup_centered_ratio(0.8)


func _picked(path: String) -> void:
	if pending >= 0 and visible:
		replace_requested.emit(pending, path, remember.visible and remember.button_pressed)
