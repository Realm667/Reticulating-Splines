class_name CityAchievements
extends RefCounted
## Observes committed game events and the existing simulation scans.

@warning_ignore_start("integer_division")

const DAYS := CityCalendar.DAYS_PER_YEAR
const MONTH := CityCalendar.DAYS_PER_MONTH

var app: CityApplication
var city: CityState
var ledger := CityAchievementLedger.new()
var register: CityAchievementRegister
var notice: CityAchievementNotice
var overview: CityAchievementOverview
var rail_station_count := 0
var _profile: CityAchievementProfile
var _pending: Array[Dictionary] = []
var _retrospective := false
var _before_buildings := PackedByteArray()
var _before_population := 0
var _goals: CityAchievementObservations
var _check_goals_at := -1


func _init(application: CityApplication) -> void:
	app = application


func available() -> bool:
	return city != null and city == app.document_state.city and not app.coop.active() and not app.tool_state.landscape_editor


func attach(value: CityState, snapshot := PackedByteArray()) -> void:
	city = value
	_pending.clear()
	rail_station_count = 0
	_before_buildings = PackedByteArray()
	_retrospective = false
	_goals = null
	_check_goals_at = -1
	if is_instance_valid(notice):
		notice.dismiss()
	if is_instance_valid(register):
		register.detach()
	if not available():
		return
	ledger = CityAchievementLedger.read(city.document)
	_retrospective = ledger.update_growth(total_population(), CityAchievementLedger.UNKNOWN_DATE)
	if city.buildings.has(BuildingTileIds.MAYOR_HOUSE):
		_retrospective = ledger.award("mayor", CityAchievementLedger.UNKNOWN_DATE) or _retrospective
	if area_count() >= 2:
		_retrospective = ledger.award("expansion", CityAchievementLedger.UNKNOWN_DATE) or _retrospective
	if populated_area_count() >= 2:
		_retrospective = ledger.award("centres", CityAchievementLedger.UNKNOWN_DATE) or _retrospective
	if not ledger.qualifies("rail_hub"):
		rail_station_count = AchievementRailNetwork.connected_stations(city)
		if rail_station_count >= AchievementRailNetwork.STATION_GOAL:
			_retrospective = ledger.award("rail_hub", CityAchievementLedger.UNKNOWN_DATE) or _retrospective
	if city.age_in_days() >= CityAchievementLedger.JUBILEE_YEARS * DAYS:
		_retrospective = ledger.award("jubilee", CityAchievementLedger.UNKNOWN_DATE) or _retrospective
	if ledger.writable and ledger.city_key.is_empty():
		if snapshot.is_empty() and not city.document.source_path.is_empty():
			snapshot = city.document.content_snapshot()
		if snapshot.is_empty():
			ledger.city_key = Crypto.new().generate_random_bytes(32).hex_encode()
		else:
			var hash := HashingContext.new()
			hash.start(HashingContext.HASH_SHA256)
			hash.update(snapshot)
			ledger.city_key = hash.finish().hex_encode()
		_retrospective = true
	if ledger.writable:
		_goals = CityAchievementObservations.new(self)
		# Record what was already on the map before edits or simulation can award it.
		if _earn_goals(_goals.map_goals(true), CityAchievementLedger.UNKNOWN_DATE):
			_retrospective = true
	_global_profile().record_city(ledger, display_name())


func flush() -> void:
	if available() and ((_goals != null and _goals.flush()) or _retrospective):
		ledger.store(city.document)
		_retrospective = false


func prepare() -> void:
	if available() and _goals != null:
		_goals.prepare()
	if available() and not ledger.qualifies("recovery"):
		_before_buildings = city.buildings
		_before_population = city.population()


