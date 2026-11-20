class_name CityAchievementPresentation
extends RefCounted
## Shared names, dates and seals for the register, notification and chronicle.

@warning_ignore_start("integer_division")

const NAMES := {
	"growth": "A Growing City", "budget": "Sound Finances", "debt": "Debt Free",
	"utilities": "Fully Connected", "mayor": "Congratulations, Mayor", "recovery": "Rebuilt",
	"expansion": "Beyond the City Limits", "centres": "One City, Two Centres",
	"rail_hub": "Rail Hub", "education": "City of Learning", "clean_air": "Clean Air", "jubilee": "Silver City Jubilee",
}
const RULES := {
	"growth": "Reach 1,000, 10,000, 50,000 or 100,000 residents for the first time.",
	"budget": "Close three consecutive game years with a budget surplus.",
	"debt": "Repay the last outstanding bond in your city.",
	"utilities": "For twelve consecutive months, supply at least 95% of power consumers and 95% of water consumers in a city area with at least 5,000 residents.",
	"mayor": "Build the Mayor’s House for the first time.",
	"recovery": "After a disaster damages buildings, restore both the built-up area and population from before the disaster.",
	"expansion": "Purchase your first additional city area.",
	"centres": "Reach at least 5,000 residents in each of two city areas you own.",
	"rail_hub": "Connect three railway stations to one rail network with a connection to a neighboring city.",
	"education": "Finish three consecutive years with at least 10,000 residents and an education index of 110 or higher in one city area.",
	"clean_air": "Reduce annual air pollution in one city area by at least 25% from its first recorded baseline, with at least the same population.",
	"jubilee": "Complete 25 game years since the city was founded.",
}
const ICONS := {
	"growth": preload("res://src/ui/city_windows/icons/reports/population.svg"),
	"budget": preload("res://src/ui/city_windows/icons/budget_history.svg"),
	"debt": preload("res://src/multiplayer/icons/funds.svg"),
	"utilities": preload("res://src/ui/city_windows/icons/reports/power.svg"),
	"mayor": preload("res://src/ui/shell/icons/rewards.svg"),
	"recovery": preload("res://src/ui/city_windows/icons/reports/construction.svg"),
	"expansion": preload("res://src/multiplayer/icons/land_buy.svg"),
	"centres": preload("res://src/ui/city_windows/icons/reports/city.svg"),
	"rail_hub": preload("res://src/ui/city_windows/icons/reports/transit.svg"),
	"education": preload("res://src/ui/shell/icons/education.svg"),
	"clean_air": preload("res://src/ui/city_windows/icons/reports/pollution.svg"),
	"jubilee": preload("res://src/multiplayer/icons/crown.svg"),
}


static func label(key: String) -> String:
	return TranslationServer.translate(NAMES[key] if NAMES.has(key) else CityAchievementGoals.DETAILS[key][0])


static func rule(key: String) -> String:
	return TranslationServer.translate(RULES[key] if RULES.has(key) else CityAchievementGoals.DETAILS[key][1])


static func date(founding_year: int, day: int) -> String:
	if day < 0:
		return TranslationServer.translate("Already fulfilled")
	var month := day % CityCalendar.DAYS_PER_YEAR / CityCalendar.DAYS_PER_MONTH
	return TranslationServer.translate("%s %d") % [TranslationServer.translate(BudgetReport.MONTHS[month]),
		founding_year + day / CityCalendar.DAYS_PER_YEAR]


static func population_goal(stage: int) -> String:
	return TranslationServer.translate("%s residents") % MultiplayerScoreboard.number(CityAchievementLedger.POPULATION_GOALS[stage])


static func seal(id: String, diameter: int, awarded: bool, paper := false, monochrome := false) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(diameter, diameter)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var theme := AppUiTheme.current()
	var box := StyleBoxFlat.new()
	box.bg_color = Color("#e4ca9e") if paper else (Color("#5b4525") if awarded else Color("#68727c26"))
	box.border_color = Color("#7b3830") if paper else (Color("#d9ae67") if awarded else theme.get_color("font_color", "Label").darkened(0.48))
	box.set_border_width_all(2 if diameter >= 44 else 1)
	box.set_corner_radius_all(diameter / 2)
	box.set_content_margin_all(diameter * 0.22)
	panel.add_theme_stylebox_override("panel", box)
	var icon := TextureRect.new()
	if ICONS.has(id):
		icon.texture = ICONS[id]
	else:
		var index := CityAchievementGoals.IDS.find(id) - NAMES.size()
		icon.texture = ICONS[["growth", "rail_hub", "clean_air", "budget", "jubilee"][index / 10]]
	if monochrome:
		icon.texture = NewspaperPage.grayscale(icon.texture)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.modulate = Color("#873d30") if paper else (Color("#f6cc83") if awarded else Color("#c1cbd0"))
	if monochrome:
		icon.modulate = Color("#eeeeee")
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(icon)
	return panel
