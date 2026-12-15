class_name LandmarkRules
extends RefCounted
## EXP3 is an append-only extension of the city's Expanded state. Dates are stored plus one.

@warning_ignore_start("integer_division")

const SIZE := 456
const FIRST := 9
const TOOL := 18
const COUNT := 14
const ROUND := 404
const OFFERS := 408
const PROJECT := 412
const FINANCE := 416
const RESTORE := 420
const START := 424
const MONTHS := 428
const NEXT := 432
const PAUSED := 436
const COST := 440
const TERM := 444
const PRICE := [150000, 120000, 100000, 80000, 110000, 90000, 65000, 85000, 125000, 100000, 140000, 130000, 175000, 75000]
const YEARS := [8, 6, 5, 4, 6, 5, 4, 5, 7, 6, 8, 7, 10, 4]
const NAMES := ["Sears Tower", "John Hancock Center", "Standard Oil Building", "Prudential Building", "Two Prudential Plaza", "Marina City", "Wrigley Building", "Richard J. Daley Center", "Chrysler Building", "Statue of Liberty", "Renaissance Center", "Transamerica Pyramid", "IDS Computer Command Center", "Landmark Center"]
const EFFECTS := [
	"Commercial demand target +15%",
	"Residential demand target +10%",
	"Automatic power plant replacement costs −10%",
	"Bond interest −10%",
	"Tax revenue +5%",
	"Higher waterfront land values",
	"Park influence on land value +15%",
	"Police strength +15%",
	"Commercial land value +10%",
	"Positive residential demand growth +10%",
	"Transport maintenance costs −15%",
	"Standard building costs −10%",
	"Industrial production target +15%",
	"School and college capacity +15%",
]
const NAME_ENTRY := "rs-landmark-names.json"


static func value(data: PackedByteArray, offset: int) -> int:
	return BinaryData.read_u32_be(data, offset) if data.size() == SIZE else 0


static func record(i: int) -> int:
	return 180 + i * 16


static func width(i: int) -> int:
	return 3 if i in [6, 7] else 4


static func is_landmark_tool(group: int, slot: int) -> bool:
	return group == 5 and slot >= TOOL and slot < TOOL + 2 * COUNT


static func index(slot: int) -> int:
	return (slot - TOOL) % COUNT


static func project(data: PackedByteArray) -> int:
	return value(data, PROJECT) - 1


static func built(data: PackedByteArray, i: int) -> bool:
	return value(data, record(i) + 12) > 0


static func available(data: PackedByteArray, i: int) -> bool:
	return project(data) < 0 and not built(data, i) and ((value(data, OFFERS) | value(data, RESTORE)) & (1 << i)) != 0


static func site(data: PackedByteArray, i: int) -> Rect2i:
	var o := record(i)
	if value(data, o) == 0:
		return Rect2i()
	return Rect2i(value(data, o + 4), value(data, o + 8), width(i), width(i))


static func price(data: PackedByteArray, i: int) -> int:
	return PRICE[i] / 2 if value(data, RESTORE) & (1 << i) else PRICE[i]


static func months(data: PackedByteArray, i: int) -> int:
	return YEARS[i] * (6 if value(data, RESTORE) & (1 << i) else 12)


static func interest(cost: int, term: int, paid: int) -> int:
	# Round the cumulative interest once, exactly as the simulation does.
	return (cost * 4 / 5 * paid * (2 * term - paid + 1) + 300 * term) / maxi(1, 600 * term)


static func statement(data: PackedByteArray) -> Dictionary:
	var cost := value(data, COST)
	var term := maxi(1, value(data, TERM))
	var paid := value(data, MONTHS)
	var credit := value(data, FINANCE) == 1
	var settled := interest(cost, term, paid) if credit else 0
	var penalty := interest(cost, term, term) - settled if credit else 0
	var principal := cost * 4 / 5
	var remaining := principal - principal * paid / term if credit else 0
	var rate := principal * (paid + 1) / term - principal * paid / term + interest(cost, term, paid + 1) - settled if credit and paid < term else 0
	return {"paid": cost - remaining + settled, "remaining": remaining, "penalty": penalty, "rate": rate}


static func progress(data: PackedByteArray, day: int) -> float:
	var days := value(data, MONTHS) * 25
	if value(data, PAUSED) == 0:
		days += clampi(day - value(data, NEXT) + 25, 0, 24)
	return days / maxf(1.0, value(data, TERM) * 25.0)


static func names(city: CityState) -> Dictionary:
	var bytes: PackedByteArray = city.document.sc2x_extra_entries.get(NAME_ENTRY, PackedByteArray())
	if bytes.is_empty() or bytes.size() > 8192:
		return {}
	var decoded: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	return decoded if decoded is Dictionary else {}


static func title(city: CityState, i: int) -> String:
	var name := str(names(city).get(str(i), "")).strip_edges().left(48)
	return NAMES[i] if name.is_empty() else name


static func effect(i: int) -> String:
	return String(TranslationServer.translate(EFFECTS[i])).replace(" %", "\u00a0%")


static func date(city: CityState, day: int) -> String:
	return "%02d/%d" % [day % 300 / 25 + 1, city.founding_year() + day / 300]


static func detail(city: CityState, i: int) -> PackedStringArray:
	var data := ExpandedRules.data(city)
	if built(data, i):
		return PackedStringArray([TranslationServer.translate("Opened %s") % date(city, value(data, record(i) + 12) - 1),
			TranslationServer.translate("Permanent benefit"), effect(i)])
	var bill := statement(data)
	var finish := value(data, NEXT) + 25 * (value(data, TERM) - value(data, MONTHS) - 1)
	return PackedStringArray([
		TranslationServer.translate("Construction paused") if value(data, PAUSED) else TranslationServer.translate("Under construction"),
		"%d%%   %s – %s" % [floori(100 * progress(data, city.age_in_days())), date(city, value(data, START)), date(city, finish)],
		TranslationServer.translate("Paid $%d · Principal left $%d · Interest left $%d") % [bill.paid, bill.remaining, bill.penalty],
		TranslationServer.translate("Next payment $%d") % bill.rate,
		TranslationServer.translate("After completion"), effect(i)])
