class_name CityLifeCanvas
extends Node2D
## Sparse artwork atlas. Tiny sprites are masked by cached silhouettes.

@warning_ignore_start("integer_division")

const SHADER := preload("res://src/view/city_life/city_life.gdshader")
const MAX_TEXTURE_EDGE := 4096
var atlas := CityLifeAtlas.new()
var gpu: CityLifeGpu
var gpu_enabled := DisplayServer.get_name() != "headless"
var interpolation := 1.0
var _entries: Array[Dictionary] = []
var _gpu_entries: Dictionary[CityLifeController.Figure, Dictionary] = {}
var _pending_poses: Array = []
var _pose_pool: Array[CityLifeController.Figure] = []
var _pose_owners: Array[CityLifeController.Figure] = []
var _fixed_masks := false
var _pending_view: Array = []
var _pending_bounds := Rect2i()
var _ready_view := []
var perf_fresh := 0
var perf_held := 0
var perf_pubs := 0
var perf_cancels := 0
var perf_slices := 0
var _next_pose := 0
var _pending_receivers: Dictionary[int, Dictionary] = {}
var _sprite_sizes: Dictionary[Image, Vector2i] = {}
var image: Image:
	get: return atlas.image
var texture: ImageTexture:
	get: return gpu.artwork if gpu != null else atlas.texture
var source_bounds := Rect2i()
var lights := CityLifeLights.new()
var emission: Image:
	get: return atlas.emission
var emission_texture: ImageTexture:
	get: return gpu.emission if gpu != null else atlas.emission_texture
var road_layer: Node2D
var _light_night := -1.0
var _light_preparation_cursor := 0
var _light_occluders: Dictionary[Vector3i, Array] = {}
var _occluders: Dictionary[Vector3i, Array] = {}
var _occluder_bounds: Dictionary[Vector3i, Rect2i] = {}
var _occlusion_signature: Array = []
# Three artwork sizes in four directions; source/epoch/layout validate reuse.
var _occlusion_banks: Dictionary[int, Dictionary] = {}
var _visible_regions: Array[Vector2i] = []
var _emission_active := false
var include_cached_regions := false
var clip_fixture_masks := false
const RETIRED_MASK_BYTES := 32 * 1024 * 1024
var _retired_masks: Array[Image] = []
var _retired_mask_bytes := 0
var _retirement_task := -1


func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	show_behind_parent = true
	var shader_material := ShaderMaterial.new()
	shader_material.shader = SHADER
	material = shader_material


func _draw() -> void:
	if gpu == null and texture != null:
		for index in atlas.destinations.size():
			draw_texture_rect_region(texture, atlas.destinations[index], atlas.sources[index])


func render(app: CityApplication, figures: Array, sprites: CityLifeSprites, preparation_budget_usec := 0) -> bool:
	if not gpu_enabled or preparation_budget_usec <= 0:
		discard_pending_poses()
		return _render_poses(app, figures, sprites, preparation_budget_usec)
	var city := app.document_state.city
	var map := app.map_view
	var options := app.preferences.visual_enhancements
	var regions := app.render_caches.region_cache
	var layout: Variant = regions._layout_generation if regions != null else app.render_caches.static_visual_signature
	var lit := app.visual_environment.night > 0.0 and VisualEnhancementOptions.detail_lights_visible(options, map.zoom_factor)
	var view := [city.document, city.compass_rotation(), city.visible_altitude_levels, app.static_render_state.epoch,
		regions, layout, app.static_render.city_view_size(), map.zoom_factor,
		app.asset_state.asset_source, options.life_people_enabled, options.life_cars_enabled,
		app.view_state.show_vehicles, lit, app.tool_state.last_edit_command]
	if view == _ready_view and gpu != null and not has_pending_poses():
		# A cone, deck or sprite may reach the screen before its vehicle does.
		# Receiver images are 96 source pixels square centered on the lane.
		var interest := map.visible_source_rect().grow(128)
		figures.sort_custom(_back_to_front)
		var visible_figures := []
		for actor: CityLifeController.Figure in figures:
			if interest.has_point(actor.position) or (actor.has_previous_position and interest.has_point(actor.previous_position)):
				visible_figures.append(actor)
			else:
				actor.has_previous_position = false
		perf_fresh = visible_figures.size()
		return _render_poses(app, visible_figures, sprites, 0, true)
	_ready_view = []
	var pending := not _pending_poses.is_empty()
	var visible_area := Rect2i(map.visible_source_rect())
	if pending and (_pending_view != view or not _pending_bounds.encloses(visible_area)):
		perf_cancels += 1
		discard_pending_poses()
		pending = false
	if pending:
		# The simulation advances and routes actors in live painter order.
		figures.sort_custom(_back_to_front)
	if _render_poses(app, _pending_poses if pending else figures, sprites, preparation_budget_usec):
		if visible and gpu != null:
			_ready_view = view
		for index in _pose_owners.size():
			var owner := _pose_owners[index]
			owner.previous_position = _pose_pool[index].previous_position
			owner.has_previous_position = _pose_pool[index].has_previous_position
		discard_pending_poses()
		return true
	if not pending:
		# Freeze only after a cold slice. Keep its prepared prefix, including
		# receivers and world-space mask origins, while live actors advance.
		_pending_bounds = visible_area.grow(192)
		_pending_view = view
		var poses: Dictionary[CityLifeController.Figure, CityLifeController.Figure] = {}
		for index in figures.size():
			if index == _pose_pool.size():
				_pose_pool.append(CityLifeController.Figure.new())
			var figure: CityLifeController.Figure = figures[index]
			var pose := _pose_pool[index]
			pose.copy_render_pose(figure)
			_pending_poses.append(pose)
			_pose_owners.append(figure)
			poses[figure] = pose
		for index in _entries.size():
			var entry := _entries[index].duplicate()
			entry.figure = poses[entry.figure]
			_entries[index] = entry
	return false


