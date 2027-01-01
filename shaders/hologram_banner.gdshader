shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;
// «Терминал-04» 3D Holographic Advertising Banner Shader (Godot 4.8)
// Lightweight additive shader with animated scanlines, subtle glitch, and Fresnel frame glow.
// Zero extra OmniLights required — safe for Android Vulkan Mobile 60 FPS target.

uniform sampler2D banner_tex : source_color, filter_linear_mipmap;
uniform vec3 primary_color : source_color = vec3(0.16, 0.88, 0.96);
uniform vec3 accent_color : source_color = vec3(1.0, 0.68, 0.22);
uniform float opacity : hint_range(0.0, 1.0) = 0.72;
uniform float scanline_density : hint_range(20.0, 240.0) = 110.0;
uniform float glitch_strength : hint_range(0.0, 0.05) = 0.012;
uniform float time_offset = 0.0;

float hash11(float p) {
	return fract(sin(p * 127.1) * 43758.5453);
}

void fragment() {
	float t = TIME + time_offset;

	// Subtle horizontal holographic jitter pulse
	float row_band = floor(UV.y * 18.0);
	float pulse = step(0.92, hash11(floor(t * 2.4) + row_band * 0.37));
	float shift = (hash11(row_band + floor(t * 14.0)) - 0.5) * 2.0 * glitch_strength * pulse;
	vec2 uv = clamp(vec2(UV.x + shift, UV.y), vec2(0.0), vec2(1.0));

	vec4 tex = texture(banner_tex, uv);
	float luma = dot(tex.rgb, vec3(0.299, 0.587, 0.114));

	// Crisp animated scanlines + slow vertical sweep beam
	float scan = 0.78 + 0.22 * sin(uv.y * scanline_density * 3.14159 - t * 4.5);
	float sweep = smoothstep(0.0, 0.12, 1.0 - abs(fract(uv.y - t * 0.22) - 0.5) * 6.0);

	// Soft outer frame border + bottom projector fade
	float edge_x = min(uv.x, 1.0 - uv.x);
	float edge_y = min(uv.y, 1.0 - uv.y);
	float border = smoothstep(0.025, 0.0, min(edge_x, edge_y));
	float bottom_fade = smoothstep(0.0, 0.12, 1.0 - uv.y);
	float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float fresnel = mix(0.65, 1.0, pow(1.0 - ndv, 1.5));

	// Subtle flicker
	float flicker = 0.90 + 0.10 * sin(t * 19.0 + sin(t * 5.3) * 2.0);

	vec3 tint = mix(primary_color, accent_color, smoothstep(0.45, 0.85, luma));
	vec3 col = mix(tint * (0.28 + luma * 0.95), tex.rgb * 1.15, 0.42);
	col += primary_color * border * 0.85;
	col += accent_color * sweep * 0.28;

	// Keep below harsh HDR blowout so Bloom stays crisp around edges
	ALBEDO = col * scan * flicker * 0.92;
	ALPHA = clamp((0.18 + luma * 0.72 + border * 0.65 + sweep * 0.18) * opacity * bottom_fade * fresnel * scan, 0.0, 0.88);
}
