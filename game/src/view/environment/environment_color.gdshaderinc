uniform bool environment_enabled = false;
// CityBiome.Kind. Zero keeps the original palette.
uniform int environment_biome = 0;
const int BIOME_GRANITE = 1;
const int BIOME_HIGHLAND = 2;
const int BIOME_VOLCANIC = 6;
const int BIOME_STEPPE = 7;
uniform vec3 environment_tint = vec3(1.0);
uniform float environment_saturation = 1.0;
uniform float environment_night = 0.0;
uniform float environment_ambient_night = 0.0;
uniform float environment_ambient_lift = 0.0;
#ifndef USE_PAGED_ATLAS
uniform sampler2D environment_emission : source_color, filter_nearest, repeat_disable;
#endif
uniform bool environment_has_emission = false;
// LUT pixels are numeric sRGB data. Never let the sampler gamma-decode them.
#ifdef CITY_COMPACT_TABLES
uniform sampler2D map_lut_tables : filter_linear, repeat_disable;
uniform vec4 map_lut_rects[4];
#else
uniform sampler2D environment_lut : filter_linear, repeat_disable;
uniform sampler2D environment_day_luts : filter_linear, repeat_disable;
uniform sampler2D environment_season_luts : filter_linear, repeat_disable;
uniform sampler2D environment_weather_luts : filter_linear, repeat_disable;
#endif
uniform float environment_lut_size = 0.0;
uniform bool environment_lut_linear_canvas = false;
uniform vec4 environment_day_lut_weights = vec4(0.0);
uniform vec4 environment_season_lut_weights = vec4(0.0);
uniform vec4 environment_weather_lut_weights_a = vec4(0.0);
uniform vec3 environment_weather_lut_weights_b = vec3(0.0);
uniform float environment_day_lut_strength = 0.0;
uniform float environment_season_lut_strength = 0.0;
uniform float environment_weather_lut_strength = 0.0;
#ifndef USE_PAGED_ATLAS
uniform sampler2D environment_season_mask : filter_nearest, repeat_disable;
#endif

vec4 environment_season_sample(vec2 uv) {
#ifdef USE_PAGED_ATLAS
	return region_page_sample(region_season_pages, uv);
#else
	return texture(environment_season_mask, uv);
#endif
}

vec4 environment_emission_sample(vec2 uv) {
#ifdef USE_PAGED_ATLAS
	return region_page_sample(region_emission_pages, uv);
#else
	return texture(environment_emission, uv);
#endif
}
uniform bool environment_has_seasons = false;
uniform vec4 environment_seasons = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec3 environment_weather = vec3(1.0);
uniform float environment_frost = 0.0;

vec3 lut_srgb(vec3 color) {
	return mix(12.92 * color, 1.055 * pow(max(color, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), color));
}

