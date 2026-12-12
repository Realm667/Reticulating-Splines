class_name CityLifeController
extends RefCounted
## Cosmetic figures read completed city data. Their time and RNG stay local.

@warning_ignore_start("integer_division")

const MAX_FIGURES := 600
const SPAWN_TILES_PER_FRAME := 32
const UPDATE_SECONDS := 0.08
const FADE_IN_SECONDS := 0.65
const FADE_OUT_SECONDS := 0.9
const BUS_RADIUS := 8
const TRUCK_SHARE := 0.06
const BUS_SHARE := 0.03
const EMPTY_BUCKET: Array = []
var app: CityApplication
var random := RandomNumberGenerator.new()
var figures: Array[Figure] = []
var sprites := CityLifeSprites.new()
var canvas: CityLifeCanvas
var tiles: Array[Vector2i] = []
var _city_id := 0
var _geometry_signature: Array = []
var _activity_signature: Array = []
var _viewport := Rect2i()
var _elapsed := 0.0
var _spawn_elapsed := 0.0
var _serial := 0
var _render_elapsed := 1.0
var _deferred_render := false
var _resume_published_canvas := false
var _choices_by_tile: Dictionary[Vector2i, Dictionary] = {}
var _bus_choices: Dictionary[Vector2i, Dictionary] = {}
var _presentation_period := UPDATE_SECONDS
var _occupancy_current := false
var _walker_buckets: Dictionary[Vector2i, Array] = {}
var _buckets: Dictionary[Vector2i, Array] = {}
var _bus_signature: Array = []
var _bus_tiles: Dictionary[Vector2i, bool] = {}
var _path_geometry := CityLifeGeometry.new()
var _retired_paths: Array[Vector3i] = []
var _paths: Dictionary[Vector3i, CityLifePaths.Segment] = {}
# Two four-bit masks per lane: queried directions, then established connections.
var _connections: Dictionary[Vector3i, int] = {}
var _tile_cache := CityLifeTiles.new()
var _tile_caches: Dictionary[int, CityLifeTiles] = {}
var _spawn_counts: Dictionary[Vector3i, int] = {}
var _spawn_entries: Array[int] = []
var _spawn_cursor := -1
var _spawn_start := 0


func _init(application: CityApplication) -> void:
	app = application
	random.seed = 0x5343324b


func _active_view() -> bool:
	var map := app.map_view
	return map != null and app.document_state.city != null and map.city_source != null \
		and app.view_state.overlay_mode == CityViewMode.Mode.CITY and not app.tool_state.landscape_editor \
		and bool(app.view_state.surface_visibility.networks) and map.zoom_factor >= 0.5 \
		and CityLifeCanvas.supports_view(map.visible_source_rect())


func individual_cars_visible() -> bool:
	return _active_view() and bool(app.preferences.visual_enhancements.life_cars_enabled)


