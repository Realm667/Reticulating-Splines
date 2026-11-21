class_name CityAchievementNotice
extends Button
## Compact, non-modal notification with a direct link to the city register.

signal requested(id: String)

const View = preload("res://src/ui/city_windows/city_achievement_presentation.gd")
var _row: HBoxContainer
var _caption: Label
var _title: Label
var _award_id := ""
var _animation: Tween


func _ready() -> void:
	hide()
	focus_mode = Control.FOCUS_NONE
	z_index = 8
	_row = HBoxContainer.new()
	_row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_row.offset_left = 12
	_row.offset_right = -12
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_theme_constant_override("separation", 11)
	add_child(_row)
	var text_stack := VBoxContainer.new()
	text_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_stack.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text_stack.add_theme_constant_override("separation", 1)
	_row.add_child(text_stack)
	_caption = Label.new()
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.add_theme_font_size_override("font_size", 12)
	text_stack.add_child(_caption)
	_title = Label.new()
	_title.theme_type_variation = &"SectionHeading"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.add_theme_font_size_override("font_size", 16)
	text_stack.add_child(_title)
	pressed.connect(func() -> void:
		var id := _award_id
		dismiss()
		requested.emit(id))


func show_award(id: String, stage: int, vertical_inset: int, repeat := false) -> void:
	dismiss()
	_award_id = id
	for state: String in ["normal", "hover", "pressed", "focus"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color("#2c3137") if repeat else Color("#322c22")
		if state != "normal":
			box.bg_color = Color("#373e45") if repeat else Color("#403520")
		box.border_color = Color("#858e98") if repeat else Color("#d2ab65")
		box.set_border_width_all(1)
		box.border_width_left = 3
		box.set_corner_radius_all(5)
		add_theme_stylebox_override(state, box)
	_caption.text = tr("Already earned in another city") if repeat else tr("City achievement unlocked")
	_caption.add_theme_color_override("font_color", Color("#bec7ce") if repeat else Color("#e5bd78"))
	_title.add_theme_color_override("font_color", Color("#e2e7ec") if repeat else Color("#fff4dc"))
	if _row.get_child_count() > 1:
		var previous := _row.get_child(0)
		_row.remove_child(previous)
		previous.queue_free()
	var stamp := View.seal(id, 46, not repeat, false, repeat, stage)
	_row.add_child(stamp)
	_row.move_child(stamp, 0)
	_title.text = tr("%s · %s") % [View.label(id), View.population_goal(stage)] if id == "growth" and stage >= 0 else View.label(id)
	tooltip_text = tr("Open city achievements")
	set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	offset_right = -18
	offset_left = -minf(350.0, get_viewport_rect().size.x - 18.0)
	offset_bottom = -44 - minf(vertical_inset, get_viewport_rect().size.y * 0.52)
	offset_top = offset_bottom - 72
	modulate.a = 0.0
	show()
	_animation = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_animation.tween_property(self, "modulate:a", 1.0, 0.18)
	_animation.tween_interval(4.8)
	_animation.tween_property(self, "modulate:a", 0.0, 0.24)
	_animation.tween_callback(hide)


func dismiss() -> void:
	if _animation != null and _animation.is_valid():
		_animation.kill()
	hide()
