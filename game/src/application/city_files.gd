class_name ApplicationCityFiles
extends RefCounted

var pending_multiplayer_copy: Sc2File
var pending_multiplayer_source := ""

const Sc2Document = preload("res://src/formats/sc2_file.gd")
const CityFiles = preload("res://src/formats/city_file_store.gd")
const ScenarioModel = preload("res://src/model/scenario_state.gd")
# a larger SC2X city compresses and writes its save on a worker thread
const BACKGROUND_SAVE_EDGE := 256
# a city load that takes longer than this shows the busy box
const BUSY_DELAY_SEC := 0.15

var app: CityApplication
var document_state: ActiveDocumentState
var pending_city_exit_action := ""
var pending_city_exit_path := ""
var pending_city_exit_waiting_for_save := false
var pending_sc2x_document: Sc2File
var save_in_progress := false
var save_task_id := -1
var load_in_progress := false
var load_task_id := -1
var load_serial := 0
var loading_preview: Image
var last_load_result: Dictionary = {}
var pending_cloud_choice := -1


func _init(application: CityApplication) -> void:
	app = application
	document_state = application.document_state


func open_city_dialog() -> void:
	if app.coop.active():
		app.coop.open()
		return
	if not app.asset_state.assets_ready:
		return

	var city_directory := AppPaths.path("cities")
	(app.city_dialogs.city_open_dialog as CityOpenDialog).set_scenario_mode(false)

	if DirAccess.dir_exists_absolute(city_directory):
		app.city_dialogs.city_open_dialog.current_dir = city_directory
	elif DirAccess.dir_exists_absolute(app.asset_state.reference_root.path_join("CITIES")):
		app.city_dialogs.city_open_dialog.current_dir = app.asset_state.reference_root.path_join("CITIES")

	app.city_dialogs.city_open_dialog.popup_centered_ratio(0.8)
	if app.gamepad.active:
		app.city_dialogs.city_open_dialog.focus_gamepad_list.call_deferred()


func open_scenario_dialog() -> void:
	if app.coop.active():
		app.coop.open()
		return
	if not app.asset_state.assets_ready:
		return

	var scenario_directory := AppPaths.path("scenarios")
	(app.city_dialogs.city_open_dialog as CityOpenDialog).set_scenario_mode(true)

	if DirAccess.dir_exists_absolute(scenario_directory):
		app.city_dialogs.city_open_dialog.current_dir = scenario_directory
	elif DirAccess.dir_exists_absolute(app.asset_state.reference_root.path_join("SCENARIO")):
		app.city_dialogs.city_open_dialog.current_dir = app.asset_state.reference_root.path_join("SCENARIO")

	app.city_dialogs.city_open_dialog.popup_centered_ratio(0.8)


func local_entry_renamed(previous: String, path: String) -> void:
	document_state.current_save_path = CityFiles.relocated_path(document_state.current_save_path, previous, path)
	var document := document_state.current_document
	if document != null:
		document.source_path = CityFiles.relocated_path(document.source_path, previous, path)
		document.sc2x_converted_from = CityFiles.relocated_path(document.sc2x_converted_from, previous, path)


func local_entry_trashed(path: String) -> void:
	if CityFiles.relocated_path(document_state.current_save_path, path, "") != document_state.current_save_path:
		document_state.current_save_path = ""


func save_city() -> void:
	if app.coop.active():
		app.coop.save()
		return
	if document_state.current_document == null:
		return

	if document_state.current_save_path.is_empty():
		open_save_dialog()
	else:
		_save_with_preview(document_state.current_save_path)


func open_rename_dialog() -> void:
	if document_state.current_document == null or app.document_state.city == null:
		return

	app.city_dialogs.city_rename_dialog.set_max_length(document_state.current_document.city_name_limit())
	app.city_dialogs.city_rename_dialog.show_name(app.document_state.city.city_name())


