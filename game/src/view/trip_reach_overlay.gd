class_name TripReachOverlay
extends RefCounted

const ROUTE_BORDER_COLOR := Color(0.12, 0.20, 0.28, 0.75)
const DIRECTION_COLOR := Color(0.12, 0.20, 0.28, 1.0)
const HEAT_COLORS := [Color("258bff"), Color("20d6b1"), Color("f7dc50"), Color("ef594b")]

var analysis: TransportTripReachResult
var segments := PackedVector2Array()
var colors := PackedColorArray()
var arrows := PackedVector2Array()
var arrow_colors := PackedColorArray()
var markers := PackedVector2Array()
var marker_colors := PackedColorArray()
var destinations := PackedVector2Array()
var tile_costs: Dictionary = {}
var tile_modes: Dictionary = {}
var failed_points := PackedVector2Array()
var origin := Vector2.ZERO
var access := Vector2.ZERO


func rebuild(city: CityState, result: TransportTripReachResult) -> void:
	analysis = result
	segments.clear()
	colors.clear()
	arrows.clear()
	arrow_colors.clear()
	markers.clear()
	marker_colors.clear()
	destinations.clear()
	tile_costs.clear()
	tile_modes.clear()
	failed_points.clear()
	# Keep cached centers within this rebuild. Terrain and mode can change later.
	var centers: Dictionary[Vector3i, Vector2] = {}
	origin = _cached_center(city, result.origin, centers)
	access = _cached_center(city, result.start if result.start.x >= 0 else result.origin, centers)
	var limit := int(result.limit)
	var seen := {}

	for node: TransportTripReachResult.ReachNode in result.reachable:
		var key: Vector2i = node.point
		tile_modes[key] = int(tile_modes.get(key, 0)) | (1 << int(node.mode))
		if not seen.has(key):
			seen[key] = _cached_center(city, key, centers, int(node.mode))
			tile_costs[key] = int(node.cost)
			markers.append(seen[key])
			marker_colors.append(heat_color(float(node.cost) / limit))

	var arrow_links := {}
	for link: TransportTripReachResult.Link in result.links:
		var from_mode := int(link.from_mode)
		var a := _cached_center(city, link.from, centers, from_mode)
		var b := _cached_center(city, link.to, centers, int(link.mode))
		var color := route_color(link, limit)
		segments.append_array(PackedVector2Array([a, b]))
		colors.append(color)

		if (int(link.mode) in [TransportTrip.HIGHWAY_MODE, TransportTrip.BUS_HIGHWAY_MODE]
				and from_mode in [TransportTrip.HIGHWAY_MODE, TransportTrip.BUS_HIGHWAY_MODE]):
			var arrow_key: Vector2i = link.from
			if arrow_links.has(arrow_key) or not seen.get(arrow_key, Vector2.INF).is_equal_approx(a):
				continue
			arrow_links[arrow_key] = true
			var direction := (b - a).normalized()
			var normal := Vector2(-direction.y, direction.x)
			var tip := a + direction * 1.5
			var tail := a - direction * 1.2
			arrows.append_array(PackedVector2Array([tail + normal * 1.6,
				tip, tip, tail - normal * 1.6]))
			arrow_colors.append_array(PackedColorArray([DIRECTION_COLOR, DIRECTION_COLOR]))

	var destination_sites := {}
	for point: Vector2i in result.destinations:
		# neighbor connections end one tile outside the map
		var bounded := point.clamp(Vector2i.ZERO, Vector2i.ONE * (city.map_size - 1))
		var site := TripReachAnalysis._building_site(city, bounded)
		if destination_sites.has(site):
			continue
		destination_sites[site] = true
		var center := Vector2.ZERO
		for x in range(site.position.x, site.end.x):
			for y in range(site.position.y, site.end.y):
				center += _cached_center(city, Vector2i(x, y), centers)
		destinations.append(center / float(site.get_area()))

	for point: Vector2i in result.limit_points:
		failed_points.append(seen.get(point, _cached_center(city, point, centers)))


func draw_on(canvas: Control, scale: float, offset: Vector2, underground := false) -> void:
	if analysis == null:
		return

	canvas.draw_set_transform(offset, 0.0, Vector2.ONE * scale)
	if not segments.is_empty():
		canvas.draw_multiline(segments, ROUTE_BORDER_COLOR, 5.0)
		canvas.draw_multiline_colors(segments, colors, 2.5)
	for i in markers.size():
		canvas.draw_circle(markers[i], 4.75, ROUTE_BORDER_COLOR)
		canvas.draw_circle(markers[i], 3.5, marker_colors[i])
	for i in range(0, arrows.size(), 4):
		# one joined stroke closes the tip instead of leaving two separate caps
		canvas.draw_polyline(PackedVector2Array([arrows[i], arrows[i + 1], arrows[i + 3]]),
			DIRECTION_COLOR, 1.0, false)
	for point in destinations:
		_draw_destination(canvas, point, 1.0)
	canvas.draw_dashed_line(origin, access, Color("263a4d") if underground else Color.WHITE, 1.5, 5.0)
	_draw_origin(canvas, origin, 1.0)
	for point in failed_points:
		_draw_failure(canvas, point, 1.0)
	canvas.draw_set_transform(Vector2.ZERO)


