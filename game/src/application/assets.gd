class_name ApplicationAssets
extends RefCounted

const Palette = preload("res://src/assets/sc2_palette.gd")
const SpriteArchive = preload("res://src/assets/sc2_sprite_archive.gd")
const SettingsStore = preload("res://src/ui/settings/app_settings_store.gd")
const Random = preload("res://src/simulation/random/sim_random.gd")
const CityAudio = preload("res://src/audio/city_audio_controller.gd")
const PACK_NAMES := { "graphics": "Graphics", "sound": "Sound", "music": "Music", "data": "Game data" }

var app: CityApplication
var text_resources: OriginalTextResources
var original_import_prompt: OriginalImportPrompt
var first_start_setup: FirstStartSetup
var requested_import_categories := PackedStringArray()
var _startup_load: GraphicsSourceLoad
var building_variants := BuildingVariants.new()


func _init(application: CityApplication) -> void:
	app = application
	text_resources = application.original_text_resources


func adopt_startup_load(worker: GraphicsSourceLoad) -> void:
	_startup_load = worker
	if worker != null:
		app.tree_exiting.connect(_finish_startup_worker, CONNECT_ONE_SHOT)


func initialize_runtime(first_start := false) -> void:
	if app.asset_state.runtime_initialized:
		return

	var mode := OS.get_environment("OPENSC2K_ASSET_SOURCE")

	if mode.is_empty():
		mode = app.preferences.graphics_source

	if app.startup_progress == null:
		app.asset_state.asset_source = GameAssetSource.load_source(
			app.asset_state.reference_root, mode, app.preferences.graphics_folder, OS.get_environment("OPENSC2K_GRAPHICS_PACK")
		)
	else:
		var selection := GraphicsSourceLoad.select_startup(app.preferences.graphics_source, app.preferences.graphics_folder)
		if _startup_load != null and _startup_load.startup_selection != selection:
			_finish_startup_worker()
		var error := OK
		if _startup_load == null:
			_startup_load = GraphicsSourceLoad.new()
			error = _startup_load.start(app.asset_state.reference_root, selection[0], selection[1])
		if not app.tree_exiting.is_connected(_finish_startup_worker):
			app.tree_exiting.connect(_finish_startup_worker, CONNECT_ONE_SHOT)
		if error == OK:
			while _startup_load != null and _startup_load.thread.is_alive():
				app.startup_progress.show_progress("Reticulating Splines", "Preparing city graphics…", 0.3 + _startup_load.fraction() * 0.5)
				await app.get_tree().process_frame
			if _startup_load == null:
				return
			app.asset_state.asset_source = _startup_load.finish()
		else:
			app.asset_state.asset_source = GameAssetSource.new()
			app.asset_state.asset_source.error = error_string(error)
		_startup_load = null
		app.startup_progress.show_progress("Reticulating Splines", "Loading…", 0.8)
		await app.get_tree().process_frame
	app.asset_state.assets_ready = app.asset_state.asset_source.error.is_empty()

	if not app.asset_state.assets_ready:
		app.asset_state.asset_source.assets = OriginalGameAssets.new()

	apply_data_pack(DataPack.load_folder(data_pack_folder()))
	app.asset_state.runtime_initialized = true
	app.audio_controller = CityAudio.new()
	app.effects_audio.bind_audio(app.audio_controller)
	app.audio_controller.startup_theme_pending = true
	app.audio_controller.background_audio = app.preferences.background_audio
	app.audio_controller.wave_sound_gate.city_sounds = app.preferences.city_sounds
	app.audio_controller.set_shuffle_music(app.preferences.shuffle_music)
	app.audio_controller.music_activity_changed.connect(app.effects_audio.on_music_activity_changed)
	app.audio_controller.music_notice.connect(func(message: String) -> void:
		if app.city_status_bar != null and app.audio_controller.music_notices_enabled:
			app.city_status_bar.show_music_notice(message)
	)
	app.add_child(app.audio_controller)
	app.audio_controller.setup(
		app.asset_state.reference_root, app.preferences.music_volume, app.preferences.effects_volume, false
	)
	app.audio_controller.set_music_soundfont(app.preferences.music_soundfont, app.preferences.music_soundfont_path)

	if app.asset_state.assets_ready:
		app.audio_controller.set_media_packs(app.preferences.sound_pack_folder, app.preferences.music_pack_folder)
		app.audio_controller.set_soundtrack_folder(app.preferences.soundtrack_folder)

	app.newspaper_state.session_seed = Time.get_ticks_msec() & 0xffff

	if app.newspaper_state.session_seed & 0x8000:
		app.newspaper_state.session_seed -= 0x10000

	app.tool_state.tool_random = Random.new(app.newspaper_state.session_seed)
	app.newspaper_state.session_state.resize(NewsQueue.MISC_SIZE)
	app.newspaper_state.session_state.fill(0)

	NewsQueue.initialize_session(app.newspaper_state.session_state, app.tool_state.tool_random)

	var original_assets := app.asset_state.asset_source.assets
	if app.startup_progress != null:
		app.startup_progress.show_progress("Reticulating Splines", "Loading…", 0.9)
		await app.get_tree().process_frame
	text_resources.newspaper_data = original_assets.newspaper_data
	text_resources.library_texts = original_assets.library_texts
	app.asset_state.scurk_graphics = original_assets.scurk_graphics
	app.interface.build_interface(original_assets)
	app.main_overlays.blocking_windows.append(original_import_prompt)
	app.city_files.sync_upgrade_city_option()

	app.desktop_presentation = CityDesktopPresentation.new()
	app.desktop_presentation.map_view = app.map_view
	app.desktop_presentation.editor = app.scurk_editor
	app.desktop_presentation.place_print = app.scurk_place_print
	app.desktop_presentation.print_dialog = app.scurk_print
	app.add_child(app.desktop_presentation)

	app.desktop_presentation.set_graphics(original_assets.desktop_graphics)
	# The record table also depends on application types while its scene is loading.
	var overlay := load("res://src/debug/debug_overlay.tscn") as PackedScene
	app.debug_overlay = overlay.instantiate()
	app.debug_overlay.setup(app)
	app.add_child(app.debug_overlay)

	if not original_assets.error.is_empty():
		app.interface.show_error(original_assets.error)
		return

	app.asset_state.palette = original_assets.palette
	app.asset_state.base_palette = original_assets.palette
	app.asset_state.scenario_palette = original_assets.scenario_palette
	app.asset_state.scenario_graphics = original_assets.scenario_graphics
	app.asset_state.palette_index_encoding = Palette.index_encoding()
	app.static_render.update_palette_cycle_texture()
	app.asset_state.base_large_sprites = original_assets.large_sprites
	app.asset_state.base_small_medium_sprites = original_assets.small_medium_sprites
	_load_startup_hd_pack()
	use_default_sprites()
	app.visual_environment.reload_brightmaps()
	app.camera_input.refresh_child_tool_icons()
	if app.startup_progress != null:
		app.startup_progress.show_progress("Reticulating Splines", "Loading…", 1.0)
		await app.get_tree().process_frame
	app.interface.show_main_menu()
	if not first_start:
		prompt_for_stale_packs.call_deferred()


