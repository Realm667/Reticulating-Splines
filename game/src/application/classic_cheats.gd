class_name ApplicationClassicCheats
extends RefCounted
## Classic codes entered explicitly in the local console.

const Disasters = preload("res://src/simulation/disasters/disaster_start_phase.gd")
const JACKPOTS: PackedStringArray = ["imacheat", "buddamus", "torg", "porntipsguzzardo", "pirntopsguzzardo"]
const CODES: PackedStringArray = [
	"cass", "fund", "imacheat", "buddamus", "torg", "porntipsguzzardo", "pirntopsguzzardo",
	"pirn", "topsguzzardo", "ardo", "damn", "darn", "heck", "priscilla", "oivaizmir",
	"gilmartin", "noah", "moses", "mrsoleary", "gomorrah", "uspa87419", "vaudeville",
]

var app: CityApplication
var _document: Sc2File
var _jackpot := false
var _mac_prefix := false
var _bond: ConfirmationDialog
var _effect: ClassicEasterEgg


func _init(application: CityApplication) -> void:
	app = application


func allowed() -> bool:
	return ClassicCheatActions.allowed(app.document_state.current_document, app.coop.session, app.coop.mirrored)


func attach_console(commands: ConsoleCommands) -> void:
	commands.register("cheat", "cheat <code>", _command)


func process() -> void:
	if _document != app.document_state.current_document or not allowed():
		_document = app.document_state.current_document
		_jackpot = false
		_mac_prefix = false
		if is_instance_valid(_bond):
			_bond.queue_free()
			_bond = null
		if is_instance_valid(_effect):
			_effect.queue_free()
			_effect = null


func _command(words: PackedStringArray) -> String:
	if words.is_empty():
		return tr("Run a single-player cheat: cheat <code>.") + "\n" + ", ".join(CODES)
	if words.size() != 1:
		return tr("Run a single-player cheat: cheat <code>.")
	var code := words[0].to_lower()
	var in_editor := app.scurk_editor != null and app.scurk_editor.visible
	var in_menu := app.main_menu != null and app.main_menu.visible
	var ok := not in_menu and (not in_editor or code == "vaudeville") and execute(code)
	return (tr("Cheat activated: %s") if ok else tr("Cheat unavailable: %s")) % code


func _feedback(code: String, ok: bool) -> void:
	var message := (tr("Cheat activated: %s") if ok else tr("Cheat unavailable: %s")) % code
	if app.city_status_bar != null:
		app.city_status_bar.show_notice(message, true)


func execute(raw_code: String) -> bool:
	process()
	if not allowed() or app.document_state.city == null:
		return false
	var code := raw_code.strip_edges().to_lower()
	var city := app.document_state.city
	var engine := app.simulation_state.simulation_engine
	if code in JACKPOTS or (code == "topsguzzardo" and _mac_prefix):
		if not app.debug.debug_unlock_everything().ok or not app.debug.debug_add_funds(500000).ok:
			return false
		_jackpot = true
		_mac_prefix = false
		return true
	match code:
		"pirn":
			_mac_prefix = true
			return true
		"ardo":
			return _jackpot and app.debug.debug_add_funds(500000).ok
		"cass":
			if not app.debug.debug_add_funds(250).ok:
				return false
			if engine != null and not city.no_disasters_enabled() and engine.random.next_u15() % 100 < 15:
				app.debug.debug_start_disaster(Disasters.DISASTER_FIRESTORM)
			return true
		"fund":
			return _offer_bond()
		"priscilla", "oivaizmir":
			if app.debug_overlay == null:
				return false
			if not app.debug_overlay.is_open:
				app.debug_overlay.toggle()
			return true
		"gilmartin":
			return app.debug.debug_offer_military_base().ok
		"noah":
			return engine != null and app.debug.debug_start_disaster(Disasters.DISASTER_MASS_FLOODS).ok
		"mrsoleary":
			return engine != null and app.debug.debug_start_disaster(Disasters.DISASTER_FIRESTORM).ok
		"gomorrah":
			return engine != null and app.debug.debug_start_disaster(Disasters.DISASTER_MELTDOWN).ok
		"moses":
			return (engine != null and engine.active_disaster_type in [Disasters.DISASTER_FLOOD, Disasters.DISASTER_MASS_FLOODS]
				and app.debug.debug_end_disaster().ok)
		"damn", "darn", "heck":
			if ClassicCheatActions.churches(city) == 0:
				return false
			app.tool_state.last_edit_command = null
			if engine != null:
				engine.refresh_city_status()
			app.map_render.refresh_map(true)
			app.interface.refresh_details()
			return true
		"uspa87419", "vaudeville":
			return _show_easter_egg(code == "vaudeville")
	return false


func _offer_bond() -> bool:
	if is_instance_valid(_bond):
		return false
	var expected := app.document_state.current_document
	_bond = ConfirmationDialog.new()
	_bond.theme = AppUiTheme.current()
	_bond.title = tr("Bond")
	_bond.dialog_text = tr("Issue a $10,000 bond at %d%%?") % 25
	_bond.exclusive = true
	_bond.min_size = Vector2i(450, 150)
	app.add_child(_bond)
	_bond.confirmed.connect(func() -> void:
		var ok := confirm_bond(expected)
		_feedback("fund", ok)
		_bond.queue_free()
		_bond = null)
	_bond.canceled.connect(func() -> void:
		_bond.queue_free()
		_bond = null)
	_bond.popup_centered()
	return true


func confirm_bond(expected: Sc2File) -> bool:
	# Recheck after the modal answer; a session or another city may have opened.
	if not allowed() or expected != app.document_state.current_document:
		return false
	var ok := ClassicCheatActions.issue_expensive_bond(app.document_state.city)
	if ok:
		app.interface.refresh_details()
	return ok


func _show_easter_egg(dancing: bool) -> bool:
	var texture: Texture2D
	if dancing:
		var archive := app.asset_state.large_sprites
		if archive == null or app.asset_state.palette == null:
			return false
		var entry := archive.find_sprite(ScurkSpriteIds.LARGE_FIRST + BuildingTileIds.LAUNCH_ARCOLOGY)
		if entry == null:
			return false
		var rendered := entry.create_image(app.asset_state.palette)
		if not rendered.ok:
			return false
		texture = ImageTexture.create_from_image(rendered.image)
	if is_instance_valid(_effect):
		_effect.queue_free()
	_effect = ClassicEasterEgg.new()
	_effect.arcology = texture
	var expected := app.document_state.current_document
	_effect.permitted = func() -> bool: return allowed() and app.document_state.current_document == expected
	app.add_child(_effect)
	return true
