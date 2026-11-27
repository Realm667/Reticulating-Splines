extends RefCounted
## Screen-space map label for a player sign or a city connection.

const FONT_SIZE := 14
const PADDING := Vector2(10, 5)

var is_connection := false
var paragraph := TextParagraph.new()
var panel_style: StyleBoxFlat
var _layout_key: Array = []
var _style_key := ""
var _size := Vector2.ZERO
var _accent := Color.WHITE
var _stripe := Color.WHITE
var _surface := Color.WHITE
var _border := Color.WHITE
var _ink := Color.WHITE


static func display_factor(zoom: float) -> float:
	if zoom <= 0.5:
		return clampf(zoom + 0.25, 0.5, 0.75)
	return minf(1.0, 0.5 + zoom * 0.5)


func draw(canvas: CanvasItem, label: String, anchor: Vector2, viewport: Rect2, zoom: float) -> void:
	var opacity := smoothstep(0.1, 0.25, zoom)
	if opacity <= 0.0:
		return
	var factor := display_factor(zoom)
	# Lay out once at reference size, then scale the entire label and leader together.
	anchor /= factor
	var area := Rect2(viewport.position / factor, viewport.size / factor).grow(-4.0)
	var theme := AppUiTheme.current()
	var font := theme.get_font("font", "Label") if theme.has_font("font", "Label") else theme.default_font
	var width := maxi(1, floori(minf(234.0, area.size.x)))
	var layout_key := [label, font, width]
	if _layout_key != layout_key:
		_layout_key = layout_key
		paragraph.clear()
		paragraph.width = maxf(1.0, width - 2 * PADDING.x)
		paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
		paragraph.add_string(label, font, FONT_SIZE, TranslationServer.get_locale())
		var longest := 0.0
		for line in paragraph.get_line_count():
			longest = maxf(longest, paragraph.get_line_width(line))
		_size = (Vector2(longest, paragraph.get_size().y) + 2 * PADDING).ceil()
	if panel_style == null or _style_key != AppUiTheme.selected:
		_style_key = AppUiTheme.selected
		_surface = theme.get_color("canvas", "AppPalette")
		_border = theme.get_color("border", "AppPalette")
		panel_style = AppUiThemeDefinitions.create_box(_surface, _border, 1)
		panel_style.set_corner_radius_all(3)
		_accent = theme.get_color("chart_accent", "AppPalette")
		_stripe = theme.get_color("warning", "AppPalette") if is_connection else _accent
		_ink = theme.get_color("ink", "AppPalette")

	var gap := 24.0
	var side := 1 if anchor.x + gap + _size.x <= area.end.x else -1
	var pos := Vector2(anchor.x + gap if side == 1 else anchor.x - gap - _size.x, anchor.y - gap - _size.y * 0.6)
	var vertical := pos.x < area.position.x
	if vertical:
		pos.x = anchor.x - _size.x * 0.4
		pos.y = anchor.y - gap - _size.y if anchor.y - gap - _size.y >= area.position.y else anchor.y + gap
	pos = pos.clamp(area.position, (area.end - _size).max(area.position)).round()
	var panel := Rect2(pos, _size)
	var points := PackedVector2Array([anchor])
	if vertical:
		points.append(Vector2(clampf(anchor.x, pos.x + 1, panel.end.x - 1), panel.end.y if pos.y < anchor.y else pos.y))
	else:
		var edge := Vector2(pos.x if side == 1 else panel.end.x, roundf(pos.y + _size.y * 0.6))
		points.append(edge - Vector2(side * 7, 0))
		points.append(edge)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * factor)
	panel_style.bg_color = Color(_surface, opacity)
	panel_style.border_color = Color(_border, opacity)
	canvas.draw_polyline(points, panel_style.bg_color, 3.0, true)
	canvas.draw_polyline(points, Color(_accent, opacity), 1.25, true)
	canvas.draw_style_box(panel_style, panel)
	canvas.draw_rect(Rect2(pos + Vector2(1, 2), Vector2(2, _size.y - 4)), Color(_stripe, opacity))
	# Rasterize small lettering at its displayed resolution. Reuse a few font atlas sizes during zoom.
	var sampling := snappedf(factor, 0.125) * canvas.get_viewport().get_oversampling() if factor < 1.0 else 0.0
	paragraph.draw(canvas.get_canvas_item(), pos + PADDING, Color(_ink, opacity), Color.WHITE, sampling)
	canvas.draw_set_transform_matrix(Transform2D.IDENTITY)