static func _back_to_front(a: CityLifeController.Figure, b: CityLifeController.Figure) -> bool:
	return a.position.y < b.position.y


func has_pending_poses() -> bool:
	return not _pending_poses.is_empty()


func discard_pending_poses() -> void:
	_next_pose = 0
	_fixed_masks = false
	_pending_receivers.clear()
	_pending_poses.clear()
	_pose_owners.clear()
	_pending_view = []


func _render_poses(app: CityApplication, figures: Array, sprites: CityLifeSprites, preparation_budget_usec: int, ordered := false) -> bool:
	var previous_bounds := source_bounds
	var preparation_usec := 0
	var source_art := app.asset_state.asset_source.assets.visual_artwork if app.asset_state.asset_source != null else null
	var raster_scale := source_art.city_life_scale if source_art != null else 1
	if lights.raster_scale != raster_scale:
		lights.set_raster_scale(raster_scale)
		if road_layer != null:
			road_layer.free()
			road_layer = null
	if sprites.set_artwork(source_art):
		_clear_stamp_sources()
		_sprite_sizes.clear()
		_gpu_entries.clear()
		if gpu != null:
			for node in gpu.groups + gpu.emissions:
				if is_instance_valid(node):
					node.queue_free()
			gpu = null
		atlas = CityLifeAtlas.new()
	var map := app.map_view
	# A prepared snapshot uses one world origin for all of its slices. The
	# apron keeps an ordinary camera pan inside the same prepared image.
	var bounds := Rect2i(map.visible_source_rect()).grow(192 if gpu_enabled and preparation_budget_usec > 0 else 32)
	if has_pending_poses():
		bounds = _pending_bounds
	if not supports_view(map.visible_source_rect()):
		hide()
		return true
	var light_active := app.visual_environment.night > 0.0 and VisualEnhancementOptions.detail_lights_visible(app.preferences.visual_enhancements, map.zoom_factor)
	if road_layer == null:
		road_layer = CityLifeHeadlights.new()
		(road_layer as CityLifeHeadlights).raster_scale = raster_scale
		road_layer.show_behind_parent = true
		add_child(road_layer)
	if light_active != _emission_active:
		_emission_active = light_active
		(material as ShaderMaterial).set_shader_parameter("vehicle_has_emission", light_active)
	source_bounds = bounds
	var city := app.document_state.city
	# Road inclination is also used by unlit vehicles. Reuse it until the
	# shared geometry tracker reports an edit, rotation or replacement city.
	# Region publications also change while panning an unchanged city. Their
	# affected silhouettes are invalidated separately by the map renderer.
	var regions := app.render_caches.region_cache
	var source: RefCounted = regions if regions != null else map.city_source
	# Traffic revisions do not change silhouettes. Region publications report
	# the changed bounds; only a replacement layout needs a complete reset.
	var layout: Variant = regions._layout_generation if regions != null else app.render_caches.static_visual_signature
	var signature := [app.document_state.city.document.get_instance_id(), app.static_render_state.epoch,
		source, app.static_render.city_view_size(), layout, city.compass_rotation()]
	_select_occlusion_bank(signature, raster_scale)
	lights.sync_geometry(city)
	_sync_visible_regions(app.render_caches.region_cache)
	_trim_working_set()
	if _next_pose == 0 and not ordered:
		figures.sort_custom(_back_to_front)
	road_layer.visible = light_active
	if _gpu_entries.size() > CityLifeController.MAX_FIGURES + 64:
		var active: Dictionary[CityLifeController.Figure, bool] = {}
		for figure: CityLifeController.Figure in figures:
			active[figure] = true
		for figure in _gpu_entries.keys():
			if not active.has(figure):
				_gpu_entries.erase(figure)
	if _next_pose == 0:
		_entries.clear()
	var entries := _entries
	var budgeted := preparation_budget_usec > 0
	var sliced := gpu_enabled and budgeted
	var receiver_inputs: Dictionary[int, Dictionary] = {}
	if sliced:
		receiver_inputs = _pending_receivers
	var receiver_bytes := 0
	var light_lookup := func(tile: Vector2i, enter: int) -> Array: return _light_candidates(app, tile, enter)
	for index in range(_next_pose, figures.size()):
		var figure: CityLifeController.Figure = figures[index]
		if sliced:
			_next_pose = index + 1
		var preparation_started := Time.get_ticks_usec() if budgeted else 0
		var cold := budgeted and not _occluders.has(Vector3i(figure.tile.x, figure.tile.y, figure.enter % 2))
		var receivers := lights.prepared_receivers
		var receiver_uploaded := false
		if light_active and not figure.walking:
			if ordered and gpu_enabled:
				receiver_inputs[figure.id] = lights.lane_receivers.surface(city, figure.tile, figure.enter, figure.direction, lights,
					light_lookup)
			else:
				receiver_inputs[figure.id] = lights.surface(city, figure.tile, figure.enter, figure.direction,
					light_lookup, false)
			# Before the first light batch there is no displayed receiver to
			# preserve. Stage its textures alongside bounded CPU preparation,
			# rather than upload every newly prepared surface on publication.
			var headlights := road_layer as CityLifeHeadlights
			if gpu_enabled and preparation_budget_usec > 0 and not headlights._published:
				receiver_uploaded = headlights.prepare_surface(figure, receiver_inputs[figure.id])
				if receiver_uploaded:
					receiver_bytes += CityLifeHeadlights.surface_bytes(receiver_inputs[figure.id])
		var sprite := sprites.sprite(figure.walking, figure.variant, figure.direction, int(figure.distance * 8.0) % 2, figure.vehicle_kind)
		if not _sprite_sizes.has(sprite):
			_sprite_sizes[sprite] = sprite.get_size()
		var size := _sprite_sizes[sprite]
		var origin := Vector2i(figure.position.round()) - Vector2i(size.x / 2, size.y - 1)
		if not source_bounds.intersects(Rect2i(origin, size)):
			if budgeted and (receiver_uploaded or lights.prepared_receivers != receivers):
				preparation_usec += Time.get_ticks_usec() - preparation_started
			if preparation_budget_usec > 0 and (preparation_usec >= preparation_budget_usec or receiver_bytes >= CityLifeHeadlights.PREPARE_UPLOAD_BYTES):
				return _pending_frame(app, previous_bounds)
			continue
		var candidates := _candidates(app, figure.tile, figure.enter)
		var opacity := figure.opacity()
		var shear := 0.0 if figure.walking else lights.cached_sprite_shear(city, figure.tile, figure.enter, figure.exit)
		if gpu_enabled:
			var entry: Dictionary = _gpu_entries.get(figure, {})
			if entry.is_empty():
				entry = {"figure": figure}
				_gpu_entries[figure] = entry
			entry.sprite = sprite
			entry.origin = origin
			entry.occluders = candidates
			entry.mask_origin = _occluder_bounds[Vector3i(figure.tile.x, figure.tile.y, figure.enter % 2)].position - Vector2i(32, 32)
			entry.opacity = opacity
			entry.shear = shear
			entries.append(entry)
		else:
			var mask: Image = sprites.lamp_image(sprite, lights, figure.vehicle_kind, figure.direction) if light_active and not figure.walking else null
			entries.append({"sprite": sprite, "origin": origin, "occluders": candidates, "opacity": opacity, "lamps": mask, "figure": figure, "shear": shear,
				"master": sprites.master_image(sprite), "master_lamps": sprites.lamp_image(sprite, lights, figure.vehicle_kind, figure.direction, true) if mask != null else null})
		if budgeted and (cold or receiver_uploaded or lights.prepared_receivers != receivers):
			preparation_usec += Time.get_ticks_usec() - preparation_started
		if preparation_budget_usec > 0 and (preparation_usec >= preparation_budget_usec or receiver_bytes >= CityLifeHeadlights.PREPARE_UPLOAD_BYTES):
			return _pending_frame(app, previous_bounds)
	# Publish complete batches only; cold inputs and GPU pages are prepared
	# in bounded steps while the previous draw remains available.
	if preparation_budget_usec > 0:
		if gpu_enabled:
			if gpu == null:
				gpu = CityLifeGpu.new()
				gpu.prepare(sprites, lights)
				return _pending_frame(app, previous_bounds)
			if gpu.groups.size() * CityLifeGpu.GROUP < figures.size():
				gpu.add_group(self)
				return _pending_frame(app, previous_bounds)
		if light_active:
			var vehicles := 0
			for figure: CityLifeController.Figure in figures:
				vehicles += int(not figure.walking)
			if (road_layer as CityLifeHeadlights).groups.size() * CityLifeHeadlights.GROUP_SIZE < vehicles:
				(road_layer as CityLifeHeadlights)._add_group()
				return _pending_frame(app, previous_bounds)
	if has_pending_poses() and not _fixed_masks:
		# A region can publish during preparation. The GPU has one layer per
		# lane, so every user must address the same mask and origin.
		var lanes: Dictionary[Vector3i, Dictionary] = {}
		for entry in entries:
			var pose: CityLifeController.Figure = entry.figure
			var lane := Vector3i(pose.tile.x, pose.tile.y, pose.enter % 2)
			if _occluders.has(lane):
				entry.occluders = _occluders[lane]
				entry.mask_origin = _occluder_bounds[lane].position - Vector2i(32, 32)
			elif lanes.has(lane):
				entry.occluders = lanes[lane].occluders
				entry.mask_origin = lanes[lane].mask_origin
			lanes[lane] = entry
		_fixed_masks = true
	if preparation_budget_usec > 0 and gpu_enabled and not gpu.prepare_masks(self, entries, 1500):
		return _pending_frame(app, previous_bounds)
	if light_active:
		(road_layer as CityLifeHeadlights).render(city, figures, lights, source_bounds.position,
			light_lookup, receiver_inputs,
			gpu_enabled and (interpolation < 1.0 or not (road_layer as CityLifeHeadlights)._published) and bool(app.preferences.visual_enhancements.traffic_vehicles_enabled))
	if gpu_enabled:
		if gpu == null:
			gpu = CityLifeGpu.new()
			gpu.prepare(sprites, lights)
		# The budgeted preparation above already validated these exact entries.
		gpu.render(self, entries, preparation_budget_usec > 0)
		perf_pubs += 1
	else:
		atlas.compose(bounds, entries, light_active)
	if light_active and gpu == null:
		(material as ShaderMaterial).set_shader_parameter("vehicle_emission", emission_texture)
	sync_view(app)
	show()
	queue_redraw()
	return true


