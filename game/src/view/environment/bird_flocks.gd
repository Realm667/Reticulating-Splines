class_name CityBirdFlocks
extends Node2D
## Two small decorative flocks in map coordinates. Neither the simulation clock
## nor its random streams are used to choose flight paths.

class Flight:
	var center := Vector2.ZERO
	var age := 0.0
	var retry := 0.0
	var direction := 1.0
	var active := false
	var gulls := false

	func _init(over_water: bool) -> void:
		gulls = over_water

	func location() -> Vector2:
		if gulls:
			return center + Vector2(54.0 * cos(age * 0.68), 24.0 * sin(age * 0.68))
		return center + Vector2((age - 6.0) * 29.0 * direction, (age - 6.0) * 6.0 + 13.0 * sin(age * 0.7))


var flights: Array[Flight] = [Flight.new(false), Flight.new(true)]
var _city_id := 0
var _rotation := -1
var _sample := 0
var _light := 1.0
var _scale := 1.0
var _offset := Vector2.ZERO


func _ready() -> void:
	hide()


func advance(map: CityMapControl, city: CityState, enabled: bool, elapsed: float, night: float) -> void:
	if not enabled or city == null or map.city == null or map.city_source == null or map.data_view_mesh != null:
		if _city_id != 0:
			_city_id = 0
			hide()
		return
	var id := city.document.get_instance_id()
	var rotation := city.compass_rotation()
	if id != _city_id or rotation != _rotation:
		_city_id = id
		_rotation = rotation
		_sample = 0
		for flight in flights:
			flight.active = false
			flight.retry = 0.0
	var zoom := map.camera._view_scale()
	var offset := map.camera._draw_offset(zoom)
	var light := 1.0 - smoothstep(0.35, 0.85, night)
	if light <= 0.0 or map.zoom_factor < 0.25 or not map.is_visible_in_tree():
		hide()
		return
	var changed := not visible or zoom != _scale or offset != _offset or light != _light
	_offset = offset
	_scale = zoom
	_light = light
	var any := false
	for flight in flights:
		if flight.active:
			flight.age += elapsed
			var screen := offset + flight.location() * zoom
			if flight.age >= 15.0 or not Rect2(Vector2.ZERO, map.size).grow(120.0 * zoom).has_point(screen):
				flight.active = false
				flight.retry = 1.5 if flight.age >= 15.0 else 0.0
		if not flight.active:
			flight.retry -= elapsed
			if flight.retry <= 0.0:
				_spawn(map, city, flight)
		any = any or flight.active
	visible = any
	if any and (elapsed > 0.0 or changed):
		queue_redraw()


func _spawn(map: CityMapControl, city: CityState, flight: Flight) -> void:
	# Bounded sampling even on 4096² maps. Try again later when the viewport
	# contains no coast, rather than looking for water across the city.
	flight.retry = 2.5
	var rect := map.camera._camera_rect()
	for attempt in 14:
		_sample += 1
		var u := fposmod(_sample * 0.754877666, 1.0)
		var v := fposmod(_sample * 0.569840296, 1.0)
		var sample := rect.position + rect.size * Vector2(0.14 + 0.72 * u, 0.27 + 0.58 * v)
		var p := map.camera._tile_at(sample)
		if city.index_of(p.x, p.y) < 0 or city.is_water(p.x, p.y) != flight.gulls:
			continue
		var polygon := CityIsometricRenderer.tile_polygon(map.city, p.x, p.y)
		if polygon.size() != 4:
			continue
		flight.center = (polygon[0] + polygon[2]) * 0.5 - Vector2(0, 38 if flight.gulls else 74)
		flight.direction = 1.0 if u < 0.5 else -1.0
		flight.age = 2.0 if _sample < 30 else 0.0
		flight.active = true
		return


func _draw() -> void:
	for flight in flights:
		if not flight.active:
			continue
		var t := flight.age
		var opacity := _light * smoothstep(0.0, 1.2, t) * (1.0 - smoothstep(13.4, 15.0, t))
		var leader := flight.location()
		var heading := Vector2(flight.direction, 0.18 + 0.18 * cos(t * 0.7)).normalized()
		if flight.gulls:
			heading = Vector2(-54.0 * sin(t * 0.68), 24.0 * cos(t * 0.68)).normalized()
		for i in (4 if flight.gulls else 7):
			var rank := ceilf(i * 0.5)
			var side := 1.0 if i % 2 == 0 else -1.0
			var beat := t * (7.4 if flight.gulls else 12.0) + i * 2.1
			var sway := sin(0.82 * t + 2.3 * i)
			var delta := -heading * (rank * 12.0 + 2.5 * sway)
			delta += heading.orthogonal() * side * rank * (9.0 + 1.2 * cos(t + i))
			delta.y += 1.8 * sin(t * 2.0 + i) + 0.5 * cos(beat)
			var flap := sin(beat) * smoothstep(-0.75, 0.35, cos(t * 1.6 + i))
			_draw_bird((_offset + (leader + delta) * _scale).round(), heading, flap, flight.gulls, opacity)


func _draw_bird(center: Vector2, heading: Vector2, flap: float, gull: bool, opacity: float) -> void:
	var unit := clampf(_scale, 0.58, 2.2)
	var across := heading.orthogonal() * (5.8 if gull else 4.6) * unit
	across.y *= 0.56
	var lift := Vector2.UP * unit * flap
	var dark := Color(0.08, 0.12, 0.17, opacity * 0.94)
	var feather := Color(0.98, 0.98, 0.91, opacity) if gull else Color(0.45, 0.54, 0.62, opacity)
	var tail := center - 2.2 * unit * heading
	var head := center + 2.0 * unit * heading
	draw_line(tail, head, dark, unit * 2.0, true)
	for side: int in [-1, 1]:
		var elbow := center + side * across * 0.5 + lift * 1.3 + heading * unit
		var tip := center + side * across + lift * 3.1 - heading * unit
		draw_line(center, elbow, dark, unit * 2.0, true)
		draw_line(elbow, tip, dark, unit * 1.25, true)
		draw_line(center + Vector2.UP * unit * 0.45, elbow + Vector2.UP * unit * 0.45, feather, unit, true)
	if gull:
		draw_line(center, head, feather, unit * 1.4, true)
