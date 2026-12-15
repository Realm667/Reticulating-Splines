class_name ExpandedRules
extends RefCounted
## Permanent city rules and the versioned metropolis rewards.

@warning_ignore_start("integer_division")

const FEATURE := "rs.expanded.v1"
const FIRST_TOOL := 9
const MALL := 8
const LEGACY_SIZE := 160
const MALL_SIZE := 180
# Keep the saved indices stable while presenting rewards in population order.
const ORDER := [0, 1, 2, 3, 4, 5, MALL, 6, 7]
const FIRST_SPRITE := 4500000
const NAMES := ["National Museum", "Opera House", "Metropolitan Park", "International Convention Center",
	"University Hospital", "National Library", "International Research Center", "World Exhibition Grounds", "Supermall"]
const SLUGS := ["nationalmuseum", "opernhaus", "metropolpark", "kongresszentrum", "universitaetsklinikum",
	"nationalbibliothek", "forschungszentrum", "weltausstellung", "supermall"]
const AREAS := [4, 4, 5, 4, 4, 3, 5, 6, 12]
const THRESHOLDS := [150000, 250000, 400000, 650000, 1000000, 1500000, 2500000, 4000000, 2000000]
const COSTS := [0, 0, 0, 25000, 40000, 0, 60000, 0, 50000]
const UPKEEP := [120, 240, 120, 600, 1200, 240, 1200, 600, 1200]
const EFFECTS := [
	"Adds 25 college capacity and improves nearby land value.",
	"Improves nearby land value, benefiting homes and commerce.",
	"Improves nearby land value over a wide area.",
	"Improves nearby commercial land value.",
	"Adds 100 health capacity, equivalent to four fully funded hospitals.",
	"Adds 45 school capacity, equivalent to three fully funded schools.",
	"Adds 100 college capacity, equivalent to two fully funded colleges.",
	"Improves nearby land value, benefiting homes and commerce.",
	"Raises commercial land value by up to 20 within 24 tiles. Requires 12 × 8 clear tiles.",
]


static func is_reward_tool(group: int, subtool: int) -> bool:
	return group == 5 and subtool >= FIRST_TOOL and subtool < LandmarkRules.TOOL + 2 * LandmarkRules.COUNT


static func enabled(document: Sc2File) -> bool:
	return document != null and document.find_chunk("XEXP") != null


static func enable(document: Sc2File) -> String:
	if not document.is_sc2x():
		return "Expanded requires an SC2X city."
	if enabled(document):
		return ""
	var data := PackedByteArray()
	data.resize(LEGACY_SIZE)
	data[0] = 69
	data[1] = 88
	data[2] = 80
	data[3] = 49
	BinaryData.write_u32_be(data, 8, document.misc_u32(Sc2MiscLayout.CITY_DAYS) / 25)
	var chunk := Sc2Chunk.new()
	chunk.chunk_id = "XEXP"
	chunk.set_decoded_payload(data)
	document.chunks.append(chunk)
	document.invalidate_chunk_cache()
	if FEATURE not in document.sc2x_metadata.required_features:
		document.sc2x_metadata.required_features.append(FEATURE)
	var city := CityState.from_document(document)
	if not city.is_valid():
		return city.load_error
	NativeSimulationBridge.run("expanded.unlock", city, null, null, null)
	return ""


static func data(city: CityState) -> PackedByteArray:
	if city == null or not enabled(city.document):
		return PackedByteArray()
	return city.document.find_chunk("XEXP").decoded_payload


static func available(city: CityState, kind: int) -> bool:
	var bytes := data(city)
	if not _unlocked(bytes, kind):
		return false
	return kind == MALL and bytes.size() == LEGACY_SIZE or BinaryData.read_u32_be(bytes, 32 + kind * 16) == 0


static func _unlocked(bytes: PackedByteArray, kind: int) -> bool:
	if bytes.size() not in [LEGACY_SIZE, MALL_SIZE, LandmarkRules.SIZE] or kind < 0 or kind >= NAMES.size():
		return false
	if kind == MALL and BinaryData.read_u32_be(bytes, 4) >= THRESHOLDS[MALL]:
		return true
	return BinaryData.read_u32_be(bytes, 12) & (1 << kind) != 0