vec3 lut_linear(vec3 color) {
	return mix(color / 12.92, pow((max(color, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), color));
}

vec3 lut_sample(int profile, vec3 color, float size, float row, float rows) {
	vec3 p = clamp(color, vec3(0.0), vec3(1.0)) * (size - 1.0);
	float z = floor(p.b);
	vec2 xy = vec2(p.r + 0.5, p.g + 0.5);
	vec2 a = vec2((xy.x + z * size) / (size * size), (xy.y + row * size) / (size * rows));
	vec2 b = vec2((xy.x + min(z + 1.0, size - 1.0) * size) / (size * size), a.y);
	#ifdef CITY_COMPACT_TABLES
	vec4 rect = map_lut_rects[profile];
	return mix(texture(map_lut_tables, rect.xy + a * rect.zw).rgb,
		texture(map_lut_tables, rect.xy + b * rect.zw).rgb, fract(p.b));
#else
	if (profile == 0) { return mix(texture(environment_day_luts, a).rgb, texture(environment_day_luts, b).rgb, fract(p.b)); }
	if (profile == 1) { return mix(texture(environment_season_luts, a).rgb, texture(environment_season_luts, b).rgb, fract(p.b)); }
	if (profile == 2) { return mix(texture(environment_weather_luts, a).rgb, texture(environment_weather_luts, b).rgb, fract(p.b)); }
	return mix(texture(environment_lut, a).rgb, texture(environment_lut, b).rgb, fract(p.b));
#endif
}

vec3 lut_four(int profile, vec3 base, vec4 weights, float strength) {
	if (strength <= 0.0 || dot(weights, vec4(1.0)) <= 0.0) { return base; }
	vec3 input_color = environment_lut_linear_canvas ? lut_srgb(base) : base;
	vec3 output_color = input_color;
	for (int i = 0; i < 4; i++) {
		if (weights[i] > 0.0) {
			output_color += (lut_sample(profile, input_color, 32.0, float(i), 4.0) - input_color) * weights[i];
		}
	}
	output_color = mix(input_color, output_color, strength);
	return environment_lut_linear_canvas ? lut_linear(output_color) : output_color;
}

vec3 lut_weather(vec3 base) {
	if (environment_weather_lut_strength <= 0.0 || dot(environment_weather_lut_weights_a, vec4(1.0)) + dot(environment_weather_lut_weights_b, vec3(1.0)) <= 0.0) { return base; }
	vec3 input_color = environment_lut_linear_canvas ? lut_srgb(base) : base;
	vec3 output_color = input_color;
	for (int i = 0; i < 7; i++) {
		float weight = i < 4 ? environment_weather_lut_weights_a[i] : environment_weather_lut_weights_b[i - 4];
		if (weight > 0.0) {
			output_color += (lut_sample(2, input_color, 32.0, float(i), 7.0) - input_color) * weight;
		}
	}
	output_color = mix(input_color, output_color, environment_weather_lut_strength);
	return environment_lut_linear_canvas ? lut_linear(output_color) : output_color;
}

// Lift near-black foliage shadows toward muted meadow greens. Keep the
// original shade for snow and autumn broadleaves below.
vec3 nature_foliage_color(vec3 base, float strength) {
	return mix(base, vec3(0.40, 0.50, 0.26), strength);
}

// Autumn grass keeps a subdued green canopy with local dry straw.
const float AUTUMN_DRY_GRASS = 0.16;

vec3 autumn_ground_color(vec3 color, float dry_grass) {
	float shade = dot(color, vec3(0.2126, 0.7152, 0.0722));
	vec3 grass = mix(vec3(71.0, 88.0, 58.0), vec3(103.0, 120.0, 77.0), clamp((shade - 0.23) / 0.21, 0.0, 1.0));
	grass = mix(grass, vec3(132.0, 150.0, 102.0), clamp((shade - 0.44) / 0.28, 0.0, 1.0));
	vec3 straw = vec3(166.0, 151.0, 99.0) * (0.62 + shade * 0.85);
	return mix(grass, straw, dry_grass) / 255.0 + vec3((shade - clamp(shade, 0.23, 0.72)) * 0.34);
}

vec3 season_color(vec3 base, vec2 uv, float stone_cover, float dry_grass) {
	if (!environment_has_seasons) { return base; }
	vec4 mask = environment_season_sample(uv);
	float amount = clamp((mask.r + mask.g) * mask.a, 0.0, 1.0);
	if (amount <= 0.0) { return base; }
	if (environment_biome != 0) {
		// Grade in the same display space as the palette. Evergreen needles
		// retain color in autumn. Bare stone receives less frost than grass.
		vec3 c = environment_lut_linear_canvas ? lut_srgb(base) : base;
		bool dry = environment_biome == BIOME_HIGHLAND || environment_biome == BIOME_STEPPE;
		bool evergreen = mask.r > 0.5 && !dry;
		bool rock = mask.g > 0.5 && mask.a < 0.7;
		float tone = dot(c, vec3(0.30, 0.59, 0.11));
		vec3 fresh = c * (dry ? vec3(0.90, 1.13, 0.92) : vec3(1.03, 1.16, 0.99));
		if (environment_biome == BIOME_STEPPE) {
			// A short flush of growth, with the sand still visible underneath.
			fresh = mix(c, fresh, 0.35);
		}
		vec3 fall = evergreen ? c * vec3(1.12, 0.98, 0.88) : mix(c, vec3(0.80, 0.53, 0.23) * (tone + 0.43), dry ? 0.50 : 0.65);
		if (environment_seasons.z > 0.0 && mask.r <= 0.5) {
			float straw = dry ? mix(dry_grass, 1.0, 0.18) : dry_grass;
			fall = mix(c, autumn_ground_color(c, straw), dry ? 0.50 : 0.65);
		}
		if (environment_biome == BIOME_VOLCANIC) {
			// Flat basalt shares the grass mask. Fade out autumn color at its edges.
			fall = mix(fall, c, smoothstep(0.2, 0.8, stone_cover));
		}
		vec3 snow = vec3(0.86, 0.92, 0.97) * (0.53 + tone * 0.72);
		vec3 cold = mix(c * vec3(0.78, 0.88, 0.98), snow, evergreen ? 0.42 : (dry ? 0.48 : 0.84));
		vec3 result = fresh * environment_seasons.x + c * environment_seasons.y
			+ fall * environment_seasons.z + cold * environment_seasons.w;
		result = mix(result, snow, environment_frost * (evergreen ? 0.66 : 1.0));
		result = mix(c, result, rock ? 0.28 : 1.0);
		if (environment_lut_linear_canvas) { result = lut_linear(result); }
		return lut_four(1, result, environment_season_lut_weights, environment_season_lut_strength);
	}
	float shade = dot(base, vec3(0.2126, 0.7152, 0.0722));
	vec3 spring = mix(vec3(0.49, 0.59, 0.29), vec3(0.34, 0.72, 0.16), mask.r) * (0.35 + shade);
	vec3 autumn_foliage = mix(vec3(0.86, 0.42, 0.12), vec3(0.71, 0.57, 0.18), base.g) * (0.35 + shade);
	vec3 autumn = autumn_foliage;
	if (environment_seasons.z > 0.0 && mask.r < 1.0) {
		vec3 ground = autumn_ground_color(environment_lut_linear_canvas ? lut_srgb(base) : base, dry_grass);
		if (environment_lut_linear_canvas) { ground = lut_linear(ground); }
		autumn = mix(ground, autumn_foliage, mask.r);
	}
	vec3 winter = vec3(0.86, 0.92, 0.97) * (0.56 + shade * 0.55);
	vec3 summer = base;
	// Authored nature foliage stores species in green below the ground range.
	// Original masks (red only) retain their existing seasonal treatment.
	if (mask.r > 0.5 && mask.g > 0.05 && mask.g < 0.35) {
		if (mask.g < 0.15) {
			spring = base * vec3(1.03, 1.12, 1.02);
			autumn = base * vec3(0.96, 0.94, 0.93);
			winter = mix(base * vec3(0.82, 0.90, 0.95), winter, 0.60);
		} else if (mask.g > 0.25) {
			autumn = vec3(0.77, 0.65, 0.22) * (0.35 + shade);
		}
		summer = nature_foliage_color(base, 0.40);
		spring = nature_foliage_color(spring, 0.25);
		if (mask.g < 0.15) {
			autumn = nature_foliage_color(autumn, 0.36);
		}
	}
	vec3 colored = spring * environment_seasons.x + summer * environment_seasons.y + autumn * environment_seasons.z + winter * environment_seasons.w;
	colored = mix(colored, winter, environment_frost);
	colored = lut_four(1, colored, environment_season_lut_weights, environment_season_lut_strength);
	return mix(base, colored, amount);
}

vec3 environment_custom_color(vec3 color) {
	if (environment_lut_size >= 2.0) {
		vec3 input_color = environment_lut_linear_canvas ? lut_srgb(color) : color;
		color = lut_sample(3, input_color, environment_lut_size, 0.0, 1.0);
		if (environment_lut_linear_canvas) { color = lut_linear(color); }
	}
	return color;
}

// Cloud art already receives the ambient light and weather tint via cloud_light.
vec3 environment_cloud_color(vec3 base) {
	if (!environment_enabled) { return base; }
	return environment_custom_color(lut_weather(lut_four(0, base, environment_day_lut_weights, environment_day_lut_strength)));
}

// Shared by city art, moving art and the water surface. Emission is applied later.
vec3 environment_ambient_weather(vec3 base, float weather_amount) {
	if (!environment_enabled) { return base; }
	float luminance = dot(base, vec3(0.2126, 0.7152, 0.0722));
	vec3 color = mix(vec3(luminance), base, environment_saturation) * environment_tint;
	color = lut_four(0, color, environment_day_lut_weights, environment_day_lut_strength);
	color = mix(environment_custom_color(color), environment_custom_color(lut_weather(color * environment_weather)), weather_amount);
	// Recover the surface's own color, not a constant grey veil. Black stays
	// black and existing bright pixels are never darkened by the fill light.
	float shade = dot(color, vec3(0.2126, 0.7152, 0.0722));
	vec3 fill = base * vec3(0.48, 0.56, 0.72);
	return mix(color, max(color, fill), environment_ambient_lift * (1.0 - smoothstep(0.12, 0.65, shade)));
}

vec3 environment_ambient(vec3 base) {
	return environment_ambient_weather(base, 1.0);
}

vec3 environment_color_emission(vec3 base, vec2 uv, float emission_amount, float stone_cover, float dry_grass) {
	if (!environment_enabled) { return base; }
	vec4 emission = environment_has_emission ? environment_emission_sample(uv) : vec4(0.0);
	float light = clamp(environment_night * emission_amount, 0.0, 1.0);
	// Alpha describes the authored light's strength, not susceptibility to rain.
	// Keep the underlying lit surface free of weather dimming as well; otherwise
	// partial-strength windows and floodlights darken through the mix below.
	float weather_amount = emission.a > 0.0 ? 1.0 - light : 1.0;
	vec3 color = environment_ambient_weather(season_color(base, uv, stone_cover, dry_grass), weather_amount);
	color = mix(color, emission.rgb, emission.a * light);
	return color;
}

vec3 environment_color(vec3 base, vec2 uv) {
	return environment_color_emission(base, uv, 1.0, 0.0, AUTUMN_DRY_GRASS);
}
