class_name CityAchievementObservations
extends RefCounted
## Connects accepted edits and committed simulation results to the goal rules.

@warning_ignore_start("integer_division")

const Checks = preload("res://src/model/city_achievement_checks.gd")
const T = preload("res://src/tools/shared/building_tile_ids.gd")
const DAYS := CityCalendar.DAYS_PER_YEAR
const MONTH := CityCalendar.DAYS_PER_MONTH
const TREE := 8
const INDUSTRY := 1
const CONVERTED := 2
const GAP := 4
const FIRE := 0xff

var _source: WeakRef
var source: CityAchievements:
	get:
		return _source.get_ref() as CityAchievements
var area: Dictionary
var markers := PackedByteArray()
var _markers_changed := false
var _before := PackedByteArray()
var _before_zones := PackedByteArray()
var _rotation := 0
var _year_report: Dictionary = {}
var _map_dirty := true
var _last_map_month := -1


func _init(achievements: CityAchievements) -> void:
	_source = weakref(achievements)
	var id := source.area_id()
	var ledger := source.ledger
	if not ledger.goal_progress.has(id):
		ledger.goal_progress[id] = {}
	area = ledger.goal_progress[id]
	var city := source.city
	var n := city.buildings.size()
	var encoded: Variant = area.get("markers", "")
	if encoded is String and not encoded.is_empty():
		markers = Marshalls.base64_to_raw(encoded).decompress(n, FileAccess.COMPRESSION_DEFLATE)
	if markers.size() != n:
		markers.resize(n)
	if not area.has("trees") and city.age_in_days() == 0:
		var total := 0
		for i in n:
			if city.buildings[i] >= T.TREES_1 and city.buildings[i] <= T.TREES_7:
				markers[_canonical(i)] |= TREE
				total += 1
		area.trees = total
		_markers_changed = total > 0
	_map_dirty = true


func prepare() -> void:
	_before = source.city.buildings
	_before_zones = source.city.zones
	_rotation = source.city.compass_rotation()
	var day := source.city.age_in_days()
	var position := day % DAYS
	if (position >= DAYS - MONTH or position == 0) \
			and source.city.document.misc_u32(Sc2MiscLayout.YEAR_END) != 0:
		var year := source.city.founding_year() + day / DAYS - int(position == 0)
		if _year_report.get("year", -1) != year:
			_year_report = _fiscal_snapshot(year)


func map_changed() -> bool:
	var city := source.city
	if _before.size() != city.buildings.size() or _rotation != city.compass_rotation() or _before == city.buildings:
		return false
	_map_dirty = true
	if source.ledger.qualifies("rezoning") and source.ledger.qualifies("gap_fill"):
		return false
	var changed := false
	var size := city.map_size
	for i in city.buildings.size():
		if _before[i] == city.buildings[i]:
			continue
		var old_usage := CityAchievementMap.usage(_before[i], _before_zones[i])
		var new_usage := CityAchievementMap.usage(city.buildings[i], city.zones[i])
		if old_usage != 3 and new_usage not in [1, 2]:
			continue
		var key := _canonical(i)
		var flags := int(markers[key])
		if old_usage == 3 and new_usage != 3 and not source.ledger.qualifies("rezoning"):
			flags |= INDUSTRY
		if new_usage in [1, 2] and old_usage != new_usage:
			if flags & INDUSTRY and not flags & CONVERTED:
				flags |= CONVERTED
				area.converted = int(area.get("converted", 0)) + 1
			if _before[i] == T.EMPTY and not flags & GAP and _built_neighbors(i, size) >= 3:
				flags |= GAP
				area.gaps = int(area.get("gaps", 0)) + 1
		if markers[key] != flags:
			markers[key] = flags
			changed = true
	_markers_changed = _markers_changed or changed
	return changed


func _built_neighbors(index: int, size: int) -> int:
	var x := index / size
	var y := index % size
	var count := 0
	for delta: Vector2i in CityAchievementMap.DIR:
		var a := x + delta.x
		var b := y + delta.y
		if a >= 0 and b >= 0 and a < size and b < size and CityAchievementMap.built(_before[a * size + b]):
			count += 1
	return count


func _canonical(index: int) -> int:
	var edge := source.city.map_size
	var p := Vector2i(index / edge, index % edge)
	for turn in source.city.compass_rotation():
		p = CityRotationCommand.rotate_point(p, edge, false)
	return p.x * edge + p.y


