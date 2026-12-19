extends Node2D
## Bounded, presentation-only cache. Keys are native raster regions per view.
## The active city and graphics archives never cross the worker boundary.

const Job := preload("res://src/view/environment/building_light_job.gd")
const LIGHT := preload("res://src/view/environment/building_light.gdshader")
const EDGE := 256
const MARGIN := 128
# Two RGBA8 textures per occupied region, at most 64 MiB in total.
const LIMIT := 128
const EMPTY_LIMIT := 1024
const FADE := 0.3

var tiles := {}
var occupied := {}
var signature: Array = []
var archives := {}
var pending: Job
var task := -1
var pending_key: Vector3i
var built := 0
var remaining := 0
var clock := 0.0


func _init() -> void:
	show_behind_parent = true
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func reset() -> void:
	if pending != null:
		pending.cancelled = true
	for item: Dictionary in tiles.values():
		if item.sprite != null:
			item.sprite.hide()
			item.sprite.queue_free()
	tiles.clear()
	occupied.clear()
	archives.clear()
	signature.clear()
	remaining = 0
	hide()


func _exit_tree() -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		pending = null


func _published(area: Rect2i, geometry: bool, view: int, owner: int) -> void:
	if not archives.has(view) or archives[view].owner != owner:
		return
	var divisor: int = archives[view].divisor
	var changed := area.grow(MARGIN)
	if pending != null and pending_key.z == view and _bounds(pending_key, divisor).intersects(changed):
		pending.cancelled = true
	var bank: WeakRef = archives[view].bank
	var cache := bank.get_ref() as CityRegionCache
	for key: Vector3i in tiles:
		if key.z != view or not _bounds(key, divisor).intersects(changed):
			continue
		var item: Dictionary = tiles[key]
		if geometry or cache == null or _power_changed(item.powered, cache.display_city):
			item.dirty = true


static func _power_changed(powered: Dictionary, city: CityState) -> bool:
	if city == null:
		return true
	for index: int in powered:
		if index >= city.tile_flags.size() or (city.tile_flags[index] & Sc2TileFlags.POWERED != 0) != powered[index]:
			return true
	return false


static func _bounds(key: Vector3i, divisor: int) -> Rect2i:
	return Rect2i(key.x * EDGE * divisor, key.y * EDGE * divisor, EDGE * divisor, EDGE * divisor)


func _archive(cache: CityRegionCache, sprites: Sc2SpriteArchive) -> void:
	var view := cache.view_size
	var owner := cache.get_instance_id()
	var version := [owner, cache._layout_generation, sprites.get_instance_id(), sprites.visual_revision]
	if archives.has(view):
		if archives[view].version == version:
			return
		for key: Vector3i in tiles.keys():
			if key.z == view:
				_evict(key)
		if pending != null and pending_key.z == view:
			pending.cancelled = true
	var callback := _published.bind(view, owner)
	if not cache.light_region_published.is_connected(callback):
		cache.light_region_published.connect(callback)
	var originals := sprites.entries_by_id.duplicate()
	originals.merge(sprites.visual_nature, true)
	archives[view] = {"owner": owner, "bank": weakref(cache), "version": version,
		"divisor": cache.divisor, "entries": originals,
		"lights": sprites.visual_emission.duplicate(), "templates": {}}


func _evict(key: Vector3i) -> void:
	var sprite: Sprite2D = tiles[key].sprite
	if sprite != null:
		sprite.hide()
		sprite.queue_free()
	tiles.erase(key)
	occupied.erase(key)


func _accept() -> void:
	if task < 0 or not WorkerThreadPool.is_task_completed(task):
		return
	WorkerThreadPool.wait_for_task_completion(task)
	task = -1
	var job := pending
	pending = null
	if job.cancelled:
		return
	var replacement := tiles.has(pending_key)
	if replacement:
		_evict(pending_key)
	var sprite: Sprite2D
	if job.light != null:
		sprite = Sprite2D.new()
		sprite.centered = false
		sprite.texture = ImageTexture.create_from_image(job.light)
		sprite.position = Vector2(job.rect.position * job.divisor)
		sprite.scale = Vector2.ONE * job.divisor
		var shader := ShaderMaterial.new()
		shader.shader = LIGHT
		shader.set_shader_parameter("response", ImageTexture.create_from_image(job.response))
		sprite.material = shader
		sprite.hide()
		add_child(sprite)
		occupied[pending_key] = true
	tiles[pending_key] = {"sprite": sprite, "powered": job.powered, "dirty": false,
		"birth": clock - FADE if replacement else clock, "used": clock}
	built += 1


