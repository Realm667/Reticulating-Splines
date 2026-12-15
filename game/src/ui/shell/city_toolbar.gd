class_name CityToolbar
extends PanelContainer


@warning_ignore_start("integer_division")

signal button_clicked
signal brush_changed
signal regenerate_requested
signal start_city_requested
signal group_requested(index: int)
signal subtool_requested(index: int)
signal rotate_requested(counter_clockwise: bool)
signal zoom_out_requested
signal zoom_in_requested
signal overlay_requested(mode: CityViewMode.Mode)
signal zones_view_requested
signal surface_visibility_requested(visible: bool, layer: String)
signal underground_water_mains_visibility_requested(visible: bool)
signal underground_pipes_visibility_requested(visible: bool)
signal underground_subways_visibility_requested(visible: bool)
signal underground_tunnels_visibility_requested(visible: bool)
signal help_requested(topic: String)

const LANDSCAPE_TOOL_ORDER := [
	Vector2i(
		CityToolIds.Group.BULLDOZER,
		CityToolIds.Bulldozer.RAISE,
	), Vector2i(
		CityToolIds.Group.BULLDOZER,
		CityToolIds.Bulldozer.LOWER,
	), Vector2i(
		CityToolIds.Group.BULLDOZER,
		CityToolIds.Bulldozer.STRETCH,
	), Vector2i(CityToolIds.Group.BULLDOZER, CityToolIds.Bulldozer.LEVEL),
	Vector2i(
		CityToolIds.Group.BULLDOZER,
		CityToolIds.Bulldozer.RAISE_SEA,
	), Vector2i(
		CityToolIds.Group.BULLDOZER,
		CityToolIds.Bulldozer.LOWER_SEA,
	), Vector2i(
		CityToolIds.Group.LANDSCAPE,
		CityToolIds.Landscape.WATER,
	), Vector2i(CityToolIds.Group.LANDSCAPE, CityToolIds.Landscape.STREAM),
	Vector2i(
		CityToolIds.Group.LANDSCAPE,
		CityToolIds.Landscape.TREES,
	), Vector2i(
		CityToolIds.Group.LANDSCAPE,
		CityToolIds.Landscape.FOREST,
	), Vector2i(CityToolIds.Group.QUERY, CityToolIds.Query.QUERY), Vector2i(CityToolIds.Group.CENTERING, CityToolIds.Centering.CENTER),
]
const Tools = preload("res://src/tools/shared/tool_catalog.gd")
const HoldMenu = preload("res://src/ui/shell/city_tool_hold_menu.gd")
const ToolbarIcons = preload("res://src/ui/shell/city_toolbar_icons.gd")
const LANDSCAPE_ICONS := preload("res://src/ui/shell/icons/landscape_editor.png")
const LANDSCAPE_ICON_SIZE := 24
const HOLD_SECONDS := 0.35
# data view list id of the zones view, after the data mode ids
const ZONES_VIEW_ID := 1000
const GROUP_ICON_REGIONS := [
	Rect2i(0, 0, 23, 23), Rect2i(24, 0, 26, 23), Rect2i(50, 0, 20, 23),
	Rect2i(70, 0, 25, 23), Rect2i(95, 0, 21, 23), Rect2i(116, 0, 24, 23),
	Rect2i(140, 0, 23, 23), Rect2i(163, 0, 23, 23), Rect2i(186, 0, 23, 23),
	Rect2i(209, 0, 23, 23), Rect2i(232, 0, 23, 23), Rect2i(255, 0, 23, 23),
	Rect2i(278, 0, 23, 23), Rect2i(302, 0, 23, 23), Rect2i(325, 0, 23, 23),
	Rect2i(348, 0, 29, 23), Rect2i(377, 0, 26, 23), Rect2i(510, 0, 21, 23),
]