func _select_occlusion_bank(signature: Array, raster_scale: int) -> void:
	if signature == _occlusion_signature:
		return
	if not _occlusion_signature.is_empty() and signature[0] != _occlusion_signature[0]:
		_occlusion_banks.clear()
	_gpu_entries.clear()
	var view := occlusion_bank_key(signature)
	var bank: Dictionary = _occlusion_banks.get(view, {})
	if bank.is_empty() or bank.signature != signature or bank.lights.raster_scale != raster_scale:
		_occluders = {}
		_occluder_bounds = {}
		_light_occluders = {}
		_visible_regions = []
		lights = CityLifeLights.new()
		lights.set_raster_scale(raster_scale)
		bank = {"signature": signature, "occluders": _occluders, "bounds": _occluder_bounds,
			"light_occluders": _light_occluders, "visible_regions": _visible_regions, "lights": lights}
		_occlusion_banks[view] = bank
	else:
		_occluders = bank.occluders
		_occluder_bounds = bank.bounds
		_light_occluders = bank.light_occluders
		_visible_regions = bank.visible_regions
		lights = bank.lights
	if not _occlusion_signature.is_empty() and (signature[0] != _occlusion_signature[0] or signature[1] != _occlusion_signature[1]):
		_clear_stamp_sources()
	_occlusion_signature = signature


