shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, specular_schlick_ggx;

uniform vec4 glass_tint : source_color = vec4(0.55, 0.78, 0.92, 0.30);
uniform int hit_count = 0;
uniform vec4 hit_0 = vec4(0.5, 0.5, 0.0, 0.0); // xy = local UV, z = crack radius, w = hole radius
uniform vec4 hit_1 = vec4(0.5, 0.5, 0.0, 0.0);
uniform vec4 hit_2 = vec4(0.5, 0.5, 0.0, 0.0);
uniform vec4 hit_3 = vec4(0.5, 0.5, 0.0, 0.0);
uniform vec4 hit_4 = vec4(0.5, 0.5, 0.0, 0.0);
uniform vec4 hit_5 = vec4(0.5, 0.5, 0.0, 0.0);
uniform vec2 pane_aspect = vec2(1.0, 1.0);

float eval_hit_crack(vec2 uv, vec4 h, out float hole_mask) {
	hole_mask = 0.0;
	if (h.z <= 0.001) return 0.0;
	vec2 d = (uv - h.xy) * pane_aspect;
	float dist = length(d);
	if (dist > h.z * 1.15) return 0.0;
	if (h.w > 0.001 && dist < h.w) {
		hole_mask = 1.0;
		return 0.0;
	}
	float ang = atan(d.y, d.x);
	float spokes = abs(sin(ang * 9.0 + h.x * 13.0));
	float rings = abs(sin(dist * 46.0 + spokes * 1.4));
	float web = smoothstep(0.92, 0.99, spokes) + smoothstep(0.93, 0.995, rings) * 0.65;
	float falloff = 1.0 - smoothstep(0.0, h.z, dist);
	return clamp(web * falloff, 0.0, 1.0);
}

void fragment() {
	float crack = 0.0;
	float hole = 0.0;
	float hmask = 0.0;

	if (hit_count > 0) { crack = max(crack, eval_hit_crack(UV, hit_0, hmask)); hole = max(hole, hmask); }
	if (hit_count > 1) { crack = max(crack, eval_hit_crack(UV, hit_1, hmask)); hole = max(hole, hmask); }
	if (hit_count > 2) { crack = max(crack, eval_hit_crack(UV, hit_2, hmask)); hole = max(hole, hmask); }
	if (hit_count > 3) { crack = max(crack, eval_hit_crack(UV, hit_3, hmask)); hole = max(hole, hmask); }
	if (hit_count > 4) { crack = max(crack, eval_hit_crack(UV, hit_4, hmask)); hole = max(hole, hmask); }
	if (hit_count > 5) { crack = max(crack, eval_hit_crack(UV, hit_5, hmask)); hole = max(hole, hmask); }

	if (hole > 0.5) {
		discard;
	}

	float fresnel = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.5);
	vec3 col = mix(glass_tint.rgb, vec3(0.92, 0.97, 1.0), clamp(crack * 0.85 + fresnel * 0.35, 0.0, 1.0));
	float alpha = clamp(glass_tint.a + fresnel * 0.28 + crack * 0.62, 0.14, 0.94);

	ALBEDO = col;
	ALPHA = alpha;
	ROUGHNESS = mix(0.08, 0.65, crack);
	METALLIC = 0.08;
	SPECULAR = 0.9;
}
