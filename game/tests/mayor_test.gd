extends SceneTree
## Generated terrain only. Optional long runs exercise five annual settlements.

const Corridors = CoopSession.Mayors.Planner.Corridors

var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL ", message)


func start(level: int, seed_value: int, size := 64, count := 1, mode := "region", target := 100000, years := 10, mountain := false) -> CoopSession:
	var session := CoopSession.new()
	root.add_child(session)
	session.set_process(false)
	var terrain := EmptyCityTemplate.create(size)
	var layout: String = {42: "classic", 719: "bay", 123: "island"}[seed_value]
	if mountain:
		layout = "ridge"
	var generated := NewCityTerrain.generate(terrain, false, false, 36 if mountain else 5, 12, 10 if mountain else 3,
		SimRandom.new(seed_value), GameLcgRandom.new(seed_value), layout)
	check(generated.ok, "generate")
	var setup := NewCitySetup.create(terrain, "Home", "Mayor", 1, 1900, SimRandom.new(seed_value))
	var document: Sc2File = Sc2xDocument.from_new_city(setup.document, "Home", "Mayor").document
	CityState.from_document(document).set_no_disasters_enabled(true)
	session.host_land_price = 5
	session.host_goal_kind = "population"
	session.host_goal_target = target
	session.host_goal_years = years
	check(session.host(document, 0, "", "Host", mode).is_empty(), "host")
	for n in count:
		session.request({"kind": "mayor", "level": level})
	check(session.members.size() == count + 1 and not session.can_start_lobby(), "seats")
	session.request({"kind": "lobby_ready", "ready": true})
	check(session.can_start_lobby(), "ready")
	session.request({"kind": "lobby_start"})
	check(not session.waiting_for_start, "start")
	session.request({"kind": "speed", "speed": 5})
	return session


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var level := int(args[0]) if args.size() > 0 else 2
	var seed_value := int(args[1]) if args.size() > 1 else 42
	var days := int(args[2]) if args.size() > 2 else 300
	var session := start(level, seed_value, 64, 1, args[3] if args.size() > 3 else "region")
	var world: SharedWorld = session.world
	var key := world.actors[1]
	var own: CoopWorld = world.municipalities[key]
	var member: Dictionary = session.members[key]
	var last := 0
	var rejected := 0
	var supplied_years := 0
	for tick in days * 4:
		var action := CoopSession.Mayors.step(session)
		if not action.is_empty():
			if not action.result.ok:
				rejected += 1
			if days < 500 or not action.result.ok:
				print(own.city.age_in_days(), " ", action.command, " ", action.result.message)
		own.advance(0.2)
		var day := own.city.age_in_days()
		if day >= last + 300 or day >= days:
			last = day
			var planner := CoopSession.Mayors.Planner.new()
			planner.city = own.city
			planner.plan = member.plan
			if member.plan.has("streets"):
				planner.survey()
			if planner.powered > 0 and planner.watered > 0:
				supplied_years += 1
			var water := WaterPhase.run(CityState.copy_for_edit(own.city))
			print("supply=", water.supply, " demand=", water.consumers, " level=", own.city.document.misc_u32(Sc2MiscLayout.WATER_LEVEL))
			print("RESULT ", seed_value, " ", level, " day=", day, " pop=", own.city.population(),
				" cash=", own.city.funds(), " balance=", BudgetReport.capture(own.city, BudgetPhase.funding_values(own.city), false).estimated_cash,
				" RCI=", planner.zones, " built=", planner.developed, " power=", planner.powered,
				" water=", planner.watered, " land=", world.land_statistics[key].bought, " rejected=", rejected, " plan=", member.plan)
			if day >= days:
				check(planner.powered > 0 and supplied_years >= mini(2, days / 300) and own.city.population() > 0, "growth")
				break
	check(last >= days and own.error.is_empty(), "advancement " + own.error)
	if args.is_empty():
		input_response(own.city)
		neighbourhoods(own.city)
		plant_search(own.city)
		isolated_plant(own.city)
	session.stop()
	session.free()
	if args.is_empty():
		metropolitan_limits()
		var treasury := CoopSession.Mayors.Planner.new()
		treasury.goal = "wealth"
		treasury.level = 3
		treasury.wealth_gap = 13000
		treasury.surplus = 500
		check(not treasury.bank_surplus(300), "wealth needs a working tax base")
		check(treasury.bank_surplus(6000), "retain earnings within reach of the wealth target")
		treasury.renewal = 4000
		check(not treasury.bank_surplus(6000), "account for imminent replacement")
		treasury.wealth_gap = 0
		check(treasury.bank_surplus(6000), "protect the lead")
		treasury.goal = "endless"
		check(not treasury.bank_surplus(6000), "resume development after the race")
		mountain_case()
		transport_case()
	quit(int(failures > 0))


# Change one observation at a time on an isolated copy. No synthetic
# observation enters an actual multiplayer game or its random streams.
func relief_example(source: CityState) -> void:
	var planner := CoopSession.Mayors.Planner.new()
	planner.city = CityState.copy_for_edit(source)
	planner.level = 2
	planner.plan = {}
	planner.origin = Vector2i(16, 16)
	var districts := CoopSession.Mayors.Planner.Districts.new(planner)
	for x in range(2, 31, 2):
		for y in range(2, 31, 2):
			planner.city.set_tile_flag(x, y, Sc2TileFlags.WATER, false)
			planner.city.set_land_altitude(x, y, 10)
	planner.city.set_land_altitude(20, 12, 14)
	check(not districts.steep_foundation(), "keep approaches clear on a low terrace")
	planner.city.set_land_altitude(20, 12, 15)
	check(districts.steep_foundation(), "use small serviced plots on steep terrain")
	planner.city.set_tile_flag(20, 12, Sc2TileFlags.WATER, true)
	check(not districts.steep_foundation(), "exclude water from the land relief sample")


func plant_search(source: CityState) -> void:
	const Planner = CoopSession.Mayors.Planner
	var planner := Planner.new()
	planner.city = CityState.copy_for_edit(source)
	planner.own = CoopWorld.new()
	planner.own.engine = SimulationEngine.new(planner.city)
	planner.level = 3
	planner.plan = {"origin": 0}
	# A busy grid can still have spare capacity. With no available
	# connection the search must finish both halves of a 64-wide map.
	planner.own.engine.power_usage_percent = 90
	planner.city.tile_flags.fill(0)
	var sites := Planner.Sites.new(planner)
	check(sites.supply().is_empty() and planner.plan.get("site_scan") == Planner.Sites.SLICE, "scan first half")
	check(planner.reason == "wait", "do not let a civic project reset the generator search")
	planner.day += 1
	planner.reason = ""
	check(sites.supply().is_empty() and not planner.plan.has("site_scan"), "finish generator search")
	check(planner.reason.is_empty() and planner.plan.get("grid_due", 0) > planner.day, "release other projects after search")