# an sc2 name holds 30 ASCII characters, and a file without CNAM gets one.
# an sc2x version 4 name holds 64 characters in metadata
func rename_city() -> void:
	var document := document_state.current_document

	if document == null or app.document_state.city == null:
		return

	var city_name := app.city_dialogs.city_rename_dialog.entered_name()

	if city_name.is_empty():
		return

	document.add_city_name_chunk()

	if not document.set_city_name(city_name):
		app.interface.show_error("Cannot store the city name.")

		return

	app.city_menu_bar.set_city_name(app.document_state.city.display_name(),
		DebugFileInfo.city_tooltip(app.document_state.city.display_name(), app.document_state.current_document))
	app.reports.refresh_newspaper_menu()
	app.regions.city_renamed()
	app.status_label.theme_type_variation = ""
	app.status_label.text = tr("City renamed to %s.") % app.document_state.city.city_name()
	app.scripting.emit("city.renamed", {"name": app.document_state.city.city_name()})


func _can_upgrade_city_to_sc2x() -> bool:
	if (app.tool_state.landscape_editor or app.document_state.city == null
			or document_state.current_document == null or app.simulation_state.simulation_engine == null):
		return false

	if document_state.current_document.is_extended() or document_state.current_document.full_resolution_maps():
		return false

	if not Sc2xCheckpoint.save_error(app.simulation_state.speed_controller).is_empty():
		return false

	var path := (document_state.current_save_path if not document_state.current_save_path.is_empty()
		else document_state.current_document.source_path)

	return path.get_extension().to_lower() == "sc2"


func sync_upgrade_city_option() -> void:
	if app.options_menu == null:
		return

	var popup := app.options_menu.get_popup()
	var index := popup.get_item_index(CityMenuBar.MENU_UPGRADE_SC2X)
	var available := _can_upgrade_city_to_sc2x()

	if available and index < 0:
		popup.add_separator("", CityMenuBar.MENU_UPGRADE_SEPARATOR)
		popup.add_item("Upgrade City to SC2X", CityMenuBar.MENU_UPGRADE_SC2X)
	elif not available and index >= 0:
		popup.remove_item(index)
		var separator := popup.get_item_index(CityMenuBar.MENU_UPGRADE_SEPARATOR)
		if separator >= 0:
			popup.remove_item(separator)


func upgrade_city_to_sc2x(confirmed := false) -> void:
	if not _can_upgrade_city_to_sc2x():
		return

	if not document_state.current_document.is_extended() and not confirmed:
		if app.sc2x_conversion_dialog == null:
			app.sc2x_conversion_dialog = ConfirmationDialog.new()
			app.sc2x_conversion_dialog.title = "Upgrade city to SC2X?"
			app.sc2x_conversion_dialog.dialog_text = (
				"This permanently converts this city to SC2X.\nIt cannot return to SC2 or use original compatibility.\nThe " +
				"original SimCity 2000 cannot open SC2X files.\n\nSave a separate SC2X copy. Your existing SC2 file stays " +
				"unchanged.")
			app.sc2x_conversion_dialog.get_ok_button().text = "Upgrade to SC2X"
			app.sc2x_conversion_dialog.exclusive = true
			app.sc2x_conversion_dialog.theme = AppUiTheme.current()
			app.add_child(app.sc2x_conversion_dialog)
			app.sc2x_conversion_dialog.confirmed.connect(_confirm_sc2x_conversion)
			app.sc2x_conversion_dialog.canceled.connect(func() -> void:
				pending_sc2x_document = null)

		pending_sc2x_document = document_state.current_document
		app.sc2x_conversion_dialog.popup_centered()

		return

	var source := document_state.current_document
	var converted := Sc2xDocument.from_legacy(source, source.source_path.get_file().get_basename())

	if not converted.ok:
		app.interface.show_error(tr("Cannot convert the city to SC2X: %s") % converted.error)

		return

	var document := converted.document
	document.sc2x_converted_from = source.source_path
	# the conversion carries the running engine state into the new city
	Sc2xCheckpoint.capture(app.simulation_state.speed_controller, document.sc2x_metadata)
	var status := "City upgraded to SC2X. Save a separate copy; the original game cannot open it."

	if not converted.issues.is_empty():
		status += tr(" %d links or records that SC2X cannot describe were kept unchanged.") % converted.issues.size()

	if not app.city_session.activate_document(document, _loaded_scenario(document), status, true):
		return

	document_state.current_save_path = ""
	document_state.current_city_saved_once = false
	sync_upgrade_city_option()
	open_save_dialog()


