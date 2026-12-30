shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Exact 1:1 Web PBR Cracked Wet Asphalt Shader (v1.6.0 Mobile Artifact-Free):
// Samples 512x512 asphalt_albedo / asphalt_normal / asphalt_roughness / asphalt_mask (R=puddle, G=crack)
// at 6.0m world-space tiling. Raindrop micro-ripples are subtle & confined strictly to deep puddle centers
// so damp asphalt never exhibits wavy "moving water" normal artifacts!

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mask_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float world_tile_size = 6.0;
uniform float rain_ripple_strength = 0.035;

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

	// R = puddle wetness (0.20..0.98), G = deep crack mask (0..1)
	float puddle = smoothstep(0.38, 0.86, mask_rg.r);
	float deep_puddle = smoothstep(0.55, 0.90, mask_rg.r);
	float crack_mask = clamp(mask_rg.g, 0.0, 1.0);

	// Delicate, sparse raindrop rings strictly inside deep puddle basins (zero whole-road wave shimmer!)
	vec2 rc1 = floor(v_world_pos.xz * 0.78);
	vec2 rf1 = fract(v_world_pos.xz * 0.78) - 0.5;
	float s1 = hash21(rc1);
	float p1 = fract(TIME * (0.95 + s1 * 0.45) + s1 * 6.283);
	float d1 = length(rf1);
	float active_drop = step(0.45, s1);
	float ring1 = sin((d1 - p1 * 0.36) * 28.0) * exp(-abs(d1 - p1 * 0.36) * 22.0) * (1.0 - p1) * active_drop;
	float rip = ring1 * deep_puddle * (1.0 - crack_mask * 0.92) * rain_ripple_strength;

	vec3 n_xy = nmap * 2.0 - 1.0;
	n_xy.xy = mix(n_xy.xy, n_xy.xy * 0.20, puddle * (1.0 - crack_mask));
	n_xy.xy += vec2(rip, rip * 0.85);
	NORMAL_MAP = normalize(vec3(n_xy.xy, max(0.25, n_xy.z))) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.12;

	col *= mix(1.0, 0.78, crack_mask * 0.65);

	ALBEDO = col;
	ROUGHNESS = clamp(mix(r_tex * 0.94, 0.07, puddle * (1.0 - crack_mask * 0.9)), 0.06, 0.96);
	METALLIC = mix(0.06, 0.20, puddle * (1.0 - crack_mask));
	SPECULAR = mix(0.38, 0.86, puddle * (1.0 - crack_mask));
}
