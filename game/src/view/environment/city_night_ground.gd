class_name CityNightGround
extends Node2D
## Cached, visible road receivers. Short entrance approaches never cross tiles
## other than the immediately adjacent street. No simulation state is written.
@warning_ignore_start("integer_division")

const SHADER := preload("res://src/view/environment/night_ground.gdshader")
const FIXTURE_SHADER := preload("res://src/view/environment/night_fixture.gdshader")
const PROFILES := "res://src/view/environment/night_light_profiles.json"
const MAX_CACHED := 32768
const MAX_TEXTURE_BYTES := 96 * 1024 * 1024
const BUFFER_MARGIN := 160.0
const BUILD_BUDGET := 128
const DRAW_BATCH_SIZE := 64
const DRAW_BATCH_THRESHOLD := 128
var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PROFILES))
var roads := CityLifeLights.new()
var masker := CityLifeCanvas.new()
var cache: Dictionary[Vector2i, Dictionary] = {}
var visible_tiles: Array[Vector2i] = []
var signature: Array = []
var bounds := Rect2i()
var cursor := 0
var pending: Array[Vector2i] = []
var queued: Dictionary[Vector2i, bool] = {}
var visible_keys: Dictionary[Vector2i, bool] = {}
var templates := CityNightTemplates.new()
var geometry: Array = []
var dirty: Dictionary[Vector2i, bool] = {}
var last_used: Dictionary[Vector2i, int] = {}
var collection := 0
var collection_active := false
var _collection_indices := PackedInt32Array()
var _collection_cursor := 0
var _collection_points: Dictionary[Vector2i, Vector2] = {}
var _collection_tiles: Array[Vector2i] = []
var texture_users: Dictionary[int, Dictionary] = {}
var _receiver_grid: NativeRectIndex
var _receiver_keys: Array[Vector2i] = []
var _receiver_grid_dirty := true
# Keep a small overlay for lamps inserted, moved or removed since the
# last spatial snapshot. New lamps arrive in small batches during preload.
const RECEIVER_DELTA_LIMIT := 256
var _receiver_changes: Dictionary[Vector2i, bool] = {}
var _delta_keys: Array[Vector2i] = []
var _delta_grid: NativeRectIndex
var texture_bytes := 0
var texture_budget := MAX_TEXTURE_BYTES
var discovery_started := false
var discovery_active := false
var discovery_indices := PackedInt32Array()
var discovery_cursor := 0
var discovered: Array[Vector2i] = []
var fixture_points: Dictionary[Vector2i, Vector2] = {}
var fixtures := Node2D.new()
var signals := Node2D.new()
var signal_tiles: Array[Vector2i] = []
var clock := 0.0
var resident := false
var prepare_entire_city := false
var fades: CityLightFade
var fade_edge := 128
var fade_rotation := 0
var unseen: Dictionary[Vector2i, bool] = {}
var fade_view := Rect2()
var fade_revision := -1
var fade_pending := false
var _draw_batches: Array[Array] = []
var _batch_tiles: Array[Vector2i] = []
var _tile_batches: Dictionary[Vector2i, int] = {}
var _edited_tiles: Array[Vector2i] = []
var _edited_keys: Dictionary[Vector2i, bool] = {}
var _edit_cursor := 0


class DrawBatch extends Node2D:
	var receiver: CityNightGround
	var tiles: Array[Vector2i] = []
	var layer := 0

	func _draw() -> void:
		receiver._draw_receivers(self, tiles, layer)


func _init() -> void:
	show_behind_parent = true
	var shader := ShaderMaterial.new()
	shader.shader = SHADER
	material = shader
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	masker.include_cached_regions = true
	# The 64-pixel receiver and its small fixtures fit inside the 128-pixel
	# mask window. Tall buildings outside it cannot cover any sampled pixel.
	masker.clip_fixture_masks = true
	add_child(masker)
	masker.hide()
	fixtures.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var fixture_material := ShaderMaterial.new()
	fixture_material.shader = FIXTURE_SHADER
	fixtures.material = fixture_material
	add_child(fixtures)
	fixtures.draw.connect(_draw_fixtures)
	fixtures.add_child(signals)
	signals.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	signals.use_parent_material = true
	signals.draw.connect(_draw_signals)


