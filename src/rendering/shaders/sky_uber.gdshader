shader_type sky;

uniform vec4 u_sky_top_col : source_color = vec4(0.32, 0.52, 0.78, 1.0);
uniform vec4 u_horizon_col : source_color = vec4(0.72, 0.79, 0.86, 1.0);
uniform vec4 u_ground_col : source_color = vec4(0.14, 0.16, 0.18, 1.0);
uniform vec4 u_sun_col : source_color = vec4(1.0, 0.92, 0.78, 1.0);
uniform vec3 u_sun_dir = vec3(0.4, 0.7, -0.5);
uniform float u_cloud_cover : hint_range(0.0, 1.0) = 0.2;
uniform float u_night_factor : hint_range(0.0, 1.0) = 0.0;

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

float fbm2(vec2 p) {
	float v = 0.5 * noise2d(p);
	v += 0.25 * noise2d(p * 2.07 + vec2(13.1, 7.7));
	return v / 0.75;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float y = dir.y;

	float sky_grad = pow(clamp(y, 0.0, 1.0), 0.55);
	vec3 sky_col = mix(u_horizon_col.rgb, u_sky_top_col.rgb, sky_grad);
	float ground_grad = pow(clamp(-y, 0.0, 1.0), 0.45);
	float below_horizon = smoothstep(0.02, -0.02, y);
	vec3 base_col = mix(sky_col, mix(u_horizon_col.rgb * 0.65, u_ground_col.rgb, ground_grad), below_horizon);

	vec3 sun_d = normalize(u_sun_dir);
	float sun_dot = max(dot(dir, sun_d), 0.0);
	float sun_disc = smoothstep(0.9992, 0.9997, sun_dot);
	float mie_halo = pow(sun_dot, 10.0) * 0.35 + pow(sun_dot, 72.0) * 0.55;
	float day_vis = 1.0 - u_night_factor * 0.85;
	base_col += u_sun_col.rgb * (sun_disc * 2.2 + mie_halo) * day_vis * (1.0 - below_horizon * 0.85);

	if (y > 0.01 && u_cloud_cover > 0.01) {
		vec2 cloud_uv = dir.xz / (y + 0.18) * 1.15 + vec2(TIME * 0.015, TIME * 0.006);
		float n = fbm2(cloud_uv);
		float thresh = mix(0.76, 0.30, u_cloud_cover);
		float cloud_mask = smoothstep(thresh, thresh + 0.22, n);
		cloud_mask *= smoothstep(0.01, 0.18, y);

		vec3 cloud_lit = mix(u_horizon_col.rgb * 1.08, u_sun_col.rgb * 1.12, pow(sun_dot, 4.0) * 0.65);
		cloud_lit = mix(cloud_lit, u_sky_top_col.rgb * 0.65, u_night_factor * 0.78);
		base_col = mix(base_col, cloud_lit, cloud_mask * 0.76);
	}

	if (u_night_factor > 0.35 && y > 0.05) {
		vec2 star_pos = (dir.xz / (y + 0.35)) * 110.0;
		vec2 star_id = floor(star_pos);
		vec2 star_f = fract(star_pos) - 0.5;
		float star_val = hash21(star_id);
		float star_on = step(0.991, star_val);
		float star_dot = smoothstep(0.28, 0.04, length(star_f));
		float star_twinkle = 0.78 + 0.22 * sin(TIME * 2.3 + star_val * 62.8);
		float star_fade = smoothstep(0.35, 0.85, u_night_factor) * smoothstep(0.05, 0.25, y);
		base_col += vec3(0.88, 0.93, 1.0) * star_on * star_dot * star_twinkle * star_fade * 0.85;
	}

	COLOR = base_col;
}
