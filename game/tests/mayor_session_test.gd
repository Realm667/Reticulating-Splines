extends "res://tests/mayor_test.gd"
## Integration tests. Mutations below inject disruptions into disposable cities.


func run() -> void:
	var args := OS.get_cmdline_user_args()
	match args[0] if not args.is_empty() else "session":
		"crisis":
			crisis(int(args[1]), args[2] if args.size() > 2 else "region")
		"load":
			load_case(args[1] if args.size() > 1 else "region")
		"expansion":
			expansion_case()
		"endgame":
			endgame_case("region")
			endgame_case("shared")
		"shared":
			shared_case()
		"resume":
			session_case("shared")
		_:
			session_case("region")
			if args.is_empty():
				shared_case()
				endgame_case("shared")
	print("Mayor integration failures ", failures)
	quit(int(failures > 0))


func session_case(mode: String) -> void:
	var session := start(3, 42, 64, 2, mode)
	var world: SharedWorld = session.world
	var key := world.actors[1]
	var second := world.actors[2]
	check(not session.network_open() and not session.new_seats_allowed(), "closed to clients")
	check(session.members[key].color != session.members[second].color, "distinct colors")
	session.request({"kind": "speed", "speed": 1})
	session._process(0.2)
	check(session.members[key].sequence == 0 and world.city.age_in_days() == 0, "paused")
	session.request({"kind": "speed", "speed": 5})
	for tick in 1000:
		session._process(0.2)
		if int(session.members[second].sequence) >= 2 and int(session.members[key].sequence) >= 2:
			break
	check(session.members[key].sequence > 0 and session.members[second].sequence > 0, "both play")
	if session.mayor_turn == 0:
		session._process(0.2)
	var next_seat := session.mayor_turn
	var amount: int = world.municipalities[key].city.funds()
	var sequence := int(session.members[key].sequence)
	var path := "user://computer-session.sc2mp"
	var write_error := session.save_session(path)
	check(write_error.is_empty(), "write " + write_error)
	if write_error.is_empty():
		var copy := CoopSession.new()
		root.add_child(copy)
		copy.credential = session.credential
		var read_error := copy.resume_session(path, 0, "", "Host")
		check(read_error.is_empty() and (copy.world is RegionWorld) == (mode == "region") and copy.members[key].sequence == sequence, "session file " + read_error)
		check(next_seat > 0 and copy.mayor_turn == next_seat, "retain next mayor")
		copy.stop()
		copy.free()
	var checkpoint := session.city_checkpoint()
	check(checkpoint.error.is_empty(), "checkpoint " + checkpoint.error)
	if checkpoint.error.is_empty():
		var other := CoopSession.new()
		root.add_child(other)
		check(not other.restore_embedded(checkpoint.document, key).is_empty(), "no takeover")
		other.free()
		var error := session.restore_embedded(checkpoint.document)
		check(error.is_empty(), "restore " + error)
		if error.is_empty():
			check(session.requested_speed.size() == 3 and session.members[key].ai_level == 3, "retained AI")
			session.request({"kind": "lobby_ready", "ready": true})
			session.request({"kind": "lobby_start"})
			check(not session.waiting_for_start and not session.execute(key, {"id": sequence, "kind": "bond"}).ok, "replay denied")
			check(session.world.municipalities[key].city.funds() == amount, "same treasury")
			if mode == "region":
				session.request({"kind": "view_city", "seat": key.sha256_text()})
				check(session.latest.visiting, "read-only visit")
				var host_cash := session.world.city.funds()
				session.request({"kind": "bond"})
				check(session.world.city.funds() == host_cash and session.world.municipalities[key].city.funds() == amount, "no visitor edits")
				session.request({"kind": "view_city", "seat": session.token.sha256_text()})
			session.request({"kind": "speed", "speed": 5})
			for tick in 45:
				session._process(0.2)
			check(int(session.members[key].sequence) > sequence, "continues planning")
	session.stop()
	session.free()


