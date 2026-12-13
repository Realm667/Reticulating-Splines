class_name CityOpenDialog
extends FileDialog
## Preserve Godot's file navigation and add a read-only city preview beside it.

signal entry_renamed(previous: String, path: String)
signal entry_trashed(path: String)

var assets: LoadedAssetState
var preview_panel: PanelContainer
var preview_image: TextureRect
var preview_name: Label
var preview_status: Label
var preview_details: Label
var displayed_details: Dictionary = {}
var selected_path := ""
var displayed_path := ""
var displayed_image: Image
var job: CityPreviewJob
var _job_path := ""
var _requested_msec := 0
var _body: BoxContainer
var sources: TabBar
var cloud_panel: CloudPanel
var _local_controls: Array[Control] = []
var save_list: CitySaveList
var favorites: CityFavorites
var _pending_upload := ""
var _upload_busy := false
var _trash_confirmation: ConfirmationDialog
var _trash_path := ""
var _new_folder_button: Button
var _name_dialog: ConfirmationDialog
var _entry_name: LineEdit
var _name_error: Label
var _name_parent := ""
var _rename_path := ""
var _rename_extension := ""
var _fit_pending := true
var scenario_mode := false


func _ready() -> void:
	use_native_dialog = false
	wrap_controls = false
	mode_overrides_title = false
	title = "Open City"
	display_mode = FileDialog.DISPLAY_LIST
	set_customization_flag_enabled(FileDialog.CUSTOMIZATION_FAVORITES, false)
	set_customization_flag_enabled(FileDialog.CUSTOMIZATION_RECENT, false)
	favorites = CityFavorites.new()
	save_list = CitySaveList.new()
	save_list.configure(self)
	save_list.bind_favorites(favorites)
	save_list.upload_requested.connect(_upload_city)
	save_list.can_modify = _can_modify_entry
	save_list.trash_requested.connect(_confirm_trash)
	save_list.rename_requested.connect(_begin_rename)
	window_input.connect(_gamepad_input)
	_add_folder_button()
	_translate_navigation.call_deferred()
	var navigation: HSplitContainer
	for child in get_vbox().get_children():
		if child is HSplitContainer:
			navigation = child
			break
	if navigation == null:
		_build_sources()
		return
	var index := navigation.get_index()
	_body = BoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 16)
	get_vbox().add_child(_body)
	get_vbox().move_child(_body, index)
	navigation.reparent(_body)
	navigation.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	navigation.size_flags_stretch_ratio = 7.0
	preview_panel = PanelContainer.new()
	preview_panel.name = "CityPreview"
	preview_panel.theme_type_variation = &"InformationPanel"
	preview_panel.custom_minimum_size.x = 240
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_panel.size_flags_stretch_ratio = 3.0
	_body.add_child(preview_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	preview_panel.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 8)
	scroll.add_child(rows)
	var heading := Label.new()
	heading.text = "City preview"
	heading.theme_type_variation = &"SectionHeading"
	rows.add_child(heading)
	preview_image = TextureRect.new()
	preview_image.name = "Image"
	preview_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview_image.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	preview_image.custom_minimum_size.y = 120
	preview_image.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_child(preview_image)
	preview_name = Label.new()
	preview_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	preview_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	preview_name.theme_type_variation = &"SectionHeading"
	rows.add_child(preview_name)
	preview_details = Label.new()
	preview_details.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	preview_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(preview_details)
	preview_status = Label.new()
	preview_status.text = "Select a city to preview."
	preview_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	preview_status.theme_type_variation = &"HelpLabel"
	rows.add_child(preview_status)
	visibility_changed.connect(_visibility_changed)
	get_parent().get_viewport().size_changed.connect(_layout_preview)
	get_parent().get_viewport().size_changed.connect(_fit_bounds)
	size_changed.connect(func() -> void: _fit_pending = true)
	get_vbox().minimum_size_changed.connect(func() -> void: _fit_pending = true)
	_build_sources()
	_fit_bounds()


func focus_gamepad_list() -> void:
	if visible and is_instance_valid(save_list) and save_list.is_visible_in_tree():
		save_list.grab_focus()


