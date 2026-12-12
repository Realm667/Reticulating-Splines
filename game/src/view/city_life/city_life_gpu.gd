class_name CityLifeGpu
extends RefCounted
## Persistent source art and cached mask layers; only small instance buffers move.

@warning_ignore_start("integer_division")

const SHADER := preload("res://src/view/city_life/city_life_gpu.gdshader")
const GROUP := 64
const STRIDE := 8
const MASK_LAYERS := 256
const MASK_CAPACITY := MASK_LAYERS * 3
const CELL := Vector2i(32, 16)
var artwork: ImageTexture
var emission: ImageTexture
var rectangles: Dictionary[int, Rect2i] = {}
var groups: Array[MultiMeshInstance2D] = []
var emissions: Array[MultiMeshInstance2D] = []
var buffers: Array[PackedFloat32Array] = []
var data: Array[PackedFloat32Array] = []
var textures: Array[ImageTexture] = []
var masks: Array[Texture2DArray] = []
var identities := PackedInt64Array()
var mask_images: Array = []
var mask_slots: Dictionary[Vector3i, int] = {}
var _next_mask_slot := 0
var cropped: Dictionary[Vector3i, MaskEntry] = {}
var _mask_origins := PackedVector2Array()
var _mask_layers := PackedInt32Array()
var _pose_rows := PackedVector4Array()
var _mask_banks: Dictionary[int, Dictionary] = {}
var _mask_signature: Array = []
var _mask_binding_changed := false
var blank := Image.create(128, 128, false, Image.FORMAT_RGBA8)
var blank_mask := Image.create(128, 128, false, Image.FORMAT_R8)
var blend := 1.0
var _emission_blend := 1.0
var _smooth_movement := true
var _vehicle_emission := false
var origin := Vector2i.ZERO
var upload_bytes := 0
var artwork_scale := 1


func _init() -> void:
	identities.resize(MASK_CAPACITY)


func prepare(sprites: CityLifeSprites, lights: CityLifeLights) -> void:
	if artwork != null:
		return
	artwork_scale = sprites.authored.city_life_scale if sprites.authored != null else 1
	var image := Image.create(1024 * artwork_scale, 512 * artwork_scale, false, Image.FORMAT_RGBA8)
	var lamp_image := Image.create(1024 * artwork_scale, 512 * artwork_scale, false, Image.FORMAT_RGBA8)
	for walking in [false, true]:
		for kind in (1 if walking else 3):
			for variant in (6 if walking else 18):
				for direction in 8:
					for phase in (2 if walking else 1):
						var sprite := sprites.sprite(walking, variant, direction, phase, kind)
						var index := rectangles.size()
						var point := Vector2i(index % 32, index / 32) * CELL * artwork_scale
						var art := _scaled(sprites.master_image(sprite), sprite.get_size() * artwork_scale)
						var rect := Rect2i(point, art.get_size())
						assert(rect.end.y <= image.get_height())
						image.blit_rect(art, Rect2i(Vector2i.ZERO, art.get_size()), point)
						if not walking:
							var light := _scaled(sprites.lamp_image(sprite, lights, kind, direction, true), art.get_size())
							lamp_image.blit_rect(light, Rect2i(Vector2i.ZERO, art.get_size()), point)
						rectangles[sprite.get_instance_id()] = rect
	artwork = ImageTexture.create_from_image(image)
	emission = ImageTexture.create_from_image(lamp_image)


func render(canvas: CityLifeCanvas, entries: Array[Dictionary], masks_prepared := false) -> void:
	origin = canvas.source_bounds.position
	upload_bytes = 0
	var count := entries.size()
	while groups.size() * GROUP < count:
		add_group(canvas)
	if not masks_prepared:
		prepare_masks(canvas, entries)
	if _mask_binding_changed:
		for node in groups + emissions:
			if is_instance_valid(node):
				_apply_mask_pages(node.material as ShaderMaterial)
		_mask_binding_changed = false
	var streams := _instance_streams(entries)
	for index in groups.size():
		var visible_count := clampi(count - index * GROUP, 0, GROUP)
		groups[index].multimesh.visible_instance_count = visible_count
		groups[index].visible = visible_count > 0
		if not groups[index].visible:
			continue
		# Publish bounds with the new local origin. Automatic MultiMesh bounds
		# can remain stale for 2D culling after a zoom or camera-origin change.
		var transforms: PackedFloat32Array = streams[index * 3]
		var parameters: PackedFloat32Array = streams[index * 3 + 1]
		var bounds := streams[index * 3 + 2]
		groups[index].multimesh.custom_aabb = AABB(Vector3(bounds[0], bounds[1], -1.0),
			Vector3(bounds[2] - bounds[0], bounds[3] - bounds[1], 2.0))
		if transforms != buffers[index]:
			groups[index].multimesh.buffer = transforms
			buffers[index] = transforms
			upload_bytes += transforms.size() * 4
		if parameters != data[index]:
			textures[index].update(Image.create_from_data(GROUP, 4, false, Image.FORMAT_RGBAF, parameters.to_byte_array()))
			data[index] = parameters
			upload_bytes += parameters.size() * 4


