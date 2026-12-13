class_name CityPlanningHints
extends RefCounted
## Local, read-only site information. A transport contact never promises a successful trip.

@warning_ignore_start("integer_division")

const T = preload("res://src/tools/shared/building_tile_ids.gd")
const N = preload("res://src/model/network_tile_membership.gd")
const G = CityToolIds.Group
const STATIONS := [T.BUS_DEPOT, T.RAIL_STATION, T.SUBWAY_STATION]
const STEPS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const COOL := Color("58dbfa")
const CAUTION := Color("ffb64d")
const MAX_ZONE_SAMPLE := 4096
const MONTHLY_GALLONS_PER_UNIT := 720

var enabled := false
var tool := 0
var zoning := false
var message := ""
var warning := false
var cells: Dictionary[Vector2i, float] = {}
var _mesh: ArrayMesh
var _key := []
var _traffic_key := []
var _missing: Array[Vector2i] = []


func select_tool(group: int, subtool: int, editor: bool) -> void:
	zoning = not editor and group in [G.RESIDENTIAL, G.COMMERCIAL, G.INDUSTRIAL]
	tool = 0 if editor else BuildingSites.tile_for_tool(group, subtool)
	if tool not in STATIONS and tool not in [T.WATER_PUMP, T.DESALINIZATION, T.FIRE_STATION, T.POLICE_STATION, T.SMALL_PARK, T.BIG_PARK]:
		tool = 0


static func station_at(city: CityState, point: Vector2i) -> String:
	if city == null or city.index_of(point.x, point.y) < 0:
		return ""
	var tile := city.building_id(point.x, point.y)
	if tile not in STATIONS:
		return ""
	var area := NativeCityTools.building_area(tile)
	var site := Rect2i(point, Vector2i.ONE)
	if area > 1:
		site = NativeCityTools.find_building_site(city.buildings, city.zones, point, tile, area, city.compass_rotation(), city.map_size)
		if not site.has_area():
			return ""
	return station_message(tile, not contacts(city, site, tile).is_empty())


static func station_message(tile: int, linked: bool) -> String:
	match tile:
		T.BUS_DEPOT:
			return TranslationServer.translate("Adjacent road") if linked else TranslationServer.translate("No adjacent road")
		T.RAIL_STATION:
			return TranslationServer.translate("Adjacent rail track") if linked else TranslationServer.translate("No adjacent rail track")
		_:
			return TranslationServer.translate("Adjacent subway line") if linked else TranslationServer.translate("No adjacent subway line")