func _confirm_sc2x_conversion() -> void:
	var expected := pending_sc2x_document
	pending_sc2x_document = null

	if expected != null and document_state.current_document == expected:
		upgrade_city_to_sc2x(true)


func open_save_dialog() -> void:
	if document_state.current_document == null:
		return

	var save_directory := AppPaths.path("cities")
	DirAccess.make_dir_recursive_absolute(save_directory)
	app.city_dialogs.city_save_dialog.current_dir = save_directory
	var save_name := document_state.current_document.source_path.get_file().get_basename()

	if save_name.is_empty() and app.document_state.city != null:
		save_name = app.document_state.city.city_name().validate_filename()

	if save_name.is_empty():
		save_name = "New City"

	var document := document_state.current_document
	var sc2kfix := document.source_format == "sc2kfix"
	var sc2_filter := "*.SC2, *.sc2 ; SimCity 2000 cities"
	var sc2kfix_filter := "*.sc2x ; sc2kfix cities"

	if document.is_extended():
		app.city_dialogs.city_save_dialog.filters = PackedStringArray(["*.sc2x ; Extended cities"])
	elif sc2kfix:
		app.city_dialogs.city_save_dialog.filters = PackedStringArray([sc2kfix_filter, sc2_filter])
	else:
		app.city_dialogs.city_save_dialog.filters = PackedStringArray([sc2_filter, sc2kfix_filter])

	var cloud_dialog := app.city_dialogs.city_save_dialog as CitySaveDialog
	cloud_dialog.source_warning.hide()
	if not document.sc2x_converted_from.is_empty() and document.is_extended() and not app.coop.active():
		var stem := save_name + " - " + tr("Expanded") if ExpandedRules.enabled(document) else save_name
		cloud_dialog.current_file = _free_sc2x_path(save_directory, stem, document.sc2x_converted_from).get_file()
	else:
		cloud_dialog.current_file = save_name + (".sc2x" if document.is_extended() or sc2kfix else ".SC2")
	var cloud_path: String = app.coop.multiplayer_save_path if app.coop.active() else document_state.current_save_path
	cloud_dialog.prepare_cloud(cloud_path, not app.coop.active() or app.coop.session.hosting)
	app.city_dialogs.city_save_dialog.popup_centered_ratio(0.8)
	if app.gamepad.active:
		cloud_dialog.get_ok_button().grab_focus.call_deferred()


func _city_has_unsaved_changes() -> bool:
	if document_state.current_document == null or app.document_state.city == null:
		return false

	if not document_state.current_city_saved_once:
		return true

	var snapshot := document_state.current_document.content_snapshot()

	return snapshot.is_empty() or snapshot != document_state.saved_city_snapshot


func has_unsaved_changes() -> bool:
	return _city_has_unsaved_changes()


## Saves the city to a path, without the Save As dialog. True when the save
## finished; a larger SC2X city finishes on a worker thread. Scripts use this.
func save_city_as(path: String) -> bool:
	if app.coop.active() or document_state.current_document == null:
		return false
	var document := document_state.current_document
	if _is_source_path(path, document.sc2x_converted_from):
		return false
	return _save_copy(path)


func request_city_exit(action: String, path := "") -> void:
	if app.coop.active():
		app.coop.request_exit(action)
		return
	if not _city_has_unsaved_changes():
		_perform_city_exit(action, path)

		return

	pending_city_exit_action = action
	pending_city_exit_path = path
	pending_city_exit_waiting_for_save = false
	var display_name := app.document_state.city.city_name()

	if display_name.is_empty():
		display_name = "this city"

	app.main_overlays.save_changes_dialog.show_city(display_name)