func process(delta: float) -> void:
	var started := Time.get_ticks_usec()
	if canvas != null:
		canvas.release_retired_masks()
	var map := app.map_view
	if map == null:
		return
	var city := app.document_state.city
	var options := app.preferences.visual_enhancements
	var active := _active_view()
	_sync_traffic(active and bool(options.life_cars_enabled))
	if not active or (not options.life_cars_enabled and not options.life_people_enabled):
		_resume_published_canvas = false
		_spawn_cursor = -1
		if canvas != null:
			canvas.discard_pending_poses()
			canvas.hide()
		return
	var regions := app.render_caches.region_cache
	if regions != null and regions.gpu_enabled and regions.entries.is_empty():
		# A new direction has no roads to draw on yet. Let its first region arrive
		# before collecting figures and preparing masks that would be discarded.
		_spawn_cursor = -1
		_render_elapsed = UPDATE_SECONDS
		if canvas != null and canvas.visible:
			_resume_published_canvas = true
			canvas.hide()
		return
	var gpu := DisplayServer.get_name() != "headless" and CityRegionCache.gpu_supported(app.preferences.city_renderer)
	if canvas != null and canvas.gpu_enabled != gpu:
		canvas.hide()
		# Remove the old light pass immediately when switching renderers.
		canvas.get_parent().remove_child(canvas)
		canvas.queue_free()
		canvas = null
		_resume_published_canvas = false
	if canvas == null:
		canvas = CityLifeCanvas.new()
		canvas.gpu_enabled = gpu
		canvas.name = "CityLife"
		map.add_child(canvas)
		map.layers._sync_base_nodes()
	if city.document.get_instance_id() != _city_id:
		_spawn_cursor = -1
		_city_id = city.document.get_instance_id()
		_occupancy_current = false
		figures.clear()
		_tile_caches.clear()
		_geometry_signature.clear()
		_serial = 0
		random.seed = 0x5343324b
	var geometry := [city.chunk_revision("XBLD"), city.chunk_revision("ALTM"), city.chunk_revision("XTER"),
		city.compass_rotation(), city.visible_altitude_levels]
	var rebuilt_view := false
	var viewport := Rect2i(map.visible_source_rect().grow(96))
	if _resume_published_canvas:
		# A temporarily empty GPU cache hid a valid frame. Restore it while the
		# next buffer is prepared, only if its city and coordinate space still match.
		if geometry == _geometry_signature and _viewport.encloses(viewport):
			canvas.sync_view(app)
			canvas.show()
		_resume_published_canvas = false
	if geometry != _geometry_signature or not _viewport.encloses(viewport) or _tile_cache.collecting:
		_spawn_cursor = -1
		var changed_geometry := geometry != _geometry_signature
		var changed_view := _geometry_signature.is_empty() or geometry.slice(3) != _geometry_signature.slice(3)
		_geometry_signature = geometry
		_viewport = viewport.grow(96)
		_collect_tiles(city, 1000)
		if changed_view:
			rebuilt_view = true
			_render_elapsed = UPDATE_SECONDS
			# Rotations and altitude cutaways replace the coordinate space.
			figures.clear()
			_deferred_render = false
			if canvas != null:
				canvas.hide()
		elif changed_geometry:
			var changed := _sync_path_geometry(city)
			_revalidate_lanes(city, null if _path_geometry.reset else changed)
		_activity_signature.clear()
	var activity := [city.chunk_revision("XPOP"), city.chunk_revision("XTRF"), options.life_cars_enabled,
		options.life_people_enabled, options.life_car_amount, options.life_people_amount, app.view_state.show_vehicles]
	if activity != _activity_signature:
		_spawn_cursor = -1
		_activity_signature = activity
		_spawn_elapsed = 1.0
	if not (options.life_people_enabled and options.life_cars_enabled and app.view_state.show_vehicles):
		var kept := 0
		for figure in figures:
			if options.life_people_enabled if figure.walking else options.life_cars_enabled and app.view_state.show_vehicles:
				figures[kept] = figure
				kept += 1
		if kept != figures.size():
			figures.resize(kept)
			_occupancy_current = false
	var elapsed := maxf(delta, 0.0)
	var speed := app.simulation_state.speed_controller.speed if app.simulation_state.speed_controller != null else 1
	if options.pause_freezes and (speed == 1 or app.frame._simulation_suspended()):
		elapsed = 0.0
	var fade_elapsed := elapsed
	elapsed = VisualEnhancementOptions.animation_delta(elapsed, options, speed)
	_elapsed += elapsed
	_spawn_elapsed += elapsed
	if not _tile_cache.collecting and (_spawn_cursor >= 0 or _spawn_elapsed >= 0.8):
		if _spawn_cursor < 0:
			_spawn_elapsed = 0.0
		_spawn(city, options, SPAWN_TILES_PER_FRAME, true)
	var advanced := false
	if _elapsed >= UPDATE_SECONDS:
		advanced = true
		# Catch up in bounded steps so a slow frame cannot jump across junctions.
		var remaining := minf(_elapsed, 0.5)
		var prepare := true
		while remaining > 0.0:
			var step := minf(remaining, UPDATE_SECONDS)
			_advance(city, step, prepare, true)
			prepare = false
			remaining -= step
		_elapsed = 0.0
	_fade(fade_elapsed)
	_render_elapsed += maxf(delta, 0.0)
	# Cold preparation may shift the publication phase. Keep full figure
	# advancement and buffer publication on separate frames once art is present.
	# A changed coordinate space collects lanes first and publishes next frame.
	# Bounded spawn portions can accompany publication; deferring for them would
	# force publication onto the next expensive movement frame.
	# Publish prepared lamps on the first available non-movement frame at dusk.
	var first_light := not canvas._emission_active and app.visual_environment.night > 0.0 \
		and VisualEnhancementOptions.detail_lights_visible(options, map.zoom_factor)
	# Once the view is initialized, avoid adding a whole movement tick of
	# presentation latency when simulation and drawing become due together.
	var ready := not canvas._ready_view.is_empty()
	var interval := 0.075 if ready else UPDATE_SECONDS
	if (_render_elapsed >= interval or first_light or canvas.texture == null) and (ready or (not advanced and not rebuilt_view) or canvas.texture == null or _deferred_render):
		_deferred_render = false
		_presentation_period = clampf(_render_elapsed, 0.016, 0.1) if ready else UPDATE_SECONDS
		_render_elapsed = 0.0
		canvas.interpolation = 0.0 if elapsed > 0.0 else 1.0
		if not canvas.render(app, figures, sprites, 3000):
			_render_elapsed = UPDATE_SECONDS
	else:
		# At very low frame rates, defer at most once: rendering must progress.
		_deferred_render = _render_elapsed >= UPDATE_SECONDS
		canvas.interpolation = clampf(_render_elapsed / _presentation_period, 0.0, 1.0) if elapsed > 0.0 else 1.0
		canvas.sync_view(app)
	# Moving cars can reach new receivers faster than idle-only preparation.
	# Use remaining CPU headroom after either movement or body publication,
	# without adding work to an already expensive figure frame.
	var preparation_headroom := 8000 - int(Time.get_ticks_usec() - started)
	var frame_started := app.visual_preparation.work_budget.frame_started
	if frame_started > 0:
		# Earlier map/light preparation consumes the same main-thread headroom.
		preparation_headroom = mini(preparation_headroom, 8000 - int(Time.get_ticks_usec() - frame_started))
	if preparation_headroom >= 500 and canvas.texture != null:
		canvas.prepare_lights(app, figures, mini(1500, preparation_headroom))


