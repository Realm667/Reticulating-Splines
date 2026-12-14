class_name ApplicationFrame
extends RefCounted

const Simulation = preload("res://src/simulation/core/simulation_engine.gd")
const GameSpeed = preload("res://src/simulation/core/game_speed_controller.gd")

var app: CityApplication
var palette_clock: PaletteAnimationClock
var city_ambience: CityAmbience


func _init(application: CityApplication) -> void:
	app = application
	palette_clock = application.palette_clock
	city_ambience = CityAmbience.new(application)


func process(delta: float) -> void:
	_process_frame(delta)
	if app.city_workspace != null and app.city_workspace.city_transition.visible:
		app.city_workspace.city_transition.advance(app, delta)
	if app.moving_sprites.interpolation_refresh_pending:
		app.moving_sprites.refresh_moving_things()
	app.visual_preparation.finish_frame()


func _process_frame(delta: float) -> void:
	app.reports.achievements.process()
	if app.map_view != null:
		app.map_view.presentation.set_upgrade_city(app.document_state.city)
	if app.knowledge != null:
		app.knowledge.invalidate_edits()
	app.visual_preparation.work_budget.begin_frame(delta)
	var preparing := app.visual_preparation.process()
	if not preparing:
		app.visual_environment.process(delta)
		app.city_life.process(delta)
		app.disaster_effects.process(delta)
		app.moving_sprites.process(delta, true)
	app.new_city.poll_new_city_preview()
	app.current_tool.update_network_preview()
	app.camera_input.update_keyboard_camera(delta)
	city_ambience.process(delta, preparing)

	if app.audio_controller != null:
		var city := app.document_state.city
		app.audio_controller.set_menu_music(
			app.asset_state.assets_ready and app.main_menu != null and app.main_menu.visible and app.preferences.music_volume > 0.0
			and (city == null or city.music_enabled())
		)
		app.audio_controller.advance(delta * 1000.0, city != null and city.music_enabled())

	_update_fps(delta)
	app.debug_tools.process(delta)

	if app.city_status_bar != null:
		app.city_status_bar.update_music_notice(delta)

	if not preparing:
		app.static_render.poll_static_render()
		app.static_render.start_pending_static_render()
	app.city_png_export.poll_export()

	if app.coop.active():
		if app.coop.session.hosting and app.coop.session.world != null:
			app.coop.session.world.tree_growth_enabled = app.preferences.visual_enhancements.get("tree_growth_enabled", false)
		if app.simulation_state.speed_controller != null:
			_advance_palette_animation(delta, false)
		return

	if app.simulation_state.speed_controller == null or app.document_state.city == null:
		return

	app.simulation_state.simulation_engine.midi_playback_active = app.effects_audio.music_playback_is_active()
	var interaction_suspended := preparing or _simulation_suspended()
	var result: SimulationTickResult
	var previous_age := app.document_state.city.age_in_days()
	app.reports.prepare_annual_review()

	if app.simulation_state.frame_simulation != null:
		app.simulation_state.frame_simulation.budget_usec = FrameSimulationRunner.budget_for_frame(delta)
		app.simulation_state.frame_simulation.day_period_usec = app.timing_state.simulation_timings.typical_day_usec
		result = app.simulation_state.frame_simulation.advance_time(delta * 1000.0, Time.get_ticks_msec(), interaction_suspended)
	else:
		result = app.simulation_state.speed_controller.advance_time(delta * 1000.0, Time.get_ticks_msec(), interaction_suspended)

	if not result.ok:
		app.simulation_state.speed_controller.set_speed(GameSpeed.Speed.PAUSED)
		sync_speed_ui()
		app.interface.show_error(tr("Simulation stopped: %s") % result.error)

		return

	_advance_palette_animation(delta, interaction_suspended)
	if not ForestGrowth.advance(app.document_state.city, previous_age,
			app.preferences.visual_enhancements.get("tree_growth_enabled", false)).is_empty():
		app.simulation_state.simulation_map_dirty = true

	consume_simulation_result(result)


