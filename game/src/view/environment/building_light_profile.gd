extends RefCounted
## Worker-local lighting data. One profile per sprite, facing and artwork size.
## Coordinates and heights are in large-view pixels except for the image rasters.

var surface: Image
var response: Image
var pool: Image
var pool_offset := Vector2i.ZERO
var bands: Array[Vector3] = []
var height := 0.0
var side := 1


func build(entry: Sc2SpriteArchive.SpriteEntry, palette: Sc2Palette, light: Image,
		flipped: bool, divisor: int, building: bool) -> void:
	var decoded := entry.create_image(palette)
	if not decoded.ok:
		return
	surface = decoded.image
	if flipped:
		surface = surface.duplicate()
		surface.flip_x()
	var size := surface.get_size()
	response = Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	if not building:
		return
	side = maxi(1, roundi(size.x * divisor / 32.0))
	height = maxf(10.0, size.y * divisor - side * 13.0)
	var mask := light if light != null and light.get_size() == size else null
	var groups := {}
	for y in size.y:
		for x in size.x:
			var pixel := surface.get_pixel(x, y)
			if pixel.a == 0.0:
				continue
			var dx := (x + 0.5 - size.x * 0.5) * divisor
			var above := (size.y - y - 0.5) * divisor - absf(dx) * 0.5
			var lamp := mask.get_pixel(size.x - x - 1 if flipped else x, y) if mask != null else Color.TRANSPARENT
			# Preserve unlit detail, suppress roofs and protect self-lit windows.
			var weight := (0.10 + 0.90 * pixel.get_luminance()) * (1.0 - smoothstep(0.04, 0.70, lamp.a))
			weight *= smoothstep(1.0, 5.0, above) * (1.0 - smoothstep(height - 6, height + 7, above))
			response.set_pixel(x, y, Color(weight, 1, 0))
			if lamp.a < 0.24:
				continue
			var bin := Vector3i(int(dx > 0), mini(2, int(absf(dx) * 3 / (side * 16))), int(maxf(0, above - 4) / 18))
			var amount := lamp.a * lamp.a * maxf(lamp.r, maxf(lamp.g, lamp.b)) * divisor * divisor
			var sum: Vector4 = groups.get(bin, Vector4.ZERO)
			groups[bin] = sum + Vector4(lamp.r, lamp.g, lamp.b, 1) * amount
	if groups.is_empty():
		return
	# Three horizontal sectors per side and 18-pixel floor groups. Opposing
	# walls use the matching visible elevation, never light from the receiver.
	var sources: Array[Vector4] = []
	bands.resize(maxi(1, ceili(size.y * divisor / 18.0)))
	bands.fill(Vector3.ZERO)
	for bin: Vector3i in groups:
		var sum: Vector4 = groups[bin]
		var rgb := Vector3(sum.x, sum.y, sum.z) / maxf(0.01, maxf(sum.x, maxf(sum.y, sum.z)))
		var energy := rgb * rgb * (1.0 - exp(-sum.w / 12.0))
		bands[bin.z] += energy * 0.5
		var strength := 1.0 / (1.0 + pow((8.0 + bin.z * 18.0) / 17.0, 2.4))
		if strength < 0.04:
			continue
		var along := (0.5 - (bin.y + 0.5) / 3.0) * side
		for sign_value: int in [-1, 1]:
			sources.append(Vector4(bin.x, sign_value, along, strength))
			sources.append(Vector4(energy.x, energy.y, energy.z, 0.0))
	if not sources.is_empty():
		_build_pool(sources, divisor)


func _build_pool(sources: Array[Vector4], divisor: int) -> void:
	# Splat in tile coordinates. Resize once per type, never per frame.
	var half := Vector2i(16 * side + 48, 8 * side + 24)
	var raster := half / 2
	var energy := Image.create(raster.x, raster.y, false, Image.FORMAT_RGBAF)
	for i in range(0, sources.size(), 2):
		var src := sources[i]
		var rgb := sources[i + 1]
		var outward := (Vector2.RIGHT if src.x > 0 else Vector2.DOWN) * src.y
		var origin := outward * (side * 0.5 - 0.18) + Vector2(absf(outward.y), absf(outward.x)) * src.z
		var center := Vector2i((origin.x - origin.y) * 4, (origin.x + origin.y) * 2) + raster / 2
		for y in range(maxi(0, center.y - 6), mini(raster.y, center.y + 7)):
			for x in range(maxi(0, center.x - 12), mini(raster.x, center.x + 13)):
				var u := (x + 0.5 - raster.x * 0.5) / 8.0
				var v := (y + 0.5 - raster.y * 0.5) / 4.0
				var delta := Vector2(v + u, v - u) - origin
				var d := delta.dot(outward)
				var falloff := maxf(0.0, 1.0 - d * d * 0.37 - pow(delta.cross(outward), 2) * 0.72)
				var amount := src.w * falloff * falloff * smoothstep(-0.22, 0.27, d)
				if amount > 0.0:
					energy.set_pixel(x, y, energy.get_pixel(x, y) + Color(rgb.x, rgb.y, rgb.z, 0) * amount)
	pool = Image.create(raster.x, raster.y, false, Image.FORMAT_RGBA8)
	for y in raster.y:
		for x in raster.x:
			var c := energy.get_pixel(x, y)
			var a := maxf(c.r, maxf(c.g, c.b))
			if a > 0.001:
				pool.set_pixel(x, y, Color(0.39 * c.r / a, 0.30 * c.g / a, 0.32 * c.b / a, a / (1.0 + a)))
	pool_offset = -half / divisor
	pool.resize(-pool_offset.x * 2, -pool_offset.y * 2, Image.INTERPOLATE_BILINEAR)