func _gamepad_input(event: InputEvent) -> void:
	var button := event as InputEventJoypadButton
	if button == null or not button.pressed or save_list == null or not save_list.is_visible_in_tree():
		return
	if button.button_index == JOY_BUTTON_B:
		set_input_as_handled()
		get_cancel_button().pressed.emit()
		return
	if button.button_index not in [JOY_BUTTON_A, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN]:
		return
	var focus := gui_get_focus_owner()
	if focus != save_list and focus != null and not (focus is LineEdit or focus == save_list.native_list):
		return
	var root_item := save_list.get_root()
	if root_item == null or root_item.get_first_child() == null:
		return
	set_input_as_handled()
	save_list.grab_focus()
	var selected := save_list.get_selected()
	if selected == null:
		root_item.get_first_child().select(0)
	elif button.button_index == JOY_BUTTON_A:
		save_list.item_activated.emit()
	else:
		var next := selected.get_next_visible() if button.button_index == JOY_BUTTON_DPAD_DOWN else selected.get_prev_visible()
		if next != null and next != root_item:
			next.select(0)
	save_list._selected()
	save_list.ensure_cursor_is_visible()


func _build_sources() -> void:
	for child in get_vbox().get_children():
		if child is Control:
			_local_controls.append(child)
	sources = TabBar.new()
	sources.add_tab("Local saves")
	sources.add_tab("Cloud saves")
	sources.custom_minimum_size.y = 44
	sources.tab_alignment = TabBar.ALIGNMENT_LEFT
	sources.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sources.tab_changed.connect(select_source)
	get_vbox().add_child(sources)
	get_vbox().move_child(sources, 0)
	cloud_panel = CloudPanel.new()
	cloud_panel.configure_browser()
	cloud_panel.bind_favorites(favorites)
	get_vbox().add_child(cloud_panel)
	cloud_panel.close_requested.connect(hide)
	cloud_panel.downloaded.connect(func(path: String) -> void:
		hide()
		file_selected.emit(path))
	select_source(0)


func bind_cloud(service: Node) -> void:
	cloud_panel.bind(service)
	service.changed.connect(_resume_upload)
	if save_list != null:
		save_list.bind_cloud(service)


func select_source(index: int) -> void:
	if sources == null:
		return
	if scenario_mode:
		index = 0
	sources.set_current_tab(index)
	for control in _local_controls:
		control.visible = index == 0
	cloud_panel.visible = index == 1
	get_ok_button().visible = index == 0
	get_cancel_button().text = "Cancel" if index == 0 else "Close"
	if index == 1 and cloud_panel.sync != null:
		if job != null:
			job.cancel()
		cloud_panel.open()
	_fit_pending = true


func set_scenario_mode(enabled: bool) -> void:
	scenario_mode = enabled
	select_source(0)
	sources.visible = not enabled
	save_list.set_scenario_mode(enabled)
	if _new_folder_button != null:
		_new_folder_button.visible = not enabled


func _fit_bounds() -> void:
	var viewport := get_parent().get_viewport()
	var area := Vector2i(viewport.get_visible_rect().size)
	if viewport is Window:
		area = Vector2i(Vector2(viewport.size) / maxf(viewport.content_scale_factor, 0.001))
	max_size = Vector2i(maxi(1, area.x - 24), maxi(1, area.y - 48))
	if size.x > max_size.x or size.y > max_size.y:
		size = size.min(max_size)
	_fit_pending = true


func _fit_content() -> void:
	# Bound the body independently of dynamic previews and Cloud page minima.
	# Let the page's ScrollContainer handle overflow instead of growing the window.
	var panel := get_theme_stylebox("panel", "AcceptDialog")
	var footer := get_ok_button().get_parent_control()
	var margin := Vector2(panel.get_content_margin(SIDE_LEFT), panel.get_content_margin(SIDE_TOP))
	var end_margin := Vector2(panel.get_content_margin(SIDE_RIGHT), panel.get_content_margin(SIDE_BOTTOM)
		+ footer.get_combined_minimum_size().y + get_theme_constant("buttons_separation", "AcceptDialog"))
	get_vbox().position = margin
	get_vbox().size = (Vector2(size) / maxf(content_scale_factor, 0.001) - margin - end_margin).max(Vector2.ONE)


func _layout_preview() -> void:
	if preview_panel != null:
		# The containing viewport is independent of this dialog's minimum size.
		# Basing the minimum on the resulting dialog width feeds size changes
		# back into FileDialog's wrapping and the saved-window bounds clamp.
		_body.vertical = get_parent().get_viewport().get_visible_rect().size.x * 0.8 < 760
		preview_panel.custom_minimum_size = Vector2(0 if _body.vertical else 240,
			160 if _body.vertical else 0)
		preview_panel.size_flags_vertical = Control.SIZE_FILL if _body.vertical else Control.SIZE_EXPAND_FILL
		preview_panel.size_flags_stretch_ratio = 1.0 if _body.vertical else 3.0
		preview_image.custom_minimum_size.y = 80 if _body.vertical else 120


