class_name VisualTimeEdit
extends LineEdit
## Display a saved fractional hour in the interface language.

@warning_ignore_start("integer_division")

signal value_changed(value: float)

var value := 12.0:
	set(next):
		value = clampf(next, 0.0, 23.99)
		_show_time()


func _ready() -> void:
	alignment = HORIZONTAL_ALIGNMENT_CENTER
	text_submitted.connect(func(_text: String) -> void: commit())
	focus_exited.connect(commit)
	_show_time()


func _show_time() -> void:
	var minutes := clampi(roundi(value * 60.0), 0, 1439)
	text = AppLocalization.time_text(minutes / 60, minutes % 60)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_show_time()


func commit() -> void:
	var next := pending_value()
	if is_equal_approx(next, value):
		_show_time()
		return
	value = next
	value_changed.emit(value)


func pending_value() -> float:
	var entry := text.strip_edges().to_upper()
	var period := -1
	for marker in ["AM", "PM", str(tr("AM")).to_upper(), str(tr("PM")).to_upper()]:
		if entry.begins_with(marker + " ") or entry.ends_with(" " + marker):
			period = 0 if marker in ["AM", str(tr("AM")).to_upper()] else 1
			entry = entry.trim_prefix(marker + " ").trim_suffix(" " + marker)
			break
	var parts := entry.split(":")
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return value
	var hours := int(parts[0])
	var minutes := int(parts[1])
	if hours < 0 or hours > 23 or minutes < 0 or minutes > 59:
		return value
	if period >= 0:
		if hours < 1 or hours > 12:
			return value
		hours = hours % 12 + period * 12
	# Merely focusing an existing rounded display must retain its saved precision.
	if hours * 60 + minutes == roundi(value * 60.0):
		return value
	return hours + minutes / 60.0


func _gui_input(event: InputEvent) -> void:
	if editable and event is InputEventKey and event.pressed and event.keycode in [KEY_UP, KEY_DOWN]:
		commit()
		var previous := value
		value += 0.25 if event.keycode == KEY_UP else -0.25
		if value != previous:
			value_changed.emit(value)
		accept_event()
