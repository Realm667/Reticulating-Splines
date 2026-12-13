class_name CitySeasonColors
extends RefCounted
## Red/green mark natural artwork. Blue marks warnings (1), water (0.25/0.6),
## side walls (0.4), and front slope faces (0.7/0.8).

@warning_ignore_start("integer_division")

static func prepare(archive: Sc2SpriteArchive, palette: Sc2Palette, biome := 0) -> void:
	archive.visual_seasons.clear()
	var soil_indices: Dictionary[int, bool] = {}
	# Zone ground contains both soil and saturated zoning marks. Match the
	# soil palette indices of terrain (including shaded edges) instead of marks.
	for id: int in archive.entries_by_id:
		var offset := id % 500
		if not ((offset >= 256 and offset <= 268) or (offset >= 270 and offset <= 283)):
			continue
		for index: int in archive.find_sprite(id).decode_indices().pixels:
			if index >= 0 and _is_soil(palette.color(index)):
				soil_indices[index] = true
	for id: int in archive.entries_by_id:
		var offset := id % 500
		var trees := offset >= 6 and offset <= 12
		var power_warning := offset == 386
		var water_side := offset == 284
		var land_side := offset == 269
		var port_water := offset in [BuildingTileIds.MARINA, BuildingTileIds.PIER]
		var waterfront := port_water or (offset >= BuildingTileIds.SUSPENSION_BRIDGE_1 and offset <= BuildingTileIds.POWER_BRIDGE) or offset in [BuildingTileIds.HIGHWAY_BRIDGE, BuildingTileIds.REINFORCED_HIGHWAY_BRIDGE]
		# Channel and connecting-water sprites contain land banks too. Their
		# soil mask carries terrain variation; water gets its own material marker.
		var ground := (offset >= 256 and offset <= 268) or (offset >= 270 and offset <= 283) or (offset >= 285 and offset <= 290)
		var zone_ground := offset >= 291 and offset <= 299
		var ramp_ground := offset >= BuildingTileIds.HIGHWAY_ONRAMP_1 and offset <= BuildingTileIds.HIGHWAY_ONRAMP_4
		var parcel := biome != 0 and (offset == BuildingTileIds.SMALL_PARK or (offset >= 112 and offset <= 255))
		if not parcel and not trees and not ground and not zone_ground and not ramp_ground and not power_warning and not water_side and not land_side and not waterfront:
			continue
		var entry := archive.find_sprite(id)
		var pixels := entry.decode_indices().pixels
		var image := Image.create(entry.width, entry.height, false, Image.FORMAT_RGBA8)
		if parcel:
			_mark_lawn(image, pixels, palette)
			if not waterfront:
				if not image.is_invisible():
					archive.visual_seasons[id] = image
				continue
		if land_side:
			# Keep the material tag in transparent texels too: filtered artwork
			# may cover them at fractional zoom. Alpha still follows the sprite.
			image.fill(Color(0, 0, 0.4, 0))
		for at in pixels.size():
			if pixels[at] < 0:
				continue
			var color := palette.color(pixels[at])
			var blue_water := color.b > 0.15 and color.b > color.r * 1.2 and color.b > color.g * 1.08
			var foliage := trees and color.g > color.r * 0.9 and color.g > color.b * 1.25
			# Embedded ramp soil uses the terrain palette. Concrete, markings and
			# supports keep their authored colors, including gray shaded surfaces.
			var soil := (ground and _is_soil(color)) or ((zone_ground or ramp_ground) and soil_indices.has(pixels[at]))
			if land_side:
				image.set_pixel(at % entry.width, at / entry.width, Color(0, 0, 0.4, 1))
			elif water_side:
				image.set_pixel(at % entry.width, at / entry.width, Color(0, 0, 0.25, 1))
			elif ((ground or port_water) and blue_water) or (waterfront and (pixels[at] == 95 or (pixels[at] >= 200 and pixels[at] <= 211))):
				# Terrain water also needs grading below the separate surface pass,
				# including its exposed edge texels. On objects, use only the authored
				# water ramp and waterfront IDs. Port sprites also contain static blue water
				# shades (including imported variants), not only the animated ramp.
				# Never replace blue pixels globally across unrelated buildings.
				image.set_pixel(at % entry.width, at / entry.width, Color(0, 0, 0.6, 1))
			elif biome != 0 and offset > 256 and offset <= 268:
				var rock := color.g < color.r * 0.76 or (absf(color.g - color.r) < 0.04 and color.b > 0.1)
				image.set_pixel(at % entry.width, at / entry.width, Color(0, 1, 0, 0.55 if rock else 0.92))
			elif foliage or soil or power_warning:
				image.set_pixel(at % entry.width, at / entry.width, Color(float(foliage), float(soil), float(power_warning), 1))
			if offset > 256 and offset <= 268:
				var point := Vector2i(at % entry.width, at / entry.width)
				var side := terrain_side(offset - 256, Vector2(point) + Vector2(0.5, 0.5), Vector2(entry.width, entry.height))
				if side > 0.0:
					var mark := image.get_pixelv(point)
					mark.b = side
					mark.a = 1.0
					image.set_pixelv(point, mark)
		if not image.is_invisible():
			archive.visual_seasons[id] = image


