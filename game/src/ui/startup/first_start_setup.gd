class_name FirstStartSetup
extends Window
## The first-run flow owns its choice of categories and shares the normal pack importer.

signal language_selected(code: String)
signal finished

enum Step { WELCOME, SOURCE, CHECKING, READY, IMPORT, RESULT }

const LOGO := preload("res://assets/branding/reticulating-splines-logo.png")
# Rendered from a synthetic city using the bundled Reticulating Splines tiles.
const CITY := preload("res://assets/branding/first-start-city.webp")
const KINDS := {"data": "Game data", "graphics": "Graphics", "music": "Music", "sound": "Sounds"}
const ACCENT := Color("#d9f87b")
const MUTED := Color("#b7c3ca")
const WARNING := Color("#f1cf8f")

var language := AppLocalization.DEFAULT
var play_ready := true
var activate_packs: Callable
var browser: FileDialog
var step := Step.WELCOME
var import_result: Sc2MediaImportResult
var active_packs := PackedStringArray()

var _source: Sc2ImportSource
var _source_name := ""
var _source_error := ""
var _activation_notes := PackedStringArray()
var _phase := ""
var _worker: Thread
var _hero: Control
var _header: HBoxContainer
var _body: VBoxContainer
var _footer: HFlowContainer
var _scroll: ScrollContainer
var _rows: Dictionary[String, Label] = {}
var _default_button: Button
var _import_caption: Label


static func should_open(path: String, data_root: String) -> bool:
	var config := ConfigFile.new()
	if config.load(path) == OK:
		return bool(config.get_value("data", "first_start_pending", false))
	return OriginalImportPrompt.first_start(path, data_root)


static func set_pending(path: String, pending: bool) -> Error:
	var config := ConfigFile.new()
	var error := config.load(path)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		return error
	error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if error != OK:
		return error
	config.set_value("data", "first_start_pending", pending)
	return config.save(path)


func _ready() -> void:
	hide()
	title = "Reticulating Splines"
	exclusive = true
	wrap_controls = false
	theme = AppUiTheme.current()
	close_requested.connect(_back)
	files_dropped.connect(_drop)
	get_tree().root.files_dropped.connect(_drop)
	get_tree().root.size_changed.connect(_fit)
	set_process(false)
	_build()
	_show_step()


func open() -> void:
	popup_centered(_fit())
	_focus_default.call_deferred()


func _fit() -> Vector2i:
	var available := get_tree().root.get_visible_rect().size
	var fitted := Vector2i(minf(1120, available.x * 0.94), minf(620, available.y * 0.86))
	_hero.visible = fitted.x >= 715 and fitted.y >= 365
	if visible:
		size = fitted
		position = Vector2i((available - Vector2(fitted)) * 0.5)
	return fitted


func _build() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", _surface(Color("#252d33"), Color("#515d65"), 0))
	add_child(panel)
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 0)
	panel.add_child(split)
	_hero = Control.new()
	_hero.custom_minimum_size.x = 244
	_hero.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hero.size_flags_stretch_ratio = 0.38
	_hero.clip_contents = true
	split.add_child(_hero)
	var backdrop := TextureRect.new()
	backdrop.texture = CITY
	backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	backdrop.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	backdrop.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hero.add_child(backdrop)
	var logo := TextureRect.new()
	logo.texture = LOGO
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	logo.anchor_left = 0.08
	logo.anchor_right = 0.92
	logo.offset_top = 25
	logo.offset_bottom = 156
	_hero.add_child(logo)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_stretch_ratio = 0.62
	for side in ["top", "bottom", "left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	split.add_child(margin)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 10)
	margin.add_child(page)
	_header = HBoxContainer.new()
	page.add_child(_header)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.follow_focus = true
	page.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 9)
	_scroll.add_child(_body)
	_footer = HFlowContainer.new()
	_footer.add_theme_constant_override("h_separation", 9)
	page.add_child(_footer)

	browser = FileDialog.new()
	browser.mode_overrides_title = false
	browser.title = "Select SimCity 2000 game files"
	browser.access = FileDialog.ACCESS_FILESYSTEM
	browser.file_mode = FileDialog.FILE_MODE_OPEN_ANY
	browser.display_mode = FileDialog.DISPLAY_LIST
	browser.set_customization_flag_enabled(FileDialog.CUSTOMIZATION_FAVORITES, false)
	browser.set_customization_flag_enabled(FileDialog.CUSTOMIZATION_RECENT, false)
	browser.use_native_dialog = OS.has_feature("android")
	browser.exclusive = true
	browser.theme = AppUiTheme.file_dialog()
	browser.file_selected.connect(select_source)
	browser.dir_selected.connect(select_source)
	add_child(browser)


