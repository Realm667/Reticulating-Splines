class_name CityAchievementChecks
extends RefCounted
## Evaluates goals from measured state. Each batch returns the satisfied identifiers.

static func map_goals(m: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	_add(out, "compact", m.population >= 25000 and m.built > 0 and m.built * 4 <= m.dry)
	_add(out, "park_ratio", m.population >= 20000 and m.parks > 0 and m.parks * 9 >= m.built)
	_add(out, "skyline", m.skyline >= 6)
	_add(out, "rezoning", m.converted >= 100)
	_add(out, "downtown", m.center_homes >= 75 and m.center_shops >= 75)
	_add(out, "hill_city", m.home_heights >= 4)
	_add(out, "island", m.island_homes >= 100)
	_add(out, "promenade", m.promenade)
	_add(out, "gap_fill", m.gaps >= 25)
	_add(out, "bus_city", m.homes > 0 and m.bus_homes * 4 >= m.homes * 3)
	_add(out, "metro_loop", m.loop_stations >= 6)
	_add(out, "transfer", m.transfer)
	_add(out, "bridges", m.bridges)
	_add(out, "highway", m.highway >= 2)
	_add(out, "quay", m.quay >= 3)
	_add(out, "airport", m.airport)
	_add(out, "tunnel", m.tunnel >= 10)
	_add(out, "detour", m.detour)
	_add(out, "uphill_water", m.wet_heights >= 3)
	_add(out, "green_link", m.green_link >= 50)
	_add(out, "forest", m.age >= 20 * CityCalendar.DAYS_PER_YEAR and m.population >= 10000
		and m.initial_trees > 0 and m.retained_trees * 100 >= m.initial_trees * 85)
	_add(out, "park_access", m.homes > 0 and m.park_homes * 5 >= m.homes * 4)
	_add(out, "diverse_industry", m.industry_count >= 5 and m.largest_industry < 3500)
	_add(out, "hospitals", m.population >= 25000 and m.hospitals >= 3 and m.health_funding >= 100)
	_add(out, "fire_cover", m.population >= 10000 and m.built > 0 and m.fire_cover * 100 >= m.built * 85)
	_add(out, "region_links", m.region_links)
	_add(out, "landmarks", m.landmarks >= 4)
	_add(out, "region_mix", m.region_mix)
	_add(out, "classic_revival", m.import_population >= 0 and m.population > m.import_population
		and m.population * 10 >= m.import_population * 13)
	return out


static func yearly(m: Dictionary, previous: Array, counters: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var last := _year(previous, m.year - 1)
	var five_years_ago := _year(previous, m.year - 5)
	var three_years_ago := _year(previous, m.year - 3)
	_add(out, "infill_growth", not five_years_ago.is_empty() and five_years_ago.built > 0
		and m.population - five_years_ago.population >= 5000 and m.built * 100 <= five_years_ago.built * 102)
	_add(out, "freer_roads", not last.is_empty() and _reduction(m, last, "traffic", 70))
	_add(out, "lower_crime", not last.is_empty() and _reduction(m, last, "crime", 75))
	if not last.is_empty():
		_add(out, "shore_air", _cleaner_shore(m.shores, last.shores))
	_add(out, "reserves", m.expenses > 0 and m.funds >= m.expenses * 2)
	if not three_years_ago.is_empty() and three_years_ago.tax > 0 and m.tax * 100 >= three_years_ago.tax * 110:
		var maintained := true
		for year in range(m.year - 2, m.year + 1):
			var edition := m if year == m.year else _year(previous, year)
			maintained = maintained and not edition.is_empty() and _rates_at_most(edition.tax_max, three_years_ago.rates)
		_add(out, "tax_base", maintained)
	var consecutive := not last.is_empty()
	var stable: bool = m.fiscal_complete and m.surplus >= 0 and m.tax_min == m.tax_max
	counters.stable = _streak(int(counters.get("stable", 0)), stable, consecutive and m.tax_min == last.get("tax_max"))
	counters.jobs = _streak(int(counters.get("jobs", 0)), m.population >= 20000 and m.jobs >= 0 and m.jobs <= 5, consecutive)
	counters.life = _streak(int(counters.get("life", 0)), m.life >= 75, consecutive)
	counters.region = _streak(int(counters.get("region", 0)), m.purchased and m.areas >= 3 and m.surplus > 0, consecutive)
	counters.hall = _streak(int(counters.get("hall", 0)), m.hall >= 0,
		consecutive and m.hall == last.get("hall", -1) and m.hall_epoch == last.get("hall_epoch", -1))
	_add(out, "stable_taxes", counters.stable >= 5)
	_add(out, "jobs", counters.jobs >= 3)
	_add(out, "long_life", counters.life >= 3)
	_add(out, "region_surplus", counters.region >= 3)
	_add(out, "historic_hall", counters.hall >= 25)
	if m.industry_total > 0:
		for other: Dictionary in previous:
			if other.year >= m.year - 10 and other.industry_total > 0 and m.electronics - other.electronics >= 1000:
				out.append("electronics")
				break
	return out


static func power(m: Dictionary, state: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var consecutive: bool = int(state.get("pmonth", -2)) == m.month - 1
	var full: bool = m.consumers > 0 and m.served >= m.consumers
	state.renew = _streak(int(state.get("renew", 0)), full and m.renewable and m.population >= 10000, consecutive)
	state.reserve = _streak(int(state.get("reserve", 0)), full and m.usage <= 75 and m.generation > 0, consecutive)
	_add(out, "renewables", state.renew >= 12)
	_add(out, "power_reserve", state.reserve >= 12)
	_add(out, "plant_switch", consecutive and full and state.get("pfull", false)
		and m.coal < int(state.get("coal", 0)) and m.solar > int(state.get("solar", 0)))
	state.pmonth = m.month
	state.coal = m.coal
	state.solar = m.solar
	state.pfull = full
	return out


static func water(m: Dictionary, state: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var consecutive: bool = int(state.get("wmonth", -2)) == m.month - 1
	state.treatment = _streak(int(state.get("treatment", 0)), m.capacity > 0 and m.served > 0 and m.capacity >= m.served, consecutive)
	state.desal = _streak(int(state.get("desal", 0)), m.consumers > 0 and m.served >= m.consumers
		and m.only_desal and m.population >= 5000, consecutive)
	state.wmonth = m.month
	_add(out, "treatment", state.treatment >= 12)
	_add(out, "desalination", state.desal >= 3)
	return out


static func events(m: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	_add(out, "scenarios", m.wins >= 3 and m.victory)
	_add(out, "reconnect", m.outage and m.elapsed >= 0 and m.elapsed <= 30 and m.power >= 95 and m.water >= 95)
	_add(out, "launch", m.launched > 0)
	_add(out, "fire_response", m.dispatched and m.fire_elapsed >= 0 and m.fire_elapsed <= 30 and m.fires == 0)
	return out


static func _add(out: PackedStringArray, id: String, fulfilled: bool) -> void:
	if fulfilled:
		out.append(id)


static func _streak(prior: int, matches: bool, consecutive: bool) -> int:
	return mini(25, prior + 1) if matches and consecutive else int(matches)


static func _year(history: Array, year: int) -> Dictionary:
	for row: Dictionary in history:
		if row.year == year:
			return row
	return {}


static func _reduction(now: Dictionary, then: Dictionary, field: String, remaining: int) -> bool:
	return now.population >= then.population and then[field] > 0 and now[field] >= 0 \
		and now[field] * 100 <= then[field] * remaining


static func _cleaner_shore(now: Dictionary, then: Dictionary) -> bool:
	for key: String in now:
		if then.has(key) and then[key][0] > 0 and now[key][1] >= 2 and then[key][1] >= 2 \
				and now[key][0] * then[key][1] * 3 <= then[key][0] * now[key][1] * 2:
			return true
	return false


static func _rates_at_most(rates: Array, baseline: Array) -> bool:
	for i in 3:
		if rates[i] > baseline[i]:
			return false
	return true