func crisis(level: int, mode: String) -> void:
	var session := start(level, 42, 64, 1, mode)
	var world: SharedWorld = session.world
	var key := world.actors[1]
	var child: CoopWorld = world.municipalities[key]
	var member: Dictionary = session.members[key]
	for i in 800:
		CoopSession.Mayors.step(session)
		child.advance(0.2)
		if child.city.age_in_days() >= 250:
			break
	var origin := Vector2i(int(member.plan.origin) / 64, int(member.plan.origin) % 64)
	var target := origin + Vector2i(1, 4)
	var start_day := child.city.age_in_days()
	var pump := origin + Vector2i(0, 5)
	check(child.city.is_powered(pump.x, pump.y), "live pump before outage")
	for x in 4:
		var p := origin + Vector2i(x, 4)
		check(child.city.set_building_id(p.x, p.y, 0), "remove power feed")
		child.city.tile_flags[child.city.index_of(p.x, p.y)] = 0
	check(child.city.document.find_chunk("XBIT").set_decoded_payload(child.city.tile_flags, true), "sync damage")
	var outage := PowerPhase.run(child.city, SimRandom.new(10))
	print("Pump outage ", not child.city.is_powered(pump.x, pump.y))
	check(outage.ok and not child.city.is_powered(pump.x, pump.y), "supply interrupted")
	var restored := false
	for i in 60:
		child.advance(0.2)
		var action := CoopSession.Mayors.step(session)
		if not action.is_empty() and action.command.get("group") == CityToolIds.Group.POWER and action.result.ok:
			restored = child.city.building_id(target.x, target.y) != 0
			print("Power response days ", child.city.age_in_days() - start_day, " repaired=", restored)
			break
	var repaired := CityState.copy_for_edit(child.city)
	var repair := PowerPhase.run(repaired, SimRandom.new(10))
	check(restored and repaired.is_powered(pump.x, pump.y) and repair.supplied_consumers == repair.consumers, "repair")
	var cash := child.city.funds()
	child.city.set_funds(500)
	for i in 50:
		child.advance(0.2)
		CoopSession.Mayors.step(session)
		if BudgetPhase.funding_values(child.city)[0] == 12:
			break
	check(BudgetPhase.funding_values(child.city)[0] == 12, "budget response")
	print("Crisis rates ", BudgetPhase.funding_values(child.city))
	child.city.set_funds(cash)
	world.city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 5000)
	for i in 110:
		child.advance(0.2)
		CoopSession.Mayors.step(session)
		if BudgetPhase.funding_values(child.city)[0] == 7 - level:
			break
	check(member.plan.behind == 1 and BudgetPhase.funding_values(child.city)[0] == 7 - level, "catch-up tax")
	print("Catch-up ", BudgetPhase.funding_values(child.city)[0])
	world.city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 0)
	child.city.set_no_disasters_enabled(false)
	var fire := child.engine.start_disaster(1, origin + Vector2i(2, 6))
	# The native start includes a first update that can extinguish a fire.
	# Let a finished incident end before triggering a new, actionable one.
	for attempt in 4:
		if DisasterFocus.find_point(child.city).x >= 0:
			break
		for tick in 60:
			child.advance(0.2)
			if child.engine.active_disaster_type == 0:
				break
		if child.engine.active_disaster_type != 0:
			break
		fire = child.engine.start_disaster(1, origin + Vector2i(2, 6))
	print("Incident ", child.engine.active_disaster_type, " focus ", DisasterFocus.find_point(child.city), " capacity ", child.engine.dispatch_capacity)
	var response := CoopSession.Mayors.step(session)
	print("Fire ", fire.ok, " dispatch ", response)
	check(fire.ok and fire.started and response.get("command", {}).get("group") == 2 and response.result.ok, "disaster response")
	for i in 2400:
		child.advance(0.2)
		CoopSession.Mayors.step(session)
		if child.engine.active_disaster_type == 0:
			break
	print("Disaster after ", child.engine.active_disaster_type, " day ", child.city.age_in_days(), " speed ", child.controller.speed, " error ", child.error)
	check(child.engine.active_disaster_type == 0, "disaster ended")
	child.city.set_no_disasters_enabled(true)
	var builds := int(child.statistics[key].builds)
	session.goal.target = 100
	session.goal.hold_days = CityCalendar.DAYS_PER_YEAR
	for i in 1200:
		session.goal.advance(world, 0.2)
		CoopSession.Mayors.step(session)
		if session.goal.evaluate(world, session.members, session.loans):
			break
	print("After recovery ", child.statistics[key], " before=", builds, " winners=", session.goal.winners)
	check(child.statistics[key].builds > builds, "returned to construction")
	check(session.goal.blocked() and session.goal.winners[0].seat == key.sha256_text(), "ranked win")
	session.request({"kind": "rematch"})
	check(session.waiting_for_start and session.members[key].ai_level == level and session.members[key].plan.is_empty(), "rematch")
	session.stop()
	session.free()