func _perform_city_exit(action: String, path := "") -> void:
	match action:
		"multiplayer_copy":
			if pending_multiplayer_copy != null and app.city_session.activate_document(pending_multiplayer_copy, null, tr("Single-player copy opened. Save it as a new city."), true):
				document_state.current_save_path = ""
				document_state.current_city_saved_once = false
				document_state.current_document.sc2x_converted_from = pending_multiplayer_source
				pending_multiplayer_copy = null
		"create_new_city":
			app.new_city.create_new_city_unchecked()
		"load_city":
			_load_city_in_background(path)
		"quit":
			app.cloud_ui.confirm_exit(_quit_after_cloud_notice)


func _quit_after_cloud_notice() -> void:
	if app.activity != null:
		await app.activity.shutdown()
	app.get_tree().quit()


func save_pending_city_exit() -> void:
	if pending_city_exit_action.is_empty():
		return

	if document_state.current_save_path.is_empty():
		pending_city_exit_waiting_for_save = true
		open_save_dialog()

		return

	_save_with_preview(document_state.current_save_path, _continue_pending_city_exit)


func on_save_changes_action(action: StringName) -> void:
	if action != &"discard":
		return

	app.main_overlays.save_changes_dialog.hide()
	_continue_pending_city_exit()


func cancel_pending_city_exit() -> void:
	pending_city_exit_action = ""
	pending_city_exit_path = ""
	pending_city_exit_waiting_for_save = false


func _continue_pending_city_exit() -> void:
	var action := pending_city_exit_action
	var path := pending_city_exit_path
	cancel_pending_city_exit()
	_perform_city_exit(action, path)


func load_city(path: String) -> void:
	if not app.coop.active() and not SimCityClassicImport.matches(path):
		if path.to_lower().ends_with(".sc2mp"):
			app.coop.open()
			app.coop.city_picker.select(1)
			app.coop.use_current.show()
			app.coop.use_current.button_pressed = false
			app.coop.selected_city_path = path
			app.coop.city_file.current_path = path
			return
		if _may_have_multiplayer_entry(path):
			var multiplayer_document := Sc2File.new()
			if multiplayer_document.parse(FileAccess.get_file_as_bytes(path)) and multiplayer_document.sc2x_extra_entries.has(CityPreviewInfo.MULTIPLAYER_ENTRY):
				MultiplayerCopyDialog.choose(app, multiplayer_document, path)
				return
	request_city_exit("load_city", path)


