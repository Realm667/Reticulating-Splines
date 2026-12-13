class_name CityVisualPreparation
extends RefCounted
## City-owned presentation resources. The simulation and saved document are read-only.
@warning_ignore_start("integer_division")

const VARIANTS := 6
const FULL_CITY_PREPARATION_EDGE := 128
const RETAINED_GPU_LIMIT := 1024 * 1024 * 1024
const GRAPHICS_FRACTION := 0.8
const LIGHT_SCAN_END := 0.9
var work_budget := VisualWorkBudget.new()
var app: CityApplication
var banks: Array[CityRegionCache] = []
var archives: Array[Sc2SpriteArchive] = []
var busy := false
var ready := false
var preparing_view := -1
var preparing_traffic := -1
var layout: Array = []
var stage := 0
var stages: Array[int] = []
var prepared_light_views: Dictionary[int, bool] = {}
var background_cursor := 0
var completed := 0
var total := 0
var failure := ""
var progress := 0.0
var lighting_started := false
var _stage_started_ms := 0
var preparing_lights: Array[Vector2i] = []
var _next_light_progress_ms := 0
var _deferred_light_frames := 0
var light_rescan: Dictionary[int, bool] = {}
var evicted_banks: Dictionary[int, bool] = {}
var bank_visits: Dictionary[int, int] = {}
var visit_serial := 0
var trim_frames := 0
var _draw_warmup: SubViewport
var _warmed_layouts: Dictionary[int, Array] = {}
var direction := -1
var directions: Dictionary[int, Direction] = {}
var _visited := 0
var _turn_job: CityRenderTask
var _turn_cache: CityRegionCache
var _turn_followup: CityRegionCache
var _turn_attempts := 0
var _preview_memory_low := false
var _retained_bytes := 0
var _water_previews: Array[WeakRef] = []
var _preview_bytes := 0


class Direction extends RefCounted:
	var visited := false
	var banks: Array[CityRegionCache] = []
	var lights: Dictionary[int, CityNightGround] = {}
	var prepared_lights: Dictionary[int, bool] = {}
	var light_rescan: Dictionary[int, bool] = {}
	var evicted: Dictionary[int, bool] = {}
	var visits: Dictionary[int, int] = {}


func _init(application: CityApplication) -> void:
	app = application


func reset() -> void:
	if _turn_job != null:
		_turn_job.finish()
		_turn_job = null
	_turn_cache = null
	_turn_followup = null
	_visited = 0
	_turn_attempts = 0
	_preview_memory_low = false
	_retained_bytes = 0
	_water_previews.clear()
	_preview_bytes = 0
	if is_instance_valid(_draw_warmup):
		_draw_warmup.queue_free()
	_draw_warmup = null
	_warmed_layouts.clear()
	busy = false
	ready = false
	preparing_view = -1
	preparing_traffic = -1
	_stage_started_ms = 0
	if owns(app.render_caches.region_cache):
		app.render_caches.region_cache = null
	for retained: Direction in directions.values():
		for cache in retained.banks:
			cache.close()
		for receiver in retained.lights.values():
			app.visual_environment.night_lighting.release_receiver(receiver)
	for receiver in app.visual_environment.night_lighting.ground_views.values():
		app.visual_environment.night_lighting.release_receiver(receiver)
	app.visual_environment.night_lighting.ground_views = {}
	app.visual_environment.night_lighting.ground = null
	directions.clear()
	direction = -1
	banks = []
	archives.clear()
	stages.clear()
	prepared_light_views.clear()
	light_rescan.clear()
	evicted_banks.clear()
	bank_visits.clear()
	preparing_lights.clear()
	layout.clear()
	if app.city_dialogs != null and app.city_dialogs.visual_preparation_progress != null:
		app.city_dialogs.visual_preparation_progress.hide()


func owns(cache: CityRegionCache) -> bool:
	if cache == null:
		return false
	for retained: Direction in directions.values():
		if cache in retained.banks:
			return true
	return false


func _layout() -> Array:
	var city := app.document_state.city
	return [city.document.get_instance_id(), city.map_size, city.visible_altitude_levels,
		app.asset_state.large_sprites, app.asset_state.small_medium_sprites,
		app.view_state.surface_visibility.duplicate(), app.preferences.city_renderer,
		app.asset_state.large_sprites.visual_nature_enabled, app.asset_state.large_sprites.visual_terrain_enabled,
		app.asset_state.small_medium_sprites.visual_nature_enabled, app.asset_state.small_medium_sprites.visual_terrain_enabled]