func _instance_streams(entries: Array[Dictionary]) -> Array[PackedFloat32Array]:
	# Record interpolation only after every mask is ready. Reading and writing
	# typed script fields here avoids five dynamic FFI accesses per figure.
	_pose_rows.resize(entries.size() * 3)
	var row := 0
	for entry in entries:
		var figure: CityLifeController.Figure = entry.figure
		var rect := rectangles[entry.sprite.get_instance_id()]
		var point := figure.position
		var previous := figure.previous_position if figure.has_previous_position else point
		var anchor: Vector2i = entry.origin
		_pose_rows[row] = Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y)
		_pose_rows[row + 1] = Vector4(point.x, point.y, previous.x, previous.y)
		_pose_rows[row + 2] = Vector4(anchor.x, anchor.y, entry.opacity, entry.get("shear", 0.0))
		figure.previous_position = point
		figure.has_previous_position = true
		row += 3
	return NativeVisualRaster.figure_snapshots(_pose_rows, _mask_origins, _mask_layers, origin, artwork_scale, GROUP)


func prepare_masks(canvas: CityLifeCanvas, entries: Array[Dictionary], budget_usec := 0) -> bool:
	_select_mask_bank(canvas._occlusion_signature)
	var count := entries.size()
	# Publish only complete batches. Each retry resolves all entries in the
	# current painter order, including lanes that changed during a cold slice.
	_mask_origins.resize(count)
	_mask_layers.resize(count)
	# Mask addresses belong to world tiles, independently of painter-order groups.
	# Reordering moving figures therefore does not upload unchanged silhouettes.
	var live: Dictionary[Vector3i, bool] = {}
	# The complete live set is needed only when a new tile must evict a slot.
	var eviction_order: Array = []
	var eviction_cursor := 0
	var changed_layers: Dictionary[int, Dictionary] = {}
	var preparation_usec := 0
	var complete := true
	for index in count:
		var prepared := false
		var entry := entries[index]
		var candidates: Array = entry.occluders
		if candidates.is_empty():
			_mask_origins[index] = Vector2.ZERO
			_mask_layers[index] = -1
			continue
		var figure: CityLifeController.Figure = entry.figure
		var key := Vector3i(figure.tile.x, figure.tile.y, figure.enter % 2)
		var version: int = candidates[0].image.get_instance_id()
		var cached: MaskEntry = cropped.get(key)
		if cached != null and cached.version == version and identities[cached.slot] == cached.identity:
			_mask_origins[index] = Vector2(cached.origin)
			_mask_layers[index] = cached.slot
			continue
		var started := Time.get_ticks_usec()
		if cached == null:
			if _next_mask_slot >= MASK_CAPACITY and eviction_order.is_empty():
				for current: Dictionary in entries:
					if current.occluders.is_empty():
						continue
					var occupant: CityLifeController.Figure = current.figure
					live[Vector3i(occupant.tile.x, occupant.tile.y, occupant.enter % 2)] = true
				eviction_order = mask_slots.keys()
			cached = MaskEntry.new()
			if _next_mask_slot == MASK_CAPACITY:
				# Every insertion in this batch is live. Walk the old insertion
				# order once to find the same victims as separate full scans.
				while eviction_cursor < eviction_order.size() and live.has(eviction_order[eviction_cursor]):
					eviction_cursor += 1
				assert(eviction_cursor < eviction_order.size(), "Figure mask working set exceeds its fixed capacity")
				var previous: Vector3i = eviction_order[eviction_cursor]
				eviction_cursor += 1
				cached.slot = mask_slots[previous]
				mask_slots.erase(previous)
				cropped.erase(previous)
				identities[cached.slot] = 0
			else:
				cached.slot = _next_mask_slot
				_next_mask_slot += 1
				identities[cached.slot] = blank_mask.get_instance_id()
			mask_slots[key] = cached.slot
			_ensure_mask_page(cached.slot / MASK_LAYERS)
			cropped[key] = cached
		if cached.version != version:
			prepared = true
			var point: Vector2i = entry.mask_origin if entry.has("mask_origin") else canvas._occluder_bounds.get(key, Rect2i(entry.origin, Vector2i.ONE)).position - Vector2i(32, 32)
			cached.version = version
			cached.image = blank_mask
			if not candidates.is_empty():
				cached.image = _mask_image(candidates, point)
			cached.origin = point
			cached.identity = cached.image.get_instance_id()
		var slot := cached.slot
		_mask_origins[index] = Vector2(cached.origin)
		_mask_layers[index] = slot
		var identity := cached.identity
		var page := slot / MASK_LAYERS
		var layer := slot % MASK_LAYERS
		if identities[slot] != identity:
			prepared = true
			if not changed_layers.has(page):
				changed_layers[page] = {}
			changed_layers[page][layer] = cached.image
			mask_images[page][layer] = cached.image
			identities[slot] = identity
			upload_bytes += 128 * 128
		if prepared:
			preparation_usec += Time.get_ticks_usec() - started
		if prepared and budget_usec > 0 and preparation_usec >= budget_usec:
			complete = index + 1 == count
			break
	for page: int in changed_layers:
		var changed := changed_layers[page]
		if changed.size() >= GROUP:
			var replacement := Texture2DArray.new()
			var images: Array[Image] = mask_images[page]
			replacement.create_from_images(images)
			masks[page] = replacement
			_mask_binding_changed = true
			upload_bytes += (MASK_LAYERS - changed.size()) * 128 * 128
		else:
			for layer: int in changed:
				masks[page].update_layer(changed[layer], layer)
	return complete