func isolated_plant(source: CityState) -> void:
	const Planner = CoopSession.Mayors.Planner
	var planner := Planner.new()
	var city := CityState.copy_for_edit(source)
	planner.city = city
	planner.own = CoopWorld.new()
	planner.own.engine = SimulationEngine.new(city)
	planner.level = 3
	planner.plan = {}
	planner.developed = 400
	planner.powered = 200
	planner.own.engine.power_usage_percent = 50
	for x in range(10, 16):
		for y in range(10, 16):
			city.set_land_altitude(x, y, 10)
			city.set_terrain_id(x, y, 0)
			city.set_building_id(x, y, 0)
			city.set_zone_id(x, y, 0)
			city.set_tile_flag(x, y, Sc2TileFlags.WATER | Sc2TileFlags.POWERABLE, false)
	city.set_building_id(12, 11, Planner.B.COAL_POWER)
	city.set_building_id(13, 12, Planner.B.RESIDENTIAL_1X1_LAST)
	city.set_tile_flag(12, 11, Sc2TileFlags.POWERABLE, true)
	city.set_tile_flag(13, 12, Sc2TileFlags.POWERABLE, true)
	var gap := city.index_of(12, 12)
	var sites := Planner.Sites.new(planner)
	city.set_zone_id(12, 12, 8)
	check(sites.bridge_supply(gap, gap + 1).is_empty(), "keep the vacant runway clear")
	city.set_zone_id(12, 12, 0)
	var link := sites.bridge_supply(gap, gap + 1)
	check(link.get("start") == [12, 12] and link.get("group") == CityToolIds.Group.POWER, "restore a corner connection")
	check(city.building_id(12, 12) == 0, "power preview leaves the map untouched")
	city.set_building_id(13, 12, Planner.B.COAL_POWER)
	check(sites.bridge_supply(gap, gap + 1).is_empty(), "skip links without a gain in service")
	# A separated neighbourhood is close enough for a short aerial line.
	# The command must restore real service without changing the preview.
	planner.city = CityState.from_document(EmptyCityTemplate.create(128))
	city = planner.city
	city.set_funds(12000)
	city.set_building_id(10, 10, Planner.B.COAL_POWER)
	city.set_tile_flag(10, 10, Sc2TileFlags.POWERABLE | Sc2TileFlags.POWERED, true)
	for x in range(14, 18):
		for y in range(10, 14):
			city.set_building_id(x, y, Planner.B.RESIDENTIAL_1X1_LAST)
			city.set_tile_flag(x, y, Sc2TileFlags.POWERABLE, true)
	sites = Planner.Sites.new(planner)
	var source_index := city.index_of(10, 10)
	city.set_zone_id(12, 10, 8)
	check(sites.interconnect(source_index, source_index + 1).is_empty(), "respect an airport between grids")
	planner.day += 30
	city.set_zone_id(12, 10, 0)
	var tie := sites.interconnect(source_index, source_index + 1)
	check(tie.get("start") == [11, 10] and tie.get("finish") == [13, 10] and tie.get("limit", 0) > 0, "tie a separate valley to the grid")
	check(city.building_id(12, 10) == 0, "intertie preview leaves land untouched")


func coincident_expiry(source: CityState) -> void:
	const Planner = CoopSession.Mayors.Planner
	for age in [41, 42, 49, 50]:
		var planner := Planner.new()
		planner.city = CityState.copy_for_edit(source)
		planner.day = 80 * CityCalendar.DAYS_PER_YEAR
		planner.surplus = 500
		var chunk := planner.city.document.find_chunk("XMIC")
		chunk.decoded_payload.fill(0)
		for index in 3:
			var offset: int = index * Sc2MicrosimLayout.RECORD_SIZE
			chunk.decoded_payload[offset + Sc2MicrosimLayout.TILE_ID] = Planner.B.COAL_POWER if index == 0 else Planner.B.GAS_POWER
			chunk.decoded_payload[offset + Sc2MicrosimLayout.STAT_0] = age if index < 2 else age - 1
		planner.replacement_fund()
		check(planner.concurrent_renewal == (6000 if age >= 42 else 0), "group due plant costs by expiry year")