var landmarks_button: Button
var _landmarks_enabled := false
var start_city_button: Button
var landscape_editor := false
var land_mode := false
var brush_controls: VBoxContainer
var brush_size_input: SpinBox
var brush_shape_input: OptionButton
var forest_density: HSlider
var _brush_wheel_updated_ms := -50
var landscape_tools: GridContainer
var regenerate_button: Button
var landscape_buttons: Dictionary = {}
var data_view_input: OptionButton
var hold_menu: CityToolHoldMenu
var _current_city: CityState
var _icon_provider := Callable()
var _selected_subtool := 0
var _group_subtools: Dictionary = {}
var _dismiss_mouse_buttons := 0
var _hold_generation := 0
var _hold_group := -1
var _held_menu_group := -1
var toolbar_art: Image
var toolbar_buttons: Array[Button] = []
var rotate_counter_clockwise_button: Button
var rotate_clockwise_button: Button
var zoom_out_button: Button
var zoom_in_button: Button
var child_tool_scroll: ScrollContainer
var child_tool_buttons: Dictionary = {}
var child_palette: CityChildToolPalette
var view_layers_heading: Label
var view_visibility_checks: Dictionary = {}
var view_mode_buttons: Dictionary[CityViewMode.Mode, CheckBox] = {}
# the key that turns a click on a button into a request for its help
var control_bindings := ControlBindings.defaults()
# the help topics of the buttons that are not tools
var _help_topics: Dictionary[Control, String] = {}
var layers_button: Button
var layers_popup: PopupPanel
var classic_footer: VBoxContainer
var _layer_controls: Array[Control] = []
var _layer_column: VBoxContainer
var _classic_layout := false


