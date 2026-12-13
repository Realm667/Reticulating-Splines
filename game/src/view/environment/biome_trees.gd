extends RefCounted
## Pixel profiles, one width per scanline from tip to roots. Six frames per
## biome follow the existing group, zoom and projected tree shadow layout.

@warning_ignore_start("integer_division")
const GRANITE := [
	[1,2,4,3,5,7,4,6,9,6,8,7,2,1,1],
	[1,3,3,5,4,7,5,8,6,3,1,1],
	[2,4,7,6,9,7,5,2,2,1],
	[1,1,3,5,3,5,7,4,7,9,6,9,7,3,2,1],
	[2,4,7,9,10,7,4,2,1],
	[1,3,5,3,6,7,4,8,9,5,8,10,8,3,1,1],
]
const HIGHLAND := [
	[2,6,9,11,8,5,2,2,1,1],
	[3,6,9,6,4,2,1,1],
	[3,7,10,12,10,7,3,2,2,1,1],
	[1,4,7,6,8,6,3,2,1],
	[2,5,7,10,8,3,2,1],
	[2,6,8,11,9,6,2,2,1,1],
]
const BOREAL := [
	[1,1,3,2,3,5,3,5,7,4,6,8,5,7,9,6,2,1],
	[1,2,3,2,4,5,3,5,7,4,6,8,6,2,1],
	[1,1,3,2,4,5,3,5,7,3,5,7,5,7,9,7,3,1],
	[1,3,2,4,3,5,7,4,7,8,5,8,9,6,8,7,2,1],
	[1,3,4,3,5,7,4,7,8,6,8,10,8,4,1,1],
	[1,2,1,3,4,3,5,6,4,6,7,5,7,9,6,7,3,1],
]
const SALT_MARSH := [
	[1,2,4,5,7,5,3,1],
	[1,3,4,6,6,4,1],
	[2,4,7,9,7,4,2,1],
	[1,3,5,5,3,2],
	[1,2,3,5,4,2],
	[2,5,9,8,7,3,1],
]
const MEDITERRANEAN := [
	[2,6,9,12,12,10,5,2,1,1,1,1,1,1],
	[1,2,2,3,3,4,4,4,5,5,5,4,4,3,3,2,1,1],
	[2,5,8,10,11,9,5,2,1,1],
	[1,1,2,3,3,4,5,5,5,4,4,3,2,1,1],
	[3,7,10,12,11,7,3,2,1,1,1,1,1],
	[2,5,7,9,10,8,7,3,1,1],
]
const VOLCANIC := [
	[1,3,6,9,11,11,10,9,6,2,1,1,1],
	[2,6,9,12,12,12,11,8,4,2,1,1],
	[1,3,5,8,9,10,9,9,8,7,5,2,1,1],
	[2,6,9,11,9,6,2,1,1],
	[2,5,8,11,10,9,8,4,1,1],
	[1,3,6,8,10,11,12,11,9,8,4,1,1],
]
const STEPPE := [
	[2,4,5,4,3,1],
	[1,3,4,3,1],
	[2,5,7,6,3,1],
	[1,2,4,3,2,1],
	[1,2,3,5,4,2,1],
	[3,8,12,11,7,3,2,1,1,1,1,1,1],
]
const PROFILES := [[], GRANITE, HIGHLAND, BOREAL, SALT_MARSH, MEDITERRANEAN, VOLCANIC, STEPPE]


static func templates(kind: int, palette: Sc2Palette) -> Array[Dictionary]:
	var profiles: Array = PROFILES[kind]
	var dry := kind in [CityBiome.Kind.HIGHLAND, CityBiome.Kind.STEPPE]
	var upright := kind in [CityBiome.Kind.BOREAL, CityBiome.Kind.VOLCANIC]
	var trunk_rows := 1
	if kind == CityBiome.Kind.HIGHLAND:
		trunk_rows = 3
	elif kind in [CityBiome.Kind.GRANITE, CityBiome.Kind.BOREAL]:
		trunk_rows = 2
	var result: Array[Dictionary] = []
	var ramp := PackedInt32Array()
	for color in [0x56391eff, 0x93633aff, 0x054000ff, 0x066000ff, 0x078a00ff, 0x07af00ff, 0x02d500ff]:
		ramp.append(CityNatureArtwork._nearest(palette, Color.hex(color)))
	for frame in profiles.size():
		var rows: Array = profiles[frame]
		var width := int(rows.max()) + 2
		var height := rows.size()
		var pixels := PackedInt32Array()
		pixels.resize(width * height)
		pixels.fill(-1)
		var species := PackedByteArray()
		species.resize(pixels.size())
		for y in height:
			var span: int = rows[y]
			var wood := y >= height - trunk_rows or (y >= height / 2 and span <= 2)
			var lean := 0 if upright else (height - y) * 2 / height
			var start := clampi((width - span) / 2 + lean, 0, width - span)
			for x in span:
				var grain := (x * 13 + y * 31 + frame * 19 + x * y * 7) % 17
				if not wood and kind == CityBiome.Kind.SALT_MARSH and (x + frame) % 3 == 0 and y < height - 3:
					continue
				if not wood and span > 4 and (grain == 0 or (dry and grain == 3)):
					continue
				var at := y * width + start + x
				var shade := 5 - 3 * x / span + int(grain > 12) - int(y > 0 and rows[y - 1] > span) - int(y > height / 2)
				pixels[at] = ramp[int(x == 0)] if wood else ramp[clampi(shade, 2, 6)]
				if not wood:
					species[at] = 2 if dry else 1
		result.append({"size": Vector2i(width, height), "pixels": pixels, "species": species})
	return result