func observe(tick: SimulationTickResult) -> void:
	if not available() or not tick.ok:
		return
	var stage_count := ledger.growth_days.size()
	var changed := false
	var area := area_id()
	var date := city.age_in_days()
	if _goals != null and _goals.map_changed():
		changed = true
	for day in tick.day_results:
		if not day.ok:
			continue
		var budget := day.phase_results.get("budget") as BudgetPhase.Result
		if budget != null and budget.ok and budget.settled_year:
			var fiscal_year := city.founding_year() + day.day / DAYS - 1
			var already := ledger.qualifies("budget")
			changed = ledger.settle_budget(fiscal_year, budget.funds_after - budget.funds_before, maxi(0, day.day - 1)) or changed
			if not already and ledger.qualifies("budget"):
				queue_notice("budget")
			changed = _record_civic_year(area, fiscal_year, maxi(0, day.day - 1)) or changed
			if _goals != null:
				changed = _earn_goals(_goals.year(fiscal_year, budget), maxi(0, day.day - 1)) or changed
		var power := day.phase_results.get("power") as PowerPhase.Result
		if power != null and power.ok:
			changed = ledger.record_power(day.day / MONTH, power.supplied_consumers, power.consumers, area) or changed
			if _goals != null:
				_earn_goals(_goals.power(day.day, power), day.day)
				changed = true
		var water := day.phase_results.get("water") as WaterPhase.Result
		if water != null and water.ok:
			var already := ledger.qualifies("utilities")
			changed = ledger.record_water(day.day / MONTH, water.watered_consumers, water.consumers, city.population(), day.day, area) or changed
			if not already and ledger.qualifies("utilities"):
				queue_notice("utilities")
			if _goals != null:
				_earn_goals(_goals.water(day.day, water), day.day)
				changed = true
		var disaster := day.phase_results.get("disaster_start") as DisasterStartResult
		if disaster != null:
			disaster_started(disaster)
		if day.complete and day.phase_results.has("milestones"):
			check_rail_hub()
			if _goals != null and _check_goals_at < 0:
				_check_goals_at = Time.get_ticks_msec() + 150
	if _goals != null:
		var wins := 0
		for event in tick.game_over_events:
			if event.type == "scenario_victory" and not ledger.scenario_key.is_empty():
				wins = _global_profile().record_scenario(ledger.scenario_key)
		changed = _earn_goals(_goals.tick_events(tick, wins), date) or changed
	if not tick.day_results.is_empty():
		changed = ledger.update_growth(total_population(), date) or changed
		if ledger.growth_days.size() > stage_count:
			queue_notice("growth", ledger.growth_days.size() - 1, stage_count)
		if not ledger.qualifies("centres") and populated_area_count() >= 2 and ledger.award("centres", date):
			changed = true
			queue_notice("centres")
		var anniversary := CityAchievementLedger.JUBILEE_YEARS * DAYS
		if date >= anniversary and ledger.award("jubilee", anniversary):
			changed = true
			queue_notice("jubilee")
	if ledger.recoveries.has(area):
		if not ledger.recoveries[area].damage and _damage_in(tick.disaster_results):
			changed = ledger.mark_damage(area) or changed
		if city.disaster_type() == 0 and (not tick.day_results.is_empty() or not tick.disaster_results.is_empty()):
			var target := ledger.recoveries[area]
			if not target.damage or city.population() >= target.population:
				changed = ledger.update_recovery(area, city.population(), built_area(city.buildings), false, date) or changed
				if ledger.qualifies("recovery"):
					queue_notice("recovery")
	_before_buildings = PackedByteArray()
	if changed:
		_persist()


func _record_civic_year(area: String, fiscal_year: int, complete_day: int) -> bool:
	var had_education := ledger.qualifies("education")
	var had_clean_air := ledger.qualifies("clean_air")
	var change := ledger.record_civic_year(area, fiscal_year, city.population(),
		city.document.misc_u32(Sc2MiscLayout.WORKFORCE_EDUCATION), city.document.misc_u32(Sc2MiscLayout.CITY_POLLUTION), complete_day)
	if not had_education and ledger.qualifies("education"):
		queue_notice("education")
	if not had_clean_air and ledger.qualifies("clean_air"):
		queue_notice("clean_air")
	return change


func check_rail_hub() -> void:
	if not available() or ledger.qualifies("rail_hub"):
		return
	var previous := rail_station_count
	rail_station_count = AchievementRailNetwork.connected_stations(city)
	if rail_station_count >= AchievementRailNetwork.STATION_GOAL:
		_award("rail_hub")
	elif previous != rail_station_count and is_instance_valid(register) and register.visible:
		register.refresh()


func _damage_in(updates: Array[DisasterMapResult]) -> bool:
	for update in updates:
		if int(update.counters.get("structure_collapses", 0)) > 0:
			return true
		if update.map_changed and _structure_lost():
			return true
	return false


func _structure_lost() -> bool:
	if _before_buildings.size() != city.buildings.size() or _before_buildings == city.buildings:
		return false
	for index in _before_buildings.size():
		if _before_buildings[index] >= BuildingTileIds.DEVELOPED_FIRST and city.buildings[index] < BuildingTileIds.POWER_LINE_FIRST:
			return true
	return false


func disaster_started(result: DisasterStartResult) -> void:
	if available() and _goals != null and result.ok and result.started:
		_goals.disaster_started()
		_retrospective = true
	if not available() or not result.ok or not result.started or _before_buildings.is_empty() or ledger.qualifies("recovery"):
		return
	var area := area_id()
	if ledger.start_recovery(area, _before_population, built_area(_before_buildings)):
		if (result.first_update != null and int(result.first_update.counters.get("structure_collapses", 0)) > 0) or _structure_lost():
			ledger.mark_damage(area)
		_persist()


static func built_area(buildings: PackedByteArray) -> int:
	var developed := buildings.size()
	for id in BuildingTileIds.POWER_LINE_FIRST:
		developed -= buildings.count(id)
	return developed


func record_mayor_house(result: BuildingEditResult) -> void:
	if available() and _goals != null and _goals.building(result):
		_persist()
	if result.ok and not result.free_mode and result.tile_id == BuildingTileIds.MAYOR_HOUSE and result.site.has_area():
		_award("mayor")


func bond_repaid() -> void:
	if available() and outstanding_bonds() == 0:
		_award("debt")