func load_case(mode: String) -> void:
	var session := start(3, 42, 256, 3, mode)
	var times: Array[int] = []
	var commands := 0
	for tick in 90:
		var before := Time.get_ticks_usec()
		var result := CoopSession.Mayors.step(session)
		times.append(Time.get_ticks_usec() - before)
		commands += int(not result.is_empty())
		session.world.advance(0.2)
	times.sort()
	print("256x256 3 AI 90 frames usec mean ", times.reduce(func(a: int, b: int) -> int: return a + b) / 90, " P95 ", times[85], " max ", times[-1], " commands ", commands)
	check(commands > 3 and commands <= 90, "command cap")
	session.stop()
	session.free()


func expansion_case() -> void:
	var session := CoopSession.new()
	root.add_child(session)
	session.host_region_edge = 2
	session.host_region_expansion = true
	var terrain := EmptyCityTemplate.create(64)
	var setup := NewCitySetup.create(terrain, "Home", "Mayor", 1, 1900, SimRandom.new(42))
	check(session.host(Sc2xDocument.from_new_city(setup.document, "Home", "Mayor").document, 0, "", "Host", "region").is_empty(), "host")
	var world: RegionWorld = session.world
	world.region_seed = 20261030
	session.request({"kind": "mayor", "level": 1})
	var key := world.actors[1]
	session.request({"kind": "mayor", "level": 2})
	check(world.actors.size() == 2, "seat limit")
	session.request({"kind": "mayor", "level": 0, "seat": key.sha256_text()})
	check(world.actors.size() == 1 and session.network_open(), "remove")
	session.request({"kind": "mayor", "level": 2})
	key = world.actors[1]
	session.request({"kind": "mayor", "level": 3, "seat": key.sha256_text()})
	check(session.members[key].ai_level == 3, "change level")
	session.request({"kind": "lobby_ready", "ready": true})
	session.request({"kind": "lobby_start"})
	var child: CoopWorld = world.municipalities[key]
	var initial: String = world.campaign.active_cells[key]
	child.city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 3000)
	child.city.set_funds(50000)
	session.members[key].plan.full = 1
	session.request({"kind": "speed", "speed": 5})
	for tick in 300:
		child.city.document.set_misc_u32(Sc2MiscLayout.NORMAL_POPULATION, 3000)
		var action := CoopSession.Mayors.step(session)
		if not action.is_empty():
			print(action.command.kind, " ", action.result.message)
		if world.campaign.active_cells[key] != initial:
			break
		world.advance(0.2)
	check(world.campaign.own_count(key) == 2 and world.campaign.active_cells[key] != initial, "purchase and switch")
	session.stop()
	session.free()


func shared_case() -> void:
	var session := start(2, 42, 64, 1, "shared")
	var world: SharedWorld = session.world
	var key := world.actors[1]
	var child: CoopWorld = world.municipalities[key]
	var funds := child.city.funds()
	var host_cash := world.city.funds()
	var initial := world.owners.count(2)
	for tick in 180:
		session._process(0.08)
		if int(child.statistics.get(key, {}).get("builds", 0)) >= 2 and world.owners.count(2) > initial:
			break
	var extra := world.owners.count(2) - initial
	print("Shared tiles ", initial, " + ", extra, " cost ", world.land_statistics[key].bought)
	check(extra > 0 and world.land_statistics[key].bought == extra * world.land_price, "neutral land cost")
	check(child.city.funds() < funds and world.city.funds() == host_cash, "separate funds")
	check(child.statistics.get(key, {}).get("builds", 0) >= 2, "build on own land")
	var planner := CoopSession.Mayors.Planner.new()
	planner.city = child.city
	planner.owner = 2
	planner.world = world
	planner.level = 2
	# A contested border. The host reaches the tile between survey and purchase.
	var site := Vector2i(16, 16)
	var index := planner.tile(site)
	world.owners[index] = 0
	world.owners[index - 1] = 2
	world.owners[index + 1] = 1
	for protection in [1, -1]:
		world.protection[index] = protection
		check(not planner.acquire(site, Vector2i.ONE, 0, true), "reservation or corridor")
	world.protection[index] = 0
	check(planner.acquire(site, Vector2i.ONE, 0, true), "border purchase")
	var stale := planner.purchase.duplicate(true)
	stale.revision = world.revision
	session.request(planner.purchase.duplicate(true))
	check(world.owners[index] == 1, "host purchased first")
	funds = child.city.funds()
	check(not planner.acquire(site, Vector2i.ONE, 0, true), "recheck at execution")
	stale.id = int(session.members[key].sequence) + 1
	session.execute(key, stale)
	var build := {"kind": "build", "group": CityToolIds.Group.ROADS, "tool": 0, "start": [16, 16],
		"finish": [16, 16], "revision": world.revision, "id": int(session.members[key].sequence) + 1}
	check(not session.execute(key, build).ok, "no foreign build")
	check(world.owners[index] == 1 and child.city.funds() == funds, "no transfer or second charge")
	world.owners[index] = 0
	for neighbour in MultiplayerLandRules.neighbours(index, 64):
		world.owners[neighbour] = 0
	check(not planner.acquire(site, Vector2i.ONE, 0), "disconnected")
	session.stop()
	session.free()


