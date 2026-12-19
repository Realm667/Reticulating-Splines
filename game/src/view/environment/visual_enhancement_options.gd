class_name VisualEnhancementOptions
extends RefCounted
## Local presentation preferences. No value is written to a city document.

const FIELDS := [
	["abandoned_enabled", "Weathered variants for abandoned buildings", "bool", true],
	["abandoned_share", "Share of converted buildings", "number", 0.5, 0.0, 1.0, 0.01],
	["tree_growth_enabled", "Tree growth", "bool", false],
	["artwork_color_enabled", "Natural artwork colors", "bool", false],
	["artwork_color_strength", "Artwork color reduction", "number", 0.5, 0.0, 1.0, 0.05],
	["map_strata_enabled", "Sediment layers at map edges", "bool", true],
	["water_depth_enabled", "Depth-based water colors", "bool", true],
	["idle_saving_enabled", "Reduce refresh rate while idle", "bool", true],
	["tilt_shift_enabled", "Tilt-shift blur", "bool", true],
	["tilt_shift_strength", "Blur strength", "number", 0.25, 0.0, 1.0, 0.05],
	["tilt_shift_edge", "Blurred edge size", "number", 0.28, 0.05, 0.45, 0.01],
	["tilt_shift_transition", "Blur transition", "number", 0.75, 0.05, 1.0, 0.05],
	["tree_shadows_enabled", "Shadows", "bool", true],
	["birds_enabled", "Bird flocks and gulls", "bool", true],
	["nature_forests_enabled", "Connected forests and tree variants", "bool", true],
	["nature_terrain_enabled", "Subtle terrain variation", "bool", true],
	["nature_terrain_strength", "Terrain overlay strength", "number", 0.5, 0.0, 1.0, 0.05],
	["disaster_enabled", "Disaster effects", "bool", true],
	["disaster_strength", "Effect strength", "number", 0.7, 0.0, 1.0, 0.05],
	["disaster_crowds", "Use city pedestrians for riots", "bool", true],
	["disaster_dust", "Demolition and damage dust", "bool", true],
	["disaster_motion", "Smooth tornado movement", "bool", true],
	["disaster_blending", "Smooth effect transitions", "bool", true],
	["disaster_lights", "Fire and impact light strength", "number", 0.4, 0.0, 1.0, 0.05],
	["disaster_shake", "Earthquake shake strength", "number", 0.6, 0.0, 1.0, 0.05],
	["water_reflections", "Water reflections", "choice", 1, ["Off", "Subtle"]],
	["water_topography", "Underwater terrain", "bool", true],
	["water_waves_enabled", "Waves and coastal surf", "bool", true],
	["cloud_enabled", "Clouds and fog", "bool", true],
	["cloud_mode", "Cloud type", "choice", 0, ["Automatic (weather)", "Cumulus", "Stratus", "Altostratus", "Cirrus", "Cirrocumulus", "Fog"]],
	["fog_density", "Fog coverage", "number", 1.0, 0.0, 1.0, 0.05],
	["cloud_density", "Cloud coverage", "number", 0.4, 0.0, 1.0, 0.05],
	["cloud_shadow_strength", "Cloud shadow strength", "number", 0.4, 0.0, 0.5, 0.02],
	["cloud_speed", "Cloud and fog movement", "number", 1.0, 0.0, 3.0, 0.1],
	["life_cars_enabled", "Individual cars", "bool", true],
	["life_car_amount", "Car amount", "number", 1.0, 0.25, 2.0, 0.05],
	["life_people_enabled", "Pedestrians", "bool", true],
	["life_people_amount", "Pedestrian amount", "number", 1.0, 0.25, 2.0, 0.05],
	["traffic_vehicles_enabled", "Smooth vehicles", "bool", true],
	["traffic_shadows_enabled", "Transparent aircraft shadows", "bool", true],
	["day_enabled", "Day and night", "bool", true],
	["day_mode", "Time of day", "choice", 0, ["Cycle", "Fixed time"]],
	["day_hour", "Fixed hour", "number", 12.0, 0.0, 23.99, 0.25],
	["day_seconds", "Full cycle (seconds at Turtle)", "number", 600.0, 60.0, 7200.0, 30.0],
	["day_lut_strength", "Time of day LUT strength", "number", 0.5, 0.0, 1.0, 0.05],
	["day_glow_intensity", "Sun overlay intensity", "number", 1.0, 0.0, 1.0, 0.01],
	["sunrise_enabled", "Sunrise glow", "bool", true],
	["sunrise_strength", "Sunrise brightness", "number", 0.25, 0.0, 1.0, 0.05],
	["sunset_enabled", "Sunset glow", "bool", true],
	["sunset_strength", "Sunset brightness", "number", 0.25, 0.0, 1.0, 0.05],
	["day_glow_radius", "Sun glow size", "number", 0.9, 0.25, 2.0, 0.05],
	["day_glow_hours", "Sun glow duration (visual hours)", "number", 2.0, 0.5, 4.0, 0.5],
	["speed_link", "Follow game speed", "bool", true],
	["pause_freezes", "Freeze environment cycles while paused", "bool", true],
	["night_strength", "Night strength", "number", 1.0, 0.0, 1.0, 0.05],
	["night_ambient", "Night ambient light", "number", 35.0, 0.0, 100.0, 5.0],
	["brightmaps", "Lights and brightmaps", "bool", true],
	["night_daytime_enabled", "Keep lights on during daytime", "bool", false],
	["rain_lights_enabled", "Activate lights during rainfall", "bool", true],
	["rain_light_strength", "Light brightness during rain", "number", 35.0, 0.0, 100.0, 5.0],
	["night_light_strength", "Night light strength", "number", 100.0, 0.0, 100.0, 5.0],
	["night_glow", "Light glow strength", "number", 35.0, 0.0, 100.0, 5.0],
	["night_ground", "Street and junction lighting", "number", 45.0, 0.0, 100.0, 5.0],
	["spill_enabled", "Light from nearby buildings", "bool", true],
	["spill_strength", "Reflected light intensity", "number", 70.0, 0.0, 100.0, 5.0],
	["spill_quality", "Reflected light quality", "choice", 2, ["Low (ground)", "Medium (walls)", "High (floor heights)"]],
	["detail_lights_min_zoom", "Detail lights from zoom", "choice", 2, ["10% (all zoom levels)", "25%", "50%", "100%", "200%", "400%"]],
	["brightmap_folder", "Brightmap folder", "path", ""],
	["lut_path", "Optional color LUT (PNG strip)", "path", ""],
	["lut_folder", "Custom LUT profile folder (empty = built-in)", "path", ""],
	["season_enabled", "Seasons", "bool", true],
	["season_mode", "Season source", "choice", 0, ["City calendar", "Visual cycle", "Fixed season"]],
	["season_fixed", "Fixed season", "choice", 1, ["Spring", "Summer", "Autumn", "Winter"]],
	["season_seconds", "Full year (seconds at Turtle)", "number", 2400.0, 120.0, 14400.0, 60.0],
	["season_transition", "Season transition (fraction)", "number", 0.35, 0.01, 1.0, 0.01],
	["season_lut_strength", "Season LUT strength", "number", 0.5, 0.0, 1.0, 0.05],
	["season_water_strength", "Seasonal water color strength", "number", 0.35, 0.0, 1.0, 0.05],
	["weather_enabled", "Weather", "bool", true],
	["weather_mode", "Weather source", "choice", 0, ["Game weather", "Visual automation", "Fixed weather"]],
	["weather_fixed", "Fixed weather", "choice", 0, ["Sunny", "Light rain", "Heavy rain", "Rain and thunderstorm", "Dry thunderstorm", "Light snow", "Heavy snow"]],
	["weather_seconds", "Weather interval (seconds at Turtle)", "number", 180.0, 30.0, 3600.0, 15.0],
	["weather_transition", "Weather transition (seconds)", "number", 4.0, 0.1, 30.0, 0.1],
	["weather_strength", "Weather strength", "number", 1.0, 0.1, 1.0, 0.05],
	["weather_lut_strength", "Weather LUT strength", "number", 0.5, 0.0, 1.0, 0.05],
]


