class_name CityLifeHeadlights
extends Node2D
## Stable texture-array slots keep moving headlights in a few GPU draw calls.
@warning_ignore_start("integer_division")

const GROUP_SIZE := 64
const PREPARE_UPLOAD_BYTES := 2 * 1024 * 1024
const STRIDE := 8
const SHADER := preload("res://src/view/city_life/city_life_headlights.gdshader")
const LanePage := preload("res://src/view/city_life/lane_page.gd")
var pages: Array[LanePage] = []
var group_textures: Array[Texture2DArray] = []
var classic_uploads := 0
var classic_upload_bytes := 0
var groups: Array[MultiMeshInstance2D] = []
var textures: Array[Texture2DArray] = []
var buffers: Array[PackedFloat32Array] = []
var bounds: Array[Rect2] = []
var parameters: Array[PackedFloat32Array] = []
var parameter_textures: Array[ImageTexture] = []
var images: Array[Image] = []
var lane_descriptors: Array = []
var _receiver_layouts: Array[PackedVector4Array] = []
var slots: Dictionary[int, int] = {}
var free_slots: Array[int] = []
var night := 0.0
var _interpolation := 1.0
var raster_scale := 1
var previous_world: Dictionary[int, Vector2] = {}
var _pending_images: Dictionary[int, Image] = {}
var _pending_upload := false
var _pending_frame := -1
var _published := false
var _offset := Vector2i.ZERO
var _pending_origin_shift := Vector2.ZERO


func set_interpolation(value: float) -> void:
	if _pending_upload and Engine.get_process_frames() != _pending_frame:
		_flush_uploads()
	# While the new body batch starts at its previous positions, the old
	# headlight batch must finish there, not restart its previous movement.
	var fraction := 1.0 if _pending_upload else value
	if fraction == _interpolation:
		return
	_interpolation = fraction
	for group in groups:
		(group.material as ShaderMaterial).set_shader_parameter("interpolation", fraction)


func set_night(value: float) -> void:
	night = value
	for group in groups:
		(group.material as ShaderMaterial).set_shader_parameter("night", night)


