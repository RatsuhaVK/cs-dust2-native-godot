shader_type sky;
// Direct 1:1 Linear-Calibrated Port of Web Overcast Rainy Storm Sky (matching Photo 3!):
// True physical linear-space slate colors (fixes 3x sRGB-as-Linear overexposure on sky, walls & puddles!)
// Returns static moody overcast hemisphere during AT_CUBEMAP_PASS (zero realtime IBL shimmer!).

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

	// True LINEAR-space moody rainy overcast sky (matches web sRGB #526476 -> #243043!)
	vec3 horizon_col = vec3(0.088, 0.128, 0.178);
	vec3 mid_sky_col = vec3(0.042, 0.068, 0.105);
	vec3 zenith_col  = vec3(0.018, 0.030, 0.052);
	vec3 sky = mix(horizon_col, mid_sky_col, smoothstep(0.0, 0.28, elev));
	sky = mix(sky, zenith_col, smoothstep(0.24, 0.84, elev));

	// A distant orbital body and its illuminated ring anchor the Terminal-04 skyline.
	vec3 orbit_dir = normalize(vec3(-0.36, 0.64, -0.68));
	float orbit_angle = acos(clamp(dot(dir, orbit_dir), -1.0, 1.0));
	float planet = 1.0 - smoothstep(0.034, 0.038, orbit_angle);
	float ring = smoothstep(0.040, 0.043, orbit_angle) * (1.0 - smoothstep(0.057, 0.061, orbit_angle));
	float ring_noise = 0.72 + 0.28 * noise(dir.xz * 210.0 + dir.yy * 73.0);
	sky = mix(sky, vec3(0.12, 0.30, 0.38), ring * ring_noise * 0.84);
	sky = mix(sky, vec3(0.025, 0.075, 0.105), planet);
	float atmosphere = 1.0 - smoothstep(0.038, 0.051, orbit_angle);
	sky += vec3(0.025, 0.19, 0.24) * atmosphere * (1.0 - planet) * 0.7;

	// Subtle warm diffused daylight break behind the storm clouds
	vec3 sun_dir = normalize(vec3(0.42, 0.58, 0.34));
	float sun_glow = pow(max(dot(dir, sun_dir), 0.0), 5.0);
	sky += vec3(0.055, 0.048, 0.036) * sun_glow * smoothstep(0.02, 0.35, elev);

	if (AT_CUBEMAP_PASS) {
		vec3 ground_bounce = vec3(0.035, 0.048, 0.068);
		COLOR = dir.y < 0.0 ? mix(horizon_col * 0.65, ground_bounce, clamp(-dir.y * 2.2, 0.0, 1.0)) : sky;
	} else {
		if (dir.y > 0.005) {
			vec2 cloud_uv = dir.xz / (dir.y + 0.30);
			vec2 drift1 = vec2(TIME * 0.016, TIME * 0.008);
			vec2 drift2 = vec2(-TIME * 0.010, TIME * 0.013);

			float c_base = fbm(cloud_uv * 1.35 + drift1);
			float c_detail = fbm(cloud_uv * 2.85 + drift2);
			float cloud_val = c_base * 0.66 + c_detail * 0.40;
			float cloud_density = smoothstep(0.34, 0.74, cloud_val);

			vec3 cloud_bright = vec3(0.155, 0.192, 0.238);
			vec3 cloud_belly  = vec3(0.014, 0.022, 0.036);
			float belly_shade = smoothstep(0.36, 0.78, c_base * 0.8 + c_detail * 0.25);
			vec3 cloud_col = mix(cloud_bright, cloud_belly, belly_shade * 0.90);

			cloud_col += vec3(0.045, 0.040, 0.030) * sun_glow * (1.0 - belly_shade * 0.7);

			float bolt_align = pow(max(dot(dir, normalize(lightning_dir)), 0.0), 5.0);
			float cloud_scatter = lightning_flash * (0.12 + 0.48 * bolt_align) * (0.45 + 0.55 * cloud_density);
			cloud_col += vec3(0.22, 0.34, 0.58) * cloud_scatter;

			float horizon_fade = smoothstep(0.005, 0.10, elev);
			sky = mix(sky, cloud_col, cloud_density * 0.92 * horizon_fade);
		}

		// Reapply the orbital silhouette above the moving cloud layer.
		sky = mix(sky, vec3(0.025, 0.075, 0.105), planet);
		sky += vec3(0.025, 0.19, 0.24) * atmosphere * (1.0 - planet) * 0.7;
		sky += vec3(0.12, 0.30, 0.38) * ring * ring_noise * 0.84;
		sky += vec3(0.07, 0.10, 0.18) * lightning_flash * (0.35 + 0.65 * elev);
		COLOR = min(sky, vec3(0.65, 0.74, 0.86));
	}
}