# registered windows declare whether they block. other conditions stay listed here
func _simulation_suspended(include_camera_pan := true) -> bool:
	if app.coop.active():
		return false
	return (
		(app.photo_mode != null and app.photo_mode.active)
		or (app.map_view != null and (app.map_view.is_left_drag_active() or (include_camera_pan and app.map_view.is_panning())))
		or (app.city_dialogs != null and app.city_dialogs.blocks_simulation())
		or (app.main_overlays != null and app.main_overlays.blocks_simulation())
		# workflows create these file prompts outside the registries
		or (app.sc2x_conversion_dialog != null and app.sc2x_conversion_dialog.visible)
		or (app.scurk_city_export_dialog != null and app.scurk_city_export_dialog.visible)
		or (app.scurk_print_pdf_dialog != null and app.scurk_print_pdf_dialog.visible)
		or app.city_dialogs.budget_dialog.bond_confirmation_visible()
		or app.simulation_state.game_over_active
		or app.tool_state.landscape_editor
		or app.newspaper_state.founding_pending
		or app.newspaper_state.scheduled_pending
	)


func _advance_palette_animation(delta: float, suspended: bool) -> void:
	# Keep palette animation running while the simulation worker is busy.
	if not suspended and app.simulation_state.speed_controller.speed != GameSpeed.Speed.PAUSED and not app.debug_tools.state.palette_frozen:
		delta = VisualEnhancementOptions.animation_delta(delta, app.preferences.visual_enhancements, app.simulation_state.speed_controller.speed)
		if app.map_view != null:
			app.map_view.advance_artwork_animation(delta)
		palette_clock.elapsed_msec += maxf(delta, 0.0) * 1000.0
	var ticks := int(palette_clock.elapsed_msec / GameSpeedController.BASE_TICK_MSEC)

	if ticks > 0:
		palette_clock.elapsed_msec -= ticks * GameSpeedController.BASE_TICK_MSEC
		palette_clock.cycle_ticks += ticks
		app.static_render.update_palette_cycle_texture()

	else:
		app.static_render.update_palette_blending()


func consume_simulation_result(result: SimulationTickResult) -> void:
	app.reports.observe_annual_review(result)
	if app.knowledge != null:
		app.knowledge.observe(result)
	app.disaster_effects.observe_simulation_result(result)
	if result.base_ticks > 0 or result.paused_on_target_day or result.disaster_slowed:
		sync_speed_ui()

	if result.disaster_slowed:
		app.simulation_state.resume_speed = GameSpeed.Speed.CHEETAH

	if result.paused_on_target_day:
		app.status_label.theme_type_variation = ""
		app.status_label.text = "The simulation paused on the target date."

	# the controller changed the speed itself
	if result.paused_on_target_day or result.disaster_slowed:
		app.scripting.emit("sim.speed", {"speed": app.simulation_state.speed_controller.speed_name()})

	app.timing_state.simulation_timings.consume(result)
	var refresh_started := Time.get_ticks_usec()
	var ran_days: bool = not result.day_results.is_empty()
	var changed_disaster_map := false

	for disaster in result.disaster_results:
		if disaster.map_changed:
			changed_disaster_map = true
			break

	for batch in result.launch_results:
		if batch.map_changed:
			changed_disaster_map = true
			break

	var moved_things := app.reports.moving_things_are_active(result.moving_results)

	if ran_days or moved_things or changed_disaster_map:
		app.tool_state.last_edit_command = null
		app.scurk_state.edit_history.clear()
		# sc2x data-map updates do not change the surface or underground artwork
		var data_maps_only: bool = (app.document_state.city.document.full_resolution_maps() and result.day_results.size() == 1
			and result.day_results[0].scanned_data_maps_only()
			and result.effect_events.is_empty() and result.view_center_requests.is_empty()
			and CityViewMode.is_map(app.view_state.overlay_mode))

		if moved_things or changed_disaster_map or not data_maps_only:
			app.simulation_state.simulation_map_dirty = true

	if ran_days:
		app.city_workspace.refresh_comparison(true)
		app.interface.refresh_details()
		app.debug_tools.on_days_completed()
	elif not result.disaster_results.is_empty():
		# the start of a disaster enables the Emergency tool, and its end disables it
		if app.current_tool.refresh_tool_availability():
			app.current_tool.update_edit_state()

	var force_refresh: bool = (
		not result.effect_events.is_empty()
		or not result.view_center_requests.is_empty()
	)
	var map_refresh_requested: bool = app.simulation_state.simulation_map_dirty and (
		result.base_ticks > 0 or force_refresh
	)

	if map_refresh_requested:
		app.disaster_effects.collapse.prepare(app.disaster_effects, result.effect_events)
		app.map_render.refresh_map(false)
		app.simulation_state.simulation_map_dirty = false
	elif result.base_ticks > 0:
		app.moving_sprites.refresh_moving_things()

	if ran_days or map_refresh_requested:
		app.timing_state.simulation_timings.record_step("Main thread / simulation display refresh", Time.get_ticks_usec() - refresh_started)

	for point in result.view_center_requests:
		app.map_view.center_on_tile(point)

	# Resolve visible effects after applying the disaster's camera requests.
	for day in result.day_results:
		var started: DisasterStartResult = day.phase_results.get("disaster_start")
		if started != null:
			app.disaster_effects.disaster_started(started)

	if not result.effect_events.is_empty() or not result.sound_events.is_empty():
		app.effects_audio.show_effect_events(result.effect_events, app.moving_sprites.audible_sound_events(result.sound_events), true)

	for track_id in result.music_track_requests:
		if app.document_state.city.music_enabled():
			app.effects_audio.play_music_track(int(track_id))

	if not result.news_items.is_empty():
		app.interface.refresh_status_summary()

	if not result.notice_ids.is_empty():
		app.reports.show_notices(result.notice_ids)

	if result.newspaper_requested:
		app.reports.open_scheduled_newspaper(result.newspaper_paper)

	if not result.game_over_events.is_empty():
		app.reports.show_game_over_events(result.game_over_events)

	for request in result.interaction_requests:
		if request.type == "annual_budget":
			app.budget.open_budget_dialog(request.funding_values, true)
		elif request.type == "military_notice":
			app.reports.military_notice_pending = true
		elif request.type == "military_proposal":
			app.budget.open_military_proposal()

	app.scripting.on_simulation_result(result)


