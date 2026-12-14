shader_type canvas_item;
render_mode unshaded;

uniform sampler2D noise_map : repeat_enable, filter_linear;
uniform float reveal = 0.0;
uniform float elapsed = 0.0;
uniform bool clouds = false;
uniform vec4 light_tint : source_color = vec4(1.0);
uniform vec3 deep : source_color = vec3(0.13, 0.19, 0.24);
uniform vec3 mist : source_color = vec3(0.77, 0.84, 0.88);

float vapor(vec2 p) {
	vec2 cell = floor(p);
	vec2 blend = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return texture(noise_map, (cell + blend + 0.5) / 128.0).r;
}

void fragment() {
	vec2 p = UV * vec2(5.5, 3.2);
	vec2 wind = vec2(elapsed * 0.13, -elapsed * 0.04);
	float density = vapor(p - wind) * 0.47 + vapor(p * 2.1 + wind) * 0.27
		+ vapor(p * 4.3 - wind * 2.0) * 0.15 + vapor(p * 9.0 + wind * 2.4) * 0.08
		+ vapor(p * 18.0 - wind * 3.0) * 0.03;
	float edge = length(UV - vec2(0.48, 0.46));
	float delay = clamp(0.55 * edge + (density - 0.48) * 0.65, 0.0, 0.48);
	float opacity = 1.0 - smoothstep(delay, delay + 0.52, reveal);
	vec3 color = mix(deep, mist, smoothstep(0.05, 0.94, density));
	if (clouds) {
		color = mix(color, mist, 0.72);
		opacity = 1.0 - smoothstep(0.0, 0.5, reveal);
	}
	COLOR = vec4(color * light_tint.rgb, opacity);
}