static func occlusion_bank_key(signature: Array) -> int:
	return int(signature[3]) + (int(signature[5]) * 3 if signature.size() > 5 else 0)


func _pending_frame(app: CityApplication, previous_bounds: Rect2i) -> bool:
	perf_slices += 1
	source_bounds = previous_bounds
	interpolation = 1.0
	sync_view(app)
	return false


static func supports_view(bounds: Rect2) -> bool:
	var extent := bounds.size.ceil() + Vector2(64, 64)
	return extent.x > 0.0 and extent.y > 0.0 and extent.x <= MAX_TEXTURE_EDGE and extent.y <= MAX_TEXTURE_EDGE


func sync_view(app: CityApplication) -> void:
	var view_scale := app.map_view.camera._view_scale()
	position = Vector2(source_bounds.position) * view_scale + app.map_view.camera._draw_offset(view_scale)
	scale = Vector2(view_scale, view_scale)
	app.map_view.layers._apply_environment(material as ShaderMaterial)
	if gpu != null:
		gpu.sync(app, _emission_active, interpolation)
	var allowed := VisualEnhancementOptions.detail_lights_visible(app.preferences.visual_enhancements, app.map_view.zoom_factor)
	(material as ShaderMaterial).set_shader_parameter("vehicle_has_emission", allowed and _emission_active)
	if road_layer != null:
		road_layer.visible = allowed and app.visual_environment.night > 0.0
		(road_layer as CityLifeHeadlights).set_interpolation(interpolation if app.preferences.visual_enhancements.traffic_vehicles_enabled else 1.0)
	if road_layer != null and (app.visual_environment.night if allowed else 0.0) != _light_night:
		_light_night = app.visual_environment.night if allowed else 0.0
		(road_layer as CityLifeHeadlights).set_night(_light_night)


func prepare_lights(app: CityApplication, figures: Array, budget_usec := 1500) -> void:
	if not gpu_enabled or road_layer == null or figures.is_empty():
		return
	if not VisualEnhancementOptions.detail_lights_visible(app.preferences.visual_enhancements, app.map_view.zoom_factor):
		return
	var started := Time.get_ticks_usec()
	var city := app.document_state.city
	# Preparation may run before render selects a newly rotated/zoomed bank.
	# Never synchronize the old bank against another coordinate space.
	if _occlusion_signature.is_empty() or _occlusion_signature[0] != city.document.get_instance_id() \
			or _occlusion_signature[1] != app.static_render_state.epoch \
			or _occlusion_signature[3] != app.static_render.city_view_size() \
			or _occlusion_signature[5] != city.compass_rotation():
		return
	lights.sync_geometry(city)
	var headlights := road_layer as CityLifeHeadlights
	var can_upload := app.visual_environment.night <= 0.0 or not headlights._published
	if can_upload:
		var vehicles := 0
		for figure: CityLifeController.Figure in figures:
			vehicles += int(not figure.walking)
		if headlights.groups.size() * CityLifeHeadlights.GROUP_SIZE < vehicles:
			headlights._add_group()
			return
	# Warm cache hits are cheap. Scan far enough to keep up with moving cars,
	# while retaining the time limit and a separate cap on texture transfers.
	var upload_bytes := 0
	# A bounded round-robin visits every figure without repeating an entire
	# warm 600-figure sweep on each intervening interpolation frame.
	for index in mini(figures.size(), 96):
		_light_preparation_cursor %= figures.size()
		var figure: CityLifeController.Figure = figures[_light_preparation_cursor]
		_light_preparation_cursor += 1
		if not figure.walking:
			if not can_upload and not _ready_view.is_empty():
				lights.lane_receivers.surface(city, figure.tile, figure.enter, figure.direction, lights,
					func(tile: Vector2i, enter: int) -> Array: return _light_candidates(app, tile, enter))
			else:
				var road := CityLifeLights.road_key(city, figure.tile, figure.enter)
				var key := Vector4i(road.x, road.y, road.z, figure.direction)
				var surface: Dictionary = lights.surfaces.get(key, {})
				if surface.is_empty():
					surface = lights.surface(city, figure.tile, figure.enter, figure.direction,
						func(tile: Vector2i, enter: int) -> Array: return _light_candidates(app, tile, enter), false)
				# Once visible, warm CPU receivers only. A live GPU slot still belongs
				# to the old published origin until the next complete light batch.
				if can_upload and headlights.prepare_surface(figure, surface):
					upload_bytes += CityLifeHeadlights.surface_bytes(surface)
		if upload_bytes >= CityLifeHeadlights.PREPARE_UPLOAD_BYTES or Time.get_ticks_usec() - started >= budget_usec:
			break