## Only contiguous lawn pixels on the ground diamond may take the biome
## palette. Avoid isolated signage, roof colors and cycling indices.
static func _mark_lawn(image: Image, pixels: PackedInt32Array, palette: Sc2Palette) -> void:
	var w := image.get_width()
	var h := image.get_height()
	var candidates := PackedByteArray()
	candidates.resize(pixels.size())
	var queue := PackedInt32Array()
	for x in w:
		var inset := absi(2 * x + 1 - w) / 4
		var bottom := h - 1 - inset
		var top := maxi(0, h - w / 2 + inset - 1)
		for y in range(top, mini(h, bottom + 1)):
			var at := y * w + x
			var index := pixels[at]
			if index < 0 or index >= 170:
				continue
			var color := palette.color(index)
			if color.g < 0.14 or color.g < color.r * 1.4 or color.g < color.b * 1.35:
				continue
			candidates[at] = 1
			# Sidewalks can separate front gardens from the outer grass
			# strip. Back gardens instead meet the far edge of the lot.
			if y >= bottom - maxi(1, w / 10) or (h >= w / 2 and y <= top + 1):
				queue.append(at)
	var cursor := 0
	while cursor < queue.size():
		var at := queue[cursor]
		cursor += 1
		if not candidates[at]:
			continue
		candidates[at] = 0
		var x := at % w
		image.set_pixel(x, at / w, Color(0, 0.45, 0, 1))
		for next in [at - w, at + w, at - 1, at + 1]:
			if next >= 0 and next < pixels.size() and candidates[next] and absi(next % w - x) <= 1:
				queue.append(next)


static func _is_soil(color: Color) -> bool:
	return color.r > color.b * 1.3 and color.g > color.b * 1.15


## The vertical front faces embedded in slope sprites. Keep the top surface,
## including its shared rim, unchanged. Blue 0.7/0.8 identifies right/left;
## the shader decides whether that face actually belongs to the map boundary.
static func terrain_side(shape: int, point: Vector2, size: Vector2) -> float:
	if shape <= 0 or shape > 12:
		return 0.0
	var corners := IsometricConstants.TERRAIN_SURFACE_CORNER_MASKS[shape]
	var right := point.x >= size.x * 0.5
	var outer_bit := 2 if right else 8
	if corners & (outer_bit | 4) == 0:
		return 0.0
	var rise := size.x * 0.375
	var bottom := size.y - 1.0 - (rise if corners & 4 else 0.0)
	var outer := size.y - 1.0 - size.x * 0.25 - (rise if corners & outer_bit else 0.0)
	var fraction := absf(point.x - size.x * 0.5) / (size.x * 0.5)
	return (0.7 if right else 0.8) if point.y > lerpf(bottom, outer, fraction) + 0.5 else 0.0


static func terrain_side_mask(source: Image, shape: int, size: Vector2) -> Image:
	var result := source.duplicate() as Image
	var scale := size / Vector2(source.get_size())
	for y in source.get_height():
		for x in source.get_width():
			var mark := source.get_pixel(x, y)
			if mark.a <= 0.0:
				continue
			var side := terrain_side(shape, (Vector2(x, y) + Vector2(0.5, 0.5)) * scale, size)
			if side > 0.0:
				mark.b = side
				result.set_pixel(x, y, mark)
	return result


static func weights(phase: float, transition: float) -> Vector4:
	var position := fposmod(phase, 4.0)
	var index := int(floor(position))
	var fraction := position - index
	var blend := smoothstep(1.0 - clampf(transition, 0.01, 1.0), 1.0, fraction)
	var result := Vector4.ZERO
	result[index] = 1.0 - blend
	result[(index + 1) % 4] += blend
	return result