const PRESET_NAMES := ["Vanilla SimCity 2000", "Lightweight", "Balanced", "Detailed", "Reticulated Splines Experience"]
const PRESET_INDEPENDENT := ["tree_growth_enabled", "idle_saving_enabled", "speed_link", "pause_freezes", "brightmap_folder", "lut_path", "lut_folder"]

## Reference shares of extra graphics work. The native frame comparison guides
## the weight of the larger passes; rare and shared work has an estimated share.
const PERFORMANCE_COSTS := {
	"abandoned_enabled": 1, "artwork_color_enabled": 1, "map_strata_enabled": 1,
	"water_depth_enabled": 1, "tilt_shift_enabled": 7, "tree_shadows_enabled": 3,
	"birds_enabled": 1, "nature_forests_enabled": 2, "nature_terrain_enabled": 3,
	"disaster_enabled": 2, "disaster_crowds": 1, "disaster_dust": 1,
	"disaster_blending": 1, "disaster_lights": 1,
	"water_reflections": 16, "water_topography": 3, "water_waves_enabled": 2,
	"cloud_enabled": 8, "fog_density": 6, "cloud_shadow_strength": 3,
	"life_cars_enabled": 3, "life_people_enabled": 2,
	"traffic_vehicles_enabled": 1, "traffic_shadows_enabled": 1,
	"day_enabled": 1, "sunrise_enabled": 1, "sunset_enabled": 1,
	"brightmaps": 5, "night_glow": 9, "night_ground": 5, "spill_enabled": 3,
	"season_enabled": 1, "season_water_strength": 1, "weather_enabled": 2,
}
const FIXED_FOG_MODE := 6


