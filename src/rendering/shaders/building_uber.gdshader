// src/rendering/shaders/building_uber.gdshader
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
varying float v_col_idx;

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
	v_col_idx = floor(UV2.x);
	v_bldg_seed = fract(UV2.x);
	v_open_ratio = UV2.y;
}

void fragment() {
	float col_u0 = clamp(v_col_idx, 0.0, 3.0) * 0.25;
	vec2 tile_uv = vec2(
		col_u0 + 0.006 + fract(UV.x) * 0.238,
		0.006 + fract(UV.y) * 0.238
	);
	vec4 tex = texture(tex_albedo, tile_uv);
	vec4 orm = texture(tex_orm, tile_uv);

	float is_roof = step(2.5, v_col_idx);
	float win_mask = orm.b * (1.0 - is_roof);

	float height_ao = mix(0.84, 1.0, COLOR.a);
	vec3 base_albedo = tex.rgb * COLOR.rgb * 1.25 * mix(1.0, 0.90, v_wear) * height_ao;
	vec3 sky_tinted = mix(base_albedo, base_albedo * vec3(0.88, 0.95, 1.05), win_mask * 0.35);

	ALBEDO = min(vec3(0.92), sky_tinted);
	ROUGHNESS = orm.g;
	SPECULAR = mix(0.25, 0.72, win_mask);
	METALLIC = 0.0;

	vec2 cell = floor(UV * vec2(4.0, 4.0));
	float cell_rand = hash31(vec3(cell, v_bldg_seed));
	float lit = step(cell_rand, v_open_ratio) * win_mask * u_night_factor * (1.0 - u_power_cut);
	EMISSION = vec3(1.0, 0.78, 0.48) * lit * 1.4;
}