func _ready() -> void:
	AppUiTheme.bind_frosted_panel(self)
	start_city_button = %StartCityButton
	rotate_counter_clockwise_button = %RotateCounterClockwiseButton
	rotate_clockwise_button = %RotateClockwiseButton
	zoom_out_button = %ZoomOutButton
	zoom_in_button = %ZoomInButton
	view_layers_heading = %ViewLayersHeading
	data_view_input = %DataViewInput
	data_view_input.clear()
	data_view_input.add_item("Data view: off", 0)

	# follow cityviewmode so new data views appear without touching the scene
	# item ids stay in data_modes order while the list reads alphabetically
	var data_view_titles: Array = []

	for index in CityViewMode.DATA_MODES.size():
		data_view_titles.append([str(CityDataView.TITLES[index]), index + 1])

	data_view_titles.append(["Zones", ZONES_VIEW_ID])

	data_view_titles.sort_custom(func(a: Array, b: Array) -> bool: return a[0].naturalnocasecmp_to(b[0]) < 0)

	for entry in data_view_titles:
		data_view_input.add_item(entry[0], entry[1])

	data_view_input.select(0)
	view_mode_buttons = {
		CityViewMode.Mode.CITY: %CityView,
		CityViewMode.Mode.UNDERGROUND: %UndergroundView,
		CityViewMode.Mode.HEIGHT: %HeightView,
	}
	view_visibility_checks = {
		"buildings": %BuildingsVisible, "networks": %NetworksVisible,
		"water": %WaterVisible, "trees": %TreesVisible,
		"signs": %SignsVisible, "vehicles": %VehiclesVisible,
		"water_mains": %WaterMainsVisible, "pipes": %PipesVisible, "subways": %SubwaysVisible,
		"tunnels": %TunnelsVisible,
	}

	hold_menu = HoldMenu.new()
	hold_menu.subtool_requested.connect(subtool_requested.emit)
	add_child(hold_menu)
	move_child(hold_menu, 0)
	child_palette = hold_menu.palette
	hold_menu.popup_hide.connect(_on_flyout_closed)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_cancel_hold()
			hold_menu.hide())
	if is_inside_tree():
		get_viewport().size_changed.connect(_cancel_hold)
		get_viewport().size_changed.connect(hold_menu.hide)
	start_city_button.pressed.connect(start_city_requested.emit)
	var tool_button_group := ButtonGroup.new()

	for group_index in range(CityToolIds.Group.SIGNS):
		_add_group_button(%ToolGroups, tool_button_group, group_index)

	for group_index in range(CityToolIds.Group.SIGNS, CityToolIds.Group.CENTERING):
		_add_group_button(%SpecialTools, tool_button_group, group_index)

	landmarks_button = Button.new()
	landmarks_button.custom_minimum_size = Vector2(32, 32)
	landmarks_button.theme_type_variation = "ToolbarCategoryButton"
	landmarks_button.tooltip_text = "Landmarks"
	landmarks_button.draw.connect(_landmark_icon)
	%SpecialTools.add_child(landmarks_button)
	set_landmarks(false)
	_add_group_button(%ZoomButtons, tool_button_group, CityToolIds.Group.CENTERING)
	toolbar_buttons[CityToolIds.Group.CENTERING].size_flags_horizontal = Control.SIZE_EXPAND_FILL

	brush_controls = %BrushControls
	brush_size_input = %BrushSizeInput
	brush_shape_input = %BrushShapeInput
	forest_density = %ForestDensity
	forest_density.value_changed.connect(_refresh_forest_density)
	_refresh_forest_density(forest_density.value)
	%SeaLevelReference.pressed.connect(overlay_requested.emit.bind(CityViewMode.Mode.HEIGHT))
	brush_size_input.get_line_edit().set("minimum_character_width", 2)
	landscape_tools = %LandscapeTools
	regenerate_button = %RegenerateTerrainButton
	brush_size_input.value_changed.connect(func(_value: float) -> void: brush_changed.emit())
	brush_shape_input.item_selected.connect(func(_index: int) -> void: brush_changed.emit())
	regenerate_button.pressed.connect(regenerate_requested.emit)
	_refresh_artwork_buttons(self)
	rotate_counter_clockwise_button.pressed.connect(rotate_requested.emit.bind(true))
	rotate_clockwise_button.pressed.connect(rotate_requested.emit.bind(false))
	zoom_out_button.pressed.connect(zoom_out_requested.emit)
	zoom_in_button.pressed.connect(zoom_in_requested.emit)

	child_palette.build()
	child_tool_scroll = child_palette.scroll
	child_tool_buttons = child_palette.buttons

	for mode in view_mode_buttons:
		view_mode_buttons[mode].pressed.connect(overlay_requested.emit.bind(mode))

	data_view_input.item_selected.connect(func(index: int) -> void:
		var id := data_view_input.get_item_id(index)

		if id == ZONES_VIEW_ID:
			zones_view_requested.emit()
		else:
			overlay_requested.emit(CityViewMode.Mode.CITY if id == 0 else CityViewMode.DATA_MODES[id - 1]))

	for layer in ["buildings", "networks", "water", "trees", "signs", "vehicles"]:
		view_visibility_checks[layer].toggled.connect(_on_surface_visibility_toggled.bind(layer))

	view_visibility_checks.water_mains.toggled.connect(underground_water_mains_visibility_requested.emit)
	view_visibility_checks.pipes.toggled.connect(underground_pipes_visibility_requested.emit)
	view_visibility_checks.subways.toggled.connect(underground_subways_visibility_requested.emit)
	view_visibility_checks.tunnels.toggled.connect(underground_tunnels_visibility_requested.emit)
	_help_topics = {
		rotate_counter_clockwise_button: "Rotate Counter-Clockwise", rotate_clockwise_button: "Rotate Clockwise",
		zoom_in_button: "Zoom In", zoom_out_button: "Zoom Out",
		view_visibility_checks.buildings: "Building Layer", view_visibility_checks.signs: "Sign Layer",
		view_visibility_checks.networks: "Network Layer", view_visibility_checks.trees: "Tree Layer",
		view_mode_buttons[CityViewMode.Mode.UNDERGROUND]: "Under-View Layer",
		start_city_button: "Done", regenerate_button: "Make New Map",
	}
	_watch_buttons(self)
	_build_classic_controls()
	theme_changed.connect(_sync_classic_layout.call_deferred)
	_sync_classic_layout()


