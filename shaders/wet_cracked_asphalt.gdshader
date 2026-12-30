shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec3 base_asphalt_color : source_color = vec3(0.16, 0.19, 0.23);
uniform vec3 puddle_tint : source_color = vec3(0.08, 0.11, 0.15);
uniform float tile_scale = 0.22;
uniform float rain_intensity = 0.85;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * noise2(p);
		p *= 2.07;
		a *= 0.5;
	}
	return v;
}

// Voronoi edge distance creates crisp branching tectonic asphalt cracks
float crack_mask(vec2 p) {
	vec2 n = floor(p);
	vec2 f = fract(p);
	float md1 = 8.0;
	float md2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = vec2(hash21(n + g), hash21(n + g + vec2(17.1, 31.7)));
			vec2 r = g + o - f;
			float d = dot(r, r);
			if (d < md1) {
				md2 = md1;
				md1 = d;
			} else if (d < md2) {
				md2 = d;
			}
		}
	}
	float edge = sqrt(md2) - sqrt(md1);
	return 1.0 - smoothstep(0.015, 0.055, edge);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 wp = world_pos.xz * tile_scale;
	float grain = fbm(wp * 9.5);
	float macro = fbm(wp * 0.75);
	float puddle = smoothstep(0.46, 0.64, macro);
	float cracks = crack_mask(wp * 1.15 + vec2(grain * 0.12));

	// Concentric raindrop ripples inside wet puddles
	vec2 rc = floor(wp * 4.5);
	vec2 rf = fract(wp * 4.5) - 0.5;
	float r_seed = hash21(rc);
	float r_phase = fract(TIME * (1.25 + r_seed * 0.8) + r_seed * 6.0);
	float r_dist = length(rf);
	float ripple = sin((r_dist - r_phase * 0.45) * 44.0) * exp(-abs(r_dist - r_phase * 0.45) * 16.0) * (1.0 - r_phase);
	ripple *= puddle * rain_intensity;

	vec3 col = mix(base_asphalt_color * (0.82 + grain * 0.36), puddle_tint, puddle * 0.65);
	col = mix(col, vec3(0.03, 0.04, 0.05), cracks * 0.82);

	// Mirror-wet puddles (roughness ~0.07) reflect sky, neon signs, walls & players via native Vulkan SSR!
	float rough = mix(0.62, 0.07, puddle);
	rough = mix(rough, 0.92, cracks);

	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = mix(0.05, 0.22, puddle * (1.0 - cracks));
	SPECULAR = mix(0.45, 0.92, puddle);

	// Subtle procedural normal perturbation for aggregate + rain ripples + recessed cracks
	float nx = (grain - 0.5) * 0.18 * (1.0 - puddle * 0.85) + ripple * 0.25 - cracks * 0.22;
	float nz = (fbm(wp * 9.5 + vec2(4.2, 1.9)) - 0.5) * 0.18 * (1.0 - puddle * 0.85) + ripple * 0.25;
	NORMAL_MAP = normalize(vec3(nx, nz, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.8;
}
