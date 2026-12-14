extends ColorRect
## Only the map is covered. Menus and progress dialogs stay above this layer.

const FOG := preload("res://src/ui/shell/city_transition_fog.gdshader")
const PREVIEW := preload("res://src/ui/shell/city_transition_preview.gdshader")
const FOCUS := preload("res://src/ui/shell/city_transition_focus.gdshader")
const CLOUDS := preload("res://assets/clouds/cumulus_atlas.png")
const REVEAL_SECONDS := 1.25
const STALL_SECONDS := 30.0

var _style := ""
var _age := 0.0
var _reveal := 0.0
var _waiting := 0.0
var _last_count := -1
var _document_id := 0
var _effect: ShaderMaterial
var _blur: ColorRect
var _copy: BackBufferCopy
var _field: Control
var _light := Color.WHITE


func begin(app: CityApplication) -> void:
	finish()
	_style = app.preferences.city_transition
	if _style == "off" or DisplayServer.get_name() == "headless":
		return
	var city := app.document_state.city
	_document_id = city.document.get_instance_id()
	_age = 0.0
	_reveal = 0.0
	_waiting = 0.0
	_last_count = -1
	_effect = ShaderMaterial.new()
	if _style in ["focus", "grid"]:
		var preview := CityMinimap.create_image(city, app.asset_state.palette, "structures", true)
		preview.generate_mipmaps()
		_effect.shader = PREVIEW
		_effect.set_shader_parameter("overview", ImageTexture.create_from_image(preview))
		_effect.set_shader_parameter("grid", _style == "grid")
		_align(app.map_view, city)
	else:
		_effect.shader = FOG
		_effect.set_shader_parameter("clouds", _style == "clouds")
		_effect.set_shader_parameter("noise_map", _noise_texture())
		_sync_light(app.map_view)
	material = _effect
	if _style == "clouds":
		_field = Control.new()
		_field.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_field)
		_field.draw.connect(_draw_clouds.bind(_field))
	show()
	queue_redraw()


func finish() -> void:
	hide()
	material = null
	_effect = null
	if _field != null:
		_field.free()
		_field = null
	if _blur != null:
		_blur.free()
		_copy.free()
		_blur = null
		_copy = null


func advance(app: CityApplication, delta: float) -> void:
	var city := app.document_state.city
	var cache := app.render_caches.region_cache
	if city == null or city.document.get_instance_id() != _document_id or app.main_menu.visible \
			or app.view_state.overlay_mode != CityViewMode.Mode.CITY or app.preferences.city_transition == "off" \
			or (cache != null and not cache.last_error.is_empty()):
		finish()
		return

	_age += delta
	var covered := app.map_view.city_source != null
	if cache != null:
		# Warming the next zoom can replan the same visible keys without
		# republishing. A viewport serial change alone does not mean a gap.
		covered = covered and cache.covered() and (_reveal > 0.0 or app.map_view.city_source == cache._published_source)
	elif not app.tool_state.landscape_editor:
		covered = covered and app.visual_preparation.ready
	if covered:
		_reveal += minf(delta, 0.08) / REVEAL_SECONDS
		if _reveal >= 1.0:
			finish()
			return
		if _style == "focus" and _blur == null:
			_start_focus()
	else:
		# Never expose a second cold view if the camera changes during the reveal.
		_reveal = 0.0
		var count := cache.entries.size() if cache != null else 0
		_waiting = _waiting + delta if count == _last_count else 0.0
		_last_count = count
		if _waiting > STALL_SECONDS:
			finish()
			return

	_effect.set_shader_parameter("elapsed", _age)
	_effect.set_shader_parameter("reveal", _reveal)
	if _style in ["focus", "grid"]:
		_align(app.map_view, city)
		if _blur != null:
			(_blur.material as ShaderMaterial).set_shader_parameter("reveal", _reveal)
	else:
		_sync_light(app.map_view)
		if _field != null:
			_field.queue_redraw()


func _sync_light(map: CityMapControl) -> void:
	var parameters := map.layers.environment_parameters
	var night := clampf(float(parameters.get("environment_ambient_night", 0.0)), 0.0, 1.0)
	var season: Vector4 = parameters.get("environment_seasons", Vector4(0, 1, 0, 0))
	_light = Color.WHITE.lerp(Color("ffdfbd"), season.z * 0.5).lerp(Color("d4e7ff"), season.w * 0.5)
	_light = _light.lerp(Color("43577b"), night)
	_effect.set_shader_parameter("light_tint", _light)


func _align(map: CityMapControl, city: CityState) -> void:
	var scale_factor := map.camera._view_scale()
	var half := Vector2(IsometricConstants.HALF_WIDTH, IsometricConstants.HALF_HEIGHT) * city.map_size
	var center := Vector2(IsometricConstants.SIDE_MARGIN, IsometricConstants.TOP_MARGIN) + half
	_effect.set_shader_parameter("map_center", map.camera._draw_offset(scale_factor) + center * scale_factor)
	_effect.set_shader_parameter("half_extent", half * scale_factor)
	_effect.set_shader_parameter("canvas_size", size)


func _start_focus() -> void:
	# Capture the live city before the preview and before any shell UI. No readback.
	_copy = BackBufferCopy.new()
	_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	add_sibling(_copy)
	get_parent().move_child(_copy, get_index())
	_blur = ColorRect.new()
	_blur.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := ShaderMaterial.new()
	shader.shader = FOCUS
	_blur.material = shader
	add_sibling(_blur)
	get_parent().move_child(_blur, get_index())
	_blur.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _draw_clouds(field: Control) -> void:
	if _style != "clouds":
		return
	var p := smoothstep(0.0, 1.0, _reveal)
	var tint := Color(_light, 1.0 - smoothstep(0.65, 1.0, _reveal))
	var cell := Vector2(CLOUDS.get_size()) * 0.5
	for ring in 3:
		var count := 12 - ring * 2
		for i in count:
			var angle := TAU * (float(i) / count + ring * 0.084) + 0.045 * sin(_age + i * 3)
			var radius: float = [0.56, 0.31, 0.12][ring] + (0.68 + ring * 0.05) * pow(p, 1.0 + ring * 0.11)
			var center := size * (Vector2(0.5, 0.5) + Vector2.from_angle(angle) * Vector2(1.0, 1.2) * radius)
			var side := maxf(size.x, size.y * 1.7) * (0.49 + ring * 0.06 + 0.06 * sin(i * 19 + ring)) * (1.0 + p * 0.17)
			var uv := Vector2(i % 2, (i + ring) % 4 >> 1)
			field.draw_texture_rect_region(CLOUDS, Rect2(center - Vector2(0.5, 0.56) * side, Vector2.ONE * side),
				Rect2(uv * cell, cell), tint)


func _noise_texture() -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = 182
	var data := PackedByteArray()
	data.resize(128 * 128)
	for i in data.size():
		data[i] = rng.randi() & 255
	return ImageTexture.create_from_image(Image.create_from_data(128, 128, false, Image.FORMAT_L8, data))
