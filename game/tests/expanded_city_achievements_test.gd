extends SceneTree

const Checks = preload("res://src/model/city_achievement_checks.gd")
const Goals = preload("res://src/model/city_achievement_goals.gd")
const T = preload("res://src/tools/shared/building_tile_ids.gd")
var _verified := {}


func _initialize() -> void:
	_test_map_conditions()
	_test_years()
	_test_utilities()
	_test_events()
	_test_real_maps()
	_test_shore_and_green_link()
	_test_real_networks()
	_test_bridges()
	assert(_verified.size() == Goals.DETAILS.size(), "Every new goal must be exercised")
	for id: String in Goals.DETAILS:
		assert(_verified.has(id), id)
	print("PASS: all %d approved goals passed positive and below-threshold cases" % _verified.size())
	quit()


func _case(id: String, positive: PackedStringArray, negative: PackedStringArray) -> void:
	assert(id in positive, "Achievable threshold rejected: " + id)
	assert(id not in negative, "Unmet goal was awarded: " + id)
	_verified[id] = true


func _test_map_conditions() -> void:
	var m := {"population": 25000, "dry": 16000, "built": 4000, "parks": 445, "skyline": 6,
		"converted": 100, "center_homes": 75, "center_shops": 75, "home_heights": 4, "island_homes": 100,
		"promenade": true, "gaps": 25, "homes": 100, "bus_homes": 75, "loop_stations": 6, "transfer": true,
		"bridges": true, "highway": 2, "quay": 3, "airport": true, "tunnel": 10, "detour": true,
		"wet_heights": 3, "green_link": 50, "age": 20 * CityCalendar.DAYS_PER_YEAR, "initial_trees": 100,
		"retained_trees": 85, "park_homes": 80, "industry_count": 5, "largest_industry": 3499, "hospitals": 3,
		"health_funding": 100, "fire_cover": 3400, "region_links": true, "landmarks": 4, "region_mix": true,
		"import_population": 19000}
	var targets := {
		"compact": ["dry", 15999], "park_ratio": ["parks", 444], "skyline": ["skyline", 5], "rezoning": ["converted", 99],
		"downtown": ["center_shops", 74], "hill_city": ["home_heights", 3], "island": ["island_homes", 99],
		"promenade": ["promenade", false], "gap_fill": ["gaps", 24], "bus_city": ["bus_homes", 74],
		"metro_loop": ["loop_stations", 5], "transfer": ["transfer", false], "bridges": ["bridges", false],
		"highway": ["highway", 1], "quay": ["quay", 2], "airport": ["airport", false], "tunnel": ["tunnel", 9],
		"detour": ["detour", false], "uphill_water": ["wet_heights", 2], "green_link": ["green_link", 49],
		"forest": ["retained_trees", 84], "park_access": ["park_homes", 79], "diverse_industry": ["largest_industry", 3500],
		"hospitals": ["health_funding", 99], "fire_cover": ["fire_cover", 3399], "region_links": ["region_links", false],
		"landmarks": ["landmarks", 3], "region_mix": ["region_mix", false], "classic_revival": ["import_population", 19231]}
	var positive := Checks.map_goals(m)
	for id: String in targets:
		var modified := m.duplicate()
		modified[targets[id][0]] = targets[id][1]
		_case(id, positive, Checks.map_goals(modified))


