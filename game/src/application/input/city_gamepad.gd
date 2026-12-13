class_name CityGamepad
extends RefCounted
## Native gamepad input shares the camera, tool previews and edit commands.

const DEAD_ZONE := 0.22
const NO_TILE := Vector2i(-1, -1)
const STEPS := {
	JOY_BUTTON_DPAD_LEFT: Vector2i.LEFT, JOY_BUTTON_DPAD_RIGHT: Vector2i.RIGHT,
	JOY_BUTTON_DPAD_UP: Vector2i.UP, JOY_BUTTON_DPAD_DOWN: Vector2i.DOWN,
}

var app: CityApplication
var active := false
var _device := -1
var _axes := Vector4.ZERO
var _cursor := Vector2.INF
var _tool := Vector2i(-1, -1)
var _anchored := false
var _tools := false
var _palette := false
var _dpad := -1
var _repeat := 0.0
var _document: Sc2File


func _init(application: CityApplication) -> void:
	app = application
	_bind_ui_button(&"ui_accept", JOY_BUTTON_A)
	_bind_ui_button(&"ui_cancel", JOY_BUTTON_B)
	Input.joy_connection_changed.connect(_connection_changed)


static func _bind_ui_button(action: StringName, button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.device = -1
	event.button_index = button
	if not InputMap.action_has_event(action, event):
		InputMap.action_add_event(action, event)


func input(event: InputEvent) -> bool:
	if (event is InputEventMouseButton and event.pressed or event is InputEventScreenTouch and event.pressed
			or event is InputEventKey and event.pressed
			or event is InputEventMouseMotion and not event.relative.is_zero_approx()):
		if active:
			_reset()
		return false
	if not (event is InputEventJoypadButton or event is InputEventJoypadMotion):
		return false
	if app.get_window().mode == Window.MODE_MINIMIZED:
		return true
	if event is InputEventJoypadMotion:
		if event.axis > JOY_AXIS_RIGHT_Y or ((not active or event.device != _device) and absf(event.axis_value) < DEAD_ZONE):
			return false
	else:
		if not event.pressed:
			if event.device == _device and event.button_index == _dpad:
				_dpad = -1
			return false
	if _device != event.device:
		_axes = Vector4.ZERO
		_dpad = -1
		_device = event.device
	active = true
	if event is InputEventJoypadMotion:
		_axes[event.axis] = event.axis_value
		return _map_allowed() and not _tools
	if _tools and app.city_toolbar.hold_menu.visible:
		return false
	if not _map_allowed():
		if event.button_index == JOY_BUTTON_B and app.main_menu.visible and not app.city_dialogs.has_visible_window() \
				and app.get_viewport().get_embedded_subwindows().all(func(window: Window) -> bool: return not window.visible) \
				and app.document_state.city != null:
			app.interface.hide_main_menu()
			return true
		return false
	var button: int = event.button_index
	if _tools:
		if button in [JOY_BUTTON_B, JOY_BUTTON_X]:
			_close_tools()
			return true
		if button == JOY_BUTTON_A:
			var selected := app.city_toolbar.activate_gamepad_group(app.get_viewport().gui_get_focus_owner())
			_palette = app.city_toolbar.hold_menu.visible
			if selected and not _palette:
				_close_tools()
			return selected
		return false
	_process_map(0.0)
	var map := app.map_view
	match button:
		JOY_BUTTON_A:
			if not map.selection.is_left_drag_active() or _anchored:
				_anchored = map.selection.confirm_gamepad_selection(map.gamepad_cursor_tile, _anchored)
		JOY_BUTTON_B:
			_cancel_selection()
		JOY_BUTTON_X:
			_cancel_selection()
			_tools = true
			app.city_toolbar.focus_gamepad_tools(app.tool_state.selected_group)
		JOY_BUTTON_Y:
			_cancel_selection()
			app.city_files.save_city()
		JOY_BUTTON_START:
			_cancel_selection()
			app.interface.show_main_menu()
		JOY_BUTTON_BACK:
			app.controls.toggle_pause()
		JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER:
			map.camera._change_zoom(1 if button == JOY_BUTTON_RIGHT_SHOULDER else -1, _cursor)
		_:
			if not STEPS.has(button):
				return false
			_dpad = button
			_repeat = 0.32
			_step_tile(STEPS[button])
	return true


func process(delta: float) -> void:
	if not active:
		return
	if _palette and not app.city_toolbar.hold_menu.visible:
		_close_tools()
	if not _map_allowed() or _tools:
		_cancel_selection()
		_clear_cursor()
		_dpad = -1
		return
	# Embedded dialogs can receive the neutral event instead of the city.
	if Input.get_connected_joypads().has(_device):
		_axes = Vector4(Input.get_joy_axis(_device, JOY_AXIS_LEFT_X), Input.get_joy_axis(_device, JOY_AXIS_LEFT_Y),
			Input.get_joy_axis(_device, JOY_AXIS_RIGHT_X), Input.get_joy_axis(_device, JOY_AXIS_RIGHT_Y))
	_process_map(delta)


func _map_allowed() -> bool:
	return app.city_toolbar != null and app.camera_input.camera_keys_allowed() \
		and not app.map_view.photo_mode_active and not app.map_view.region_backdrop.busy() \
		and app.map_view.city_source != null and app.map_view.city != null


func _process_map(delta: float) -> void:
	var map := app.map_view
	var bounds := map.camera._camera_rect().grow(-12.0)
	if not bounds.has_area():
		return
	var tool := Vector2i(app.tool_state.selected_group, app.tool_state.selected_subtool)
	if _document != app.document_state.current_document or _tool != tool:
		_cancel_selection()
		if _document != app.document_state.current_document:
			_cursor = Vector2.INF
		_document = app.document_state.current_document
		_tool = tool
	if _anchored and not map.selection.is_left_drag_active() and map.navigation.placement_tile() == NO_TILE:
		_anchored = false
	if not _cursor.is_finite():
		_cursor = bounds.get_center()
	var camera := _stick(Vector2(_axes.x, _axes.y))
	if not camera.is_zero_approx():
		map.pan_screen(camera * delta * bounds.size.y * 0.8)
	var pointer := _stick(Vector2(_axes.z, _axes.w))
	_cursor = (_cursor + pointer * delta * bounds.size.y * 0.9).clamp(bounds.position, bounds.end)
	var tile := map.gamepad_cursor_tile
	if tile == NO_TILE or not camera.is_zero_approx() or not pointer.is_zero_approx():
		tile = map.camera._tile_at(_cursor)
	if map.gamepad_cursor_tile != tile or map.hover_tile != tile:
		map.gamepad_cursor_tile = tile
		map.selection.update_gamepad_selection(tile, _anchored)
	if _dpad >= 0 and delta > 0.0:
		_repeat -= delta
		if _repeat <= 0.0:
			_repeat = 0.11
			_step_tile(STEPS[_dpad])


func _step_tile(step: Vector2i) -> void:
	var map := app.map_view
	var tile := map.gamepad_cursor_tile if map.gamepad_cursor_tile.x >= 0 else map.center_tile()
	if tile.x < 0:
		return
	tile = (tile + step).clamp(Vector2i.ZERO, Vector2i.ONE * (map.city.map_size - 1))
	var polygon := CityIsometricRenderer.terrain_surface_polygon(map.city, tile.x, tile.y)
	var scale := map.camera._view_scale()
	var center := (polygon[0] + polygon[2]) * 0.5 * scale + map.camera._draw_offset(scale)
	var bounds := map.camera._camera_rect().grow(-12.0)
	_cursor = center.clamp(bounds.position, bounds.end)
	map.pan_screen(center - _cursor)
	map.gamepad_cursor_tile = tile
	map.selection.update_gamepad_selection(tile, _anchored)


static func _stick(value: Vector2) -> Vector2:
	var length := value.length()
	if length <= DEAD_ZONE:
		return Vector2.ZERO
	return value / length * pow((minf(1.0, length) - DEAD_ZONE) / (1.0 - DEAD_ZONE), 1.5)


func _cancel_selection() -> void:
	if _anchored:
		_anchored = false
		app.map_view.cancel_active_selection()


func _clear_cursor() -> void:
	if app.map_view != null and app.map_view.gamepad_cursor_tile != NO_TILE:
		app.map_view.gamepad_cursor_tile = NO_TILE
		app.map_view.selection._clear_hover()


func _close_tools() -> void:
	_tools = false
	_palette = false
	var focus := app.get_viewport().gui_get_focus_owner()
	if focus != null and app.city_toolbar.is_ancestor_of(focus):
		focus.release_focus()


func _reset() -> void:
	_cancel_selection()
	_clear_cursor()
	_close_tools()
	active = false
	_axes = Vector4.ZERO
	_cursor = Vector2.INF
	_dpad = -1


func _connection_changed(device: int, connected: bool) -> void:
	if device == _device and not connected:
		_reset()
		_device = -1
