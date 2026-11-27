class_name CityAchievementLedger
extends RefCounted
## City-owned presentation metadata. The original simulation never reads it.

@warning_ignore_start("integer_division")

const ENTRY := "city-achievements.json"
const CLASSIC_CHUNK := "RSAC"
const VERSION := 1
const UNKNOWN_DATE := -1
const IDS := CityAchievementGoals.IDS
const POPULATION_GOALS := [1000, 10000, 50000, 100000]
const EXPANDED_IDS := CityAchievementGoals.EXPANDED
const EDUCATION_GOAL := 110
const EDUCATION_POPULATION := 10000
const EDUCATION_YEARS := 3
const JUBILEE_YEARS := 25
const POLLUTION_REDUCTION := 25
const MAX_BYTES := 8 * 1024 * 1024
const MAX_DAY := 0xffffffff

var earned: Dictionary[String, int] = {}
var city_key := ""
var goal_progress: Dictionary[String, Dictionary] = {}
var classic_population := -1
var scenario_key := ""
var growth_days := PackedInt64Array()
var budget_year := -1
var budget_streak := 0
var budget_balances := PackedInt64Array()
var utility_month := -1
var utility_streak := 0
var power_month := -1
var power_area := ""
var utility_area := ""
var power_coverage := -1
var water_coverage := -1
var recoveries: Dictionary[String, Dictionary] = {}
var civic_years: Dictionary[String, Dictionary] = {}
var writable := true


static func read(document: Sc2File) -> CityAchievementLedger:
	var ledger := CityAchievementLedger.new()
	var raw := document.sc2x_extra_entries.get(ENTRY, PackedByteArray()) as PackedByteArray
	if not document.is_sc2x():
		var chunk := document.find_chunk(CLASSIC_CHUNK)
		if chunk != null:
			raw = chunk.decoded_payload
	if raw.is_empty():
		return ledger
	if raw.size() > MAX_BYTES:
		ledger.writable = false
		return ledger
	var data: Variant = JSON.parse_string(raw.get_string_from_utf8())
	if not data is Dictionary or data.get("version") != VERSION:
		ledger.writable = false
		return ledger
	if valid_city_key(data.get("city_key")):
		ledger.city_key = data.city_key
	if valid_city_key(data.get("scenario_key")):
		ledger.scenario_key = data.scenario_key
	ledger.classic_population = _integer(data.get("classic_population"), -1, MAX_DAY)
	var goal_progress_data: Variant = data.get("goal_progress")
	if goal_progress_data is Dictionary:
		for area: Variant in goal_progress_data.keys().slice(0, 49):
			if area is String and area.length() <= 16 and goal_progress_data[area] is Dictionary:
				ledger.goal_progress[area] = goal_progress_data[area]
	var days: Variant = data.get("growth")
	if days is Array:
		for day: Variant in days.slice(0, POPULATION_GOALS.size()):
			ledger.growth_days.append(_integer(day, UNKNOWN_DATE, MAX_DAY))
	var stored_earned: Variant = data.get("earned")
	if stored_earned is Dictionary:
		for id: String in IDS:
			if id != "growth" and stored_earned.has(id):
				ledger.earned[id] = _integer(stored_earned[id], UNKNOWN_DATE, MAX_DAY)
	ledger.budget_year = _integer(data.get("budget_year"), -1, 100000000)
	ledger.budget_streak = _integer(data.get("budget_streak"), 0, 3)
	var balances: Variant = data.get("budget_balances")
	if balances is Array:
		for amount: Variant in balances.slice(0, ledger.budget_streak):
			ledger.budget_balances.append(_integer(amount, 0, MAX_DAY))
	ledger.utility_month = _integer(data.get("utility_month"), -1, MAX_DAY / CityCalendar.DAYS_PER_MONTH)
	ledger.utility_streak = _integer(data.get("utility_streak"), 0, 12)
	ledger.power_month = _integer(data.get("power_month"), -1, MAX_DAY / CityCalendar.DAYS_PER_MONTH)
	ledger.power_area = str(data.get("power_area", "")).left(16)
	ledger.utility_area = str(data.get("utility_area", "")).left(16)
	ledger.power_coverage = _integer(data.get("power_coverage"), -1, 100)
	ledger.water_coverage = _integer(data.get("water_coverage"), -1, 100)
	var saved_recoveries: Variant = data.get("recovery")
	if saved_recoveries is Dictionary:
		for key: Variant in saved_recoveries.keys().slice(0, 49):
			if not key is String or str(key).length() > 16 or not saved_recoveries[key] is Dictionary:
				continue
			var target: Dictionary = saved_recoveries[key]
			var area := _integer(target.get("area"), 0, 4096 * 4096)
			if area > 0:
				ledger.recoveries[key] = {"area": area, "population": _integer(target.get("population"), 0, MAX_DAY * 2),
					"damage": target.get("damage") == true}
	var saved_years: Variant = data.get("civic_years")
	if saved_years is Dictionary:
		for key: Variant in saved_years.keys().slice(0, 49):
			if not key is String or str(key).length() > 16 or not saved_years[key] is Dictionary:
				continue
			var record: Dictionary = saved_years[key]
			ledger.civic_years[key] = {
				"year": _integer(record.get("year"), -1, 100000000),
				"education": _integer(record.get("education"), 0, 255),
				"education_years": _integer(record.get("education_years"), 0, EDUCATION_YEARS),
				"pollution": _integer(record.get("pollution"), 0, MAX_DAY),
				"population": _integer(record.get("population"), 0, MAX_DAY * 2),
				"baseline_pollution": _integer(record.get("baseline_pollution"), 0, MAX_DAY),
				"baseline_population": _integer(record.get("baseline_population"), 0, MAX_DAY * 2),
			}
	return ledger


