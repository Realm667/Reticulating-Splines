class_name CityLifeGeometry
extends RefCounted
## Read-only geometry changes shared by decorative roads and light receivers.
@warning_ignore_start("integer_division")

var reset := false
var edited: Dictionary[Vector2i, bool] = {}
var _signature: Array = []
var _layout: Array = []
var _planes: Array[PackedByteArray] = []
static var _recent: Array[Dictionary] = []
const SHARED_TRANSITIONS := 4
const CHUNKS := ["ALTM", "XBLD", "XTER", "XZON", "XBIT"]


func sync(city: CityState) -> Dictionary[Vector2i, bool]:
	var changed: Dictionary[Vector2i, bool] = {}
	edited = {}
	reset = false
	var layout := [city.get_instance_id(), city.map_size, city.compass_rotation(), city.visible_altitude_levels]
	var revision := [layout, city.mirror_signature(CHUNKS)]
	if revision == _signature:
		return changed
	# Several presentation caches observe the same completed city revision.
	# Reuse that exact before/after comparison, retaining owned byte snapshots.
	# A hidden direction with an older revision still compares its own history.
	for transition in _recent:
		if transition.before == _signature and transition.after == revision:
			_signature = revision
			_layout = layout
			_planes = transition.planes
			reset = transition.reset
			edited = transition.edited.duplicate()
			return transition.changed.duplicate()
	var previous := _signature
	_signature = revision
	# Snapshot only modified mirrors. Previous planes are already owned and
	# immutable. The display altitude override has no chunk revision.
	var planes: Array[PackedByteArray] = []
	reset = layout != _layout or _planes.size() != CHUNKS.size() + 1
	# A missing chunk uses a one-word hash instead of an id/revision pair.
	# In that case the signature has variable offsets, so compare every plane.
	var full_size := 1 + 2 * CHUNKS.size()
	var paired: bool = not reset and revision[1].size() == full_size and previous[1].size() == full_size
	for plane in CHUNKS.size():
		var offset := 1 + 2 * plane
		if paired and revision[1][offset] == previous[1][offset] and revision[1][offset + 1] == previous[1][offset + 1]:
			planes.append(_planes[plane])
			continue
		match CHUNKS[plane]:
			"ALTM": planes.append(city.altitude_words.to_byte_array())
			"XBLD": planes.append(city.buildings.duplicate())
			"XTER": planes.append(city.terrain.duplicate())
			"XZON": planes.append(city.zones.duplicate())
			"XBIT": planes.append(city.tile_flags.duplicate())
	planes.append(city.object_altitude_overrides.to_byte_array())
	if not reset:
		for plane in planes.size():
			if is_same(planes[plane], _planes[plane]):
				continue
			if planes[plane].size() != _planes[plane].size():
				reset = true
				break
			var mask := Sc2ZoneLayout.CORNERS_MASK if plane == 3 else (Sc2TileFlags.FLIPPED | Sc2TileFlags.WATER if plane == 4 else 255)
			var indices := NativeCityChanges.changed_cells(_planes[plane], planes[plane], 4 if plane in [0, 5] else 1, mask)
			if indices.size() > 1024:
				reset = true
				break
			for index in indices:
				var tile := Vector2i(index / city.map_size, index % city.map_size)
				edited[tile] = true
				for x in range(-1, 2):
					for y in range(-1, 2):
						changed[tile + Vector2i(x, y)] = true
	_planes = planes
	_layout = layout
	_recent.append({"before": previous, "after": revision, "planes": planes,
		"changed": changed.duplicate(), "edited": edited.duplicate(), "reset": reset})
	if _recent.size() > SHARED_TRANSITIONS:
		_recent.pop_front()
	return changed