func _sync_traffic(enhanced: bool) -> void:
	var changed := false
	for archive: Sc2SpriteArchive in [app.asset_state.large_sprites, app.asset_state.small_medium_sprites]:
		if archive != null and archive.visual_city_life_traffic != enhanced:
			archive.visual_city_life_traffic = enhanced
			archive.visual_revision += 1
			changed = true
	if changed and app.document_state.city != null:
		if app.visual_preparation.ready or app.visual_preparation.busy:
			app.map_render.refresh_map(false)
			return
		app.map_render.close_region_cache()
		# Traffic artwork changes the static image, not road/light geometry.
		# Keep completed receivers also before directional preparation is ready.
		app.static_render.invalidate_view_render()
		app.map_render.refresh_map()


func _collect_tiles(city: CityState, budget_usec := 0) -> void:
	_occupancy_current = false
	# Keep projected roads in each of the four coordinate spaces. The owned
	# geometry snapshot still detects edits made while a direction was hidden.
	var direction := city.compass_rotation()
	if not _tile_caches.has(direction):
		_tile_caches[direction] = CityLifeTiles.new()
	_tile_cache = _tile_caches[direction]
	tiles.assign(_tile_cache.collect(city, _viewport, budget_usec))
	figures = figures.filter(func(f: Figure) -> bool: return _viewport.has_point(Vector2i(f.position)))


