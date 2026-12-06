extends RefCounted
## CPU road pieces and receiver descriptors in one city-geometry bank.
const EDGE := 48
const CACHE_LIMIT := 2048
var pieces := {}
var receivers := {}
var dependencies := {}
var approaches := {}
var prepared_pieces := 0

func clear() -> void:
	pieces.clear()
	receivers.clear()
	dependencies.clear()
	approaches.clear()

func invalidate(lane: Vector3i) -> void:
	pieces.erase(lane)
	pieces.erase(lane + Vector3i(0,0,2))
	for key in dependencies.get(lane, {}).keys():
		_forget(key)

func _forget(key: Vector4i) -> void:
	approaches.erase(key)
	if key.z < 2:
		approaches.erase(Vector4i(key.x, key.y, key.z+2, key.w))
	for lane in receivers[key].lanes:
		dependencies[lane].erase(key)
		if dependencies[lane].is_empty():
			dependencies.erase(lane)
	receivers.erase(key)

func _piece(city: CityState, tile: Vector2i, enter: int, lights: CityLifeLights, lookup: Callable) -> Dictionary:
	var key := CityLifeLights.road_key(city,tile,enter)
	if pieces.has(key):
		return pieces[key]
	var roads := lights._visible_road_patches(city,tile,enter,lookup)
	var bounds := Rect2i()
	for road: Dictionary in roads:
		var part := Rect2i(road.origin,road.image.get_size())
		bounds = bounds.merge(part) if bounds.has_area() else part
	var piece := {}
	if bounds.has_area():
		var raster: Image
		if lights.raster_scale>1:
			raster = NativeVisualRaster.headlight_receiver(bounds.size, bounds.position, roads, Vector2(tile))
		else:
			raster = Image.create(bounds.size.x, bounds.size.y, false, Image.FORMAT_RGBAF)
			for road: Dictionary in roads:
				raster.blit_rect_mask(road.image,road.image,Rect2i(Vector2i.ZERO,road.image.get_size()),road.origin-bounds.position)
		var used := raster.get_used_rect()
		if used.has_area():
			var edge := EDGE*lights.raster_scale
			if used.size.x>edge or used.size.y>edge:
				piece = {"oversize":true}
			else:
				var padded := Image.create(edge,edge,false,raster.get_format())
				padded.blit_rect(raster,used,Vector2i.ZERO)
				piece = {"tile":tile,"bounds":Rect2i(bounds.position+used.position,used.size),"image":padded}
	if pieces.size()>=CACHE_LIMIT:
		var oldest: Vector3i
		for existing: Vector3i in pieces:
			oldest = existing
			break
		pieces.erase(oldest)
	pieces[key] = piece
	prepared_pieces+=1
	return piece

func surface(city: CityState, tile: Vector2i, enter: int, direction: int, lights: CityLifeLights, lookup: Callable) -> Dictionary:
	var approach_key := Vector4i(tile.x, tile.y, enter, direction)
	if approaches.has(approach_key):
		return approaches[approach_key]
	var key := Vector4i(tile.x,tile.y,CityLifeLights.road_key(city,tile,enter).z,direction)
	if receivers.has(key):
		approaches[approach_key] = receivers[key]
		return receivers[key]
	var start := tile
	var approach := enter
	var center := CityLifePaths.point(city,tile,enter,(enter+2)%4,0.5,false)
	var origin := Vector2i(center)-Vector2i(48,48)
	var source_bounds := Rect2i(origin*lights.raster_scale,Vector2i.ONE*96*lights.raster_scale)
	var covered := Rect2i()
	var parts := []
	var lanes := []
	var oversize := false
	for step in 3:
		var lane := Vector3i(tile.x,tile.y,enter%2)
		if not lanes.has(lane):
			lanes.append(lane)
		var piece := _piece(city,tile,enter,lights,lookup)
		if piece.has("oversize"):
			oversize = true
		elif not piece.is_empty():
			var area: Rect2i = piece.bounds.intersection(source_bounds)
			if area.has_area():
				covered = covered.merge(area) if covered.has_area() else area
				parts.append(piece)
		var exit := direction
		if CityLifePaths.diagonal(city,tile):
			exit = CityLifePaths.paired_exit(city,tile,enter)
		elif direction>=4:
			exit = (enter+2)%4
		if not CityLifePaths.connected(city,tile,exit):
			break
		tile += CityLifePaths.DIRECTIONS[exit]
		enter = (exit+2)%4
	var result: Dictionary
	if oversize:
		result = lights.surface(city,start,approach,direction,lookup,false).duplicate()
	else:
		var crop := Rect2i()
		if covered.has_area():
			covered = covered.grow(1).intersection(source_bounds)
			crop = Rect2i(covered.position-source_bounds.position,covered.size)
		result = {"pieces":parts,"draw_rect":crop,"origin":origin,"world_origin":Vector2(start)}
	result.lanes = lanes
	if receivers.size()>=CACHE_LIMIT:
		var oldest: Vector4i
		for existing: Vector4i in receivers:
			oldest = existing
			break
		_forget(oldest)
	for lane in lanes:
		if not dependencies.has(lane):
			dependencies[lane] = {}
		dependencies[lane][key] = true
	receivers[key] = result
	approaches[approach_key] = result
	return result
