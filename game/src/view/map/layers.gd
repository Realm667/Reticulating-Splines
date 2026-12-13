class_name CityMapLayers
extends CityMapConstants

# Retain one mesh. The budget counts its source vertex and index arrays.
# Driver and resource overhead are separate from this estimate.
const RETAINED_GEOMETRY_BYTES := 64 * 1024 * 1024
const COMPACT_SHADER := preload("res://src/view/map/palette_cycle_compact.gdshader")

# the top of the underwater scale of the height legend
const WATER_SCALE_TOP := 96

var map: CityMapControl
var data_key_position := Vector2.INF
# the price label draws above the network preview layer, not under it
var price_layer: Node2D
# the selection preview, bulldozer and trip routes draw above the map's own commands
var overlay_layer: Control
var _tile_layers: Array[TextureRect] = []
var _mesh_layers: Array[MeshInstance2D] = []
var _mesh_view_scale := -1.0
var _tiled_source: CityMapSource
var base_layer: TextureRect
var _base_material: ShaderMaterial
var dynamic_canvas: CityDynamicSpriteCanvas
var _dynamic_material: ShaderMaterial
var _palette_shader: Shader
# Compatibility must fit the 16-unit OpenGL baseline, including on macOS.
# Eight units are reserved by Godot; cached tables retain every visual feature.
var compact_tables := RenderingServer.get_current_rendering_method() == "gl_compatibility"
var _shader_tables := CityMapShaderTables.new()
var _palette_tables: Texture2D
var _palette_bindings: Array = []
var _foreground_palette_material: ShaderMaterial
var _retained_data_mesh: ArrayMesh
var _retained_data_signature: Array = []
var environment_parameters: Dictionary = {}
var ground_receivers: Array[Node2D] = []
var water_layer: CityWaterLayer
var tree_fade: CityTreeGrowthFade
var _visual_materials: Dictionary = {}
var _environment := CityEnvironmentParameters.new()


func set_environment(parameters: Dictionary) -> void:
	environment_parameters = parameters
	var material_parameters := parameters.duplicate()
	if compact_tables:
		material_parameters.merge(_shader_tables.parameters(parameters), true)
	_environment.update(material_parameters)
	if water_layer != null:
		water_layer.set_environment(parameters)
	for material: ShaderMaterial in [_base_material, _dynamic_material]:
		_apply_environment(material)
	for material: ShaderMaterial in _visual_materials.values():
		_apply_environment(material)


func _apply_environment(material: ShaderMaterial) -> void:
	_environment.apply(material)


func visual_material(emission: Texture2D, seasons: Texture2D, pages: CityGpuTexturePages = null, divisor := 1) -> ShaderMaterial:
	if emission == null and seasons == null and pages == null and divisor == 1:
		return _base_material
	var key := "%d/%d" % [emission.get_instance_id() if emission != null else 0, seasons.get_instance_id() if seasons != null else 0]
	key += "/%d/%d" % [pages.get_instance_id() if pages != null else 0, divisor]
	if not _visual_materials.has(key):
		var material := _base_material.duplicate() as ShaderMaterial
		material.set_shader_parameter("artwork_view_divisor", float(divisor))
		material.set_shader_parameter("environment_emission", emission)
		material.set_shader_parameter("environment_has_emission", emission != null)
		material.set_shader_parameter("environment_season_mask", seasons)
		material.set_shader_parameter("environment_has_seasons", seasons != null)
		if pages != null:
			pages.apply(material)
		_apply_environment(material)
		_visual_materials[key] = material
	return _visual_materials[key]


func _init(control: CityMapControl) -> void:
	map = control
	if map != null:
		tree_fade = CityTreeGrowthFade.new()
		tree_fade.settled.connect(_prune_visual_materials)
		map.add_child(tree_fade)