func _build_classic_controls() -> void:
	_layer_column = VBoxContainer.new()
	_layer_column.custom_minimum_size.x = 210
	layers_popup = PopupPanel.new()
	layers_popup.theme = AppUiTheme.current()
	add_child(layers_popup)
	MenuMotion.bind(layers_popup)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layers_popup.add_child(scroll)
	scroll.add_child(_layer_column)
	_layer_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layers_popup.close_requested.connect(layers_popup.hide)
	layers_popup.popup_hide.connect(_on_flyout_closed)
	layers_popup.window_input.connect(func(event: InputEvent) -> void:
		if event.is_action_pressed("ui_cancel"):
			layers_popup.set_input_as_handled()
			layers_popup.hide())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			layers_popup.hide())
	if get_viewport() != null:
		get_viewport().size_changed.connect(layers_popup.hide)
	for control in [view_layers_heading, $Margin/Column/ViewModes, data_view_input, $Margin/Column/Layers]:
		_layer_controls.append(control)
	classic_footer = VBoxContainer.new()
	classic_footer.visible = false
	$Margin/Column.add_child(classic_footer)
	layers_button = Button.new()
	layers_button.text = "Layers"
	classic_footer.add_child(layers_button)
	layers_button.pressed.connect(show_layers)


func show_layers() -> void:
	if not _classic_layout or not is_visible_in_tree():
		return
	var requested := Vector2i(_layer_column.get_combined_minimum_size()) + Vector2i(16, 16)
	layers_popup.popup(CityToolHoldMenu.fit_to_view(layers_button.get_global_rect(), requested, Rect2i(get_viewport_rect())))
	view_mode_buttons[CityViewMode.Mode.CITY].grab_focus.call_deferred()


func _sync_classic_layout() -> void:
	if not is_node_ready() or _classic_layout == AppUiTheme.is_classic():
		return
	_classic_layout = AppUiTheme.is_classic()
	layers_popup.hide()
	hold_menu.hide()
	for control in _layer_controls:
		control.reparent(_layer_column if _classic_layout else $Margin/Column)
	classic_footer.visible = _classic_layout
	$Margin/Column/LandscapeSpacer.visible = not _classic_layout
	$Margin/Column/ChildPaletteDivider.visible = not _classic_layout
	custom_minimum_size.x = 0 if _classic_layout else 180
	reset_size()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		_cancel_hold()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_cancel_hold()
	if _hold_group >= 0 and event is InputEventMouseMotion:
		var button := toolbar_buttons[_hold_group]
		var local: Vector2 = button.get_global_transform_with_canvas().affine_inverse() * event.position
		if not Rect2(Vector2.ZERO, button.size).has_point(local):
			_cancel_hold()
	# PopupPanel dismisses before forwarding an outside click to this viewport.
	# Consume that complete gesture so closing the menu cannot also build a tile.
	if _dismiss_mouse_buttons != 0 and event is InputEventMouse:
		get_viewport().set_input_as_handled()
		if event is InputEventMouseButton and not event.pressed:
			_dismiss_mouse_buttons &= ~(1 << (event.button_index - 1))
		return
	if not brush_controls.is_visible_in_tree() or not event is InputEventMouseButton:
		return

	var mouse := event as InputEventMouseButton
	if mouse.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return
	if not brush_size_input.get_global_rect().has_point(mouse.position):
		return

	# consume before spinbox or lineedit handles the wheel a second time
	get_viewport().set_input_as_handled()
	if not mouse.pressed:
		return

	var now := Time.get_ticks_msec()
	if now - _brush_wheel_updated_ms < 50:
		return

	_brush_wheel_updated_ms = now
	brush_size_input.value += 1 if mouse.button_index == MOUSE_BUTTON_WHEEL_UP else -1


func _on_flyout_closed() -> void:
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_held_menu_group = -1
	_dismiss_mouse_buttons = Input.get_mouse_button_mask()
	if _dismiss_mouse_buttons != 0:
		get_viewport().set_input_as_handled()


