class_name SimulationSnapshot
extends RefCounted

const ENGINE_FIELDS := [
	"city_status_resource_id", "ship_home", "developed_tiles", "power_usage_percent", "water_usage_percent",
	"commerce_connections", "industry_connections", "traffic_news_deadline_msec",
	"pending_interaction", "pending_day_schedule", "terminal_state", "bus_passengers",
	"rail_passengers", "subway_passengers", "mayor_approval", "pending_disaster_type",
	"pending_disaster_point", "active_disaster_type", "unsupported_disaster_type",
	"disaster_map_counter", "disaster_hurricane_counter", "dispatch_capacity", "dispatch_epoch",
	"midi_playback_active",
	"vehicle_crashes_enabled",
	"pending_military_site", "pending_military_base_type", "forced_military_base_type",
	"stage_arcology_launch", "arcology_launch_active", "arcology_launch_sites", "arcology_launch_wait",
]
const CONTROLLER_FIELDS := [
	"speed", "accumulator_msec", "skip_next_disaster_tick", "launch_elapsed_msec", "subtick_counter",
	"simulation_ready", "interaction_blocked", "terminal_blocked", "pause_at_day",
]


static func capture(source: GameSpeedController, budget: SimulationSliceBudget) -> GameSpeedController:
	var original := source.engine.city
	var city := CityState.new()
	city.document = original.document.duplicate_document(true)
	city.map_size = original.map_size
	city.load_error = original.load_error

	original.copy_mirrors_to(city)

	city.simulation_slice = budget
	# the worker copy keeps the native chunks of the city
	city.native_cache = original.native_cache
	city.disaster_damage_class = original.disaster_damage_class
	var engine := SimulationEngine.new(null)
	engine.city = city
	copy_engine(source.engine, engine)

	var controller := GameSpeedController.new(engine)
	_copy_fields(source, controller, CONTROLLER_FIELDS)

	return controller


static func publish(completed: GameSpeedController, target: GameSpeedController) -> void:
	var city := target.engine.city
	var document := city.document
	var updated := completed.engine.city

	for index in document.chunks.size():
		var from := updated.document.chunks[index]
		var into := document.chunks[index]

		if from.mutation_revision != into.mutation_revision:
			into.decoded_payload = from.decoded_payload
			into.is_dirty = from.is_dirty
			into.mutation_revision = from.mutation_revision

	# A worker may create a previously absent optional chunk during this tick.
	if updated.document.chunks.size() > document.chunks.size():
		document.chunks.append_array(updated.document.chunks.slice(document.chunks.size()))
		document.invalidate_chunk_cache()

	updated.copy_mirrors_to(city, true)
	city.disaster_damage_class = updated.disaster_damage_class

	# moving objects keep the identities that the worker reconciled
	if document.is_sc2x():
		document.sc2x_object_ids = updated.document.sc2x_object_ids
		document.sc2x_object_kinds = updated.document.sc2x_object_kinds
		document.sc2x_object_names = updated.document.sc2x_object_names

	copy_engine(completed.engine, target.engine)
	_copy_fields(completed, target, CONTROLLER_FIELDS)


static func stamp(source: GameSpeedController) -> Array:
	var result: Array = []
	write_stamp(source, result, true)
	return result


static func write_stamp(source: GameSpeedController, result: Array, capture: bool) -> void:
	var engine := source.engine
	var doc := engine.city.document
	var index := 5
	result.resize(index + 2 * doc.chunks.size() + ENGINE_FIELDS.size() + CONTROLLER_FIELDS.size())
	result[0] = doc.get_instance_id()
	result[1] = engine.clock.city_days
	result[2] = engine.random.state
	result[3] = engine.lfsr_random.state
	result[4] = engine.game_random.state
	for chunk in doc.chunks:
		result[index] = chunk.get_instance_id()
		result[index + 1] = chunk.mutation_revision
		index += 2

	_stamp_fields(engine, ENGINE_FIELDS, result, index, capture)
	_stamp_fields(source, CONTROLLER_FIELDS, result, index + ENGINE_FIELDS.size(), capture)


static func _stamp_fields(owner: Object, fields: Array, result: Array, index: int, capture: bool) -> void:
	for field: String in fields:
		var value: Variant = owner.get(field)
		if value is SimulationSchedule:
			value = value.stamp()
		elif capture and (value is Dictionary or value is Array):
			value = value.duplicate(true)
		result[index] = value
		index += 1


static func copy_engine(source: SimulationEngine, target: SimulationEngine) -> void:
	_copy_fields(source, target, ENGINE_FIELDS)
	target.scenario = ScenarioState.from_document(target.city.document) if source.scenario != null else null
	target.clock.city_days = source.clock.city_days
	target.random.state = source.random.state
	target.lfsr_random.state = source.lfsr_random.state
	target.game_random.state = source.game_random.state


static func _copy_fields(source: Object, target: Object, fields: Array) -> void:
	for field in fields:
		var value: Variant = source.get(field)
		if value is SimulationSchedule:
			target.set(field, value.copy())
		else:
			target.set(field, value.duplicate(true) if value is Dictionary or value is Array else value)