func required_variants() -> Array[int]:
	var result: Array[int] = []
	var show_cars: bool = app.preferences.visual_enhancements.life_cars_enabled and app.view_state.surface_visibility.networks
	var sizes := app.preferences.effective_zoom_graphics()
	var overview := app.preferences.effective_overview_graphics()
	for zoom: float in CityMapConstants.ZOOM_LEVELS:
		var view := AppSettingsStore.graphics_size_at_zoom(sizes, roundi(zoom * 100), overview)
		var traffic := int(zoom >= 0.5 and show_cars)
		var index := mini(view, 2) * 2 + traffic
		if index not in result:
			result.append(index)
	result.sort()
	return result


func required_light_views() -> Array[int]:
	var result: Array[int] = []
	var options := app.preferences.visual_enhancements
	var visibility := app.view_state.surface_visibility
	if options.night_ground <= 0.0 or not visibility.networks or not visibility.buildings:
		return result
	var sizes := app.preferences.effective_zoom_graphics()
	var overview := app.preferences.effective_overview_graphics()
	for zoom: float in CityMapConstants.ZOOM_LEVELS:
		if not VisualEnhancementOptions.detail_lights_visible(options, zoom):
			continue
		var view := mini(2, AppSettingsStore.graphics_size_at_zoom(sizes, roundi(zoom * 100), overview))
		if view not in result:
			result.append(view)
	result.sort()
	return result


func _index(view: int) -> int:
	# Zoom callbacks run before the figure controller updates the original
	# archives. Select the current view directly, never last frame's traffic.
	var traffic := preparing_traffic if preparing_traffic >= 0 else int(app.city_life.individual_cars_visible())
	return view * 2 + traffic


func archive_for_view(view: int) -> Sc2SpriteArchive:
	return archives[_index(view)] if archives.size() == VARIANTS and (ready or busy) else null


func selected_cache(view: int) -> CityRegionCache:
	var index := _index(view)
	visit_serial += 1
	bank_visits[index] = visit_serial
	evicted_banks.erase(index)
	return banks[index]


func begin() -> void:
	# Initialize presentation clocks while the previous render source is still
	# attached. A detached regional source must never enter the whole-image path.
	app.visual_environment.process(0.0)
	reset()
	layout = _layout()
	failure = ""
	stage = 0
	completed = 0
	progress = 0.0
	lighting_started = false
	stages = required_variants()
	total = stages.size()
	for index in VARIANTS:
		var view := index / 2
		var original := app.static_render.original_archive_for_view(view)
		var archive := Sc2SpriteArchive.new()
		# Share immutable decoded art; only the decorative traffic switch differs.
		archive.high_resolution = original.high_resolution
		archive.visual_registration = original.visual_registration
		archive.parcel_styles = original.parcel_styles
		archive.entries = original.entries
		archive.entries_by_id = original.entries_by_id
		archive.building_variants = original.building_variants
		archive.building_mix_seed = original.building_mix_seed
		archive.abandoned_percent = original.abandoned_percent
		archive.building_original_weight = original.building_original_weight
		archive.visual_emission = original.visual_emission
		archive.visual_emission_artwork = original.visual_emission_artwork
		archive.visual_seasons = original.visual_seasons
		archive.visual_season_artwork = original.visual_season_artwork
		archive.visual_nature = original.visual_nature
		archive.visual_nature_masks = original.visual_nature_masks
		archive.visual_nature_enabled = original.visual_nature_enabled
		archive.visual_biome = original.visual_biome
		archive.visual_tree_shadows_enabled = original.visual_tree_shadows_enabled
		archive.visual_terrain_enabled = original.visual_terrain_enabled
		archive.visual_revision = original.visual_revision
		archive.water_reflections = original.water_reflections
		archive.water_indices = original.water_indices
		archive.redraw_small_highway_ground = original.redraw_small_highway_ground
		archive.draw_building_ground = original.draw_building_ground
		archive.visual_city_life_traffic = index % 2 == 1
		archives.append(archive)
	select_direction()
	# The visible renderer and the preloader own the same resources immediately.
	app.map_render.refresh_map(false)
	_progress(0.0, "")


