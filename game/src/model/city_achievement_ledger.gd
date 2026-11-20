class_name CityAchievementLedger
extends RefCounted
## City-owned presentation metadata. The original simulation never reads it.

@warning_ignore_start("integer_division")

const ENTRY := "city-achievements.json"
const CLASSIC_CHUNK := "RSAC"
const VERSION := 1
const UNKNOWN_DATE := -1
const IDS := ["growth", "budget", "debt", "utilities", "mayor", "recovery", "expansion", "centres"]
const POPULATION_GOALS := [1000, 10000, 50000, 100000]
const EXPANDED_IDS := ["expansion", "centres"]
const MAX_BYTES := 16384
const MAX_DAY := 0xffffffff

var earned: Dictionary[String, int] = {}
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
	return ledger


static func _integer(value: Variant, low: int, high: int) -> int:
	return int(value) if (value is int or value is float) and value >= low and value <= high and value == floor(value) else low


func store(document: Sc2File) -> void:
	if not writable:
		return
	var raw := JSON.stringify({"version": VERSION, "earned": earned, "growth": Array(growth_days),
		"budget_year": budget_year, "budget_streak": budget_streak, "budget_balances": Array(budget_balances),
		"utility_month": utility_month, "utility_streak": utility_streak, "power_month": power_month,
		"power_area": power_area, "utility_area": utility_area,
		"power_coverage": power_coverage, "water_coverage": water_coverage, "recovery": recoveries}).to_utf8_buffer()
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
