shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform float u_rain_intensity : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

void fragment() {
	// CylinderMesh UV.y runs 0.0 (top +Y) -> 1.0 (bottom -Y); subtract TIME so streaks fall downward.
	vec2 uv = vec2(UV.x * 165.0 + UV.y * 1.8, UV.y * 11.0 - TIME * 5.2);
	vec2 cell = floor(uv);
	vec2 f = fract(uv);

	float rnd = hash21(vec2(cell.x, floor(cell.y * 0.35)));
	float rnd_off = (hash21(cell.xx) - 0.5) * 0.35;
	float streak_x = 1.0 - smoothstep(0.0, 0.085, abs(f.x - (0.5 + rnd_off)));
	float streak_y = smoothstep(0.0, 0.72, f.y) * (1.0 - smoothstep(0.80, 1.0, f.y));
	float streak = streak_x * streak_y * step(0.62, rnd);

	float y = clamp(UV.y, 0.0, 1.0);
	float rim_fade = 4.0 * y * (1.0 - y);
	float alpha = streak * rim_fade * u_rain_intensity * 0.34;

	ALBEDO = vec3(0.78, 0.86, 0.96);
	ALPHA = alpha;
}