# trip.rs advances one cardinal step. Only the perimeter counts, even when
# the selected tile lies inside a multi-tile station.
static func contacts(city: CityState, site: Rect2i, tile: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for x in range(site.position.x, site.end.x):
		for y in range(site.position.y, site.end.y):
			for step: Vector2i in STEPS:
				var p := Vector2i(x, y) + step
				var i := city.index_of(p.x, p.y)
				if i < 0 or site.has_point(p):
					continue
				if (tile == T.BUS_DEPOT and N.surface_road(city.buildings[i])
						or tile == T.RAIL_STATION and N.rail(city.buildings[i])
						or tile == T.SUBWAY_STATION and N.subway(city.underground[i])):
					result.append(p)
	return result


func draw_warnings(map: CityMapControl, canvas: CanvasItem) -> void:
	if map.data_view_mode != CityViewMode.Mode.TRAFFIC or map.data_view_mesh == null:
		return
	var city := map.query_city if map.query_city != null else map.city
	if map.photo_mode_active or city == null or map.city == null or map.city_source == null:
		return
	var key := city.mirror_signature(["XBLD", "XUND", "XTXT", "XTHG"])
	if key != _traffic_key:
		_missing.clear()
		_traffic_key = key
		for site: CityRecords.Site in city.microsim_sites().values():
			var tile := city.building_id(site.x, site.y)
			if tile not in STATIONS or site.tiles != site.width * site.height:
				continue
			var rect := Rect2i(site.x, site.y, site.width, site.height)
			if contacts(city, rect, tile).is_empty():
				_missing.append(rect.position)
	var scale := map.camera._view_scale()
	var offset := map.camera._draw_offset(scale)
	for point in _missing:
		var polygon := CityIsometricRenderer.tile_polygon(map.city, point.x, point.y)
		if polygon.size() != 4:
			continue
		var anchor := ((polygon[0] + polygon[2]) * 0.5 * scale + offset).round()
		if not Rect2(Vector2.ZERO, map.size).has_point(anchor):
			continue
		canvas.draw_circle(anchor, 8, Color("392417"))
		canvas.draw_circle(anchor, 7, CAUTION)
		canvas.draw_rect(Rect2(anchor + Vector2(-1, -5), Vector2(2, 6)), Color.BLACK)
		canvas.draw_rect(Rect2(anchor + Vector2(-1, 3), Vector2(2, 2)), Color.BLACK)


func draw_preview(map: CityMapControl, canvas: CanvasItem, scale: float, offset: Vector2, valid: bool) -> void:
	if not enabled or (not zoning and tool == 0) or not valid or not map.edit_enabled or map.photo_mode_active:
		return
	if not map.show_selection_preview or map.selection.query_preview_active() or map.query_city == null:
		return
	var point := map.navigation.placement_tile()
	if point.x < 0:
		point = map.selection_end if map.selection_end.x >= 0 else map.hover_tile
	var city := map.query_city
	if city.index_of(point.x, point.y) < 0:
		return
	var key := [tool, zoning, point, map.selection_start, map.selection_path.size(), map.point_footprint_area,
		TranslationServer.get_locale(), city.compass_rotation(), city.mirror_signature(["XBLD", "XUND", "XBIT", "ALTM", "XTER"])]
	if tool in [T.POLICE_STATION, T.FIRE_STATION]:
		key.append(service_strength(city, tool))
	elif tool == T.WATER_PUMP:
		key.append(_pump_base_supply(city))
	if _key != key:
		_key = key
		inspect_site(city, point, map.point_footprint_area, map.selection_path)
		_mesh = _make_mesh(map)
	if message.is_empty():
		return
	var ink := CAUTION if warning else COOL
	if _mesh != null:
		canvas.draw_mesh(_mesh, null, Transform2D(0.0, Vector2.ONE * scale, 0.0, offset), ink)
	var polygon := CityIsometricRenderer.tile_polygon(map.city, point.x, point.y)
	if polygon.size() == 4:
		_caption(map, canvas, (polygon[0] + polygon[2]) * 0.5 * scale + offset, ink)


func _caption(map: CityMapControl, canvas: CanvasItem, anchor: Vector2, ink: Color) -> void:
	var theme := AppUiTheme.current()
	var font := theme.get_font("font", "Label")
	var font_size := theme.get_font_size("font_size", "Label")
	var bounds := map.camera._camera_rect().grow(-5)
	var width := minf(340.0, bounds.size.x - 24)
	if width < 60:
		return
	var text_size := font.get_multiline_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, width, font_size).ceil()
	var reach := 1 if zoning else (map.point_footprint_area / 2) * 2 + 1
	var gap := maxf(24, reach * CityIsometricRenderer.HALF_HEIGHT * map.camera._view_scale() + 10)
	var box := Rect2(anchor + Vector2(22, gap), text_size + Vector2(22, 12))
	if box.end.x > bounds.end.x:
		box.position.x = anchor.x - box.size.x - 22
	if box.end.y > bounds.end.y:
		box.position.y = anchor.y - box.size.y - gap - 12
	box.position = box.position.clamp(bounds.position, (bounds.end - box.size).max(bounds.position)).round()
	canvas.draw_rect(box.grow(1), Color("06141c"))
	canvas.draw_rect(box, Color("132631f5"))
	canvas.draw_rect(Rect2(box.position, Vector2(4, box.size.y)), ink)
	canvas.draw_multiline_string(font, box.position + Vector2(12, 6 + font.get_ascent(font_size)),
		message, HORIZONTAL_ALIGNMENT_LEFT, width, font_size, -1, Color.WHITE)


