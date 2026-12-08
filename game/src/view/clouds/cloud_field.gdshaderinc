// A shared, deterministic aerial plane. Tile coordinates are canonical; the
// projection turns billboard artwork with the camera without stretching it.
uniform bool cloud_enabled = false;
uniform bool cloud_cover_cached = false;
uniform sampler2D cloud_cover_field : filter_linear, repeat_enable;
#ifndef CITY_CACHED_CLOUD_SHADOWS
uniform sampler2D cloud_field : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D cloud_field_next : source_color, filter_linear_mipmap, repeat_disable;
#endif
uniform float cloud_type_blend = 0.0;
uniform vec4 cloud_appearance = vec4(0.0, 1.0, 1.0, 1.0);
uniform mat3 cloud_canvas_to_grid = mat3(1.0);
uniform vec4 cloud_projection = vec4(1.0, 0.5, -1.0, 0.5);
uniform vec2 cloud_drift = vec2(0.0);
uniform float cloud_span = 192.0;
uniform float cloud_density = 0.4;
uniform float cloud_formation = 0.0;
uniform float cloud_fog_density = 0.0;
uniform vec2 cloud_fog_drift = vec2(0.0);
uniform float cloud_shadow_strength = 0.4;
uniform vec2 cloud_shadow_offset = vec2(4.0, 2.0);

vec2 cloud_grid_at(vec2 canvas_position) {
	return (cloud_canvas_to_grid * vec3(canvas_position, 1.0)).xy;
}

float cloud_hash(vec2 cell) {
	vec2 p = fract(cell * vec2(0.1031, 0.0973));
	return fract(19.19 * (p.x + 0.37) * (p.y + 0.71));
}

float cloud_size(vec2 id) {
	float variation = cloud_hash(id + vec2(7.0, 11.0));
	float group = cloud_hash(id + vec2(37.0, 32.0));
	if (group < 0.2) { return mix(0.45, 0.65, variation); }
	if (group < 0.4) { return mix(0.68, 0.82, variation); }
	if (group < 0.8) { return mix(0.86, 1.06, variation); }
	// Keep the largest silhouette inside the existing nine-cell search even
	// with maximum position jitter and any camera rotation (limit: 1.38).
	return mix(1.12, 1.35, variation);
}

#ifndef CITY_CACHED_CLOUD_SHADOWS
vec3 cloud_atlas_sample(vec2 quadrant, vec2 uv, vec2 atlas_size, float lod) {
	vec2 cell_size = atlas_size * 0.5;
	vec2 edge_pixels = min(uv, 1.0 - uv) * cell_size;
	// Each variant has its own transparent border. Keep coarse mip footprints
	// inside that border, including odd-sized levels in non-power-of-two atlases.
	float safe_lod = max(0.0, log2(max(1.0, min(edge_pixels.x, edge_pixels.y) * 0.5)));
	vec2 inset_uv = clamp(uv, 0.5 / cell_size, 1.0 - 0.5 / cell_size);
	return vec3((quadrant + inset_uv) * 0.5, min(lod, safe_lod));
}

vec4 cloud_sample_projected(vec2 grid_position, float softness, float map_edge, vec2 dx, vec2 dy) {
	// Use the projected footprint before cell selection diverges. Implicit
	// derivatives inside the search can pick unrelated atlas mip levels.
	vec2 sky_dx = dx.x * cloud_projection.xy + dx.y * cloud_projection.zw;
	vec2 sky_dy = dy.x * cloud_projection.xy + dy.y * cloud_projection.zw;
	float footprint = max(length(sky_dx), length(sky_dy));
	vec2 atlas_size = vec2(textureSize(cloud_field, 0));
	float base_lod = log2(max(footprint * atlas_size.x * 0.5 / (cloud_span / 3.0), 0.001));
	if (!cloud_enabled || cloud_density <= 0.0
		|| (softness < 0.0 ? cloud_appearance.z : cloud_appearance.w) <= 0.0) { return vec4(0.0); }
	vec2 wrapped_drift = mod(cloud_drift, vec2(cloud_span));
	vec2 point = grid_position - wrapped_drift;
	float spacing = cloud_span * 0.25;
	vec2 cell = floor(point / spacing);
	vec4 combined = vec4(0.0);
	// Padded clusters reach at most the neighboring canonical cells, including
	// after a compass turn. The periodic layout makes clock wrapping seamless.
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 site = cell + vec2(float(x), float(y));
			vec2 id = mod(site, vec2(4.0));
			float seed = cloud_hash(id + vec2(17.0, 31.0));
			// Density selects whole clouds. It must not turn their solid cores
			// into persistent translucent copies in the overview.
			if (seed >= cloud_density * 1.55) { continue; }
			float amount = 1.0;
			vec2 jitter = vec2(cloud_hash(id + vec2(5.0, 9.0)),
				cloud_hash(id + vec2(23.0, 3.0))) - vec2(0.5);
			vec2 center = (site + vec2(0.5) + jitter * 0.24) * spacing;
			if (map_edge > 0.0) {
				// Fade whole clouds at the city edge, keeping their billowing outline.
				vec2 distance = min(center + wrapped_drift, vec2(map_edge) - center - wrapped_drift);
				amount *= smoothstep(-4.0, 3.0, min(distance.x, distance.y));
			}
			vec2 delta = point - center;
			vec2 sky = delta.x * cloud_projection.xy + delta.y * cloud_projection.zw;
			float size_factor = mix(cloud_size(id), mix(1.1, 1.35, cloud_hash(id + vec2(7.0, 11.0))), cloud_appearance.x);
			// Weather changes grow/shrink the authored silhouette rather than
			// fading its solid core or switching an entire cloud in one frame.
			if (cloud_formation > 0.0) {
				float growth = smoothstep(seed, seed + cloud_formation, cloud_density * 1.55);
				size_factor *= max(sqrt(growth), 0.001);
			}
			float size = cloud_span / 3.0 * size_factor;
			vec2 uv = sky / (size * vec2(1.0, cloud_appearance.y)) + vec2(0.5);
			if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) { continue; }
			float variant = floor(cloud_hash(id + vec2(13.0, 19.0)) * 4.0);
			vec2 quadrant = vec2(mod(variant, 2.0), floor(variant * 0.5));
			float lod = softness < 0.0 ? max(base_lod - log2(size_factor), 0.0) : softness;
			vec3 sample_at = cloud_atlas_sample(quadrant, uv, atlas_size, lod);
			vec4 cloud = textureLod(cloud_field, sample_at.xy, sample_at.z);
			// A uniform branch keeps steady weather at one atlas lookup. Blend
			// premultiplied silhouettes only during a coherent two-type front.
			if (cloud_type_blend > 0.0) {
				vec2 next_size = vec2(textureSize(cloud_field_next, 0));
				float next_lod = max(lod + log2(next_size.x / atlas_size.x), 0.0);
				vec3 incoming_at = cloud_atlas_sample(quadrant, uv, next_size, next_lod);
				vec4 incoming = textureLod(cloud_field_next, incoming_at.xy, incoming_at.z);
				float alpha = mix(cloud.a, incoming.a, cloud_type_blend);
				cloud.rgb = mix(cloud.rgb * cloud.a, incoming.rgb * incoming.a, cloud_type_blend) / max(alpha, 0.001);
				cloud.a = alpha;
				if (cloud_type_blend >= 1.0) { cloud = incoming; }
			}
			cloud.a *= softness < 0.0 ? cloud_appearance.z : cloud_appearance.w;
			if (cloud_formation > 0.0) {
				// A newly forming speck covers only part of a screen pixel. Fade
				// that subpixel footprint before it grows into a solid cloud.
				vec2 edge = min(uv, vec2(1.0) - uv);
				cloud.a *= smoothstep(0.0, footprint / size, min(edge.x, edge.y));
				cloud.a *= smoothstep(0.0, 8.0, size / max(footprint, 0.001));
			}
			cloud.a *= amount;
			combined.rgb = cloud.rgb * cloud.a + combined.rgb * (1.0 - cloud.a);
			combined.a = cloud.a + combined.a * (1.0 - cloud.a);
		}
	}
	return vec4(combined.rgb / max(combined.a, 0.001), combined.a);
}