func _new_direction() -> Direction:
	var retained := Direction.new()
	for index in VARIANTS:
		var cache := CityRegionCache.new()
		cache.gpu_enabled = CityRegionCache.gpu_supported(app.preferences.city_renderer)
		cache.resident = true
		cache.background_preparation = true
		cache.work_budget = work_budget
		retained.banks.append(cache)
	return retained


func select_direction() -> void:
	# Called before any map refresh can configure the old direction with rotated
	# tiles. Each bank keeps its owned before-image and native atlas context.
	if app.document_state.city == null or archives.size() != VARIANTS:
		return
	var next := app.document_state.city.compass_rotation()
	if next == direction or layout != _layout():
		return
	if owns(app.render_caches.region_cache):
		app.render_caches.region_cache = null
	var lighting := app.visual_environment.night_lighting
	if lighting.ground != null:
		lighting.ground.hide()
	lighting.ground = null
	if not directions.has(next):
		directions[next] = _new_direction()
	direction = next
	var selected := directions[next]
	if not selected.visited:
		selected.visited = true
		_visited += 1
	if _turn_cache != null and _turn_cache in selected.banks:
		for cache: CityRegionCache in [_turn_cache, _turn_followup]:
			if cache != null:
				cache.prepare_entire_city = false
				cache._viewport_valid = false
		_turn_cache = null
		_turn_followup = null
	banks = selected.banks
	prepared_light_views = selected.prepared_lights
	light_rescan = selected.light_rescan
	evicted_banks = selected.evicted
	bank_visits = selected.visits
	lighting.ground_views = selected.lights
	stages = _preparation_variants()
	stage = 0
	completed = 0
	total = stages.size()
	progress = 0.0
	lighting_started = false
	_stage_started_ms = 0
	preparing_lights.clear()
	ready = true
	var light_views := required_light_views()
	for index in stages:
		ready = ready and banks[index].prefetch_ready() and (index / 2 not in light_views or prepared_light_views.has(index / 2))
	busy = not ready
	if ready:
		app.city_dialogs.visual_preparation_progress.hide()
	_trim_banks()


func _prepare_whole_city() -> bool:
	return app.document_state.city.map_size <= FULL_CITY_PREPARATION_EDGE


func _preparation_variants() -> Array[int]:
	# A regional switch only needs the selected view before play can resume.
	# Other zoom/traffic banks keep their normal on-demand preparation path.
	if app.regions != null and app.regions.active():
		return [_index(app.static_render.city_view_size())]
	# Warm all zoom sizes on first entry. Once directions compete for memory,
	# do not evict a visited direction to speculate on unvisited zoom sizes.
	# Existing sizes remain resident and keep receiving local edits.
	if _visited <= 1:
		return required_variants()
	return [_index(app.static_render.city_view_size())]


func _select_variants() -> void:
	if banks.size() != VARIANTS:
		return
	var required := _preparation_variants()
	var missing_lights := false
	if not busy:
		var light_views := required_light_views()
		for index in required:
			missing_lights = missing_lights or (index / 2 in light_views and not prepared_light_views.has(index / 2))
	if stages == required and not missing_lights:
		return
	# A zoom mapping or decorative traffic choice selects existing banks. It
	# does not change their pixels, archive identity or in-flight job layout.
	for cache in banks:
		if cache.prepare_entire_city:
			cache.prepare_entire_city = false
			cache._viewport_valid = false
			cache.update_viewport(app.map_view.visible_source_rect())
	stages = required
	stage = 0
	completed = 0
	total = stages.size()
	progress = 0.0
	lighting_started = false
	_stage_started_ms = 0
	preparing_lights.clear()
	ready = false
	busy = true


func _progress(fraction: float, detail: String) -> void:
	progress = maxf(progress, fraction)
	var title := tr("Lighting") if lighting_started else tr("Preparing city graphics…")
	app.city_dialogs.visual_preparation_progress.show_progress(title, detail, progress)