func _mask_image(candidates: Array, point: Vector2i) -> Image:
	# The canvas already merges normal silhouettes. Blending that one RGBA
	# image onto transparent RGBA and then discarding RGB repeats the work.
	if candidates.size() == 1:
		var candidate: Dictionary = candidates[0]
		var image: Image = candidate.image
		if image.get_format() == Image.FORMAT_RGBA8:
			if image.is_invisible():
				return blank_mask
			var destination: Vector2i = candidate.origin - point
			var overlap := Rect2i(destination, image.get_size()).intersection(Rect2i(Vector2i.ZERO, blank_mask.get_size()))
			if not overlap.has_area():
				return blank_mask
			var alpha := NativeVisualRaster.alpha_mask(image)
			if destination == Vector2i.ZERO and image.get_size() == blank_mask.get_size():
				return alpha
			var result := blank_mask.duplicate()
			result.blit_rect(alpha, Rect2i(Vector2i.ZERO, alpha.get_size()), destination)
			return result
	var image := blank.duplicate()
	for candidate: Dictionary in candidates:
		image.blend_rect(candidate.image, Rect2i(Vector2i.ZERO, candidate.image.get_size()), candidate.origin - point)
	return blank_mask if image.is_invisible() else NativeVisualRaster.alpha_mask(image)


func _select_mask_bank(signature: Array) -> void:
	if signature == _mask_signature:
		return
	# Three sizes in four directions, each capped at 768 R8 layers (12 MiB).
	# Keep the old draw's bindings until the complete new batch is published.
	if not _mask_signature.is_empty():
		_mask_banks[CityLifeCanvas.occlusion_bank_key(_mask_signature)] = {"signature": _mask_signature, "masks": masks,
			"images": mask_images, "identities": identities, "slots": mask_slots,
			"next": _next_mask_slot, "cropped": cropped}
		if signature[0] != _mask_signature[0]:
			_mask_banks.clear()
	var bank: Dictionary = _mask_banks.get(CityLifeCanvas.occlusion_bank_key(signature), {})
	if not bank.is_empty() and bank.signature == signature:
		masks = bank.masks
		mask_images = bank.images
		identities = bank.identities
		mask_slots = bank.slots
		_next_mask_slot = bank.next
		cropped = bank.cropped
	else:
		masks = []
		mask_images = []
		identities = PackedInt64Array()
		identities.resize(MASK_CAPACITY)
		mask_slots = {}
		_next_mask_slot = 0
		cropped = {}
	_mask_signature = signature
	_mask_binding_changed = true
	_ensure_mask_page(0)