func outstanding_bonds() -> int:
	var campaign := app.regions.campaign
	if campaign == null:
		return city.document.misc_u32(Sc2MiscLayout.BONDS)
	var total := 0
	for id: String in campaign.documents:
		if campaign.owners.get(id) == ApplicationRegions.LOCAL_OWNER:
			total += campaign.documents[id].misc_u32(Sc2MiscLayout.BONDS)
	return total


func _award(id: String) -> void:
	if available() and ledger.award(id, city.age_in_days()):
		_persist()
		queue_notice(id)


func _earn_goals(ids: PackedStringArray, date: int) -> bool:
	var changed := false
	for id in ids:
		if id in CityAchievementLedger.EXPANDED_IDS and not ExpandedRules.enabled(city.document):
			continue
		if ledger.award(id, date):
			if date != CityAchievementLedger.UNKNOWN_DATE:
				queue_notice(id)
			changed = true
	return changed


func prepare_goal_edit() -> void:
	if available() and _goals != null:
		_goals.prepare()


func goal_edit_committed(command: EditCommandResult) -> void:
	if not available() or _goals == null:
		return
	var changed := _goals.map_changed()
	if command is DispatchEditResult:
		changed = _goals.dispatch(command) or changed
	if changed:
		_persist()
	_check_goals_at = Time.get_ticks_msec() + 250


func register_scenario(document: Sc2File, folder: String) -> void:
	if _goals == null or folder.is_empty() or not CityFileStore.is_reference_path(document.source_path, folder):
		return
	var chunk := document.find_chunk("SCEN")
	if chunk == null:
		return
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(chunk.decoded_payload)
	ledger.scenario_key = hash.finish().hex_encode()
	_retrospective = true


func _persist() -> void:
	ledger.store(city.document)
	_retrospective = false
	if is_instance_valid(register) and register.visible:
		register.refresh()


func area_id() -> String:
	var campaign := app.regions.campaign
	return campaign.active_cells.get(ApplicationRegions.LOCAL_OWNER, "") if campaign != null else ""


func area_count() -> int:
	var campaign := app.regions.campaign
	return campaign.own_count(ApplicationRegions.LOCAL_OWNER) if campaign != null else 1


func populated_area_count() -> int:
	var count := 0
	for amount: int in area_populations():
		if amount >= 5000:
			count += 1
	return count


func total_population() -> int:
	var total := 0
	for amount: int in area_populations():
		total += amount
	return total


func area_populations() -> PackedInt64Array:
	var campaign := app.regions.campaign
	if campaign == null:
		return PackedInt64Array([city.population()])
	var result := PackedInt64Array()
	for id: String in campaign.documents:
		if campaign.owners.get(id) != ApplicationRegions.LOCAL_OWNER:
			continue
		var document := campaign.documents[id]
		result.append(document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION) + document.misc_u32(Sc2MiscLayout.ARCOLOGY_POPULATION))
	return result


func display_name() -> String:
	return app.regions.campaign.name if app.regions.campaign != null else city.display_name()


func open_register(id := "") -> void:
	if not available():
		return
	check_rail_hub()
	if register == null:
		register = CityAchievementRegister.new()
		app.add_child(register)
	register.open(self, id)


func open_overview() -> void:
	if not is_instance_valid(overview):
		overview = CityAchievementOverview.new()
		app.main_overlays.add_child(overview)
		overview.transient = true
		overview.exclusive = true
	overview.open(_global_profile())


func _global_profile() -> CityAchievementProfile:
	if _profile == null:
		_profile = CityAchievementProfile.new(AppPaths.path("city-achievements.cfg"))
	return _profile


func queue_notice(id: String, stage := -1, first_stage := 0) -> void:
	var profile := _global_profile()
	var previously_earned := profile.earned_elsewhere(CityAchievementProfile.key_for(id, stage), ledger.city_key)
	profile.record_award(ledger, display_name(), id, first_stage)
	_pending.append({"id": id, "stage": stage, "repeat": previously_earned})


func process() -> void:
	if _goals != null and _check_goals_at >= 0 and Time.get_ticks_msec() >= _check_goals_at \
			and available() and (app.main_menu == null or not app.main_menu.visible):
		_check_goals_at = -1
		if _earn_goals(_goals.map_goals(true), city.age_in_days()):
			_persist()
	if _pending.is_empty() or not available() or (app.main_menu != null and app.main_menu.visible):
		return
	if app.city_dialogs.blocks_simulation() or app.main_overlays.blocks_simulation():
		return
	if notice == null:
		notice = CityAchievementNotice.new()
		app.add_child(notice)
		notice.requested.connect(open_register)
	if notice.visible:
		return
	var item: Dictionary = _pending.pop_front()
	var tip := app.knowledge.card if app.knowledge != null and not app.knowledge.top else null
	var extra := int(tip.size.y) + 8 if is_instance_valid(tip) and tip.visible else 0
	notice.show_award(item.id, item.stage, extra, item.repeat)