static func _integer(value: Variant, low: int, high: int) -> int:
	return int(value) if (value is int or value is float) and value >= low and value <= high and value == floor(value) else low


static func valid_city_key(value: Variant) -> bool:
	return value is String and value.length() == 64 and value.is_valid_hex_number(false)


func store(document: Sc2File) -> void:
	if not writable:
		return
	var raw := JSON.stringify({"version": VERSION, "city_key": city_key, "earned": earned, "growth": Array(growth_days),
		"goal_progress": goal_progress, "classic_population": classic_population, "scenario_key": scenario_key,
		"budget_year": budget_year, "budget_streak": budget_streak, "budget_balances": Array(budget_balances),
		"utility_month": utility_month, "utility_streak": utility_streak, "power_month": power_month,
		"power_area": power_area, "utility_area": utility_area,
		"power_coverage": power_coverage, "water_coverage": water_coverage, "recovery": recoveries,
		"civic_years": civic_years}).to_utf8_buffer()
	if document.is_sc2x():
		document.sc2x_extra_entries[ENTRY] = raw
		return
	var chunk := document.find_chunk(CLASSIC_CHUNK)
	if chunk == null:
		chunk = Sc2Chunk.new()
		chunk.chunk_id = CLASSIC_CHUNK
		document.chunks.append(chunk)
		document.invalidate_chunk_cache()
	chunk.set_decoded_payload(raw, true)


static func promote(source: Sc2File, converted: Sc2File) -> void:
	var chunk := source.find_chunk(CLASSIC_CHUNK)
	if chunk == null:
		return
	converted.sc2x_extra_entries[ENTRY] = chunk.decoded_payload
	for index in range(converted.sc2x_preserved.size() - 1, -1, -1):
		if converted.sc2x_preserved[index].get("chunk_id") == CLASSIC_CHUNK:
			converted.sc2x_preserved.remove_at(index)


func qualifies(id: String) -> bool:
	return not growth_days.is_empty() if id == "growth" else earned.has(id)


func award(id: String, day: int) -> bool:
	if not writable or earned.has(id) or id == "growth" or id not in IDS:
		return false
	earned[id] = day
	return true