func _spawn(city: CityState, options: Dictionary, tile_limit := 0, reuse_occupancy := false) -> bool:
	_refresh_bus_area(city)
	if tiles.is_empty():
		_spawn_cursor = -1
		return true
	if _spawn_cursor < 0:
		_spawn_cursor = 0
		_spawn_start = random.randi_range(0, tiles.size() - 1)
	# A full population needs no occupancy map. Keep the traversal seed above
	# so the next available spawn consumes the same random sequence.
	if figures.size() >= MAX_FIGURES:
		_spawn_cursor = -1
		return true
	_sync_path_geometry(city)
	if not reuse_occupancy or not _occupancy_current:
		_rebuild_buckets()
	var counts := _spawn_counts
	var traffic := CityLifePaths.ActivityGrid.new(city, false)
	var population := CityLifePaths.ActivityGrid.new(city, true)
	# Keep the same traversal and RNG stream across portions. The controller
	# cancels it when geometry, viewport or population options change.
	var end := mini(tiles.size(), _spawn_cursor + tile_limit) if tile_limit > 0 else tiles.size()
	while _spawn_cursor < end:
		if figures.size() >= MAX_FIGURES:
			_spawn_cursor = tiles.size()
			break
		var tile := tiles[(_spawn_start + _spawn_cursor) % tiles.size()]
		_spawn_cursor += 1
		for walking in [false, true]:
			if (walking and not options.life_people_enabled) or (not walking and (not options.life_cars_enabled or not app.view_state.show_vehicles)):
				continue
			if walking and not CityLifePaths.walkable(city, tile):
				continue
			var strength: float = options.life_people_amount if walking else options.life_car_amount
			var density := population.sample(tile) if walking else traffic.sample(tile)
			var expected := CityLifePaths.target(density, strength, walking)
			var key := Vector3i(tile.x, tile.y, int(walking))
			var count: int = counts.get(key, 0)
			if count >= ceili(expected) or random.randf() >= clampf(expected - count, 0.0, 1.0) * 0.35:
				continue
			_spawn_entries.clear()
			var entries := _spawn_entries
			for direction in 4:
				if _connected(city, tile, direction, walking):
					entries.append(direction)
			if entries.is_empty():
				continue
			var figure := Figure.new()
			figure.walking = walking
			figure.tile = tile
			if not walking:
				figure.vehicle_kind = _vehicle_kind(tile)
			figure.enter = entries[random.randi_range(0, entries.size() - 1)]
			figure.exit = _exit(city, figure)
			if figure.exit < 0:
				continue
			figure.progress = random.randf_range(0.0, 0.8)
			figure.speed = random.randf_range(0.17, 0.25) if walking else random.randf_range(0.7, 1.0)
			figure.variant = random.randi_range(0, 17)
			figure.lifetime = random.randf_range(25.0, 55.0)
			figure.position = CityLifePaths.point(city, tile, figure.enter, figure.exit, figure.progress, walking)
			figure.diagonal = CityLifePaths.diagonal(city, tile)
			figure.direction = figure.heading()
			if _crowded(figure, figure.position):
				continue
			_serial += 1
			figure.id = _serial
			figures.append(figure)
			_add_to_bucket(figure, _bucket(figure.position))
			counts[key] = count + 1
	if _spawn_cursor >= tiles.size():
		_spawn_cursor = -1
		return true
	return false


func _revalidate_lanes(city: CityState, changed: Variant = null) -> void:
	# Simulation updates anywhere in the city must not reset all visible traffic.
	for figure in figures:
		if figure.retiring or (changed != null and not changed.has(figure.tile)):
			continue
		var ports := CityLifePaths.ports(city, figure.tile)
		if not (ports & (1 << figure.enter)) or not (ports & (1 << figure.exit)) \
				or not CityLifePaths.can_turn(city, figure.tile, figure.enter, figure.exit) \
				or (figure.walking and not CityLifePaths.walkable(city, figure.tile)):
			figure.retiring = true
		elif not figure.position.is_equal_approx(CityLifePaths.point(city, figure.tile, figure.enter,
				figure.exit, figure.progress, figure.walking)):
			figure.retiring = true
		if figure.retiring and canvas != null and canvas.has_pending_poses():
			# The previously sampled lane no longer matches the road being drawn.
			canvas.discard_pending_poses()


func _fade(elapsed: float) -> void:
	# Wall-clock fades remain readable at African Swallow; pause still freezes them.
	var kept := 0
	for index in figures.size():
		var figure := figures[index]
		if figure.retiring:
			figure.visibility = move_toward(figure.visibility, 0.0, elapsed / FADE_OUT_SECONDS)
			if figure.visibility <= 0.0:
				if _occupancy_current:
					_remove_from_bucket(figure, _bucket(figure.position))
					_leave_tile(figure)
				continue
		elif figure.visibility != 1.0:
			figure.visibility = move_toward(figure.visibility, 1.0, elapsed / FADE_IN_SECONDS)
		if kept != index:
			figures[kept] = figure
		kept += 1
	if kept != figures.size():
		figures.resize(kept)


