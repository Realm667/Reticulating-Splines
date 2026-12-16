class_name LandmarkOverlay
extends RefCounted
## Pure presentation. Neither the pulse nor the ballistic sparks consume city RNG.

const PURPLE := Color("#bf43ff")
const SHELLS: Array[Color] = [Color("#ff387e"), Color("#12caff"), Color("#ff991c"), Color("#9d48ff"), Color("#00e8ae")]
const OFFSETS: Array[Vector2] = [Vector2(-67, -38), Vector2(30, -94), Vector2(73, -22), Vector2(-24, -77)]
static var _bloom: GradientTexture2D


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
		var flipped := city.compass_rotation() % 2 == 1
		var texture := ExpandedGraphics.landmark_texture(i, building, flipped)
		var size := texture.get_size() * scale
		var apex := foot - Vector2(0, size.y)
		if not Rect2(apex - Vector2(edge, 0), size).grow(340).intersects(Rect2(Vector2.ZERO, map.size)):
			continue
		if not building:
			_fireworks(canvas, apex, scale, t, i, flipped, Rect2(apex - Vector2(edge, 0), size))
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


# A shared two-scale bloom kernel for the luminous shell, sparks and rocket.
# Local halos also work in SDR without blurring the map or the interface.
static func _glow(canvas: CanvasItem, at: Vector2, radius: float, color: Color, strength: float) -> void:
	if strength < 0.01:
		return
	if _bloom == null:
		var ramp := Gradient.new()
		ramp.offsets = PackedFloat32Array([0.0, 0.07, 0.19, 0.39, 0.67, 1.0])
		ramp.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0.92), Color(1, 1, 1, 0.61),
			Color(1, 1, 1, 0.27), Color(1, 1, 1, 0.08), Color(1, 1, 1, 0)])
		_bloom = GradientTexture2D.new()
		_bloom.width = 128
		_bloom.height = 128
		_bloom.fill = GradientTexture2D.FILL_RADIAL
		_bloom.fill_from = Vector2(0.5, 0.5)
		_bloom.fill_to = Vector2(1.0, 0.5)
		_bloom.gradient = ramp
	var extent := Vector2.ONE * radius
	canvas.draw_texture_rect(_bloom, Rect2(at - extent, extent * 2.0), false, Color(color, strength))


static func _fireworks(canvas: CanvasItem, apex: Vector2, scale: float, t: float, i: int, flipped: bool, facade: Rect2) -> void:
	var zoom := clampf(scale, 0.48, 1.6)
	var origin := apex + Vector2(0, minf(62 * zoom, facade.size.y * 0.4))
	for burst in OFFSETS.size():
		var clock := t / 2.8 + burst * 0.25
		var cycle := floori(clock)
		var phase := fposmod(clock, 1.0)
		var center := apex + OFFSETS[burst] * zoom
		var tint: Color = SHELLS[(burst + cycle * 2) % SHELLS.size()]
		if phase < 0.22:
			var u := phase / 0.22
			var rocket := origin.lerp(center, u * (1.55 - 0.55 * u))
			var tail := (origin - center).normalized() * zoom
			for trail in 7:
				var pos := rocket + tail * (trail * 4.0)
				_glow(canvas, pos, 12 * zoom, tint, (7 - trail) * 0.12)
				canvas.draw_line(pos, pos + tail * 3, Color(Color.WHITE, 1.0 - trail / 7.0), 2 * zoom)
			continue

		var age := (phase - 0.22) / 0.78
		var flash := exp(-age * 8.0)
		var fade := 1.0 - smoothstep(0.34, 1.0, age)
		var light := fade * (0.48 + 0.52 * flash)
		var reflection := ExpandedGraphics.landmark_reflection(i, flipped, center.x > apex.x)
		canvas.draw_texture_rect(reflection, facade, false, Color(tint.lerp(Color.WHITE, 0.24 + 0.32 * flash), light))
		_glow(canvas, center, (83 + 41 * age) * zoom, tint, light)
		_glow(canvas, center, 42 * zoom, Color.WHITE, flash)
		_sparks(canvas, center, tint, zoom, age, burst + cycle)


static func _sparks(canvas: CanvasItem, center: Vector2, tint: Color, zoom: float, age: float, seed_value: int) -> void:
	# Expansion slows under drag. Gravity bends the trails down as the embers cool.
	var distance := 1.0 - exp(-3.8 * age)
	var previous := maxf(0, age - 0.073)
	var tail := 1.0 - exp(-3.8 * previous)
	for n in 44:
		var ring := n < 30
		var angle := n * TAU / (30.0 if ring else 14.0) + seed_value * 1.71 + sin(n * 7.3) * 0.065
		var ray := Vector2.from_angle(angle) * ((64 if ring else 37) + 10 * sin(n * 8.15 + seed_value))
		var pos := center + (ray * distance + Vector2(0, 66 * age * age)) * zoom
		var start := center + (ray * tail + Vector2(0, 66 * previous * previous)) * zoom
		var energy := 1.0 - smoothstep(0.30 + 0.17 * sin(n), 0.92 + 0.08 * cos(n), age)
		if energy < 0.02:
			continue
		var color := tint if ring else tint.lerp(Color("#fff3a7"), 0.65)
		_glow(canvas, pos, (13 if ring else 9) * zoom, color, 0.88 * energy)
		canvas.draw_line(start, pos, Color(color, energy), maxf(1.5, 3.2 * zoom), true)
		canvas.draw_line(start.lerp(pos, 0.42), pos, Color(Color.WHITE, energy), maxf(1, 1.5 * zoom), true)
		if n % 3 == 0:
			var twinkle := (0.5 + 0.5 * sin(age * 27.0 + n)) * energy
			var arm := Vector2(0, 5 * zoom * twinkle)
			canvas.draw_line(pos - arm, pos + arm, Color(Color.WHITE, twinkle), zoom, true)
			arm = arm.orthogonal()
			canvas.draw_line(pos - arm, pos + arm, Color(Color.WHITE, twinkle), zoom, true)