func _candidates(app: CityApplication, tile: Vector2i, enter: int = 0) -> Array:
	var city := app.document_state.city
	var key := Vector3i(tile.x, tile.y, enter % 2)
	if _occluders.has(key):
		return _occluders[key]
	var center := CityLifePaths.point(city, tile, enter, (enter + 2) % 4, 0.5, false)
	var bounds := Rect2i(Vector2i(center) - Vector2i(32, 28), Vector2i(64, 48))
	var view := app.static_render.city_view_size()
	var archive := app.static_render.sprite_archive_for_view(view)
	var divisor := IsometricGeometry.view_configuration(view).divisor
	var depth := (tile.x + tile.y) * city.map_size + tile.y
	var altitude := minf(CityLifePaths.edge_height(city, tile, enter), CityLifePaths.edge_height(city, tile, (enter + 2) % 4))
	var supports := PackedInt32Array()
	var id := city.building_id(tile.x, tile.y)
	var tunnel := id in [BuildingTileIds.TUNNEL_ENTRANCE_1, BuildingTileIds.TUNNEL_ENTRANCE_2]
	var own_structure := tunnel or (id >= BuildingTileIds.SUSPENSION_BRIDGE_1 and id <= BuildingTileIds.RAISING_BRIDGE_CLOSED) \
		or (id >= BuildingTileIds.HIGHWAY_STRAIGHT_1 and id <= BuildingTileIds.HIGHWAY_POWER_CROSSING_2) \
		or (id >= BuildingTileIds.HIGHWAY_SLOPE_1 and id <= BuildingTileIds.REINFORCED_HIGHWAY_BRIDGE)
	var section := CityLifePaths.section_origin(city, tile) if own_structure else tile
	var lower_crossing := id in [BuildingTileIds.HIGHWAY_ROAD_CROSSING_1, BuildingTileIds.HIGHWAY_ROAD_CROSSING_2] \
		and CityLifePaths.edge_height(city, tile, enter) < city.land_altitude(tile.x, tile.y) + 1.0
	var candidates: Array = []
	var regions := app.render_caches.region_cache
	var commands: Array[CityStaticCommand]
	if regions != null:
		if own_structure:
			commands = regions.occlusion_candidates(bounds, include_cached_regions or regions.resident)
		else:
			commands = regions.lane_candidates(bounds,include_cached_regions or regions.resident,depth)
	else:
		commands = app.moving_sprites.static_occlusion_candidates(bounds)
	for command in commands:
		var bridge_id := posmod(command.sprite_id, 500)
		var bridge := bridge_id >= BuildingTileIds.SUSPENSION_BRIDGE_1 and bridge_id <= BuildingTileIds.RAISING_BRIDGE_CLOSED
		if command.depth_order <= depth and not own_structure and not bridge:
			continue
		var deck_reference := command.train_foreground_reference_sprite_id > 0 and command.train_deck_thickness == 0
		var below := false
		if altitude >= 0.0 and (deck_reference or CitySurfaceOcclusion.is_surface(command.sprite_id)):
			below = lights.maximum_surface_height(city, command) <= altitude + 0.00001
			if not below:
				if supports.is_empty():
					supports = lights.ground_supports(city, tile, depth)
				below = supports.has(command.depth_order)
			if below and CitySurfaceOcclusion.is_surface(command.sprite_id):
				continue
		var command_tile := Vector2i(command.depth_order % city.map_size, 0)
		command_tile = Vector2i(int(command.depth_order / city.map_size) - command_tile.x, command_tile.x)
		var own := own_structure and (command_tile == tile or (id >= BuildingTileIds.HIGHWAY_SLOPE_1 \
			and command.sprite_id % 500 == id and CityLifePaths.section_origin(city, command_tile) == section))
		var tower := bridge_id == BuildingTileIds.RAISING_BRIDGE_TOWER
		var axis := 1 if command.flip else 0
		# A tower also covers figures on the neighboring deck segment. Tile
		# painter order alone cannot describe that tall, overhanging silhouette;
		# the adjoining road surfaces, however, stay beneath those figures.
		var bridge_lane := bridge \
			and enter % 2 == axis \
			and (command_tile.y == tile.y if command.flip else command_tile.x == tile.x) \
			and is_equal_approx(CityLifePaths.edge_height(city, command_tile, axis), CityLifePaths.edge_height(city, tile, enter))
		# A diagonal highway is an open deck on pillars. Its multi-tile sprite
		# can sort after the car's supporting tile, but remains beneath it.
		if own and CityLifePaths.diagonal(city, tile):
			continue
		if command.depth_order <= depth and not own and not bridge_lane:
			continue
		var resource := app.moving_sprites.dynamic_sprite_resource(archive, command.sprite_id, command.flip, divisor, 1, true)
		if resource != null:
			var origin := Vector2i(command.position) * divisor
			var mask: Image = resource.image
			if deck_reference and below:
				mask = app.moving_sprites._dynamic_train_foreground_image(archive, command, divisor, mask)
			elif own or bridge_lane:
				if lower_crossing and own:
					mask = app.moving_sprites._dynamic_train_foreground_image(archive, command, divisor, mask)
				elif not tunnel:
					# The deck is beneath the car; its towers and rails remain foreground.
					var forward := Vector2(CityLifePaths.DIRECTIONS[enter])
					var opposite := (enter + 2) % 4
					var a := CityLifeLights._project(city, tile, forward * 0.5, CityLifePaths.edge_height(city, tile, enter))
					var b := CityLifeLights._project(city, tile, -forward * 0.5, CityLifePaths.edge_height(city, tile, opposite))
					var upper := deck_foreground(mask, origin, (a + b) * 0.5, (b.y - a.y) / (b.x - a.x))
					if tower:
						# Preserve the complete tower above the road. Its front pier
						# also extends below it: subtract only the matching deck there.
						var deck_id := command.sprite_id - BuildingTileIds.RAISING_BRIDGE_TOWER + BuildingTileIds.ROAD_BRIDGE
						var deck := app.moving_sprites.dynamic_sprite_resource(archive, deck_id, command.flip, divisor, 1, true)
						if deck != null:
							mask = CityIsometricRenderer.foreground_difference_mask(mask, deck.image)
							mask.blend_rect(upper, Rect2i(Vector2i.ZERO, upper.get_size()), Vector2i.ZERO)
					else:
						mask = upper
			candidates.append({"origin": origin, "image": mask})
	lights.lane_bounds.track(key, bounds, true)
	_occluder_bounds[key] = bounds
	# The figure shader samples exactly this 128-pixel mask. Do not compose
	# complete tall buildings only to crop them again in CityLifeGpu.render().
	var clip := Rect2i(bounds.position - Vector2i(32, 32), Vector2i(128, 128)) if (gpu_enabled and not include_cached_regions) or clip_fixture_masks else Rect2i()
	_occluders[key] = _stamp_occluders(candidates, clip)
	return _occluders[key]


