// Shared by horizontal water and the original vertical water-side sprites.
// Include after environment_color so both paths share LUT and ambient rules.
uniform bool water_enabled = false;
uniform bool water_depth_enabled = false;
uniform bool water_reflections_enabled = true;
uniform bool water_topography = true;
uniform bool water_waves_enabled = false;
uniform float water_season_strength = 0.0;

// CityBiome.Kind excluding Standard, shared by surface and side sprites.
const int BIOME_BOREAL = 3;
const vec3 BIOME_SHORE[7] = {
	vec3(63.0, 127.0, 138.0), vec3(88.0, 169.0, 151.0), vec3(68.0, 127.0, 124.0),
	vec3(98.0, 152.0, 145.0), vec3(48.0, 158.0, 174.0),
	vec3(53.0, 126.0, 137.0), vec3(66.0, 166.0, 164.0)
};
const vec3 BIOME_DEEP[7] = {
	vec3(35.0, 77.0, 101.0), vec3(35.0, 97.0, 121.0), vec3(35.0, 63.0, 90.0),
	vec3(52.0, 93.0, 103.0), vec3(30.0, 97.0, 156.0),
	vec3(25.0, 50.0, 89.0), vec3(32.0, 102.0, 119.0)
};

// Depth and distance from land are independent: a deep coast remains dark,
// while a shallow lagoon stays light. Preserve fine palette-cycle detail.
vec3 water_depth_color(vec3 original, float depth, float coast) {
	if (!water_depth_enabled) { return original; }
	vec3 input_color = environment_lut_linear_canvas ? lut_srgb(original) : original;
	float shallow = exp(-max(depth, 0.0) * 0.32);
	float shore = exp(-max(coast, 0.0) * 0.65) * shallow;
	vec3 tone = mix(vec3(0.055, 0.19, 0.34), vec3(0.17, 0.43, 0.56), shallow);
	tone = mix(tone, vec3(0.28, 0.57, 0.64), shore * 0.65);
	float detail = dot(input_color, vec3(0.2126, 0.7152, 0.0722));
	tone *= 0.91 + detail * 0.24;
	return environment_lut_linear_canvas ? lut_linear(tone) : tone;
}

vec3 water_season_color(vec3 base) {
	if (environment_biome != 0) {
		vec3 source_rgb = environment_lut_linear_canvas ? lut_srgb(base) : base;
		vec3 shore = BIOME_SHORE[environment_biome - 1];
		vec3 deep = BIOME_DEEP[environment_biome - 1];
		float value = dot(source_rgb, vec3(0.14, 0.49, 0.37));
		vec3 water = mix(deep, shore, smoothstep(0.20, 0.49, value)) / 255.0;
		water *= 0.87 + value * 0.38;
		water = mix(water, source_rgb, smoothstep(0.60, 0.90, value));
		base = environment_lut_linear_canvas ? lut_linear(water) : water;
	}
	if (!environment_enabled || water_season_strength <= 0.0) { return base; }
	vec3 input_color = environment_lut_linear_canvas ? lut_srgb(base) : base;
	float blue = max(input_color.b - min(input_color.r, input_color.g), 0.0);
	vec3 spring = input_color + blue * vec3(0.015, 0.28, -0.10);
	vec3 summer = input_color + blue * vec3(0.0, 0.14, -0.025);
	vec3 autumn = input_color + blue * vec3(0.13, 0.20, -0.20);
	vec3 winter = input_color + blue * vec3(0.10, -0.10, 0.24);
	if (environment_biome == BIOME_BOREAL) {
		// The green component above neutral is strongest in the shallows.
		// Shift it toward blue while keeping deep water dark and glints neutral.
		float teal = max(input_color.g - input_color.r, 0.0);
		spring = input_color + teal * vec3(-0.25, -0.12, 0.92);
		autumn = input_color + teal * vec3(-0.18, -0.48, 0.78);
		winter = input_color + teal * vec3(0.38, -0.06, 1.72);
	}
	vec3 seasonal = spring * environment_seasons.x + summer * environment_seasons.y
		+ autumn * environment_seasons.z + winter * environment_seasons.w;
	vec3 colored = mix(input_color, clamp(seasonal, vec3(0.0), vec3(1.0)), water_season_strength);
	if (environment_lut_linear_canvas) { colored = lut_linear(colored); }
	return lut_four(1, colored, environment_season_lut_weights,
		environment_season_lut_strength * water_season_strength);
}

vec3 water_body_tone(vec3 original, float shallows, float variation) {
	vec3 color = original * (0.92 + 0.09 * shallows + variation * 0.075);
	return mix(color, vec3(original.r * 0.9, original.g * 1.45, original.b * 0.94), shallows * 0.22);
}