func set_data_view(value: CityState, mode: CityViewMode.Mode) -> void:
	var mode_changed := map.data_view_mode != mode
	var signature := CityDataView.signature(value, mode)
	var geometry_signature := CityDataView.geometry_signature(value, mode)

	if map.data_geometry_signature != geometry_signature:
		var cached_mesh: ArrayMesh = _retained_data_mesh if _retained_data_signature == geometry_signature else null
		_clear_retained_geometry()
		map.data_view_mesh = cached_mesh if cached_mesh != null else CityDataView.create_mesh(value, mode)
		map.data_geometry_signature = geometry_signature

	if map.data_view_layer == null:
		map.data_view_layer = MeshInstance2D.new()
		map.data_view_layer.name = "TileDataLayer"
		map.data_view_layer.show_behind_parent = true
		var grid_material := ShaderMaterial.new()
		grid_material.shader = CityDataView.GRID_SHADER
		map.data_view_layer.material = grid_material
		map.add_child(map.data_view_layer)

	var material := map.data_view_layer.material as ShaderMaterial
	material.set_shader_parameter("map_edge", float(value.map_size))

	if map.data_view_signature != signature:
		var image := CityDataView.value_image(value, mode)

		if map.data_value_texture != null and Vector2i(map.data_value_texture.get_size()) == image.get_size():
			map.data_value_texture.update(image)
		else:
			map.data_value_texture = ImageTexture.create_from_image(image)

		material.set_shader_parameter("tile_values", map.data_value_texture)
		map.data_view_signature = signature

	if map.data_view_mode != mode:
		material.set_shader_parameter("value_colors", ImageTexture.create_from_image(CityDataView.color_image(mode)))
		material.set_shader_parameter("grid_brightness", 0.62 if mode == CityViewMode.Mode.HEIGHT else 0.28)

	map.data_view_mode = mode
	map.data_view_layer.mesh = map.data_view_mesh
	map.presentation.set_city_view(value, CityMapSource.new(Renderer.output_size_for_view(Renderer.VIEW_LARGE, value.map_size)))

	if mode_changed and map.hover_tile.x >= 0:
		map.hover_tile = map.camera._tile_at(map.get_local_mouse_position())

	map.queue_redraw()


func clear_data_view() -> void:
	if map.data_view_mode == CityViewMode.Mode.NONE:
		return

	map.data_view_mode = CityViewMode.Mode.NONE
	_clear_retained_geometry()
	if map.data_view_mesh != null and CityDataView.mesh_array_bytes(map.data_view_mesh) <= RETAINED_GEOMETRY_BYTES:
		_retained_data_mesh = map.data_view_mesh
		_retained_data_signature = map.data_geometry_signature.duplicate()
	map.data_view_mesh = null

	if map.data_view_layer != null:
		map.data_view_layer.hide()
		map.data_view_layer.mesh = null

	map.data_view_signature.clear()
	map.data_geometry_signature.clear()
	map.data_value_texture = null

	if dynamic_canvas != null:
		dynamic_canvas.show()

	_sync_base_layer()
	map.queue_redraw()


func discard_geometry_for_other_city(value: CityState) -> void:
	if _retained_data_signature.is_empty():
		return
	if value == null or value.document == null or _retained_data_signature[0] != value.document.get_instance_id():
		_clear_retained_geometry()


func _clear_retained_geometry() -> void:
	_retained_data_mesh = null
	_retained_data_signature.clear()


func _draw_data_view(scale: float, offset: Vector2) -> void:
	if map.hover_tile.x >= 0:
		var outline := CityDataView.surface_polygon(
			map.city,
			map.hover_tile.x,
			map.hover_tile.y,
			map.data_view_mode == CityViewMode.Mode.HEIGHT,
		)

		for index in outline.size():
			outline[index] = offset + outline[index] * scale

		if not outline.is_empty():
			outline.append(outline[0])
			map.draw_polyline(outline, Color.WHITE, 1.0)