func process() -> bool:
	if is_instance_valid(_draw_warmup) and _draw_warmup.render_target_update_mode == SubViewport.UPDATE_DISABLED:
		# The completed warm draw must not keep evicted region textures alive.
		_draw_warmup.queue_free()
		_draw_warmup = null
	if app.document_state.city == null or app.asset_state.large_sprites == null or app.asset_state.small_medium_sprites == null:
		if not banks.is_empty():
			reset()
		return false
	if app.tool_state.landscape_editor or app.main_menu.visible:
		if busy:
			reset()
		return false
	if layout != _layout():
		begin()
		return false
	select_direction()
	_select_variants()
	trim_frames += 1
	if trim_frames % 120 == 0:
		_trim_banks()
	if not work_budget.available():
		return false
	if not busy:
		if ready:
			_background()
		return false
	# Camera work uses the normal renderer. Do not compete with uncovered areas.
	var active := app.render_caches.region_cache
	if active != null and not active.covered():
		return false
	var previous_view := preparing_view
	var previous_traffic := preparing_traffic
	var index := stages[stage]
	preparing_view = index / 2
	preparing_traffic = index % 2
	app.render_caches.region_cache = banks[index]
	_prepare_step()
	preparing_view = previous_view
	preparing_traffic = previous_traffic
	app.render_caches.region_cache = active
	if active != null:
		active.background_preparation = false
	if not failure.is_empty():
		var message := failure
		var failed_layout := layout
		reset()
		layout = failed_layout
		app.interface.show_error("Visual preparation failed: " + message)
	elif ready:
		app.map_render.refresh_map(false)
		app.city_dialogs.visual_preparation_progress.hide()
	return false


func _prepare_step() -> void:
	var cache := banks[stages[stage]]
	if _stage_started_ms == 0:
		_stage_started_ms = Time.get_ticks_msec()
		print_verbose("City graphics: stage %d/%d started (map %d, renderer %s, graphics %d, traffic %d)" % [
			stage + 1, total, app.document_state.city.map_size, "GPU" if cache.gpu_enabled else "CPU", preparing_view, preparing_traffic])
	_configure(stages[stage])
	if cache.prepare_entire_city != _prepare_whole_city():
		cache.prepare_entire_city = _prepare_whole_city()
		cache._viewport_valid = false
	# Keep actual camera regions first, including when this is the active bank.
	cache.update_viewport(app.map_view.visible_source_rect())
	cache.background_preparation = true
	cache.tick()
	# An edit can arrive while a bank is loading. Publish its changed silhouettes
	# to retained light masks, just as the ordinary visible renderer does.
	if cache.generation > 1 and not cache.lighting_changes.is_empty():
		app.visual_environment.night_lighting.invalidate_regions(cache.lighting_changes)
	if not cache.last_error.is_empty():
		failure = cache.last_error
		return
	var fraction := GRAPHICS_FRACTION * float(cache.entries.size()) / maxi(cache.wanted.size(), 1)
	var view := tr(["Small", "Medium", "Large"][preparing_view])
	var detail := tr("%s: %d / %d areas") % [view, cache.entries.size(), cache.wanted.size()]
	# Ongoing simulation repaints must not starve initial preparation. Every
	# area must exist; newer generations continue through the normal updater.
	if cache.prefetch_covered():
		var needs_lights := preparing_view in required_light_views()
		if needs_lights and not prepared_light_views.has(preparing_view):
			if not work_budget.available():
				# Cache bookkeeping can consume the whole allowance even when
				# every region is present. Permit one receiver after repeated
				# stalls, but never override the upload limit.
				_deferred_light_frames += 1
				if _deferred_light_frames < 4 or work_budget.upload_bytes >= VisualWorkBudget.UPLOAD_LIMIT:
					_progress((stage + GRAPHICS_FRACTION) / total, detail)
					return
			_deferred_light_frames = 0
			var lighting := app.visual_environment.night_lighting
			var ground := lighting.receiver_for_view(preparing_view)
			# Large cities warm the camera and its margin, then expand on demand.
			# Preparing every region/light at every size scales with total map area.
			ground.resident = _prepare_whole_city()
			if not lighting_started:
				print_verbose("City graphics: stage %d/%d started scanning lights" % [stage + 1, total])
				lighting_started = true
			ground.sync(app, 0.0, 0.0, true, maxi(1, work_budget.remaining()), true)
			# The active renderer may already be discovering fixtures for this view.
			if ground.resident and not ground.discovery_started:
				ground.begin_city_discovery(app.document_state.city)
			if ground.discovery_active or ground.collection_active:
				fraction = lerpf(GRAPHICS_FRACTION, LIGHT_SCAN_END, ground.preparation_scan_progress())
				_progress((stage + fraction) / total, tr("Scanning streets…"))
				return
			var targets := ground.discovered if _prepare_whole_city() else ground.visible_tiles
			# While the entire cache is smaller than the target list we know
			# completion is impossible. Sample the progress label at 10 Hz.
			# As soon as completion is possible, verify every target immediately.
			var now := Time.get_ticks_msec()
			if ground.cache.size() < targets.size() and now < _next_light_progress_ms:
				return
			_next_light_progress_ms = now + 100
			preparing_lights.assign(targets)
			var built_lights := 0
			for tile in preparing_lights:
				built_lights += int(ground.cache.has(tile))
			fraction = lerpf(LIGHT_SCAN_END, 1.0, float(built_lights) / maxi(preparing_lights.size(), 1))
			detail = tr("%d / %d streets") % [built_lights, preparing_lights.size()]
			# Dirty existing lights may keep arriving while the city is running.
			# Their refresh must not restart or hold up initial cache completion.
			if built_lights < preparing_lights.size():
				_progress((stage + fraction) / total, detail)
				return
		_prepare_gpu_draw(cache)
		if needs_lights:
			prepared_light_views[preparing_view] = true
		cache.prepare_entire_city = false
		cache._viewport_valid = false
		cache.update_viewport(app.map_view.visible_source_rect())
		# Keep the native geometry/atlas context for later edits and zoom returns.
		cache.background_preparation = true
		print_verbose("City graphics: stage %d/%d finished in %d ms" % [stage + 1, total, Time.get_ticks_msec() - _stage_started_ms])
		_stage_started_ms = 0
		stage += 1
		completed = stage
		lighting_started = false
		preparing_lights.clear()
		detail = ""
		fraction = 0.0
		if stage == total:
			ready = true
			busy = false
	_progress((completed + fraction) / total, detail)