func _finish_startup_worker() -> void:
	if _startup_load != null and _startup_load.thread.is_started():
		_startup_load.finish()
	_startup_load = null


func build_reference_import_dialogs() -> void:
	original_import_prompt = OriginalImportPrompt.new()
	app.add_child(original_import_prompt)
	original_import_prompt.import_chosen.connect(func(activate: bool) -> void:
		app.reference_import_dialog.activate_after_import = activate
		app.reference_import_dialog.open(requested_import_categories))
	original_import_prompt.visibility_changed.connect(func() -> void:
		if original_import_prompt.visible:
			var error := OriginalImportPrompt.remember(app.preferences.settings_path)
			if error != OK:
				push_warning("Cannot remember the import prompt: " + error_string(error)))
	app.graphics_source_error_dialog = AcceptDialog.new()
	app.graphics_source_error_dialog.title = "Graphics source"
	app.graphics_source_error_dialog.exclusive = true
	app.add_child(app.graphics_source_error_dialog)
	app.reference_import_error_dialog = AcceptDialog.new()
	app.reference_import_error_dialog.title = "Cannot import SimCity 2000"
	app.reference_import_error_dialog.exclusive = true
	app.reference_import_error_dialog.confirmed.connect(show_reference_import_dialog)
	app.add_child(app.reference_import_error_dialog)
	app.pack_update_dialog = ConfirmationDialog.new()
	app.pack_update_dialog.name = "PackUpdateDialog"
	app.pack_update_dialog.title = "Update imported packs"
	app.pack_update_dialog.get_ok_button().text = "Import..."
	app.pack_update_dialog.get_cancel_button().text = "Later"
	app.pack_update_dialog.exclusive = true
	app.pack_update_dialog.confirmed.connect(_import_stale_packs)
	app.add_child(app.pack_update_dialog)

	for dialog in [app.graphics_source_error_dialog, app.reference_import_error_dialog, app.pack_update_dialog]:
		dialog.theme = AppUiTheme.file_dialog() if dialog is FileDialog else AppUiTheme.current()