func reset() -> void:
	_edited_tiles.clear()
	_edited_keys.clear()
	_edit_cursor = 0
	_clear_draw_batches()
	_receiver_grid = null
	_receiver_keys.clear()
	_receiver_changes.clear()
	_delta_keys.clear()
	_delta_grid = null
	_receiver_grid_dirty = true
	fixture_points.clear()
	collection_active = false
	_collection_indices.clear()
	_collection_points.clear()
	_collection_tiles.clear()
	discovery_started = false
	discovery_active = false
	discovery_indices.clear()
	discovered.clear()
	unseen.clear()
	fade_revision = -1
	cache.clear()
	texture_users.clear()
	texture_bytes = 0
	dirty.clear()
	last_used.clear()
	geometry.clear()
	roads.roads.clear()
	masker._occluders.clear()
	masker._occluder_bounds.clear()
	visible_tiles.clear()
	visible_keys.clear()
	pending.clear()
	queued.clear()
	signal_tiles.clear()
	templates.clear()
	signature.clear()
	bounds = Rect2i()
	cursor = 0
	queue_redraw()
	fixtures.queue_redraw()
	signals.queue_redraw()


func sync(app: CityApplication, strength: float, elapsed := 0.0, prepare := false, budget_usec := 4000, background := false) -> void:
	var started := Time.get_ticks_usec()
	# Preload and the visible view can share this receiver. Hiding it even
	# briefly would invalidate every retained drawing group before each draw.
	if not background:
		visible = strength > 0.001 and app.view_state.surface_visibility.networks and app.view_state.surface_visibility.buildings
	if not visible and not prepare:
		return
	var previous_second := floori(clock)
	clock = fposmod(clock + maxf(elapsed, 0.0), 14.0)
	if floori(clock) != previous_second:
		signals.queue_redraw()
		for batch in _draw_batches:
			batch[2].queue_redraw()
	if not background:
		fixtures.modulate.a = smoothstep(0.0, 0.25, strength)
	var map := app.map_view
	var city := app.document_state.city
	fade_edge = city.map_size
	fade_rotation = city.compass_rotation()
	if not background:
		sync_fade_clock()
	# Source publications and traffic repaints do not change world coordinates.
	# visual_revision also changes when decorative traffic switches at 25/50%.
	# It must not discard completed receivers. Foreground publications refresh
	# affected masks in place; replacement artwork still changes archive identity.
	var archive := app.static_render.original_archive_for_view(app.static_render.city_view_size())
	var revision := [city.document.get_instance_id(), city.map_size,
		app.static_render.city_view_size(), city.compass_rotation(), city.visible_altitude_levels,
		archive.get_instance_id() if archive != null else 0]
	if signature != revision:
		reset()
		signature = revision
		# Street furniture always uses the native pixel raster, including RS and
		# mixed archives whose editable RGBA artwork lives in high_resolution.
		roads.set_raster_scale(1)
		(material as ShaderMaterial).set_shader_parameter("edge_softness", 0.0)
	var changed := roads.sync_geometry(city)
	var shape := [app.view_state.surface_visibility.duplicate()]
	if roads.geometry_reset or geometry != shape:
		_edited_tiles.clear()
		_edited_keys.clear()
		_edit_cursor = 0
		fixture_points.clear()
		collection_active = false
		geometry = shape
		invalidate_all()
		bounds = Rect2i()
		if resident and not prepare_entire_city:
			# Large replacements can exceed the geometry tracker's local delta.
			# Only that reset needs another city-wide discovery pass.
			begin_city_discovery(city)
	elif not changed.is_empty():
		_update_tiles(changed)
		if collection_active:
			collection_active = false
			bounds = Rect2i()
	var next := Rect2i(map.visible_source_rect().grow(BUFFER_MARGIN))
	if prepare_entire_city:
		next = _city_bounds(city)
	# Geometry edits share the receiver budget. Large simulation publications
	# must not recompute hundreds of fixture positions before the clock starts.
	_apply_tile_updates(city, started + mini(750, maxi(0, budget_usec)))
	if not bounds.encloses(next.grow(-BUFFER_MARGIN * 0.5)) or bounds.get_area() > next.get_area() * 2:
		bounds = next
		collection_active = false
		_collect(city, mini(1000, maxi(1, budget_usec / 2)))
	elif collection_active:
		_collect(city, mini(1000, maxi(1, budget_usec / 2)))
	if discovery_active and budget_usec > 0:
		discover_city_step(city, maxi(100, budget_usec / 4))
	var built := 0
	var attempts := 0 if collection_active or budget_usec <= 0 else mini(BUILD_BUDGET, pending.size() - cursor)
	templates.defer_updates = true
	# Refresh in place: an old complete texture remains until its replacement is ready.
	while attempts > 0:
		var tile := pending[cursor]
		cursor += 1
		attempts -= 1
		if not _regions_ready(app, tile):
			pending.append(tile)
			if Time.get_ticks_usec() - started >= budget_usec:
				break
			continue
		queued.erase(tile)
		var occlusion := _occlusion_inputs(app, tile)
		if not cache.has(tile) or cache[tile].get("occlusion") != occlusion:
			_forget_helpers(tile)
			var entry := _build(app, tile)
			entry.occlusion = occlusion
			_store(tile, entry)
			# Finished textures own their output; release temporary masks.
			_forget_helpers(tile)
			built += 1
		dirty.erase(tile)
		if Time.get_ticks_usec() - started > budget_usec:
			break
	# A page may receive several small lights in this portion. Upload the
	# completed pixels once, before any retained draw command samples them.
	templates.flush()
	templates.defer_updates = false
	# Consume the FIFO in place. Copying a several-thousand-element tail
	# after each receiver could take most of the next frame's allowance.
	if cursor == pending.size():
		pending.clear()
		cursor = 0
	elif cursor >= 256 and cursor * 2 >= pending.size():
		pending = pending.slice(cursor)
		cursor = 0
	if built > 0:
		_trim_cache()
		# _store already redraws the affected batch. Its membership only
		# changes on collection or geometry edits, both handled separately.
		if _draw_batches.is_empty():
			queue_redraw()
			fixtures.queue_redraw()
			_refresh_signals()
	if background:
		return
	var scale_value := map.camera._view_scale()
	position = map.camera._draw_offset(scale_value)
	scale = Vector2.ONE * scale_value
	(material as ShaderMaterial).set_shader_parameter("strength", strength)
	start_visible_fades(map.visible_source_rect())