func _test_years() -> void:
	var m := {"year": 1930, "population": 25000, "built": 1020, "traffic": 70, "crime": 75,
		"shores": {"0,0": [100, 2]}, "funds": 2000, "expenses": 1000, "tax": 110, "rates": [7, 7, 7],
		"tax_min": [7, 7, 7], "tax_max": [7, 7, 7], "surplus": 1, "fiscal_complete": true,
		"jobs": 5, "life": 75, "purchased": true, "areas": 3, "hall": 10, "hall_epoch": 3,
		"industry_total": 200, "electronics": 2000}
	var prior := {"year": 1929, "population": 25000, "built": 1000, "traffic": 100, "crime": 100,
		"shores": {"0,0": [150, 2]}, "rates": [7, 7, 7], "tax_max": [7, 7, 7], "hall": 10,
		"hall_epoch": 3, "industry_total": 100, "electronics": 1000}
	var history := [prior, {"year": 1928, "tax_max": [7, 7, 7], "industry_total": 0},
		{"year": 1927, "tax": 100, "rates": [7, 7, 7], "industry_total": 0},
		{"year": 1925, "population": 20000, "built": 1000, "industry_total": 0}]
	var counters := {"stable": 4, "jobs": 2, "life": 2, "region": 2, "hall": 24}
	var positive := Checks.yearly(m, history, counters.duplicate())
	var targets := {
		"infill_growth": ["built", 1021], "freer_roads": ["traffic", 71],
		"lower_crime": ["crime", 76], "shore_air": ["shores", {"0,0": [101, 2]}],
		"reserves": ["funds", 1999], "tax_base": ["tax", 109], "stable_taxes": ["tax_min", [6, 7, 7]],
		"jobs": ["jobs", 6], "long_life": ["life", 74], "region_surplus": ["surplus", 0],
		"historic_hall": ["hall_epoch", 4], "electronics": ["electronics", 1999]}
	for id: String in targets:
		var modified := m.duplicate()
		modified[targets[id][0]] = targets[id][1]
		_case(id, positive, Checks.yearly(modified, history, counters.duplicate()))
	assert("jobs" not in Checks.yearly(m, history.slice(1), counters.duplicate()))


func _test_utilities() -> void:
	var power := {"month": 12, "consumers": 1000, "served": 1000, "generation": 1334, "usage": 75,
		"coal": 0, "solar": 1, "renewable": true, "population": 10000}
	var power_state := {"pmonth": 11, "renew": 11, "reserve": 11, "coal": 1, "solar": 0, "pfull": true}
	var positive := Checks.power(power, power_state.duplicate())
	var negative := Checks.power(power.merged({"served": 999}, true), power_state.duplicate())
	for id in ["renewables", "power_reserve", "plant_switch"]:
		_case(id, positive, negative)
	assert("power_reserve" not in Checks.power(power.merged({"usage": 76}, true), power_state.duplicate()))
	var water := {"month": 12, "capacity": 1000, "consumers": 1000, "served": 1000,
		"only_desal": true, "population": 5000}
	var water_state := {"wmonth": 11, "treatment": 11, "desal": 2}
	positive = Checks.water(water, water_state.duplicate())
	_case("treatment", positive, Checks.water(water.merged({"capacity": 999}, true), water_state.duplicate()))
	_case("desalination", positive, Checks.water(water.merged({"only_desal": false}, true), water_state.duplicate()))
	assert(Checks.water(water, {"wmonth": 10, "treatment": 11, "desal": 2}).is_empty())


func _test_events() -> void:
	var m := {"victory": true, "wins": 3, "outage": true, "elapsed": 30, "power": 95, "water": 95,
		"dispatched": true, "fire_elapsed": 30, "fires": 0, "launched": 1}
	var positive := Checks.events(m)
	_case("scenarios", positive, Checks.events(m.merged({"wins": 2}, true)))
	_case("reconnect", positive, Checks.events(m.merged({"elapsed": 31}, true)))
	_case("fire_response", positive, Checks.events(m.merged({"fires": 1}, true)))
	_case("launch", positive, Checks.events(m.merged({"launched": 0}, true)))


func _test_real_maps() -> void:
	var document := EmptyCityTemplate.create()
	var city := CityState.from_document(document)
	assert(city.is_valid())
	var house := T.RESIDENTIAL_1X1_LAST
	for x in range(12, 22):
		for y in range(10, 14):
			assert(city.set_building_id(x, y, house))
			assert(city.set_zone_id(x, y, 1))
			city.set_land_altitude(x, y, y - 8)
	assert(city.set_building_id(12, 9, T.SMALL_PARK))
	var map := CityAchievementMap.new(city)
	assert(map.homes.size() == 40)
	assert(CityAchievementMap.levels(map.heights, 10) == 4)
	assert(map.nearby_homes(map.parks, 6) == 18)
	var metro := CityAchievementTransport.new(map)
	assert(metro.subway_loop() == 0)
	var metrics := map.metrics()
	assert(metrics.home_heights == 4 and metrics.homes == 40)