func flush() -> bool:
	if not _markers_changed:
		return false
	area.markers = Marshalls.raw_to_base64(markers.compress(FileAccess.COMPRESSION_DEFLATE))
	_markers_changed = false
	return true


func map_goals(force := false) -> PackedStringArray:
	var month := source.city.age_in_days() / MONTH
	if not force and not _map_dirty and _last_map_month == month:
		return PackedStringArray()
	_last_map_month = month
	_map_dirty = false
	var map := CityAchievementMap.new(source.city)
	var m := map.metrics(source.ledger.earned)
	var industry := _industry(source.city.document)
	m.merge(industry, true)
	m.merge(_regional(map), true)
	m.age = source.city.age_in_days()
	m.converted = int(area.get("converted", 0))
	m.gaps = int(area.get("gaps", 0))
	m.import_population = source.ledger.classic_population
	m.initial_trees = int(area.get("trees", 0))
	m.retained_trees = 0
	if m.initial_trees > 0 and m.age >= 20 * DAYS and not source.ledger.qualifies("forest"):
		for i in map.trees:
			m.retained_trees += int((markers[map.canonical(i)] & TREE) != 0)
	return Checks.map_goals(m)


func building(result: BuildingEditResult) -> bool:
	if result.ok and not result.free_mode and result.tile_id == T.CITY_HALL and result.site.has_area():
		area.hall = _canonical(result.site.position.x * source.city.map_size + result.site.position.y)
		area.hall_epoch = source.city.age_in_days()
		return true
	return false


func dispatch(result: DispatchEditResult) -> bool:
	if result.thing_type != Sc2ThingLayout.Type.FIRE or not result.ok or _fire_count() < 10:
		return false
	area.fire_day = source.city.age_in_days()
	return true


func disaster_started() -> void:
	var coverage_ok := int(area.get("power", -1)) >= 95 and int(area.get("water", -1)) >= 95
	area.disaster_day = source.city.age_in_days() if coverage_ok else -1
	area.outage_day = -1


func _fire_count() -> int:
	return OverlayData.occurrences(source.city.text_overlays, FIRE)


func tick_events(tick: SimulationTickResult, scenario_wins: int) -> PackedStringArray:
	var launched := 0
	for launch in tick.launch_results:
		if launch.ok:
			launched += launch.launched_structures
	for day in tick.day_results:
		var annual := day.phase_results.get("annual_microsim") as MicrosimAnnualPhase.Result
		if annual != null and annual.ok:
			launched += annual.launched_structures
	var fire_day := int(area.get("fire_day", -1))
	var now := source.city.age_in_days()
	var outage := int(area.get("outage_day", -1))
	var fires := -1
	if fire_day >= 0 and (not tick.disaster_results.is_empty() or not tick.day_results.is_empty()) and now - fire_day <= 30:
		fires = _fire_count()
	return Checks.events({"launched": launched, "wins": scenario_wins, "victory": scenario_wins >= 3,
		"outage": outage >= 0, "elapsed": now - outage,
		"power": int(area.get("power", -1)) if int(area.get("power_day", -1)) >= outage else -1,
		"water": int(area.get("water", -1)) if int(area.get("water_day", -1)) >= outage else -1,
		"dispatched": fire_day >= 0, "fire_elapsed": now - fire_day, "fires": fires})


func power(day: int, result: PowerPhase.Result) -> PackedStringArray:
	var month := day / MONTH
	if month <= int(area.get("pmonth", -1)):
		return PackedStringArray()
	_coverage("power", day, result.supplied_consumers, result.consumers)
	var tiles := source.city.buildings
	var renewable := tiles.has(T.WIND_POWER) or tiles.has(T.SOLAR_POWER) \
		or tiles.has(T.HYDRO_POWER_1) or tiles.has(T.HYDRO_POWER_2)
	for id in range(T.GAS_POWER, T.COAL_POWER + 1):
		if id != T.SOLAR_POWER and tiles.has(id):
			renewable = false
			break
	return Checks.power({"month": month, "served": result.supplied_consumers, "consumers": result.consumers,
		"renewable": renewable, "population": source.city.population(), "usage": result.usage_percent,
		"generation": result.generation, "coal": tiles.count(T.COAL_POWER), "solar": tiles.count(T.SOLAR_POWER)}, area)


