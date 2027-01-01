shader_type sky;
// «Терминал-04» Mysterious Storm Sky for Godot 4.8 (Forward+ & Vulkan Mobile)
// - Dense slate-charcoal storm clouds lit from within by pale teal & amber atmospheric glow
// - Faint curved electromagnetic aurora arcs (no generic stars, no bright sun)
// - Colossal shattered orbital ring silhouette emerging through high-altitude mist
// - Preserves static AT_CUBEMAP_PASS IBL and lightning_flash uniforms

uniform float lightning_flash : hint_range(0.0, 1.5) = 0.0;
uniform vec3 lightning_dir = vec3(0.4, 0.5, -0.75);
uniform vec3 ring_dir = vec3(-0.34, 0.30, -0.89);
uniform float ring_radius : hint_range(0.18, 0.65) = 0.34;
uniform float aurora_strength : hint_range(0.0, 1.0) = 0.62;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash(i + vec2(0.0, 0.0)), hash(i + vec2(1.0, 0.0)), u.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.54;
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	for (int i = 0; i < 4; i++) {
		v += a * noise(p);
		p = rot * p * 2.04 + vec2(13.7, 9.2);
		a *= 0.50;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float elev = clamp(dir.y, 0.0, 1.0);

	// Linear-space slate-charcoal overcast base (70% slate / 20% muted teal / 10% warm amber)
	vec3 horizon_col = vec3(0.082, 0.118, 0.132);
	vec3 mid_sky_col = vec3(0.036, 0.060, 0.072);
	vec3 zenith_col  = vec3(0.015, 0.026, 0.036);
	vec3 sky = mix(horizon_col, mid_sky_col, smoothstep(0.0, 0.30, elev));
	sky = mix(sky, zenith_col, smoothstep(0.24, 0.86, elev));

	// Hidden ionospheric teal + amber core glow behind the clouds (not a sun disk)
	vec3 glow_dir = normalize(vec3(0.18, 0.36, -0.91));
	float core_glow = pow(max(dot(dir, glow_dir), 0.0), 4.0);
	sky += vec3(0.050, 0.105, 0.098) * core_glow * smoothstep(0.02, 0.38, elev);
	sky += vec3(0.036, 0.028, 0.014) * pow(max(dot(dir, normalize(vec3(0.35, 0.22, -0.90))), 0.0), 8.0);

	if (AT_CUBEMAP_PASS) {
		vec3 ground_bounce = vec3(0.028, 0.042, 0.048);
		COLOR = dir.y < 0.0 ? mix(horizon_col * 0.65, ground_bounce, clamp(-dir.y * 2.2, 0.0, 1.0)) : sky;
	} else {
		// Distant shattered orbital ring silhouette (fades naturally into mist)
		if (dir.y > 0.02) {
			vec3 rd = normalize(ring_dir);
			vec3 tangent = normalize(cross(vec3(0.0, 1.0, 0.0), rd));
			vec3 bitan = cross(rd, tangent);
			vec2 rp = vec2(dot(dir - rd * dot(dir, rd), tangent), dot(dir - rd * dot(dir, rd), bitan));
			float ang = atan(rp.y, rp.x);
			float d = length(rp);
			float ring_band = smoothstep(0.030, 0.010, abs(d - ring_radius));
			float ring_inner = smoothstep(0.014, 0.004, abs(d - (ring_radius - 0.032))) * 0.45;
			// Break segments for "shattered megastructure" look
			float gap_mask = smoothstep(0.32, 0.48, noise(vec2(ang * 3.8, 1.7)));
			float top_break = 1.0 - smoothstep(0.08, 0.24, abs(ang - 1.35));
			float facing = smoothstep(0.15, 0.65, dot(dir, rd));
			float ring_vis = (ring_band + ring_inner) * gap_mask * (1.0 - top_break * 0.92) * facing * smoothstep(0.02, 0.14, elev);
			// Dark silhouette against the bioluminescent haze
			sky = mix(sky, vec3(0.012, 0.020, 0.026), ring_vis * 0.78);
		}

		// Faint rippling electromagnetic aurora bands high in the storm
		if (dir.y > 0.06) {
			vec2 a_uv = dir.xz / (dir.y + 0.45);
			float wave = sin(a_uv.x * 2.6 + fbm(a_uv * 1.4 + vec2(TIME * 0.020, 0.0)) * 3.2);
			float band = smoothstep(0.22, 0.88, 1.0 - abs(wave - 0.18));
			float aurora_mask = smoothstep(0.08, 0.34, elev) * (1.0 - smoothstep(0.68, 0.96, elev));
			vec3 aurora_col = mix(vec3(0.055, 0.24, 0.22), vec3(0.18, 0.14, 0.06), smoothstep(-0.3, 0.5, sin(a_uv.x * 1.3 + TIME * 0.03)));
			sky += aurora_col * band * aurora_mask * aurora_strength * 0.35;
		}

		// Dense swirling storm clouds lit from within
		if (dir.y > 0.005) {
			vec2 cloud_uv = dir.xz / (dir.y + 0.30);
			vec2 drift1 = vec2(TIME * 0.014, TIME * 0.007);
			vec2 drift2 = vec2(-TIME * 0.009, TIME * 0.012);

			float c_base = fbm(cloud_uv * 1.35 + drift1);
			float c_detail = fbm(cloud_uv * 2.85 + drift2);
			float cloud_val = c_base * 0.66 + c_detail * 0.40;
			float cloud_density = smoothstep(0.34, 0.74, cloud_val);

			vec3 cloud_bright = vec3(0.132, 0.176, 0.188);
			vec3 cloud_belly  = vec3(0.012, 0.020, 0.028);
			float belly_shade = smoothstep(0.36, 0.78, c_base * 0.8 + c_detail * 0.25);
			vec3 cloud_col = mix(cloud_bright, cloud_belly, belly_shade * 0.90);

			// Internal bioluminescent teal & amber rim scatter
			cloud_col += vec3(0.058, 0.115, 0.105) * core_glow * (1.0 - belly_shade * 0.65);
			cloud_col += vec3(0.034, 0.026, 0.014) * pow(max(dot(dir, glow_dir), 0.0), 3.0) * (1.0 - belly_shade);

			float bolt_align = pow(max(dot(dir, normalize(lightning_dir)), 0.0), 5.0);
			float cloud_scatter = lightning_flash * (0.10 + 0.42 * bolt_align) * (0.45 + 0.55 * cloud_density);
			cloud_col += vec3(0.18, 0.36, 0.42) * cloud_scatter;

			float horizon_fade = smoothstep(0.005, 0.10, elev);
			sky = mix(sky, cloud_col, cloud_density * 0.88 * horizon_fade);
		}

		sky += vec3(0.06, 0.12, 0.14) * lightning_flash * (0.35 + 0.65 * elev);
		COLOR = min(sky, vec3(0.62, 0.72, 0.76));
	}
}