func input_response(source: CityState) -> void:
	coincident_expiry(source)
	relief_example(source)
	const G = CityToolIds.Group
	const S = CityToolIds.Services
	var planner := CoopSession.Mayors.Planner.new()
	var city := CityState.copy_for_edit(source)
	planner.city = city
	planner.level = 3
	planner.plan = {}
	planner.surplus = 1000
	var sites := CoopSession.Mayors.Planner.Sites.new(planner)
	var policy := CoopSession.Mayors.Planner.Renewal.new(planner)
	var p := Vector2i(12, 12)
	for k in ["XTRF", "XPLT", "XCRM", "XPLC", "XFIR", "XPOP"]:
		var chunk := city.document.find_chunk(k)
		var ordinary := CityDataGrid.index(chunk.decoded_payload, city.map_size, p.x, p.y)
		var central := CityDataGrid.index(chunk.decoded_payload, city.map_size, p.x + 1, p.y + 1)
		chunk.decoded_payload[ordinary] = 0
		chunk.decoded_payload[central] = 0
		var school := sites.suitability(p, 3, G.EDUCATION, CityToolIds.Education.SCHOOL)
		var clinic := sites.suitability(p, 3, G.SERVICES, S.HOSPITAL)
		var patrol := sites.suitability(p, 3, G.SERVICES, S.POLICE_STATION)
		var fire := sites.suitability(p, 3, G.SERVICES, S.FIRE_STATION)
		chunk.decoded_payload[ordinary] = 200
		chunk.decoded_payload[central] = 200
		match k:
			"XTRF": check(school > sites.suitability(p, 3, G.EDUCATION, CityToolIds.Education.SCHOOL), "avoid congested school entrance")
			"XPLT": check(clinic > sites.suitability(p, 3, G.SERVICES, S.HOSPITAL), "prefer clean clinic site")
			"XCRM": check(patrol < sites.suitability(p, 3, G.SERVICES, S.POLICE_STATION), "respond to crime")
			"XPLC": check(patrol > sites.suitability(p, 3, G.SERVICES, S.POLICE_STATION), "avoid duplicate police coverage")
			"XFIR": check(fire > sites.suitability(p, 3, G.SERVICES, S.FIRE_STATION), "avoid duplicate fire coverage")
			"XPOP": check(clinic < sites.suitability(p, 3, G.SERVICES, S.HOSPITAL), "serve local population")
	check(policy.local_value("absent", p) == -1, "unknown layer distinct from zero")
	city.document.set_misc_u32(Sc2MiscLayout.WORKFORCE_EDUCATION, 110)
	var adequate := policy.emergency_rate(Sc2BudgetLayout.SCHOOL, MayorApprovalPhase.complaint_weights(city))
	city.document.set_misc_u32(Sc2MiscLayout.WORKFORCE_EDUCATION, 60)
	check(adequate < policy.emergency_rate(Sc2BudgetLayout.SCHOOL, MayorApprovalPhase.complaint_weights(city)), "protect education during shortage")
	city.set_funds(500)
	check(sites.plant_choice() == -1, "do not commit reserve")
	city.set_funds(20000)
	check(sites.plant_choice() >= 0, "fund an available plant")
	for x in range(11, 21):
		for y in range(11, 21):
			city.set_terrain_id(x, y, 0)
			city.set_tile_flag(x, y, Sc2TileFlags.WATER, false)
			city.set_building_id(x, y, 0)
			city.set_land_altitude(x, y, 10)
	var gate := CoopSession.Mayors.Planner.Access.new(planner)
	var strip := Vector2i(16, 16)
	city.set_zone_id(strip.x, strip.y, 8)
	check(not gate.vacant(strip, false) and gate.vacant(strip, true), "only airport access can use its vacant edge")
	city.set_building_id(strip.x, strip.y, CoopSession.Mayors.Planner.B.RUNWAY)
	check(not gate.vacant(strip, true), "preserve a developed runway")
	city.set_building_id(strip.x, strip.y, 0)
	city.set_zone_id(strip.x, strip.y, 2)
	check(not gate.vacant(strip, true), "avoid nearby residential land")
	city.set_zone_id(strip.x, strip.y, 0)
	var flat := planner.grade_score(p, 8)
	city.set_land_altitude(13, 13, 14)
	check(flat < planner.grade_score(p, 8), "prefer smaller earthworks")
	city.set_building_id(p.x, p.y, CoopSession.Mayors.Planner.B.WATER_PUMP)
	city.set_tile_flag(p.x, p.y, Sc2TileFlags.POWERED, true)
	check(planner.pump_yield(p) == 0, "dry period without fresh water")
	city.set_tile_flag(12, 13, Sc2TileFlags.WATER, true)
	city.set_tile_flag(12, 13, Sc2TileFlags.SALT_WATER, false)
	check(planner.pump_yield(p) == 10, "adjacent fresh water improves dry supply")
	city.set_tile_flag(12, 13, Sc2TileFlags.SALT_WATER, true)
	check(planner.pump_yield(p) == 0, "salt water needs desalination")
	var land := CoopSession.Mayors.Planner.Land.new(planner)
	var coast := city.index_of(12, 13)
	check(not land.safe_water(coast), "protect pump intake")
	city.set_building_id(p.x, p.y, 0)
	check(land.safe_water(coast), "allow open salt shore preview")
	city.set_tile_flag(12, 13, Sc2TileFlags.SALT_WATER, false)
	check(not land.safe_water(coast), "retain fresh water")
	check(not planner.clear_site(Vector2i(12, 13), 1, 1, true, true), "retain fresh water in earthworks")

	check(sites.shore_project(G.REWARDS, CityToolIds.Rewards.LAUNCH), "allow a supplied arcology on reclaimed land")
	check(sites.shore_project(G.POWER, CityToolIds.Power.FUSION), "allow a new fusion site on the shore")
	check(not sites.shore_project(G.PORTS, CityToolIds.Ports.AIRPORT), "do not fill the sea for a runway")
	var gate_tile := Vector2i(14, 17)
	var junction := gate_tile + Vector2i.LEFT
	city.set_zone_id(junction.x, junction.y, 2)
	city.set_building_id(junction.x, junction.y, CoopSession.Mayors.Planner.B.RESIDENTIAL_2X2_FIRST)
	check(not land.can_open(junction), "keep multi-tile buildings at the street entrance")
	city.set_building_id(junction.x, junction.y, CoopSession.Mayors.Planner.B.RADIOACTIVE_WASTE)
	check(not land.can_open(junction), "keep contaminated land closed")
	for y in range(15, 20):
		for x in range(13, 20):
			city.set_zone_id(x, y, 0)
	city.set_building_id(junction.x, junction.y, CoopSession.Mayors.Planner.B.ROAD_STRAIGHT_1)
	for y in [16, 18]:
		city.set_tile_flag(13, y, Sc2TileFlags.POWERED, true)
		city.set_tile_flag(13, y, Sc2TileFlags.WATERED, true)
	planner.plan.spur = planner.tile(gate_tile)
	planner.plan.tip = city.index_of(19, 17)
	check(CoopSession.Mayors.Planner.valid(JSON.parse_string(JSON.stringify(planner.plan)), city.map_size), "resume a coastal street")
	var spur := land.finish_spur()
	check(spur.get("start") == [19, 17] and spur.get("finish") == [13, 17], "connect new frontage from the water side")
	check(not planner.plan.has("spur") and not planner.road_at(gate_tile), "preview does not build the road")
	planner.plan.spur = planner.tile(gate_tile)
	planner.plan.tip = city.index_of(18, 20)
	check(not CoopSession.Mayors.Planner.valid(planner.plan, city.map_size), "reject diagonal coastal checkpoint")
	planner.plan.tip = city.index_of(19, 17)
	city.set_tile_flag(13, 16, Sc2TileFlags.WATERED, false)
	check(land.finish_spur().is_empty(), "recheck both supplies after reclamation")
	city.set_building_id(junction.x, junction.y, 0)

	# A click on a dry bank can still open the bridge picker one tile
	# beyond it. The planned street must stop at the bank in this case.
	var end := Vector2i(16, 15)
	for y in range(16, 19):
		city.set_terrain_id(16, y, 53 if y == 16 else 52 if y == 18 else 65)
		city.set_tile_flag(16, y, Sc2TileFlags.WATER, true)
	city.set_building_id(16, 14, CoopSession.Mayors.Planner.B.ROAD_STRAIGHT_1)
	var click := NetworkCommand.apply(CityState.copy_for_edit(city), G.ROADS, 0, end, end, -1, 0)
	check(click.bridge_selection_required, "bridge offered beyond bank")
	var street := planner.build(G.ROADS, 0, end)
	check(street.get("finish") == [16, 14] and street.get("dragged", false), "drag inland at shore")
	check(city.building_id(16, 15) == 0, "dry run leaves bank intact")
	var result := NetworkCommand.apply(city, G.ROADS, 0, end, end + Vector2i.UP, -1, 0)
	check(result.ok and not result.bridge_built and planner.road_at(end) and city.is_water(16, 16), "shore remains open")


