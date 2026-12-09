// src/rendering/shaders/road_terrain_uber.gdshader
shader_type spatial;
render_mode cull_back;

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_orm : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float u_wetness = 0.0;
uniform float u_detail_level = 0.0;
uniform vec2 u_origin_offset_m = vec2(0.0);

varying float v_wear;
varying vec2 v_wpos_xz;

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz + vec3(u_origin_offset_m.x, 0.0, u_origin_offset_m.y);
	v_wpos_xz = wpos.xz;
	v_wear = sin(wpos.x * 0.29 + wpos.z * 0.41) * 0.5 + 0.5;
}

void fragment() {
	bool is_paint = (COLOR.r > 0.96 && COLOR.g > 0.85 && UV.y <= 0.50);
	bool is_asphalt = (UV.x < 0.49 && UV.y <= 0.50);

	vec3 albedo = vec3(0.5);
	float rough = 0.85;
	float spec = 0.35;

	if (is_paint) {
		albedo = COLOR.rgb * mix(1.0, 0.95, v_wear) * COLOR.a;
		rough = mix(0.62, 0.20, u_wetness);
		spec = mix(0.35, 0.68, u_wetness);
	} else if (is_asphalt) {
		vec2 as_uv = vec2(0.02, 0.02) + fract(v_wpos_xz * 0.20) * 0.46;
		vec2 as_uv2 = vec2(0.02, 0.02) + fract(v_wpos_xz * 0.073 + vec2(0.37, 0.61)) * 0.46;
		vec4 tex = mix(texture(tex_albedo, as_uv), texture(tex_albedo, as_uv2), 0.36);
		vec4 orm = texture(tex_orm, as_uv);
		if (u_detail_level > 0.5) {
			NORMAL_MAP = texture(tex_normal, as_uv).rgb;
			NORMAL_MAP_DEPTH = 0.70;
		}
		float lane_u = abs(fract(UV.x * 2.0) - 0.5) * 2.0;
		float tire_track = smoothstep(0.18, 0.55, lane_u) * (1.0 - smoothstep(0.55, 0.88, lane_u));
		float patch_var = 0.94 + 0.06 * sin(v_wpos_xz.x * 0.13 + v_wpos_xz.y * 0.17) * cos(v_wpos_xz.x * 0.05 - v_wpos_xz.y * 0.07);
		float puddle = smoothstep(0.45, 0.85, orm.b) * u_wetness;
		float darken = mix(1.0, 0.62, u_wetness * (0.65 + 0.35 * puddle));

		albedo = tex.rgb * COLOR.rgb * mix(1.0, 0.92, v_wear) * mix(1.0, 0.90, tire_track) * patch_var * COLOR.a * darken;
		rough = mix(orm.g, 0.08, puddle);
		spec = mix(0.32, 0.78, u_wetness);
	} else if (UV.y > 0.50) {
		float urban_blend = smoothstep(0.36, 0.64, UV.x);
		vec2 gr_uv = vec2(0.02, 0.52) + fract(v_wpos_xz * 0.14) * 0.46;
		vec2 cy_uv = vec2(0.52, 0.52) + fract(v_wpos_xz * 0.24) * 0.46;
		vec2 single_uv = mix(gr_uv, cy_uv, step(0.50, urban_blend));

		if (urban_blend < 0.02) {
			vec4 tex_g = texture(tex_albedo, gr_uv);
			albedo = tex_g.rgb * COLOR.rgb * mix(1.0, 0.94, v_wear) * COLOR.a;
			rough = 0.88;
			spec = 0.18;
		} else if (urban_blend > 0.98) {
			vec4 tex_c = texture(tex_albedo, cy_uv);
			vec4 orm_c = texture(tex_orm, cy_uv);
			if (u_detail_level > 0.5) {
				NORMAL_MAP = texture(tex_normal, cy_uv).rgb;
				NORMAL_MAP_DEPTH = 0.70;
			}
			float puddle_c = smoothstep(0.50, 0.88, orm_c.b) * u_wetness;
			float darken_c = mix(1.0, 0.72, u_wetness * 0.55);
			albedo = tex_c.rgb * COLOR.rgb * mix(1.0, 0.94, v_wear) * COLOR.a * darken_c;
			rough = mix(orm_c.g, 0.14, puddle_c);
			spec = mix(0.30, 0.65, u_wetness);
		} else {
			vec4 tex_g = texture(tex_albedo, gr_uv);
			vec4 tex_c = texture(tex_albedo, cy_uv);
			float darken_c = mix(1.0, 0.72, u_wetness * 0.55);
			albedo = mix(tex_g.rgb, tex_c.rgb * darken_c, urban_blend) * COLOR.rgb * mix(1.0, 0.94, v_wear) * COLOR.a;
			rough = mix(0.88, 0.65, urban_blend);
			spec = mix(0.18, 0.30, urban_blend);
		}
	} else {
		vec2 sw_uv = vec2(0.52, 0.02) + fract(v_wpos_xz * 0.28) * 0.46;
		vec4 tex = texture(tex_albedo, sw_uv);
		vec4 orm = texture(tex_orm, sw_uv);
		if (u_detail_level > 0.5) {
			NORMAL_MAP = texture(tex_normal, sw_uv).rgb;
			NORMAL_MAP_DEPTH = 0.65;
		}
		float puddle = smoothstep(0.55, 0.90, orm.b) * u_wetness;
		float darken = mix(1.0, 0.76, u_wetness * 0.5);

		albedo = tex.rgb * COLOR.rgb * mix(1.0, 0.93, v_wear) * COLOR.a * darken;
		rough = mix(orm.g, 0.16, puddle);
		spec = mix(0.28, 0.62, u_wetness);
	}

	float macro_n = sin(v_wpos_xz.x * 0.085) * cos(v_wpos_xz.y * 0.092) + 0.5 * sin((v_wpos_xz.x + v_wpos_xz.y) * 0.045);
	if (UV.y > 0.50 && UV.x < 0.50) {
		albedo *= vec3(0.76, 0.96, 0.72) * (0.93 + 0.09 * macro_n);
	} else {
		albedo *= (0.96 + 0.05 * macro_n);
	}
	ALBEDO = clamp(albedo, vec3(0.04), vec3(0.92));
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
}