func _city_bounds(city: CityState) -> Rect2i:
	return Rect2i(Vector2i.ZERO, CityIsometricRenderer.output_size_for_view(2, city.map_size)).grow(160)


func _update_tiles(changed: Dictionary[Vector2i, bool]) -> void:
	for tile in changed:
		if cache.has(tile):
			_mark_dirty(tile, true)
		fixture_points.erase(tile)
		if not _edited_keys.has(tile):
			_edited_tiles.append(tile)
			_edited_keys[tile] = true


func _apply_tile_updates(city: CityState, deadline: int) -> void:
	var processed := 0
	while _edit_cursor < _edited_tiles.size():
		var tile := _edited_tiles[_edit_cursor]
		_edit_cursor += 1
		_edited_keys.erase(tile)
		var point := fixture_point(city, tile)
		var has_fixture := point.is_finite()
		var in_view := has_fixture and bounds.has_point(Vector2i(point))
		if in_view and not visible_keys.has(tile):
			visible_tiles.append(tile)
			visible_keys[tile] = true
		elif not in_view and visible_keys.has(tile):
			visible_tiles.erase(tile)
			visible_keys.erase(tile)
		if has_fixture and (resident or in_view):
			last_used[tile] = collection
			if not cache.has(tile) or dirty.has(tile):
				_enqueue(tile)
		processed += 1
		# A small minimum keeps edits progressing when the background allowance
		# is exhausted. Repeated edits coalesce and always read the newest city.
		if processed >= 16 and Time.get_ticks_usec() >= deadline:
			break
	if _edit_cursor == _edited_tiles.size():
		_edited_tiles.clear()
		_edit_cursor = 0
	elif _edit_cursor >= 1024:
		_edited_tiles = _edited_tiles.slice(_edit_cursor)
		_edit_cursor = 0
	if processed > 0:
		queue_redraw()
		fixtures.queue_redraw()
		_refresh_signals()