vec4 cloud_sample(vec2 grid_position, float softness, float map_edge) {
	return cloud_sample_projected(grid_position, softness, map_edge, dFdx(grid_position), dFdy(grid_position));
}

float cloud_shadow_lod() {
	// Keep shadow softness in world units when a pack increases pixel density.
	// The built-in atlases have 1254px sides; 4x art needs two more mip levels.
	return max(5.0 + log2(float(textureSize(cloud_field, 0).x) / 1254.0), 0.0);
}

#endif

float cloud_cover(vec2 grid_position) {
	// A prefiltered alpha gives diffuse shadow edges with one shared lookup
	// per candidate instead of multiplying the full cloud search five times.
	if (cloud_cover_cached) { return texture(cloud_cover_field, (grid_position - cloud_drift) / cloud_span).r; }
#ifdef CITY_CACHED_CLOUD_SHADOWS
	return 0.0;
#else
	return cloud_sample(grid_position, cloud_shadow_lod(), -1.0).a;
#endif
}

// Air and water reflections use exactly the same authored volume and alpha.
#ifndef CITY_CACHED_CLOUD_SHADOWS
vec4 cloud_body(vec2 grid_position, float map_edge, float opacity, vec3 light, vec2 dx, vec2 dy) {
	if (opacity <= 0.0) { return vec4(0.0); }
	vec4 cloud = cloud_sample_projected(grid_position, -1.0, map_edge, dx, dy);
	return vec4(cloud.rgb * light, cloud.a * opacity);
}

#endif

float cloud_mist(vec2 point) {
	vec2 cell = floor(point);
	vec2 fraction = fract(point);
	fraction = fraction * fraction * (3.0 - 2.0 * fraction);
	// Four cells repeat over exactly one drift span, including the clock wrap.
	float a = cloud_hash(mod(cell, vec2(4.0)));
	float b = cloud_hash(mod(cell + vec2(1.0, 0.0), vec2(4.0)));
	float c = cloud_hash(mod(cell + vec2(0.0, 1.0), vec2(4.0)));
	float d = cloud_hash(mod(cell + vec2(1.0), vec2(4.0)));
	return mix(mix(a, b, fraction.x), mix(c, d, fraction.x), fraction.y);
}

vec3 cloud_shadow(vec3 color, vec2 grid_position) {
	if (!cloud_enabled && cloud_fog_density <= 0.0) { return color; }
	if (cloud_enabled && cloud_density > 0.0 && cloud_shadow_strength > 0.0) {
		color *= 1.0 - cloud_cover(grid_position - cloud_shadow_offset) * cloud_shadow_strength;
	}
	if (cloud_fog_density > 0.0) {
		vec2 point = (grid_position - cloud_fog_drift) / (cloud_span * 0.25);
		float mist = 0.35 + 0.65 * cloud_mist(point);
		// Applied to city pixels before ambient/night grading, never to UI or
		// transparent map margins. The map remains readable through the mist.
		color = mix(color, vec3(0.76, 0.8, 0.83), cloud_fog_density * mist);
	}
	return color;
}
