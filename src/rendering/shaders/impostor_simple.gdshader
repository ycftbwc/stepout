shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;

uniform vec2 u_origin_offset_m = vec2(0.0, 0.0);
uniform float u_night_factor = 0.0;
uniform float u_power_cut = 0.0;
uniform float u_detail_level = 0.0;

void fragment() {
	ALBEDO = mix(COLOR.rgb * vec3(0.95, 0.94, 0.91), vec3(0.18, 0.21, 0.28), clamp(u_night_factor * 0.72, 0.0, 0.75));
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
}