func _start(cache: CityRegionCache, key: Vector3i, palette: Sc2Palette, quality: int) -> void:
	var city := cache.display_city
	var archive: Dictionary = archives[key.z]
	var job := Job.new()
	job.rect = Rect2i(key.x * EDGE, key.y * EDGE, EDGE, EDGE)
	job.quality = quality
	job.edge = city.map_size
	job.divisor = cache.divisor
	job.profiles = archive.templates
	job.entries = archive.entries
	job.masks = archive.lights
	job.palette = palette
	job.heights = city.altitude_words
	job.terrain = city.terrain
	job.flags = city.tile_flags
	var area := _bounds(key, cache.divisor).grow(MARGIN)
	# Keep the potentially thousands of allocations and painter-order merge
	# out of the frame. Only copy indices and retain immutable packed records.
	if cache.gpu_enabled:
		for chunk in cache._keys_for_bounds(area):
			var result := cache.entries.get(chunk) as CityGpuRegionResult
			if result != null:
				job.batches.append([result.generation, result.draw_records, result.occlusion_indices(area)])
	else:
		job.commands = cache.occlusion_candidates(area, true)
	pending_key = key
	pending = job
	task = WorkerThreadPool.add_task(job.build, false, "Building light region")


func sync(app: CityApplication, strength: float, quality: int, delta: float, budget: int) -> void:
	clock += delta
	_accept()
	var map := app.map_view
	var cache := app.render_caches.region_cache
	var city := app.document_state.city
	var zoom := map.camera._view_scale() / maxf(0.001, map.map_pixel_ratio)
	visible = strength > 0.001 and zoom > 0.20 and cache != null and cache.display_city != null \
		and city != null and map.city_source != null and app.view_state.surface_visibility.buildings \
		and cache.mode == CityViewMode.Mode.CITY and app.asset_state.palette != null
	if not visible:
		return
	var revision := [city.document.get_instance_id(), city.compass_rotation(), city.visible_altitude_levels, quality]
	if signature != revision:
		reset()
		signature = revision
		show()
	var view := cache.view_size
	var sprites := app.static_render.sprite_archive_for_view(view)
	if sprites == null:
		hide()
		return
	_archive(cache, sprites)
	var factor := map.camera._view_scale()
	position = map.camera._draw_offset(factor)
	scale = Vector2.ONE * factor
	var area := map.camera.visible_source_rect()
	var window := Rect2i(area.position.floor(), area.size.ceil()).grow(1)
	var step := EDGE * cache.divisor
	var ahead := window.grow(96 * cache.divisor)
	# Limit speculative work at extreme viewport sizes. Fade out before
	# visible surfaces alone would exceed the texture budget.
	var extent := Vector2(window.size) / float(step) + Vector2.ONE
	var weight := 1.0 - smoothstep(LIMIT * 0.75, float(LIMIT), extent.x * extent.y)
	if weight <= 0.0:
		hide()
		return
	if weight < 1.0:
		ahead = window
	var wall_strength := smoothstep(0.5, 1.0, zoom) if quality > 0 else 0.0
	modulate.a = strength * weight * smoothstep(0.20, 0.42, zoom)
	for key: Vector3i in occupied:
		var item: Dictionary = tiles[key]
		var draw := key.z == view and _bounds(key, cache.divisor).intersects(window)
		if draw:
			item.used = clock
		var sprite: Sprite2D = item.sprite
		if sprite != null:
			sprite.visible = draw
			if draw:
				sprite.self_modulate = Color(wall_strength, 1, 1, smoothstep(0.0, FADE, clock - item.birth))
	while occupied.size() > LIMIT or tiles.size() - occupied.size() > EMPTY_LIMIT:
		var trim_lit := occupied.size() > LIMIT
		var oldest := Vector3i.ZERO
		var age := INF
		for key: Vector3i in tiles:
			if occupied.has(key) == trim_lit and tiles[key].used < age:
				oldest = key
				age = tiles[key].used
		_evict(oldest)
	if task >= 0 or budget <= 0:
		return
	var best := INF
	var next := Vector3i.ZERO
	remaining = 0
	for y in range(maxi(0, floori(float(ahead.position.y) / step)), mini(ceili(float(cache.native_size.y) / EDGE), ceili(float(ahead.end.y) / step))):
		for x in range(maxi(0, floori(float(ahead.position.x) / step)), mini(ceili(float(cache.native_size.x) / EDGE), ceili(float(ahead.end.x) / step))):
			var key := Vector3i(x, y, view)
			if tiles.has(key) and not tiles[key].dirty:
				tiles[key].used = clock
				continue
			var rect := _bounds(key, cache.divisor)
			var priority := Vector2(rect.get_center()).distance_to(area.get_center())
			if rect.intersects(window):
				remaining += 1
			else:
				priority += 100000.0
			if priority >= best:
				continue
			var ready := true
			for chunk in cache._keys_for_bounds(rect):
				if not cache.entries.has(chunk) or cache.entries[chunk].generation != cache.generation:
					ready = false
					break
			if ready:
				best = priority
				next = key
	if best < INF:
		_start(cache, next, app.asset_state.palette, quality)