func render(city: CityState, figures: Array, lights: CityLifeLights, offset: Vector2i, lookup: Callable, prepared: Dictionary = {}, defer_upload := false) -> void:
	if _pending_upload:
		_flush_uploads()
	var can_defer := defer_upload
	var previous_offset := _offset
	_offset = offset
	var group_span := _groups_per_page()
	var seen: Dictionary[int, bool] = {}
	for figure: CityLifeController.Figure in figures:
		if not figure.walking:
			seen[figure.id] = true
	for id in slots.keys():
		if not seen.has(id):
			var slot := slots[id]
			slots.erase(id)
			previous_world.erase(id)
			free_slots.append(slot)
			images[slot] = null
			pages[slot / GROUP_SIZE / group_span].change(lane_descriptors[slot], null)
			lane_descriptors[slot] = null
			var group := slot / GROUP_SIZE
			var at := (slot % GROUP_SIZE) * STRIDE
			buffers[group][at] = 0.0
			buffers[group][at + 5] = 0.0
	var grouped: Array[Array] = []
	for figure: CityLifeController.Figure in figures:
		if figure.walking:
			continue
		if not slots.has(figure.id):
			if free_slots.is_empty():
				_add_group()
			slots[figure.id] = free_slots.pop_back()
		var group := slots[figure.id] / GROUP_SIZE
		while grouped.size() <= group:
			grouped.append([])
		grouped[group].append(figure)
		var packed: Variant = prepared.get(figure.id)
		if packed != null and not packed.has("pieces"):
			packed = null
		var old: Variant = lane_descriptors[slots[figure.id]]
		if not is_same(old, packed):
			pages[group / group_span].change(old, packed)
	bounds.fill(Rect2())
	for page in pages:
		page.assign()
	for group in grouped.size():
		var layout := _receiver_layouts[group]
		var layers := PackedInt32Array()
		var poses := PackedVector4Array()
		var deltas := PackedVector2Array()
		var values := parameters[group]
		for figure: CityLifeController.Figure in grouped[group]:
			var surface: Dictionary = prepared[figure.id] if prepared.has(figure.id) else lights.surface(city, figure.tile, figure.enter, figure.direction, lookup, false)
			var slot := slots[figure.id]
			var layer := slot % GROUP_SIZE
			var marker := GROUP_SIZE * 12 + layer * 4
			# Packed receivers are immutable for the life of a descriptor.
			# Classic surfaces may already have been staged by prepare_surface.
			var packed_lane := surface.has("pieces")
			var changed := not packed_lane or not is_same(lane_descriptors[slot], surface)
			if changed:
				var origin: Vector2i = surface.origin
				var world_origin: Vector2 = surface.world_origin
				var crop: Rect2i = surface.draw_rect
				layout[layer * 2] = Vector4(origin.x, origin.y, world_origin.x, world_origin.y)
				layout[layer * 2 + 1] = Vector4(crop.position.x, crop.position.y, crop.size.x, crop.size.y)
			if packed_lane:
				if changed:
					lane_descriptors[slot] = surface
					for road_index in 3:
						var at_lane := marker + road_index * GROUP_SIZE * 4
						values[at_lane] = -1.0
						if road_index < surface.pieces.size():
							var part: Dictionary = surface.pieces[road_index]
							var relative: Vector2i = part.bounds.position - Vector2i(surface.origin) * raster_scale
							var delta_tile: Vector2i = part.tile - Vector2i(surface.world_origin)
							values[at_lane] = pages[group / group_span].slots[part.image]
							values[at_lane+1] = relative.x
							values[at_lane+2] = relative.y
							values[at_lane+3] = (delta_tile.x+3)*8+delta_tile.y+3
			else:
				lane_descriptors[slot] = null
				values[marker] = -2.0
				if images[slot] != surface.image:
					_pending_images[slot] = surface.image
			var world := lights.cached_vehicle_world(city, figure)
			layers.append(layer)
			poses.append(Vector4(world.x, world.y, figure.direction + figure.vehicle_kind * 8, figure.opacity()))
			deltas.append(previous_world.get(figure.id, world) - world)
			previous_world[figure.id] = world
		_receiver_layouts[group] = layout
		var packed := NativeVisualRaster.headlight_layers(layout, layers, poses, deltas, buffers[group], values,
			Vector4i(offset.x, offset.y, raster_scale, GROUP_SIZE))
		buffers[group] = packed[0]
		parameters[group] = packed[1]
		var area := packed[2]
		bounds[group] = Rect2(area[0], area[1], area[2], area[3])
	_pending_upload = true
	_pending_frame = Engine.get_process_frames()
	if can_defer:
		# Keep the complete previous light batch (or initial empty batch) in
		# world space. First-night publication also belongs on the following
		# presentation frame, apart from the body-buffer rebuild.
		_pending_origin_shift = Vector2(previous_offset - offset) * scale
		position += _pending_origin_shift
	else:
		_flush_uploads()


func prepare_surface(figure: CityLifeController.Figure, surface: Dictionary) -> bool:
	# Only use allocated capacity. Normal publication reclaims departed figures.
	if not slots.has(figure.id):
		if free_slots.is_empty():
			return false
		slots[figure.id] = free_slots.pop_back()
	var slot := slots[figure.id]
	if images[slot] != surface.image:
		textures[slot / GROUP_SIZE].update_layer(surface.image, slot % GROUP_SIZE)
		images[slot] = surface.image
		return true
	return false


static func surface_bytes(surface: Dictionary) -> int:
	var image: Image = surface.image
	return image.get_width() * image.get_height() * (16 if image.get_format() == Image.FORMAT_RGBAF else 4)


func _flush_uploads() -> void:
	# Publish the complete batch together. The next presentation frame has no
	# body-buffer rebuild, leaving room for these receiver texture transfers.
	for slot: int in _pending_images:
		classic_uploads += 1
		classic_upload_bytes += _pending_images[slot].get_data_size()
		textures[slot / GROUP_SIZE].update_layer(_pending_images[slot], slot % GROUP_SIZE)
		images[slot] = _pending_images[slot]
	_pending_images.clear()
	for index in groups.size():
		# All quad corners are already known on the CPU. Publishing their bounds
		# with the buffer avoids the renderer's automatic MultiMesh bounds path.
		# Keep the previous bounds intact until this deferred batch is complete.
		var page := pages[index / _groups_per_page()]
		page.publish()
		if group_textures[index] != page.texture:
			(groups[index].material as ShaderMaterial).set_shader_parameter("lane_pixels", page.texture)
			group_textures[index] = page.texture
		groups[index].visible = bounds[index].has_area()
		if not groups[index].visible:
			continue
		var area := bounds[index].grow(1.0)
		groups[index].multimesh.custom_aabb = AABB(Vector3(area.position.x, area.position.y, -1.0), Vector3(area.size.x, area.size.y, 2.0))
		groups[index].multimesh.buffer = buffers[index]
		parameter_textures[index].update(Image.create_from_data(GROUP_SIZE, 6, false, Image.FORMAT_RGBAF, parameters[index].to_byte_array()))
	position -= _pending_origin_shift
	_pending_origin_shift = Vector2.ZERO
	_pending_upload = false
	_published = true


