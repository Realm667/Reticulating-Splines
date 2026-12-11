class_name CityDesktopPresentation
extends Node

var graphics: DesktopGraphics
var map_view: CityMapControl
var editor: ScurkEditorControl
var place_print: ScurkPlacePrintControl
var print_dialog: ScurkPrintControl
var presenter: DesktopCursorPresenter
var icon_key := ""
var icon_image: Image
var _project_icon: Image
var _pointer_position := Vector2.ZERO


func _ready() -> void:
	_pointer_position = get_viewport().get_mouse_position()
	presenter = DesktopCursorPresenter.new()
	add_child(presenter)
	var texture := load(ProjectSettings.get_setting("application/config/icon", "")) as Texture2D
	_project_icon = texture.get_image() if texture != null else null
	_update_icon()


func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_pointer_position = event.position


func _process(_delta: float) -> void:
	var window := get_window()
	var exclusive := window.get_last_exclusive_window()

	if not window.has_focus() or (exclusive != null and exclusive != window):
		presenter.clear_cursor()

		return

	var viewport := get_viewport()
	var hovered := viewport.gui_get_hovered_control()
	var selection := cursor_selection(hovered)

	if selection == null:
		presenter.clear_cursor()

		return

	presenter.present(selection.app, selection.group, _pointer_position,
		selection.shape if selection.shape >= 0 else hovered.get_cursor_shape(hovered.get_local_mouse_position()))


func _exit_tree() -> void:
	if _project_icon != null:
		DisplayServer.set_icon(_project_icon)


func set_graphics(value: DesktopGraphics) -> void:
	graphics = value
	presenter.set_graphics(value)
	icon_key = ""
	_update_icon()


func cursor_selection(hovered: Control, display_width := -1) -> CursorSelection:
	if hovered == null or not hovered.is_visible_in_tree():
		return null

	if hovered == map_view and map_view.city != null:
		var role := map_view.desktop_cursor_role if map_view.edit_enabled else 0

		if map_view.is_panning():
			role = 10 # godot middle-button panning uses the supplied hand artwork
		elif (map_view.control_bindings.is_held("tool_query_modifier")
				and map_view.interaction.click_queries(true, map_view.control_bindings.is_held("tool_shape_modifier"))):
			role = 23

		if role == 0:
			return null

		var app := map_view.desktop_cursor_app
		if role == 100:
			return CursorSelection.new("multiplayer", 1)

		if app != "scurk" and display_width < 0:
			display_width = DisplayServer.screen_get_size(get_window().current_screen).x
		return CursorSelection.new(app, (31000 if app == "scurk" else DesktopCursorRules.city_family(display_width)) + role)

	if hovered is ScurkObjectList and hovered.drop_target and get_viewport().gui_is_dragging():
		var data: Variant = get_viewport().gui_get_drag_data()

		if hovered._can_drop_data(hovered.get_local_mouse_position(), data):
			return CursorSelection.new("scurk", 30004 if data.large_ids.size() == 1 else 30005,
				Input.CURSOR_CAN_DROP)

	return null


func _update_icon() -> void:
	if icon_key == "reticulating-splines":
		return
	icon_key = "reticulating-splines"
	icon_image = _project_icon
	if icon_image != null:
		DisplayServer.set_icon(icon_image)


# own cursor display only over an active drawing surface


class CursorSelection extends RefCounted:
	var app: String
	var group: int
	# a negative shape keeps the hovered control's own cursor shape
	var shape: int

	func _init(cursor_app: String, cursor_group: int, cursor_shape := -1) -> void:
		app = cursor_app
		group = cursor_group
		shape = cursor_shape