func _show_step() -> void:
	for container in [_header, _body, _footer]:
		for child in container.get_children():
			container.remove_child(child)
			child.queue_free()
	_rows.clear()
	_default_button = null
	_scroll.scroll_vertical = 0
	var marker := _label(tr("First launch"), 14, ACCENT)
	marker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header.add_child(marker)
	if step == Step.WELCOME:
		_build_welcome()
	else:
		var stages := [tr("Source"), tr("Import"), tr("Result")]
		var current := 2 if step == Step.RESULT else (1 if step == Step.IMPORT else 0)
		for index in stages.size():
			if index != 0:
				_header.add_child(_inline_label("›", 13, MUTED))
			_header.add_child(_inline_label(stages[index], 13, ACCENT if index == current else MUTED))
		match step:
			Step.SOURCE, Step.CHECKING: _build_source()
			Step.READY: _build_ready()
			Step.IMPORT: _build_import()
			Step.RESULT: _build_result()
	_focus_default.call_deferred()


func _build_welcome() -> void:
	_header.add_child(_inline_label(tr("Language"), 13, MUTED))
	var languages := OptionButton.new()
	for code in AppLocalization.codes():
		languages.add_item(AppLocalization.LANGUAGES[code])
	languages.select(AppLocalization.codes().find(language))
	languages.item_selected.connect(func(index: int) -> void:
		language = AppLocalization.codes()[index]
		language_selected.emit(language)
		_show_step.call_deferred())
	_header.add_child(languages)
	_body.alignment = BoxContainer.ALIGNMENT_CENTER
	_heading(tr("Welcome to your city"), tr("How would you like to start Reticulating Splines?"))
	var direct := _choice("▶", tr("Play now"), tr("Go to the main menu with the included RS packs."), _finish, true)
	direct.disabled = not play_ready
	var import_button := _choice("↓", tr("Import SimCity 2000"), tr("Use packs from your own game installation."), _go_to_source)
	_default_button = direct if play_ready else import_button
	if not play_ready:
		_body.add_child(_label(tr("The included game packs could not be loaded."), 14, WARNING))
	_body.add_child(_label(tr("You can also import game files later under Settings → Data."), 14, MUTED))


func _build_source() -> void:
	_body.alignment = BoxContainer.ALIGNMENT_BEGIN
	var heading := tr("Choose another source") if not _source_error.is_empty() else tr("Import SimCity 2000")
	_heading(heading, tr("Choose installed or extracted SimCity 2000 game files."))
	if not _source_error.is_empty():
		var warning := _card(_body, Color("#482f33"), Color("#986066"))
		warning.add_child(_label(_source_error, 15, Color("#ffe4e1")))
	if step == Step.CHECKING:
		_body.add_child(_label(tr("Checking game files…"), 15, MUTED))
		_progress()
		return
	var drop := _card(_body)
	var pickup := tr("Choose a game folder or file") if OS.has_feature("mobile") else tr("Drop a game folder or file here")
	var prompt := _label(pickup, 16, Color.WHITE)
	prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	drop.add_child(prompt)
	_default_button = _button(drop, tr("Browse…"), _browse)
	_default_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_add_back_and_play()