func _prepare_gpu_draw(cache: CityRegionCache) -> void:
	if not cache.gpu_enabled:
		return
	var key := [cache._layout_generation, app.map_view.get_viewport().use_hdr_2d]
	if _warmed_layouts.get(cache.get_instance_id(), []) == key:
		return
	if _draw_warmup == null:
		_draw_warmup = SubViewport.new()
		_draw_warmup.disable_3d = true
		_draw_warmup.size = Vector2i(64, 64)
		_draw_warmup.transparent_bg = true
		_draw_warmup.use_hdr_2d = app.map_view.get_viewport().use_hdr_2d
		_draw_warmup.world_2d = World2D.new()
		app.map_view.add_child(_draw_warmup)
	for child in _draw_warmup.get_children():
		child.free()
	var source := cache.texture()
	var scale := 64.0 / maxf(source.size.x, source.size.y)
	# Uploading an atlas alone does not exercise its draw pipeline. Submit the
	# prepared artwork once off screen, including the night material variant.
	var materials_seen := {}
	for entry in source.meshes:
		var resources := [entry.texture, entry.emission, entry.seasons, entry.texture_pages]
		if materials_seen.has(resources):
			continue
		materials_seen[resources] = true
		# One mesh per atlas/material exercises the same pipeline as every other
		# region. Recreating hundreds of equivalent nodes stalls rotation frames.
		var node := MeshInstance2D.new()
		node.mesh = entry.mesh
		node.texture = entry.texture
		node.position = Vector2(entry.position) * scale
		node.scale = Vector2.ONE * scale * entry.divisor
		node.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var shader := app.map_view.layers.visual_material(entry.emission, entry.seasons, entry.texture_pages).duplicate() as ShaderMaterial
		shader.set_shader_parameter("environment_enabled", true)
		shader.set_shader_parameter("environment_night", 1.0)
		node.material = shader
		_draw_warmup.add_child(node)
	_draw_warmup.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not source.meshes.is_empty():
		_warmed_layouts[cache.get_instance_id()] = key