func group_icon(group_index: int) -> Texture2D:
	if group_index < 0 or group_index >= GROUP_ICON_REGIONS.size():
		return null

	var original := _toolbar_icon(GROUP_ICON_REGIONS[group_index]) if toolbar_art != null else null
	return original if original != null else ToolbarIcons.CATEGORIES[group_index]


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_cancel_hold()
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		for group: int in _group_subtools:
			_refresh_group_icon(group)
		if is_node_ready():
			_refresh_forest_density(forest_density.value)
			if _current_city != null:
				update_sea_level(_current_city)


func _refresh_forest_density(value: float) -> void:
	var caption := tr("Tree density: %d%%") % int(value)
	%ForestDensityLabel.text = caption
	forest_density.tooltip_text = caption


func show_forest_density(enabled: bool) -> void:
	%ForestDensityRow.visible = enabled


func update_sea_level(city: CityState) -> void:
	if landscape_editor:
		%SeaLevelReference.text = tr("Sea level: %d") % (city.sea_level() + 1)


func show_tool_group(
	group_index: int,
	city: CityState,
	icon_provider: Callable = Callable(),
	preferred_subtool := -1,
) -> int:
	if group_index < 0 or group_index >= Tools.GROUPS.size():
		return 0

	_current_city = city
	_icon_provider = icon_provider
	# Async map/style refreshes may reapply this same group after the press.
	# Rebuilding its contents must not dismiss the menu the player just opened.
	if child_palette.shown_group != group_index or landscape_editor or land_mode:
		hold_menu.hide()
	if land_mode:
		return 0

	for button_index in toolbar_buttons.size():
		toolbar_buttons[button_index].button_pressed = button_index == group_index

	_refresh_group_buttons(city)
	var selected := child_palette.show_tool_group(group_index, city, icon_provider, preferred_subtool)
	if landscape_editor:
		_build_landscape_tools()
	return selected


func sync_child_tool_selection(group_index: int, subtool_index: int) -> void:
	_selected_subtool = subtool_index
	_group_subtools[group_index] = subtool_index
	child_palette.sync_selection(subtool_index)
	_refresh_group_icon(group_index)
	for key in landscape_buttons:
		landscape_buttons[key].set_pressed_no_signal(key == Vector2i(group_index, subtool_index))


func refresh_child_tool_icons(icon_provider: Callable) -> void:
	_icon_provider = icon_provider
	child_palette.refresh_icons(icon_provider)
	for group: int in _group_subtools:
		_refresh_group_icon(group)


func _refresh_group_icon(group_index: int) -> void:
	if group_index < 0 or group_index >= toolbar_buttons.size():
		return
	var button := toolbar_buttons[group_index]
	var tool_index := int(_group_subtools.get(group_index, -1))
	var tool := Tools.tool(group_index, tool_index) if tool_index >= 0 else null
	# Category artwork stays stable; selected construction sprites belong in the flyout.
	button.icon = group_icon(group_index)
	if button.icon is PixelArtTexture:
		(button.icon as PixelArtTexture).limit_upscale = true
	button.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if toolbar_art != null else CanvasItem.TEXTURE_FILTER_LINEAR
	button.text = str(group_index + 1) if button.icon == null else ""
	button.tooltip_text = tr(str(Tools.GROUPS[group_index].name))
	if tool != null:
		button.tooltip_text += "\n" + tr(str(tool.name))
	button.queue_redraw()


func refresh_tool_availability(
	city: CityState,
	group_index: int,
	selected_subtool: int,
	selected_was_available: bool,
) -> bool:
	var changed := _refresh_group_buttons(city)

	return child_palette.refresh_availability(
		city, group_index, selected_subtool, selected_was_available
	) or changed


# the Emergency button works only in disaster mode
func _refresh_group_buttons(city: CityState) -> bool:
	if city == null or toolbar_buttons.size() <= CityToolIds.Group.DISPATCH:
		return false

	var button := toolbar_buttons[CityToolIds.Group.DISPATCH]
	var disabled := not ToolAvailability.is_dispatch_enabled(city)

	if button.disabled == disabled:
		return false

	button.disabled = disabled

	if disabled and child_palette.shown_group == CityToolIds.Group.DISPATCH:
		hold_menu.hide()

	return true


