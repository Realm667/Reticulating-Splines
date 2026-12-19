shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform sampler2D response : filter_nearest, repeat_disable;
varying vec2 gains;

void vertex() {
	gains = COLOR.ra;
}

void fragment() {
	vec2 mask = texture(response, UV).rg;
	float weight = mask.r * mix(1.0, gains.x, mask.g);
	COLOR = vec4(texture(TEXTURE, UV).rgb * weight * gains.y, 0.0);
}