func _begin_collection(city: CityState) -> void:
	# Keep the complete visible set until its replacement is ready. Signals
	# and fade redraws can run while discovery is spread across frames.
	_collection_tiles.clear()
	var first := Vector2i(city.map_size, city.map_size)
	var last := Vector2i.ZERO
	for corner in [bounds.position, bounds.end, Vector2i(bounds.end.x, bounds.position.y), Vector2i(bounds.position.x, bounds.end.y)]:
		for altitude in [0, 31]:
			var difference: float = (corner.x - 48.0 - city.map_size * 16.0) / 16.0
			var total: float = (corner.y - 520.0 + altitude * 12.0) / 8.0
			var point := Vector2i(floori((total + difference) * 0.5), floori((total - difference) * 0.5))
			first = first.min(point - Vector2i(2, 2))
			last = last.max(point + Vector2i(2, 2))
	first = first.max(Vector2i.ZERO)
	last = last.min(Vector2i.ONE * (city.map_size - 1))
	_collection_indices = CityLifePaths.candidate_indices(city, first, last)
	_collection_cursor = 0
	_collection_points.clear()
	collection_active = true


func _collect(city: CityState, budget_usec := 0) -> void:
	if not collection_active:
		_begin_collection(city)
	var deadline := Time.get_ticks_usec() + budget_usec
	while _collection_cursor < _collection_indices.size():
		var index := _collection_indices[_collection_cursor]
		_collection_cursor += 1
		var tile := Vector2i(index / city.map_size, index % city.map_size)
		# Collect every fixture in this area at every zoom. The cache budget may
		# evict offscreen receivers, but must never change the street layout.
		var point := fixture_point(city, tile)
		if point.is_finite() and bounds.has_point(Vector2i(point)):
			_collection_tiles.append(tile)
			_collection_points[tile] = point
		if budget_usec > 0 and Time.get_ticks_usec() >= deadline:
			return
	collection_active = false
	_collection_indices.clear()
	for tile in visible_tiles:
		if not cache.has(tile):
			last_used.erase(tile)
	visible_tiles.assign(_collection_tiles)
	_collection_tiles.clear()
	visible_keys.clear()
	for tile in visible_tiles:
		visible_keys[tile] = true
	if not resident:
		pending.clear()
		queued.clear()
		cursor = 0
	collection += 1
	for tile in visible_tiles:
		last_used[tile] = collection
	_trim_cache()
	# New visible receivers take priority over the prefetch border.
	var center := Vector2(bounds.get_center())
	visible_tiles.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _collection_points[a].distance_squared_to(center) < _collection_points[b].distance_squared_to(center))
	for tile in visible_tiles:
		if not cache.has(tile) or dirty.has(tile):
			_enqueue(tile)
	queue_redraw()
	fixtures.queue_redraw()
	_refresh_signals()


func _entry_textures(entry: Dictionary) -> Dictionary:
	var result := {}
	for texture: Texture2D in [entry.texture, entry.fixtures]:
		var storage: Texture2D = texture.atlas if texture is AtlasTexture else texture
		result[storage.get_instance_id()] = storage
	for signal_light: Dictionary in entry.signals:
		for texture: Texture2D in signal_light.lenses:
			var storage: Texture2D = texture.atlas if texture is AtlasTexture else texture
			result[storage.get_instance_id()] = storage
	return result


func _store(tile: Vector2i, entry: Dictionary) -> void:
	var moved: bool = not cache.has(tile) or cache[tile].origin != entry.origin
	_release(tile, true)
	cache[tile] = entry
	_redraw_batch(tile)
	if moved:
		_track_receiver(tile, true)
	if fades != null and fades.peek(tile, fade_edge, fade_rotation) == CityLightFade.UNSEEN:
		unseen[tile] = true
		fade_pending = true
	var textures := _entry_textures(entry)
	for id: int in textures:
		if texture_users.has(id):
			texture_users[id].count += 1
		else:
			var texture: Texture2D = textures[id]
			var bytes := texture.get_width() * texture.get_height() * 4
			texture_users[id] = {"count": 1, "bytes": bytes}
			texture_bytes += bytes


