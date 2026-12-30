shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, unshaded;
// Exact 1:1 Godot 4.8 Port of Web WetRoadReflector (map-fx.js):
// Projects world-space wet road fragments into a live mirrored SubViewport Camera3D,
// reflecting Cyber-Cars, glowing neon signs, headlights, walls, players & stormy sky
// strictly through puddle masks, broken by asphalt cracks, with Schlick Fresnel & rain ripples!

uniform sampler2D reflection_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D puddle_mask_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform mat4 refl_vp_matrix;
uniform float world_tile_size = 6.0;
uniform float reflection_boost = 0.92;
uniform float ripple_strength = 0.014;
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
	float puddle_strength = clamp((puddle_raw - 0.20) / 0.80, 0.0, 1.0);

	// Surface asphalt micro-normal + dual animated raindrop ripples in puddles
	vec3 nmap = texture(normal_tex, tile_uv).rgb * 2.0 - 1.0;

	vec2 rc1 = floor(v_world_pos.xz * 0.92);
	vec2 rf1 = fract(v_world_pos.xz * 0.92) - 0.5;
	float s1 = hash21(rc1);
	float p1 = fract(TIME * (1.15 + s1 * 0.65) + s1 * 6.283);
	float d1 = length(rf1);
	float rip1 = sin((d1 - p1 * 0.44) * 38.0) * exp(-abs(d1 - p1 * 0.44) * 18.0) * (1.0 - p1);

	vec2 rc2 = floor(v_world_pos.xz * 1.48 + vec2(13.7, 7.3));
	vec2 rf2 = fract(v_world_pos.xz * 1.48 + vec2(13.7, 7.3)) - 0.5;
	float s2 = hash21(rc2);
	float p2 = fract(TIME * (1.45 + s2 * 0.70) + s2 * 6.283);
	float d2 = length(rf2);
	float rip2 = sin((d2 - p2 * 0.42) * 42.0) * exp(-abs(d2 - p2 * 0.42) * 20.0) * (1.0 - p2);

	vec2 distort = nmap.xy * mix(0.016, 0.004, puddle_strength) + vec2(rip1 + rip2 * 0.6, rip1 * 0.85 - rip2 * 0.5) * ripple_strength * puddle_strength;

	// Project world position into mirrored reflection camera clip space
	vec4 clip = refl_vp_matrix * vec4(v_world_pos, 1.0);
	if (clip.w <= 0.001) {
		discard;
	}
	vec2 ndc = clip.xy / clip.w;
	// Godot Vulkan SubViewport ViewportTexture has uv.y = 0 at TOP (ndc.y = +1)
	vec2 refl_uv = vec2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5) + distort;

	// Soft edge fade near viewport border so distorted UVs never smear harshly
	vec2 edge_d = min(refl_uv, vec2(1.0) - refl_uv);
	float edge_fade = smoothstep(0.0, 0.04, min(edge_d.x, edge_d.y));
	refl_uv = clamp(refl_uv, vec2(0.002), vec2(0.998));

	// Slight roughness-based multi-tap softening on damp non-puddle asphalt vs crisp mirror inside deep puddles
	vec3 refl_c = texture(reflection_tex, refl_uv).rgb;
	if (puddle_strength < 0.75) {
		float blur_r = mix(0.006, 0.0015, puddle_strength);
		vec3 s_a = texture(reflection_tex, clamp(refl_uv + vec2(blur_r, 0.0), vec2(0.002), vec2(0.998))).rgb;
		vec3 s_b = texture(reflection_tex, clamp(refl_uv - vec2(blur_r, 0.0), vec2(0.002), vec2(0.998))).rgb;
		vec3 s_c = texture(reflection_tex, clamp(refl_uv + vec2(0.0, blur_r), vec2(0.002), vec2(0.998))).rgb;
		vec3 s_d = texture(reflection_tex, clamp(refl_uv - vec2(0.0, blur_r), vec2(0.002), vec2(0.998))).rgb;
		refl_c = refl_c * 0.40 + (s_a + s_b + s_c + s_d) * 0.15;
	}

	// Schlick Fresnel: strong mirror reflection at grazing street angles, see cracked asphalt looking straight down
	vec3 to_cam = CAMERA_POSITION_WORLD - v_world_pos;
	float cam_dist = length(to_cam);
	float ndotv = clamp(to_cam.y / max(cam_dist, 0.001), 0.0, 1.0);
	float fresnel = mix(0.24, 0.94, pow(1.0 - ndotv, 2.8));

	// Deep asphalt cracks break the mirror water film so cracks stay razor-clear!
	float surface_intact = 1.0 - crack_mask * 0.84;
	float wet_opacity = mix(0.16, 0.88, puddle_strength) * fresnel * surface_intact * reflection_boost * edge_fade;

	float fog_factor = smoothstep(fog_near, fog_far, cam_dist);
	vec3 final_col = mix(refl_c * mix(0.86, 1.08, puddle_strength), fog_color, fog_factor * 0.82);

	ALBEDO = final_col;
	ALPHA = clamp(wet_opacity * (1.0 - fog_factor * 0.58), 0.0, 0.90);
}
