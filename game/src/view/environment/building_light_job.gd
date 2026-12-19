extends RefCounted
## One immutable command snapshot, processed outside the scene tree.
## Only the serial worker touches the per-archive profile dictionary.
const Profile := preload("res://src/view/environment/building_light_profile.gd")

var rect: Rect2i
var divisor: int
var edge: int
var quality: int
var flags: PackedByteArray
var heights: PackedInt32Array
var terrain: PackedByteArray
var commands: Array[CityStaticCommand]
var batches: Array[Array] = []
var entries: Dictionary
var masks: Dictionary
var palette: Sc2Palette
var profiles: Dictionary
var light: Image
var response: Image
var powered := {}
var cancelled := false


class Site:
	var image: Profile
	var position: Vector2i
	var lot: Rect2i
	var altitude: int
	var emits := false


func _profile(command: CityStaticCommand, building: bool) -> Profile:
	var id := command.sprite_id
	var key := Vector3i(id, int(command.flip), divisor)
	if not profiles.has(key):
		var profile := Profile.new()
		if entries.has(id):
			profile.build(entries[id], palette, masks.get(id), command.flip, divisor, building)
		profiles[key] = profile
	return profiles[key]


func _collect() -> void:
	var found := {}
	var versions := {}
	for batch in batches:
		var records: PackedInt64Array = batch[1]
		for index: int in batch[2]:
			var at := index * CityGpuRegionResult.RECORD_SIZE
			var order := records[at + 8]
			if versions.get(order, -1) >= batch[0]:
				continue
			versions[order] = batch[0]
			var command := CityStaticCommand.new(records[at + 5], records[at + 6] != 0)
			command.position = Vector2i(records[at], records[at + 1])
			command.depth_order = records[at + 7]
			found[order] = command
	var order_keys := found.keys()
	order_keys.sort()
	for key in order_keys:
		commands.append(found[key])


func build() -> void:
	if not batches.is_empty():
		_collect()
	var sites: Array[Site] = []
	var parcels := {}
	var illuminated := {}
	var any := false
	var local := Rect2i(Vector2i.ZERO, rect.size)
	for command in commands:
		var id := command.sprite_id
		var kind := posmod(id, 500)
		var expanded := id >= ExpandedRules.FIRST_SPRITE and id < ExpandedRules.FIRST_SPRITE + 1500
		var building := expanded or (kind >= BuildingTileIds.DEVELOPED_FIRST and kind <= 255)
		if id < 0 or (not building and CitySurfaceOcclusion.is_surface(id)):
			continue
		var tile := IsometricFloatingOcclusion.depth_tile(command.depth_order, edge)
		if tile.x < 0 or tile.y < 0 or tile.x >= edge or tile.y >= edge:
			continue
		var profile := _profile(command, building)
		if profile.surface == null:
			continue
		var site := Site.new()
		site.image = profile
		site.position = command.position - rect.position
		sites.append(site)
		if not building:
			continue
		var n := profile.side
		site.lot = Rect2i(tile.x, tile.y - n + 1, n, n)
		var index := tile.x * edge + tile.y
		site.altitude = heights[index] & Sc2AltitudeLayout.LAND_MASK
		for u in n:
			for v in n:
				parcels[site.lot.position + Vector2i(u, v)] = site
		if profile.bands.is_empty() or (id >= AbandonedArtwork.FIRST and id < AbandonedArtwork.END) or AbandonedArtwork.SOURCES.has(kind):
			continue
		site.emits = flags[index] & Sc2TileFlags.POWERED != 0
		powered[index] = site.emits
		if site.emits:
			var size := profile.surface.get_size()
			any = any or Rect2i(site.position, size).grow(48 / divisor).intersects(local)
	if not any:
		return

	light = Image.create(rect.size.x, rect.size.y, false, Image.FORMAT_RGBA8)
	light.fill(Color.BLACK)
	response = Image.create(rect.size.x, rect.size.y, false, Image.FORMAT_RGBA8)
	for site in sites:
		var profile := site.image
		if not site.emits or profile.pool == null:
			continue
		var center := site.position + profile.surface.get_size() - Vector2i(16, 8) * profile.side / divisor
		var at := center + profile.pool_offset
		if not Rect2i(at, profile.pool.get_size()).intersects(Rect2i(Vector2i.ZERO, rect.size)):
			continue
		light.blend_rect(profile.pool, Rect2i(Vector2i.ZERO, profile.pool.get_size()), at)
		var area := site.lot.grow(2)
		for x in range(maxi(0, area.position.x), mini(edge, area.end.x)):
			for y in range(maxi(0, area.position.y), mini(edge, area.end.y)):
				var cell := Vector2i(x, y)
				if not parcels.has(cell):
					illuminated[cell] = true
	_ground(illuminated)
	# Paint in the original order. A dark front sprite also masks a lit rear one.
	for site in sites:
		var profile := site.image
		var size := profile.surface.get_size()
		var clip := Rect2i(site.position, size).intersection(Rect2i(Vector2i.ZERO, rect.size))
		if not clip.has_area():
			continue
		var src := Rect2i(clip.position - site.position, clip.size)
		response.blit_rect_mask(profile.response, profile.surface, src, clip.position)
		if quality == 0 or not site.lot.has_area():
			continue
		var patch := _walls(site, parcels)
		light.blit_rect_mask(patch, profile.surface, src, clip.position)