func _release(tile: Vector2i, replacing := false) -> void:
	unseen.erase(tile)
	if not cache.has(tile):
		return
	_redraw_batch(tile)
	if not replacing:
		_track_receiver(tile, false)
	for id: int in _entry_textures(cache[tile]):
		if not texture_users.has(id):
			continue
		texture_users[id].count -= 1
		if texture_users[id].count == 0:
			texture_bytes -= int(texture_users[id].bytes)
			texture_users.erase(id)
	cache.erase(tile)


func _trim_cache() -> void:
	if resident:
		return
	if cache.size() <= MAX_CACHED and texture_bytes <= texture_budget:
		return
	# Repeated street patterns share textures. Count their bytes once, rather
	# than discarding thousands of cheap receivers at a fixed 4096-tile limit.
	var retained := cache.keys()
	retained.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return int(last_used.get(a, 0)) < int(last_used.get(b, 0)))
	for tile: Vector2i in retained:
		if cache.size() <= MAX_CACHED and texture_bytes <= texture_budget:
			break
		if visible_keys.has(tile):
			continue
		_release(tile)
		dirty.erase(tile)
		last_used.erase(tile)
		_forget_helpers(tile)


func _enqueue(tile: Vector2i) -> void:
	if (resident or visible_keys.has(tile)) and not queued.has(tile):
		pending.append(tile)
		queued[tile] = true


func _mark_dirty(tile: Vector2i, geometry_changed := false) -> void:
	if geometry_changed and cache.has(tile):
		cache[tile].erase("occlusion")
	dirty[tile] = true
	_enqueue(tile)


func invalidate_all() -> void:
	for tile in cache:
		_mark_dirty(tile, true)


func _track_receiver(tile: Vector2i, present: bool) -> void:
	if _receiver_grid_dirty:
		return
	_receiver_changes[tile] = present
	_delta_grid = null
	_receiver_grid_dirty = _receiver_changes.size() >= RECEIVER_DELTA_LIMIT


func _index_receivers(keys: Array[Vector2i]) -> NativeRectIndex:
	var rectangles := PackedInt32Array()
	rectangles.resize(keys.size() * 4)
	for index in keys.size():
		var origin: Vector2i = cache[keys[index]].origin
		rectangles[index * 4] = origin.x
		rectangles[index * 4 + 1] = origin.y
		rectangles[index * 4 + 2] = 64
		rectangles[index * 4 + 3] = 64
	return NativeRectIndex.build(rectangles, 1, 128)


func invalidate_regions(changes: Array[Rect2i]) -> void:
	if changes.is_empty():
		return
	if _receiver_grid_dirty:
		_receiver_keys.assign(cache.keys())
		_receiver_grid = _index_receivers(_receiver_keys)
		_receiver_changes.clear()
		_delta_keys.clear()
		_delta_grid = null
		_receiver_grid_dirty = false
	elif not _receiver_changes.is_empty() and _delta_grid == null:
		_delta_keys.clear()
		for tile in _receiver_changes:
			if _receiver_changes[tile]:
				_delta_keys.append(tile)
		_delta_grid = _index_receivers(_delta_keys)
	for changed in changes:
		for index in _receiver_grid.candidates(changed):
			var tile := _receiver_keys[index]
			if not _receiver_changes.has(tile) and not dirty.has(tile) and Rect2i(cache[tile].origin, Vector2i(64, 64)).intersects(changed):
				_mark_dirty(tile)
		if _delta_grid != null:
			for index in _delta_grid.candidates(changed):
				var tile := _delta_keys[index]
				if not dirty.has(tile) and Rect2i(cache[tile].origin, Vector2i(64, 64)).intersects(changed):
					_mark_dirty(tile)


func _forget_helpers(tile: Vector2i) -> void:
	for axis in 4:
		var key := Vector3i(tile.x, tile.y, axis)
		roads.roads.erase(key)
		masker._occluders.erase(key)
		masker._occluder_bounds.erase(key)


