class_name NewCityPreviewJob
extends RefCounted

# the worker owns its document, random state, images, and rendering cache
var session := NewCityTerrainSession.new()
var thread := Thread.new()
var revision := 0
var view_size := CityIsometricRenderer.VIEW_SMALL
# the preview shrinks to fit this size. a large map is too big for one image
var maximum_size := Vector2i.ZERO
var region_boundaries := PackedInt32Array()
var visual_options: Dictionary = {}
var biome := 0
var visual_sprites: Sc2SpriteArchive
var visual_image: Image
var visual_data: Dictionary = {}
var _mutex := Mutex.new()
var _fraction := -1.0


func start(
	source: NewCityTerrainSession,
	options: NewCityTerrain.Options,
	palette: Sc2Palette,
	sprites: Sc2SpriteArchive,
	advance_seed: bool,
) -> Error:
	session.begin(
		source.preview_process_cursor if advance_seed else source.preview_process_start,
		source.preview_game_cursor if advance_seed else source.preview_game_start,
	)

	visual_sprites = MainMenuPresentation.copy_graphics(sprites)
	return thread.start(_generate.bind(options.copy(), palette, visual_sprites))


func _generate(
	options: NewCityTerrain.Options,
	palette: Sc2Palette,
	sprites: Sc2SpriteArchive,
) -> NewCityTerrainSession.PreviewResult:
	if not visual_options.is_empty():
		visual_options["preview_biome"] = biome
		CitySeasonColors.prepare(visual_sprites, palette, biome)
		CityNatureArtwork.prepare(visual_sprites, palette, null, biome)
		visual_sprites.visual_seasons.merge(visual_sprites.visual_nature_masks, true)
		visual_sprites.visual_nature_enabled = visual_options.nature_forests_enabled
		visual_sprites.visual_terrain_enabled = visual_options.nature_terrain_enabled
		visual_sprites.water_reflections = true
		visual_sprites.water_indices = CityWaterLayer.blue_indices(palette)
	var result := session.generate_preview(options, true, region_boundaries)

	if not result.ok:
		return result

	var size := CityIsometricRenderer.output_size_for_view(view_size, result.city.map_size)
	result.landscape_artwork = (not sprites.high_resolution.is_empty()
		and (maximum_size == Vector2i.ZERO or (size.x <= maximum_size.x and size.y <= maximum_size.y)))
	var encoded := not visual_options.is_empty()
	var rendered := CityIsometricRenderer.create_image(result.city,
		Sc2Palette.index_encoding() if encoded else palette, sprites, view_size, 0, false, encoded, false, false,
		func(value: float) -> void: _progress(value * 0.45), maximum_size, 0 if encoded else (1 if result.landscape_artwork else 0))
	if rendered.ok and encoded:
		visual_image = rendered.image
		if result.landscape_artwork:
			rendered = CityIsometricRenderer.create_image(result.city, palette, sprites, view_size, 0, false, true, false, false,
				func(value: float) -> void: _progress(0.45 + value * 0.2), maximum_size, 1)

	if not rendered.ok:
		return NewCityTerrainSession.PreviewResult.failure(rendered.error, "preview")

	result.landscape_image = rendered.image
	if encoded:
		var seasons := NewCityPreviewArtwork.seasons(result.city, sprites, view_size, maximum_size, _progress)
		if seasons == null:
			return NewCityTerrainSession.PreviewResult.failure(tr("Terrain preview is not available."), "preview")
		var elevation := CityTerrainElevation.new()
		elevation.range_for(result.city)
		visual_data = {"seasons": seasons, "elevation": elevation}
	result.minimap_image = NewCityPreviewArtwork.minimap(result.city, biome)
	_progress(1.0)

	return result


static func preview_view_size(edge: int, target: Vector2) -> int:
	# never enlarge the small sprite set when a more detailed native set fits
	for view in [CityIsometricRenderer.VIEW_SMALL, CityIsometricRenderer.VIEW_MEDIUM]:
		var extent := Vector2(CityIsometricRenderer.output_size_for_view(view, edge))

		if extent.x >= target.x * 2.0 and extent.y >= target.y * 2.0:
			return view

	return CityIsometricRenderer.VIEW_LARGE


# keep twice the dialog size, as `preview_view_size` does
static func preview_maximum_size(target: Vector2) -> Vector2i:
	return Vector2i((target * 2.0).ceil())


func progress() -> float:
	_mutex.lock()
	var value := _fraction
	_mutex.unlock()
	return value


func _progress(value: float) -> void:
	_mutex.lock()
	_fraction = value
	_mutex.unlock()
