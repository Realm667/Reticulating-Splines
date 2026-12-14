class_name AppPreferences
extends RefCounted
# ApplicationSettings loads and saves these preferences. Keys match
# AppSettingsStore; settings_path selects the file.

const SettingsStore = preload("res://src/ui/settings/app_settings_store.gd")

var soundtrack_folder := ""
var toolbar_sounds := true
var city_sounds: int = WaveSoundGate.CitySounds.DEFAULT
var city_ambience_enabled := true
var city_ambience_volume := 0.55
var sound_pack_folder := ""
var music_pack_folder := ""
var cities_folder := ""
var mods_folder := ""
var data_pack_folder := ""
var city_renderer := "gpu"
var ui_theme := "dark"
var city_transition := "fog"
var map_background := "classic"
var ui_language := AppLocalization.DEFAULT
var ui_scale := AppUiScale.DEFAULT
var translucent_menus := true
var region_backdrops := true
var planning_hints := false
var dark_underground := true
# the sc2kfix corrections of the original sprites (Sc2kfixSpriteFixes)
var sprite_corrections := false
# the art of a loaded HD graphics pack shows
var hd_graphics := true
# autosaves of the last ten minutes in the temporary folder (ApplicationAutosave)
var recent_autosaves := true
var share_singleplayer_activity := true
var default_mayor_name := "Mayor"
var use_classic_zoom_graphics := false
var overview_graphics := 0
var zoom_graphics: Array[int] = SettingsStore.normalize_zoom_graphics(SettingsStore.DEFAULT_ZOOM_GRAPHICS)
var background_audio := false
var shuffle_music := false
# a SoundFontCatalog choice, and the file of the custom choice
var music_soundfont := SoundFontCatalog.DEFAULT
var music_soundfont_path := ""
var settings_path := SettingsStore.default_path()
var music_volume := 0.8
var effects_volume := 0.8
var fullscreen := false
var window_resolution := Vector2i.ZERO
var exact_ui_scale := false
var graphics_source := "auto"
var graphics_folder := ""
# the pack.json of an HD sprite pack, or empty for the original sprites
var hd_pack_folder := ""
var check_for_updates := false
var control_bindings := ControlBindings.defaults()
var update_last_check := 0
var update_skipped_version := ""
var update_checked_at := 0
var update_error := ""
var debug_mode := false
var visual_enhancements := VisualEnhancementOptions.normalize({})
var building_mix := BuildingVariants.normalize({})


func save_options(include_ui_scale := true) -> SettingsStore.SaveOptions:
	var options := SettingsStore.SaveOptions.new()
	options.visual_enhancements = visual_enhancements
	options.building_mix = building_mix
	options.graphics_source = graphics_source
	options.graphics_folder = graphics_folder
	options.soundtrack_folder = soundtrack_folder
	options.city_renderer = city_renderer
	options.background_audio = background_audio
	options.use_classic_zoom_graphics = use_classic_zoom_graphics
	options.zoom_graphics = zoom_graphics
	options.toolbar_sounds = toolbar_sounds
	options.city_sounds = city_sounds
	options.city_ambience_enabled = city_ambience_enabled
	options.city_ambience_volume = city_ambience_volume
	options.sound_pack_folder = sound_pack_folder
	options.music_pack_folder = music_pack_folder
	options.shuffle_music = shuffle_music
	options.music_soundfont = music_soundfont
	options.music_soundfont_path = music_soundfont_path
	options.default_mayor_name = default_mayor_name
	options.overview_graphics = overview_graphics
	options.window_resolution = window_resolution
	options.exact_ui_scale = exact_ui_scale
	options.ui_theme = ui_theme
	options.city_transition = city_transition
	options.map_background = map_background
	options.ui_language = ui_language
	options.dark_underground = dark_underground
	options.sprite_corrections = sprite_corrections
	options.hd_graphics = hd_graphics
	options.recent_autosaves = recent_autosaves
	options.share_singleplayer_activity = share_singleplayer_activity
	options.translucent_menus = translucent_menus
	options.region_backdrops = region_backdrops
	options.planning_hints = planning_hints
	options.check_for_updates = check_for_updates
	options.cities_folder = cities_folder
	options.mods_folder = mods_folder
	options.data_pack_folder = data_pack_folder
	options.hd_pack_folder = hd_pack_folder
	options.control_bindings = control_bindings

	if include_ui_scale:
		options.ui_scale = ui_scale

	return options


func effective_zoom_graphics() -> Array[int]:
	var large: Array[int] = [2, 2, 2, 2, 2, 2]
	return zoom_graphics if use_classic_zoom_graphics else large


func effective_overview_graphics() -> int:
	return overview_graphics if use_classic_zoom_graphics else 2
