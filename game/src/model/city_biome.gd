class_name CityBiome
extends RefCounted
## Optional presentation metadata. Never part of terrain generation or simulation.

enum Kind { STANDARD, GRANITE, HIGHLAND, BOREAL }
const ENTRY := "rs-biome-v1.txt"
const KEYS := ["standard", "granite-coast", "dry-highlands", "boreal-forest"]
const TITLES := ["Standard", "Granite coast", "Dry highlands", "Boreal forest"]


static func read(document: Sc2File) -> int:
	if not ExpandedRules.enabled(document) or not document.sc2x_extra_entries.has(ENTRY):
		return Kind.STANDARD
	var raw := document.sc2x_extra_entries[ENTRY]
	for i in range(1, KEYS.size()):
		if raw == KEYS[i].to_ascii_buffer():
			return i
	return Kind.STANDARD


static func assign_new_city(document: Sc2File, kind: int) -> void:
	if ExpandedRules.enabled(document) and kind > Kind.STANDARD and kind < KEYS.size():
		document.sc2x_extra_entries[ENTRY] = KEYS[kind].to_ascii_buffer()
