shader_type spatial;
render_mode cull_back;

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_orm : filter_linear_mipmap, repeat_enable;
uniform vec2 u_origin_offset_m = vec2(0.0);
uniform float u_night_factor = 0.0;
uniform float u_power_cut = 0.0;

varying float v_wear;
varying float v_bldg_seed;
varying float v_open_ratio;

float hash31(vec3 p) {
	vec3 q = fract(p * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz + vec3(u_origin_offset_m.x, 0.0, u_origin_offset_m.y);
	float grime = 1.0 - smoothstep(0.0, 0.8, max(0.0, VERTEX.y));
	float n = sin(wpos.x * 0.37 + wpos.z * 0.53) * 0.5 + 0.5;
	v_wear = clamp(grime * 0.7 + n * 0.3, 0.0, 1.0);
	v_bldg_seed = UV2.x;
	v_open_ratio = UV2.y;
}

void fragment() {
	vec4 tex = texture(tex_albedo, UV);
	vec4 orm = texture(tex_orm, UV);

	ALBEDO = tex.rgb * COLOR.rgb * mix(1.0, 0.86, v_wear) * COLOR.a;
	ROUGHNESS = orm.g;
	METALLIC = 0.0;

	vec2 cell = floor(UV * vec2(16.0, 16.0));
	float cell_rand = hash31(vec3(cell, v_bldg_seed));
	float lit = step(cell_rand, v_open_ratio) * orm.b * u_night_factor * (1.0 - u_power_cut);
	EMISSION = vec3(1.0, 0.78, 0.48) * lit * 1.35;
}