func _configure(index: int, dirty := Rect2i()) -> void:
	var cache := banks[index]
	var view := index / 2
	var signature := app.static_render.static_signature_for_mode(CityViewMode.Mode.CITY, view)
	signature.append(archives[index].get_instance_id())
	var changed: Array[Rect2i] = []
	var listed := false
	if cache.signature != signature and IsometricStaticVisuals.can_diff_surface(cache.signature, signature):
		listed = ApplicationStaticRender.changed_source_rects(app.document_state.city, cache.source_payloads, archives[index], view, changed)
	var previous_generation := cache.generation
	cache.artwork_palette = app.asset_state.palette if not archives[index].high_resolution.is_empty() else null
	cache.configure(app.document_state.city, app.asset_state.palette_index_encoding, archives[index], signature, view,
		CityViewMode.Mode.CITY, app.view_state.surface_visibility, app.view_state.show_underground_pipes,
		app.view_state.show_underground_subways, dirty, app.view_state.show_underground_water_mains, changed, listed,
		app.view_state.show_underground_tunnels)
	if (ready or busy) and cache.generation != previous_generation:
		light_rescan[view] = true


func refresh(dirty := Rect2i()) -> void:
	var divisor := CityIsometricRenderer.view_configuration(app.static_render.city_view_size()).divisor
	for index in banks.size():
		if evicted_banks.has(index) and banks[index] != app.render_caches.region_cache:
			continue
		if index not in stages and banks[index].entries.is_empty() and banks[index] != app.render_caches.region_cache:
			continue
		var converted := Rect2i(dirty.position * divisor / banks[index].divisor, dirty.size * divisor / banks[index].divisor)
		_configure(index, converted)


func _background() -> void:
	# Visible work has its normal frame budget. One hidden bank catches up per
	# frame, updating only regions whose source tiles changed.
	background_cursor = (background_cursor + 1) % VARIANTS
	if evicted_banks.has(background_cursor):
		return
	var cache := banks[background_cursor]
	if cache == app.render_caches.region_cache:
		# The active lighting layer checks its geometry in the ordinary frame.
		light_rescan.erase(background_cursor / 2)
		return
	if background_cursor not in stages and cache.entries.is_empty():
		return
	# Hidden views keep the same small queues and upload allowance as loading.
	cache.background_preparation = true
	cache.tick()
	if not cache.lighting_changes.is_empty():
		app.visual_environment.night_lighting.invalidate_regions(cache.lighting_changes)
	if not work_budget.available():
		return
	var view := background_cursor / 2
	if not VisualEnhancementOptions.detail_lights_visible(app.preferences.visual_enhancements, app.map_view.zoom_factor):
		return
	var lighting := app.visual_environment.night_lighting
	if not lighting.ground_views.has(view):
		return
	var ground := lighting.ground_views[view]
	if not light_rescan.has(view) and ground.pending.is_empty():
		return
	var previous_cache := app.render_caches.region_cache
	app.render_caches.region_cache = cache
	preparing_view = view
	preparing_traffic = background_cursor % 2
	# Geometry tracking finds local additions/removals, including offscreen
	# streets. Traffic repaint generations must not enumerate the whole city.
	light_rescan.erase(view)
	ground.sync(app, 0.0, 0.0, true, maxi(1, work_budget.remaining()), true)
	preparing_view = -1
	preparing_traffic = -1
	app.render_caches.region_cache = previous_cache


func finish_frame() -> void:
	# Previews are optional. Wait for simulation, actors and visible regions
	# before spending any of this frame's spare time. Keep the byte limit
	# shared with regular uploads and leave headroom for the render thread.
	if (not ready and _turn_cache == null) or app.document_state.city == null or app.main_menu.visible or app.tool_state.landscape_editor:
		return
	if directions.size() == 4 and _turn_job == null and _turn_cache == null and _water_previews.is_empty():
		return
	var now := Time.get_ticks_usec()
	var spare := 14500 - (now - work_budget.frame_started)
	if spare < 350 or work_budget.upload_bytes >= VisualWorkBudget.UPLOAD_LIMIT:
		return
	var previous := work_budget.deadline
	work_budget.deadline = now + mini(2500, spare)
	_prefetch_turn()
	if not _water_previews.is_empty() and work_budget.remaining() >= 500:
		_upload_preview_water()
	work_budget.deadline = previous


