class_name CityMapComparison
extends Control
## A second, read-only rendering of the city at the main map's camera.

var app: CityApplication
var mode := CityViewMode.Mode.UNDERGROUND
var refresh_pending := true
var _map: CityMapControl
var _selector: OptionButton
var _header: HBoxContainer
var _cache: CityRegionCache
var _document: Sc2File
var _rotation := -1
var _drag_button := MOUSE_BUTTON_NONE


func _ready() -> void:
	clip_contents = true
	_map = CityMapControl.new()
	_map.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_map)
	_map.mouse_filter = MOUSE_FILTER_IGNORE
	_map.set_process_input(false)
	_map.set_process(false)
	_map.set_signs_visible(false)

	var separator := VSeparator.new()
	separator.mouse_filter = MOUSE_FILTER_IGNORE
	separator.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	add_child(separator)
	separator.offset_right = 2.0
	_header = HBoxContainer.new()
	_header.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_header)
	var label := Label.new()
	label.text = "B"
	_header.add_child(label)
	_selector = OptionButton.new()
	_selector.fit_to_longest_item = false
	_selector.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_selector.tooltip_text = "Comparison view (B)"
	_selector.size_flags_horizontal = SIZE_EXPAND_FILL
	_header.add_child(_selector)
	_selector.add_item("Underground View", CityViewMode.Mode.UNDERGROUND)
	for index in CityViewMode.DATA_MODES.size():
		_selector.add_item(CityDataView.TITLES[index], CityViewMode.DATA_MODES[index])
	_selector.select(_selector.get_item_index(mode))
	_selector.item_selected.connect(_select_mode)
	app.map_view.viewport_changed.connect(_sync_camera)
	mouse_exited.connect(_clear_hover)
	visibility_changed.connect(_visibility_changed)


func set_camera_area(area: Rect2) -> void:
	_map.camera_view_rect = area
	_header.position = area.position + Vector2(8, 8)
	_header.size.x = clampf(area.size.x - 16.0, 0.0, 225.0)
	_map.layers.data_key_position = _header.position + Vector2(0, _header.get_combined_minimum_size().y + 6)
	_sync_camera()


func _select_mode(index: int) -> void:
	mode = _selector.get_item_id(index) as CityViewMode.Mode
	if mode != CityViewMode.Mode.UNDERGROUND:
		_release_cache()
	refresh_pending = true


func _process(_delta: float) -> void:
	if not is_visible_in_tree() or app.map_view.city_source == null or (app.main_menu != null and app.main_menu.visible):
		return
	var city := app.document_state.city
	if city == null or app.asset_state.palette_index_encoding == null:
		_map.hide()
		return
	var detail := app.map_view.city
	# Wait for the primary renderer to publish the new orientation. It can
	# temporarily keep the old snapshot to cover an asynchronous rotation.
	if detail == null or detail.compass_rotation() != city.compass_rotation():
		return
	if _document != city.document or _rotation != city.compass_rotation():
		_document = city.document
		_rotation = city.compass_rotation()
		_release_cache()
		_map.hide()
		refresh_pending = true
	if refresh_pending:
		refresh_pending = false
		_refresh(city)
	if _cache != null:
		_cache.update_viewport(_map.visible_source_rect())
		if _cache.tick():
			_publish_underground()


func _refresh(city: CityState) -> void:
	_map.discard_data_geometry_for_other_city(city)
	if CityViewMode.is_data(mode):
		_map.set_data_view(city, mode)
		_sync_camera()
		_map.show()
		return
	_map.clear_data_view()
	var view_size := app.static_render.city_view_size()
	var sprites := app.static_render.sprite_archive_for_view(view_size)
	if sprites == null:
		_map.hide()
		refresh_pending = true
		return
	var gpu := CityRegionCache.gpu_supported(app.preferences.city_renderer)
	if _cache == null or _cache.gpu_enabled != gpu:
		_release_cache()
		_cache = CityRegionCache.new()
		_cache.gpu_enabled = gpu
	var state := app.view_state
	var signature := app.static_render.static_signature_for_mode(mode, view_size)
	signature.append(sprites.visual_revision)
	_cache.fit_zoom = app.map_view.zoom_factor < CityMapConstants.ZOOM_LEVELS[0] * 0.75
	_cache.artwork_palette = app.asset_state.palette if not sprites.high_resolution.is_empty() else null
	_cache.configure(city, app.asset_state.palette_index_encoding, sprites, signature, view_size,
		mode, state.surface_visibility, state.show_underground_pipes, state.show_underground_subways,
		Rect2i(), state.show_underground_water_mains, [], false, state.show_underground_tunnels)
	_map.layers.set_palette_tables(app.palette_clock.map_palette_texture)
	if _map.animated_palette_texture != app.map_view.animated_palette_texture:
		_map.set_animated_palette(app.map_view.animated_palette_texture)
	if _map.dark_underground_palette_texture != app.map_view.dark_underground_palette_texture:
		_map.set_dark_underground_palette(app.map_view.dark_underground_palette_texture)
	_map.dark_underground = app.preferences.dark_underground
	_sync_camera()
	# Give the cache a correctly sized camera before its first publication.
	if _map.city_source == null:
		_map.set_city_view(city, _cache.texture(), null, true, true)
		_sync_camera()


func _publish_underground() -> void:
	if not _cache.last_error.is_empty():
		_map.hide()
		_release_cache()
		app.interface.show_error(tr("Could not display the comparison view."))
		return
	_map.set_city_view(_cache.display_city, _cache.texture(), null, true, true)
	_sync_camera()
	_map.show()


func _sync_camera() -> void:
	if _map == null or not visible:
		return
	var primary := app.map_view
	if not is_equal_approx(_map.zoom_factor, primary.zoom_factor):
		_map.zoom_factor = primary.zoom_factor
		refresh_pending = true
	_map.source_center = primary.source_center
	_map.map_pixel_ratio = primary.camera._view_scale() / primary.zoom_factor
	_map.screen_pixel_scale = primary.screen_pixel_scale
	_map.layers.pan_layers()
	_map.queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if app.map_view.city_source == null:
		return
	var camera := app.map_view.camera
	if event is InputEventMouseButton:
		if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var point: Vector2 = event.position + camera._camera_rect().get_center() - _map.camera_view_rect.get_center()
			camera.wheel_zoom(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1, point)
			accept_event()
		elif event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
			_drag_button = event.button_index if event.pressed else MOUSE_BUTTON_NONE
			accept_event()
	elif event is InputEventMouseMotion:
		var drag_mask := MOUSE_BUTTON_MASK_LEFT if _drag_button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_MIDDLE
		if _drag_button != MOUSE_BUTTON_NONE and (event.button_mask & drag_mask) != 0:
			camera.pan_screen(-event.relative)
		_map.interaction.shift_pressed = event.shift_pressed
		_map.hover_tile = _map.camera._tile_at(event.position) if _map.city != null else Vector2i(-1, -1)
		_map.queue_redraw()
		accept_event()


func _clear_hover() -> void:
	_map.hover_tile = Vector2i(-1, -1)
	_map.queue_redraw()


func _visibility_changed() -> void:
	if not is_visible_in_tree():
		_drag_button = MOUSE_BUTTON_NONE


func _exit_tree() -> void:
	_release_cache()


func _release_cache() -> void:
	if _cache != null:
		_cache.close()
		_cache = null