func _regions_ready(app: CityApplication, tile: Vector2i) -> bool:
	var regions := app.render_caches.region_cache
	if regions == null:
		return true
	var center: Vector2 = fixture_points.get(tile, Vector2.INF)
	if not center.is_finite():
		center = CityLifePaths.point(app.document_state.city, tile, 0, 2, 0.5, false)
	for key in regions._keys_for_bounds(Rect2i(Vector2i(center) - Vector2i(40, 40), Vector2i(80, 80))):
		if not regions.entries.has(key):
			return false
	return true


func _occlusion_inputs(app: CityApplication, tile: Vector2i) -> PackedInt64Array:
	# Region publications also happen after zoom/traffic repaints. Compare the
	# actual silhouettes before rebuilding masks, with exact values rather than
	# a hash. Cover every approach used by the shared foreground-mask helper.
	var city := app.document_state.city
	var area := Rect2i()
	for enter in 4:
		var center := CityLifePaths.point(city, tile, enter, (enter + 2) % 4, 0.5, false)
		var bounds_for_axis := Rect2i(Vector2i(center) - Vector2i(32, 28), Vector2i(64, 48))
		area = area.merge(bounds_for_axis) if area.has_area() else bounds_for_axis
	var regions := app.render_caches.region_cache
	var commands := (regions.occlusion_candidates(area, true) if regions != null
		else app.moving_sprites.static_occlusion_candidates(area))
	var result := PackedInt64Array()
	result.resize(commands.size() * 9)
	var at := 0
	for command in commands:
		result[at] = command.sprite_id
		result[at + 1] = int(command.flip)
		result[at + 2] = command.position.x
		result[at + 3] = command.position.y
		result[at + 4] = command.depth_order
		result[at + 5] = command.train_foreground_reference_sprite_id
		result[at + 6] = command.train_deck_thickness
		result[at + 7] = command.train_deck_reference_sprite_id
		result[at + 8] = int(command.train_foreground_requires_depth)
		at += 9
	return result


func sources(city: CityState, tile: Vector2i) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	# Stable placement, independent of both simulation and cosmetic RNGs.
	for fixture in CityNightFixtures.street_layout(city, tile, int(profiles.street.spacing)):
		var street: Dictionary = profiles.street.duplicate()
		street.enter = fixture.enter
		var center: Vector2 = fixture.get("center", Vector2.ZERO)
		street.offset = center + (Vector2(fixture.offset) - center) * 0.65
		street.position = Vector2(tile) + street.offset
		result.append(street)
	# Only short, street-facing approaches for the explicitly listed shops.
	# No guess at facade height and no illumination across unrelated buildings.
	for direction in 4:
		var neighbor: Vector2i = tile + CityLifePaths.DIRECTIONS[direction]
		if city.index_of(neighbor.x, neighbor.y) < 0:
			continue
		var id := str(city.building_id(neighbor.x, neighbor.y))
		if profiles.entrances.has(id) and city.land_altitude(tile.x, tile.y) == city.land_altitude(neighbor.x, neighbor.y):
			var entrance: Dictionary = profiles.entrances[id].duplicate()
			entrance.offset = Vector2(CityLifePaths.DIRECTIONS[direction]) * 0.32
			entrance.position = Vector2(tile) + entrance.offset
			result.append(entrance)
	return result


func _build(app: CityApplication, tile: Vector2i) -> Dictionary:
	var city := app.document_state.city
	var center := CityLifePaths.point(city, tile, 0, 2, 0.5, false)
	var origin := Vector2i(center) - Vector2i(32, 32)
	var edge := 64 * roads.raster_scale
	var image := Image.create(edge, edge, false, Image.FORMAT_RGBA8)
	var parts := templates.receiver(city, tile, origin, sources(city, tile), roads)
	# Earlier approaches own overlapping pixels, unless their own deck is hidden.
	# Clip each approach before composition to preserve stacked road crossings.
	for index in range(parts.size() - 1, -1, -1):
		var part: Dictionary = parts[index]
		var occluders := CityLifeCanvas.scaled_occluders(masker._candidates(app, tile, part.enter), roads.raster_scale, Rect2i(origin, Vector2i(64, 64)))
		var visible := CityLifeCanvas.visible_sprite(part.image, origin * roads.raster_scale, occluders)
		image.blit_rect_mask(visible, visible, Rect2i(0, 0, edge, edge), Vector2i.ZERO)
	var result := templates.fixtures(app, tile, origin,
		CityNightFixtures.street_layout(city, tile, int(profiles.street.spacing)), masker, roads.raster_scale)
	result.merge({"texture": templates.texture(image), "origin": origin})
	return result


