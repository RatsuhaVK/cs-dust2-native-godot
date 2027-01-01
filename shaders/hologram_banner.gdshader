shader_type spatial;
render_mode blend_mix, depth_prepass_alpha, cull_disabled, unshaded, shadows_disabled;

uniform sampler2D banner_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 tint : source_color = vec4(0.16, 0.88, 0.96, 1.0);
uniform vec3 accent_color : source_color = vec3(1.0, 0.62, 0.18);
uniform float opacity : hint_range(0.0, 1.0) = 0.7;
uniform bool beam_mode = false;

void fragment() {
	if (beam_mode) {
		float beam_fade = smoothstep(0.0, 0.18, UV.y) * (1.0 - smoothstep(0.72, 1.0, UV.y));
		float beam_width = 0.35 + 0.65 * sin(UV.x * 6.28318 + TIME * 1.7);
		float pulse = 0.78 + 0.22 * sin(TIME * 2.8 + UV.y * 16.0);
		ALBEDO = mix(tint.rgb, accent_color, smoothstep(0.72, 0.98, UV.y));
		EMISSION = ALBEDO * 1.7;
		ALPHA = opacity * beam_fade * beam_width * pulse * 0.24;
	} else {
		vec4 source = texture(banner_texture, UV);
		float scanline = 0.84 + 0.16 * sin(UV.y * 420.0 + TIME * 8.0);
		float scan = 1.0 - smoothstep(0.0, 0.012, abs(UV.y - fract(TIME * 0.11)));
		float border = step(UV.x, 0.012) + step(0.988, UV.x) + step(UV.y, 0.018) + step(0.982, UV.y);
		vec3 color = source.rgb * tint.rgb * 1.45;
		color = mix(color, accent_color * 1.5, clamp(border, 0.0, 1.0) * 0.75);
		color += accent_color * scan * 0.22;
		ALBEDO = color * scanline;
		EMISSION = color * (0.9 + scan * 0.6);
		ALPHA = source.a * opacity * (0.92 + scan * 0.08);
	}
}
