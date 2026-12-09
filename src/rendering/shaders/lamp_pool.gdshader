shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform float u_night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float u_power_cut : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	float dist = length(UV - vec2(0.5)) * 2.0;
	float edge_fade = 1.0 - smoothstep(0.65, 1.0, dist);
	float falloff = exp(-dist * dist * 3.6) * edge_fade;
	float alpha = falloff * u_night_factor * (1.0 - u_power_cut) * 0.18;

	ALBEDO = vec3(1.0, 0.74, 0.40);
	ALPHA = alpha;
}