func neighbourhoods(source: CityState) -> void:
	const Planner = CoopSession.Mayors.Planner
	const G = CityToolIds.Group
	const P = CityToolIds.Power
	const B = Planner.B
	var planner := Planner.new()
	planner.city = CityState.copy_for_edit(source)
	planner.level = 2
	planner.plan = {"blocks": [], "origin": planner.city.index_of(16, 16), "streets": [planner.city.index_of(16, 20)]}
	var city := planner.city
	city.set_funds(20000)
	var urban := Planner.Urban.new(planner)
	var access := Planner.Gateways.new(planner)
	for x in range(0, 40):
		for y in range(10, 34):
			city.set_building_id(x, y, 0)
			city.set_zone_id(x, y, 0)
			city.set_terrain_id(x, y, 0)
			city.set_tile_flag(x, y, Sc2TileFlags.WATER, false)
	var p := Vector2i(16, 16)
	check(urban.centre_score(p) > urban.centre_score(Vector2i(1, 16)), "prefer a central tower site")
	var central := urban.centre_score(p)
	city.set_building_id(21, 17, B.RAIL_STATION)
	check(urban.centre_score(p) > central, "prefer a station near the tower")
	city.set_building_id(21, 17, B.SMALL_PARK)
	for y in range(13, 20):
		city.set_zone_id(20, y, 1)
	check(urban.park_value(p) < 0, "avoid duplicate pocket parks")
	city.set_building_id(21, 17, 0)
	check(urban.park_value(p) >= 7, "find homes without a park")
	city.set_building_id(15, 16, B.POLICE_STATION)
	check(urban.pressure(p, 3, G.SERVICES, CityToolIds.Services.POLICE_STATION) >= urban.CROWDED, "separate police sites")
	check(urban.pressure(p, 3, G.SERVICES, CityToolIds.Services.FIRE_STATION) == 0, "allow a combined emergency centre")
	for x in range(4, 16):
		for y in range(16, 20):
			city.set_building_id(x, y, B.GAS_POWER)
	check(urban.pressure(p, 4, G.POWER, P.GAS) >= urban.CROWDED, "detect a row of three gas plants")
	check(urban.pressure(p, 4, G.POWER, P.WIND) == 0 and urban.plant_limit(P.HYDRO) == 0, "allow wind farms and dams")
	var area := Rect2i(p, Vector2i(4, 4))
	check(urban.incompatible(city, area), "campus beside a power plant")
	check(not urban.incompatible(city, Rect2i(p + Vector2i.RIGHT, area.size)), "a strip separates the sites")
	city.set_building_id(21, 20, B.WATER_PUMP)
	check(urban.incompatible(city, Rect2i(p + Vector2i.RIGHT, area.size)), "pump diagonally beside a park")
	for kind in [B.LIBRARY, B.MUSEUM, B.SMALL_PARK, B.BIG_PARK, B.COLLEGE, B.STADIUM, B.MARINA, B.ZOO]:
		city.set_building_id(21, 20, kind)
		check(urban.incompatible(city, Rect2i(p + Vector2i.RIGHT, area.size), true), "later utility beside civic building")
	var land := Planner.Land.new(planner)
	check(not land.pocket(Vector2i(32, 13)), "leave expansion land open")
	for dir: Vector2i in RegionRules.DIRECTIONS:
		var q := Vector2i(32, 13) + dir
		city.set_building_id(q.x, q.y, B.SMALL_PARK)
	check(land.pocket(Vector2i(32, 13)), "plant an enclosed pocket")
	city.set_building_id(31, 13, B.POWER_LINE_STRAIGHT_1)
	check(not land.pocket(Vector2i(32, 13)), "keep utility corridor clear")
	check(not land.green_strip(Vector2i(32, 13)), "keep new tree groups away from utility lines")
	var strip := Vector2i(37, 13)
	city.set_building_id(37, 12, B.TREES_1)
	check(not land.green_strip(strip), "do not extend an isolated stand into open land")
	for x in [36, 37]:
		city.set_building_id(x, 14, B.RESIDENTIAL_1X1_LAST)
		city.set_zone_id(x, 14, 1)
	check(land.green_strip(strip) and not land.pocket(strip), "continue a stand along a residential frontage")
	city.set_building_id(37, 12, 0)
	city.set_building_id(38, 12, B.TREES_1)
	check(not land.green_strip(strip), "diagonal trees alone do not form a continuous stand")
	city.set_building_id(37, 14, B.LIBRARY)
	check(land.green_strip(strip), "shade a public frontage without an existing grove")
	check(Planner.Gateways.target(true, 0) == 36 and Planner.Gateways.target(true, 1000000) == 100, "airport growth")
	check(Planner.Gateways.target(false, 0) == 16 and Planner.Gateways.target(false, 100000) == 32, "port growth")
	var quay := access.berth(Vector2i(28, 17), Vector2i.UP)
	check(quay.get("start") == [23, 17] and quay.get("finish") == [28, 20], "reserve a working wharf")
	for dir: Vector2i in RegionRules.DIRECTIONS:
		var q := Vector2i(28, 17) + dir
		city.set_building_id(q.x, q.y, B.SMALL_PARK)
	check(not access.yard(city, Vector2i(28, 17)), "reject a disconnected wharf")
	check(access.berth(Vector2i(28, 17), Vector2i.UP).is_empty(), "avoid stranded port tiles")
	check(planner.clear_site(Vector2i(0, 12), 1, 3, false, false, true), "allow boundary lots")
	check(not planner.clear_site(Vector2i(-1, 12), 1, 3, false, false, true), "stay inside boundary")
	var corner := Vector2i(25, 25)
	var row := [planner.tile(corner), 5, 5, city.index_of(28, 29), G.RESIDENTIAL, 1, 0, 0]
	planner.plan.blocks.append(row)
	city.set_building_id(25, 25, B.ROAD_SLOPE_2)
	city.set_terrain_id(25, 25, 2)
	city.set_tile_flag(28, 30, Sc2TileFlags.POWERED, true)
	var districts := Planner.Districts.new(planner)
	check(districts.evaluate(Rect2i(corner, Vector2i(5, 5))).y < 0, "avoid a corner across a sloping road")
	check(districts.repair().is_empty() and row[6] == 1 and row[7] == 2, "release a blocked corner on a loaded map")
	city.set_building_id(25, 25, B.ROAD_STRAIGHT_1)
	city.set_terrain_id(25, 25, 0)
	check(districts.evaluate(Rect2i(corner, Vector2i(5, 5))).y >= 0, "allow a flat street junction")
	planner.plan.blocks.clear()
	planner.plan.main_from = city.index_of(28, 22)
	planner.plan.main_to = city.index_of(28, 25)
	planner.plan.blocks.append([city.index_of(25, 25), 7, 5, planner.plan.main_to, G.WATER, 1, 0, 1])
	check(Planner.valid(JSON.parse_string(JSON.stringify(planner.plan)), city.map_size), "restore pump main")
	planner.plan.main_from += city.map_size
	check(not Planner.valid(planner.plan, city.map_size), "reject diagonal main")
	planner.plan.erase("main_from")
	check(not Planner.valid(planner.plan, city.map_size), "reject incomplete main")
	metropolitan_sites()
	terminal_access()
	runway_access()
	passenger_reserve()
	# A separate flat fixture tests the neighbour command in each
	# orientation, independently of demand and terrain in the long runs.
	var doc := EmptyCityTemplate.create(128)
	doc.set_misc_u32(ToolAvailability.MISC_INVENTION_YEARS + 7 * 4, 0)
	planner.city = CityState.from_document(doc)
	planner.city.set_funds(20000)
	planner.plan = {}
	access = Planner.Gateways.new(planner)
	for dir: Vector2i in RegionRules.DIRECTIONS:
		var side := Vector2i(absi(dir.y), absi(dir.x))
		var border := dir.max(Vector2i.ZERO) * 127 + side * 32
		var point := border - dir * 12
		var road := access.connect_edge(point, border, false)
		check(road.get("connection") == 1 and road.get("limit", 0) > 0, "fund an external road")
		var highway := access.connect_edge(point, border, true)
		check(highway.get("connection") == 1 and highway.get("limit", 0) > 0, "fund an external highway")

	# Two independent streets, connected only after a quoted pass.
	var map := planner.city
	var first := NetworkCommand.apply(map, G.ROADS, 0, Vector2i(12, 12), Vector2i(12, 20), -1, 0)
	var other := NetworkCommand.apply(map, G.ROADS, 0, Vector2i(32, 12), Vector2i(32, 18), -1, 0)
	check(first.ok and other.ok, "create detached streets")
	planner.surplus = 2500
	var passes := Planner.Passes.new(planner)
	check(passes.axis(0, 1) == 10 and passes.axis(0, 2) == 5 and not passes.axis(B.SCHOOL, 0), "respect grades and buildings")
	check(passes.ports(B.ROAD_SLOPE_1) == 10 and passes.ports(B.ROAD_RAIL_CROSSING_1) == 5, "respect fixed road axes")
	var fringe := Planner.new()
	fringe.city = CityState.copy_for_edit(map)
	fringe.level = 3
	fringe.plan = {}
	fringe.surplus = 2500
	var towns := Planner.Passes.new(fringe)
	check(towns.connect_towns(true).is_empty(), "ignore small roads during satellite planning")
	NetworkCommand.apply(fringe.city, G.ROADS, 0, Vector2i(12, 20), Vector2i(12, 28), -1, 0)
	NetworkCommand.apply(fringe.city, G.ROADS, 0, Vector2i(32, 18), Vector2i(32, 28), -1, 0)
	fringe.day += 3000
	check(towns.connect_towns(true).get("limit", 0) > 0, "fund a link between developed satellite streets on flat land")
	var funds_before := map.funds()
	var order := passes.connect_towns()
	check(passes.groups.size() == 2 and order.get("limit", 0) > 0, "quote a mountain road")
	check(map.building_id(20, 12) == 0 and map.funds() == funds_before, "leave the original map and budget alone")
	if order.get("kind") == "build":
		var a := Vector2i(order.start[0], order.start[1])
		var b := Vector2i(order.finish[0], order.finish[1])
		var road := NetworkCommand.apply(map, G.ROADS, 0, a, b, -1, 0)
		passes.survey()
		check(road.ok and road.cost == order.limit and passes.groups.size() == 1, "connect both streets at the quoted price")
	var supplies := Planner.Sites.new(planner)
	var pipe := Sc2TileFlags.PIPED
	for x in range(10, 30):
		map.set_tile_flag(x, 32, pipe, x != 20)
	var left := map.index_of(10, 32)
	var right := map.index_of(29, 32)
	var branch := supplies.branch(map, left, pipe)
	check(branch.size() == 10 and not branch.has(right), "a dry valley has its own water network")
	map.set_tile_flag(20, 32, pipe, true)
	check(supplies.branch(map, left, pipe).has(right), "detect the shared pipe after connecting the valleys")
	# The dry house is at the far end of the branch. A local search at
	# that house would never find the one missing pipe by the intake.
	map.set_tile_flag(20, 32, pipe, false)
	map.set_building_id(11, 32, B.WATER_PUMP)
	map.set_tile_flag(11, 32, Sc2TileFlags.POWERED, true)
	map.set_building_id(29, 32, B.WATER_PUMP)
	map.set_tile_flag(29, 32, Sc2TileFlags.POWERED, true)
	for y in range(31, 34):
		map.set_tile_flag(30, y, Sc2TileFlags.WATER, true)
	map.set_building_id(10, 32, B.LOWER_CLASS_HOMES_1X1_1)
	map.set_building_id(21, 32, B.LOWER_CLASS_HOMES_1X1_1)
	map.document.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
	map.document.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
	var dry := WaterPhase.run(map)
	check(dry.ok and dry.watered_consumers < dry.consumers and dry.supply >= dry.consumers, "spare intake beside a dry branch")
	var tie := supplies.dry_feed(map)
	check(tie.get("start") == [20, 32] and tie.get("finish") == [20, 32], "connect the dry branch at the intake")
	check(not map.is_piped(20, 32), "keep the trial pipe off the live map")
	var join := NetworkCommand.apply(map, G.WATER, 0, Vector2i(20, 32), Vector2i(20, 32), -1, 0)
	var wet := WaterPhase.run(map)
	check(join.ok and join.cost == tie.get("limit") and wet.ok and wet.watered_consumers == wet.consumers, "restore service at the quoted cost")
	check(supplies.dry_feed(map).is_empty(), "leave a supplied network alone")
	check(Planner.valid(JSON.parse_string(JSON.stringify(planner.plan)), map.map_size), "save and restore the road survey")