static func visible_reward(city: CityState, kind: int) -> bool:
	var bytes := data(city)
	var position := ORDER.find(kind)
	return not bytes.is_empty() and (position == 0 or (position > 0 and _unlocked(bytes, ORDER[position - 1])))


static func dimensions(kind: int, width: int) -> Vector2i:
	return Vector2i(width, 20 - width if kind == MALL else width)


static func site(bytes: PackedByteArray, kind: int) -> Rect2i:
	if kind >= LandmarkRules.FIRST:
		return LandmarkRules.site(bytes, kind - LandmarkRules.FIRST)
	var offset := 32 + kind * 16
	if offset + 16 > bytes.size() or BinaryData.read_u32_be(bytes, offset) == 0:
		return Rect2i()
	var width: int = AREAS[kind]
	if kind == MALL and BinaryData.read_u32_be(bytes, 176) == 1:
		width = 8
	return Rect2i(Vector2i(BinaryData.read_u32_be(bytes, offset + 4), BinaryData.read_u32_be(bytes, offset + 8)),
		dimensions(kind, width))


static func render_records(city: CityState) -> PackedInt32Array:
	var bytes := data(city)
	var records := PackedInt32Array()
	if bytes.size() not in [LEGACY_SIZE, MALL_SIZE, LandmarkRules.SIZE]:
		return records
	var count := NAMES.size() + (LandmarkRules.COUNT if bytes.size() == LandmarkRules.SIZE else 0)
	for kind in count:
		var rect := site(bytes, kind)
		if not rect.has_area():
			continue
		var x := rect.position.x
		var y := rect.position.y
		# Display copies may hide buildings for a map overlay.
		if city.building_id(x, y) == BuildingTileIds.STATUE:
			var construction := kind >= LandmarkRules.FIRST and kind == LandmarkRules.FIRST + LandmarkRules.project(bytes)
			records.append_array(PackedInt32Array([32 if construction else kind, x, y, rect.size.x]))
	return records


static func at(city: CityState, point: Vector2i) -> int:
	var records := render_records(city)
	for offset in range(0, records.size(), 4):
		if Rect2i(Vector2i(records[offset + 1], records[offset + 2]), dimensions(records[offset], records[offset + 3])).has_point(point):
			return LandmarkRules.FIRST + LandmarkRules.project(data(city)) if records[offset] == 32 else records[offset]
	return -1


static func budget(city: CityState) -> Dictionary:
	var bytes := data(city)
	var annual := 0
	if bytes.size() not in [LEGACY_SIZE, MALL_SIZE, LandmarkRules.SIZE]:
		return {"annual": 0, "ytd": 0, "estimated": 0, "remaining": 0}
	for kind in NAMES.size():
		if site(bytes, kind).has_area():
			annual += UPKEEP[kind]
	var ytd := BinaryData.read_u32_be(bytes, 24) if BinaryData.read_u32_be(bytes, 28) == city.age_in_days() / 300 else 0
	# The current month is already settled; newly placed buildings start next month.
	var remaining := annual / 12 * (11 - city.age_in_days() / 25 % 12)
	return {"annual": annual, "ytd": ytd, "estimated": ytd + remaining, "remaining": remaining}


static func details(kind: int) -> String:
	return "%s\n%s\n%s\n%s" % [TranslationServer.translate(EFFECTS[kind]),
		TranslationServer.translate("Unlocks at %s residents, including arcologies.") % DisplayNumberFormat.format(THRESHOLDS[kind]),
		TranslationServer.translate("Annual upkeep: $%d (charged monthly).") % UPKEEP[kind],
		TranslationServer.translate("Requires power and paid upkeep. One per city. Rebuilding keeps the same construction cost.")]


static func operating_status(city: CityState, kind: int) -> String:
	var bytes := data(city)
	if BinaryData.read_u32_be(bytes, 44 + kind * 16) == 0:
		return TranslationServer.translate("Inactive: upkeep not paid.")
	var x := BinaryData.read_u32_be(bytes, 36 + kind * 16)
	var y := BinaryData.read_u32_be(bytes, 40 + kind * 16)
	var rect := site(bytes, kind)
	for dx in rect.size.x:
		for dy in rect.size.y:
			if city.tile_flags[city.index_of(x + dx, y + dy)] & Sc2TileFlags.POWERED != 0:
				return TranslationServer.translate("Operating: power and upkeep supplied.")
	return TranslationServer.translate("Inactive: no power.")
