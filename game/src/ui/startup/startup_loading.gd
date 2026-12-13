extends CanvasLayer
## Show launch progress before loading the main scene and preparing city graphics.

const MAIN_SCENE := "res://main.tscn"
var overlay: ProgressOverlay
var logo: TextureRect
var progress_panel: PanelContainer
var _graphics_load


func _ready() -> void:
	# Separate portable installations and disposable test profiles can coexist.
	# Reserve the profile before settings, pack workers or the main scene start.
	if OS.has_feature("windows") and OS.has_feature("template"):
		if not NativePlatform.claim_player_profile(AppPaths.root()):
			print_verbose("startup_skipped=profile_unavailable")
			get_tree().quit()
			return

	get_window().title = "Reticulating Splines"
	overlay = preload("res://src/ui/shared/progress_overlay.tscn").instantiate()
	add_child(overlay)
	overlay.theme = AppUiTheme.build("dark")
	# Cover the scene while it is instantiated, with a fully opaque startup surface.
	overlay.get_node("Shade").color = Color("292d33")
	logo = TextureRect.new()
	logo.texture = preload("res://assets/branding/reticulating-splines-logo.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(logo)
	overlay.title_label.hide()
	overlay.detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# The standard overlay centers the entire panel. Here the logo is centered,
	# and its progress panel has an independent position immediately below it.
	progress_panel = overlay.get_node("Center/Panel")
	progress_panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	progress_panel.reparent(overlay)
	# Autowrapped text can briefly report a tall minimum before receiving its width.
	progress_panel.minimum_size_changed.connect(progress_panel.reset_size)
	progress_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	progress_panel.grow_horizontal = Control.GROW_DIRECTION_END
	progress_panel.grow_vertical = Control.GROW_DIRECTION_END
	overlay.get_node("Center").hide()
	overlay.resized.connect(_layout_startup)
	overlay.show_progress("Reticulating Splines", "Loading…", 0.0)
	_layout_startup()
	await get_tree().process_frame
	await get_tree().process_frame
	# Present the bar before catalogs, scene construction and asset setup can block.
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
	var settings := ConfigFile.new()
	settings.load(AppPaths.path("settings.cfg"))
	# Start the independent pack decoder after the first visible frame. The main
	# scene's GDScript and UI resources still load synchronously on this thread.
	_graphics_load = load("res://src/assets/graphics_source_load.gd").new()
	if _graphics_load.start_startup(str(settings.get_value("graphics", "source", "auto")),
			AppPaths.loaded_path(str(settings.get_value("graphics", "folder", "")))) != OK:
		_graphics_load = null
	AppLocalization.select(str(settings.get_value("general", "ui_language", AppLocalization.DEFAULT)))
	await _load_application()


func _layout_startup() -> void:
	if logo == null:
		return
	var viewport_size := get_viewport().get_visible_rect().size
	var texture_size := logo.texture.get_size()
	var scale_factor := minf(viewport_size.x * 0.3 / texture_size.x, viewport_size.y * 0.3 / texture_size.y)
	logo.size = texture_size * scale_factor
	logo.position = (viewport_size - logo.size) * 0.5
	progress_panel.custom_minimum_size = Vector2(logo.size.x, 0.0)
	progress_panel.size = Vector2(logo.size.x, 0.0)
	progress_panel.position = Vector2(logo.position.x, logo.position.y + logo.size.y + 16.0)


func _load_application() -> void:
	# Load the GDScript dependency graph on the main thread. The threaded
	# resource loader can stall in the GDScript cache on cold starts.
	var scene := ResourceLoader.load(MAIN_SCENE) as PackedScene
	if scene == null:
		_failed(tr("Cannot load the application."))
		return
	overlay.show_progress("Reticulating Splines", "Loading…", 0.3)
	var application := scene.instantiate()
	application.set("startup_progress", overlay)
	application.get("assets").adopt_startup_load(_graphics_load)
	_graphics_load = null
	application.connect("startup_finished", _startup_finished, CONNECT_ONE_SHOT)
	get_tree().root.add_child(application)
	get_tree().current_scene = application


func _startup_finished() -> void:
	print_verbose("startup_ms=%d" % Time.get_ticks_msec())
	queue_free()


func _failed(message: String) -> void:
	overlay.show_progress("Reticulating Splines", message, 0.0)


func _exit_tree() -> void:
	if _graphics_load != null:
		_graphics_load.finish()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		get_tree().quit()