func metropolitan_limits() -> void:
	const Sites = CoopSession.Mayors.Planner.Sites
	check(Sites.expansion_fund() == 180000, "cover fusion, its replacement and a first arcology")
	check(Sites.reserve_threshold(64 * 64, false) == 600, "do not preempt early expansion")
	check(Sites.reserve_threshold(64 * 64, true) == 204, "check small isolated districts before growth stalls")
	for edge in [128, 256]:
		for confined in [false, true]:
			check(Sites.reserve_threshold(edge * edge, confined) == 600, "large city reserve timing")
	for size in [128, 256]:
		var routes := []
		var blocks := []
		var streets := []
		for x in 9:
			for y in 8:
				var site: int = (2 + 5 * x) * int(size) + 2 + 5 * y
				blocks.append([site, 6, 6, site + 2, CityToolIds.Group.RESIDENTIAL, 1, 1, 0])
				streets.append(site)
		for y in 16:
			routes.append([65 * int(size) + 8 + 6 * y, 0, 9, 2, 0, CityToolIds.Group.COMMERCIAL, 0, 1, 0])
		var plan := {"blocks": blocks, "routes": routes, "streets": streets}
		check(CoopSession.Mayors.Planner.valid(JSON.parse_string(JSON.stringify(plan)), size), "large city checkpoint")
		plan.satellite = int(streets[1]) - 4
		check(CoopSession.Mayors.Planner.valid(JSON.parse_string(JSON.stringify(plan)), size), "satellite after JSON round trip")
		plan.satellite += 1
		check(not CoopSession.Mayors.Planner.valid(plan, size), "unknown satellite street")
		plan.erase("satellite")
		var renewal := {"rebuild": 5 * size + 8, "rebuild_due": 2000, "previous": CityToolIds.Group.POWER,
			"new_kind": 256 * CityToolIds.Group.REWARDS + CityToolIds.Rewards.FOREST}
		check(CoopSession.Mayors.Planner.valid(renewal, size), "replacement can resume")
		renewal.new_kind = 256 * CityToolIds.Group.EDUCATION + CityToolIds.Education.MUSEUM
		check(CoopSession.Mayors.Planner.valid(renewal, size), "campus can resume")
		renewal.new_kind += 1
		check(not CoopSession.Mayors.Planner.valid(renewal, size), "unknown campus rejected")
		for group: int in [CityToolIds.Group.RESIDENTIAL, CityToolIds.Group.COMMERCIAL]:
			renewal.new_kind = 256 * group + 1
			check(CoopSession.Mayors.Planner.valid(JSON.parse_string(JSON.stringify(renewal)), size), "reuse served power sites")
			renewal.previous = CityToolIds.Group.REWARDS
			check(not CoopSession.Mayors.Planner.valid(renewal, size), "protect rewards from conversion")
			renewal.previous = CityToolIds.Group.POWER
		renewal.new_kind = 256 * CityToolIds.Group.INDUSTRIAL + 1
		check(not CoopSession.Mayors.Planner.valid(renewal, size), "protect utility from rezoning")
		renewal.previous = CityToolIds.Group.COMMERCIAL
		check(CoopSession.Mayors.Planner.valid(JSON.parse_string(JSON.stringify(renewal)), size), "surplus shop conversion resumes")
		renewal.new_kind = 0
		check(not CoopSession.Mayors.Planner.valid(renewal, size), "unrelated demolition rejected")
		var line := {"line_a": 5 * size + 8, "line_b": 5 * size + 22, "line_until": 42, "line_side": -1}
		check(CoopSession.Mayors.Planner.valid(line, size), "transit can resume")
		line.line_b += size
		check(not CoopSession.Mayors.Planner.valid(line, size), "invalid highway rejected")
		blocks.back()[0] = int(size) * int(size) - 1
		check(not CoopSession.Mayors.Planner.valid(plan, size), "block crossing map edge")