func tool_button_tooltip(
	group_index: int, subtool_index: int, available: bool
) -> String:
	return child_palette.tool_button_tooltip(
		group_index, subtool_index, available
	)


func _add_group_button(
	parent: Control, button_group: ButtonGroup, group_index: int
) -> void:
	var button := Button.new()
	button.custom_minimum_size = Vector2(32, 32)
	button.expand_icon = true
	button.add_theme_constant_override("icon_max_width", 28)
	button.toggle_mode = true
	button.button_group = button_group
	button.theme_type_variation = "ToolbarCategoryButton"
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	button.pressed.connect(_activate_group.bind(group_index))
	if group_index < CityToolIds.Group.SIGNS or group_index == CityToolIds.Group.QUERY:
		button.draw.connect(func() -> void:
			var corner := button.size - Vector2(4, 4)
			button.draw_colored_polygon(PackedVector2Array([
				corner - Vector2(5, 0), corner - Vector2(0, 5), corner,
			]), button.get_theme_color("font_color")))
	parent.add_child(button)
	toolbar_buttons.append(button)
	_refresh_group_icon(group_index)


func _toolbar_icon(region: Rect2i) -> Texture2D:
	var scale := toolbar_art.get_width() / 865 if toolbar_art != null and toolbar_art.get_size() in [Vector2i(1730, 46), Vector2i(3460, 92)] else 1
	region = Rect2i(region.position * scale, region.size * scale)
	if (
		toolbar_art == null
		or not Rect2i(Vector2i.ZERO, toolbar_art.get_size()).encloses(region)
	):
		return null

	var image := toolbar_art.get_region(region)
	image.convert(Image.FORMAT_RGBA8)
	var background := image.get_pixel(0, 0)
	var minimum := Vector2i(image.get_width(), image.get_height())
	var maximum := Vector2i(-1, -1)

	for y in image.get_height():
		for x in image.get_width():
			var color := image.get_pixel(x, y)

			if color.is_equal_approx(background):
				image.set_pixel(x, y, Color(color.r, color.g, color.b, 0.0))
			else:
				minimum.x = mini(minimum.x, x)
				minimum.y = mini(minimum.y, y)
				maximum.x = maxi(maximum.x, x)
				maximum.y = maxi(maximum.y, y)

	if maximum.x < minimum.x:
		return null

	var bounds := Rect2i(minimum, maximum - minimum + Vector2i.ONE)
	if scale > 1:
		return HdArtworkTexture.create(image.get_region(bounds), Vector2i(ceili(bounds.size.x / float(scale)), ceili(bounds.size.y / float(scale))))

	return PixelArtTexture.wrap(ImageTexture.create_from_image(image.get_region(bounds)))


func _on_surface_visibility_toggled(layer_visible: bool, layer: String) -> void:
	surface_visibility_requested.emit(layer_visible, layer)


func sync_view_mode(mode: CityViewMode.Mode, zones_view := false) -> void:
	if data_view_input != null:
		var id := ZONES_VIEW_ID if zones_view else CityViewMode.DATA_MODES.find(mode) + 1
		data_view_input.select(data_view_input.get_item_index(id))

	for key in view_mode_buttons:
		view_mode_buttons[key].set_pressed_no_signal(key == mode)


func _activate_group(group_index: int) -> void:
	# The hold already selected this group. Its original mouse release must
	# not select it again and dismiss the popup that just opened.
	if _held_menu_group == group_index:
		return
	hold_menu.hide()
	group_requested.emit(group_index)


func _cancel_hold() -> void:
	_hold_generation += 1
	_hold_group = -1


func _start_hold(group_index: int) -> void:
	_cancel_hold()
	_held_menu_group = -1
	_hold_group = group_index
	get_tree().create_timer(HOLD_SECONDS, true, false, true).timeout.connect(
		_finish_hold.bind(_hold_generation, group_index), CONNECT_ONE_SHOT)