func show_graphics_source_error(message: String, title := "Graphics source") -> void:
	app.graphics_source_error_dialog.title = title
	app.graphics_source_error_dialog.dialog_text = message
	app.graphics_source_error_dialog.call_deferred("popup_centered", Vector2i(620, 220))


func show_reference_import_dialog(categories := PackedStringArray()) -> void:
	if app.reference_import_dialog == null:
		return

	requested_import_categories = categories
	original_import_prompt.popup_centered(Vector2i(500, 150))


func show_first_start_setup() -> void:
	first_start_setup = FirstStartSetup.new()
	first_start_setup.play_ready = app.asset_state.assets_ready
	first_start_setup.language = app.preferences.ui_language
	first_start_setup.language_selected.connect(func(code: String) -> void:
		app.preferences.ui_language = code
		AppLocalization.select(code))
	first_start_setup.activate_packs = activate_pack_sources
	first_start_setup.finished.connect(func() -> void:
		var error := _save_import_preferences()
		if error == OK:
			error = FirstStartSetup.set_pending(app.preferences.settings_path, false)
		if error != OK:
			push_warning("Cannot save the first-start setup: " + error_string(error))
		first_start_setup.queue_free()
		first_start_setup = null
		app.interface.show_main_menu()
		prompt_for_stale_packs.call_deferred()
		app.updates.check_on_startup())
	app.add_child(first_start_setup)
	first_start_setup.open()


func _on_reference_import_canceled() -> void:
	if app.main_overlays.settings_dialog != null:
		app.settings.open_import_settings()


func activate_imported_packs(result: Sc2MediaImportResult) -> void:
	if not result.ok:
		return
	if not app.reference_import_dialog.activate_after_import:
		app.main_overlays.settings_dialog.rescan_packages()
		app.reference_import_dialog.add_activation_notes(PackedStringArray([tr("Imported packages are available in Data. Your active sources are unchanged.")]))
		return
	var activation := activate_pack_sources(result)
	app.reference_import_dialog.add_activation_notes(activation.notes)


func activate_pack_sources(result: Sc2MediaImportResult) -> Dictionary:
	var notes := PackedStringArray()
	var active := PackedStringArray()

	if not result.data.is_empty():
		var data := DataPack.load_folder(result.data)

		if data.error.is_empty():
			apply_data_pack(data)
			app.preferences.data_pack_folder = result.data
			active.append("data")
		else:
			notes.append("Data pack saved, but could not be activated: " + data.error)

	if not result.graphics.is_empty():
		var selected := GameAssetSource.load_source(app.asset_state.reference_root, "folder", result.graphics)

		if selected.error.is_empty():
			apply_graphics_source(selected)
			app.preferences.graphics_source = "folder"
			app.preferences.graphics_folder = result.graphics
			active.append("graphics")
			notes.append_array(selected.warnings)
		else:
			notes.append("Graphics pack saved, but could not be activated: " + selected.error)

	for kind in ["sound", "music"]:
		var path: String = result.get(kind)

		if path.is_empty():
			continue

		if app.audio_controller != null and app.audio_controller.set_media_pack(kind, path):
			app.preferences.set(kind + "_pack_folder", path)
			active.append(kind)

			if kind == "music":
				app.preferences.soundtrack_folder = ""
				app.audio_controller.set_soundtrack_folder("")
		else:
			notes.append(tr("%s pack saved, but could not be loaded. The previous pack is still active.") % tr(kind.capitalize()))

	if not active.is_empty():
		notes.append("Active packs: " + ", ".join(active) + ".")

		if _save_import_preferences() != OK:
			notes.append("The packs are active, but their preferences could not be saved.")

	app.main_overlays.settings_dialog.rescan_packages()
	app.settings._refresh_settings_pack_names()
	app.status_label.text = "Imported packs saved." if active.is_empty() else "Imported packs active: " + ", ".join(active) + "."
	return {"active": active, "notes": notes}