func water(day: int, result: WaterPhase.Result) -> PackedStringArray:
	var month := day / MONTH
	if month <= int(area.get("wmonth", -1)):
		return PackedStringArray()
	_coverage("water", day, result.watered_consumers, result.consumers)
	var tiles := source.city.buildings
	return Checks.water({"month": month, "served": result.watered_consumers, "consumers": result.consumers,
		"capacity": result.treatment_capacity, "population": source.city.population(),
		"only_desal": tiles.has(T.DESALINIZATION) and not tiles.has(T.WATER_PUMP) and not tiles.has(T.WATER_TOWER)}, area)


func _coverage(kind: String, day: int, served: int, consumers: int) -> void:
	var score := CityAchievementLedger.coverage(served, consumers)
	area[kind] = score
	area[kind + "_day"] = day
	var start := int(area.get("disaster_day", -1))
	if start >= 0 and day >= start and day - start <= 30 and score >= 0 and score < 95 and int(area.get("outage_day", -1)) < 0:
		area.outage_day = day


func year(year_value: int, budget: BudgetPhase.Result) -> PackedStringArray:
	var history: Array = area.get("years", [])
	if year_value < source.city.founding_year() or (not history.is_empty() and history.back().year >= year_value):
		return PackedStringArray()
	var fiscal := _year_report
	if fiscal.get("year", -1) != year_value:
		fiscal = _fiscal_snapshot(year_value)
	var m := _annual_metrics(year_value, fiscal)
	m.funds = budget.funds_after
	var campaign := source.app.regions.campaign
	var purchased := false
	var admin := 0
	if campaign != null:
		purchased = campaign.first_cells.get(ApplicationRegions.LOCAL_OWNER, "") != source.area_id()
		if purchased:
			var year_start := (year_value - source.city.founding_year()) * DAYS
			admin = RegionRules.administration_due(campaign.acquired.get(source.area_id(), year_start),
				year_start, year_start + DAYS, DAYS)
	m.purchased = purchased
	m.areas = source.area_count()
	m.surplus = budget.funds_after - budget.funds_before - admin
	var out := Checks.yearly(m, history, area)
	if not history.is_empty():
		history.back().erase("shores")
	history.append(m)
	area.years = history.slice(maxi(0, history.size() - 11))
	return out


func _fiscal_snapshot(year_value: int) -> Dictionary:
	var city := source.city
	var budget := BudgetReport.capture(city, BudgetPhase.funding_values(city))
	var rates: Array = Array(budget.funding.slice(0, 3))
	var highest := rates.duplicate()
	var lowest := rates.duplicate()
	var booked_tax := 0
	var expenses := 0
	for i in budget.history.size():
		var actual := 0
		for month in budget.actual_months:
			actual += budget.history[i][month]
			if i < 3:
				highest[i] = maxi(highest[i], budget.history_rates[i][month])
				lowest[i] = mini(lowest[i], budget.history_rates[i][month])
		if i < 3:
			booked_tax += actual
		elif actual < 0:
			expenses -= actual
	return {"year": year_value, "tax": booked_tax, "rates": rates, "tax_min": lowest,
		"tax_max": highest, "expenses": expenses, "fiscal_complete": budget.actual_months == CityCalendar.MONTHS_PER_YEAR}


func _annual_metrics(year_value: int, fiscal: Dictionary) -> Dictionary:
	var city := source.city
	var land := _annual_land(city)
	var hall := int(area.get("hall", -1))
	if hall >= 0:
		if hall >= city.buildings.size():
			hall = -1
		else:
			var edge := city.map_size
			var point := Vector2i(hall / edge, hall % edge)
			for turn in city.compass_rotation():
				point = CityRotationCommand.rotate_point(point, edge, true)
			if city.buildings[point.x * edge + point.y] != T.CITY_HALL:
				hall = -1
	var industry := _industry(city.document)
	var graph := city.document.find_chunk("XGRP")
	var crime := BinaryData.read_u32_be(graph.decoded_payload, 7 * Sc2GraphLayout.SERIES_SIZE) if graph != null else -1
	return {"year": year_value, "built": land.built, "population": city.population(),
		"traffic": city.document.misc_u32(Sc2MiscLayout.CITY_TRAFFIC), "crime": crime,
		"life": city.document.misc_u32(Sc2MiscLayout.WORKFORCE_LIFE_EXPECTANCY),
		"jobs": city.document.misc_i32(Sc2MiscLayout.UNEMPLOYMENT), "tax": fiscal.tax,
		"rates": fiscal.rates, "tax_min": fiscal.tax_min, "tax_max": fiscal.tax_max, "expenses": fiscal.expenses,
		"fiscal_complete": fiscal.fiscal_complete,
		"industry_total": industry.industry_total, "electronics": industry.electronics,
		"hall": hall, "hall_epoch": int(area.get("hall_epoch", -1)), "shores": land.shores}