func mountain_case() -> void:
	var session := start(3, 719, 64, 1, "region", 100000, 10, true)
	var world: SharedWorld = session.world
	var key := world.actors[1]
	var own: CoopWorld = world.municipalities[key]
	var graded := false
	for tick in 4500:
		var before := own.city.funds()
		var action := CoopSession.Mayors.step(session)
		if not action.is_empty():
			check(action.result.ok, "mountain order")
			if action.command.get("group") == CityToolIds.Group.BULLDOZER:
				check(own.city.funds() < before and before - own.city.funds() <= action.command.limit, "paid grading")
				graded = true
		own.advance(0.2)
		if own.city.age_in_days() >= 1500:
			break
	var plan: Dictionary = session.members[key].plan
	check(graded and own.city.population() > 0 and plan.get("blocks", []).size() >= 2, "mountain growth")
	var planner := CoopSession.Mayors.Planner.new()
	planner.city = own.city
	planner.plan = plan
	var roads := Corridors.new(planner)
	var climbed := false
	for row: Array in roads.routes:
		if row[Corridors.DONE] and row[Corridors.RAMP]:
			var strip := Corridors.Strip.new(row, own.city.map_size)
			for p in roads.street_tiles(strip):
				check(planner.road_at(p), "continuous mountain road")
			var end := strip.lot(strip.length, 0)
			var junction := strip.junction
			climbed = climbed or own.city.land_altitude(end.x, end.y) != own.city.land_altitude(junction.x, junction.y)
	check(climbed, "street on a second terrace")
	var village := CoopSession.Mayors.Planner.new()
	village.city = own.city
	village.own = own
	village.plan = {"terrace": plan.origin}
	village.day = 5 * CityCalendar.DAYS_PER_YEAR
	village.surplus = 40
	var land := CoopSession.Mayors.Planner.Districts.new(village)
	check(land.infill_budget() == (300 if own.engine.power_usage_percent <= 85 else 0), "price small infill against live capacity")
	village.surplus = -1
	check(land.infill_budget() == 0, "protect village reserves during deficit")
	village.surplus = 40
	village.plan.erase("terrace")
	check(land.infill_budget() == 0, "retain planned room outside a terrace")
	village.developed = 250
	check(land.infill_budget() == 1800, "allow for extensions to a larger district")
	session.stop()
	session.free()


func transport_case() -> void:
	var session := start(3, 42)
	var key: String = session.world.actors[1]
	var own: CoopWorld = session.world.municipalities[key]
	var train := false
	for tick in 4500:
		var action := CoopSession.Mayors.step(session)
		if not action.is_empty():
			check(action.result.ok, "transport order")
		own.advance(0.2)
		if not train:
			for i in own.city.thing_count():
				if own.city.thing(i).type == Sc2ThingLayout.Type.TRAIN_ENGINE:
					train = true
		if own.city.age_in_days() >= 1500:
			break
	check(train and own.city.age_in_days() >= 1500, "running train")
	var plan: Dictionary = session.members[key].plan
	var decoded: Dictionary = JSON.parse_string(JSON.stringify(session.members))
	var saved := {"members": decoded, "host": session.token, "seats": {}}
	check(CoopSession.Mayors.valid(saved, session.world) and decoded[key].plan.get("routes", []) == plan.get("routes", []), "transport checkpoint")
	if not plan.get("routes", []).is_empty():
		decoded[key].plan.routes[0][8] = 4
		check(not CoopSession.Mayors.valid(saved, session.world), "invalid ramp rejected")
	check_tracks(own.city)
	session.stop()
	session.free()


func check_tracks(city: CityState) -> void:
	const B = CoopSession.Mayors.Planner.B
	var tracks: Array[Vector2i] = []
	var stations: Array[Vector2i] = []
	var bends := 0
	for x in city.map_size:
		for y in city.map_size:
			var id := city.building_id(x, y)
			if id == B.RAIL_STATION:
				check(city.is_powered(x, y), "powered station")
				stations.append(Vector2i(x, y))
			elif id >= B.RAIL_FIRST and id <= B.RAIL_LAST:
				tracks.append(Vector2i(x, y))
				if id >= B.RAIL_CURVE_1 and id <= B.RAIL_CURVE_4:
					bends += 1
	check(stations.size() >= 8 and bends >= 4, "two stations with diagonal track")
	if tracks.is_empty():
		return
	var reached: Array[Vector2i] = [tracks.pop_back()]
	var platforms := {}
	for p in reached:
		for direction: Vector2i in RegionRules.DIRECTIONS:
			var q: Vector2i = p + direction
			if q in tracks:
				tracks.erase(q)
				reached.append(q)
			if q in stations:
				platforms[q] = true
	check(tracks.is_empty() and platforms.size() == stations.size() / 2, "one line serving every station")


func passenger_reserve() -> void:
	const Planner = CoopSession.Mayors.Planner
	var planner := Planner.new()
	planner.city = CityState.from_document(EmptyCityTemplate.create(128))
	planner.own = CoopWorld.new()
	planner.own.engine = SimulationEngine.new(planner.city)
	planner.level = 3
	planner.plan = {"routes": []}
	planner.surplus = 900
	planner.day = 50000
	var corridors := Planner.Corridors.new(planner)
	for i in 40:
		corridors.routes.append([planner.tile(Vector2i(i + 10, 25)), 1, 10, 3, 0, CityToolIds.Group.RESIDENTIAL, 0, 1, 0])
	check(corridors.reserve_line(), "protect a passenger line before the last street sites fill up")
	var until := int(planner.plan.get("train_until", 0))
	check(until == planner.day + 10 * CityCalendar.DAYS_PER_YEAR, "bound savings for the rail project")
	planner.own.engine.rail_passengers = 1
	check(not corridors.reserve_line(), "respect existing rail usage")
	planner.own.engine.rail_passengers = 0
	corridors.routes[1][Planner.Corridors.TRAIN] = 1
	check(not corridors.reserve_line(), "do not duplicate a rail investment")
	corridors.routes[1][Planner.Corridors.TRAIN] = 0
	planner.day = until
	check(not corridors.reserve_line() and not corridors.reserve_line(), "release the streets after an unsuccessful search")


