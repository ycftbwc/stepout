// src/rendering/shaders/road_terrain_uber.gdshader
shader_type spatial;
render_mode cull_back;

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_orm : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float u_wetness = 0.0;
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
	vec3 n_sample = vec3(0.5, 0.5, 1.0);

	if (is_paint) {
		albedo = COLOR.rgb * mix(1.0, 0.95, v_wear) * COLOR.a;
		rough = mix(0.62, 0.20, u_wetness);
		spec = mix(0.35, 0.68, u_wetness);
	} else if (is_asphalt) {
		vec2 as_uv = vec2(0.02, 0.02) + fract(v_wpos_xz * 0.30) * 0.44;
		vec4 tex = texture(tex_albedo, as_uv);
		vec4 orm = texture(tex_orm, as_uv);
		n_sample = texture(tex_normal, as_uv).rgb;

		float grain = sin(v_wpos_xz.x * 5.7 + v_wpos_xz.y * 4.3) * cos(v_wpos_xz.x * 3.1 - v_wpos_xz.y * 6.9) * 0.022;
		float lane_u = abs(fract(UV.x * 2.0) - 0.5) * 2.0;
		float tire_track = smoothstep(0.18, 0.55, lane_u) * (1.0 - smoothstep(0.55, 0.88, lane_u));
		float puddle = smoothstep(0.45, 0.85, orm.b) * u_wetness;
		float darken = mix(1.0, 0.62, u_wetness * (0.65 + 0.35 * puddle));

		albedo = (tex.rgb * COLOR.rgb + vec3(grain)) * mix(1.0, 0.90, v_wear) * mix(1.0, 0.88, tire_track) * COLOR.a * darken;
		rough = mix(orm.g, 0.08, puddle);
		spec = mix(0.35, 0.78, u_wetness);
	} else if (UV.y > 0.50) {
		float urban_blend = smoothstep(0.38, 0.62, UV.x);
		vec2 gr_uv = vec2(0.02, 0.52) + fract(v_wpos_xz * 0.24) * 0.44;
		vec2 cy_uv = vec2(0.52, 0.52) + fract(v_wpos_xz * 0.25) * 0.44;

		vec4 tex_g = texture(tex_albedo, gr_uv);
		vec4 orm_g = texture(tex_orm, gr_uv);
		vec3 n_g = texture(tex_normal, gr_uv).rgb;

		float m1 = sin(v_wpos_xz.x * 0.13 + v_wpos_xz.y * 0.09) * 0.5 + 0.5;
		float m2 = cos(v_wpos_xz.x * 0.37 - v_wpos_xz.y * 0.31) * 0.5 + 0.5;
		float mottle = m1 * 0.65 + m2 * 0.35;
		vec3 grass_col = tex_g.rgb * COLOR.rgb * mix(vec3(0.88, 1.04, 0.85), vec3(1.05, 0.96, 0.82), mottle) * mix(1.0, 0.93, v_wear) * COLOR.a;
		float grass_rough = clamp(orm_g.g + (mottle - 0.5) * 0.12, 0.55, 0.98);

		vec4 tex_c = texture(tex_albedo, cy_uv);
		vec4 orm_c = texture(tex_orm, cy_uv);
		vec3 n_c = texture(tex_normal, cy_uv).rgb;
		float puddle_c = smoothstep(0.50, 0.88, orm_c.b) * u_wetness;
		float darken_c = mix(1.0, 0.74, u_wetness * 0.55);
		vec3 cy_col = tex_c.rgb * COLOR.rgb * vec3(1.03, 0.99, 0.93) * mix(1.0, 0.92, v_wear) * COLOR.a * darken_c;
		float cy_rough = mix(orm_c.g, 0.14, puddle_c);

		albedo = mix(grass_col, cy_col, urban_blend);
		rough = mix(grass_rough, cy_rough, urban_blend);
		spec = mix(0.20, mix(0.32, 0.68, u_wetness), urban_blend);
		n_sample = mix(n_g, n_c, urban_blend);
	} else {
		vec2 sw_uv = vec2(0.52, 0.02) + fract(v_wpos_xz * 0.32) * 0.44;
		vec4 tex = texture(tex_albedo, sw_uv);
		vec4 orm = texture(tex_orm, sw_uv);
		n_sample = texture(tex_normal, sw_uv).rgb;

		vec2 slab = fract(v_wpos_xz * 0.65);
		float joint = 1.0 - (smoothstep(0.0, 0.035, slab.x) * smoothstep(0.0, 0.035, slab.y));
		float puddle = smoothstep(0.55, 0.90, orm.b) * u_wetness;
		float darken = mix(1.0, 0.76, u_wetness * 0.5);

		albedo = tex.rgb * COLOR.rgb * mix(1.0, 0.72, joint) * mix(1.0, 0.92, v_wear) * COLOR.a * darken;
		rough = mix(orm.g, 0.16, puddle);
		spec = mix(0.32, 0.65, u_wetness);
	}

	NORMAL_MAP = n_sample;
	NORMAL_MAP_DEPTH = 0.75;
	ALBEDO = clamp(albedo, vec3(0.04), vec3(0.92));
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
}