func _add_group() -> void:
	var blank := Image.create(96 * raster_scale, 96 * raster_scale, false, Image.FORMAT_RGBA8 if raster_scale > 1 else Image.FORMAT_RGBAF)
	var layers: Array[Image] = []
	layers.resize(GROUP_SIZE)
	layers.fill(blank)
	var texture := Texture2DArray.new()
	texture.create_from_images(layers)
	var geometry := QuadMesh.new()
	geometry.size = Vector2(96, 96)
	geometry.center_offset = Vector3(48, 48, 0)
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_2D
	multi.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	multi.mesh = geometry
	multi.instance_count = GROUP_SIZE
	var shader := ShaderMaterial.new()
	shader.shader = SHADER
	shader.set_shader_parameter("surfaces", texture)
	shader.set_shader_parameter("interpolation", _interpolation)
	shader.set_shader_parameter("night", night)
	shader.set_shader_parameter("encoded_surfaces", raster_scale > 1)
	var values := PackedFloat32Array()
	values.resize(GROUP_SIZE * 24)
	var parameter_texture := ImageTexture.create_from_image(Image.create_from_data(GROUP_SIZE, 6, false, Image.FORMAT_RGBAF, values.to_byte_array()))
	shader.set_shader_parameter("headlight_data", parameter_texture)
	var group := MultiMeshInstance2D.new()
	group.multimesh = multi
	group.material = shader
	add_child(group)
	var buffer := PackedFloat32Array()
	buffer.resize(GROUP_SIZE * STRIDE)
	buffer.fill(0.0)
	multi.buffer = buffer
	var start := images.size()
	images.resize(start + GROUP_SIZE)
	lane_descriptors.resize(start + GROUP_SIZE)
	var layout := PackedVector4Array()
	layout.resize(GROUP_SIZE * 2)
	_receiver_layouts.append(layout)
	for slot in range(start + GROUP_SIZE - 1, start - 1, -1):
		free_slots.append(slot)
	if groups.is_empty():
		_warm_draw(geometry, shader)
	groups.append(group)
	textures.append(texture)
	buffers.append(buffer)
	bounds.append(Rect2())
	group_textures.append(null)
	if (groups.size() - 1) % _groups_per_page() == 0:
		var page := LanePage.new()
		page.capacity = 3 * GROUP_SIZE * _groups_per_page()
		pages.append(page)
	parameters.append(values)
	parameter_textures.append(parameter_texture)


func _warm_draw(geometry: QuadMesh, material: ShaderMaterial) -> void:
	if not is_inside_tree():
		return
	# Daytime uploads alone leave the instanced headlight shader unused. Draw
	# a small hidden instance once, before the first visible night batch.
	var warm := SubViewport.new()
	warm.disable_3d = true
	warm.size = Vector2i(64, 64)
	warm.transparent_bg = true
	warm.use_hdr_2d = get_viewport().use_hdr_2d
	warm.world_2d = World2D.new()
	warm.render_target_update_mode = SubViewport.UPDATE_ONCE
	get_viewport().add_child(warm)
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_2D
	multi.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(98, 98, 2))
	multi.mesh = geometry
	multi.instance_count = GROUP_SIZE
	multi.set_instance_transform_2d(0, Transform2D.IDENTITY)
	var instance := MultiMeshInstance2D.new()
	instance.multimesh = multi
	instance.scale = Vector2.ONE * 0.5
	var shader := material.duplicate() as ShaderMaterial
	shader.set_shader_parameter("night", 1.0)
	instance.material = shader
	warm.add_child(instance)
	RenderingServer.frame_post_draw.connect(warm.queue_free, CONNECT_ONE_SHOT)

func _groups_per_page() -> int:
	return 8 if raster_scale <= 2 else 2