func _visibility_changed() -> void:
	selected_path = ""
	if not visible and job != null:
		job.cancel()
	if not visible and cloud_panel != null:
		cloud_panel.clear_secrets()
	if visible:
		favorites.reload()
		display_mode = FileDialog.DISPLAY_LIST
		_translate_navigation.call_deferred()
		_layout_preview()
		_fit_bounds()
	else:
		_pending_upload = ""
		_trash_path = ""
		_name_parent = ""
		_rename_path = ""


func _process(_delta: float) -> void:
	if visible and _fit_pending:
		_fit_pending = false
		_fit_content()
	if preview_panel == null:
		return
	if visible and job != null and _job_path == selected_path and not job.cancelled():
		var details := job.details()
		if details != displayed_details:
			displayed_details = details
			_update_details()
	if job != null and job.finished():
		job.join()
		if visible and _job_path == selected_path and not job.cancelled():
			displayed_details = job.details()
			_update_details()
			displayed_path = _job_path
			displayed_image = job.image
			preview_image.texture = ImageTexture.create_from_image(job.image) if job.image != null else null
			preview_status.text = ("Saved city preview" if job.saved_preview else "City overview") if job.image != null else "Preview unavailable. You can still open this city."
		job = null
	if not visible:
		return
	if cloud_panel != null and cloud_panel.visible:
		return
	if _new_folder_button != null:
		_new_folder_button.disabled = assets != null and CityFileStore.is_reference_path(current_dir, assets.reference_root)
	var path := current_path
	if path != selected_path:
		selected_path = path
		_requested_msec = Time.get_ticks_msec()
		displayed_image = null
		displayed_path = ""
		preview_image.texture = null
		displayed_details = {}
		preview_details.text = ""
		preview_name.text = path.get_file().get_basename() if _is_city(path) else ""
		preview_status.text = "Preparing city preview…" if _is_city(path) else "Select a city to preview."
		if job != null:
			job.cancel()
	if job == null and selected_path != displayed_path and Time.get_ticks_msec() - _requested_msec >= 250 and _is_city(selected_path):
		job = CityPreviewJob.for_assets(assets) if assets != null else CityPreviewJob.new()
		job.path = selected_path
		_job_path = selected_path
		job.start()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and preview_details != null:
		_update_details()
		_translate_navigation.call_deferred()


func _translate_navigation() -> void:
	# Engine-owned labels do not all use the game's central TranslationServer.
	for label in get_vbox().find_children("*", "Label", true, false):
		if label.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED and label.text in ["Directories & Files:", "Path:", "File:", "Filter:"]:
			label.set_meta("city_library_source", label.text)
		if label.has_meta("city_library_source"):
			label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			label.text = tr(str(label.get_meta("city_library_source")))
	if _new_folder_button != null:
		_new_folder_button.tooltip_text = tr("New folder")


func _upload_city(path: String) -> void:
	if _upload_busy or cloud_panel.sync == null:
		return
	if cloud_panel.sync.snapshot().get("account", {}).is_empty():
		_pending_upload = path
		select_source(1)
		return
	_upload_busy = true
	var result: Dictionary = await cloud_panel.sync.upload_local_file(path)
	_upload_busy = false
	if not is_instance_valid(self) or not visible:
		return
	cloud_panel.notice.text = tr("Waiting to upload") if result.ok else tr(CloudPanel.error_message(str(result.get("error", ""))))
	cloud_panel.notice.show()
	select_source(1)


func _resume_upload() -> void:
	if not visible or _pending_upload.is_empty() or cloud_panel.sync == null or cloud_panel.sync.snapshot().get("account", {}).is_empty():
		return
	var path := _pending_upload
	_pending_upload = ""
	_upload_city.call_deferred(path)


func _add_folder_button() -> void:
	if save_list.native_list == null:
		return
	var file_column := save_list.native_list.get_parent()
	var toolbar := file_column.get_child(0) as HBoxContainer
	if toolbar == null:
		return
	var hidden_icon := get_theme_icon(&"toggle_hidden", get_class())
	for item in toolbar.get_children():
		if not item is Button or item.icon != hidden_icon:
			continue
		_new_folder_button = Button.new()
		_new_folder_button.icon = get_theme_icon(&"create_folder", get_class())
		_new_folder_button.expand_icon = true
		_new_folder_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_new_folder_button.tooltip_text = tr("New folder")
		_new_folder_button.pressed.connect(_begin_create_folder)
		toolbar.add_child(_new_folder_button)
		toolbar.move_child(_new_folder_button, item.get_index())
		var fit_square := func() -> void:
			var side: float = item.get_combined_minimum_size().y
			_new_folder_button.custom_minimum_size = Vector2(side, side)
		item.theme_changed.connect(fit_square)
		fit_square.call()
		return


