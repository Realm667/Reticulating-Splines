class_name ExpandedGraphics
extends RefCounted
## Shared authored artwork for both original and standalone graphics sources.

@warning_ignore_start("integer_division")

const ROOT := "res://assets/expanded/"
static var _entries: Array[Sc2SpriteArchive.SpriteEntry] = []
static var _lights: Dictionary[int, Image] = {}


static func _prepare() -> void:
	if not _entries.is_empty():
		return
	var book: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ROOT + "landmarks.json"))
	for kind in LandmarkRules.FIRST + LandmarkRules.COUNT:
		var source: Dictionary
		var light: Image
		if kind >= LandmarkRules.FIRST:
			source = book.sprites[kind - LandmarkRules.FIRST]
			light = _landmark(source, book.palette)
		else:
			source = JSON.parse_string(FileAccess.get_file_as_string(ROOT + ExpandedRules.SLUGS[kind] + ".json"))
			light = (load(ROOT + ExpandedRules.SLUGS[kind] + "-light.png") as Texture2D).get_image()
		for view in 3:
			var divisor := 4 >> view
			var width := int(source.width) / divisor
			var height := (int(source.height) + divisor - 1) / divisor
			var pixels := PackedInt32Array()
			pixels.resize(width * height)
			for y in height:
				for x in width:
					pixels[y * width + x] = int(source.indices[mini(int(source.height) - 1, y * divisor) * int(source.width) + x * divisor])
			var id := ExpandedRules.FIRST_SPRITE + view * 500 + kind
			_entries.append(Sc2SpriteArchive.entry_from_indices(id, width, height, pixels))
			var mask: Image = light.duplicate()
			mask.resize(width, height, Image.INTERPOLATE_NEAREST)
			_lights[id] = mask


static var _portraits: Array[Image] = []
static var _textures := {}


static func _landmark(source: Dictionary, palette: Array) -> Image:
	var w := int(source.width)
	var h := int(source.height)
	var icon := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var mask := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var colors: Array[Color] = []
	for rgb: String in palette:
		colors.append(Color(rgb))
	for x in w:
		var inset := mini(x, w - 1 - x) / 2
		var front := h - 1 - w / 4 + inset
		var back := h - 1 - w / 4 - inset
		for y in h:
			var at := y * w + x
			var index := int(source.indices[at])
			# Preserve the silhouette at the rear edge. Replace SCURK lot markings.
			var old_border := index in [81, 82, 89, 94, 99, 109, 110, 111]
			var rear_edge: bool = y == back and (index < 0 or old_border or y == 0 or source.indices[at - w] < 0)
			if y == front or rear_edge or (old_border and (y == front + 1 or y == back - 1)):
				index = 109 if x < w / 2 else 110
				source.indices[at] = index
			if index < 0:
				continue
			var c := colors[index]
			icon.set_pixel(x, y, c)
			if y < back and c.v > 0.62 and (x * 7 + y * 3) % 11 < 4:
				mask.set_pixel(x, y, Color(1.0, 0.84, 0.55, 0.78))
	_portraits.append(icon)
	return mask


static func landmark_texture(i: int, ghost := false, flipped := false) -> Texture2D:
	_prepare()
	var key := Vector3i(i, int(ghost), int(flipped))
	if not _textures.has(key):
		var image: Image = _portraits[i].duplicate()
		if ghost:
			for y in image.get_height():
				for x in image.get_width():
					var c := image.get_pixel(x, y)
					var l := c.get_luminance()
					image.set_pixel(x, y, Color(l, l, l, c.a))
		if flipped:
			image.flip_x()
		_textures[key] = ImageTexture.create_from_image(image)
	return _textures[key]


# Two directional light maps share the exact sprite silhouette, including cutouts.
# Reuse them across all seven days. The roof and the side facing a burst catch most light.
static func landmark_reflection(i: int, flipped: bool, right: bool) -> Texture2D:
	_prepare()
	var key := Vector3i(i, 2 + int(right), int(flipped))
	if not _textures.has(key):
		var image: Image = _portraits[i].duplicate()
		if flipped:
			image.flip_x()
		var w := image.get_width()
		var h := image.get_height()
		for y in h:
			var height := 1.0 - float(y) / h
			for x in w:
				var c := image.get_pixel(x, y)
				if c.a == 0:
					continue
				var side := smoothstep(0.39, 0.61, float(x) / w)
				var exposure := (0.25 + 0.75 * height) * (0.28 + 0.72 * (side if right else 1.0 - side))
				var light := 0.55 + 0.45 * sqrt(c.get_luminance())
				image.set_pixel(x, y, Color(light, light, light, exposure * c.a))
		_textures[key] = ImageTexture.create_from_image(image)
	return _textures[key]


static func apply(archive: Sc2SpriteArchive) -> void:
	if archive == null:
		return
	_prepare()
	for entry in _entries:
		if not archive.entries_by_id.has(entry.sprite_id):
			archive.entries.append(entry)
			archive.entries_by_id[entry.sprite_id] = entry
	lights(archive)


static func lights(archive: Sc2SpriteArchive) -> void:
	for id: int in _lights:
		if archive.entries_by_id.has(id):
			archive.visual_emission[id] = _lights[id]