static func _may_have_multiplayer_entry(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 4:
		return false
	var signature := file.get_buffer(4)
	if signature == "FORM".to_ascii_buffer():
		return false
	if signature == PackedByteArray([80, 75, 3, 4]):
		# Normal SC2X saves only need their directory inspected on the UI
		# thread. Keep the full parser as a fallback for other layouts.
		var directory := CityPreviewStore.read_members(path, {})
		if directory.has("sizes"):
			return directory.sizes.has(CityPreviewInfo.MULTIPLAYER_ENTRY)
	return true


func _load_city_unchecked(path: String) -> void:
	if not app.asset_state.assets_ready:
		return

	_activate_read_city(_read_city(path))


# read the city on a worker thread. the busy box shows when the read is slow or
# the city is large, and stays until the city is active
func _load_city_in_background(path: String) -> void:
	if not app.asset_state.assets_ready or load_in_progress:
		return
	last_load_result = {"path": path, "ok": false}

	loading_preview = (app.city_dialogs.city_open_dialog as CityOpenDialog).image_for_path(path)
	load_in_progress = true
	load_serial += 1
	var serial := load_serial
	var preview_job: CityPreviewJob
	if loading_preview == null and DirAccess.dir_exists_absolute(CityPreviewStore.cache_root()):
		preview_job = CityPreviewJob.for_assets(app.asset_state)
	app.get_tree().create_timer(BUSY_DELAY_SEC).timeout.connect(func() -> void:
		if load_in_progress and load_serial == serial:
			app.main_overlays.busy_overlay.show_city(path.get_file().get_basename(), loading_preview))
	load_task_id = WorkerThreadPool.add_task(func() -> void:
		var read := _read_city(path)
		read.preview = CityPreviewStore.embedded(path) if loading_preview == null else loading_preview
		if read.preview == null and preview_job != null:
			preview_job.prepare_graphics_key()
			read.preview = CityPreviewStore.cached(FileAccess.get_sha256(path), preview_job.graphics_key)
		_finish_background_load.call_deferred(read))


func _finish_background_load(read: ReadCity) -> void:
	WorkerThreadPool.wait_for_task_completion(load_task_id)
	load_task_id = -1
	var busy := app.main_overlays.busy_overlay

	# activation runs on this thread. draw the box first for a large city
	if read.error.is_empty() and read.document.map_size > BACKGROUND_SAVE_EDGE and not busy.visible:
		busy.show_message("Loading city…")

	if busy.visible:
		busy.show_city(read.document.source_path.get_file().get_basename() if read.document != null else "", read.preview)
		await app.get_tree().process_frame
		await app.get_tree().process_frame

	_activate_read_city(read)
	load_in_progress = false
	last_load_result["ok"] = read.document != null and document_state.current_document == read.document
	busy.hide()


# the parsed document, its scenario and its status. this does not change the
# application, so a worker thread can run it
func _read_city(path: String) -> ReadCity:
	var read := ReadCity.new()
	if SimCityClassicImport.matches(path):
		read.document = SimCityClassicImport.read(path)
		if read.document == null:
			read.error = tr("Cannot import this SimCity Classic city. The CTY file is damaged or its format is unsupported.")
		else:
			read.classic_source = path
		return read
	var document := Sc2Document.load_path(path)

	if not document.is_valid():
		read.error = document.parse_error

		return read

	if not document.compatibility_error().is_empty():
		read.error = document.compatibility_error()

		return read

	read.status = tr("Loaded %s. Map view: %s.") % [path.get_file(), CityViewMode.key(app.view_state.overlay_mode).capitalize()]

	if document.source_format == "sc2kfix":
		read.status = "Loaded the sc2kfix city %s. Map view: %s." % [path.get_file(), CityViewMode.key(app.view_state.overlay_mode).capitalize()]

	if document.repaired_form_length:
		read.status += " Its file header had a zero length, which the game repaired. Save the city to a new file."

	# an SCLG city becomes an SC2X version 4 city in memory. its file stays unchanged
	if document.is_extended() and not document.is_sc2x():
		var converted := Sc2xDocument.from_legacy(document, path.get_file().get_basename())

		if not converted.ok:
			read.error = tr("Cannot convert %s to SC2X version 4: %s") % [path.get_file(), converted.error]

			return read

		converted.document.sc2x_converted_from = path
		document = converted.document
		read.status = tr("Converted %s to SC2X version 4. Save a new copy; the original file stays unchanged.") % path.get_file()

		if not converted.issues.is_empty():
			read.status += tr(" %d links or records that SC2X cannot describe were kept unchanged.") % converted.issues.size()

	read.scenario = _loaded_scenario(document)

	if read.scenario != null and not read.scenario.is_valid():
		read.error = read.scenario.load_error

		return read

	read.document = document
	read.snapshot = document.content_snapshot()

	return read


func _activate_read_city(read: ReadCity) -> void:
	if not read.error.is_empty():
		app.interface.show_error(read.error)

		return

	var document := read.document
	if not read.classic_source.is_empty() and not _save_classic_import(read):
		return
	var legacy_import := not document.is_sc2x() or not document.sc2x_converted_from.is_empty() or not read.classic_source.is_empty()
	if not app.city_session.activate_document(document, read.scenario, read.status, true, read.snapshot, legacy_import):
		return
	if read.scenario != null:
		app.reports.achievements.register_scenario(document, app.asset_state.reference_root.path_join("SCENARIO"))
	app.scurk_workspace.restore_city_tile_sets(document)

	# a converted city has no file of its own yet
	if not document.sc2x_converted_from.is_empty():
		document_state.current_save_path = ""
		document_state.current_city_saved_once = false


static func _is_source_path(path: String, source: String) -> bool:
	return not source.is_empty() and path.simplify_path().to_lower() == source.simplify_path().to_lower()


static func _free_sc2x_path(directory: String, stem: String, source := "") -> String:
	var destination := directory.path_join(stem + ".sc2x")
	var suffix := 2
	while _is_source_path(destination, source) or FileAccess.file_exists(destination) or DirAccess.dir_exists_absolute(destination):
		destination = directory.path_join("%s (%d).sc2x" % [stem, suffix])
		suffix += 1
	return destination


func _save_classic_import(read: ReadCity) -> bool:
	var achievement_ledger := CityAchievementLedger.read(read.document)
	achievement_ledger.classic_population = read.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION) \
		+ read.document.misc_u32(Sc2MiscLayout.ARCOLOGY_POPULATION)
	achievement_ledger.store(read.document)
	var directory := AppPaths.path("cities")
	var stem := read.classic_source.get_file().get_basename()
	var destination := _free_sc2x_path(directory, stem)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		app.interface.show_error(tr("Could not create the city folder."))
		return false
	var outcome := CityFiles.save_copy(read.document, destination, app.asset_state.reference_root)
	if not outcome.ok:
		app.interface.show_error(outcome.error)
		return false
	read.document.source_path = outcome.path
	read.snapshot = read.document.content_snapshot()
	read.status = tr("Imported SimCity Classic city. Saved a new copy as %s.") % outcome.path.get_file()
	return true