func _test_shore_and_green_link() -> void:
	var city := CityState.from_document(EmptyCityTemplate.create())
	for x in range(4, 54):
		assert(city.set_building_id(x, 12, T.TREES_1))
	for x in [4, 53]:
		assert(city.set_building_id(x, 13, T.RESIDENTIAL_1X1_LAST))
		assert(city.set_zone_id(x, 13, 1))
		assert(city.set_tile_flag(x, 14, Sc2TileFlags.WATER, true))
	var map := CityAchievementMap.new(city)
	assert(CityAchievementGeography.new(map).green_link() == 50)
	var report := CityAchievementObservations._annual_land(city)
	assert(report.built == 2 and report.shores.keys() == ["0,0", "3,0"])
	assert(report.shores["0,0"] == [0, 1] and report.shores["3,0"] == [0, 1])
	assert(city.set_building_id(20, 12, 0))
	assert(city.set_building_id(61, 12, T.TREES_1))
	assert(CityAchievementGeography.new(CityAchievementMap.new(city)).green_link() == 0)


func _test_real_networks() -> void:
	var city := CityState.from_document(EmptyCityTemplate.create())
	var under = preload("res://src/tools/shared/underground_tile_ids.gd")
	for x in range(6, 20):
		for y in [5, 20]:
			city.set_underground_id(x, y, under.SUBWAY_LR)
	for y in range(6, 20):
		for x in [5, 20]:
			city.set_underground_id(x, y, under.SUBWAY_TB)
	city.set_underground_id(5, 5, under.SUBWAY_BR)
	city.set_underground_id(20, 5, under.SUBWAY_BL)
	city.set_underground_id(20, 20, under.SUBWAY_TL)
	city.set_underground_id(5, 20, under.SUBWAY_TR)
	for y in [5, 20]:
		for x in [8, 12, 16]:
			city.set_building_id(x, y, T.SUBWAY_STATION)
	assert(CityAchievementTransport.new(CityAchievementMap.new(city)).subway_loop() == 6)
	city.set_underground_id(20, 10, under.EMPTY)
	assert(CityAchievementTransport.new(CityAchievementMap.new(city)).subway_loop() == 0)

	for x in range(4, 22):
		city.set_building_id(x, 40, T.ROAD_STRAIGHT_2)
	city.set_building_id(5, 40, T.TUNNEL_ENTRANCE_1)
	city.set_building_id(19, 40, T.TUNNEL_ENTRANCE_1)
	for x in range(6, 19):
		city.set_building_id(x, 40, T.EMPTY)
		city.set_tunnel_levels(x, 40, 1)
	assert(CityAchievementTransport.new(CityAchievementMap.new(city)).tunnel() == 14)
	city.set_building_id(20, 40, T.EMPTY)
	assert(CityAchievementTransport.new(CityAchievementMap.new(city)).tunnel() == 0)

	for x in range(10, 20):
		for y in [60, 70]:
			city.set_building_id(x, y, T.ROAD_STRAIGHT_2)
	for y in range(61, 70):
		for x in [9, 20]:
			city.set_building_id(x, y, T.ROAD_STRAIGHT_1)
	city.set_building_id(9, 60, T.ROAD_CURVE_2)
	city.set_building_id(20, 60, T.ROAD_CURVE_3)
	city.set_building_id(20, 70, T.ROAD_CURVE_4)
	city.set_building_id(9, 70, T.ROAD_CURVE_1)
	for y in range(64, 68):
		for x in [8, 21]:
			city.set_building_id(x, y, T.RESIDENTIAL_1X1_LAST)
			city.set_zone_id(x, y, 1)
	assert(CityAchievementTransport.new(CityAchievementMap.new(city)).detour())
	city.set_building_id(15, 60, T.EMPTY)
	assert(not CityAchievementTransport.new(CityAchievementMap.new(city)).detour())


func _test_bridges() -> void:
	var city := CityState.from_document(EmptyCityTemplate.create())
	for x in range(40, 44):
		for y in range(10, 61):
			city.set_water_altitude(x, y, 1)
			var index := city.index_of(x, y)
			city.tile_flags[index] = Sc2TileFlags.WATER | Sc2TileFlags.FLIPPED
		city.set_building_id(x, 15, T.ROAD_BRIDGE)
		city.set_building_id(x, 35, T.RAIL_BRIDGE)
	for x in [39, 44]:
		city.set_land_altitude(x, 15, 2)
		city.set_land_altitude(x, 35, 2)
		city.set_building_id(x, 15, T.ROAD_STRAIGHT_2)
		city.set_building_id(x, 35, T.RAIL_STRAIGHT_2)
	assert(CityAchievementGeography.new(CityAchievementMap.new(city)).bridges())
	city.set_building_id(44, 35, T.EMPTY)
	assert(not CityAchievementGeography.new(CityAchievementMap.new(city)).bridges())