func _build_ready() -> void:
	_heading(tr("Source detected"), tr("The game files are ready to import."))
	var source := _card(_body)
	var source_row := HBoxContainer.new()
	source.add_child(source_row)
	var identity := VBoxContainer.new()
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	source_row.add_child(identity)
	var filename := _label(_source_name, 17, Color.WHITE)
	identity.add_child(filename)
	identity.add_child(_label(AppLocalization.message(_source.platform), 14, MUTED))
	_button(source_row, tr("Change"), _go_to_source)
	_body.add_child(_label(tr("Packs to import"), 14, MUTED))
	var grid := GridContainer.new()
	grid.columns = 2 if _hero.visible else 1
	grid.add_theme_constant_override("h_separation", 7)
	grid.add_theme_constant_override("v_separation", 6)
	_body.add_child(grid)
	for kind in KINDS:
		var card := _card(grid)
		(card.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_child(_label("✓  " + tr(KINDS[kind]), 14, ACCENT))
	_body.add_child(_label(tr("Imported packs are activated. You can switch packs later in Settings → Data."), 14, MUTED))
	_button(_footer, tr("Back"), _back)
	_spacer(_footer)
	_default_button = _button(_footer, tr("Import"), start_import, true)


func _build_import() -> void:
	_import_caption = _heading(tr("Importing game packs"), tr("The game files are being prepared for Reticulating Splines."))
	_progress()
	for kind in KINDS:
		_status(kind, tr("Preparing…") if _phase == kind else tr("Waiting"), MUTED)


func _build_result() -> void:
	var partial := active_packs.size() < KINDS.size() or import_result.partial
	_heading(tr("Import partially complete") if partial else tr("Import complete."),
		tr("Available packs are ready to use. Check the details for any missing files.") if partial else tr("Your imported packs are ready to use."))
	for kind in KINDS:
		if kind in active_packs:
			_status(kind, tr("Imported and active"), ACCENT)
		elif not str(import_result.get(kind)).is_empty():
			_status(kind, tr("Saved but not activated"), WARNING)
		else:
			_status(kind, tr("Current source kept"), WARNING)
	var details := PackedStringArray()
	for item in import_result.warnings + _activation_notes:
		details.append(AppLocalization.message(item))
	for kind in import_result.failures:
		details.append("%s — %s" % [tr(KINDS[kind]), AppLocalization.message(import_result.failures[kind])])
	if not details.is_empty():
		var text := _label("\n".join(details), 13, MUTED)
		text.hide()
		_button(_body, tr("Details"), func() -> void: text.visible = not text.visible)
		_body.add_child(text)
	_button(_footer, tr("Choose another source"), _go_to_source)
	_spacer(_footer)
	_default_button = _button(_footer, tr("To main menu"), _finish, true)


func _card(parent: Container, fill := Color("#20292e"), border := Color("#4c5a62")) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _surface(fill, border, 9))
	parent.add_child(panel)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	panel.add_child(rows)
	return rows


func _status(kind: String, text: String, color: Color) -> void:
	var card := _card(_body)
	var row := HBoxContainer.new()
	card.add_child(row)
	var name := _label(tr(KINDS[kind]), 14, Color.WHITE)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name)
	_rows[kind] = _label(text, 14, color)
	_rows[kind].horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_rows[kind].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows[kind].size_flags_stretch_ratio = 2.0
	row.add_child(_rows[kind])


func _choice(icon: String, title_text: String, description: String, action: Callable, primary := false) -> Button:
	var button := _button(_body, "", action)
	button.custom_minimum_size.y = 76
	button.accessibility_name = title_text
	button.accessibility_description = description
	var base := Color("#38482e") if primary else Color("#20292e")
	var border := ACCENT if primary else Color("#536169")
	button.add_theme_stylebox_override("normal", _surface(base, border, 12))
	button.add_theme_stylebox_override("hover", _surface(base.lightened(0.09), border, 12))
	var layout := HBoxContainer.new()
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.offset_left = 14
	layout.offset_right = -14
	layout.add_theme_constant_override("separation", 12)
	button.add_child(layout)
	var glyph := _inline_label(icon, 22, ACCENT)
	glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	layout.add_child(glyph)
	var copy := VBoxContainer.new()
	copy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	copy.alignment = BoxContainer.ALIGNMENT_CENTER
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.add_child(copy)
	copy.add_child(_label(title_text, 18, Color.WHITE))
	copy.add_child(_label(description, 14, MUTED))
	return button


func _heading(title_text: String, caption: String) -> Label:
	var heading := _label(title_text, 32, Color.WHITE)
	heading.theme_type_variation = &"SectionHeading"
	_body.add_child(heading)
	var detail := _label(caption, 15, MUTED)
	_body.add_child(detail)
	return detail


