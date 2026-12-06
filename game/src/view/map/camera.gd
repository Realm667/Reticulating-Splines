class_name CityMapCamera
extends CityMapConstants

var map: CityMapControl
var defer_cold_jump: Callable
var navigation_revision := 0
var _next_wheel_zoom_msec := 0
var _last_wheel_zoom_msec := 0
const ZOOM_TRANSITION_SECONDS := 0.16
var _zoom_elapsed := -1.0
var _zoom_from := 1.0
var _zoom_to := 1.0
var _zoom_display := 1.0
var _zoom_anchor := Vector2.ZERO
var _zoom_source_fraction := Vector2.ZERO


func _init(control: CityMapControl) -> void:
	map = control


func zoom_percent() -> int:
	return roundi(map.zoom_factor * 100.0)


func zoom_in(local_point := Vector2.INF) -> bool:
	return _change_zoom(1, local_point)


func zoom_out(local_point := Vector2.INF) -> bool:
	return _change_zoom(-1, local_point)


func reset_zoom() -> bool:
	return _change_zoom(zoom_levels().find(ZOOM_LEVELS[DEFAULT_ZOOM_INDEX]) - _zoom_index(), Vector2.INF)


# the zoom levels of this city and view. a map that is larger than the view at
# the first level gets smaller levels, so the furthest level shows the whole map
func zoom_levels() -> Array[float]:
	var levels: Array[float] = []
	levels.assign(ZOOM_LEVELS)

	if map.city_source == null or map.map_pixel_ratio <= 0.0:
		return levels

	var source_size := _camera_source_bounds().size
	var view_size := _camera_rect().size

	for _level in MAXIMUM_FIT_ZOOM_LEVELS:
		var shown := source_size * levels[0] * map.map_pixel_ratio

		if shown.x <= view_size.x and shown.y <= view_size.y:
			break

		levels.push_front(levels[0] / 2.0)

	return levels


func wheel_zoom(
	direction: int, local_point := Vector2.INF, current_time_msec := -1
) -> bool:
	if direction == 0:
		return false

	if current_time_msec < 0:
		current_time_msec = Time.get_ticks_msec()

	# one wheel gesture can send events for longer than the interval, for
	# example with smooth or momentum scrolling. each ignored event extends the
	# interval, up to a limit after the last zoom, so a continuous scroll still
	# steps through levels
	if current_time_msec < _next_wheel_zoom_msec:
		_next_wheel_zoom_msec = mini(
			current_time_msec + WHEEL_ZOOM_DEBOUNCE_MSEC,
			_last_wheel_zoom_msec + WHEEL_ZOOM_MAX_DEBOUNCE_MSEC
		)

		return false

	var changed := _change_zoom(1 if direction > 0 else -1, local_point)

	if changed:
		_last_wheel_zoom_msec = current_time_msec
		_next_wheel_zoom_msec = current_time_msec + WHEEL_ZOOM_DEBOUNCE_MSEC

	return changed


func can_zoom_in() -> bool:
	return _zoom_index() < zoom_levels().size() - 1


func can_zoom_out() -> bool:
	return _zoom_index() > 0


func pan_screen(displacement: Vector2) -> void:
	if displacement.is_zero_approx():
		return

	var previous_center := map.source_center
	navigation_revision += 1
	map.source_center += displacement / _view_scale()
	_clamp_source_center()
	if _defer_jump(previous_center):
		return
	if _zoom_elapsed >= 0.0 and map.city_source != null:
		_zoom_source_fraction += (map.source_center - previous_center) / Vector2(map.city_source.size)
	map.selection._hide_placement_error()
	var pointer := map.get_local_mouse_position()
	map.hover_tile = _tile_at(pointer) if Rect2(Vector2.ZERO, map.size).has_point(pointer) else Vector2i(-1, -1)
	map.layers.pan_layers()
	map.queue_redraw()
	map.viewport_changed.emit()


func is_panning() -> bool:
	return map.interaction.panning or map.navigation.is_panning()


func center_on_tile(point: Vector2i) -> bool:
	return center_on_tiles(point, point)


# centers the view midway between two tiles, such as a building's opposite corners


func center_on_tiles(first: Vector2i, last: Vector2i) -> bool:
	if map.city == null or map.city.index_of(first.x, first.y) < 0 or map.city.index_of(last.x, last.y) < 0:
		return false
	cancel_zoom_animation()

	var center := Vector2.ZERO

	for point in [first, last]:
		var polygon := Renderer.tile_polygon(map.city, point.x, point.y)

		if polygon.size() != 4:
			return false

		center += (polygon[0] + polygon[1] + polygon[2] + polygon[3]) * 0.125

	var previous_center := map.source_center
	navigation_revision += 1
	map.source_center = center
	_clamp_source_center()
	if _defer_jump(previous_center):
		return true
	map.layers._sync_base_layer()
	map.queue_redraw()
	map.viewport_changed.emit()

	return true


