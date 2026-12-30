shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, unshaded;
// Exact 1:1 Godot 4.8 Port of Web WetRoadReflector (v1.6.0 Mobile Shimmer-Free):
// Projects world-space wet puddle pixels into a mirrored SubViewport Camera3D,
// strictly masked to actual puddles (0.0 opacity on dry/damp asphalt!) so dry roads
// never exhibit moving-water reflection swimming.

uniform sampler2D reflection_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D puddle_mask_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform mat4 refl_vp_matrix;
uniform float world_tile_size = 6.0;
uniform float reflection_boost = 0.85;
uniform float ripple_strength = 0.003;
uniform vec3 fog_color : source_color = vec3(0.49, 0.57, 0.65);
uniform float fog_near = 56.0;
uniform float fog_far = 215.0;

varying vec3 v_world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 tile_uv = v_world_pos.xz / world_tile_size;
	vec2 mask_rg = texture(puddle_mask_tex, tile_uv).rg;
	float puddle_raw = mask_rg.r;
	float crack_mask = clamp(mask_rg.g, 0.0, 1.0);

	// Strictly confine planar mirror reflections to actual wet puddles (0.0 on dry/damp asphalt!)
	float puddle_strength = smoothstep(0.38, 0.86, puddle_raw);
	if (puddle_strength <= 0.01) {
		discard;
	}

	vec3 nmap = texture(normal_tex, tile_uv).rgb * 2.0 - 1.0;

	// Subtle, sparse raindrop ripple ONLY in deep puddles (zero wavy distortion!)
	vec2 rc1 = floor(v_world_pos.xz * 0.78);
	vec2 rf1 = fract(v_world_pos.xz * 0.78) - 0.5;
	float s1 = hash21(rc1);
	float p1 = fract(TIME * (0.95 + s1 * 0.45) + s1 * 6.283);
	float d1 = length(rf1);
	float rip1 = sin((d1 - p1 * 0.36) * 28.0) * exp(-abs(d1 - p1 * 0.36) * 22.0) * (1.0 - p1) * step(0.45, s1);

	vec2 distort = nmap.xy * 0.0025 + vec2(rip1, rip1 * 0.85) * ripple_strength * puddle_strength;

	vec4 clip = refl_vp_matrix * vec4(v_world_pos, 1.0);
	if (clip.w <= 0.001) {
		discard;
	}
	vec2 ndc = clip.xy / clip.w;
	vec2 refl_uv = vec2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5) + distort;

	vec2 edge_d = min(refl_uv, vec2(1.0) - refl_uv);
	float edge_fade = smoothstep(0.0, 0.05, min(edge_d.x, edge_d.y));
	refl_uv = clamp(refl_uv, vec2(0.002), vec2(0.998));

	vec3 refl_c = texture(reflection_tex, refl_uv).rgb;

	// Schlick Fresnel: strong mirror reflection at grazing street angles, see cracked asphalt looking straight down
	vec3 to_cam = CAMERA_POSITION_WORLD - v_world_pos;
	float cam_dist = length(to_cam);
	float ndotv = clamp(to_cam.y / max(cam_dist, 0.001), 0.0, 1.0);
	float fresnel = mix(0.22, 0.90, pow(1.0 - ndotv, 2.8));

	// Deep asphalt cracks cleanly interrupt mirror water film
	float surface_intact = 1.0 - crack_mask * 0.88;
	float wet_opacity = puddle_strength * 0.84 * fresnel * surface_intact * reflection_boost * edge_fade;

	float fog_factor = smoothstep(fog_near, fog_far, cam_dist);
	vec3 final_col = mix(refl_c, fog_color, fog_factor * 0.82);

	ALBEDO = final_col;
	ALPHA = clamp(wet_opacity * (1.0 - fog_factor * 0.60), 0.0, 0.86);
}
