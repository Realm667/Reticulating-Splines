extends RefCounted
## Screen-space label attached to one player-authored sign.

var paragraph := TextParagraph.new()
var panel_style: StyleBoxFlat
var _layout_key: Array = []
var _style_key := ""
var _size := Vector2.ZERO
var _padding := Vector2.ZERO
var _accent := Color.WHITE
var _ink := Color.WHITE


static func font_pixels(zoom: float) -> int:
	return clampi(roundi(14.0 * pow(zoom, 0.2)), 12, 19)


func draw(canvas: CanvasItem, label: String, anchor: Vector2, viewport: Rect2, zoom: float) -> void:
	var theme := AppUiTheme.current()
	var font := theme.get_font("font", "Label") if theme.has_font("font", "Label") else theme.default_font
	var pixels := font_pixels(zoom)
	var factor := pixels / 14.0
	var area := viewport.grow(-4.0)
	var width := maxi(1, floori(minf(234.0 * factor, area.size.x)))
	var layout_key := [label, font, pixels, width]
	if _layout_key != layout_key:
		_layout_key = layout_key
		_padding = Vector2(10, 5) * factor
		paragraph.clear()
		paragraph.width = maxf(1.0, width - 2 * _padding.x)
		paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
		paragraph.add_string(label, font, pixels, TranslationServer.get_locale())
		var longest := 0.0
		for line in paragraph.get_line_count():
			longest = maxf(longest, paragraph.get_line_width(line))
		_size = (Vector2(longest, paragraph.get_size().y) + 2 * _padding).ceil()
	if panel_style == null or _style_key != AppUiTheme.selected:
		_style_key = AppUiTheme.selected
		panel_style = AppUiThemeDefinitions.create_box(theme.get_color("canvas", "AppPalette"), theme.get_color("border", "AppPalette"), 1)
		panel_style.set_corner_radius_all(3)
		_accent = theme.get_color("chart_accent", "AppPalette")
		_ink = theme.get_color("ink", "AppPalette")

	var gap := roundf(24.0 * factor)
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
		points.append(edge - Vector2(side * 7 * factor, 0))
		points.append(edge)
	canvas.draw_polyline(points, panel_style.bg_color, 3.0 * factor, true)
	canvas.draw_polyline(points, _accent, 1.25 * factor, true)
	canvas.draw_style_box(panel_style, panel)
	canvas.draw_rect(Rect2(pos + Vector2(1, 2), Vector2(2 * factor, _size.y - 4)), _accent)
	paragraph.draw(canvas.get_canvas_item(), pos + _padding.round(), _ink)
