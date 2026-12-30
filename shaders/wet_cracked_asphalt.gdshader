shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Exact 1:1 Web PBR Cracked Wet Asphalt Shader:
// Samples the extracted 512x512 web asphalt_albedo / asphalt_normal / asphalt_roughness maps
// at exact 6.0m world-space tiling with subtle animated rain ripples restricted strictly to puddles.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float world_tile_size = 6.0;
uniform float rain_ripple_strength = 0.14;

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

	// Puddles are areas where web roughnessMap is dark (< 0.35)
	float puddle = clamp((0.42 - r_tex) * 2.6, 0.0, 1.0);

	// Subtle crisp raindrop ripples ONLY inside puddles (never washes out asphalt cracks!)
	vec2 rc = floor(v_world_pos.xz * 0.95);
	vec2 rf = fract(v_world_pos.xz * 0.95) - 0.5;
	float seed = hash21(rc);
	float phase = fract(TIME * (1.1 + seed * 0.65) + seed * 6.28);
	float dist = length(rf);
	float ring = sin((dist - phase * 0.42) * 38.0) * exp(-abs(dist - phase * 0.42) * 18.0) * (1.0 - phase);
	float rip = ring * puddle * rain_ripple_strength;

	vec3 n_xy = nmap * 2.0 - 1.0;
	n_xy.xy += vec2(rip, rip * 0.85);
	NORMAL_MAP = normalize(vec3(n_xy.xy, max(0.2, n_xy.z))) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.05;

	ALBEDO = col;
	ROUGHNESS = clamp(r_tex * 0.92, 0.06, 0.96);
	METALLIC = mix(0.08, 0.24, puddle);
	SPECULAR = mix(0.42, 0.88, puddle);
}