func _draw() -> void:
	if _draw_batches.is_empty():
		_draw_receivers(self, visible_tiles, 0)


func _draw_fixtures() -> void:
	if _draw_batches.is_empty():
		_draw_receivers(fixtures, visible_tiles, 1)


func _draw_receivers(canvas: CanvasItem, tiles: Array[Vector2i], layer: int) -> void:
	for tile in tiles:
		if not cache.has(tile):
			continue
		var entry: Dictionary = cache[tile]
		if layer == 2:
			for signal_light: Dictionary in entry.signals:
				var lens := CityNightFixtures.signal_lens(tile, signal_light.axis, clock)
				canvas.draw_texture_rect(signal_light.lenses[lens], Rect2(signal_light.origin, Vector2(9, 11)), false, _fade_color(tile))
		else:
			var texture: Texture2D = entry.texture if layer == 0 else entry.fixtures
			canvas.draw_texture_rect(texture, Rect2(entry.origin, texture.get_size() / roads.raster_scale), false, _fade_color(tile))


func _clear_draw_batches() -> void:
	for batch in _draw_batches:
		for canvas: DrawBatch in batch:
			canvas.free()
	_draw_batches.clear()
	_batch_tiles.clear()
	_tile_batches.clear()


func _sync_draw_batches() -> bool:
	if visible_tiles.size() < DRAW_BATCH_THRESHOLD:
		if not _draw_batches.is_empty():
			_clear_draw_batches()
			queue_redraw()
			fixtures.queue_redraw()
		return false
	if _batch_tiles == visible_tiles:
		return true
	# Preserve the exact command order, including overlapping receivers.
	# Only the groups touched by a new texture/fade need rebuilding later.
	_tile_batches.clear()
	_batch_tiles.assign(visible_tiles)
	var count := (visible_tiles.size() + DRAW_BATCH_SIZE - 1) / DRAW_BATCH_SIZE
	while _draw_batches.size() > count:
		for canvas: DrawBatch in _draw_batches.pop_back():
			canvas.free()
	while _draw_batches.size() < count:
		var batch: Array = []
		for layer in 3:
			var canvas := DrawBatch.new()
			canvas.receiver = self
			canvas.layer = layer
			canvas.use_parent_material = true
			canvas.show_behind_parent = layer != 2
			(self if layer == 0 else (fixtures if layer == 1 else signals)).add_child(canvas)
			batch.append(canvas)
		_draw_batches.append(batch)
	for index in count:
		var tiles: Array[Vector2i] = visible_tiles.slice(index * DRAW_BATCH_SIZE, (index + 1) * DRAW_BATCH_SIZE)
		for tile in tiles:
			_tile_batches[tile] = index
		for canvas: DrawBatch in _draw_batches[index]:
			canvas.tiles = tiles
			canvas.queue_redraw()
	queue_redraw()
	fixtures.queue_redraw()
	signals.queue_redraw()
	return true


func _redraw_batch(tile: Vector2i) -> void:
	if _tile_batches.has(tile):
		for canvas: DrawBatch in _draw_batches[_tile_batches[tile]]:
			canvas.queue_redraw()


func _refresh_signals() -> void:
	if _sync_draw_batches():
		return
	signal_tiles.clear()
	for tile in visible_tiles:
		if cache.has(tile) and not cache[tile].signals.is_empty():
			signal_tiles.append(tile)
	signals.queue_redraw()


func _draw_signals() -> void:
	if _draw_batches.is_empty():
		_draw_receivers(signals, signal_tiles, 2)