static func _rotate_copy(city: CityState, turns: int) -> CityState:
	for step in absi(turns):
		if not CityRotationCommand.apply(city, turns > 0).ok:
			return null
	return city


func _prefetch_turn() -> void:
	# Only maps small enough for whole-city warming may speculate. A single
	# private snapshot uses the regular upload scheduler and eviction limit.
	var start := _turn_job == null and _turn_cache == null
	if start and (directions.size() >= 4 or _turn_attempts >= 3 or _preview_memory_low):
		return
	if not _prepare_whole_city() or not work_budget.available():
		return
	var current := app.render_caches.region_cache
	if current == null or not current.gpu_enabled or not current.resident or not current.covered():
		return
	if _turn_cache != null:
		var cache := _turn_cache
		cache.tick_preview()
		if not cache.gpu_enabled or not cache.last_error.is_empty() or (not cache._gpu_pending() and cache.prefetch_covered()):
			if cache.gpu_enabled and cache.last_error.is_empty() and cache._sprites.water_reflections \
					and cache.display_city != null and _turn_followup != null:
				# Only queue the current zoom's camera rectangle. A later
				# edit or eviction must be able to free the region immediately.
				for key in cache.visible:
					if cache.entries.has(key) and cache.entries[key].water != null:
						_water_previews.append(weakref(cache.entries[key].water))
			cache.prepare_entire_city = false
			cache._viewport_valid = false
			_turn_cache = _turn_followup
			_turn_followup = null
		return
	if _turn_job != null:
		if _turn_job.is_running():
			return
		var preview: CityState = _turn_job.finish()
		_turn_job = null
		if preview == null or directions.has(preview.compass_rotation()):
			return
		var retained := _new_direction()
		var view := app.static_render.city_view_size()
		var index := _index(view)
		directions[preview.compass_rotation()] = retained
		# A private rotation can have the same revision numbers as a later
		# live edit. Force the first selection through the exact payload diff.
		var signature := CityIsometricRenderer.static_visual_signature(preview, view)
		signature.append("preview")
		_turn_cache = _prepare_turn_bank(preview, signature, retained, index)
		# The overview can use the same artwork with baked traffic. Keep
		# separate atlases, and never race two speculative upload streams.
		var alternate := index ^ 1
		# Use the same headroom check for both traffic variants. Otherwise
		# the last direction can be present at 50% but empty at 10%.
		if alternate in required_variants() and _retained_bytes + _preview_bytes < RETAINED_GPU_LIMIT * 0.75:
			_turn_followup = _prepare_turn_bank(preview, signature, retained, alternate)
		return
	if app.coop.active() or (app.regions != null and app.regions.active()) or _retained_bytes + _preview_bytes > RETAINED_GPU_LIMIT * 0.75:
		return
	# Check once per prospective direction, before copying any city data.
	# Unknown physical headroom is a reason to stick to on-demand banks.
	if not _preview_headroom(OS.get_memory_info()):
		_preview_memory_low = true
		return
	for turns: int in [-1, 2, 1]:
		if directions.has(posmod(direction + turns, 4)):
			continue
		var city := app.document_state.city
		var copy := CityState.new()
		copy.document = city.document.duplicate_document(true)
		copy.map_size = city.map_size
		copy.visible_altitude_levels = city.visible_altitude_levels
		city.copy_mirrors_to(copy)
		_turn_attempts += 1
		_turn_job = CityRenderTask.new()
		if _turn_job.start(_rotate_copy.bind(copy, turns)) != OK:
			_turn_job = null
		return


static func _preview_headroom(info: Dictionary) -> bool:
	return int(info.get("free", -1)) >= 2 * RETAINED_GPU_LIMIT


func _upload_preview_water() -> void:
	# A preview never reserves more than a quarter of the atlas cap across
	# the entire session, even if an entry disappears before the turn.
	if _preview_bytes >= RETAINED_GPU_LIMIT / 4 or _retained_bytes + _preview_bytes >= RETAINED_GPU_LIMIT * 0.75:
		_water_previews.clear()
		return
	var region := (_water_previews.back() as WeakRef).get_ref() as WaterReflectionRegion
	if region == null or not region.textures.is_empty():
		_water_previews.pop_back()
		return
	var bytes := 0
	for image: Image in [region.surface, region.reflected, region.emission, region.seasons, region.seabed, region.lights]:
		if image != null:
			bytes += image.get_data_size()
	if work_budget.upload_bytes + bytes > VisualWorkBudget.UPLOAD_LIMIT and work_budget.upload_bytes > 0:
		return
	_water_previews.pop_back()
	if bytes > VisualWorkBudget.UPLOAD_LIMIT or _preview_bytes + bytes > RETAINED_GPU_LIMIT / 4:
		return
	region.upload()
	_preview_bytes += bytes
	work_budget.upload_bytes += bytes