func _finish_hold(generation: int, group_index: int) -> void:
	if generation != _hold_generation or _hold_group != group_index:
		return
	_cancel_hold()
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or landscape_editor or land_mode or not is_visible_in_tree():
		return
	var button := toolbar_buttons[group_index]
	if button.disabled or not button.is_visible_in_tree():
		return
	button.pressed.emit()
	_held_menu_group = group_index
	_open_group_menu(group_index)


func _open_group_menu(group_index: int) -> void:
	if landscape_editor or land_mode or not is_inside_tree() or not is_visible_in_tree() or toolbar_buttons[group_index].disabled:
		return
	if child_palette.shown_group != group_index or child_tool_buttons.size() < 2:
		return
	# Anchor to the outer sidebar edge, including groups in its left column.
	var anchor := toolbar_buttons[group_index].get_global_rect()
	anchor.size.x = get_global_rect().end.x - anchor.position.x
	hold_menu.show_palette(_selected_subtool, anchor)


func focus_gamepad_tools(group_index: int) -> void:
	var button := toolbar_buttons[group_index] if not landscape_editor else start_city_button
	if button.disabled or not button.is_visible_in_tree():
		button = toolbar_buttons[CityToolIds.Group.BULLDOZER]
	button.grab_focus()


func activate_gamepad_group(focus: Control) -> bool:
	var group := toolbar_buttons.find(focus)
	if group < 0 or toolbar_buttons[group].disabled:
		return false
	_activate_group(group)
	_open_group_menu(group)
	return true


func set_landmarks(enabled: bool) -> void:
	_landmarks_enabled = enabled
	landmarks_button.visible = enabled and not landscape_editor
	%SpecialTools.columns = 3 if enabled and not landscape_editor else 2


func _landmark_icon() -> void:
	var p := landmarks_button.size * 0.5
	var ink := Color("#bc83ef")
	for r: Rect2 in [Rect2(-11, 0, 6, 9), Rect2(-4, -8, 8, 17), Rect2(5, -4, 6, 13)]:
		landmarks_button.draw_rect(Rect2(p + r.position, r.size), ink)
	landmarks_button.draw_line(p - Vector2(0, 7), p - Vector2(0, 13), ink, 2)
	landmarks_button.draw_line(p + Vector2(-13, 11), p + Vector2(13, 11), ink, 2)
	for y in range(-5, 8, 4):
		landmarks_button.draw_rect(Rect2(p + Vector2(-2, y), Vector2(4, 2)), Color("#473261"))


func set_landscape_editor(enabled: bool) -> void:
	_cancel_hold()
	landscape_editor = enabled
	set_landmarks(_landmarks_enabled)
	start_city_button.visible = enabled
	regenerate_button.visible = enabled
	%SeaLevelReference.visible = enabled
	landscape_tools.visible = enabled
	hold_menu.hide()
	child_palette.free_landscape = enabled

	for index in toolbar_buttons.size():
		toolbar_buttons[index].visible = not enabled

	view_mode_buttons[CityViewMode.Mode.UNDERGROUND].disabled = enabled
	view_mode_buttons[CityViewMode.Mode.UNDERGROUND].visible = not enabled
	view_mode_buttons[CityViewMode.Mode.HEIGHT].visible = enabled
	data_view_input.visible = not enabled
	for key in view_visibility_checks:
		view_visibility_checks[key].visible = key in ["water", "trees"] if enabled else key not in ["water_mains", "pipes", "subways", "tunnels"]


func _watch_buttons(node: Node) -> void:
	if node is BaseButton and not node.pressed.is_connected(button_clicked.emit):
		node.pressed.connect(button_clicked.emit)
		node.gui_input.connect(_on_button_gui_input.bind(node))

	if not node.child_entered_tree.is_connected(_watch_buttons):
		node.child_entered_tree.connect(_watch_buttons)

	for child in node.get_children():
		_watch_buttons(child)