func _exit(city: CityState, figure: Figure) -> int:
	var bus := figure.vehicle_kind == CityLifeSprites.Vehicle.BUS
	var tiles_for_kind := _bus_choices if bus else _choices_by_tile
	var approach := figure.enter * 2 + int(figure.walking)
	if not tiles_for_kind.has(figure.tile):
		tiles_for_kind[figure.tile] = {}
	var approaches := tiles_for_kind[figure.tile]
	var choices: Array[int]
	if approaches.has(approach):
		choices = approaches[approach]
	else:
		choices = []
		for direction in 4:
			if direction != figure.enter and CityLifePaths.can_turn(city, figure.tile, figure.enter, direction) \
					and _connected(city, figure.tile, direction, figure.walking):
				if bus and not _bus_tiles.has(figure.tile + CityLifePaths.DIRECTIONS[direction]):
					continue
				choices.append(direction)
		approaches[approach] = choices
	if choices.is_empty():
		if city.building_id(figure.tile.x, figure.tile.y) in [BuildingTileIds.TUNNEL_ENTRANCE_1, BuildingTileIds.TUNNEL_ENTRANCE_2]:
			# Finish the visible lane inside the portal, then retire; do not simulate a tunnel route.
			return (figure.enter + 2) % 4
		return -1
	var straight := (figure.enter + 2) % 4
	if straight in choices and random.randf() < 0.7:
		return straight
	return choices[random.randi_range(0, choices.size() - 1)]


func _refresh_bus_area(city: CityState) -> void:
	var signature := [city.document.get_instance_id(), city.chunk_revision("XBLD"), city.compass_rotation()]
	if signature == _bus_signature:
		return
	_bus_signature = signature
	_bus_choices.clear()
	_bus_tiles.clear()
	# Station proximity is a display rule, independent of simulated bus service.
	for index in city.building_indices(PackedInt32Array([BuildingTileIds.BUS_DEPOT])):
		var depot := Vector2i(index / city.map_size, index % city.map_size)
		for dx in range(-BUS_RADIUS, BUS_RADIUS + 1):
			for dy in range(-BUS_RADIUS, BUS_RADIUS + 1):
				var tile := depot + Vector2i(dx, dy)
				if dx * dx + dy * dy <= BUS_RADIUS * BUS_RADIUS and CityLifePaths.ports(city, tile) != 0:
					_bus_tiles[tile] = true


func _vehicle_kind(tile: Vector2i) -> int:
	var roll := random.randf()
	if roll < TRUCK_SHARE:
		return CityLifeSprites.Vehicle.TRUCK
	if roll < TRUCK_SHARE + BUS_SHARE and _bus_tiles.has(tile):
		return CityLifeSprites.Vehicle.BUS
	return CityLifeSprites.Vehicle.CAR


func _sync_path_geometry(city: CityState) -> Dictionary[Vector2i, bool]:
	var changed := _path_geometry.sync(city)
	if _path_geometry.reset:
		for figure in figures:
			figure.path = null
		_paths.clear()
		_connections.clear()
		_choices_by_tile.clear()
		_bus_choices.clear()
	elif not changed.is_empty():
		for tile in changed:
			_choices_by_tile.erase(tile)
			_bus_choices.erase(tile)
			_connections.erase(Vector3i(tile.x, tile.y, 0))
			_connections.erase(Vector3i(tile.x, tile.y, 1))
		for figure in figures:
			if changed.has(figure.tile):
				figure.path = null
		# Each tile has four approaches, four exits and two travel modes.
		# Probe the affected keys directly for small edits. Larger edits scan
		# the cache once, with erases deferred until iteration is complete.
		if changed.size() * 32 < _paths.size():
			for tile in changed:
				for lane in 32:
					_paths.erase(Vector3i(tile.x, tile.y, lane))
		else:
			for key in _paths:
				if changed.has(Vector2i(key.x, key.y)):
					_retired_paths.append(key)
			_drop_retired_paths()
	return changed