func _save_import_preferences() -> Error:
	return SettingsStore.save_values(app.preferences.music_volume, app.preferences.effects_volume, app.preferences.fullscreen,
		app.preferences.settings_path, app.preferences.save_options(false),
	)


func _show_reference_import_error(message: String) -> void:
	if app.reference_import_error_dialog == null:
		return

	app.reference_import_error_dialog.dialog_text = message
	app.reference_import_error_dialog.popup_centered(Vector2i(640, 260))


func _import_original_game(executable_path: String) -> void:
	var install_result := OriginalPackImporter.import_executable(
		executable_path, PackLibrary.import_root(), AppPaths.root()
	)

	if not install_result.ok:
		_show_reference_import_error(install_result.error)

		return

	var selected := GameAssetSource.load_source("", "folder", install_result.graphics)
	var data := DataPack.load_folder(install_result.data)

	if not selected.error.is_empty() or not data.error.is_empty():
		_show_reference_import_error(selected.error + data.error)

		return

	app.reference_import_dialog.hide()
	app.reference_import_error_dialog.hide()
	app.preferences.graphics_source = "folder"
	app.preferences.graphics_folder = install_result.graphics
	app.preferences.sound_pack_folder = install_result.sound
	app.preferences.music_pack_folder = install_result.music
	app.preferences.soundtrack_folder = ""
	app.preferences.data_pack_folder = install_result.data
	apply_data_pack(data)
	apply_graphics_source(selected)

	app.audio_controller.set_media_packs(app.preferences.sound_pack_folder, app.preferences.music_pack_folder)
	app.audio_controller.set_soundtrack_folder("")

	var saved := SettingsStore.save_values(app.preferences.music_volume, app.preferences.effects_volume, app.preferences.fullscreen,
		app.preferences.settings_path, app.preferences.save_options(false),
	)

	app.settings.open_import_settings()
	app.status_label.text = tr("Packs active. Imported %d cities and %d scenarios.") % [install_result.cities, install_result.scenarios]

	if saved != OK:
		app.interface.show_error("Packs imported, but their preferences could not be saved.")


func apply_graphics_source(selected: GameAssetSource) -> void:
	# wait for workers using the old archives
	app.map_render.close_region_cache()
	app.static_render.stop_render_job()

	app.asset_state.asset_source = selected
	app.asset_state.assets_ready = true
	app.audio_controller.set_original_media_source(app.asset_state.reference_root, false)

	var assets := selected.assets
	app.asset_state.data_pack.apply_to(assets)
	text_resources.newspaper_data = assets.newspaper_data
	text_resources.library_texts = assets.library_texts
	app.asset_state.palette = assets.palette
	app.asset_state.base_palette = assets.palette
	app.asset_state.scenario_palette = assets.scenario_palette
	app.asset_state.scenario_graphics = assets.scenario_graphics
	app.asset_state.scurk_graphics = assets.scurk_graphics
	app.asset_state.base_large_sprites = assets.large_sprites
	app.asset_state.base_small_medium_sprites = assets.small_medium_sprites
	use_default_sprites()

	if not app.asset_state.active_scurk_tile_sets.is_empty():
		app.scurk_workspace.combine_tile_sets(app.asset_state.active_scurk_tile_sets)

	app.static_render.invalidate_rendered_city()
	app.static_render.update_palette_cycle_texture()
	app.visual_environment.reload_brightmaps()
	app.city_toolbar.replace_artwork(app.asset_state.data_pack.toolbar_artwork())
	app.camera_input.refresh_child_tool_icons()
	app.main_overlays.about_dialog.set_assets(assets)
	app.city_dialogs.new_city_dialog.set_control_graphics(assets.city_ui_graphics)
	app.city_dialogs.newspaper_dialog.set_control_graphics(assets.city_ui_graphics)
	app.desktop_presentation.set_graphics(assets.desktop_graphics)
	app.city_dialogs.original_assets = assets
	app.city_dialogs.industry_window.industry_control.set_icon_strip(assets.industry_icons)
	app.city_dialogs.simnation_window.simnation_control.set_sprite_sheet(assets.simnation_sprites)
	app.city_dialogs.city_map_window.set_resources(assets.city_map_icons)
	app.city_dialogs.building_objection_dialog.set_picture(assets.forest_protest_image)

	if app.scurk_editor != null:
		app.scurk_editor.configure(app.asset_state.palette, app.asset_state.base_large_sprites, app.asset_state.base_small_medium_sprites,
				app.asset_state.reference_root, app.asset_state.scurk_graphics)

	if app.scurk_place_print != null and app.scurk_place_print.visible:
		app.scurk_place_print.configure(app.asset_state.palette, app.asset_state.large_sprites, app.asset_state.active_scurk_tile_set.names
				if app.asset_state.active_scurk_tile_set != null else {}, app.asset_state.scurk_graphics)

	app.menus.sync_asset_menu_actions()
	app.main_menu.set_assets_ready(true)
	app.main_menu.city_background.replace_graphics(app.asset_state.palette, app.asset_state.large_sprites)

	if app.main_menu.visible:
		app.main_menu.city_background.configure(app.asset_state.reference_root, app.asset_state.palette, app.asset_state.large_sprites, app.preferences.visual_enhancements)

	app.map_render.refresh_map(false)