# A click with the help key asks for the help of the button and does not
# press it. The gui_input signal comes before the button reads the click
func _on_button_gui_input(event: InputEvent, button: BaseButton) -> void:
	if event is InputEventKey and event.pressed:
		_cancel_hold()
		_held_menu_group = -1
	var group := toolbar_buttons.find(button)
	var has_children := group >= 0 and not button.disabled and (group < CityToolIds.Group.SIGNS or group == CityToolIds.Group.QUERY)
	if has_children and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_DOWN:
		button.accept_event()
		button.pressed.emit()
		_open_group_menu(group)
		return
	var mouse := event as InputEventMouseButton

	if mouse == null or mouse.button_index != MOUSE_BUTTON_LEFT or not mouse.pressed:
		return

	if not control_bindings.modifier_held("button_help_modifier", event):
		if has_children and mouse.double_click:
			_cancel_hold()
			_held_menu_group = -1
			button.accept_event()
			button.pressed.emit()
			_open_group_menu(group)
		elif has_children:
			_start_hold(group)
		return

	var topic := help_topic(button)

	if topic.is_empty():
		return

	button.accept_event()
	help_requested.emit(topic)


# the help topic of a toolbar button, or "" for a button without help
func help_topic(button: Control) -> String:
	var group := toolbar_buttons.find(button)

	if group >= 0:
		return ButtonHelp.group_topic(group)

	for key: Vector2i in landscape_buttons:
		if landscape_buttons[key] == button:
			return ButtonHelp.tool_topic(key.x, key.y, true)

	if child_palette.is_ancestor_of(button):
		return ButtonHelp.group_topic(child_palette.shown_group)

	if hold_menu.is_ancestor_of(button):
		return ButtonHelp.group_topic(hold_menu.palette.shown_group)

	return _help_topics.get(button, "")


func replace_artwork(value: Image) -> void:
	toolbar_art = value

	for index in toolbar_buttons.size():
		toolbar_buttons[index].theme_type_variation = "ToolbarCategoryButton"
		_refresh_group_icon(index)

	_refresh_artwork_buttons(self)


func _refresh_artwork_buttons(node: Node) -> void:
	if node is Button and node.has_meta("toolbar_region"):
		node.theme_type_variation = "ToolbarCategoryButton" if node.get_parent() == %ZoomButtons else "ToolbarArtworkButton"
		if node.get_parent() == %ZoomButtons:
			node.expand_icon = true
			node.add_theme_constant_override("icon_max_width", 28)
			node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		node.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if toolbar_art != null else CanvasItem.TEXTURE_FILTER_LINEAR
		var region: Rect2i = node.get_meta("toolbar_region")
		node.icon = _toolbar_icon(region) if toolbar_art != null else null
		if node.icon == null:
			node.icon = ToolbarIcons.NAVIGATION.get(region.position.x)
		node.text = node.tooltip_text.left(1) if node.icon == null else ""

	for child in node.get_children():
		_refresh_artwork_buttons(child)


func _build_landscape_tools() -> void:
	if not landscape_buttons.is_empty():
		return
	var selection := ButtonGroup.new()
	for index in LANDSCAPE_TOOL_ORDER.size():
		var key: Vector2i = LANDSCAPE_TOOL_ORDER[index]
		var group: int = key.x
		var tool: int = key.y
		var button := Button.new()
		button.toggle_mode = true
		button.button_group = selection
		button.custom_minimum_size = Vector2(46, 30)
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		button.tooltip_text = str(Tools.GROUPS[group].tools[tool].name)
		if group in [CityToolIds.Group.BULLDOZER, CityToolIds.Group.LANDSCAPE]:
			var icon := AtlasTexture.new()
			icon.atlas = LANDSCAPE_ICONS
			icon.region = Rect2(index * LANDSCAPE_ICON_SIZE, 0, LANDSCAPE_ICON_SIZE, LANDSCAPE_ICON_SIZE)
			icon.filter_clip = true
			button.icon = icon
		elif _icon_provider.is_valid():
			button.icon = _icon_provider.call(group, tool)
		button.text = button.tooltip_text if button.icon == null else ""
		button.theme_type_variation = "ToolbarArtworkButton"
		button.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		button.pressed.connect(func() -> void:
			group_requested.emit(group)
			subtool_requested.emit(tool))
		landscape_tools.add_child(button)
		landscape_buttons[key] = button
