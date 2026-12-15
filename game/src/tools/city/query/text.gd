class_name QueryText
extends QueryConstants
## The text of the query dialog. The native simulation library holds the
## rules; see native/core/sim/src/sim/tools/query/text.rs.


static func format_text(info: QueryResult) -> String:
	var text: String = NativeCityTools.query_text(info)
	if info.kind == "expanded":
		var split := text.find("Advanced tile data")
		text = text.left(split) if split >= 0 else text
		text += "\n" + "\n".join(info.lines)
	return text


static func upgrade_overview(query_text: String, value: Dictionary) -> String:
	# Specific queries include a cached annual statistic. Only the Expanded
	# overview replaces it with the current funded quote. Keep raw data intact.
	var lines := query_text.split("\n")
	var summary := PackedStringArray([lines[0]])
	for i in range(1, lines.size()):
		if lines[i] == "Advanced tile data":
			break
		if lines[i].get_slice(":", 0).strip_edges() != "Annual Cost":
			summary.append(lines[i])

	return "\n".join(summary) + BuildingUpgrades.details(value)


static func specific_sound_events(tile_id: int, statistic_0: int) -> Array[int]:
	var result: Array[int] = []
	result.assign(Array(NativeCityTools.query_sound_events(tile_id, statistic_0)))

	return result


static func expand_specific_template(
	city: CityState, microsim: CityRecords.Microsim, template: String
) -> String:
	var args := {
		"tile_id": microsim.tile_id, "stat_0": microsim.stat_0, "stat_1": microsim.stat_1,
		"stat_2": microsim.stat_2, "stat_3": microsim.stat_3, "template": template,
	}

	return NativeSimulationBridge.run("query.template", city, null, null, null, args).result


static func tile_name(city: CityState, point: Vector2i, building := -1) -> String:
	if city == null or city.index_of(point.x, point.y) < 0:
		return ""

	var reward := ExpandedRules.at(city, point)
	if reward >= 0:
		return LandmarkRules.title(city, reward - LandmarkRules.FIRST) if reward >= LandmarkRules.FIRST else ExpandedRules.NAMES[reward]
	return NativeSimulationBridge.run("query.tile_name", city, null, null, null, {"point": point, "building": building}).result
