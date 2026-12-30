shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;
// Delicate Volumetric Rain-Lit Light Cone Shader (v1.7.0 — matching web Photo 3!):
// Stays below HDR bloom threshold so streetlamp cones look like crisp atmospheric rain shafts
// instead of blinding solid orange fog walls.

uniform vec3 cone_color : source_color = vec3(1.0, 0.72, 0.40);
uniform float opacity = 0.11;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = pow(ndv, 2.2);

	float h = 1.0 - UV.y;
	float height_fade = smoothstep(0.0, 0.38, h) * pow(max(h, 0.001), 1.15);
	float bulb_core = smoothstep(0.78, 1.0, h) * 0.32;

	float col_a = floor(UV.x * 36.0);
	float seed_a = hash21(vec2(col_a, 3.7));
	float flow_a = fract(UV.y * 5.0 - TIME * (2.0 + seed_a * 1.1) + seed_a * 10.0);
	float streak_a = smoothstep(0.0, 0.07, flow_a) * smoothstep(0.28, 0.07, flow_a);

	float rain_mod = 0.85 + 0.30 * streak_a;
	float alpha = clamp((height_fade + bulb_core) * edge * opacity * rain_mod, 0.0, 0.24);
	// Keep sub-HDR (<1.05) so Bloom only halos the actual bulb, never blowing out the entire cone!
	ALBEDO = cone_color * (0.78 + bulb_core * 0.30);
	ALPHA = alpha;
}