func update_growth(population: int, day: int) -> bool:
	var changed := false
	while writable and growth_days.size() < POPULATION_GOALS.size() and population >= POPULATION_GOALS[growth_days.size()]:
		growth_days.append(day)
		changed = true
	return changed


func settle_budget(year: int, amount: int, day: int) -> bool:
	if not writable or qualifies("budget") or year <= budget_year:
		return false
	if year != budget_year + 1 or amount <= 0:
		budget_balances.clear()
	budget_year = year
	if amount > 0:
		budget_balances.append(amount)
	budget_streak = budget_balances.size()
	if budget_streak >= 3:
		award("budget", day)
	return true


static func coverage(served: int, consumers: int) -> int:
	return clampi(served * 100 / consumers, 0, 100) if consumers > 0 else 0


func record_power(month: int, served: int, consumers: int, area: String) -> bool:
	if not writable or qualifies("utilities") or month < power_month or (month == power_month and area == power_area):
		return false
	power_month = month
	power_area = area
	power_coverage = coverage(served, consumers)
	return true


func record_water(month: int, served: int, consumers: int, population: int, day: int, area: String) -> bool:
	if not writable or qualifies("utilities") or month <= utility_month:
		return false
	if month != utility_month + 1 or area != utility_area:
		utility_streak = 0
	utility_area = area
	water_coverage = coverage(served, consumers)
	utility_month = month
	utility_streak = utility_streak + 1 if (power_month == month and power_area == area
		and power_coverage >= 95 and water_coverage >= 95 and population >= 5000) else 0
	if utility_streak >= 12:
		award("utilities", day)
	return true


func start_recovery(area: String, population: int, developed: int) -> bool:
	if not writable or qualifies("recovery") or developed <= 0:
		return false
	if recoveries.get(area, {}).get("damage", false):
		return false
	recoveries[area] = {"area": developed, "population": population, "damage": false}
	return true


func mark_damage(area: String) -> bool:
	if not recoveries.has(area) or recoveries[area].damage:
		return false
	recoveries[area].damage = true
	return true


func update_recovery(area: String, population: int, developed: int, disaster_active: bool, day: int) -> bool:
	if not recoveries.has(area) or disaster_active:
		return false
	var target := recoveries[area]
	if not target.damage:
		recoveries.erase(area)
		return true
	if population < target.population or developed < target.area:
		return false
	recoveries.clear()
	return award("recovery", day)


func awards_in_year(founding_year: int, year: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for stage in growth_days.size():
		var day := int(growth_days[stage])
		if day >= 0 and founding_year + day / CityCalendar.DAYS_PER_YEAR == year:
			result.append({"id": "growth", "day": day, "stage": stage})
	for id: String in earned:
		var day := earned[id]
		if day >= 0 and founding_year + day / CityCalendar.DAYS_PER_YEAR == year:
			result.append({"id": id, "day": day})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.day < b.day)
	return result


func record_civic_year(area: String, year: int, population: int, education: int, pollution: int, day: int) -> bool:
	if not writable or (qualifies("education") and qualifies("clean_air")):
		return false
	var previous: Dictionary = civic_years.get(area, {})
	var previous_year := int(previous.get("year", -1))
	if year <= previous_year:
		return false
	var streak := int(previous.get("education_years", 0)) if previous_year + 1 == year else 0
	streak = mini(streak + 1, EDUCATION_YEARS) if education >= EDUCATION_GOAL and population >= EDUCATION_POPULATION else 0
	if streak >= EDUCATION_YEARS:
		award("education", day)
	var baseline := int(previous.get("baseline_pollution", 0))
	var baseline_population := int(previous.get("baseline_population", 0))
	if baseline > 0 and population >= baseline_population and pollution * 100 <= baseline * (100 - POLLUTION_REDUCTION):
		award("clean_air", day)
	elif baseline == 0 and pollution > 0 and population > 0:
		baseline = pollution
		baseline_population = population
	civic_years[area] = {"year": year, "education": education, "education_years": streak,
		"population": population, "pollution": pollution,
		"baseline_pollution": baseline, "baseline_population": baseline_population}
	return true