func _defer_jump(previous_center: Vector2) -> bool:
	if not defer_cold_jump.is_valid() or _zoom_elapsed >= 0.0:
		return false
	var distance := (map.source_center - previous_center).abs() * _view_scale()
	var half_view := _camera_rect().size * 0.5
	if distance.x <= half_view.x and distance.y <= half_view.y:
		return false
	if not defer_cold_jump.call(map.source_center, visible_source_rect(), navigation_revision):
		return false
	map.source_center = previous_center
	return true


func center_tile() -> Vector2i:
	if map.city == null:
		return Vector2i(-1, -1)

	return Renderer.screen_to_tile(map.city, map.source_center + Vector2(0, -0.5))


func visible_source_rect() -> Rect2:
	var scale := _view_scale()

	return Rect2(-_draw_offset(scale) / scale, map.size / scale)


func visible_tile_outline() -> PackedVector2Array:
	var map_edge: int = map.city.map_size if map.city != null else 128
	var result := PackedVector2Array()

	if map.city == null or map.city_source == null:
		return result

	var half_visible := _camera_rect().size / (_view_scale() * 2.0)
	var source_points := PackedVector2Array([
		map.source_center + Vector2(-half_visible.x, -half_visible.y),
		map.source_center + Vector2(half_visible.x, -half_visible.y),
		map.source_center + Vector2(half_visible.x, half_visible.y),
		map.source_center + Vector2(-half_visible.x, half_visible.y),
	])
	var origin_x := Renderer.SIDE_MARGIN + map_edge * Renderer.HALF_WIDTH

	for point in source_points:
		var difference := (
			(point.x - origin_x - Renderer.HALF_WIDTH) / float(Renderer.HALF_WIDTH)
		)
		var sum := (
			(point.y - Renderer.TOP_MARGIN - Renderer.HALF_HEIGHT)
			/ float(Renderer.HALF_HEIGHT)
		)
		result.append(Vector2((sum + difference) * 0.5, (sum - difference) * 0.5))

	return result


func scroll_state() -> ScrollState:
	if map.city_source == null:
		return null

	var bounds := _camera_source_bounds()
	var content := bounds.size
	var visible := _camera_rect().size / _view_scale()
	var page := Vector2(
		minf(content.x, visible.x),
		minf(content.y, visible.y),
	)
	var value := map.source_center - bounds.position - page * 0.5

	for axis in 2:
		if page[axis] >= content[axis]:
			value[axis] = 0.0
		else:
			value[axis] = clampf(value[axis], 0.0, content[axis] - page[axis])

	var result := ScrollState.new()
	result.content = content
	result.page = page
	result.value = value

	return result


func set_scroll_value(axis: int, value: float) -> bool:
	if axis < 0 or axis > 1:
		return false

	var state := scroll_state()

	if state == null:
		return false

	var offset: Vector2 = state.value
	offset[axis] = value
	var page: Vector2 = state.page
	var previous_center := map.source_center
	navigation_revision += 1
	map.source_center = _camera_source_bounds().position + offset + page * 0.5
	_clamp_source_center()
	if _defer_jump(previous_center):
		return true
	if _zoom_elapsed >= 0.0:
		_zoom_source_fraction += (map.source_center - previous_center) / Vector2(map.city_source.size)
	map.layers._sync_base_layer()
	map.queue_redraw()
	map.viewport_changed.emit()

	return true


func _tile_at(local_point: Vector2) -> Vector2i:
	var scale := _view_scale()
	var source_point := (local_point - _draw_offset(scale)) / scale

	return Renderer.screen_to_tile(map.city, source_point, map.data_view_mode == CityViewMode.Mode.HEIGHT)


func _change_zoom(direction: int, local_point: Vector2) -> bool:
	var levels := zoom_levels()
	var old_index := _zoom_index(levels)
	var new_index := clampi(old_index + direction, 0, levels.size() - 1)

	if new_index == old_index:
		return false
	navigation_revision += 1

	var anchor := local_point

	if not anchor.is_finite():
		anchor = _camera_rect().get_center()

	var old_scale := _view_scale()
	var source_point := map.source_center

	if old_scale > 0.0:
		source_point = (anchor - _draw_offset(old_scale)) / old_scale

	var visible_zoom := _zoom_display if _zoom_elapsed >= 0.0 else map.zoom_factor
	var source_fraction := source_point / Vector2(map.city_source.size) if map.city_source != null else Vector2.ZERO
	map.zoom_factor = levels[new_index]
	_zoom_from = visible_zoom
	_zoom_to = map.zoom_factor
	_zoom_display = visible_zoom
	_zoom_anchor = anchor
	_zoom_source_fraction = source_fraction
	_zoom_elapsed = 0.0
	map.signs._invalidate_sign_entries()
	var new_scale := _view_scale()
	map.source_center = source_point + (_camera_rect().get_center() - anchor) / new_scale
	_clamp_source_center()
	map.layers._sync_base_layer()
	map.zoom_changed.emit(zoom_percent())

	if not map.data_view_mode == CityViewMode.Mode.NONE and map.hover_tile.x >= 0:
		map.hover_tile = _tile_at(map.get_local_mouse_position())

	map.queue_redraw()
	map.viewport_changed.emit()

	return true