func key_rect(canvas: Control) -> Rect2:
	var available := Rect2(Vector2.ZERO, canvas.size)
	# the workspace can extend the map behind the sidebar and menu
	var workspace := canvas.get_parent()
	while workspace != null and not workspace.has_node("Page/Content/MapSpace"):
		workspace = workspace.get_parent()
	if workspace != null:
		var map_space := workspace.get_node_or_null("Page/Content/MapSpace") as Control
		if map_space != null:
			available = Rect2(map_space.global_position - canvas.global_position, map_space.size)
	var width := minf(500.0, available.size.x - 24.0)
	return Rect2(available.position + Vector2(12, 12), Vector2(width, 134 + analysis.summary.size() * 22))


func draw_key(canvas: Control) -> void:
	var font := canvas.get_theme_font("font", "Label")
	var font_size := canvas.get_theme_font_size("font_size", "Label")
	var heading := canvas.get_theme_font("font", "SectionHeading")
	var heading_size := canvas.get_theme_font_size("font_size", "SectionHeading")
	var ink := canvas.get_theme_color("font_color", "MapLegend")
	var lines: PackedStringArray = analysis.summary
	var width := canvas.size.x
	var content_width := width - 24.0
	canvas.draw_string(heading, Vector2(12, 24), "Trip Query", HORIZONTAL_ALIGNMENT_LEFT, content_width, heading_size, ink)
	for i in 48:
		canvas.draw_rect(Rect2(Vector2(12 + i * content_width / 48.0, 36),
			Vector2(content_width / 48.0 + 1, 12)), heat_color(i / 47.0))
	canvas.draw_string(font, Vector2(12, 67), "Low cost", HORIZONTAL_ALIGNMENT_LEFT,
		content_width / 2.0, font_size, ink)
	var limit_label := "Near trip limit"
	var limit_width := font.get_string_size(limit_label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	canvas.draw_string(font, Vector2(width - 12.0 - limit_width, 67), limit_label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)

	var column_width := content_width / 3.0
	var origin_x := 12.0
	var destinations_x := origin_x + column_width
	var limit_x := destinations_x + column_width
	_draw_origin(canvas, Vector2(origin_x + 8.0, 98), 0.7)
	_draw_destination(canvas, Vector2(destinations_x + 8.0, 90), 0.8)
	_draw_failure(canvas, Vector2(limit_x + 8.0, 90), 0.8)
	for index in 3:
		var caption: String = ["Origin", "Destinations", "Trip limit"][index]
		var caption_width := maxf(1.0, column_width - 24.0)
		canvas.draw_string(font, Vector2(origin_x + index * column_width + 24.0, 94), caption,
			HORIZONTAL_ALIGNMENT_LEFT, caption_width, AppUiTheme.fitting_font_size(font, caption, font_size, caption_width), ink)

	var budget := "Trip Budget: %d" % analysis.limit
	var budget_width := minf(content_width / 2.0, font.get_string_size(budget, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	canvas.draw_string(font, Vector2(12, 120), budget, HORIZONTAL_ALIGNMENT_LEFT, budget_width,
		AppUiTheme.fitting_font_size(font, budget, font_size, budget_width), ink)
	var status := "Destination reachable" if analysis.reached_destination else "Destination not reachable"
	var status_max_width := maxf(1.0, content_width - budget_width - 28.0)
	var status_size := AppUiTheme.fitting_font_size(font, status, font_size, status_max_width)
	var status_width := minf(status_max_width, font.get_string_size(status, HORIZONTAL_ALIGNMENT_LEFT, -1, status_size).x)
	var status_x := width - 12.0 - status_width
	var icon := Vector2(status_x - 14, 115)
	if analysis.reached_destination:
		canvas.draw_polyline(PackedVector2Array([icon + Vector2(-5, 0),
			icon + Vector2(-1, 4), icon + Vector2(6, -5)]), Color("57de91"), 2.5, true)
	else:
		_draw_failure(canvas, icon, 1.0)
	canvas.draw_string(font, Vector2(status_x, 120), status, HORIZONTAL_ALIGNMENT_LEFT, status_max_width, status_size, ink)
	for i in lines.size():
		canvas.draw_string(font, Vector2(12, 144 + i * 22), lines[i], HORIZONTAL_ALIGNMENT_LEFT, content_width,
			AppUiTheme.fitting_font_size(font, lines[i], font_size, content_width), ink)


static func route_color(link: TransportTripReachResult.Link, limit: int) -> Color:
	return heat_color(float(link.cost) / limit)


static func heat_color(fraction: float) -> Color:
	var value := clampf(fraction, 0.0, 1.0) * 3.0
	var index := mini(int(value), 2)
	return HEAT_COLORS[index].lerp(HEAT_COLORS[index + 1], value - index)


static func _cached_center(city: CityState, point: Vector2i, centers: Dictionary[Vector3i, Vector2], mode := -1) -> Vector2:
	var key := Vector3i(point.x, point.y, mode)
	if not centers.has(key):
		centers[key] = _center(city, point, mode)
	return centers[key]


static func _center(city: CityState, point: Vector2i, mode := -1) -> Vector2:
	var center := Vector2.ZERO
	for corner in CityIsometricRenderer.terrain_surface_polygon(city, point.x, point.y):
		center += corner / 4.0
	var tile := city.building_id(point.x, point.y)
	if tile >= BuildingTileIds.HIGHWAY_ONRAMP_1 and tile <= BuildingTileIds.HIGHWAY_ONRAMP_4:
		# all travel modes meet at the same point halfway up the ramp
		center.y -= CityIsometricRenderer.ALTITUDE_STEP * 0.5
	elif mode in [TransportTrip.HIGHWAY_MODE, TransportTrip.BUS_HIGHWAY_MODE]:
		center.y -= CityIsometricRenderer.ALTITUDE_STEP
	return center


func tile_tooltip(point: Vector2i) -> String:
	if point.x < 0:
		return ""
	var title := "Trip Query\n"
	if analysis == null:
		return title + "Tile: %d, %d\nNot reached by this trip." % [point.x, point.y]
	var modes := int(tile_modes.get(point, 0))
	var subway_bit := 1 << TransportTrip.SUBWAY_MODE
	if modes & subway_bit:
		title += "Routes: Surface and subway\n" if modes & ~subway_bit else "Route: Subway (underground)\n"
	if analysis.origin_tiles.has(point):
		return title + "Origin: tile %d, %d\n%s\nTrip Budget: %d" % [point.x, point.y,
			"Destination reachable" if analysis.reached_destination else "Destination not reachable", analysis.limit]
	if analysis.destinations.has(point):
		return title + "Destination: tile %d, %d\nTrip Cost: %d / %d" % [point.x, point.y, analysis.destinations[point], analysis.limit]
	if analysis.access_tiles.has(point):
		return title + "Building: tile %d, %d\nWithin network access\nNot a compatible destination for this trip." % [point.x, point.y]
	if analysis.limit_points.has(point):
		return title + "Tile: %d, %d\nTrip limit reached\nTrip Cost: %d / %d" % [point.x, point.y, tile_costs[point], analysis.limit]
	if tile_costs.has(point):
		return title + "Tile: %d, %d\nMinimum Trip Cost: %d / %d" % [point.x, point.y, tile_costs[point], analysis.limit]
	return title + "Tile: %d, %d\nNot reached by this trip." % [point.x, point.y]


static func _draw_origin(canvas: Control, point: Vector2, scale: float) -> void:
	var center := point + Vector2(0, -12) * scale
	var edge := Color("244960")
	var fill := Color("42b6ff")
	# join the circle to the pin tip with one continuous outer contour
	var outline := PackedVector2Array([point])
	for step in 49:
		var angle := PI * 0.25 - step * (PI * 1.5 / 48.0)
		outline.append(center + Vector2(cos(angle), sin(angle)) * 8 * scale)
	outline.append(point)
	canvas.draw_colored_polygon(outline, fill)
	canvas.draw_polyline(outline, edge, 2 * scale, false)
	canvas.draw_circle(center, 3 * scale, Color.WHITE)


static func _draw_destination(canvas: Control, point: Vector2, scale: float) -> void:
	canvas.draw_circle(point, 8 * scale, Color("249957"))
	canvas.draw_arc(point, 8 * scale, 0, TAU, 48, Color("145c35"), 2 * scale, false)
	canvas.draw_polyline(PackedVector2Array([point + Vector2(-4, 0) * scale,
		point + Vector2(-1, 3) * scale, point + Vector2(4, -3) * scale]),
		Color.WHITE, 2 * scale, false)


static func _draw_failure(canvas: Control, point: Vector2, scale: float) -> void:
	canvas.draw_circle(point, 8 * scale, Color("d94b4b"))
	canvas.draw_arc(point, 8 * scale, 0, TAU, 48, Color("862d32"), 2 * scale, false)
	var cross := PackedVector2Array([point + Vector2(-3, -3) * scale,
		point + Vector2(3, 3) * scale, point + Vector2(3, -3) * scale,
		point + Vector2(-3, 3) * scale])
	canvas.draw_multiline(cross, Color.WHITE, 2 * scale, false)