func sync_fade_clock() -> void:
	for shader: ShaderMaterial in [material, fixtures.material]:
		shader.set_shader_parameter("fade_clock", fades.clock if fades != null else -1.0)
		shader.set_shader_parameter("fade_duration", CityLightFade.DURATION)


func _fade_color(tile: Vector2i) -> Color:
	# Commands retain their timestamps. Advancing the fade only updates two
	# uniforms, with no texture rebuild or per-frame redraw of every street.
	return Color(fades.peek(tile, fade_edge, fade_rotation), 1, 1, 1) if fades != null else Color.WHITE


func start_visible_fades(view: Rect2) -> void:
	# Hidden banks and the prefetch border must not consume a light's fade.
	# Only unseen entries need examination; stable frames never redraw lights.
	if fades == null or not is_visible_in_tree() or unseen.is_empty():
		return
	if not fade_pending and fade_view == view and fade_revision == fades.revision:
		return
	fade_view = view
	fade_pending = false
	var started := false
	var batches: Dictionary[int, bool] = {}
	for tile: Vector2i in unseen.keys():
		if fades.peek(tile, fade_edge, fade_rotation) == CityLightFade.UNSEEN:
			if not Rect2(cache[tile].origin, Vector2(64, 64)).intersects(view):
				continue
			fades.birth(tile, fade_edge, fade_rotation)
		unseen.erase(tile)
		if _tile_batches.has(tile):
			batches[_tile_batches[tile]] = true
		started = true
	# Each group owns up to 64 tiles and three retained draw lists. Rebuild
	# each affected list once, with the same per-tile first-visible timestamps.
	for index in batches:
		for canvas: DrawBatch in _draw_batches[index]:
			canvas.queue_redraw()
	if started:
		queue_redraw()
		fixtures.queue_redraw()
		signals.queue_redraw()
	fade_revision = fades.revision


func begin_city_discovery(city: CityState) -> void:
	discovery_started = true
	discovery_indices = CityLifePaths.candidate_indices(city, Vector2i.ZERO, Vector2i.ONE * (city.map_size - 1))
	discovery_cursor = 0
	discovered.clear()
	discovery_active = true


func preparation_scan_progress() -> float:
	var discovery := float(discovery_cursor) / maxi(1, discovery_indices.size()) if discovery_active else 1.0
	var visible_scan := float(_collection_cursor) / maxi(1, _collection_indices.size()) if collection_active else 1.0
	return minf(discovery, visible_scan)


func discover_city_step(city: CityState, budget_usec: int) -> void:
	var deadline := Time.get_ticks_usec() + budget_usec
	while discovery_cursor < discovery_indices.size():
		var index := discovery_indices[discovery_cursor]
		discovery_cursor += 1
		var tile := Vector2i(index / city.map_size, index % city.map_size)
		if fixture_point(city, tile).is_finite():
			discovered.append(tile)
			last_used[tile] = collection
			if not cache.has(tile) or dirty.has(tile):
				_enqueue(tile)
		if Time.get_ticks_usec() >= deadline:
			return
	discovery_active = false
	discovery_indices.clear()


func _has_sources(city: CityState, tile: Vector2i) -> bool:
	# Discovery needs only existence, not allocated copies of every light profile.
	if not CityNightFixtures.street_layout(city, tile, int(profiles.street.spacing)).is_empty():
		return true
	for direction in 4:
		var neighbor: Vector2i = tile + CityLifePaths.DIRECTIONS[direction]
		if city.index_of(neighbor.x, neighbor.y) >= 0 and profiles.entrances.has(str(city.building_id(neighbor.x, neighbor.y))) \
				and city.land_altitude(tile.x, tile.y) == city.land_altitude(neighbor.x, neighbor.y):
			return true
	return false


func fixture_point(city: CityState, tile: Vector2i) -> Vector2:
	if not fixture_points.has(tile):
		var eligible := city.index_of(tile.x, tile.y) >= 0 and CityLifePaths.ports(city, tile) != 0 and city.land_altitude(tile.x, tile.y) < city.visible_altitude_levels and _has_sources(city, tile)
		fixture_points[tile] = CityLifePaths.point(city, tile, 0, 2, 0.5, false) if eligible else Vector2.INF
	return fixture_points[tile]