# Show the sprites of the graphics source without a SCURK tile set. The sc2kfix
# corrections apply only here, and only to the original Windows sprites. They
# also add the DOS colours of sc2kfix to the palette.
func use_default_sprites() -> void:
	var large := app.asset_state.base_large_sprites
	var small_medium := app.asset_state.base_small_medium_sprites
	var mix := app.preferences.building_mix
	var mixing: bool = mix.enabled and BuildingVariants.supports_source(app.asset_state.asset_source)
	building_variants.load_options(mix, app.asset_state.asset_source)
	# HD graphics show no sc2kfix corrections
	var corrections := app.preferences.sprite_corrections and not app.asset_state.hd_active()

	if corrections:
		large = Sc2kfixSpriteFixes.apply(large, "large")
		small_medium = Sc2kfixSpriteFixes.apply(small_medium, "small_medium")

	building_variants.prepare_families(large, small_medium, mix)
	app.asset_state.large_sprites = building_variants.apply_to(large if mixing else with_hd_sprites(large), mix)
	app.asset_state.small_medium_sprites = building_variants.apply_to(small_medium if mixing else with_hd_sprites(small_medium), mix)
	ExpandedGraphics.apply(app.asset_state.large_sprites)
	ExpandedGraphics.apply(app.asset_state.small_medium_sprites)
	use_dos_colors(corrections)
	apply_abandoned_artwork()


func apply_abandoned_artwork() -> void:
	var options := app.preferences.visual_enhancements
	var palette := app.asset_state.palette
	if not options.abandoned_enabled or palette == null or not palette.is_valid():
		return
	var lookup := AbandonedArtwork.palette_map(palette)
	var share := roundi(float(options.abandoned_share) * 100.0)
	var images := {}
	app.asset_state.large_sprites = AbandonedArtwork.apply(app.asset_state.large_sprites, lookup, share, images)
	app.asset_state.small_medium_sprites = AbandonedArtwork.apply(app.asset_state.small_medium_sprites, lookup, share, images)


func refresh_abandoned_artwork(rebuild: bool) -> void:
	if app.asset_state.large_sprites == null:
		return
	if rebuild:
		_reload_sprites()
		return
	var share := roundi(float(app.preferences.visual_enhancements.abandoned_share) * 100.0)
	app.static_render.stop_render_job()
	for archive: Sc2SpriteArchive in [app.asset_state.large_sprites, app.asset_state.small_medium_sprites]:
		if archive != null:
			archive.abandoned_percent = share
	app.static_render.invalidate_rendered_city()
	app.main_menu.city_background.replace_graphics(app.asset_state.palette, app.asset_state.large_sprites)
	if app.document_state.city != null:
		app.map_render.refresh_map()


## Compact, shareable report for renderer issues. Paths and city names stay out.
func graphics_diagnostics() -> String:
	var lines := PackedStringArray([
		"OS: %s %s | CPU: %s" % [OS.get_name(), OS.get_version(), OS.get_processor_name()],
	])
	var renderer := ConsoleLog.renderer_line()
	if not renderer.is_empty():
		lines.append(renderer)
	var source := app.asset_state.asset_source
	if source != null:
		lines.append("Graphics: %s | Source platform: %s | Import revision: %d | Shuffle: %s" % [
			source.graphics_name, source.source_platform, source.import_revision,
			str(app.preferences.building_mix.enabled and BuildingVariants.supports_source(source)),
		])
	var cache := app.render_caches.region_cache
	var active := "no active map"
	if cache != null and app.document_state.city != null:
		active = "%s | Ready: %s | Published regions: %d" % [
			"GPU" if cache.gpu_enabled else "CPU", str(cache.ready()), cache.entries.size(),
		]
	lines.append("City renderer: %s | Preference: %s" % [active, app.preferences.city_renderer])
	return "\n".join(lines)


