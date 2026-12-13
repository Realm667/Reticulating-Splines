class_name CityMapLegend
extends Panel
## Keep the frosted background separate from the legend text and symbols.

const GlassShader = preload("res://src/ui/shared/frosted_panel.gdshader")

var map: CityMapControl
var _content: Control


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The map can live in a SubViewport without the main window's theme.
	theme = AppUiTheme.current()
	theme_type_variation = &"MapLegend"
	var glass := ShaderMaterial.new()
	glass.shader = GlassShader
	material = glass
	var background_copy := BackBufferCopy.new()
	background_copy.show_behind_parent = true
	add_child(background_copy)
	AppUiTheme.bind_frosted_panel(self, background_copy)
	_content = Control.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.draw.connect(_draw_content)
	add_child(_content)
	theme_changed.connect(_refresh_text_style)
	_refresh_text_style()
	hide()


func refresh() -> void:
	var has_trip := map.trip_reach != null and map.trip_reach.analysis != null
	visible = map.city_source != null and (map.data_view_mesh != null or has_trip)
	if not visible:
		return
	var area := map.trip_reach.key_rect(map) if has_trip else Rect2(
		map.layers.data_key_origin(), Vector2(320, 174 if map.data_view_mode == CityViewMode.Mode.HEIGHT else 96))
	position = area.position
	size = area.size
	var available := map.camera._camera_rect().end - area.position - Vector2(8, 8)
	scale = Vector2.ONE if has_trip else Vector2.ONE * clampf(minf(available.x / size.x, available.y / size.y), 0.1, 1.0)
	_content.size = size
	_content.queue_redraw()


func _draw_content() -> void:
	if map.trip_reach != null and map.trip_reach.analysis != null:
		map.trip_reach.draw_key(_content)
	elif map.data_view_mesh != null:
		map.layers.draw_data_key(_content)


func _refresh_text_style() -> void:
	_content.texture_filter = TEXTURE_FILTER_NEAREST if AppUiTheme.is_classic() else TEXTURE_FILTER_LINEAR
	_content.queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _content != null:
		_content.queue_redraw()
