extends SceneTree
## Start from real canonical RS bundles with no preferences or original data.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var previous_root := AppPaths.root()
	var previous_portable := AppPaths.is_portable()
	var previous_error := AppPaths.error()
	var overrides := {}
	for key in ["OPENSC2K_GRAPHICS_PACK", "OPENSC2K_DATA_PACK", "OPENSC2K_ASSET_SOURCE"]:
		overrides[key] = OS.get_environment(key)
		OS.set_environment(key, "")
	var executable_folder := ProjectSettings.globalize_path("user://fresh-rs-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var data := executable_folder.path_join("data")
	assert(DirAccess.make_dir_recursive_absolute(data) == OK)
	for pair in [["standalone-graphics/graphics", "graphic"], ["standalone-audio/sound", "sounds"], ["standalone-audio/music", "music"]]:
		var source := ProjectSettings.globalize_path("res://../packs/" + pair[0])
		var copied := OriginalGameInstaller._copy_tree(source, data.path_join(pair[1] + "/reticulating-splines"))
		assert(copied.ok, copied.error)
	AppPaths.use_executable_folder(executable_folder, true)
	assert(AppPaths.is_portable() and AppPaths.root() == data)
	assert(not FileAccess.file_exists(AppSettingsStore.default_path()))
	assert(FirstStartSetup.should_open(AppSettingsStore.default_path(), data))
	assert(FirstStartSetup.set_pending(AppSettingsStore.default_path(), true) == OK)
	assert(FirstStartSetup.should_open(AppSettingsStore.default_path(), data), "An interrupted setup resumes")
	var config := ConfigFile.new()
	assert(config.load(AppSettingsStore.default_path()) == OK)
	config.set_value("privacy", "share_singleplayer_activity", false)
	config.set_value("updates", "check_periodically", false)
	assert(config.save(AppSettingsStore.default_path()) == OK)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as CityApplication
	# The bundled-only profile has no demo city or imported original files.
	root.add_child(main)
	await process_frame
	await process_frame
	assert(main.asset_state.assets_ready)
	assert(not main.asset_state.data_pack.is_loaded())
	assert(main.preferences.data_pack_folder.is_empty())
	assert(main.asset_state.asset_source.import_revision == ImportedPackRevision.NOT_IMPORTED)
	assert(main.audio_controller.sound_pack.import_revision == ImportedPackRevision.NOT_IMPORTED)
	assert(main.audio_controller.music_pack.import_revision == ImportedPackRevision.NOT_IMPORTED)
	assert(main.assets.stale_pack_kinds().is_empty())
	assert(not main.pack_update_dialog.visible, "Fresh RS startup must not open Update imported packs")
	# Exported interactive startup calls this same entry after initialization.
	main.assets.show_first_start_setup()
	var wizard := main.assets.first_start_setup
	assert(wizard.visible and not main.assets.original_import_prompt.visible)
	var languages := wizard._header.get_child(-1) as OptionButton
	languages.item_selected.emit(AppLocalization.codes().find("de"))
	await process_frame
	assert(TranslationServer.get_locale() == "de")
	wizard._default_button.pressed.emit()
	await process_frame
	await process_frame
	assert(main.assets.first_start_setup == null and main.main_menu.visible and main.document_state.city == null)
	assert(not main.reference_import_dialog.visible and not main.pack_update_dialog.visible)
	assert(main.preferences.data_pack_folder.is_empty() and main.asset_state.assets_ready)
	assert(not FirstStartSetup.should_open(main.preferences.settings_path, data))
	assert(AppSettingsStore.load_values(main.preferences.settings_path).ui_language == "de")
	# An explicit source that has gone missing must still offer repair.
	main.preferences.data_pack_folder = data.path_join("pack/sc2000/missing/data/pack.json")
	assert(main.assets.stale_pack_kinds() == PackedStringArray(["data"]))
	main.assets.prompt_for_stale_packs()
	assert(main.pack_update_dialog.visible)
	main.pack_update_dialog.get_cancel_button().pressed.emit()
	await process_frame
	main.preferences.data_pack_folder = ""
	OS.set_environment("OPENSC2K_DATA_PACK", data.path_join("missing-override"))
	assert(main.assets.stale_pack_kinds() == PackedStringArray(["data"]))
	OS.set_environment("OPENSC2K_DATA_PACK", "")
	# A damaged legacy automatic import also remains a repair case.
	assert(DirAccess.make_dir_recursive_absolute(DataPack.default_folder()) == OK)
	var manifest := FileAccess.open(DataPack.default_folder().path_join("pack.json"), FileAccess.WRITE)
	manifest.store_string("{}")
	manifest.close()
	assert(main.assets.stale_pack_kinds() == PackedStringArray(["data"]))
	await _test_wizard_import(main, executable_folder.path_join("source"))
	main.queue_free()
	await process_frame
	await process_frame
	for key in overrides:
		OS.set_environment(key, overrides[key])
	AppPaths._root = previous_root
	AppPaths._portable = previous_portable
	AppPaths._error = previous_error
	print("PASS: first-start direct play, retry, automatic import and activation, and existing profile repair")
	quit()


func _test_wizard_import(main: CityApplication, source: String) -> void:
	assert(DirAccess.make_dir_recursive_absolute(source) == OK)
	var sound := FileAccess.open(source.path_join("500.wav"), FileAccess.WRITE)
	sound.store_buffer(Sc2ImportAudio.pcm_wave(PackedByteArray([128, 130, 128, 125]), 11025, 1, 8).bytes)
	sound.close()
	var graphics_before := main.asset_state.asset_source
	var music_before := main.audio_controller.music_pack
	main.assets.show_first_start_setup()
	var wizard := main.assets.first_start_setup
	wizard._go_to_source()
	wizard.select_source(source.path_join("missing"))
	await _wait_for(wizard, FirstStartSetup.Step.SOURCE)
	assert(not wizard._source_error.is_empty())
	assert(main.asset_state.asset_source == graphics_before and main.audio_controller.music_pack == music_before)
	var original := OS.get_environment("RS_FIRST_START_ORIGINAL_FIXTURE")
	wizard.select_source(source if original.is_empty() else original)
	await _wait_for(wizard, FirstStartSetup.Step.READY)
	wizard._default_button.pressed.emit()
	await _wait_for(wizard, FirstStartSetup.Step.RESULT)
	var result := wizard.import_result
	assert(result.ok and FileAccess.file_exists(result.sound))
	assert(main.preferences.sound_pack_folder == result.sound and main.audio_controller.sound_pack.files.has(500))
	if original.is_empty():
		assert(wizard.active_packs == PackedStringArray(["sound"]))
		assert(result.failures.has("data") and result.failures.has("graphics") and result.failures.has("music"))
		assert(main.asset_state.asset_source == graphics_before and main.audio_controller.music_pack == music_before)
	else:
		assert(wizard.active_packs == PackedStringArray(["data", "graphics", "sound", "music"]), result.summary())
		assert(main.preferences.graphics_folder == result.graphics and main.preferences.data_pack_folder == result.data)
		assert(main.preferences.music_pack_folder == result.music)
		print("PASS: all four kinds activated from the original Windows fixture")
	wizard._default_button.pressed.emit()
	await process_frame
	assert(main.assets.first_start_setup == null and main.main_menu.visible and main.document_state.city == null)
	var saved := AppSettingsStore.load_values(main.preferences.settings_path)
	assert(saved.sound_pack_folder == result.sound)
	assert(not FirstStartSetup.should_open(main.preferences.settings_path, AppPaths.root()))


func _wait_for(wizard: FirstStartSetup, target: FirstStartSetup.Step) -> void:
	var deadline := Time.get_ticks_msec() + 60000
	while wizard.step != target:
		assert(Time.get_ticks_msec() < deadline, "Setup stopped on %s" % wizard.step)
		await process_frame