func set_building_mix(value: Dictionary) -> void:
	app.preferences.building_mix = BuildingVariants.normalize(value)
	_reload_sprites()


# `archive` with the art of the HD sprite pack, when HD graphics show.
func with_hd_sprites(archive: Sc2SpriteArchive) -> Sc2SpriteArchive:
	var result := app.asset_state.hd_pack.apply_to(archive) if app.asset_state.hd_active() else archive
	ExpandedGraphics.apply(result)
	return result


# The pack.json of the HD sprite pack. OPENSC2K_HD_PACK overrides the preference.
func hd_pack_path() -> String:
	var path := OS.get_environment("OPENSC2K_HD_PACK")

	return path if not path.is_empty() else app.preferences.hd_pack_folder


func _load_startup_hd_pack() -> void:
	var path := hd_pack_path()

	if path.is_empty():
		return

	var pack := HdSpritePack.load_root(path)

	if pack.error.is_empty():
		app.asset_state.hd_pack = pack
	else:
		ConsoleLog.append(ConsoleLog.Level.ERROR_OUTPUT, "HD sprite pack: %s" % pack.error)


# Load the HD sprite pack at `path`, or remove the pack when `path` is empty.
# Returns an error, and keeps the current pack, when the pack is not valid.
func set_hd_pack(path: String) -> String:
	var pack: HdSpritePack = null

	if not path.strip_edges().is_empty():
		pack = HdSpritePack.load_root(path.strip_edges())

		if not pack.error.is_empty():
			return pack.error

	app.asset_state.hd_pack = pack
	_reload_sprites()

	return ""


# Show or hide the art of a loaded HD graphics pack.
func set_hd_graphics(enabled: bool) -> void:
	if app.preferences.hd_graphics == enabled:
		return

	app.preferences.hd_graphics = enabled
	app.asset_state.hd_enabled = enabled

	if app.asset_state.hd_pack != null:
		_reload_sprites()


# Paint the city again with the sprites of the current graphics, HD art, and tile sets.
func _reload_sprites() -> void:
	if app.asset_state.base_large_sprites == null:
		return

	app.map_render.close_region_cache()
	app.static_render.stop_render_job()

	if app.asset_state.active_scurk_tile_sets.is_empty():
		use_default_sprites()
	else:
		app.scurk_workspace.combine_tile_sets(app.asset_state.active_scurk_tile_sets)

	app.visual_environment.reload_brightmaps(false)
	app.static_render.invalidate_rendered_city()
	app.main_menu.city_background.replace_graphics(app.asset_state.palette, app.asset_state.large_sprites)

	if app.document_state.city != null:
		app.map_render.refresh_map()


# Use the palette of the graphics source, with the sc2kfix DOS colours when
# `enabled`. The palette animation textures follow.
func use_dos_colors(enabled: bool) -> void:
	var base := app.asset_state.base_palette

	if base == null:
		return

	var palette := Sc2kfixSpriteFixes.extended_palette(base) if enabled else base

	if palette == app.asset_state.palette or (app.asset_state.palette != null and palette.colors == app.asset_state.palette.colors):
		return

	app.asset_state.palette = palette
	app.static_render.update_palette_cycle_texture()


# Apply a changed sprite correction preference to the city view. A SCURK tile
# set keeps its own sprites.
func set_sprite_corrections(enabled: bool) -> void:
	if app.preferences.sprite_corrections == enabled:
		return

	app.preferences.sprite_corrections = enabled

	if app.asset_state.active_scurk_tile_set != null or app.asset_state.base_large_sprites == null:
		return

	# New archives also need their season, nature and lighting masks rebuilt.
	_reload_sprites()


func data_pack_folder() -> String:
	var override := OS.get_environment("OPENSC2K_DATA_PACK")

	return override if not override.is_empty() else app.preferences.data_pack_folder