func runway_access() -> void:
	const Planner = CoopSession.Mayors.Planner
	const B = Planner.B
	var ai := Planner.new()
	ai.city = CityState.from_document(EmptyCityTemplate.create(128))
	var city := ai.city
	ai.level = 3
	ai.surplus = 900
	city.set_funds(ai.reserve() + 2000)
	var cash := city.funds()
	var runway := Vector2i(44, 44)
	var street := Vector2i(44, 39)
	for x in range(41, 49):
		for y in range(40, 48):
			city.set_zone_id(x, y, 8)
	city.set_building_id(44, 39, B.ROAD_STRAIGHT_1)
	city.tile_flags[ai.tile(runway)] = Sc2TileFlags.POWERED
	for kind in [B.RUNWAY, B.RUNWAY_CROSSING, B.CONTROL_TOWER_1]:
		city.set_building_id(44, 44, kind)
		ai.plan = {"access_walk": ai.tile(runway)}
		var access := Planner.Access.new(ai)
		var order := access.approach()
		if kind == B.CONTROL_TOWER_1:
			check(order.is_empty(), "keep the terminal budget rule")
			continue
		check(order.get("group") == CityToolIds.Group.ROADS and order.get("start") == [44, 40] and order.get("finish") == [44, 41], "reach the runway from the street over vacant apron")
		check(city.funds() == cash and city.building_id(44, 44) == kind and city.building_id(44, 40) == B.EMPTY, "preview without mutating the airport")
		for blocked in [B.SMALL_PARK, B.AIRPORT_BUILDING_1, B.CONTROL_TOWER_2]:
			city.set_building_id(44, 40, blocked)
			check(not access.vacant(street + Vector2i.DOWN, true), "retain existing airport infrastructure")
		city.set_building_id(44, 40, B.EMPTY)
		ai.owner = 1
		ai.world = SharedWorld.new()
		ai.world.owners.resize(city.buildings.size())
		ai.world.owners.fill(1)
		ai.world.owners[ai.tile(street + Vector2i.DOWN)] = 2
		check(not access.vacant(street + Vector2i.DOWN, true), "retain another mayor's airport land")
		ai.owner = 0


func terminal_access() -> void:
	const Planner = CoopSession.Mayors.Planner
	const B = Planner.B
	var ai := Planner.new()
	ai.city = CityState.from_document(EmptyCityTemplate.create(128))
	var city := ai.city
	ai.plan = {}
	ai.level = 3
	city.set_funds(50000)
	var tower := Vector2i(44, 44)
	city.set_building_id(44, 44, B.CONTROL_TOWER_1)
	city.set_building_id(44, 39, B.ROAD_STRAIGHT_1)
	for y in range(40, 42):
		city.set_building_id(44, y, B.LOWER_CLASS_HOMES_1X1_1)
		city.set_zone_id(44, y, 2)
	var access := Planner.Access.new(ai)
	city.set_building_id(44, 41, B.SMALL_PARK)
	check(access.airfield_access(tower).is_empty(), "keep public lots along an airport approach")
	city.set_building_id(44, 41, B.LOWER_CLASS_HOMES_1X1_1)
	city.set_building_id(43, 40, B.CONTROL_TOWER_2)
	check(access.airfield_access(tower).is_empty(), "keep housing when another terminal already has access")
	city.set_building_id(43, 40, B.EMPTY)
	var order := access.airfield_access(tower)
	check(order.get("group") == CityToolIds.Group.BULLDOZER and order.get("limit", 0) > 0, "price clearance of a short airport approach")
	check(ai.plan.get("passage") == ai.tile(Vector2i(44, 40)) and ai.plan.get("exit_tile") == ai.tile(Vector2i(44, 41)), "resume the correct road after clearance")
	check(city.building_id(44, 41) == B.LOWER_CLASS_HOMES_1X1_1 and city.funds() == 50000, "leave live lots and cash intact during planning")
	check(not Planner.valid({"frontage": 128 * 128}, 128), "reject an off-map terminal frontage")
	ai.plan = {}
	for x in [65, 72]:
		NetworkCommand.apply(city, CityToolIds.Group.ROADS, 0, Vector2i(x, 58), Vector2i(x, 68), -1, 0)
	for x in range(66, 72):
		city.set_building_id(x, 64, B.COMMERCIAL_1X1_FIRST)
		city.set_zone_id(x, 64, 4)
	var passes := Planner.Passes.new(ai)
	passes.survey()
	var west := passes.labels[ai.tile(Vector2i(65, 64))]
	var east := passes.labels[ai.tile(Vector2i(72, 64))]
	check(west != east and passes.reopen_road(west, west).is_empty(), "never cut across a connected district")
	city.set_building_id(69, 64, B.SCHOOL)
	check(passes.reopen_road(west, east).is_empty(), "protect a school between the two road networks")
	city.set_building_id(69, 64, B.COMMERCIAL_1X1_FIRST)
	var cut := passes.reopen_road(west, east)
	check(cut.get("limit", 0) > 0 and cut.get("path", []).size() == 6 and Planner.valid(ai.plan, 128), "quote a short street through ordinary lots")
	check(city.building_id(69, 64) == B.COMMERCIAL_1X1_FIRST, "quote the street on a copy")
	check(not Planner.valid({"passage": 5, "exit_tile": 11}, 128), "reject an oversized street clearance")