func _ground(cells: Dictionary) -> void:
	# Positive coverage only. No spill on water, outside the map or on cliffs.
	var half := Vector2i(16, 8) / divisor
	var diamond := Image.create(half.x * 2, half.y * 2, false, Image.FORMAT_RGBA8)
	for y in half.y * 2:
		var margin := int(absf(y + 0.5 - half.y) * 2)
		diamond.fill_rect(Rect2i(margin, y, 2 * (half.x - margin), 1), Color.RED)
	for cell: Vector2i in cells:
		var index := cell.x * edge + cell.y
		if flags[index] & Sc2TileFlags.WATER or terrain[index] >= TerrainTileIds.DEEP_WATER_FIRST:
			continue
		var altitude := heights[index] & Sc2AltitudeLayout.LAND_MASK
		var pos := Vector2i(IsometricConstants.SIDE_MARGIN + (edge + cell.x - cell.y) * 16,
			IsometricConstants.TOP_MARGIN + (cell.x + cell.y) * 8 - altitude * IsometricConstants.ALTITUDE_STEP)
		response.blit_rect_mask(diamond, diamond, Rect2i(Vector2i.ZERO, diamond.get_size()), pos / divisor - rect.position)


func _walls(site: Site, parcels: Dictionary) -> Image:
	# A handful of samples per elevation. Native interpolation expands the
	# illumination only. The original sprite and its mask stay pixel sharp.
	var size := site.image.surface.get_size()
	var patch := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	var rows := maxi(2, ceili(size.y * divisor / 7.0))
	var columns := site.image.side * 2 if quality == 2 else 1
	for face in 2:
		var grid := Image.create(columns, rows, false, Image.FORMAT_RGBA8)
		var axis := Vector2i.RIGHT if face else Vector2i.DOWN
		var tangent := Vector2i(axis.y, axis.x)
		for column in columns:
			var u := (column + 0.5) / columns
			var start := site.lot.end - Vector2i.ONE - tangent * int(u * site.image.side)
			var origin := Vector2(start) + Vector2(axis) * 0.32
			var previous: Site
			var blocked := 0.0
			for step in range(1, 4):
				var other: Site = parcels.get(start + axis * step)
				if other == null or other == previous:
					continue
				previous = other
				var dz := (other.altitude - site.altitude) * IsometricConstants.ALTITUDE_STEP
				if other.emits:
					var delta := Vector2(other.lot.position) + Vector2(tangent) * ((other.image.side - 1) * 0.5) - Vector2(axis) * 0.32 - origin
					var dist := maxf(0.35, delta.length())
					var factor := pow(maxf(0.0, delta.dot(Vector2(axis)) / dist), 2) * maxf(0.0, 1.0 - dist / 3.1)
					_illuminate(grid, column, site, u, other, dz, blocked, factor)
				if quality == 1:
					break
				blocked = maxf(blocked, other.image.height + dz)
		var width := size.x / 2 if face == 0 else size.x - size.x / 2
		grid.resize(width, size.y, Image.INTERPOLATE_BILINEAR)
		if face == 0:
			grid.flip_x()
		patch.blit_rect(grid, Rect2i(Vector2i.ZERO, grid.get_size()), Vector2i(face * (size.x / 2), 0))
	return patch


func _illuminate(grid: Image, column: int, site: Site, u: float, source: Site,
		dz: int, blocked: float, factor: float) -> void:
	var rows := grid.get_height()
	for row in rows:
		var z := (1.0 - (row + 0.5) / rows) * site.image.surface.get_height() * divisor - 8.0 * site.image.side * u - 4.0
		if z < blocked - 3.0:
			continue
		var amount := Vector3.ZERO
		for band in source.image.bands.size():
			var d := (z - dz - 8.0 - band * 18.0) / 18.0
			if absf(d) < 2.5:
				amount += source.image.bands[band] * exp(-d * d)
		amount *= factor
		amount = amount / (Vector3.ONE + amount) * 0.50
		grid.set_pixel(column, row, grid.get_pixel(column, row) + Color(amount.x, amount.y, amount.z, 0))
