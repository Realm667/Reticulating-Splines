shader_type canvas_item;
render_mode unshaded;

uniform sampler2D overview : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 canvas_size;
uniform vec2 half_extent;
uniform vec2 map_center;
uniform bool grid = false;
uniform float elapsed = 0.0;
uniform float reveal = 0.0;
uniform vec3 backdrop : source_color = vec3(0.125, 0.157, 0.188);
uniform vec3 accent : source_color = vec3(0.81, 0.95, 0.57);

void fragment() {
	vec2 px = UV * canvas_size;
	vec2 relative = (px - map_center) / max(half_extent, vec2(1.0));
	vec2 tile = vec2(relative.y + relative.x, relative.y - relative.x) * 0.5 + 0.5;
	float edge = max(abs(tile.x - 0.5), abs(tile.y - 0.5)) - 0.5;
	// Derive the footprint before folding the diamond at its diagonals.
	float width = max(fwidth(tile.x), 0.00001);
	float blur = grid ? 3.0 : 14.0;
	vec3 city = textureLod(overview, tile, max(0.0, log2(width * float(textureSize(overview, 0).x) * blur))).rgb;
	float mask = 1.0 - smoothstep(-width * 14.0, width * 14.0, edge);
	vec3 color = mix(backdrop, city * 0.68, mask);
	float alpha = 1.0 - smoothstep(0.0, 0.48, reveal);
	if (grid) {
		vec2 axes = vec2(px.x + 2.0 * px.y, px.x - 2.0 * px.y);
		vec2 d = abs(fract(axes / 48.0 + 0.5) - 0.5) * 48.0;
		float line = 1.0 - smoothstep(0.0, 2.2, min(d.x, d.y));
		float span = canvas_size.x + 2.0 * canvas_size.y;
		float sweep = mix(-100.0, span + 100.0, smoothstep(0.0, 1.0, reveal)) - axes.x;
		float inside = 1.0 - smoothstep(-width, width, edge);
		float light = exp(-abs(sweep) * 0.045);
		float ink = smoothstep(-0.15, 0.55, elapsed + reveal - axes.x / span * 0.45);
		vec3 plan = mix(backdrop, vec3(dot(city, vec3(0.25, 0.63, 0.12))), 0.24);
		plan = mix(plan, accent, 0.23 * line + 0.21 * (1.0 - smoothstep(0.0, width * 3.0, abs(edge))));
		color = mix(backdrop, mix(plan, accent, light), inside * ink);
		alpha = 1.0 - smoothstep(0.0, 78.0, sweep);
	}
	COLOR = vec4(color, alpha);
}