func _zoom_index(levels := zoom_levels()) -> int:
	var closest := 0
	var distance := absf(map.zoom_factor - levels[0])

	for index in range(1, levels.size()):
		var candidate := absf(map.zoom_factor - levels[index])

		if candidate < distance:
			closest = index
			distance = candidate

	return closest


func _view_scale() -> float:
	return (_zoom_display if _zoom_elapsed >= 0.0 else map.zoom_factor) * map.map_pixel_ratio


func cancel_zoom_animation() -> void:
	_zoom_elapsed = -1.0
	map.zoom_blur.stop()


func zoom_blur_amount() -> float:
	if _zoom_elapsed <= 0.0:
		return 0.0
	var fraction := clampf(_zoom_elapsed / ZOOM_TRANSITION_SECONDS, 0.0, 1.0)
	var distance := minf(absf(log(_zoom_to / _zoom_from)) / log(2.0), 1.0)
	return 0.024 * distance * 4.0 * fraction * (1.0 - fraction)


func zoom_anchor() -> Vector2:
	return _zoom_anchor


func advance_zoom(delta: float) -> void:
	if _zoom_elapsed < 0.0:
		return
	if map.city_source == null or not is_equal_approx(map.zoom_factor, _zoom_to):
		cancel_zoom_animation()
		return
	_zoom_elapsed = minf(ZOOM_TRANSITION_SECONDS, _zoom_elapsed + maxf(0.0, delta))
	var fraction := _zoom_elapsed / ZOOM_TRANSITION_SECONDS
	var eased := 1.0 - pow(1.0 - fraction, 3.0)
	_zoom_display = exp(lerpf(log(_zoom_from), log(_zoom_to), eased))
	map.source_center = _zoom_source_fraction * Vector2(map.city_source.size) + (_camera_rect().get_center() - _zoom_anchor) / _view_scale()
	_clamp_source_center()
	if _zoom_elapsed >= ZOOM_TRANSITION_SECONDS:
		cancel_zoom_animation()
	map.layers._sync_base_layer()
	map.queue_redraw()
	map.viewport_changed.emit()


func _camera_rect() -> Rect2:
	return map.camera_view_rect if map.camera_view_rect.has_area() else Rect2(Vector2.ZERO, map.size)


func _draw_offset(scale: float) -> Vector2:
	var offset := _camera_rect().get_center() - map.source_center * scale

	if map.screen_pixel_scale <= 0.0:
		return offset.round() + map.presentation.shake_offset

	# put source pixel edges on screen pixel edges
	return ScreenPixels.snap(map, offset, map.screen_pixel_scale) + map.presentation.shake_offset


func _camera_source_bounds() -> Rect2:
	# match the existing top margin without enlarging render textures or atlases
	var side_padding := float(Renderer.TOP_MARGIN - Renderer.SIDE_MARGIN)
	var result := Rect2(
		Vector2(-side_padding, 0),
		Vector2(map.city_source.size) + Vector2(side_padding * 2.0, 0)
	)
	return result.merge(map.region_backdrop.source_bounds()) if not map.region_backdrop.textures.is_empty() else result


func _clamp_source_center() -> void:
	if map.city_source == null:
		return

	var bounds := _camera_source_bounds()
	var half_visible := _camera_rect().size / (_view_scale() * 2.0)

	for axis in 2:
		if half_visible[axis] >= bounds.size[axis] * 0.5:
			map.source_center[axis] = bounds.get_center()[axis]
		else:
			map.source_center[axis] = clampf(
				map.source_center[axis], bounds.position[axis] + half_visible[axis],
				bounds.end[axis] - half_visible[axis]
			)


# screen_pixels is the screen pixels for each interface pixel, and map_pixels
# is the whole screen pixels for each source pixel at 100% zoom
func set_pixel_scales(screen_pixels: float, map_pixels: int) -> void:
	var ratio := float(maxi(1, map_pixels)) / screen_pixels if screen_pixels > 0.0 else 1.0

	if is_equal_approx(map.screen_pixel_scale, maxf(0.0, screen_pixels)) and is_equal_approx(map.map_pixel_ratio, ratio):
		return

	map.screen_pixel_scale = maxf(0.0, screen_pixels)
	map.map_pixel_ratio = ratio
	map.signs._invalidate_sign_entries()
	_on_resized()


func _on_resized() -> void:
	navigation_revision += 1
	_clamp_source_center()
	map.layers._sync_base_layer()
	map.queue_redraw()
	map.viewport_changed.emit()


class ScrollState extends RefCounted:
	var content := Vector2.ZERO
	var page := Vector2.ZERO
	var value := Vector2.ZERO