func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _inline_label(text: String, font_size: int, color: Color) -> Label:
	var label := _label(text, font_size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	return label


func _surface(fill: Color, border: Color, padding: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(7)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		style.set_content_margin(side, padding)
	return style


func _button(container: Container, text: String, action: Callable, primary := false) -> Button:
	var button := Button.new()
	button.text = text
	button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	button.custom_minimum_size.y = 40
	if primary:
		button.theme_type_variation = &"PrimaryButton"
	button.pressed.connect(action)
	container.add_child(button)
	return button


func _spacer(container: Container) -> void:
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(gap)


func _progress() -> void:
	var progress := ProgressBar.new()
	progress.indeterminate = true
	progress.show_percentage = false
	progress.custom_minimum_size.y = 7
	_body.add_child(progress)


func _add_back_and_play() -> void:
	_button(_footer, tr("Back"), _back)
	_spacer(_footer)
	if play_ready:
		_button(_footer, tr("Play with RS packs"), _finish)


func _browse() -> void:
	for label: Label in browser.get_vbox().find_children("*", "Label", true, false):
		var key := str(label.get_meta("setup_source", label.text))
		if key in ["Directories & Files:", "Path:", "File:", "Filter:"]:
			label.set_meta("setup_source", key)
			label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			label.text = tr(key)
	browser.popup_centered_ratio(0.82)


func _focus_default() -> void:
	if visible and is_instance_valid(_default_button):
		_default_button.grab_focus()


func _go_to_source() -> void:
	_source = null
	_source_error = ""
	step = Step.SOURCE
	_show_step()


func _drop(paths: PackedStringArray) -> void:
	if visible and not browser.visible and not paths.is_empty() and step in [Step.SOURCE, Step.READY]:
		select_source(paths[0])


func select_source(path: String) -> void:
	if _worker != null or step not in [Step.SOURCE, Step.READY]:
		return
	_source_name = path.trim_suffix("/").get_file()
	_source_error = ""
	step = Step.CHECKING
	_show_step()
	_start_job(Sc2ImportSource.scan.bind(path))


func start_import() -> void:
	if step != Step.READY or _source == null:
		return
	step = Step.IMPORT
	_phase = ""
	_show_step()
	_start_job(Sc2MediaImporter.import_source.bind(
		_source, PackLibrary.import_root(), PackedStringArray(Sc2MediaImporter.CATEGORIES), _queue_phase))


func _start_job(task: Callable) -> void:
	_worker = Thread.new()
	if _worker.start(task) != OK:
		_worker = null
		_fail(tr("The import could not start. Try again."))
		return
	set_process(true)


func _queue_phase(kind: String) -> void:
	_update_phase.call_deferred(kind)


func _update_phase(kind: String) -> void:
	if step != Step.IMPORT:
		return
	if _rows.has(_phase):
		_rows[_phase].text = tr("Checked")
	_phase = kind
	_rows[kind].text = tr("Preparing…")


func _process(_delta: float) -> void:
	if _worker == null or _worker.is_alive():
		return
	var result: Variant = _worker.wait_to_finish()
	_worker = null
	set_process(false)
	if step == Step.CHECKING:
		_source = result as Sc2ImportSource
		if _source == null or not _source.error.is_empty() or _source.resources.is_empty():
			_fail(tr("Choose an installed game folder or extracted files from SimCity 2000."))
		else:
			step = Step.READY
			_show_step()
		return
	import_result = result as Sc2MediaImportResult
	_source = null
	if import_result == null or not import_result.ok:
		var message := tr("The selected source could not be imported.")
		if import_result != null and not import_result.error.is_empty():
			message += "\n" + AppLocalization.message(import_result.error)
		_fail(message)
		return
	_phase = ""
	_import_caption.text = tr("Activating imported packs…")
	await get_tree().process_frame
	var activation: Dictionary = activate_packs.call(import_result)
	active_packs = activation.active
	_activation_notes = activation.notes
	step = Step.RESULT
	_show_step()


func _fail(message: String) -> void:
	_source = null
	_source_error = message
	step = Step.SOURCE
	_show_step()


func _unhandled_input(event: InputEvent) -> void:
	if visible and not browser.visible and event.is_action_pressed("ui_cancel"):
		_back()
		set_input_as_handled()


func _back() -> void:
	match step:
		Step.WELCOME: _finish()
		Step.SOURCE, Step.READY:
			_source = null
			step = Step.WELCOME
			_show_step()
		Step.RESULT: _finish()


func _finish() -> void:
	hide()
	finished.emit()


func _exit_tree() -> void:
	if _worker != null and _worker.is_started():
		_worker.wait_to_finish()
