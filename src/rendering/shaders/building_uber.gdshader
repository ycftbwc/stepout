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
varying float v_face_door;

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
	vec3 face_key = vec3(floor(NORMAL.xz * 4.0 + 0.5) + vec2(3.0), v_bldg_seed * 29.0);
	float face_thresh = mix(0.58, 0.35, step(0.7, v_open_ratio));
	v_face_door = step(face_thresh, hash31(face_key));
}

void fragment() {
	float is_roof = step(2.5, v_col_idx);
	float is_ground = 1.0 - step(1.0, UV.y);
	float bay_idx = floor(UV.x);
	float is_door_bay = step(0.5, is_ground) * step(0.5, v_face_door) * (1.0 - step(0.25, abs(mod(bay_idx, 8.0) - 1.0)));

	float col_u0 = clamp(v_col_idx, 0.0, 3.0) * 0.25;
	float row_v0 = 0.0;
	float v_frac = fract(UV.y);
	if (is_roof < 0.5) {
		// Flip fract(UV.y) so door thresholds touch sidewalk & upper windows align bottom-up.
		v_frac = 1.0 - fract(UV.y);
		if (is_door_bay > 0.5) {
			row_v0 = 0.75;
		} else if (is_ground > 0.5) {
			row_v0 = 0.50;
		} else {
			row_v0 = mod(floor(UV.y), 3.0) * 0.25;
		}
	}

	vec2 tile_uv = vec2(
		col_u0 + 0.004 + fract(UV.x) * 0.242,
		row_v0 + 0.004 + v_frac * 0.242
	);

	vec2 uv_dx = dFdx(UV) * 0.242;
	vec2 uv_dy = dFdy(UV) * 0.242;
	vec4 tex = textureGrad(tex_albedo, tile_uv, uv_dx, uv_dy);
	vec4 orm = textureGrad(tex_orm, tile_uv, uv_dx, uv_dy);
	if (u_detail_level > 0.5) {
		NORMAL_MAP = textureGrad(tex_normal, tile_uv, uv_dx, uv_dy).rgb;
		NORMAL_MAP_DEPTH = 0.75;
	}

	float win_mask = orm.b * (1.0 - is_roof);

	float height_ao = mix(0.84, 1.0, COLOR.a);
	float eave_ao = 1.0 - smoothstep(0.93, 1.0, COLOR.a) * 0.18 * (1.0 - is_roof);
	float base_plinth = is_ground * (1.0 - is_door_bay) * (1.0 - is_roof) * (1.0 - win_mask) * (1.0 - smoothstep(0.08, 0.18, UV.y));
	vec3 base_albedo = tex.rgb * mix(vec3(1.0), COLOR.rgb, 0.55) * mix(1.0, 0.92, v_wear) * height_ao * eave_ao;
	base_albedo = mix(base_albedo, vec3(0.30, 0.29, 0.28), base_plinth * 0.65);
	vec3 sky_tinted = mix(base_albedo, base_albedo * vec3(0.88, 0.95, 1.05), win_mask * 0.28);

	ALBEDO = min(vec3(0.92), sky_tinted);
	ROUGHNESS = orm.g;
	SPECULAR = mix(0.25, 0.78, win_mask);
	METALLIC = 0.0;

	float night_power = u_night_factor * (1.0 - u_power_cut);
	if (night_power > 0.01 && win_mask > 0.01) {
		vec2 cell = mix(floor(UV * vec2(2.0, 1.0)), floor(UV), is_door_bay);
		float cell_rand = hash31(vec3(cell, v_bldg_seed));
		float temp_rand = hash31(vec3(cell + vec2(7.3, 19.1), v_bldg_seed));
		float lit = step(cell_rand, v_open_ratio) * win_mask * night_power;

		// Procedural Venetian-blind / ceiling-bounce vertical gradient & horizontal curtain variance
		vec2 win_uv = fract(UV * vec2(2.0, 1.0));
		float blind_stripes = 1.0;
		if (u_detail_level > 0.5) {
			blind_stripes = mix(0.84, 1.0, sin(win_uv.y * 34.0) * 0.5 + 0.5);
		}
		float ceiling_bounce = mix(0.72, 1.08, smoothstep(0.10, 0.85, win_uv.y));
		float curtain_side = mix(0.78, 1.0, smoothstep(0.05, 0.35, abs(win_uv.x - 0.5)));
		float interior_grad = mix(0.76, 1.12, clamp(1.0 - abs(VIEW.y) * 0.5, 0.0, 1.0)) * blind_stripes * ceiling_bounce * curtain_side;

		// Vary lit window color temperatures: 2700K warm amber, 3500K soft indoor, 4600K cool screen tint
		vec3 col_2700k = vec3(1.0, 0.68, 0.36);
		vec3 col_3500k = vec3(1.0, 0.82, 0.58);
		vec3 col_4600k = vec3(0.74, 0.86, 1.0);
		vec3 room_tint = mix(col_2700k, col_3500k, smoothstep(0.25, 0.65, temp_rand));
		room_tint = mix(room_tint, col_4600k, smoothstep(0.76, 0.96, temp_rand) * (1.0 - is_ground));

		// Keep tex.rgb visible behind emission so mullions/frames stay crisp; cap max emission <= 0.78
		vec3 tex_detail = mix(vec3(0.18), tex.rgb * 1.35 + vec3(0.08), smoothstep(0.08, 0.35, dot(tex.rgb, vec3(0.333))));
		EMISSION = tex_detail * room_tint * lit * min(0.76 * interior_grad, 0.78);
	}
}
