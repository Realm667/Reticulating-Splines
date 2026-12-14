shader_type canvas_item;
render_mode unshaded;

uniform sampler2D city_screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform float reveal = 0.0;

void fragment() {
	float focus = smoothstep(0.25, 1.0, reveal);
	vec3 color = textureLod(city_screen, SCREEN_UV, 4.5 * (1.0 - focus)).rgb;
	COLOR = vec4(color * mix(0.68, 1.0, focus), 1.0 - smoothstep(0.82, 1.0, reveal));
}
