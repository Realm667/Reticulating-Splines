extends SceneTree
## Generated terrain only. Optional long runs exercise five annual settlements.

var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL ", message)


func start(level: int, seed_value: int, size := 64, count := 1, mode := "region") -> CoopSession:
	var session := CoopSession.new()
	root.add_child(session)
	session.set_process(false)
	var terrain := EmptyCityTemplate.create(size)
	var layout: String = {42: "classic", 719: "bay", 123: "island"}[seed_value]
	var generated := NewCityTerrain.generate(terrain, false, false, 5, 12, 3,
		SimRandom.new(seed_value), GameLcgRandom.new(seed_value), layout)
	check(generated.ok, "generate")
	var setup := NewCitySetup.create(terrain, "Home", "Mayor", 1, 1900, SimRandom.new(seed_value))
	var document: Sc2File = Sc2xDocument.from_new_city(setup.document, "Home", "Mayor").document
	CityState.from_document(document).set_no_disasters_enabled(true)
	session.host_land_price = 5
	session.host_goal_kind = "population"
	session.host_goal_target = 100000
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
	session.stop()
	session.free()
	quit(int(failures > 0))
