extends SceneTree

const Fixture = preload("res://tests/support/app_fixture.gd")
const EXAMPLES := ["city-stats", "disaster-response", "monthly-report", "protected-zones", "road-grid", "tax-advisor", "yearly-grant"]
var app: CityApplication
var mods: ApplicationMods
var errors := 0
var checks := 0
var _reported_bytes := 0
var output: FileAccess
var folder := OS.get_environment("RS_SCRATCH")
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		errors += 1
		printerr("FAIL ", message)


func _run() -> void:
	if folder.is_empty():
		quit(2)
		return
	output = FileAccess.open(folder.path_join("results.jsonl"), FileAccess.WRITE)
	app = (load("res://main.tscn") as PackedScene).instantiate() as CityApplication
	Fixture.configure(app, true)
	root.add_child(app)
	await process_frame
	app.city_files._load_city_unchecked(GeneratedCityFixture.path(128))
	app.frame.select_speed(GameSpeedController.Speed.PAUSED)
	mods = app.scripting.mods
	rng.seed = 1765
	var seconds := int(OS.get_environment("RS_SECONDS"))
	var started := Time.get_ticks_msec()
	var runs := 0
	var next_status := started
	while runs < 2 or Time.get_ticks_msec() - started < seconds * 1000:
		var masks := range(128)
		if runs > 0:
			for i in range(127, 0, -1):
				var other := rng.randi_range(0, i)
				var swap: int = masks[i]
				masks[i] = masks[other]
				masks[other] = swap
		mods.load_all(folder.path_join("examples"), folder.path_join("matrix.cfg"))
		for mask: int in masks:
			_examples(mask, runs)
			if mask % 8 == 0:
				await process_frame
			if Time.get_ticks_msec() >= next_status:
				_record({"elapsed_ms": Time.get_ticks_msec()-started, "runs": runs, "checks": checks, "errors": errors,
					"memory": OS.get_static_memory_usage(), "objects": Performance.get_monitor(Performance.OBJECT_COUNT),
					"resources": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)})
				output.flush()
				next_status = Time.get_ticks_msec() + 30000
		await _synthetic(runs)
		runs += 1
		await process_frame
		if errors > 0:
			break
	mods.close_all()
	app.queue_free()
	await process_frame
	_record({"completed": runs, "elapsed_ms": Time.get_ticks_msec()-started, "checks": checks, "errors": errors})
	output.close()
	print("MOD_MATRIX ", runs, " ", checks, " ", errors)
	quit(1 if errors else 0)


func _record(row: Dictionary) -> void:
	output.store_line(JSON.stringify(row))


func _examples(mask: int, cycle: int) -> void:
	var disabled := PackedStringArray()
	var expected := PackedStringArray()
	for i in EXAMPLES.size():
		if (mask & (1 << i)) == 0:
			disabled.append(EXAMPLES[i])
		elif i != 2 or mask & 1:
			expected.append(EXAMPLES[i])
	mods.disabled = disabled
	if cycle % 2 == 0:
		mods.reload()
	else:
		mods.sync()
	var ids := PackedStringArray()
	for context in mods.contexts():
		ids.append(context.id)
	_check(ids == expected, "load set %d %s" % [mask, ids])
	if mask & 4 and (mask & 1) == 0:
		_check(mods.state(mods.manifest("monthly-report")) == ApplicationMods.State.WAITING, "dependency %d" % mask)
	var city := app.document_state.city
	var funds := city.funds()
	app.scripting.emit("sim.year", {"year": 2056})
	_check(city.funds() == funds + (1000 if mask & 64 else 0), "event subscription %d" % mask)
	app.scripting.emit("sim.month", {"year": 2056, "month": mask % 12 + 1})
	var reports := folder.path_join("examples/monthly-report/reports")
	var bytes := 0
	if DirAccess.dir_exists_absolute(reports):
		for name in DirAccess.get_files_at(reports):
			var report := FileAccess.open(reports.path_join(name), FileAccess.READ)
			bytes += report.get_length()
	_check((bytes > _reported_bytes) == ids.has("monthly-report"), "report output %d" % mask)
	_reported_bytes = bytes
	if cycle < 2:
		_record({"cycle": cycle, "mask": mask, "running": ids, "waiting": bool(mask & 4 and (mask & 1) == 0), "errors": errors})


func _synthetic(cycle: int) -> void:
	for case in DirAccess.get_directories_at(folder.path_join("generated")):
		var path := folder.path_join("generated").path_join(case)
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("expected.json")))
		mods.load_all(path, folder.path_join("matrix.cfg"))
		for item in mods.manifests:
			var actual: String = ApplicationMods.State.keys()[mods.state(item)]
			_check(data.get(item.folder.get_file()) == actual, "generated %s %s %s" % [case, item.folder, actual])
		_check(mods.manifests.size() == data.size(), "catalog size " + case)
		app.scripting.emit("sim.month", {"year": 2056, "month": 3})
		for context in mods.contexts():
			var observed := context.runtime.eval_console("globalThis.observed")
			_check(bool(observed.ok) and str(observed.text) == "1", "isolated event " + case)
		if cycle == 0:
			_record({"generated": case, "expected": data, "errors": errors})
		await process_frame
