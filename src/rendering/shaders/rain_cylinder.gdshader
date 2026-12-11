shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;

uniform float u_rain_intensity : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

// Evaluates a single rain-streak layer with per-column randomized speed, phase,
// length variation, and tapered drop tail. Returns vec2(streak_intensity, tip_glint).
vec2 rain_layer(vec2 base_uv, float col_scale, float row_scale, float speed, float width, float threshold) {
	float col_id = floor(base_uv.x * col_scale);
	float col_rnd = hash21(vec2(col_id, col_scale * 0.13));
	float speed_mul = 0.85 + 0.32 * hash21(vec2(col_id, 17.3));
	float phase_off = hash21(vec2(col_id, 43.7)) * 10.0;

	vec2 uv = vec2(base_uv.x * col_scale, base_uv.y * row_scale - TIME * speed * speed_mul + phase_off);
	vec2 cell = floor(uv);
	vec2 f = fract(uv);

	float rnd = hash21(vec2(cell.x, floor(cell.y * 0.45) + col_rnd * 7.0));
	float rnd_off = (hash21(vec2(cell.x, cell.y * 0.25 + 3.1)) - 0.5) * 0.36;
	float len_var = 0.72 + 0.28 * hash21(vec2(cell.x + 11.0, floor(cell.y * 0.5)));

	float streak_x = 1.0 - smoothstep(0.0, width, abs(f.x - (0.5 + rnd_off)));
	float fy = clamp(f.y / len_var, 0.0, 1.0);
	float streak_y = smoothstep(0.0, 0.72, fy) * (1.0 - smoothstep(0.84, 1.0, fy));
	float tip = smoothstep(0.55, 0.84, fy) * (1.0 - smoothstep(0.86, 1.0, fy));

	float active = step(threshold, rnd);
	return vec2(streak_x * streak_y * active, tip * active);
}

void fragment() {
	float y = clamp(UV.y, 0.0, 1.0);
	float rim_fade = smoothstep(0.02, 0.24, y) * (1.0 - smoothstep(0.74, 0.98, y));

	// Slight organic wind slant sway
	float wind_sway = sin(TIME * 1.1 + UV.x * 6.283) * 0.018;
	vec2 swayed_uv = vec2(UV.x + UV.y * (0.012 + wind_sway), UV.y);

	vec3 col;
	float alpha;

	if (COLOR.r < 0.5) {
		// Near cylinder shell (r = 3.8m): finer, sharp, high-speed drops with bright tip glint
		vec2 near_drop = rain_layer(swayed_uv, 95.0, 8.5, 7.4, 0.055, 0.76);
		col = mix(vec3(0.68, 0.77, 0.88), vec3(0.88, 0.93, 0.99), near_drop.y);
		alpha = near_drop.x * rim_fade * u_rain_intensity * 0.44;
	} else {
		// Far cylinder shell (r = 8.8m): overlapping double-column storm sheets + soft veil mist
		vec2 far_a = rain_layer(swayed_uv, 185.0, 9.5, 5.1, 0.095, 0.62);
		vec2 far_b = rain_layer(swayed_uv + vec2(0.43, 0.17), 120.0, 7.8, 5.1, 0.115, 0.66);

		float sheet = clamp(far_a.x * 0.65 + far_b.x * 0.50, 0.0, 1.0);
		float veil_mist = 0.045 * u_rain_intensity * rim_fade;

		col = mix(vec3(0.60, 0.69, 0.80), vec3(0.76, 0.84, 0.93), max(far_a.y, far_b.y) * 0.5);
		alpha = sheet * rim_fade * u_rain_intensity * 0.30 + veil_mist;
	}

	ALBEDO = col;
	ALPHA = clamp(alpha, 0.0, 0.48);
}