func sync(app: CityApplication, lights: bool, fraction: float) -> void:
	var smooth: bool = app.preferences.visual_enhancements.traffic_vehicles_enabled
	for group in groups:
		var shader := group.material as ShaderMaterial
		app.map_view.layers._apply_environment(shader)
		if lights != _vehicle_emission:
			shader.set_shader_parameter("vehicle_has_emission", lights)
		if fraction != blend:
			shader.set_shader_parameter("interpolation", fraction)
		if smooth != _smooth_movement:
			shader.set_shader_parameter("smooth_movement", smooth)
	if fraction != _emission_blend or smooth != _smooth_movement:
		for copy in emissions:
			var shader := copy.material as ShaderMaterial
			if fraction != _emission_blend:
				shader.set_shader_parameter("interpolation", fraction)
			if smooth != _smooth_movement:
				shader.set_shader_parameter("smooth_movement", smooth)
	blend = fraction
	_emission_blend = fraction
	_smooth_movement = smooth
	_vehicle_emission = lights


func sync_emission(parent: Node2D) -> void:
	parent.position = origin
	if not emissions.is_empty() and not is_instance_valid(emissions[0]):
		emissions.clear()
	while emissions.size() < groups.size():
		var index := emissions.size()
		var copy := MultiMeshInstance2D.new()
		copy.multimesh = groups[index].multimesh
		copy.material = groups[index].material.duplicate()
		(copy.material as ShaderMaterial).set_shader_parameter("emission_only", true)
		(copy.material as ShaderMaterial).set_shader_parameter("interpolation", blend)
		parent.add_child(copy)
		emissions.append(copy)
	for index in emissions.size():
		emissions[index].visible = groups[index].visible
		if _emission_blend != blend:
			(emissions[index].material as ShaderMaterial).set_shader_parameter("interpolation", blend)
	_emission_blend = blend


func add_group(parent: Node2D) -> void:
	var geometry := QuadMesh.new()
	geometry.size = Vector2.ONE
	geometry.center_offset = Vector3(0.5, 0.5, 0)
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_2D
	mesh.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	mesh.mesh = geometry
	mesh.instance_count = GROUP
	buffers.append(PackedFloat32Array())
	var values := PackedFloat32Array()
	values.resize(GROUP * 16)
	data.append(values)
	var texture := ImageTexture.create_from_image(Image.create_from_data(GROUP, 4, false, Image.FORMAT_RGBAF, values.to_byte_array()))
	textures.append(texture)
	_ensure_mask_page(0)
	var shader := ShaderMaterial.new()
	shader.shader = SHADER
	shader.set_shader_parameter("interpolation", blend)
	shader.set_shader_parameter("smooth_movement", _smooth_movement)
	shader.set_shader_parameter("vehicle_has_emission", _vehicle_emission)
	shader.set_shader_parameter("artwork", artwork)
	shader.set_shader_parameter("artwork_scale", float(artwork_scale))
	shader.set_shader_parameter("lamps", emission)
	_apply_mask_pages(shader)
	shader.set_shader_parameter("parameters", texture)
	var node := MultiMeshInstance2D.new()
	node.multimesh = mesh
	node.material = shader
	parent.add_child(node)
	groups.append(node)


func _ensure_mask_page(page: int) -> void:
	while masks.size() <= page:
		var layers: Array[Image] = []
		layers.resize(MASK_LAYERS)
		layers.fill(blank_mask)
		mask_images.append(layers)
		var texture := Texture2DArray.new()
		texture.create_from_images(layers)
		masks.append(texture)
		_mask_binding_changed = true


func _apply_mask_pages(shader: ShaderMaterial) -> void:
	for page in 3:
		shader.set_shader_parameter(["masks", "masks_second", "masks_third"][page], masks[mini(page, masks.size() - 1)])


static func _scaled(image: Image, size: Vector2i) -> Image:
	if image.get_size() == size:
		return image
	var result: Image = image.duplicate()
	result.resize(size.x, size.y, Image.INTERPOLATE_NEAREST)
	return result


class MaskEntry extends RefCounted:
	# World-tile residency survives painter-order changes. Resolve the texture
	# slot and image identity only when that tile's mask actually changes.
	var slot := 0
	var version := -1
	var image: Image
	var origin := Vector2i.ZERO
	var identity := 0
