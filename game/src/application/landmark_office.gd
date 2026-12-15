class_name LandmarkOffice
extends RefCounted
## Separate from the rewards palette. The authoritative draw lives in the city, never in the window.

var app: CityApplication
var window: LandmarkWindow
var notice: Button
var source: CityState
var last_round := 0
var last_day := -1
var last_revision := -1
var last_project := -1
var last_pause := 0
var pending := false
var notice_until := 0


func _init(application: CityApplication) -> void:
	app = application


func attach(city: CityState) -> void:
	source = city
	if app.map_view != null:
		app.map_view.landmark_source = city
	last_day = -1
	last_revision = -1
	pending = false
	var data := ExpandedRules.data(city)
	last_round = LandmarkRules.value(data, LandmarkRules.ROUND)
	last_project = LandmarkRules.project(data)
	last_pause = LandmarkRules.value(data, LandmarkRules.PAUSED)
	if is_instance_valid(window):
		window.hide()
	if is_instance_valid(notice):
		notice.hide()
	var toolbar := app.city_toolbar
	if toolbar != null and toolbar.landmarks_button != null:
		toolbar.set_landmarks(city != null and ExpandedRules.enabled(city.document))
		if not toolbar.landmarks_button.pressed.is_connected(open):
			toolbar.landmarks_button.pressed.connect(open)


func open() -> void:
	var city := app.document_state.city
	if city == null or not ExpandedRules.enabled(city.document) or app.tool_state.landscape_editor:
		return
	if app.main_menu != null and app.main_menu.visible:
		return
	if not is_instance_valid(window):
		window = LandmarkWindow.new()
		app.add_child(window)
		window.transient = true
		window.exclusive = true
		app.city_dialogs.blocking_windows.append(window)
	if is_instance_valid(notice):
		notice.hide()
	pending = false
	window.present(app)


# A sweep across a financed site must never charge a penalty without a quote.
func confirm_demolition(path: Array[Vector2i]) -> bool:
	var city := app.document_state.city
	if city == null or app.tool_state.landscape_editor or app.view_state.overlay_mode == CityViewMode.Mode.UNDERGROUND:
		return false
	var data := ExpandedRules.data(city)
	var i := LandmarkRules.project(data)
	if i < 0:
		return false
	var site := LandmarkRules.site(data, i)
	for tile in path:
		if site.has_point(tile):
			open()
			if is_instance_valid(window) and window.visible:
				window._confirm_cancel(i)
			return true
	return false


func observe() -> void:
	var city := app.document_state.city
	if source != city:
		attach(city)
	if city == null or not ExpandedRules.enabled(city.document) or app.tool_state.landscape_editor:
		return
	if app.main_menu != null and app.main_menu.visible:
		return
	if is_instance_valid(notice) and notice.visible and Time.get_ticks_msec() > notice_until:
		notice.hide()
	var day := city.age_in_days()
	var revision := city.chunk_revision("XEXP")
	if day != last_day or revision != last_revision:
		last_day = day
		last_revision = revision
		var data := ExpandedRules.data(city)
		var current := LandmarkRules.project(data)
		var round_day := LandmarkRules.value(data, LandmarkRules.ROUND)
		if last_project >= 0 and LandmarkRules.built(data, last_project):
			celebrate(city, data, last_project)
		if LandmarkRules.value(data, LandmarkRules.PAUSED) > last_pause and current >= 0:
			_notify(LandmarkRules.title(city, current) + " · " + tr("Construction paused"))
		if round_day != last_round and LandmarkRules.value(data, LandmarkRules.OFFERS) != 0:
			if app.reports.annual_review.city == city and not app.coop.active():
				app.reports.annual_review.record_competition(round_day - 1)
			pending = not (is_instance_valid(window) and window.visible)
			if current >= 0:
				_notify(tr("International architecture competition"))
		if current >= 0:
			pending = false
		elif last_project >= 0 and LandmarkRules.value(data, LandmarkRules.OFFERS) != 0:
			pending = true
		last_round = round_day
		last_project = current
		last_pause = LandmarkRules.value(data, LandmarkRules.PAUSED)
		if is_instance_valid(window) and window.visible:
			window.refresh()
	if pending and not app.simulation_state.game_over_active and not app.city_dialogs.blocks_simulation() and not app.main_overlays.blocks_simulation() and not app.reports.notice_visible():
		if is_instance_valid(notice) and notice.visible:
			return
		if app.coop.active():
			_notify(tr("International architecture competition"))
			pending = false
		elif not app.map_view.is_left_drag_active():
			open()


func celebrate(city: CityState, data: PackedByteArray, i: int) -> void:
	var site := LandmarkRules.site(data, i)
	var day := LandmarkRules.value(data, LandmarkRules.record(i) + 12) - 1
	if app.reports.annual_review.city == city and not app.coop.active():
		app.reports.annual_review.record_landmark(i, site.position, day)
	app.status_label.text = tr("%s has opened!") % LandmarkRules.title(city, i)
	_notify(tr("%s has opened!") % LandmarkRules.title(city, i) + "\n" + LandmarkRules.effect(i))
	app.effects_audio.play_sound_ids([513])
	if not app.coop.active():
		app.static_render.invalidate_rendered_city()
		app.map_render.refresh_map()


func _notify(message: String) -> void:
	if not is_instance_valid(notice):
		notice = Button.new()
		notice.z_index = 9
		notice.focus_mode = Control.FOCUS_NONE
		notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		notice.pressed.connect(open)
		app.add_child(notice)
		notice.set_anchors_preset(Control.PRESET_CENTER_TOP)
	var w := minf(470, app.get_viewport_rect().size.x - 26)
	notice.offset_left = -w / 2
	notice.offset_right = w / 2
	notice.offset_top = 44
	notice.offset_bottom = 116
	notice.text = message
	notice.tooltip_text = tr("Landmarks")
	notice.show()
	notice_until = Time.get_ticks_msec() + 10000
