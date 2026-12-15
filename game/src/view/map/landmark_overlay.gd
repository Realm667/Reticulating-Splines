class_name LandmarkOverlay
extends RefCounted
## Pure presentation. Neither the pulse nor the ballistic sparks consume city RNG.

const PURPLE := Color("#bf43ff")


static func celebrating(data: PackedByteArray, i: int, day: int) -> bool:
	var opened := LandmarkRules.value(data, LandmarkRules.record(i) + 12) - 1
	return opened >= 0 and day >= opened and day < opened + 7


static func animating(city: CityState) -> bool:
	var data := ExpandedRules.data(city)
	if data.size() != LandmarkRules.SIZE:
		return false
	if LandmarkRules.project(data) >= 0:
		return true
	var day := city.age_in_days()
	for i in LandmarkRules.COUNT:
		if celebrating(data, i, day):
			return true
	return false


static func draw(map: CityMapControl, canvas: CanvasItem, scale: float, offset: Vector2) -> void:
	if map.dark_underground or map.data_view_mode != CityViewMode.Mode.NONE:
		return
	var city := map.landmark_source if map.landmark_source != null else map.city
	if map.city == null or city == null or map.city.compass_rotation() != city.compass_rotation():
		return
	var data := ExpandedRules.data(city)
	if data.size() != LandmarkRules.SIZE:
		return
	var day := city.age_in_days()
	var t := Time.get_ticks_msec() * 0.001
	for i in LandmarkRules.COUNT:
		var building := LandmarkRules.project(data) == i
		if not building and not celebrating(data, i, day):
			continue
		var site := LandmarkRules.site(data, i)
		var p := site.position
		if not site.has_area() or map.city.building_id(p.x, p.y) != BuildingTileIds.STATUE or not city.tile_is_visible(p.x, p.y):
			continue
		var polygon := CityIsometricRenderer.tile_polygon(city, p.x, p.y)
		if polygon.is_empty():
			continue
		var top := offset + polygon[0] * scale
		var edge := site.size.x * 16.0 * scale
		var foot := top + Vector2(0, edge)
		var texture := ExpandedGraphics.landmark_texture(i, building, city.compass_rotation() % 2 == 1)
		var size := texture.get_size() * scale
		var apex := foot - Vector2(0, size.y)
		if not Rect2(apex - Vector2(edge, 0), size).grow(160).intersects(Rect2(Vector2.ZERO, map.size)):
			continue
		if not building:
			_fireworks(canvas, apex, scale, t)
			continue
		var alpha := 0.225 + 0.075 * sin(t * PI)
		canvas.draw_texture_rect(texture, Rect2(apex - Vector2(edge, 0), size), false, Color(1, 1, 1, alpha))
		var side := Vector2(edge, edge * 0.5)
		canvas.draw_polyline(PackedVector2Array([top, top + side, foot, foot - side, top]), PURPLE, maxf(1, scale))
		var progress := LandmarkRules.progress(data, day)
		var length := clampf(edge * 1.4, 42, 136)
		var origin := foot + Vector2(-length / 2, 4)
		canvas.draw_rect(Rect2(origin - Vector2.ONE, Vector2(length + 2, 8)), Color("#211930"))
		canvas.draw_rect(Rect2(origin, Vector2(length, 6)), Color("#51485f"))
		canvas.draw_rect(Rect2(origin, Vector2(length * progress, 6)), Color.GOLD if LandmarkRules.value(data, LandmarkRules.PAUSED) else PURPLE)


static func _fireworks(canvas: CanvasItem, apex: Vector2, scale: float, t: float) -> void:
	var zoom := clampf(scale, 0.55, 1.6)
	var colors := [Color("#ffce56"), Color("#82ffef"), Color("#e989ff")]
	for burst in 3:
		var clock := t * 0.54 + burst / 3.0
		var phase := fposmod(clock, 1.0)
		var center := apex + Vector2((burst - 1) * 41, -32 - (burst % 2) * 23) * zoom
		var color: Color = colors[burst]
		if phase < 0.22:
			var rocket := center + Vector2(0, 68 * (1.0 - phase / 0.22) * zoom)
			canvas.draw_line(rocket, rocket + Vector2(0, 8 * zoom), Color.WHITE, 2 * zoom)
			continue
		var age := (phase - 0.22) / 0.78
		color.a = 1.0 - age * age
		for n in 32:
			var velocity := Vector2.from_angle(n * TAU / 32.0 + floorf(clock)) * (45 + (n * 17) % 33)
			var pos := center + (velocity * age + Vector2(0, 53 * age * age)) * zoom
			canvas.draw_line(pos, pos - (velocity + Vector2(0, 106 * age)) * 0.052 * zoom, color, 1.6 * zoom)