func metropolitan_sites() -> void:
	const Planner = CoopSession.Mayors.Planner
	const G = CityToolIds.Group
	const B = Planner.B
	var planner := Planner.new()
	planner.city = CityState.from_document(EmptyCityTemplate.create(128))
	var city := planner.city
	city.set_funds(500000)
	planner.level = 3
	planner.plan = {}
	planner.zones = Vector3i(2200, 1000, 1100)
	planner.developed = 3200
	var metro := Planner.Metropolis.new(planner)
	var urban := Planner.Urban.new(planner)
	var sites := Planner.Sites.new(planner)
	city.document.set_misc_u32(Sc2MiscLayout.TILE_COUNTS + B.PRISON * 4, 16)
	city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 110000)
	city.document.set_misc_u32(Sc2MiscLayout.ARCOLOGY_POPULATION, 1200000)
	city.document.set_misc_u32(Sc2MiscLayout.OLD_ARRESTS, 2500)
	check(sites.custody_needed(18), "plan for sustained overcrowding")
	city.document.set_misc_u32(Sc2MiscLayout.PRISON_BONUS, 1)
	check(not sites.custody_needed(18), "retain adequate capacity")
	city.document.set_misc_u32(Sc2MiscLayout.PRISON_BONUS, 0)
	city.document.set_misc_u32(Sc2MiscLayout.OLD_ARRESTS, 800)
	check(not sites.custody_needed(18), "avoid expansion for a passing spike")
	var p := Vector2i(16, 16)
	for x in range(16, 20):
		for y in range(16, 20):
			city.set_zone_id(x, y, 4)
			city.set_building_id(x, y, B.ABANDONED_1X1_FIRST)
	var idle := metro.parcel(p, Vector3i.ZERO)
	check(idle == Vector2i(0, G.COMMERCIAL), "prefer vacant shops for renewal")
	city.set_building_id(16, 16, B.COMMERCIAL_1X1_FIRST)
	check(metro.parcel(p, Vector3i(0, 1800, 0)).x > idle.x, "protect active jobs in demand")
	for id in [B.FIRST_ROAD, B.SCHOOL, B.SMALL_PARK, B.RADIOACTIVE_WASTE, B.LAUNCH_ARCOLOGY]:
		city.set_building_id(16, 16, id)
		check(metro.parcel(p, Vector3i.ZERO).y < 0, "protect infrastructure and restricted sites")
	city.set_building_id(16, 16, 0)
	city.set_tile_flag(16, 16, Sc2TileFlags.WATER, true)
	check(metro.parcel(p, Vector3i.ZERO).y < 0, "exclude submerged renewal lots")
	for x in range(4, 16):
		for y in range(16, 20):
			city.set_building_id(x, y, B.ARCOLOGY_FIRST + x / 4 - 1)
	check(urban.pressure(p, 4, G.REWARDS, 5) >= 3 * urban.CROWDED, "trace a mixed group of three towers")
	var renewal := {"rebuild": planner.tile(p), "new_kind": G.COMMERCIAL * 256 + 1, "previous": G.REWARDS, "rebuild_due": 100}
	renewal.retired_tower = B.CITY_HALL
	check(not Planner.valid(renewal, 128), "protect unique rewards from redevelopment")
	renewal.retired_tower = B.FOREST_ARCOLOGY
	check(Planner.valid(renewal, 128), "restore conversion of a tower to commerce")
	renewal.new_kind = G.SERVICES * 256
	check(not Planner.valid(renewal, 128), "reject an unrelated tower conversion")
	renewal.erase("retired_tower")
	renewal.previous = G.EDUCATION
	check(Planner.valid(renewal, 128), "restore neighbourhood policing project")
	renewal.new_kind = G.SERVICES * 256 + CityToolIds.Services.HOSPITAL
	check(not Planner.valid(renewal, 128), "reject an unrelated school conversion")
	planner.plan.support = 7900
	planner.goal = "endless"
	planner.surplus = 9000
	check(sites.patrol_reserve() == 4, "keep growth capacity before reaching the target")
	city.document.set_misc_u32(Sc2MiscLayout.ARCOLOGY_POPULATION, 4300000)
	check(sites.patrol_reserve() == 1, "allow a funded late patrol without exhausting capacity")
	planner.goal = "population"
	check(sites.patrol_reserve() == 4, "retain the reserve in a race")
	var cursor: int = planner.plan.get("parcel_walk", 0)
	check(metro.alternative(sites, CityToolIds.Rewards.LAUNCH).is_empty() and not planner.plan.has("parcel_walk"), "avoid an extra search in a race")
	planner.goal = "endless"
	check(metro.alternative(sites, CityToolIds.Rewards.LAUNCH).is_empty() and planner.plan.parcel_walk != cursor, "bound the search on an unserved map")
	check(Planner.valid(planner.plan, 128), "keep the survey cursor across a session save")
	var seniors := Planner.new()
	seniors.city = CityState.copy_for_edit(city)
	seniors.goal = "endless"
	seniors.level = 3
	seniors.plan = {}
	seniors.surplus = 9000
	seniors.city.set_funds(500000)
	var demographic := Planner.Metropolis.new(seniors)
	for cohort in 12:
		seniors.city.document.set_misc_u32(Sc2MiscLayout.POPULATION_TABLE + cohort * 12, 0)
	seniors.city.document.set_misc_u32(Sc2MiscLayout.POPULATION_TABLE + 11 * 12, 100000)
	check(demographic.needs_workers(), "notice an ageing city despite a large ordinary population")
	seniors.city.document.set_misc_u32(Sc2MiscLayout.POPULATION_TABLE + 10 * 12, 440)
	check(not demographic.needs_workers(), "count the last working cohort before expanding")
	seniors.city.document.set_misc_u32(Sc2MiscLayout.POPULATION_TABLE + 10 * 12, 1)
	seniors.surplus = 0
	check(not demographic.needs_workers(), "fund existing services before opening another district")
	# The nearest wet trunk is 55 tiles from an isolated settlement.
	city.set_building_id(39, 90, B.WATER_PUMP)
	city.set_tile_flag(39, 90, Sc2TileFlags.POWERED, true)
	city.set_tile_flag(39, 90, Sc2TileFlags.PIPED, true)
	city.set_building_id(40, 90, B.LOWER_CLASS_HOMES_1X1_1)
	city.set_tile_flag(40, 90, Sc2TileFlags.PIPED, true)
	for x in range(95, 98):
		city.set_building_id(x, 90, B.WATER_PUMP)
		city.set_tile_flag(x, 90, Sc2TileFlags.POWERED, true)
		city.set_tile_flag(x, 90, Sc2TileFlags.PIPED, true)
		city.set_tile_flag(x, 91, Sc2TileFlags.WATER, true)
	city.document.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
	city.document.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
	var dry := WaterPhase.run(city)
	check(dry.ok and dry.watered_consumers < dry.consumers, "keep a dry outlying house in the supply check")
	var link := sites.span(city, city.index_of(40, 90), Sc2TileFlags.PIPED, Sc2TileFlags.WATERED, true)
	check(link.get("start") == [41, 90] and link.get("finish") == [94, 90] and link.get("limit", 0) > 0, "fund a remote water crossing")
	check(not city.is_piped(65, 90), "quote the remote crossing on a copy")
	var clinic := CityState.copy_for_edit(city)
	clinic.set_building_id(84, 90, B.HOSPITAL)
	clinic.set_tile_flag(84, 90, Sc2TileFlags.PIPED, true)
	var medic := Planner.new()
	medic.city = clinic
	medic.level = 3
	medic.plan = {"pipe_walk": clinic.index_of(84, 90)}
	var service := Planner.Sites.new(medic).water_link()
	check(service.get("start") == [85, 90] and service.get("finish") == [94, 90] and service.get("limit", 0) > 0, "fund an isolated clinic beyond the local water search")
	check(not clinic.is_piped(85, 90), "keep the clinic connection on the trial map")
	clinic.set_tile_flag(91, 90, Sc2TileFlags.PIPED, true)
	check(not Planner.Sites.new(medic).remote_service(clinic.index_of(84, 90)), "prefer a local feeder when a pipe is in reach")
	var source := Vector2i(50, 50)
	city.set_tile_flag(50, 50, Sc2TileFlags.POWERED, true)
	var bank := [city.index_of(47, 50), 7, 5, planner.tile(source), G.WATER, 1, 0, 1]
	var districts := Planner.Districts.new(planner)
	var first := districts.waterworks(bank, Rect2i(48, 51, 5, 3))
	check(first.get("start") == [50, 51], "connect the first pump to the feeder")
	var road := Rect2i(46, 46, 8, 8)
	city.set_tile_flag(59, 50, Sc2TileFlags.WATER, true)
	check(districts.depths(road, Vector2i.RIGHT)[0] == 6, "shorten a street near water")
	check(planner.valley_cost(Vector2i(46, 42), 16) < planner.valley_cost(Vector2i(1, 1), 16), "prefer space for future districts")