func _make_mesh(map: CityMapControl) -> ArrayMesh:
	if cells.is_empty():
		return null
	var vertices := PackedVector2Array()
	var colors := PackedColorArray()
	for p in cells:
		var quad := map.selection._preview_polygon(p)
		if quad.size() != 4:
			continue
		var axis := quad[2] - quad[0]
		var first := 0 if axis.cross(quad[1] - quad[0]) * axis.cross(quad[3] - quad[0]) < 0 else 1
		for i: int in [0, 1, 2, 0, 2, 3]:
			vertices.append(quad[(first + i) % 4])
			colors.append(Color(1, 1, 1, cells[p]))
	if vertices.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func inspect_site(city: CityState, point: Vector2i, area: int, path: Array[Vector2i]) -> void:
	message = ""
	warning = false
	cells.clear()
	if zoning:
		var sample := path
		if path.is_empty() or path.size() > MAX_ZONE_SAMPLE:
			sample = [point]
		var count := 0
		for p in sample:
			if city.index_of(p.x, p.y) < 0 or city.building_id(p.x, p.y) >= T.FIRST_ROAD or city.is_water(p.x, p.y):
				continue
			count += 1
			if not has_transport(city, p):
				cells[p] = 0.78
		if count > 0:
			warning = not cells.is_empty()
			message = TranslationServer.translate("Tiles without transport access: %d / %d") % [cells.size(), count]
			if path.size() > MAX_ZONE_SAMPLE:
				message = TranslationServer.translate("Cursor tile only") + "\n" + message
		return
	var site := BuildingSites.footprint(point, area)
	if not site.has_area() or not Rect2i(0, 0, city.map_size, city.map_size).encloses(site):
		return
	if tool in STATIONS:
		for p in contacts(city, site, tool):
			cells[p] = 0.65
		warning = cells.is_empty()
		message = station_message(tool, not warning)
	elif tool in [T.WATER_PUMP, T.DESALINIZATION]:
		_water(city, site)
	elif tool in [T.POLICE_STATION, T.FIRE_STATION]:
		_service(city, site)
	elif tool in [T.SMALL_PARK, T.BIG_PARK]:
		_park(city, site)


# The 24 offsets of trip::find_transport, excluding the origin.
static func has_transport(city: CityState, point: Vector2i) -> bool:
	for dx in range(-3, 4):
		var r := 3 - absi(dx)
		for dy in range(-r, r + 1):
			if dx == 0 and dy == 0:
				continue
			var i := city.index_of(point.x + dx, point.y + dy)
			if i >= 0 and (N.surface_road(city.buildings[i]) or city.buildings[i] in STATIONS):
				return true
	return false


# Match infrastructure/water.rs, including integer division of the low rain byte.
static func _pump_base_supply(city: CityState) -> int:
	var rain := city.document.misc_u32(Sc2MiscLayout.WEATHER_RAIN) & 0xff
	return city.document.misc_u32(Sc2MiscLayout.WATER_LEVEL) * 5 + rain / 2


func _water(city: CityState, site: Rect2i) -> void:
	var salt := tool == T.DESALINIZATION
	var output := 0
	# Each plant tile samples its own 3x3 area. Count shared neighbors once
	# per contributing tile, but highlight each water tile only once.
	for x in range(site.position.x, site.end.x):
		for y in range(site.position.y, site.end.y):
			for u in range(maxi(0, x - 1), mini(city.map_size, x + 2)):
				for v in range(maxi(0, y - 1), mini(city.map_size, y + 2)):
					if city.is_water(u, v) and city.is_salt_water(u, v) == salt:
						cells[Vector2i(u, v)] = 0.65
						output += 20 if salt else 10
	warning = output == 0
	if salt:
		message = TranslationServer.translate("Salt water tiles: %d") % cells.size()
	else:
		var base := _pump_base_supply(city)
		if base > 0:
			var percent := roundi(100.0 * output / base)
			message = TranslationServer.translate("Fresh water tiles: %d · +%d%% over base output") % [cells.size(), percent]
		else:
			message = TranslationServer.translate("Fresh water tiles: %d · No base output") % cells.size()
		output += base
	# Use the same monthly unit as the pump's building query.
	message += "\n" + TranslationServer.translate("With power: %s gallons per month") % DisplayNumberFormat.format(output * MONTHLY_GALLONS_PER_UNIT)