## Estimate configured cost. Weather, hour, zoom and map contents determine
## which effects actually run on any particular frame.
static func performance_contributions(values: Dictionary) -> Dictionary:
	var sunlight: bool = values.day_enabled and values.day_glow_intensity > 0.0
	var lighting: bool = values.brightmaps and values.night_light_strength > 0.0 and (
		(values.day_enabled and values.night_strength > 0.0) or values.night_daytime_enabled
		or (values.weather_enabled and values.rain_lights_enabled and values.rain_light_strength > 0.0))
	var disasters: bool = values.disaster_enabled and values.disaster_strength > 0.0
	var fixed_fog: bool = values.cloud_mode == FIXED_FOG_MODE
	var cloud_bodies: bool = values.cloud_enabled and not fixed_fog and (
		values.cloud_density > 0.0 or values.weather_enabled)
	var enabled := {
		"abandoned_enabled": values.abandoned_enabled and values.abandoned_share > 0.0,
		"artwork_color_enabled": values.artwork_color_enabled and values.artwork_color_strength > 0.0,
		"tilt_shift_enabled": values.tilt_shift_enabled and values.tilt_shift_strength > 0.0,
		"tree_shadows_enabled": values.nature_forests_enabled and values.tree_shadows_enabled,
		"nature_terrain_enabled": values.nature_terrain_enabled and values.nature_terrain_strength > 0.0,
		"disaster_enabled": disasters,
		"disaster_crowds": disasters and values.disaster_crowds,
		"disaster_dust": disasters and values.disaster_dust,
		"disaster_lights": disasters and values.disaster_lights > 0.0,
		"water_reflections": values.water_reflections != 0,
		"cloud_enabled": cloud_bodies,
		"fog_density": values.cloud_enabled and values.fog_density > 0.0 and (values.weather_enabled or fixed_fog),
		"cloud_shadow_strength": cloud_bodies and values.cloud_shadow_strength > 0.0,
		"sunrise_enabled": sunlight and values.sunrise_enabled and values.sunrise_strength > 0.0,
		"sunset_enabled": sunlight and values.sunset_enabled and values.sunset_strength > 0.0,
		"brightmaps": lighting,
		"night_glow": lighting and values.night_glow > 0.0,
		"night_ground": lighting and values.night_ground > 0.0,
		"spill_enabled": lighting and values.day_enabled and values.night_strength > 0.0 and values.spill_enabled and values.spill_strength > 0.0,
		"season_water_strength": values.season_enabled and values.season_water_strength > 0.0,
	}
	var result := {}
	for key: String in PERFORMANCE_COSTS:
		result[key] = PERFORMANCE_COSTS[key] if enabled.get(key, values[key]) else 0
	if result.spill_enabled > 0:
		result.spill_enabled = 1 + values.spill_quality
	return result