func draw_data_key(canvas: Control) -> void:
	var font := canvas.get_theme_font("font", "Label")
	var font_size := canvas.get_theme_font_size("font_size", "Label")
	var heading := canvas.get_theme_font("font", "SectionHeading")
	var heading_size := canvas.get_theme_font_size("font_size", "SectionHeading")
	var ink := canvas.get_theme_color("font_color", "MapLegend")
	var title := tr(CityDataView.TITLES[CityViewMode.DATA_MODES.find(map.data_view_mode)])
	var title_width := canvas.size.x - 24.0
	var is_height_map := map.data_view_mode == CityViewMode.Mode.HEIGHT
	var sea_level := map.city.sea_level() if is_height_map else 0
	if is_height_map:
		var caption := tr("Sea level: %d") % (sea_level + 1)
		var caption_width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		canvas.draw_string(font, Vector2(canvas.size.x - 12.0 - caption_width, 24), caption,
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)
		title_width -= caption_width + 12.0
	canvas.draw_string(heading, Vector2(12, 24), title, HORIZONTAL_ALIGNMENT_LEFT, title_width,
		_legend_font_size(heading, title, heading_size, title_width), ink)

	var states := CityDataView.state_labels(map.data_view_mode)

	if not states.is_empty():
		for index in states.size():
			var position := Vector2(12 + index * 100, 38)
			canvas.draw_rect(
				Rect2(position, Vector2(88, 18)),
				CityDataView.color(index, map.data_view_mode),
			)
			var caption := tr(states[index])
			canvas.draw_string(font, position + Vector2(0, 38), caption, HORIZONTAL_ALIGNMENT_LEFT, 96,
				_legend_font_size(font, caption, font_size, 96), ink)
	else:
		for index in CityDataView.SCALE_CELLS:
			canvas.draw_rect(
				Rect2(Vector2(12 + index * 9.25, 38), Vector2(9.25, 20)),
				CityDataView.color(CityDataView.scale_value(map.data_view_mode, index), map.data_view_mode),
			)

		if is_height_map:
			var marker := Vector2(12 + (sea_level + 0.5) * 9.25, 38)
			var marker_color := Color("dcf85e")
			canvas.draw_line(marker, marker + Vector2(0, 20), Color("202830"), 4.0)
			canvas.draw_line(marker, marker + Vector2(0, 20), marker_color, 2.0)
			canvas.draw_colored_polygon(PackedVector2Array([marker + Vector2(-4, -5),
				marker + Vector2(4, -5), marker + Vector2(0, 1)]), marker_color)
			# underwater tiles have their own scale, the same size as the land scale
			for index in 32:
				var depth := roundi(index * CityDataView.MAX_SHOWN_DEPTH / 31.0)
				canvas.draw_rect(Rect2(Vector2(12 + index * 9.25, WATER_SCALE_TOP), Vector2(9.25, 20)),
					CityDataView.color(CityDataView.UNDERWATER_BASE + depth, map.data_view_mode))

			_draw_scale_labels(canvas, font, font_size, ink, WATER_SCALE_TOP + 42, "Shallow water", "Deep water")
			canvas.draw_rect(Rect2(Vector2(12, 149), Vector2(17, 12)), CityDataView.color(
				CityDataView.INLAND_WATER_BASE, CityViewMode.Mode.HEIGHT))
			var inland := tr("Water at or above sea level")
			var inland_width := canvas.size.x - 47.0
			canvas.draw_string(font, Vector2(35, 160), inland, HORIZONTAL_ALIGNMENT_LEFT, inland_width,
				_legend_font_size(font, inland, font_size, inland_width), ink)

		var labels := CityDataView.range_labels(map.data_view_mode)
		_draw_scale_labels(canvas, font, font_size, ink, 80, labels[0], labels[1])
		var middle := tr(CityDataView.middle_label(map.data_view_mode))

		if not middle.is_empty():
			var middle_width := font.get_string_size(middle, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			canvas.draw_string(font, Vector2((canvas.size.x - middle_width) / 2.0, 80), middle,
				HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)


func _legend_font_size(font: Font, label: String, preferred: int, width: float) -> int:
	while preferred > 10 and font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, preferred).x > width:
		preferred -= 1
	return preferred


