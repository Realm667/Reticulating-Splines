extends SceneTree
## A loaded city restores the SCURK tile sets that its sc2kfix XFIX chunk lists.

const AppFixture = preload("res://tests/support/app_fixture.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main := (load("res://main.tscn") as PackedScene).instantiate() as CityApplication
	AppFixture.configure(main)
	root.add_child(main)
	await process_frame
	assert(main.asset_state.assets_ready)
	var document := Sc2File.load_path(GeneratedCityFixture.path(128))
	# Keep a legacy one-byte run in a complete classic city, including after a rebuild of XFIX.
	var buildings := document.find_chunk("XBLD")
	var legacy := PackedByteArray([0x80, buildings.decoded_payload[0]])
	legacy.append_array(MaxisRle.encode(buildings.decoded_payload.slice(1)))
	buildings.stored_payload = legacy
	var payload := '{"map":{"tilesets":["C:\\\\Games\\\\SC2K\\\\SCURKART\\\\BigBen.mif"]}}'.to_utf8_buffer()
	payload.append(0)
	var chunk := Sc2Chunk.new()
	chunk.chunk_id = "XFIX"
	chunk.decoded_payload = payload
	chunk.is_dirty = true
	document.chunks.append(chunk)
	document.rebuild_chunk_cache()
	var path := OS.get_user_data_dir().path_join("xfix_tile_set_city.sc2")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(document.serialize().data)
	file.close()

	main.city_files._load_city_unchecked(path)
	assert(main.document_state.city != null)
	var reopened := main.document_state.current_document.find_chunk("XBLD")
	assert(reopened.stored_payload == legacy and reopened.decoded_payload == buildings.decoded_payload)
	assert(main.asset_state.active_scurk_name == "BIGBEN.MIF", main.asset_state.active_scurk_name)
	assert(main.asset_state.large_sprites != main.asset_state.base_large_sprites)
	assert(main.status_label.text.contains("Loaded 1 of 1 sc2kfix tile sets."), main.status_label.text)

	assert(main.asset_state.palette.colors[0xea] == Color.BLACK, "A Windows tile set keeps the Windows palette")

	# an sc2kfix tile set adds its DOS colours, and the original sprites under it keep those entries black
	var tagged := FileAccess.get_file_as_bytes(main.asset_state.reference_root.path_join("SCURKART/BIGBEN.MIF"))
	tagged.encode_u32(20, "00W_".to_ascii_buffer().decode_u32(0))
	var tagged_path := OS.get_user_data_dir().path_join("sc2kfix_tagged.mif")
	file = FileAccess.open(tagged_path, FileAccess.WRITE)
	file.store_buffer(tagged)
	file.close()
	main.scurk_workspace.load_tile_set(tagged_path)
	assert(main.asset_state.palette.colors[0xea] == Color8(104, 53, 0), "An sc2kfix tile set adds the DOS colours")
	assert(main.asset_state.large_sprites.find_sprite(1249) != main.asset_state.base_large_sprites.find_sprite(1249))
	main.scurk_workspace.restore_original_tile_set()
	assert(main.asset_state.palette.colors[0xea] == Color.BLACK and main.asset_state.active_scurk_tile_sets.is_empty())
	DirAccess.remove_absolute(tagged_path)

	# a DOS tile set loads with the DOS colours
	var dos_path := main.asset_state.reference_root.path_join("../SimCity2000-DOS/SCURKART/BIGBEN.TIL")

	if FileAccess.file_exists(dos_path):
		main.scurk_workspace.load_tile_set(dos_path)
		assert(main.asset_state.active_scurk_name == "BIGBEN.TIL" and main.asset_state.palette.colors[0xea] != Color.BLACK)
		main.scurk_workspace.restore_original_tile_set()

	# Mixed lists keep their order and original payload, even after a local replacement.
	var broken := OS.get_user_data_dir().path_join("broken.mif")
	file = FileAccess.open(broken, FileAccess.WRITE)
	file.store_buffer(PackedByteArray([1, 2, 3]))
	file.close()
	var mixed := JSON.stringify({"map": {"tilesets": ["missing.mif", "BIGBEN.MIF", broken]}, "extra": 7}).to_utf8_buffer()
	mixed.append(0)
	assert(chunk.set_decoded_payload(mixed))
	file = FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(document.serialize().data)
	file.close()
	main.city_files._load_city_unchecked(path)
	var recovery := main.city_dialogs.tile_recovery
	assert(recovery.visible and recovery.missing.item_count == 2)
	assert(recovery.missing.get_item_metadata(1) == 2)
	assert(main.asset_state.active_scurk_tile_sets.size() == 1)
	var valid := main.asset_state.reference_root.path_join("SCURKART/BIGBEN.MIF")
	recovery.replace_requested.emit(0, broken, true)
	assert(recovery.missing.item_count == 2)
	recovery.remember.button_pressed = true
	recovery.confirmed.emit()
	assert(recovery.picker.visible)
	recovery.picker.hide()
	recovery.picker.file_selected.emit(valid)
	assert(recovery.missing.item_count == 1 and recovery.missing.get_item_metadata(0) == 2)
	recovery.replace_requested.emit(2, valid, false)
	assert(not recovery.visible and main.asset_state.active_scurk_tile_sets.size() == 3)
	main.city_files._load_city_unchecked(path)
	assert(recovery.missing.item_count == 1 and main.asset_state.active_scurk_tile_sets.size() == 2)
	recovery.hide()
	main.scurk_workspace.request_original_tile_set()
	assert(recovery.visible and recovery.resetting)
	recovery.remember.button_pressed = true
	recovery.confirmed.emit()
	main.city_files._load_city_unchecked(path)
	assert(not recovery.visible and main.asset_state.active_scurk_tile_sets.is_empty())
	assert(main.document_state.current_document.find_chunk("XFIX").decoded_payload == mixed)
	main.scurk_workspace.request_original_tile_set()
	recovery.custom_action.emit(&"saved")
	assert(recovery.visible and recovery.missing.item_count == 2)
	recovery.hide()
	assert(main.asset_state.active_scurk_name == "BIGBEN.MIF")
	main.city_files._load_city_unchecked(GeneratedCityFixture.path(128))
	DirAccess.remove_absolute(broken)
	assert(main.asset_state.active_scurk_name.is_empty(), "A city without XFIX keeps the original tile set")
	DirAccess.remove_absolute(path)
	main.queue_free()
	await process_frame
	print("PASS: sc2kfix XFIX tile sets load with their city")
	quit()
