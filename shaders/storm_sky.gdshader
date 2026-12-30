shader_type sky;
// Direct 1:1 port of web map-fx.js createStormSkyAndClouds overcast rainy storm sky shader.
// Mobile Vulkan Fix (v1.6.0): Returns a static, artifact-free overcast hemisphere gradient during
// AT_CUBEMAP_PASS so Godot never bakes drifting clouds into realtime IBL ("moving water" wall shimmer!).

uniform float lightning_flash : hint_range(0.0, 1.5) = 0.0;
uniform vec3 lightning_dir = vec3(0.4, 0.5, -0.75);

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

	// Linear-space overcast rainy daylight gradient (misty horizon -> brooding slate zenith)
	vec3 horizon_col = vec3(0.32, 0.38, 0.46);
	vec3 mid_sky_col = vec3(0.20, 0.26, 0.34);
	vec3 zenith_col  = vec3(0.11, 0.15, 0.22);
	vec3 sky = mix(horizon_col, mid_sky_col, smoothstep(0.0, 0.26, elev));
	sky = mix(sky, zenith_col, smoothstep(0.22, 0.82, elev));

	// Subtle warm diffused daylight break behind the cloud deck
	vec3 sun_dir = normalize(vec3(0.42, 0.58, 0.34));
	float sun_glow = pow(max(dot(dir, sun_dir), 0.0), 5.0);
	sky += vec3(0.14, 0.13, 0.10) * sun_glow * smoothstep(0.02, 0.35, elev);

	// During IBL radiance cubemap bake, return clean static overcast sky with zero moving cloud noise!
	if (AT_CUBEMAP_PASS) {
		vec3 ground_bounce = vec3(0.14, 0.17, 0.22);
		COLOR = dir.y < 0.0 ? mix(horizon_col * 0.75, ground_bounce, clamp(-dir.y * 2.2, 0.0, 1.0)) : sky;
	} else {
		if (dir.y > 0.005) {
			vec2 cloud_uv = dir.xz / (dir.y + 0.30);
			vec2 drift1 = vec2(TIME * 0.016, TIME * 0.008);
			vec2 drift2 = vec2(-TIME * 0.010, TIME * 0.013);

			float c_base = fbm(cloud_uv * 1.35 + drift1);
			float c_detail = fbm(cloud_uv * 2.85 + drift2);
			float cloud_val = c_base * 0.66 + c_detail * 0.40;
			float cloud_density = smoothstep(0.34, 0.74, cloud_val);

			vec3 cloud_bright = vec3(0.46, 0.51, 0.58);
			vec3 cloud_belly  = vec3(0.065, 0.088, 0.128);
			float belly_shade = smoothstep(0.36, 0.78, c_base * 0.8 + c_detail * 0.25);
			vec3 cloud_col = mix(cloud_bright, cloud_belly, belly_shade * 0.90);

			cloud_col += vec3(0.11, 0.10, 0.08) * sun_glow * (1.0 - belly_shade * 0.7);

			float bolt_align = pow(max(dot(dir, normalize(lightning_dir)), 0.0), 5.0);
			float cloud_scatter = lightning_flash * (0.14 + 0.58 * bolt_align) * (0.45 + 0.55 * cloud_density);
			cloud_col += vec3(0.30, 0.42, 0.68) * cloud_scatter;

			float horizon_fade = smoothstep(0.005, 0.10, elev);
			sky = mix(sky, cloud_col, cloud_density * 0.94 * horizon_fade);
		}

		sky += vec3(0.10, 0.14, 0.22) * lightning_flash * (0.35 + 0.65 * elev);
		COLOR = min(sky, vec3(0.92, 0.95, 0.99));
	}
}