static func _ground_supports(city: CityState, tile: Vector2i, depth: int) -> PackedInt32Array:
	var supports := PackedInt32Array([depth])
	for direction in 4:
		if CityLifePaths.connected(city, tile, direction):
			var neighbor: Vector2i = tile + CityLifePaths.DIRECTIONS[direction]
			supports.append((neighbor.x + neighbor.y) * city.map_size + neighbor.y)
	return CitySurfaceOcclusion.with_ground_neighbors(city, supports)


func _sync_visible_regions(cache: CityRegionCache) -> void:
	if cache == null or cache.resident:
		# Resident-bank queries include hidden regions. Camera visibility cannot
		# change these silhouettes; actual publications invalidate them separately.
		_visible_regions.clear()
		return
	# Queries include visible regions only. Publications report arriving regions;
	# departing regions must also release their cached silhouettes.
	var departed: Array[Rect2i] = []
	for key in _visible_regions:
		if not cache.visible_keys.has(key):
			departed.append(Rect2i(key * cache.region_edge * cache.divisor,
				Vector2i.ONE * cache.region_edge * cache.divisor))
	invalidate_occlusion(departed)
	_visible_regions.assign(cache.visible)


func invalidate_occlusion(changes: Array[Rect2i], source: RefCounted = null) -> void:
	# Region publications describe one source's coordinate space. Other sizes
	# and directions invalidate their own masks when their regions publish edits.
	# Calls without a source retain the full invalidation used by CPU views.
	if source == null or _occlusion_signature.is_empty() or _occlusion_signature[2] == source:
		_invalidate_bank(changes, _occluders, _occluder_bounds, _light_occluders, lights, _retire_masks)
	for bank: Dictionary in _occlusion_banks.values():
		if bank.lights != lights and (source == null or bank.signature[2] == source):
			_invalidate_bank(changes, bank.occluders, bank.bounds, bank.light_occluders, bank.lights, _retire_masks)


static func _invalidate_bank(changes: Array[Rect2i], occluders: Dictionary, bounds: Dictionary,
		light_occluders: Dictionary, receivers: CityLifeLights, retire: Callable) -> void:
	if changes.is_empty() or bounds.is_empty():
		return
	var invalidated := receivers.lane_bounds.intersecting(bounds, changes)
	_discard_lanes(invalidated, occluders, bounds, light_occluders, receivers, retire)


static func _discard_lanes(invalidated: Dictionary, occluders: Dictionary, bounds: Dictionary,
		light_occluders: Dictionary, receivers: CityLifeLights, retire: Callable) -> void:
	for key in invalidated:
		# Remove stale lookup entries immediately; reclaim their image storage
		# in small portions instead of freeing an entire district in this frame.
		retire.call(occluders.get(key, []))
		retire.call(light_occluders.get(key, []))
		retire.call(receivers.visible_roads.get(key, []))
		retire.call(receivers.visible_roads.get(key + Vector3i(0, 0, 2), []))
		receivers.lane_receivers.invalidate(key)
		occluders.erase(key)
		receivers.lane_bounds.track(key, bounds[key], false)
		bounds.erase(key)
		light_occluders.erase(key)
		receivers.visible_roads.erase(key)
		receivers.visible_roads.erase(key + Vector3i(0, 0, 2))
	if invalidated.is_empty():
		return
	for key in receivers.surfaces.keys():
		for dependency in receivers.surfaces[key].occlusion_keys:
			if invalidated.has(dependency):
				retire.call([receivers.surfaces[key]])
				receivers.surfaces.erase(key)
				break


func _retire_masks(parts: Array) -> void:
	for part: Dictionary in parts:
		var image: Image = part.get("image")
		if image == null:
			continue
		var bytes := image.get_data_size()
		# Bound retained CPU storage, including bursts during city edits.
		while not _retired_masks.is_empty() and _retired_mask_bytes + bytes > RETIRED_MASK_BYTES:
			_retired_mask_bytes -= _retired_masks.back().get_data_size()
			_retired_masks.pop_back()
		if bytes <= RETIRED_MASK_BYTES:
			_retired_masks.append(image)
			_retired_mask_bytes += bytes


func release_retired_masks() -> void:
	if _retirement_task >= 0:
		if not WorkerThreadPool.is_task_completed(_retirement_task):
			return
		WorkerThreadPool.wait_for_task_completion(_retirement_task)
		_retirement_task = -1
	if _retired_masks.is_empty():
		return
	# Freeing even one large CPU image can exceed a frame's time allowance.
	# Transfer sole ownership of this container; the worker only drops image
	# references, never mutates pixels, GPU resources, or nodes. At most one
	# 32 MiB batch is in flight, in addition to the bounded pending container.
	var retired := _retired_masks
	_retired_masks = []
	_retired_mask_bytes = 0
	_retirement_task = WorkerThreadPool.add_task(CityLifeCanvas._release_mask_images.bind(retired), false, "Retire city masks")


static func _release_mask_images(retired: Array[Image]) -> void:
	retired.clear()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _retirement_task >= 0:
		# Every pool task must be reaped, including when its canvas is replaced
		# before the next process call. Normal frames only reap completed tasks.
		WorkerThreadPool.wait_for_task_completion(_retirement_task)
		_retirement_task = -1


var _stamp_images := {}
var _stamp_traits := {}

func _clear_stamp_sources() -> void:
	_stamp_images.clear()
	_stamp_traits.clear()