func _allows_file_management(path: String) -> bool:
	return DirAccess.dir_exists_absolute(path) \
		and (assets == null or not CityFileStore.is_reference_path(path, assets.reference_root))


func _can_modify_entry(path: String) -> bool:
	var directory := DirAccess.dir_exists_absolute(path)
	return not scenario_mode and path.get_base_dir() == current_dir.simplify_path() \
		and _allows_file_management(current_dir) \
		and (directory or (path.get_extension().to_lower() != "scn" and _is_city(path))) \
		and (assets == null or not CityFileStore.is_reference_path(path, assets.reference_root)) \
		and (not directory or assets == null or not CityFileStore.is_reference_path(assets.reference_root, path))


func _begin_create_folder() -> void:
	if visible and not scenario_mode and sources.current_tab == 0 and _allows_file_management(current_dir):
		_show_name_dialog("")


func _begin_rename(path: String) -> void:
	if visible and sources.current_tab == 0 and _can_modify_entry(path):
		_show_name_dialog(path)


func _show_name_dialog(path: String) -> void:
	if _name_dialog == null:
		_name_dialog = ConfirmationDialog.new()
		add_child(_name_dialog)
		_name_dialog.transient = true
		_name_dialog.exclusive = true
		_name_dialog.dialog_hide_on_ok = false
		var fields := VBoxContainer.new()
		_name_dialog.add_child(fields)
		_entry_name = LineEdit.new()
		_entry_name.custom_minimum_size.x = 300
		fields.add_child(_entry_name)
		_name_dialog.register_text_enter(_entry_name)
		_name_error = Label.new()
		_name_error.theme_type_variation = &"ErrorLabel"
		_name_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		fields.add_child(_name_error)
		_name_dialog.confirmed.connect(_apply_entry_name)
		_name_dialog.canceled.connect(_name_dialog.hide)
		_entry_name.text_changed.connect(func(_text: String) -> void: _name_error.hide())
	_name_parent = current_dir.simplify_path()
	_rename_path = path
	_rename_extension = path.get_extension() if not path.is_empty() and not DirAccess.dir_exists_absolute(path) else ""
	var previous_name := path.get_file()
	_name_dialog.theme = theme
	_name_dialog.title = tr("New folder") if path.is_empty() else tr("Rename")
	_name_dialog.ok_button_text = tr("Create folder") if path.is_empty() else tr("Rename")
	_name_dialog.get_ok_button().disabled = false
	_name_dialog.cancel_button_text = tr("Cancel")
	_entry_name.text = previous_name if _rename_extension.is_empty() else previous_name.get_basename()
	_name_error.hide()
	_name_dialog.popup_centered()
	_entry_name.grab_focus()
	_entry_name.select_all()


func _apply_entry_name() -> void:
	if not visible or scenario_mode or sources.current_tab != 0 or current_dir.simplify_path() != _name_parent \
			or not _allows_file_management(_name_parent) or (not _rename_path.is_empty() and not _can_modify_entry(_rename_path)):
		_name_dialog.hide()
		return
	var name := _entry_name.text.strip_edges()
	if name.is_empty() or name in [".", ".."] or not name.is_valid_filename() or name.ends_with("."):
		_show_name_error("Enter a valid name.")
		return
	if not _rename_extension.is_empty() and name.get_extension().nocasecmp_to(_rename_extension) != 0:
		name += "." + _rename_extension
	var path := _name_parent.path_join(name)
	if path == _rename_path:
		_name_dialog.hide()
		return
	var case_only := OS.has_feature("windows") and path.nocasecmp_to(_rename_path) == 0
	if not case_only and (FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)):
		_show_name_error("That name is already in use.")
		return
	var result := DirAccess.make_dir_absolute(path) if _rename_path.is_empty() else DirAccess.rename_absolute(_rename_path, path)
	if result != OK:
		_show_name_error("Could not create the folder." if _rename_path.is_empty() else "Could not rename the item.")
		return
	if not _rename_path.is_empty():
		var sync := cloud_panel.sync as CloudSync
		if sync != null and not sync.relocate_local_paths(_rename_path, path):
			if DirAccess.rename_absolute(path, _rename_path) == OK:
				_show_name_error("Could not keep the Cloud link. The name was not changed.")
				return
			_show_name_error("The item was renamed, but its Cloud link could not be updated.")
			_name_dialog.get_ok_button().disabled = true
		favorites.move_local(_rename_path, path)
		entry_renamed.emit(_rename_path, path)
		if current_path.simplify_path() == _rename_path:
			current_file = path.get_file()
	if not _name_error.visible:
		_name_dialog.hide()
	invalidate()