func _update_fps(delta: float) -> void:
	app.timing_state.fps_update_seconds += delta

	if app.city_menu_bar == null or app.timing_state.fps_update_seconds < 0.25:
		return

	app.timing_state.fps_update_seconds = fmod(app.timing_state.fps_update_seconds, 0.25)
	app.city_menu_bar.set_fps(int(Engine.get_frames_per_second()))


func max_selectable_speed() -> int:
	return GameSpeed.Speed.AFRICAN_SWALLOW if app.coop.active() else GameSpeed.Speed.PEREGRINE_FALCON


func select_speed(speed_value: int) -> void:
	if app.coop.active():
		if speed_value <= max_selectable_speed():
			app.coop.request_speed(speed_value)
		return
	if app.simulation_state.speed_controller == null:
		return

	# a debug phase step can leave a day open. finish it before the game runs
	if speed_value != GameSpeed.Speed.PAUSED:
		app.debug_tools.steps.finish_open_day()

	if not app.simulation_state.speed_controller.set_speed(speed_value):
		app.interface.show_error("Cannot change the simulation speed.")

		return

	if speed_value != GameSpeed.Speed.PAUSED:
		app.simulation_state.resume_speed = speed_value as GameSpeed.Speed

	sync_speed_ui()
	app.status_label.theme_type_variation = ""
	app.status_label.text = tr("%s speed selected.") % tr(app.simulation_state.speed_controller.speed_name())
	app.scripting.emit("sim.speed", {"speed": app.simulation_state.speed_controller.speed_name()})


func sync_speed_ui() -> void:
	var selected_speed := (
		app.simulation_state.speed_controller.speed if app.simulation_state.speed_controller != null else GameSpeed.Speed.PAUSED
	)

	if app.speed_menu != null:
		app.speed_menu.disabled = app.coop.active() and not app.coop.session.hosting
		var popup := app.speed_menu.get_popup()

		for speed_id in range(GameSpeed.SPEED_NAMES.size()):
			var item_index := popup.get_item_index(speed_id)
			popup.set_item_disabled(item_index, speed_id + 1 > max_selectable_speed())
			popup.set_item_checked(
				item_index, app.simulation_state.speed_controller != null and speed_id + 1 == selected_speed
			)

	if app.city_status_bar != null:
		var speed_name := app.simulation_state.speed_controller.speed_name() if app.simulation_state.speed_controller != null else "--"
		app.city_status_bar.set_speed(speed_name)
		app.city_status_bar.set_city_status(
			app.simulation_state.simulation_engine if app.document_state.city != null and not app.tool_state.landscape_editor else null,
			selected_speed == GameSpeed.Speed.PAUSED
		)