func _drop_retired_paths() -> void:
	for key in _retired_paths:
		_paths.erase(key)
	_retired_paths.clear()


func _connected(city: CityState, tile: Vector2i, direction: int, walking: bool) -> bool:
	var key := Vector3i(tile.x, tile.y, int(walking))
	var mask: int = _connections.get(key, 0)
	var bit := 1 << direction
	if not (mask & bit):
		if _connections.size() >= 8192:
			_connections.clear()
		mask |= bit
		if CityLifePaths.connected(city, tile, direction, walking):
			mask |= bit << 4
		_connections[key] = mask
	return (mask & (bit << 4)) != 0


func _advance(city: CityState, elapsed: float, prepare := true, reuse_occupancy := false) -> void:
	# Substeps share geometry and the incrementally maintained spatial buckets.
	if prepare:
		_sync_path_geometry(city)
	if _paths.size() > 4096:
		var occupied: Dictionary[Vector2i, bool] = {}
		for figure in figures:
			occupied[figure.tile] = true
		for key in _paths:
			if occupied.has(Vector2i(key.x, key.y)):
				continue
			_retired_paths.append(key)
			if _retired_paths.size() >= 64:
				break
		_drop_retired_paths()
	if prepare and (not reuse_occupancy or not _occupancy_current):
		_rebuild_buckets()
	for figure in figures:
		figure.age += elapsed
		if figure.age >= figure.lifetime:
			figure.retiring = true
		if figure.retiring:
			continue
		if figure.wait > 0.0:
			figure.wait = maxf(0.0, figure.wait - elapsed)
			continue
		var progress := minf(figure.progress + elapsed * figure.speed, 1.0)
		# A figure cannot change lanes until it reaches the next tile.
		var path := figure.path
		if path == null:
			var key := Vector3i(figure.tile.x, figure.tile.y, figure.enter * 8 + figure.exit * 2 + int(figure.walking))
			path = _paths.get(key)
			if path == null:
				path = CityLifePaths.Segment.new(city, figure.tile, figure.enter, figure.exit, figure.walking)
				_paths[key] = path
			figure.path = path
		var position := path.point(progress)
		if not figure.walking and _crowded(figure, position, false):
			continue
		figure.distance += progress - figure.progress
		figure.progress = progress
		if position != figure.position:
			var old_bucket := _bucket(figure.position)
			var next_bucket := _bucket(position)
			if old_bucket != next_bucket:
				_remove_from_bucket(figure, old_bucket)
				_add_to_bucket(figure, next_bucket)
		figure.position = position
		figure.diagonal = path.diagonal
		figure.direction = path.start_heading if progress < 0.5 else path.end_heading
		if progress < 1.0:
			continue
		var next: Vector2i = figure.tile + CityLifePaths.DIRECTIONS[figure.exit]
		if not _connected(city, figure.tile, figure.exit, figure.walking) or not _viewport.has_point(Vector2i(position)):
			figure.retiring = true
			continue
		figure.enter = (figure.exit + 2) % 4
		_leave_tile(figure)
		figure.path = null
		figure.tile = next
		var destination := Vector3i(next.x, next.y, int(figure.walking))
		_spawn_counts[destination] = _spawn_counts.get(destination, 0) + 1
		figure.exit = _exit(city, figure)
		figure.progress = 0.0
		figure.diagonal = CityLifePaths.diagonal(city, figure.tile)
		if figure.exit >= 0:
			figure.direction = figure.heading()
		if figure.exit < 0:
			figure.retiring = true
		elif figure.walking and random.randf() < 0.08:
			figure.wait = random.randf_range(0.4, 1.6)