func _show_name_error(message: String) -> void:
	_name_error.text = tr(message)
	_name_error.show()
	_entry_name.grab_focus()


func _confirm_trash(path: String) -> void:
	if not visible or sources.current_tab != 0 or not _can_modify_entry(path):
		return
	if not is_instance_valid(_trash_confirmation):
		_trash_confirmation = ConfirmationDialog.new()
		add_child(_trash_confirmation)
		_trash_confirmation.transient = true
		_trash_confirmation.exclusive = true
		_trash_confirmation.confirmed.connect(_trash_city)
		_trash_confirmation.canceled.connect(func() -> void: _trash_path = "")
	_trash_path = path
	_trash_confirmation.theme = theme
	_trash_confirmation.title = tr("Move to trash")
	_trash_confirmation.ok_button_text = tr("Move to trash")
	_trash_confirmation.cancel_button_text = tr("Cancel")
	var message := "Move the folder “%s” and all its contents to the trash?" if DirAccess.dir_exists_absolute(path) \
		else "Move the local save file “%s” to the trash?"
	_trash_confirmation.get_label().autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_trash_confirmation.dialog_text = tr(message) % path.get_file()
	_trash_confirmation.popup_centered(Vector2i(440, 0))
	_trash_confirmation.get_cancel_button().grab_focus()


func _trash_city() -> void:
	var path := _trash_path
	_trash_path = ""
	if not visible or sources.current_tab != 0 or not _can_modify_entry(path):
		invalidate()
		return
	if OS.move_to_trash(path) != OK:
		var error := AcceptDialog.new()
		add_child(error)
		error.transient = true
		error.exclusive = true
		error.theme = theme
		error.title = tr("Move to trash")
		error.dialog_text = tr("Could not move “%s” to the trash.") % path.get_file()
		error.confirmed.connect(error.queue_free)
		error.close_requested.connect(error.queue_free)
		error.popup_centered.call_deferred()
		return
	if current_path.simplify_path() == path:
		current_file = ""
	entry_trashed.emit(path)
	invalidate()


func _update_details() -> void:
	var info := displayed_details
	if info.is_empty():
		preview_details.text = ""
		return
	if not str(info.get("city_name", "")).is_empty():
		preview_name.text = info.city_name
	var lines := PackedStringArray()
	if info.multiplayer:
		var mode := ""
		match info.get("mode", "unknown"):
			"coop":
				mode = tr("Co-op")
			"shared":
				mode = tr("Competitive Shared")
			"region":
				mode = tr("Competitive Region")
		lines.append(tr("Multiplayer") + (" · " + mode if not mode.is_empty() else ""))
	else:
		lines.append(tr("Single-player city"))
	lines.append(tr("Terrain: %d × %d tiles") % [info.map_size, info.map_size])
	if info.has("year"):
		lines.append(tr("Year: %d") % info.year)
	if info.has("population"):
		lines.append(tr("Population: %s") % DisplayNumberFormat.format(info.population))
	if info.has("funds"):
		lines.append(tr("City funds: %s") % ("$" + DisplayNumberFormat.format(info.funds)))
	if info.has("bank_debt"):
		lines.append(tr("Bank debt: %s") % ("$" + DisplayNumberFormat.format(info.bank_debt)))
	if info.has("players"):
		lines.append(tr("Saved players: %d") % info.players)
	if info.get("separate_finances", false):
		lines.append(tr("Player finances are not shown in this preview."))
	preview_details.text = "\n".join(lines)


func image_for_path(path: String) -> Image:
	return displayed_image if displayed_path == path else null


static func _is_city(path: String) -> bool:
	return path.get_extension().to_lower() in ["sc2", "sc2x", "scn", "cty"] and FileAccess.file_exists(path)


func _exit_tree() -> void:
	if job != null:
		job.cancel()
		job.join()
