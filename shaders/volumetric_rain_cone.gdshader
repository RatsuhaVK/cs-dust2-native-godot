shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;

uniform vec3 cone_color : source_color = vec3(1.0, 0.68, 0.32);
uniform float opacity = 0.19;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	float edge = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 1.75);
	float h = 1.0 - UV.y; // 1 near bulb, 0 near ground
	float height_fade = smoothstep(0.0, 0.32, h) * pow(max(h, 0.001), 0.85);
	float bulb_core = smoothstep(0.75, 1.0, h) * 0.45;

	// Animated falling rain streaks illuminated inside the volumetric cone
	float col_id = floor(UV.x * 32.0);
	float seed = hash21(vec2(col_id, 3.7));
	float flow = fract(UV.y * 4.5 - TIME * (1.8 + seed * 0.9) + seed * 10.0);
	float streak = smoothstep(0.0, 0.08, flow) * smoothstep(0.32, 0.08, flow);
	float rain_mod = 0.84 + 0.36 * streak;

	float alpha = clamp((height_fade + bulb_core) * edge * opacity * rain_mod, 0.0, 0.58);
	ALBEDO = cone_color * (1.25 + bulb_core);
	ALPHA = alpha;
}