# the data pack supplies text, newspapers, cities, and scenarios
func apply_data_pack(pack: DataPack) -> void:
	app.asset_state.data_pack = pack
	app.asset_state.reference_root = pack.root if pack.is_loaded() else DataPack.default_folder()
	if app.city_toolbar != null:
		app.city_toolbar.replace_artwork(pack.toolbar_artwork())

	if app.asset_state.asset_source != null and app.asset_state.asset_source.assets != null:
		pack.apply_to(app.asset_state.asset_source.assets)

	var library_texts: Dictionary[int, String] = {}

	if pack.is_loaded():
		library_texts = pack.text.library_texts

	text_resources.newspaper_data = pack.text.newspaper_data if pack.is_loaded() else null
	text_resources.library_texts = library_texts

	if not app.asset_state.runtime_initialized:
		return

	app.audio_controller.set_original_media_source(app.asset_state.reference_root, false)
	app.main_overlays.about_dialog.set_assets(app.asset_state.asset_source.assets)

	if app.main_menu.visible and app.asset_state.assets_ready:
		app.main_menu.city_background.configure(app.asset_state.reference_root, app.asset_state.palette, app.asset_state.large_sprites, app.preferences.visual_enhancements)


# imported packs that need a new import because they are missing or out of date
func stale_pack_kinds() -> PackedStringArray:
	var kinds := PackedStringArray()

	if not app.asset_state.assets_ready:
		return kinds

	var graphics := app.asset_state.asset_source

	if ImportedPackRevision.is_outdated("graphics", graphics.import_revision, graphics.source_platform):
		kinds.append("graphics")

	if app.audio_controller != null:
		for pair in [["sound", app.audio_controller.sound_pack], ["music", app.audio_controller.music_pack]]:
			if ImportedPackRevision.is_outdated(pair[0], (pair[1] as MediaPack).import_revision):
				kinds.append(pair[0])

	# Original data is optional in a fresh standalone installation. An empty
	# automatic choice with no imported default is not a broken import.
	var data_source := data_pack_folder().strip_edges()
	var data_selected := not data_source.is_empty()
	var default_data_exists := FileAccess.file_exists(DataPack.default_folder().path_join("pack.json"))
	if data_source != DataPack.BUILTIN_SOURCE and (app.asset_state.data_pack.is_outdated()
			or (not app.asset_state.data_pack.is_loaded() and (data_selected or default_data_exists))):
		kinds.append("data")

	return kinds


func prompt_for_stale_packs() -> void:
	var kinds := stale_pack_kinds()

	if kinds.is_empty() or app.pack_update_dialog == null:
		return

	var names := PackedStringArray()

	for kind in kinds:
		names.append(tr(PACK_NAMES[kind]))

	app.pack_update_dialog.set_meta("kinds", kinds)
	app.pack_update_dialog.dialog_text = (
		tr("These imported packs are missing or out of date: %s.\n\n") % ", ".join(names)
		+ tr("Import your SimCity 2000 game files again to update them. The import keeps your other packs.")
	)
	app.pack_update_dialog.popup_centered(Vector2i(560, 200))


func _import_stale_packs() -> void:
	if app.reference_import_dialog != null:
		app.reference_import_dialog.open(app.pack_update_dialog.get_meta("kinds", PackedStringArray()))


func refresh_scurk_artwork() -> void:
	if app.map_view == null:
		return

	app.map_view.scurk_stamp_visuals.clear()

	if (app.document_state.city != null and app.scurk_place_print != null and app.scurk_place_print.visible
			and app.view_state.overlay_mode == CityViewMode.Mode.CITY):
		for stamp in app.document_state.city.scurk_artwork_stamps:
			var entry = app.asset_state.large_sprites.find_sprite(1000 + int(stamp.tile_id))

			if entry == null:
				continue

			var rendered := entry.create_image(app.asset_state.palette)

			if not rendered.ok:
				continue

			if stamp.flipped:
				rendered.image.flip_x()

			var texture := ImageTexture.create_from_image(rendered.image)
			var anchor: Vector2 = CityIsometricRenderer.tile_polygon(app.document_state.city, stamp.point.x, stamp.point.y)[2]
			app.map_view.scurk_stamp_visuals.append(CityDynamicVisual.new(texture,
				anchor - Vector2(texture.get_width() / 2.0, texture.get_height() - 1)))

	app.map_view.queue_redraw()


# level terrain paints a round brush toward the height under the first click