# Cache the mask in local coordinates; publication gives each lane a fresh image identity.
func _stamp_occluders(candidates: Array, clip: Rect2i) -> Array:
	if candidates.is_empty() or not clip.has_area():
		return merged_occluders(candidates, clip)
	var bounds := Rect2i(candidates[0].origin, candidates[0].image.get_size())
	for i in range(1,candidates.size()):
		bounds = bounds.merge(Rect2i(candidates[i].origin,candidates[i].image.get_size()))
	bounds = bounds.intersection(clip)
	if not bounds.has_area():
		return []
	var key := [bounds.size]
	for part: Dictionary in candidates:
		var image: Image = part.image
		if image.get_format() != Image.FORMAT_RGBA8:
			return merged_occluders(candidates,clip)
		if bounds.intersects(Rect2i(part.origin,image.get_size())):
			key.append(image.get_instance_id())
			key.append(Vector2i(part.origin)-bounds.position)
	var mask: Image = _stamp_images.get(key)
	if mask != null:
		return [{"origin":bounds.position,"image":mask.duplicate()}]
	mask = Image.create(bounds.size.x,bounds.size.y,false,Image.FORMAT_RGBA8)
	for part: Dictionary in candidates:
		var image: Image = part.image
		var origin := Vector2i(part.origin)
		var source := Rect2i(bounds.position-origin,bounds.size).intersection(Rect2i(Vector2i.ZERO,image.get_size()))
		if not source.has_area():
			continue
		var id := image.get_instance_id()
		if not _stamp_traits.has(id):
			if _stamp_traits.size() >= 2048:
				for oldest in _stamp_traits:
					_stamp_traits.erase(oldest)
					break
			var alpha := NativeVisualRaster.alpha_mask(image).get_data()
			var solid := alpha.count(255)
			var mode := Image.ALPHA_BLEND
			if solid==alpha.size():
				mode = Image.ALPHA_NONE
			elif solid+alpha.count(0)==alpha.size():
				mode = Image.ALPHA_BIT
			var extent := Rect2i(Vector2i.ZERO,image.get_size()) if mode==Image.ALPHA_BLEND else image.get_used_rect()
			_stamp_traits[id] = [extent,mode]
		var traits: Array = _stamp_traits[id]
		source = source.intersection(traits[0])
		if not source.has_area():
			continue
		var at := origin+source.position-bounds.position
		if traits[1] == Image.ALPHA_NONE:
			mask.blit_rect(image,source,at)
		elif traits[1] == Image.ALPHA_BIT:
			mask.blit_rect_mask(image,image,source,at)
		else:
			mask.blend_rect(image,source,at)
	if _stamp_images.size() >= 256:
		for oldest in _stamp_images:
			_stamp_images.erase(oldest)
			break
	_stamp_images[key] = mask
	return [{"origin":bounds.position,"image":mask.duplicate()}]

static func merged_occluders(candidates: Array, clip := Rect2i()) -> Array:
	if candidates.is_empty() or (candidates.size() == 1 and not clip.has_area()):
		return candidates
	# Keep the complete queried silhouettes, including pixels outside the query
	# rectangle. Cars on slopes and long buses can reach beyond that rectangle.
	var bounds := Rect2i(candidates[0].origin, candidates[0].image.get_size())
	for candidate: Dictionary in candidates:
		bounds = bounds.merge(Rect2i(candidate.origin, candidate.image.get_size()))
	if clip.has_area():
		bounds = bounds.intersection(clip)
	if not bounds.has_area():
		return []
	var mask := Image.create(bounds.size.x, bounds.size.y, false, Image.FORMAT_RGBA8)
	for candidate: Dictionary in candidates:
		mask.blend_rect(candidate.image, Rect2i(Vector2i.ZERO, candidate.image.get_size()), candidate.origin - bounds.position)
	return [{"origin": bounds.position, "image": mask}]


func _light_candidates(app: CityApplication, tile: Vector2i, enter: int) -> Array:
	var key := Vector3i(tile.x, tile.y, enter % 2)
	if _light_occluders.has(key):
		return _light_occluders[key]
	var center := CityLifePaths.point(app.document_state.city, tile, enter, (enter + 2) % 4, 0.5, false)
	var bounds := Rect2i(Vector2i(center) - Vector2i(32, 32), Vector2i(64, 64))
	# _candidates has already merged the silhouettes. Only alpha participates
	# in road masking, so the cropped source can be shared without blending.
	var candidates: Array = []
	for candidate: Dictionary in _candidates(app, tile, enter):
		var pixels: Image = candidate.image
		var overlap := bounds.intersection(Rect2i(candidate.origin, pixels.get_size()))
		if overlap.has_area():
			if overlap.size != pixels.get_size():
				pixels = pixels.get_region(Rect2i(overlap.position - candidate.origin, overlap.size))
			if not pixels.is_invisible():
				candidates.append({"origin": overlap.position, "image": pixels})
	_light_occluders[key] = candidates
	return candidates


static func deck_foreground(source: Image, origin: Vector2i, surface: Vector2, slope: float) -> Image:
	var mask := source.duplicate() as Image
	for x in mask.get_width():
		var cutoff := surface.y + (origin.x + x - surface.x) * slope - 2.0
		for y in mask.get_height():
			if origin.y + y >= cutoff:
				mask.set_pixel(x, y, Color.TRANSPARENT)
	return mask


