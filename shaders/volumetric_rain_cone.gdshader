shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;
// Volumetric Rain-Lit Light Cone Shader (v1.5.0):
// Renders soft atmospheric light shafts cutting through falling rain under streetlamps & car headlights.

uniform vec3 cone_color : source_color = vec3(1.0, 0.68, 0.32);
uniform float opacity = 0.26;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	// Soft view-angle Fresnel edge fade so cone never looks like a hard geometric shell
	float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = pow(ndv, 1.65);

	// Vertical attenuation: intense hot scatter near bulb/headlight, smooth air mist dissipation toward asphalt
	float h = 1.0 - UV.y;
	float height_fade = smoothstep(0.0, 0.28, h) * pow(max(h, 0.001), 0.72);
	float bulb_core = smoothstep(0.72, 1.0, h) * 0.68;

	// Dual-layer falling rain streaks illuminated inside the volumetric beam
	float col_a = floor(UV.x * 36.0);
	float seed_a = hash21(vec2(col_a, 3.7));
	float flow_a = fract(UV.y * 5.0 - TIME * (2.0 + seed_a * 1.1) + seed_a * 10.0);
	float streak_a = smoothstep(0.0, 0.07, flow_a) * smoothstep(0.30, 0.07, flow_a);

	float col_b = floor(UV.x * 64.0 + 11.0);
	float seed_b = hash21(vec2(col_b, 9.1));
	float flow_b = fract(UV.y * 7.5 - TIME * (2.7 + seed_b * 1.3) + seed_b * 17.0);
	float streak_b = smoothstep(0.0, 0.06, flow_b) * smoothstep(0.24, 0.06, flow_b);

	float rain_mod = 0.80 + 0.42 * streak_a + 0.26 * streak_b;

	float alpha = clamp((height_fade + bulb_core) * edge * opacity * rain_mod, 0.0, 0.68);
	// HDR energy > 1.0 near bulb triggers gentle cinema bloom halo!
	ALBEDO = cone_color * (1.38 + bulb_core * 0.85);
	ALPHA = alpha;
}