## Performance tiers enable progressively more rendering work. Simulation and
## user file locations are independent; no preset enables saved tree growth.
static func preset(level: int, current: Dictionary) -> Dictionary:
	var result := normalize({})
	for field in FIELDS:
		if field[2] == "bool" and field[0] not in PRESET_INDEPENDENT:
			result[field[0]] = level == 4
	result.water_reflections = 0
	result.night_glow = 0.0
	result.night_ground = 0.0
	result.detail_lights_min_zoom = 3
	if level >= 1:
		for key in ["map_strata_enabled", "water_depth_enabled", "artwork_color_enabled", "season_enabled"]:
			result[key] = true
	if level >= 2:
		for key in ["day_enabled", "brightmaps", "nature_forests_enabled", "nature_terrain_enabled", "traffic_vehicles_enabled", "traffic_shadows_enabled", "disaster_blending"]:
			result[key] = true
	if level >= 3:
		for key in ["birds_enabled", "tree_shadows_enabled", "sunrise_enabled", "sunset_enabled", "weather_enabled", "rain_lights_enabled", "water_waves_enabled", "disaster_enabled", "disaster_dust", "disaster_motion", "disaster_crowds", "life_cars_enabled", "life_people_enabled"]:
			result[key] = true
		result.night_glow = 20.0
		result.night_ground = 25.0
		result.life_car_amount = 0.5
		result.life_people_amount = 0.5
	if level == 4:
		result.night_daytime_enabled = false
		result.water_reflections = 1
		result.night_glow = 35.0
		result.night_ground = 45.0
		result.detail_lights_min_zoom = 2
		result.life_car_amount = 1.0
		result.life_people_amount = 1.0
	var previous := normalize(current)
	for key in PRESET_INDEPENDENT:
		result[key] = previous[key]
	return result


static func normalize(source: Variant) -> Dictionary:
	var input: Dictionary = source if source is Dictionary else {}
	# The retired weather_fog_enabled flag is ignored. cloud_enabled remains
	# authoritative, so migration never re-enables clouds the player disabled.
	var result := {}
	for field in FIELDS:
		var value: Variant = input.get(field[0], field[3])
		match field[2]:
			"bool":
				result[field[0]] = value if value is bool else field[3]
			"choice":
				result[field[0]] = clampi(int(value), 0, field[4].size() - 1) if value is int else field[3]
			"number":
				result[field[0]] = clampf(float(value), field[4], field[5]) if (value is float or value is int) and is_finite(float(value)) else field[3]
			"path":
				result[field[0]] = str(value).strip_edges() if value is String else field[3]
				if field[0] == "brightmap_folder" and not result[field[0]].is_empty():
					result[field[0]] = AppPaths.stored_path(result[field[0]])
	if not input.has("spill_enabled") and input.has("day_enabled"):
		result.spill_enabled = result.day_enabled and result.brightmaps and result.water_reflections == 1
	if not input.has("abandoned_enabled") and input.has("day_enabled"):
		result.abandoned_enabled = input.get("day_enabled", false) and input.get("water_reflections", 0) == 1
	if not input.has("traffic_vehicles_enabled"):
		# Keep smoothing enabled if any previously separate vehicle option was enabled.
		var previous := ["traffic_helicopters_enabled", "traffic_planes_enabled", "traffic_ships_enabled", "traffic_trains_enabled"]
		result.traffic_vehicles_enabled = previous.any(func(key: String) -> bool:
			var value: Variant = input.get(key, true)
			return value if value is bool else true)
	return result


static func speed_factor(speed: int) -> float:
	return [0.0, 0.0, 1.0, 1.5, 2.0, 3.0, 3.5][clampi(speed, 0, GameSpeedController.Speed.PEREGRINE_FALCON)]


static func animation_delta(delta: float, options: Dictionary, speed: int) -> float:
	# Each consumer retains its own pause policy. Never advance simulation time.
	var factor := speed_factor(speed) if options.speed_link and speed > GameSpeedController.Speed.PAUSED else 1.0
	return maxf(delta, 0.0) * factor


static func detail_lights_visible(options: Dictionary, zoom: float) -> bool:
	return zoom + 0.00001 >= [0.1, 0.25, 0.5, 1.0, 2.0, 4.0][clampi(int(options.get("detail_lights_min_zoom", 2)), 0, 5)]


static func water_pass_enabled(options: Dictionary, allow_seasons := true) -> bool:
	return options.water_reflections == 1 or options.water_topography or options.get("water_depth_enabled", false) or options.get("water_waves_enabled", false) or (allow_seasons and options.season_enabled and options.season_water_strength > 0.0)