func _prepare_turn_bank(preview: CityState, signature: Array, retained: Direction, index: int) -> CityRegionCache:
	var sprites := archives[index]
	var cache := retained.banks[index]
	cache.artwork_palette = app.asset_state.palette if not sprites.high_resolution.is_empty() else null
	cache.configure(preview, app.asset_state.palette_index_encoding, sprites, signature, index / 2,
		CityViewMode.Mode.CITY, app.view_state.surface_visibility, app.view_state.show_underground_pipes,
		app.view_state.show_underground_subways, Rect2i(), app.view_state.show_underground_water_mains,
		[], false, app.view_state.show_underground_tunnels)
	cache.prepare_entire_city = true
	cache.update_viewport(app.map_view.visible_source_rect())
	return cache


func _trim_banks(limit := RETAINED_GPU_LIMIT) -> void:
	_trim_lights()
	var bytes := 0
	var ranked: Array[Dictionary] = []
	var current := _index(app.static_render.city_view_size()) if not banks.is_empty() else -1
	for retained: Direction in directions.values():
		for index in retained.banks.size():
			var cache := retained.banks[index]
			var cost := _retained_graphics_bytes(cache)
			bytes += cost
			var selected := current >= 0 and cache == banks[current]
			var preparing := busy and stage < stages.size() and cache == banks[stages[stage]]
			if (cost > 0 or not cache.entries.is_empty()) and cache != app.render_caches.region_cache \
					and not selected and not preparing and not cache._gpu_pending():
				ranked.append({"state": retained, "index": index, "cost": cost,
					"visit": retained.visits.get(index, 0) if retained.visited else -1})
	_retained_bytes = bytes
	if bytes <= limit:
		return
	# Growing atlases compete with alternate zoom and traffic layers. Preserve
	# the current view across turns first, then use recency within each class.
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if (a.index == current) != (b.index == current):
			return b.index == current
		return a.visit < b.visit)
	for candidate in ranked:
		if bytes <= limit:
			break
		var retained: Direction = candidate.state
		var index: int = candidate.index
		if _turn_followup == retained.banks[index]:
			_turn_followup = null
		if _turn_cache == retained.banks[index]:
			_turn_cache = _turn_followup
			_turn_followup = null
		bytes -= int(candidate.cost)
		retained.banks[index].close()
		retained.evicted[index] = true
	_retained_bytes = bytes


func _retained_graphics_bytes(cache: CityRegionCache) -> int:
	if cache.gpu_enabled:
		return cache._gpu_atlas_bytes()
	# CPU rendering retains both pixels and their uploaded textures. Count each
	# image conservatively at RGBA size; directions must not bypass the cap.
	var bytes := 0
	for entry in cache.entries.values():
		for image: Image in [entry.image, entry.artwork_image, entry.emission_image, entry.season_image]:
			if image != null:
				bytes += image.get_width() * image.get_height() * 8
	return bytes


func _trim_lights() -> void:
	var bytes := 0
	var ranked: Array[Dictionary] = []
	for rotation in directions:
		var retained := directions[rotation]
		for view in retained.lights:
			var receiver := retained.lights[view]
			bytes += receiver.texture_bytes
			if rotation != direction:
				ranked.append({"state": retained, "view": view,
					"visit": maxi(retained.visits.get(view * 2, 0), retained.visits.get(view * 2 + 1, 0))})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.visit < b.visit)
	for candidate in ranked:
		if bytes <= CityNightGround.MAX_TEXTURE_BYTES:
			break
		var retained: Direction = candidate.state
		var view: int = candidate.view
		bytes -= retained.lights[view].texture_bytes
		retained.lights[view].reset()
		retained.prepared_lights.erase(view)