# data_maps::coarse::add_service and the SC2X per-tile interpolation. Show
# potential coverage at current funding, before other stations and saturation.
static func service_strength(city: CityState, tile: int) -> int:
	var budget := Sc2BudgetLayout.POLICE if tile == T.POLICE_STATION else Sc2BudgetLayout.FIRE
	var rate := city.document.misc_i32(Sc2MiscLayout.BUDGETS + budget * Sc2BudgetLayout.RECORD_SIZE + Sc2BudgetLayout.FUNDING)
	var bonus := city.document.misc_i32(Sc2MiscLayout.PRISON_BONUS) if tile == T.POLICE_STATION else 0
	return maxi(0, (5 + bonus) * rate / 2)


func _service(city: CityState, site: Rect2i) -> void:
	var strength := service_strength(city, tool)
	var far := site.end - Vector2i.ONE
	var origin: Vector2i = [Vector2i(site.position.x, far.y), far, Vector2i(far.x, site.position.y), site.position][city.compass_rotation() & 3]
	var per_tile := city.document.full_resolution_maps()
	if not per_tile and not Rect2i(1, 1, city.map_size - 2, city.map_size - 2).has_point(origin):
		strength = 0
	if strength == 0:
		warning = true
		message = TranslationServer.translate("No coverage at this site")
		return
	message = TranslationServer.translate("Estimated coverage with power at current funding")
	var a := strength * 4 / 5
	var b := a * 3 / 4
	var c := b * 2 / 3
	var kernel := PackedInt32Array()
	kernel.resize(9 * 9)
	for x in range(-3, 4):
		for y in range(-3, 4):
			var major := maxi(absi(x), absi(y))
			var minor := mini(absi(x), absi(y))
			var value := 0
			if major == 0:
				value = strength
			elif major == 1:
				value = a if minor == 0 else b
			elif major == 2:
				value = c if minor < 2 else c / 2
			elif minor < 2:
				value = c / 2
			kernel[(x + 4) * 9 + y + 4] = mini(value, 255)
	for x in range(maxi(0, origin.x - 15), mini(city.map_size, origin.x + 16)):
		for y in range(maxi(0, origin.y - 15), mini(city.map_size, origin.y + 16)):
			var dx := x - origin.x
			var dy := y - origin.y
			var index := (x / 4 - origin.x / 4 + 4) * 9 + y / 4 - origin.y / 4 + 4
			var value := kernel[index]
			if per_tile:
				index = ((dx >> 2) + 4) * 9 + (dy >> 2) + 4
				var fx := dx & 3
				var fy := dy & 3
				value = ((kernel[index] * (4 - fx) + kernel[index + 9] * fx) * (4 - fy)
					+ (kernel[index + 1] * (4 - fx) + kernel[index + 10] * fx) * fy) / 16
			if value > 0 and not site.has_point(Vector2i(x, y)):
				cells[Vector2i(x, y)] = 0.14 + 0.36 * value / float(mini(strength, 255))


func _park(city: CityState, site: Rect2i) -> void:
	# Land value uses the current cell and four cardinal neighbors. Native
	# grids first sample a radius of two, then step four tiles per neighbor.
	var per_tile := city.document.full_resolution_maps()
	var bounds := Rect2i(0, 0, city.map_size, city.map_size)
	for x in range(site.position.x, site.end.x):
		for y in range(site.position.y, site.end.y):
			for step: Vector2i in [Vector2i.ZERO, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
				var corner := Vector2i(x, y) + step * 4
				var area := Rect2i(Vector2i(corner.x >> 2, corner.y >> 2) * 4, Vector2i(4, 4))
				if per_tile:
					area = Rect2i(corner - Vector2i(2, 2), Vector2i(5, 5))
				area = area.intersection(bounds)
				for u in range(area.position.x, area.end.x):
					for v in range(area.position.y, area.end.y):
						if not site.has_point(Vector2i(u, v)):
							cells[Vector2i(u, v)] = 0.33
	message = TranslationServer.translate("Potential influence on land value")
