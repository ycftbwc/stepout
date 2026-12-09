shader_type sky;

uniform vec4 u_sky_top_col : source_color = vec4(0.18, 0.42, 0.74, 1.0);
uniform vec4 u_horizon_col : source_color = vec4(0.62, 0.74, 0.86, 1.0);
uniform vec4 u_ground_col : source_color = vec4(0.14, 0.16, 0.18, 1.0);
uniform vec4 u_sun_col : source_color = vec4(1.0, 0.92, 0.78, 1.0);
uniform vec3 u_sun_dir = vec3(0.4, 0.7, -0.5);
uniform float u_cloud_cover : hint_range(0.0, 1.0) = 0.2;
uniform float u_night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float u_detail_level : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float y = dir.y;

	float sky_grad = pow(max(clamp(y, 0.0, 1.0), 1e-4), 0.55);
	vec3 sky_col = mix(u_horizon_col.rgb, u_sky_top_col.rgb, sky_grad);
	float ground_grad = pow(max(clamp(-y, 0.0, 1.0), 1e-4), 0.45);
	float below_horizon = 1.0 - smoothstep(-0.02, 0.02, y);
	vec3 base_col = mix(sky_col, mix(u_horizon_col.rgb * 0.65, u_ground_col.rgb, ground_grad), below_horizon);

	vec3 sun_d = normalize(u_sun_dir);
	float sun_dot = max(dot(dir, sun_d), 0.0);
	float sun_disc = smoothstep(0.9992, 0.9997, sun_dot);
	float s2 = sun_dot * sun_dot;
	float s4 = s2 * s2;
	float s8 = s4 * s4;
	float s10 = s8 * s2;
	float s24 = s8 * s8 * s8;
	float s72 = s24 * s24 * s24;
	float mie_halo = s10 * 0.35 + s72 * 0.55;
	float day_vis = 1.0 - u_night_factor * 0.85;
	// Subtle warm atmospheric Rayleigh horizon scatter toward u_sun_dir
	float horizon_band = exp(-abs(y) * 5.5) * (1.0 - below_horizon * 0.7);
	float sun_scatter = pow(max(sun_dot, 1e-4), 2.2) * horizon_band * (1.0 - u_night_factor * 0.80);
	base_col += u_sun_col.rgb * sun_scatter * 0.28;
	base_col += u_sun_col.rgb * (sun_disc * 2.2 + mie_halo) * day_vis * (1.0 - below_horizon * 0.85);

	float cloud_mask = 0.0;
	if (y > 0.015) {
		float eff_cover = max(u_cloud_cover, 0.14);
		vec2 cloud_uv = dir.xz / (y + 0.18) * 1.15 + vec2(TIME * 0.014, TIME * 0.005);
		float n = noise2d(cloud_uv);
		// Wispy cirrus layer (cheap 1-tap on low, 2-tap on high)
		vec2 cirrus_uv = dir.xz / (y + 0.25) * 2.4 + vec2(TIME * 0.008, -TIME * 0.004);
		float cirrus = noise2d(cirrus_uv);
		if (u_detail_level > 0.5) {
			n = n * 0.65 + noise2d(cloud_uv * 2.13 + vec2(13.1, 7.7)) * 0.35;
			cirrus = cirrus * 0.60 + noise2d(cirrus_uv * 2.31 + vec2(4.2, 9.5)) * 0.40;
		}
		float thresh = mix(0.50, 0.24, clamp(eff_cover + 0.20, 0.0, 1.0));
		float cumulus_mask = smoothstep(thresh, thresh + 0.26, n) * smoothstep(0.015, 0.16, y);
		float cirrus_mask = smoothstep(0.56, 0.82, cirrus) * smoothstep(0.04, 0.24, y) * 0.38;
		cloud_mask = clamp(cumulus_mask + cirrus_mask * (1.0 - cumulus_mask * 0.5), 0.0, 1.0);
		vec3 cloud_lit = mix(vec3(0.94, 0.96, 0.98), u_sun_col.rgb * 1.10, (s2 * sun_dot) * 0.55);
		cloud_lit = mix(cloud_lit, u_sky_top_col.rgb * 0.65, u_night_factor * 0.78);
		base_col = mix(base_col, cloud_lit, cloud_mask * mix(0.58, 0.76, eff_cover));
	}

	if (u_night_factor > 0.35 && y > 0.05) {
		vec2 star_pos = (dir.xz / (y + 0.35)) * 110.0;
		vec2 star_id = floor(star_pos);
		vec2 star_f = fract(star_pos) - 0.5;
		float star_val = hash21(star_id);
		float star_on = step(0.991, star_val);
		float star_dot = 1.0 - smoothstep(0.04, 0.28, length(star_f));
		float star_fade = smoothstep(0.35, 0.85, u_night_factor) * smoothstep(0.05, 0.25, y) * (1.0 - cloud_mask);
		base_col += vec3(0.88, 0.93, 1.0) * star_on * star_dot * star_fade * 0.85;
	}

	COLOR = base_col;
}