func _crowded(figure: Figure, position: Vector2, spawning: bool = true) -> bool:
	var base_spacing := 3.0 if spawning or figure.walking else 5.0
	if not figure.walking:
		base_spacing += figure.extra_spacing()
	# A bus contributes the largest extra spacing. Every possible blocker is
	# inside this rectangle; only impossible buckets are excluded. The exact
	# distance, heading and right-of-way predicates below remain unchanged.
	var reach := base_spacing + (1.5 if not figure.walking else 0.0)
	var extent := Vector2(reach, reach)
	var first := _bucket(position - extent)
	var last := _bucket(position + extent)
	var buckets := _walker_buckets if figure.walking else _buckets
	for x in range(first.x, last.x + 1):
		for y in range(first.y, last.y + 1):
			for other: Figure in buckets.get(Vector2i(x, y), EMPTY_BUCKET):
				if other == figure or other.walking != figure.walking or other.age >= other.lifetime:
					continue
				var separation := other.position - position
				var spacing := base_spacing + (other.extra_spacing() if not figure.walking else 0.0)
				# Most objects in neighbouring buckets cannot touch this vehicle.
				# Reject them before evaluating headings and right-of-way rules.
				if separation.length_squared() >= spacing * spacing:
					continue
				if not spawning:
					# Opposite lanes pass independently; following cars yield ahead.
					var direction := figure.heading()
					var other_direction := other.heading()
					if CityLifePaths.opposite(direction) == other_direction:
						continue
					if direction == other_direction:
						var world := CityLifePaths.forward(direction)
						var forward := Vector2((world.x - world.y) * 16, (world.x + world.y) * 8)
						if separation.dot(forward) <= 0.0:
							continue
					if direction != other_direction and figure.id < other.id:
						continue
				return true
	return false


static func _bucket(position: Vector2) -> Vector2i:
	# A wider cell reduces multi-cell probes and transfers between buckets.
	# The exact spacing test still decides every collision.
	return Vector2i((position / 32.0).floor())


func _add_to_bucket(figure: Figure, key: Vector2i) -> void:
	var buckets := _walker_buckets if figure.walking else _buckets
	if not buckets.has(key):
		buckets[key] = []
	buckets[key].append(figure)


func _remove_from_bucket(figure: Figure, key: Vector2i) -> void:
	var buckets := _walker_buckets if figure.walking else _buckets
	var occupants := buckets[key]
	occupants.erase(figure)
	if occupants.is_empty():
		buckets.erase(key)


func _leave_tile(figure: Figure) -> void:
	var key := Vector3i(figure.tile.x, figure.tile.y, int(figure.walking))
	var remaining := _spawn_counts[key] - 1
	if remaining > 0:
		_spawn_counts[key] = remaining
	else:
		_spawn_counts.erase(key)


func _rebuild_buckets(vehicles_only := false) -> void:
	_buckets.clear()
	_walker_buckets.clear()
	_spawn_counts.clear()
	for figure in figures:
		if not vehicles_only or not figure.walking:
			_add_to_bucket(figure, _bucket(figure.position))
		var key := Vector3i(figure.tile.x, figure.tile.y, int(figure.walking))
		_spawn_counts[key] = _spawn_counts.get(key, 0) + 1
	_occupancy_current = not vehicles_only


class Figure extends RefCounted:
	var id := 0
	var path: CityLifePaths.Segment
	var walking := false
	var vehicle_kind := CityLifeSprites.Vehicle.CAR
	var tile := Vector2i.ZERO
	var enter := 0
	var exit := 0
	var direction := 0
	var diagonal := false
	var progress := 0.0
	var distance := 0.0
	var speed := 1.0
	var variant := 0
	var position := Vector2.ZERO
	var previous_position := Vector2.ZERO
	var has_previous_position := false
	var age := 0.0
	var lifetime := 40.0
	var wait := 0.0
	var retiring := false
	var visibility := 0.0


	func heading() -> int:
		return CityLifePaths.heading(enter, exit, progress, diagonal)


	func copy_render_pose(source: Figure) -> void:
		id = source.id
		walking = source.walking
		vehicle_kind = source.vehicle_kind
		tile = source.tile
		enter = source.enter
		exit = source.exit
		direction = source.direction
		progress = source.progress
		distance = source.distance
		variant = source.variant
		position = source.position
		previous_position = source.previous_position
		has_previous_position = source.has_previous_position
		visibility = source.visibility


	func opacity() -> float:
		return smoothstep(0.0, 1.0, visibility)


	func extra_spacing() -> float:
		return 1.5 if vehicle_kind == CityLifeSprites.Vehicle.BUS else (1.0 if vehicle_kind == CityLifeSprites.Vehicle.TRUCK else 0.0)