func _loaded_scenario(document: Sc2File) -> ScenarioState:
	if document.find_chunk("SCEN") == null:
		return null

	return ScenarioModel.from_document(document)


func on_save_path_selected(path: String) -> void:
	var document := document_state.current_document
	if document != null and _is_source_path(path, document.sc2x_converted_from):
		var dialog := app.city_dialogs.city_save_dialog as CitySaveDialog
		dialog.source_warning.show()
		dialog.current_file = _free_sc2x_path(path.get_base_dir(), path.get_file().get_basename(), path).get_file()
		if not dialog.visible:
			dialog.popup_centered_ratio(0.8)
		return
	pending_cloud_choice = int((app.city_dialogs.city_save_dialog as CitySaveDialog).wants_cloud())
	if app.coop.active():
		app.coop.save_to(path)
		return
	_save_with_preview(path, _continue_pending_city_exit if pending_city_exit_waiting_for_save else Callable())


func on_save_dialog_canceled() -> void:
	pending_cloud_choice = -1
	if pending_city_exit_waiting_for_save:
		cancel_pending_city_exit()


# Returns true when the save finished now. A larger SC2X city prepares its
# save here and writes it on a worker thread; `on_saved` runs after a
# successful save in both cases.
func _save_copy(path: String, on_saved := Callable()) -> bool:
	if save_in_progress:
		app.interface.show_error("The city is still being saved.")
		return false
	var region_error := app.regions.prepare_save()
	if not region_error.is_empty():
		app.interface.show_error(tr(region_error))
		return false
	var document := document_state.current_document
	if document.sc2x_extra_entries.has(RegionCampaign.ENTRY) and path.get_extension().to_lower() != "sc2x":
		app.interface.show_error(tr("Regions must be saved as SC2X to preserve all cities and their treasury."))
		return false

	if document.is_sc2x() and document.map_size > BACKGROUND_SAVE_EDGE:
		save_in_progress = true
		_save_in_background(document, path, on_saved)

		return false

	var prepared := CityFiles.prepare(document, path, app.asset_state.reference_root, app.simulation_state.speed_controller)
	prepared.backup_previous = true

	if not prepared.ok:
		app.interface.show_error(prepared.error)

		return false

	return _finish_save(document, prepared, CityFiles.write(prepared), on_saved)


