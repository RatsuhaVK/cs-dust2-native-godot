shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Exact 1:1 Web PBR Cracked Wet Asphalt Shader (v1.5.0):
// Samples extracted 512x512 asphalt_albedo / asphalt_normal / asphalt_roughness / asphalt_mask
// (R = puddle wetness, G = crack depth) at 6.0m world-space tiling with raindrop ripples inside puddles.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float world_tile_size = 6.0;
uniform float rain_ripple_strength = 0.16;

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
	vec2 uv = v_world_pos.xz / world_tile_size;

	vec3 col = texture(albedo_tex, uv).rgb;
	vec3 nmap = texture(normal_tex, uv).rgb;
	float r_tex = texture(roughness_tex, uv).r;
	vec2 mask_rg = texture(mask_tex, uv).rg;

	// R = puddle wetness (0.2..1.0), G = deep crack mask (0..1)
	float puddle = clamp((mask_rg.r - 0.22) * 1.32, 0.0, 1.0);
	float crack_mask = clamp(mask_rg.g, 0.0, 1.0);

	// Dual-scale animated raindrop ripple rings strictly inside wet puddles (never washes out cracks!)
	vec2 rc1 = floor(v_world_pos.xz * 0.92);
	vec2 rf1 = fract(v_world_pos.xz * 0.92) - 0.5;
	float s1 = hash21(rc1);
	float p1 = fract(TIME * (1.15 + s1 * 0.65) + s1 * 6.283);
	float d1 = length(rf1);
	float ring1 = sin((d1 - p1 * 0.44) * 38.0) * exp(-abs(d1 - p1 * 0.44) * 18.0) * (1.0 - p1);

	vec2 rc2 = floor(v_world_pos.xz * 1.48 + vec2(13.7, 7.3));
	vec2 rf2 = fract(v_world_pos.xz * 1.48 + vec2(13.7, 7.3)) - 0.5;
	float s2 = hash21(rc2);
	float p2 = fract(TIME * (1.45 + s2 * 0.70) + s2 * 6.283);
	float d2 = length(rf2);
	float ring2 = sin((d2 - p2 * 0.42) * 42.0) * exp(-abs(d2 - p2 * 0.42) * 20.0) * (1.0 - p2);

	float rip = (ring1 + ring2 * 0.65) * puddle * (1.0 - crack_mask * 0.85) * rain_ripple_strength;

	vec3 n_xy = nmap * 2.0 - 1.0;
	// Flatten micro-grit inside smooth puddle water, keep deep cracks sharp!
	n_xy.xy = mix(n_xy.xy, n_xy.xy * 0.25, puddle * (1.0 - crack_mask));
	n_xy.xy += vec2(rip, rip * 0.85);
	NORMAL_MAP = normalize(vec3(n_xy.xy, max(0.22, n_xy.z))) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.18;

	// Deepen cracks slightly for crisp wet contrast
	col *= mix(1.0, 0.78, crack_mask * 0.65);

	ALBEDO = col;
	ROUGHNESS = clamp(mix(r_tex * 0.94, 0.06, puddle * (1.0 - crack_mask * 0.9)), 0.05, 0.96);
	METALLIC = mix(0.08, 0.26, puddle * (1.0 - crack_mask));
	SPECULAR = mix(0.42, 0.92, puddle * (1.0 - crack_mask));
}
