class_name RenderCaches
extends RefCounted

# region workers and the whole-city static image
var region_cache: CityRegionCache
var static_city_image: Image
var static_occlusion_commands: Array[CityStaticCommand] = []
var static_occlusion_grid: NativeRectIndex
var static_visual_signature: Array = []
var static_render_mode := CityViewMode.Mode.NONE
var static_display_city: CityState
var static_view_cache: Dictionary[CityViewMode.Mode, StaticView] = {}
# moving sprite composition
var dynamic_sprite_cache: Dictionary[String, CitySpriteResource] = {}
var dynamic_foreground_cache: Dictionary[String, Image] = {}
# Region invalidation repeatedly looks up the same composite keys. Intern them once.
var dynamic_occluder_cache: Dictionary[StringName, OccluderMask] = {}
var dynamic_visual_cache: Dictionary[StringName, CityDynamicVisual] = {}
var dynamic_active_keys: Dictionary[StringName, bool] = {}
var dynamic_command_cache := CityDynamicCommandCache.new()
var foreground_view_rect := Rect2()
var foreground_complete := false
var dynamic_special_batch_cache: Dictionary[String, CityDynamicVisual] = {}


var visual_bounds := MovingBounds.new()
var occluder_bounds := MovingBounds.new()


func store_dynamic_visual(key: StringName, visual: CityDynamicVisual) -> void:
	dynamic_visual_cache[key] = visual
	var area := Rect2i(Vector2i(visual.position), Vector2i(visual.size)) if visual != null else Rect2i()
	visual_bounds.store(key, area)


func store_dynamic_occluder(key: StringName, mask: OccluderMask) -> void:
	dynamic_occluder_cache[key] = mask
	occluder_bounds.store(key, mask.bounds)


func erase_dynamic_visual(key: StringName) -> void:
	dynamic_visual_cache.erase(key)
	visual_bounds.erase(key)


func erase_dynamic_occluder(key: StringName) -> void:
	dynamic_occluder_cache.erase(key)
	occluder_bounds.erase(key)


func clear_dynamic_visuals() -> void:
	dynamic_visual_cache.clear()
	visual_bounds.clear()


func clear_dynamic_occluders() -> void:
	dynamic_occluder_cache.clear()
	occluder_bounds.clear()


func invalidate_dynamic(changes: Array[Rect2i], silhouettes: Array[Rect2i]) -> bool:
	# Tests and tools may replace the whole dictionary.
	if occluder_bounds.rectangles.size() != dynamic_occluder_cache.size():
		occluder_bounds.clear()
		for key in dynamic_occluder_cache:
			occluder_bounds.store(key, dynamic_occluder_cache[key].bounds)
	if visual_bounds.rectangles.size() != dynamic_visual_cache.size():
		visual_bounds.clear()
		for key in dynamic_visual_cache:
			var visual := dynamic_visual_cache[key]
			var area := Rect2i(Vector2i(visual.position), Vector2i(visual.size)) if visual != null else Rect2i()
			visual_bounds.store(key, area)
	for key in occluder_bounds.intersecting(silhouettes):
		erase_dynamic_occluder(key)
	var invalidated := false
	var affected := visual_bounds.intersecting(changes)
	var masks := affected if changes == silhouettes else visual_bounds.intersecting(silhouettes)
	for key in visual_bounds.empty.keys():
		if dynamic_visual_cache[key] == null:
			erase_dynamic_visual(key)
	for key in affected:
		var visual := dynamic_visual_cache[key]
		if visual.samples_static:
			invalidated = dynamic_active_keys.has(key) or invalidated
			erase_dynamic_visual(key)
	for key in masks:
		var visual: CityDynamicVisual = dynamic_visual_cache.get(key)
		if visual != null and not visual.samples_static:
			invalidated = dynamic_active_keys.has(key) or invalidated
			erase_dynamic_visual(key)
	return invalidated


class MovingBounds extends RefCounted:
	const CELL_SHIFT := 7
	var rectangles: Dictionary[StringName, Rect2i] = {}
	var cells := {}
	var empty: Dictionary[StringName, bool] = {}

	func _cell(point: Vector2i) -> Vector2i:
		return Vector2i(point.x >> CELL_SHIFT, point.y >> CELL_SHIFT)

	func _track(key: StringName, area: Rect2i, adding: bool) -> void:
		var first := _cell(area.position)
		var last := _cell(area.end - Vector2i.ONE)
		for y in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				var cell := Vector2i(x, y)
				if adding:
					if not cells.has(cell):
						cells[cell] = {}
					cells[cell][key] = true
				else:
					cells[cell].erase(key)
					if cells[cell].is_empty():
						cells.erase(cell)

	func store(key: StringName, area: Rect2i) -> void:
		if rectangles.has(key):
			erase(key)
		rectangles[key] = area
		if area.has_area():
			_track(key, area, true)
		else:
			empty[key] = true

	func erase(key: StringName) -> void:
		if not rectangles.has(key):
			return
		var area := rectangles[key]
		rectangles.erase(key)
		if area.has_area():
			_track(key, area, false)
		else:
			empty.erase(key)

	func clear() -> void:
		rectangles.clear()
		cells.clear()
		empty.clear()

	func intersecting(changes: Array[Rect2i]) -> Dictionary:
		var hits := {}
		for area in changes:
			if not area.has_area() or cells.is_empty():
				continue
			var first := _cell(area.position)
			var last := _cell(area.end - Vector2i.ONE)
			var span := last - first + Vector2i.ONE
			if span.x * span.y >= cells.size():
				for key in rectangles:
					if rectangles[key].has_area() and area.intersects(rectangles[key]):
						hits[key] = true
				continue
			for y in range(first.y, last.y + 1):
				for x in range(first.x, last.x + 1):
					var cell := Vector2i(x, y)
					if cells.has(cell):
						for key in cells[cell]:
							if not hits.has(key) and area.intersects(rectangles[key]):
								hits[key] = true
		return hits


func trim_moving() -> void:
	# Release old positions in small batches. Clearing every cached texture at
	# once makes a moving city periodically rebuild the complete visible set.
	if dynamic_visual_cache.size() > 4096:
		for key in dynamic_visual_cache.keys():
			if not dynamic_active_keys.has(key):
				erase_dynamic_visual(key)
			if dynamic_visual_cache.size() <= 3840:
				break
	if dynamic_occluder_cache.size() > 4096:
		for key in dynamic_occluder_cache.keys():
			erase_dynamic_occluder(key)
			if dynamic_occluder_cache.size() <= 3840:
				break


class StaticView extends RefCounted:
	var image: Image
	var occlusion_commands: Array[CityStaticCommand]
	var signature: Array
	var display_city: CityState
	var view_size: int

	func _init(rendered_image: Image, commands: Array[CityStaticCommand], stamp: Array,
		source: CityState, graphics_size: int) -> void:
		image = rendered_image
		occlusion_commands = commands
		signature = stamp
		display_city = source
		view_size = graphics_size


class OccluderMask extends RefCounted:
	var bounds: Rect2i
	var image: Image

	func _init(area: Rect2i, mask: Image) -> void:
		bounds = area
		image = mask