# the busy box shows while the save is prepared here and written on a worker thread
func _save_in_background(document: Sc2File, path: String, on_saved: Callable) -> void:
	var busy := app.main_overlays.busy_overlay
	busy.show_message("Saving city…")

	# draw the box before the prepared snapshot holds this thread
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	var prepared := CityFiles.prepare(document, path, app.asset_state.reference_root, app.simulation_state.speed_controller)
	prepared.backup_previous = true

	if not prepared.ok:
		save_in_progress = false
		busy.hide()
		app.interface.show_error(prepared.error)

		return

	app.status_label.theme_type_variation = ""
	app.status_label.text = tr("Saving city: %s") % prepared.path
	save_task_id = WorkerThreadPool.add_task(func() -> void:
		var written := CityFiles.write(prepared)
		_finish_save.call_deferred(document, prepared, written, on_saved))


func _finish_save(document: Sc2File, prepared: CityFiles.PreparedSave, result: FileWriteResult, on_saved: Callable) -> bool:
	save_in_progress = false

	if save_task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(save_task_id)
		save_task_id = -1

	if not load_in_progress:
		app.main_overlays.busy_overlay.hide()

	if not result.ok:
		pending_cloud_choice = -1
		app.interface.show_error(result.error)

		return false

	# Presentation belongs to the saved snapshot; it never participates in dirty state.
	apply_cloud_choice(result.path)
	if prepared.entries != null:
		document.sc2x_extra_entries.erase(CityPreviewStore.ENTRY)
		if prepared.entries.members.has(CityPreviewStore.ENTRY):
			document.sc2x_extra_entries[CityPreviewStore.ENTRY] = prepared.entries.members[CityPreviewStore.ENTRY]

	# the content snapshot is the saved content, even when the city changed meanwhile
	document.source_path = result.path

	if not document.is_extended():
		document.source_format = "sc2kfix" if CityFiles.uses_sc2kfix_format(document, result.path) else ""

	if document_state.current_document == document:
		document_state.current_save_path = result.path
		document_state.current_city_saved_once = true
		document_state.saved_city_snapshot = prepared.snapshot
		app.status_label.theme_type_variation = ""
		app.status_label.text = tr("Saved city: %s") % result.path
		sync_upgrade_city_option()
		app.scripting.emit("city.saved", {"path": result.path})
		app.cloud_saves.saved(result.path)

	if on_saved.is_valid():
		on_saved.call()

	return true


func apply_cloud_choice(path: String) -> void:
	if pending_cloud_choice >= 0:
		app.cloud_saves.choose(path, pending_cloud_choice == 1)
		pending_cloud_choice = -1


func request_main_menu() -> void:
	var prompt := ConfirmationDialog.new()
	prompt.title = "Return to Main Menu"
	prompt.dialog_text = "Return to the main menu? You can use Continue City to resume this city."
	prompt.theme = AppUiTheme.current()
	prompt.min_size = Vector2i(480, 180)
	app.add_child(prompt)
	prompt.confirmed.connect(func() -> void:
		app.interface.show_main_menu()
		prompt.queue_free())
	prompt.canceled.connect(prompt.queue_free)
	prompt.popup_centered()


class ReadCity extends RefCounted:
	var document: Sc2File
	var classic_source := ""
	var scenario: ScenarioState
	var status := ""
	var error := ""
	# the content of the document before activation
	var snapshot := PackedByteArray()
	var preview: Image


func _save_with_preview(path: String, on_saved := Callable()) -> void:
	if save_in_progress:
		app.interface.show_error("The city is still being saved.")
		return
	var document := document_state.current_document
	var prepared := CityFiles.prepare(document, path, app.asset_state.reference_root, app.simulation_state.speed_controller)
	prepared.backup_previous = true
	if not prepared.ok:
		app.interface.show_error(prepared.error)
		return
	var preview := CityPreviewJob.for_assets(app.asset_state)
	preview.document = document.duplicate_document()
	save_in_progress = true
	app.main_overlays.busy_overlay.show_message("Saving city…")
	save_task_id = WorkerThreadPool.add_task(func() -> void:
		preview.run()
		CityFiles.attach_preview(prepared, preview.image)
		var written := CityFiles.write(prepared)
		if written.ok and preview.image != null:
			CityPreviewStore.store(FileAccess.get_sha256(written.path), preview.graphics_key, preview.image)
		_finish_save.call_deferred(document, prepared, written, on_saved))