static func _annual_land(city: CityState) -> Dictionary:
	var sums := {}
	var developed := 0
	var raw := city.document.find_chunk("XPLT")
	var pollution := raw.decoded_payload if raw != null else PackedByteArray()
	var edge := city.map_size
	var grid_edge := CityDataGrid.edge(pollution, edge)
	var scale := edge / maxi(1, grid_edge)
	var turns := city.compass_rotation()
	var buildings := city.buildings
	var flags := city.tile_flags
	for i in buildings.size():
		if not CityAchievementMap.built(buildings[i]):
			continue
		developed += 1
		if grid_edge == 0 or not CityAchievementGeography.is_shore(flags, i, edge):
			continue
		var point := Vector2i(i / edge, i % edge)
		var sample := (point.x / scale) * grid_edge + point.y / scale
		for turn in turns:
			point = CityRotationCommand.rotate_point(point, edge, false)
		var key := "%d,%d" % [point.x / 16, point.y / 16]
		var sample_sum: Array = sums.get(key, [0, 0])
		sample_sum[0] += int(pollution[sample])
		sample_sum[1] += 1
		sums[key] = sample_sum
	return {"built": developed, "shores": sums}


static func _industry(document: Sc2File) -> Dictionary:
	var values := PackedInt64Array()
	var total := 0
	for i in 11:
		var amount := document.misc_u32(Sc2MiscLayout.INDUSTRIES + i * Sc2IndustryLayout.RECORD_SIZE + Sc2IndustryLayout.RATIO)
		total += amount
		values.append(amount)
	var qualifying := 0
	var largest := 0
	if total > 0:
		for value in values:
			qualifying += int(value * 100 >= total * 5)
			largest = maxi(largest, value * 10000 / total)
	return {"industry_total": total, "industry_count": qualifying, "largest_industry": largest,
		"electronics": values[9] * 10000 / total if total > 0 else 0}


func _regional(active: CityAchievementMap) -> Dictionary:
	var result := {"region_links": false, "region_mix": false}
	var campaign := source.app.regions.campaign
	if campaign == null or not ExpandedRules.enabled(source.city.document):
		return result
	var owned := campaign.own_count(ApplicationRegions.LOCAL_OWNER)
	if owned < 2:
		return result
	var dominant := {}
	for id: String in campaign.documents:
		if campaign.owners.get(id) != ApplicationRegions.LOCAL_OWNER:
			continue
		var doc: Sc2File = campaign.documents[id]
		if owned >= 3 and not source.ledger.qualifies("region_mix"):
			var towns := active if doc == active.city.document else CityAchievementMap.new(CityState.from_document(doc), false)
			var counts := towns.zone_counts
			if counts[0] + counts[1] + counts[2] >= 500:
				for use in 3:
					if counts[use] > counts[(use + 1) % 3] and counts[use] > counts[(use + 2) % 3]:
						dominant[use] = true
		if not source.ledger.qualifies("region_links"):
			var p := RegionRules.cell(id)
			for d in [1, 2]:
				var neighbor := RegionRules.key(p + RegionRules.DIRECTIONS[d])
				if campaign.owners.get(neighbor) != ApplicationRegions.LOCAL_OWNER:
					continue
				var other: Sc2File = campaign.documents[neighbor]
				var modes := 0
				for along in mini(doc.map_size, other.map_size):
					modes |= RegionCampaign._edge_network(doc, d, along) & RegionCampaign._edge_network(other, (d + 2) % 4, along)
					if modes == 7:
						result.region_links = true
						break
	result.region_mix = dominant.size() == 3
	return result
