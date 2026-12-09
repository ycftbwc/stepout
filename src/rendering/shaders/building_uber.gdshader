// src/rendering/shaders/building_uber.gdshader
shader_type spatial;
render_mode cull_back;

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_orm : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec2 u_origin_offset_m = vec2(0.0);
uniform float u_night_factor = 0.0;
uniform float u_power_cut = 0.0;
uniform float u_detail_level = 0.0;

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
	v_wear = clamp(grime * 0.5 + n * 0.25, 0.0, 1.0);
	v_col_idx = floor(UV2.x);
	v_bldg_seed = fract(UV2.x);
	v_open_ratio = UV2.y;
}

void fragment() {
	float is_roof = step(2.5, v_col_idx);
	float is_ground = 1.0 - step(1.0, UV.y);

	float col_u0 = clamp(v_col_idx, 0.0, 3.0) * 0.25;
	float row_v0 = 0.0;
	float v_frac = fract(UV.y);
	if (is_roof < 0.5) {
		// Ground floor (y=base_y -> top=3m): flip fract(UV.y) so door thresholds touch the sidewalk!
		v_frac = 1.0 - fract(UV.y);
		if (is_ground > 0.5) {
			row_v0 = 0.75;
		} else {
			row_v0 = mod(floor(UV.y), 3.0) * 0.25;
		}
	}

	vec2 tile_uv = vec2(
		col_u0 + 0.004 + fract(UV.x) * 0.242,
		row_v0 + 0.004 + v_frac * 0.242
	);

	vec4 tex = texture(tex_albedo, tile_uv);
	vec4 orm = texture(tex_orm, tile_uv);
	if (u_detail_level > 0.5) {
		NORMAL_MAP = texture(tex_normal, tile_uv).rgb;
		NORMAL_MAP_DEPTH = 0.75;
	}

	float win_mask = orm.b * (1.0 - is_roof);

	float height_ao = mix(0.84, 1.0, COLOR.a);
	float eave_ao = 1.0 - smoothstep(0.93, 1.0, COLOR.a) * 0.18 * (1.0 - is_roof);
	vec3 base_albedo = tex.rgb * mix(vec3(1.0), COLOR.rgb, 0.55) * mix(1.0, 0.92, v_wear) * height_ao * eave_ao;
	vec3 sky_tinted = mix(base_albedo, base_albedo * vec3(0.88, 0.95, 1.05), win_mask * 0.28);

	ALBEDO = min(vec3(0.92), sky_tinted);
	ROUGHNESS = orm.g;
	SPECULAR = mix(0.25, 0.78, win_mask);
	METALLIC = 0.0;

	vec2 cell = floor(UV * vec2(2.0, 1.0));
	float cell_rand = hash31(vec3(cell, v_bldg_seed));
	float lit = step(cell_rand, v_open_ratio) * win_mask * u_night_factor * (1.0 - u_power_cut);
	float interior_grad = mix(0.70, 1.25, clamp(1.0 - abs(VIEW.y) * 0.5, 0.0, 1.0));
	vec3 warm_glow = mix(vec3(1.0, 0.74, 0.45), vec3(1.0, 0.86, 0.64), is_ground);
	EMISSION = warm_glow * lit * 1.40 * interior_grad;
}