func endgame_case(mode: String) -> void:
	var session := start(3, 42, 64, 1, mode, 100, 1)
	var world: SharedWorld = session.world
	var key := world.actors[1]
	var own: CoopWorld = world.municipalities[key]
	var qualifying := -1
	for tick in 2200:
		session._process(0.2)
		if qualifying < 0 and own.city.population() >= 100:
			qualifying = own.city.age_in_days()
		if session.goal.blocked():
			break
	check(session.goal.blocked() and session.goal.winners[0].seat == key.sha256_text(), "computer won")
	var winners := session.goal.winners.duplicate(true)
	var day := own.city.age_in_days()
	var sequence: int = session.members[key].sequence
	var funds := own.city.funds()
	check(qualifying >= 0 and day - qualifying >= CityCalendar.DAYS_PER_YEAR - 2, "lead time")
	session.request({"kind": "speed", "speed": 5})
	for tick in 60:
		session._process(0.2)
	check(day == own.city.age_in_days() and sequence == session.members[key].sequence and funds == own.city.funds(), "frozen results")
	session.request({"kind": "continue_unscored"})
	for tick in 650:
		session._process(0.2)
		if own.city.age_in_days() >= day + 450:
			break
	check(session.goal.unscored and session.goal.winners == winners and own.city.age_in_days() >= day + 450, "unscored play")
	check(int(session.members[key].plan.next) > day and session.members[key].plan.behind == 0, "continues managing without a race")
	check(int(session.members[key].sequence) > sequence, "issues commands after continuing")
	var report: Dictionary = session.members[key].plan
	check(report.get("poll", 0) > 0 and report.get("approval", -1) == own.engine.mayor_approval, "newspaper poll after victory")
	var planner := CoopSession.Mayors.Planner.new()
	planner.city = own.city
	var sites := planner.Sites.new(planner)
	var census := sites.workers(1) + sites.workers(3) + sites.workers(5)
	check(census * 10 == own.city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION), "completed zone census")
	check_districts(session, key, own)
	print(mode, " qualified ", qualifying, " won ", day, " continued ", own.city.age_in_days(),
		" commands ", int(session.members[key].sequence) - sequence, " pop ", own.city.population())
	session.stop()
	session.free()


func check_districts(session: CoopSession, key: String, own: CoopWorld) -> void:
	var plan: Dictionary = session.members[key].plan
	var decoded: Dictionary = JSON.parse_string(JSON.stringify(session.members))
	var saved := {"members": decoded, "host": session.token, "seats": {}}
	check(CoopSession.Mayors.valid(saved, session.world) and decoded[key].plan.blocks == plan.blocks, "district checkpoint")
	var sizes := {}
	for row: Array in plan.blocks:
		if row[6]:
			sizes[Vector2i(row[1], row[2])] = true
			var feed := int(row[3])
			check(own.city.is_piped(feed / 64, feed % 64), "connected block")
	check(sizes.size() >= 2, "varied districts")
	decoded[key].plan.blocks[0][3] = 0
	check(not CoopSession.Mayors.valid(saved, session.world), "invalid connection rejected")
	var dry := CityState.copy_for_edit(own.city)
	dry.document.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
	dry.document.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
	for cycle in 13:
		WaterPhase.run(dry)
	var planner := CoopSession.Mayors.Planner.new()
	planner.city = dry
	planner.plan = plan
	planner.survey()
	check(planner.developed > 30 and planner.watered * 10 >= planner.developed * 9, "dry-year water supply")