func _draw_scale_labels(canvas: Control, font: Font, font_size: int, ink: Color, baseline: float, low: String, high: String) -> void:
	canvas.draw_string(font, Vector2(12, baseline), tr(low), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)
	high = tr(high)
	var high_width := font.get_string_size(high, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	canvas.draw_string(font, Vector2(canvas.size.x - 12.0 - high_width, baseline), high,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)


func data_key_origin() -> Vector2:
	if data_key_position.is_finite():
		return data_key_position
	# match trip query: anchor inside the map area, clear of the sidebar
	var workspace := map.get_parent()
	while workspace != null and not workspace.has_node("Page/Content/MapSpace"):
		workspace = workspace.get_parent()
	if workspace != null:
		var map_space := workspace.get_node_or_null("Page/Content/MapSpace") as Control
		if map_space != null:
			var origin := map_space.global_position - map.global_position + Vector2(12, 12)
			if AppUiTheme.is_classic() and workspace is CityWorkspace and workspace.toolbar.is_visible_in_tree():
				origin.x = maxf(origin.x, workspace.toolbar.get_global_rect().end.x - map.global_position.x + 12)
			return origin
	return Vector2(12, 12)


func _ensure_base_layer() -> void:
	if base_layer != null:
		return

	base_layer = TextureRect.new()
	base_layer.name = "CityBaseLayer"
	base_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	base_layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	base_layer.stretch_mode = TextureRect.STRETCH_SCALE
	base_layer.show_behind_parent = true
	price_layer = Node2D.new()
	price_layer.name = "SelectionPriceLayer"
	price_layer.z_index = PRICE_LAYER_Z_INDEX
	price_layer.draw.connect(map.selection._draw_selection_price)
	map.add_child(price_layer)
	_foreground_palette_material = CityForegroundPalette.create_material(map.animated_palette_texture)
	map.material = _foreground_palette_material
	_palette_shader = COMPACT_SHADER if compact_tables else PALETTE_CYCLE_SHADER
	_base_material = _new_palette_material()
	base_layer.material = _base_material
	map.add_child(base_layer)
	tree_fade.name = "TreeGrowthFade"
	tree_fade.show_behind_parent = true
	water_layer = CityWaterLayer.new()
	water_layer.name = "WaterReflections"
	water_layer.show_behind_parent = true
	map.add_child(water_layer)
	water_layer.set_environment(environment_parameters)
	dynamic_canvas = DynamicSpriteCanvas.new()
	dynamic_canvas.name = "DynamicSpriteCanvas"
	dynamic_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	dynamic_canvas.show_behind_parent = true
	_dynamic_material = _new_palette_material()
	dynamic_canvas.material = _dynamic_material
	set_environment(environment_parameters)
	map.add_child(dynamic_canvas)
	overlay_layer = Control.new()
	overlay_layer.name = "SelectionOverlayLayer"
	overlay_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay_layer.use_parent_material = true
	overlay_layer.draw.connect(map.presentation._draw_overlay)
	map.add_child(overlay_layer)
	dynamic_canvas.set_visuals(
		map.dynamic_sprites, map.camera._view_scale(), map.camera._draw_offset(map.camera._view_scale())
	)
	_sync_base_layer()


func _sync_base_layer() -> void:
	_sync_base_nodes()


func pan_layers() -> void:
	# All region meshes, including water, are in map coordinates. Panning a
	# published regional source moves their parents without rebinding materials.
	var scale := map.camera._view_scale()
	if (map.city_source == null or _tiled_source != map.city_source or map.city_source.meshes.is_empty()
			or not map.city_source.tiles.is_empty() or water_layer.whole_source_id == map.city_source.get_instance_id()
			or map.data_view_mode != CityViewMode.Mode.NONE or not is_equal_approx(scale, _mesh_view_scale)):
		_sync_base_layer()
		return
	var offset := map.camera._draw_offset(scale)
	base_layer.position = offset
	tree_fade.position = offset
	water_layer.position = offset
	dynamic_canvas.set_view_transform(scale, offset)


func _sync_base_nodes() -> void:
	# Packs and retained sources may arrive after the environment canvases.
	# Base art must always precede water, moving art and all later overlays.
	var position := 0
	var ordered: Array[Node] = [base_layer, tree_fade, water_layer]
	ordered.append_array(ground_receivers)
	for child in map.get_children():
		if child is CityLifeCanvas:
			ordered.append(child)
	ordered.append(dynamic_canvas)
	for layer: Node in ordered:
		if layer != null:
			if layer.get_index() != position:
				map.move_child(layer, position)
			position += 1
	if not map.data_view_mode == CityViewMode.Mode.NONE:
		tree_fade.reset()
		if map.data_view_layer != null:
			var data_scale := map.camera._view_scale()
			map.data_view_layer.position = map.camera._draw_offset(data_scale)
			map.data_view_layer.scale = Vector2.ONE * data_scale
			map.data_view_layer.show()

		if base_layer != null:
			base_layer.hide()
		if water_layer != null:
			water_layer.hide()

		if dynamic_canvas != null:
			dynamic_canvas.hide()

		return

	if base_layer == null:
		return

	if map.city_source == null:
		tree_fade.reset()
		base_layer.hide()
		if water_layer != null:
			water_layer.sync(null, 1.0, Vector2.ZERO, map.animated_palette_texture)

		return

	var scale := map.camera._view_scale()
	var source_changed := _tiled_source != map.city_source
	if source_changed:
		tree_fade.capture(_tiled_source, map.city_source, self)

	if _tiled_source != map.city_source and not _update_region_meshes(scale):
		for tile in _tile_layers:
			tile.queue_free()

		_tile_layers.clear()
		var retained_meshes := {}

		for mesh in _mesh_layers:
			retained_meshes[mesh.get_meta("source_position")] = mesh

		_mesh_layers.clear()
		_tiled_source = map.city_source

		for entry in map.city_source.tiles:
			var tile := TextureRect.new()
			tile.texture = entry.texture
			tile.self_modulate = entry.draw_color
			tile.set_meta("source_position", entry.position)
			tile.set_meta("source_size", entry.size)
			tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
			tile.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tile.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			tile.material = visual_material(entry.emission, entry.seasons)
			base_layer.add_child(tile)
			_tile_layers.append(tile)

		for entry in map.city_source.meshes:
			var mesh: MeshInstance2D = retained_meshes.get(entry.position)

			if mesh == null:
				mesh = MeshInstance2D.new()
				base_layer.add_child(mesh)
			else:
				retained_meshes.erase(entry.position)

				if mesh.mesh == entry.mesh and mesh.texture == entry.texture and int(mesh.get_meta("divisor")) == entry.divisor:
					_mesh_layers.append(mesh)
					continue

			mesh.position = Vector2(entry.position) * scale
			mesh.scale = Vector2.ONE * scale * entry.divisor

			if mesh.mesh != entry.mesh:
				mesh.mesh = entry.mesh

			if mesh.texture != entry.texture:
				mesh.texture = entry.texture

			mesh.set_meta("source_position", entry.position)
			mesh.set_meta("divisor", entry.divisor)
			mesh.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			mesh.material = visual_material(entry.emission, entry.seasons, entry.texture_pages, entry.divisor)
			_mesh_layers.append(mesh)
		for mesh: MeshInstance2D in retained_meshes.values():
			mesh.hide()
			mesh.queue_free()

	base_layer.texture = map.city_source.texture
	base_layer.material = visual_material(map.city_source.emission, map.city_source.seasons)

	# Neighboring tiles round the same shared edge, so no pixel row or column
	# between them is left empty at a fractional scale
	for tile in _tile_layers:
		var first := (Vector2(tile.get_meta("source_position")) * scale).round()
		var last := ((Vector2(tile.get_meta("source_position")) + Vector2(tile.get_meta("source_size"))) * scale).round()
		tile.position = first
		tile.size = last - first

	if not is_equal_approx(_mesh_view_scale, scale):
		for mesh in _mesh_layers:
			mesh.position = Vector2(mesh.get_meta("source_position")) * scale
			mesh.scale = Vector2.ONE * scale * int(mesh.get_meta("divisor"))

		_mesh_view_scale = scale

	base_layer.position = map.camera._draw_offset(scale)
	tree_fade.position = base_layer.position
	tree_fade.scale = Vector2.ONE * scale
	tree_fade.advance(0.0)
	base_layer.size = Vector2(map.city_source.size) * scale
	base_layer.show()
	water_layer.sync(map.city_source, scale, map.camera._draw_offset(scale), map.animated_palette_texture, map.visible_source_rect())
	if source_changed:
		_prune_visual_materials()
	_sync_base_material()
	_sync_dynamic_canvas()


func _prune_visual_materials() -> void:
	if base_layer == null:
		return
	var used_materials := {}
	used_materials[base_layer.material] = true
	for tile in _tile_layers:
		used_materials[tile.material] = true
	for mesh in _mesh_layers:
		used_materials[mesh.material] = true
	for entry: Dictionary in tree_fade.active.values():
		used_materials[entry.node.material] = true
	for key in _visual_materials.keys():
		if not used_materials.has(_visual_materials[key]):
			_visual_materials.erase(key)


# A stationary view publishes the same region positions with a few new meshes.
# Keep the node list and skip unchanged, immutable descriptors. Pans, missing
# regions, and CPU texture sources still use the full reconciliation above.
func _update_region_meshes(scale: float) -> bool:
	var before := _tiled_source
	var after := map.city_source

	if (before == null or after.meshes.is_empty() or not before.tiles.is_empty() or not after.tiles.is_empty()
			or before.meshes.size() != after.meshes.size() or _mesh_layers.size() != after.meshes.size()):
		return false

	var changed := after.mesh_updates
	if after.mesh_updates_from != before.get_instance_id():
		changed = PackedInt32Array()
		for index in after.meshes.size():
			if (not before.meshes[index].immutable or not after.meshes[index].immutable
					or before.meshes[index].position != after.meshes[index].position):
				return false
			if before.meshes[index] != after.meshes[index]:
				changed.append(index)

	for index in changed:
		var entry := after.meshes[index]

		var mesh := _mesh_layers[index]
		mesh.position = entry.position * scale
		mesh.scale = Vector2.ONE * scale * entry.divisor
		mesh.mesh = entry.mesh
		mesh.texture = entry.texture
		mesh.material = visual_material(entry.emission, entry.seasons, entry.texture_pages, entry.divisor)
		mesh.set_meta("divisor", entry.divisor)

	_tiled_source = after

	return true


func sync_artwork_animation() -> void:
	if _base_material != null:
		_base_material.set_shader_parameter("artwork_animation_seconds", map.artwork_animation_seconds)

	if _dynamic_material != null:
		_dynamic_material.set_shader_parameter("artwork_animation_seconds", map.artwork_animation_seconds)


	for material: ShaderMaterial in _visual_materials.values():
		material.set_shader_parameter("artwork_animation_seconds", map.artwork_animation_seconds)


func set_palette_tables(texture: Texture2D) -> void:
	if _palette_tables == texture:
		return
	_palette_tables = texture
	if not compact_tables:
		return
	for material: ShaderMaterial in [_base_material, _dynamic_material] + _visual_materials.values():
		if material != null:
			material.set_shader_parameter("map_palettes", texture)


func _sync_base_material() -> void:
	if _base_material == null:
		return
	# All region materials copy the base bindings when created. Palette cycles
	# can update texture contents in place without changing these bindings.
	var bindings := [map.dark_underground, map.dark_underground_palette_texture,
		map.palette_index_texture, map.animated_palette_texture, map.base_palette_lookup_all]
	if bindings == _palette_bindings:
		return
	_palette_bindings = bindings
	if _foreground_palette_material != null:
		_foreground_palette_material.set_shader_parameter("foreground_palette", map.animated_palette_texture)

	if compact_tables and _palette_tables == null and map.animated_palette_texture != null:
		set_palette_tables(ImageTexture.create_from_image(CityMapShaderTables.palette_image(
			map.animated_palette_texture.get_image(), map.dark_underground_palette_texture.get_image() if map.dark_underground_palette_texture != null else null)))
	_base_material.set_shader_parameter("dark_underground", map.dark_underground)
	_base_material.set_shader_parameter("dark_underground_palette", map.dark_underground_palette_texture)
	_base_material.set_shader_parameter("palette_indices", map.palette_index_texture)
	_base_material.set_shader_parameter("animated_palette", map.animated_palette_texture)
	# with palette_lookup_all, the base texture holds the indices itself
	_base_material.set_shader_parameter(
		"palette_cycle_enabled",
		(map.palette_index_texture != null or map.base_palette_lookup_all) and map.animated_palette_texture != null,
	)
	_base_material.set_shader_parameter("palette_lookup_all", map.base_palette_lookup_all)

	if _dynamic_material != null:
		_dynamic_material.set_shader_parameter(
			"animated_palette", map.animated_palette_texture
		)
		_dynamic_material.set_shader_parameter(
			"palette_cycle_enabled", map.animated_palette_texture != null
		)
		_dynamic_material.set_shader_parameter("palette_lookup_all", true)
	for material: ShaderMaterial in _visual_materials.values():
		for key in ["dark_underground", "dark_underground_palette", "palette_indices", "animated_palette", "palette_cycle_enabled", "palette_lookup_all", "artwork_animation_seconds"]:
			material.set_shader_parameter(key, _base_material.get_shader_parameter(key))
	# New materials inherit the current environment. Camera and palette
	# updates do not change it; initialize freshly created base materials here.
	_apply_environment(_base_material)
	_apply_environment(_dynamic_material)


func _sync_dynamic_canvas() -> void:
	if dynamic_canvas == null:
		return

	if map.city_source == null:
		dynamic_canvas.hide()

		return

	var scale := map.camera._view_scale()
	var offset := map.camera._draw_offset(scale)
	dynamic_canvas.set_view_transform(scale, offset)


func _new_palette_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = _palette_shader
	if compact_tables:
		material.set_shader_parameter("map_palettes", _palette_tables)

	return material
