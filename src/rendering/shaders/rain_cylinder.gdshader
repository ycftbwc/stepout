shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform float u_rain_intensity : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

void fragment() {
	vec2 uv = vec2(UV.x * 28.0, UV.y * 4.5 + TIME * 3.8);
	vec2 cell = floor(uv);
	vec2 f = fract(uv);

	float rnd = hash21(vec2(cell.x, floor(cell.y * 0.25)));
	float streak_x = smoothstep(0.18, 0.0, abs(f.x - 0.5));
	float streak_y = smoothstep(0.0, 0.25, f.y) * smoothstep(1.0, 0.35, f.y);
	float streak = streak_x * streak_y * step(0.55, rnd);

	float rim_fade = sin(clamp(UV.y, 0.0, 1.0) * PI);
	float alpha = streak * rim_fade * u_rain_intensity * 0.38;

	ALBEDO = vec3(0.75, 0.84, 0.95);
	ALPHA = alpha;
}
