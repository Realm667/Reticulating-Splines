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
	"utilities": preload("res://src/ui/city_windows/icons/achievements/utilities.svg"),
	"mayor": preload("res://src/ui/city_windows/icons/achievements/mayor.svg"),
	"recovery": preload("res://src/ui/city_windows/icons/reports/construction.svg"),
	"expansion": preload("res://src/multiplayer/icons/land_buy.svg"),
	"centres": preload("res://src/ui/city_windows/icons/reports/city.svg"),
	"rail_hub": preload("res://src/ui/city_windows/icons/reports/transit.svg"),
	"education": preload("res://src/ui/shell/icons/education.svg"),
	"clean_air": preload("res://src/ui/city_windows/icons/achievements/clean_air.svg"),
	"jubilee": preload("res://src/multiplayer/icons/crown.svg"),
	"compact": preload("res://src/ui/city_windows/icons/achievements/compact.svg"),
	"infill_growth": preload("res://src/ui/city_windows/icons/achievements/infill_growth.svg"),
	"park_ratio": preload("res://src/ui/city_windows/icons/achievements/park_ratio.svg"),
	"skyline": preload("res://src/ui/city_windows/icons/achievements/skyline.svg"),
	"rezoning": preload("res://src/ui/city_windows/icons/achievements/rezoning.svg"),
	"downtown": preload("res://src/ui/city_windows/icons/achievements/downtown.svg"),
	"hill_city": preload("res://src/ui/city_windows/icons/achievements/hill_city.svg"),
	"island": preload("res://src/ui/city_windows/icons/achievements/island.svg"),
	"promenade": preload("res://src/ui/city_windows/icons/achievements/promenade.svg"),
	"gap_fill": preload("res://src/ui/city_windows/icons/achievements/gap_fill.svg"),
	"bus_city": preload("res://src/ui/city_windows/icons/achievements/bus_city.svg"),
	"metro_loop": preload("res://src/ui/city_windows/icons/achievements/metro_loop.svg"),
	"transfer": preload("res://src/ui/city_windows/icons/achievements/transfer.svg"),
	"bridges": preload("res://src/ui/city_windows/icons/achievements/bridges.svg"),
	"freer_roads": preload("res://src/ui/city_windows/icons/achievements/freer_roads.svg"),
	"highway": preload("res://src/ui/city_windows/icons/achievements/highway.svg"),
	"quay": preload("res://src/ui/city_windows/icons/achievements/quay.svg"),
	"tunnel": preload("res://src/ui/city_windows/icons/achievements/tunnel.svg"),
	"detour": preload("res://src/ui/city_windows/icons/achievements/detour.svg"),
	"renewables": preload("res://src/ui/city_windows/icons/achievements/renewables.svg"),
	"power_reserve": preload("res://src/ui/city_windows/icons/achievements/power_reserve.svg"),
	"treatment": preload("res://src/ui/city_windows/icons/achievements/treatment.svg"),
	"uphill_water": preload("res://src/ui/city_windows/icons/achievements/uphill_water.svg"),
	"green_link": preload("res://src/ui/city_windows/icons/achievements/green_link.svg"),
	"forest": preload("res://src/ui/city_windows/icons/achievements/forest.svg"),
	"shore_air": preload("res://src/ui/city_windows/icons/achievements/shore_air.svg"),
	"plant_switch": preload("res://src/ui/city_windows/icons/achievements/plant_switch.svg"),
	"park_access": preload("res://src/ui/city_windows/icons/achievements/park_access.svg"),
	"desalination": preload("res://src/ui/city_windows/icons/achievements/desalination.svg"),
	"reserves": preload("res://src/ui/city_windows/icons/achievements/reserves.svg"),
	"tax_base": preload("res://src/ui/city_windows/icons/achievements/tax_base.svg"),
	"stable_taxes": preload("res://src/ui/city_windows/icons/achievements/stable_taxes.svg"),
	"jobs": preload("res://src/ui/city_windows/icons/achievements/jobs.svg"),
	"diverse_industry": preload("res://src/ui/city_windows/icons/achievements/diverse_industry.svg"),
	"long_life": preload("res://src/ui/city_windows/icons/achievements/long_life.svg"),
	"hospitals": preload("res://src/ui/city_windows/icons/achievements/hospitals.svg"),
	"fire_cover": preload("res://src/ui/city_windows/icons/achievements/fire_cover.svg"),
	"scenarios": preload("res://src/ui/city_windows/icons/achievements/scenarios.svg"),
	"reconnect": preload("res://src/ui/city_windows/icons/achievements/reconnect.svg"),
	"region_links": preload("res://src/ui/city_windows/icons/achievements/region_links.svg"),
	"region_surplus": preload("res://src/ui/city_windows/icons/achievements/region_surplus.svg"),
	"landmarks": preload("res://src/ui/city_windows/icons/achievements/landmarks.svg"),
	"launch": preload("res://src/ui/city_windows/icons/achievements/launch.svg"),
	"region_mix": preload("res://src/ui/city_windows/icons/achievements/region_mix.svg"),
	"historic_hall": preload("res://src/ui/city_windows/icons/achievements/historic_hall.svg"),
	"classic_revival": preload("res://src/ui/city_windows/icons/achievements/classic_revival.svg"),
	"fire_response": preload("res://src/ui/city_windows/icons/achievements/fire_response.svg"),
	"airport": preload("res://src/ui/city_windows/icons/reports/aerospace.svg"),
	"electronics": preload("res://src/ui/city_windows/icons/reports/electronics.svg"),
	"lower_crime": preload("res://src/ui/city_windows/icons/reports/police.svg"),
}
const GROWTH_ICONS := [
	preload("res://src/ui/city_windows/icons/achievements/growth_1k.svg"),
	preload("res://src/ui/city_windows/icons/achievements/growth_10k.svg"),
	preload("res://src/ui/city_windows/icons/achievements/growth_50k.svg"),
	preload("res://src/ui/city_windows/icons/achievements/growth_100k.svg"),
]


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


static func seal(id: String, diameter: int, awarded: bool, paper := false, monochrome := false, stage := -1, green := false) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(diameter, diameter)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var theme := AppUiTheme.current()
	var box := StyleBoxFlat.new()
	box.bg_color = Color("#e4ca9e") if paper else (Color("#5b4525") if awarded else Color("#68727c26"))
	box.border_color = Color("#7b3830") if paper else (Color("#d9ae67") if awarded else theme.get_color("font_color", "Label").darkened(0.48))
	if green:
		box.bg_color = Color("#213523")
		box.border_color = Color("#85b971")
	box.set_border_width_all(2 if diameter >= 44 else 1)
	box.set_corner_radius_all(diameter / 2)
	box.set_content_margin_all(diameter * 0.22)
	panel.add_theme_stylebox_override("panel", box)
	var icon := TextureRect.new()
	icon.texture = GROWTH_ICONS[stage] if id == "growth" and stage >= 0 else ICONS[id]
	if monochrome or green:
		icon.texture = NewspaperPage.grayscale(icon.texture)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.modulate = Color("#873d30") if paper else (Color("#f6cc83") if awarded else Color("#c1cbd0"))
	if monochrome:
		icon.modulate = Color("#eeeeee")
	if green:
		icon.modulate = Color("#b5ed9b")
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(icon)
	return panel