static func stamp(destination: Image, offset: Vector2i, sprite: Image, origin: Vector2i, occluders: Array,
		opacity: float = 1.0, lamp_destination: Image = null, lamps: Image = null, clip := Rect2i()) -> void:
	if not clip.has_area():
		clip = Rect2i(Vector2i.ZERO, destination.get_size())
	var area := Rect2i(origin - offset, sprite.get_size()).intersection(clip)
	if not area.has_area():
		return
	if opacity == 1.0:
		# Native image blits preserve replacement order and alpha without a
		# GDScript callback for every opaque sprite pixel. Fades keep their exact
		# per-pixel alpha rounding below.
		var visible := visible_sprite(sprite, origin, occluders)
		var rect := Rect2i(area.position - origin + offset, area.size)
		destination.blit_rect_mask(sprite, visible, rect, area.position)
		if lamp_destination != null:
			if lamps == null:
				lamps = Image.create(sprite.get_width(), sprite.get_height(), false, Image.FORMAT_RGBA8)
				lamps.fill(Color.TRANSPARENT)
			lamp_destination.blit_rect_mask(lamps, visible, rect, area.position)
		return
	for y in sprite.get_height():
		for x in sprite.get_width():
			var color := sprite.get_pixel(x, y)
			if color.a == 0.0:
				continue
			var point := origin + Vector2i(x, y)
			var local := point - offset
			if not clip.has_point(local):
				continue
			if not hidden_at(point, occluders):
				color.a *= opacity
				destination.set_pixelv(local, color)
				if lamp_destination != null:
					var lamp := lamps.get_pixel(x, y) if lamps != null else Color.TRANSPARENT
					lamp.a *= opacity
					lamp_destination.set_pixelv(local, lamp)


static func visible_sprite(sprite: Image, origin: Vector2i, occluders: Array) -> Image:
	var visible := sprite
	var bounds := Rect2i(origin, sprite.get_size())
	for occluder: Dictionary in occluders:
		var overlap := bounds.intersection(Rect2i(occluder.origin, occluder.image.get_size()))
		if not overlap.has_area():
			continue
		if visible == sprite:
			visible = sprite.duplicate()
		var mask: Image = occluder.image.get_region(Rect2i(overlap.position - occluder.origin, overlap.size))
		var clear := Image.create(overlap.size.x, overlap.size.y, false, sprite.get_format())
		visible.blit_rect_mask(clear, mask, Rect2i(Vector2i.ZERO, overlap.size), overlap.position - origin)
	return visible


static func scaled_occluders(occluders: Array, raster_scale: int, clip := Rect2i()) -> Array:
	if raster_scale == 1:
		return occluders
	var result: Array = []
	for occluder: Dictionary in occluders:
		var bounds := Rect2i(occluder.origin, occluder.image.get_size())
		var area := bounds.intersection(clip) if clip.has_area() else bounds
		if not area.has_area():
			continue
		# Only enlarge pixels that the light receiver can actually sample.
		# A large foreground building must not allocate its full 4x image here.
		var mask: Image = occluder.image.get_region(Rect2i(area.position - bounds.position, area.size))
		mask.resize(mask.get_width() * raster_scale, mask.get_height() * raster_scale, Image.INTERPOLATE_NEAREST)
		result.append({"image": mask, "origin": area.position * raster_scale})
	return result


static func hidden_at(point: Vector2i, occluders: Array) -> bool:
	for occluder: Dictionary in occluders:
		var mask: Image = occluder.image
		var sample: Vector2i = point - occluder.origin
		if sample.x >= 0 and sample.y >= 0 and sample.x < mask.get_width() and sample.y < mask.get_height() \
				and mask.get_pixel(sample.x, sample.y).a > 0.0:
			return true
	return false


func _trim_working_set() -> void:
	_trim_inactive_banks()
	if _occluders.size() > 4096:
		var discarded := {}
		var keep := source_bounds.grow(96)
		for key in _occluder_bounds:
			if not keep.intersects(_occluder_bounds[key]):
				discarded[key] = true
				if discarded.size() == 64:
					break
		_discard_lanes(discarded, _occluders, _occluder_bounds, _light_occluders, lights, _retire_masks)
	for cache: Dictionary in [lights.roads, lights.visible_roads, lights.vehicle_planes, lights.sprite_shears, _light_occluders]:
		if cache.size() <= 4096:
			continue
		var removed := 0
		for key in cache.keys():
			var road := Vector3i(key.x, key.y, key.z % 2)
			if _occluder_bounds.has(road) and source_bounds.grow(96).intersects(_occluder_bounds[road]):
				continue
			cache.erase(key)
			removed += 1
			if removed >= 64:
				break


func _trim_inactive_banks(budget_bytes := 128 * 1024 * 1024) -> void:
	var retained := 0
	for bank: Dictionary in _occlusion_banks.values():
		if bank.lights != lights:
			var receivers: CityLifeLights = bank.lights
			var bytes := 96 * 96 * receivers.raster_scale * receivers.raster_scale * (16 if receivers.raster_scale == 1 else 4)
			retained += receivers.surfaces.size() * bytes + bank.occluders.size() * 128 * 128 * 4
	var removed := 0
	for bank: Dictionary in _occlusion_banks.values():
		if bank.lights == lights:
			continue
		var receivers: CityLifeLights = bank.lights
		var bytes := 96 * 96 * receivers.raster_scale * receivers.raster_scale * (16 if receivers.raster_scale == 1 else 4)
		for key in receivers.surfaces.keys():
			if retained <= budget_bytes or removed >= 8:
				return
			receivers.surfaces.erase(key)
			retained -= bytes
			removed += 1
		for key in bank.bounds.keys():
			if retained <= budget_bytes or removed >= 8:
				return
			# One invalidation also removes overlapping masks. This key snapshot
			# can therefore contain neighbours already reclaimed above.
			if not bank.bounds.has(key):
				continue
			var changed: Array[Rect2i] = [bank.bounds[key]]
			var previous_count: int = bank.occluders.size()
			_invalidate_bank(changed, bank.occluders, bank.bounds, bank.light_occluders, receivers, _retire_masks)
			retained -= (previous_count - bank.occluders.size()) * 128 * 128 * 4
			removed += 1
