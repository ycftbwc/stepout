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
varying float v_macro_n;
varying float v_patch_var;
varying float v_mip_lod;

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz + vec3(u_origin_offset_m.x, 0.0, u_origin_offset_m.y);
	v_wpos_xz = wpos.xz;
	v_wear = sin(wpos.x * 0.29 + wpos.z * 0.41) * 0.5 + 0.5;
	v_macro_n = sin(wpos.x * 0.085) * cos(wpos.z * 0.092) + 0.5 * sin((wpos.x + wpos.z) * 0.045);
	v_patch_var = 0.94 + 0.06 * sin(wpos.x * 0.13 + wpos.z * 0.17) * cos(wpos.x * 0.05 - wpos.z * 0.07);
	vec3 view_pos = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_mip_lod = clamp(log2(max(length(view_pos) * 0.06, 1.0)), 0.0, 4.0);
}

void fragment() {
	vec2 wpos_dx = vec2(0.0);
	vec2 wpos_dy = vec2(0.0);
	if (u_detail_level > 0.5) {
		wpos_dx = dFdx(v_wpos_xz);
		wpos_dy = dFdy(v_wpos_xz);
	}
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
		vec4 tex;
		vec4 orm = vec4(1.0, 0.86, 0.0, 1.0);
		if (u_detail_level > 0.5) {
			vec2 as_dx = wpos_dx * 0.092;
			vec2 as_dy = wpos_dy * 0.092;
			tex = textureGrad(tex_albedo, as_uv, as_dx, as_dy);
			vec2 as_uv2 = vec2(0.02, 0.02) + fract(v_wpos_xz * 0.073 + vec2(0.37, 0.61)) * 0.46;
			tex = mix(tex, textureGrad(tex_albedo, as_uv2, wpos_dx * 0.03358, wpos_dy * 0.03358), 0.36);
			orm = textureGrad(tex_orm, as_uv, as_dx, as_dy);
			NORMAL_MAP = textureGrad(tex_normal, as_uv, as_dx, as_dy).rgb;
			NORMAL_MAP_DEPTH = 0.70;
		} else {
			tex = textureLod(tex_albedo, as_uv, v_mip_lod);
			if (u_wetness > 0.02) {
				orm = textureLod(tex_orm, as_uv, v_mip_lod);
			}
		}
		float lane_u = abs(fract(UV.x * 2.0) - 0.5) * 2.0;
		float tire_track = smoothstep(0.18, 0.55, lane_u) * (1.0 - smoothstep(0.55, 0.88, lane_u));
		float puddle = smoothstep(0.45, 0.85, orm.b) * u_wetness;
		float darken = mix(1.0, 0.62, u_wetness * (0.65 + 0.35 * puddle));

		albedo = tex.rgb * COLOR.rgb * mix(1.0, 0.92, v_wear) * mix(1.0, 0.90, tire_track) * v_patch_var * COLOR.a * darken;
		rough = mix(orm.g, 0.04, puddle);
		spec = mix(0.32, 0.92, clamp(u_wetness * 0.7 + puddle * 0.6, 0.0, 1.0));
		if (u_wetness > 0.08) {
			vec2 r_uv = v_wpos_xz * 1.15;
			vec2 cell = floor(r_uv);
			vec2 f = fract(r_uv);
			float h1 = fract(sin(dot(cell, vec2(127.1, 311.7))) * 43758.5453);
			float h2 = fract(sin(dot(cell, vec2(269.5, 183.3))) * 43758.5453);
			vec2 drop_pos = vec2(0.25 + 0.5 * h1, 0.25 + 0.5 * h2);
			float phase = fract(TIME * 1.65 + h1 * 6.2831);
			float r = length(f - drop_pos);
			float env = (1.0 - phase) * smoothstep(0.0, 0.08, phase) * smoothstep(0.45, 0.05, r);
			float ring = max(0.0, sin((r - phase * 0.42) * 28.0)) * env;
			float ripple = ring * puddle;
			rough = clamp(rough - ripple * 0.03, 0.02, 1.0);
			albedo += vec3(0.11, 0.14, 0.18) * ripple * u_wetness;
		}
	} else if (UV.y > 0.50) {
		float urban_blend = smoothstep(0.36, 0.64, UV.x);
		vec2 gr_uv = vec2(0.02, 0.52) + fract(v_wpos_xz * 0.14) * 0.46;
		vec2 cy_uv = vec2(0.52, 0.52) + fract(v_wpos_xz * 0.24) * 0.46;

		if (urban_blend < 0.02) {
			vec4 tex_g = (u_detail_level > 0.5)
				? textureGrad(tex_albedo, gr_uv, wpos_dx * 0.0644, wpos_dy * 0.0644)
				: textureLod(tex_albedo, gr_uv, v_mip_lod);
			albedo = tex_g.rgb * COLOR.rgb * mix(1.0, 0.94, v_wear) * COLOR.a;
			rough = 0.88;
			spec = 0.18;
		} else if (urban_blend > 0.98) {
			vec4 tex_c;
			vec4 orm_c = vec4(1.0, 0.78, 0.0, 1.0);
			if (u_detail_level > 0.5) {
				vec2 cy_dx = wpos_dx * 0.1104;
				vec2 cy_dy = wpos_dy * 0.1104;
				tex_c = textureGrad(tex_albedo, cy_uv, cy_dx, cy_dy);
				orm_c = textureGrad(tex_orm, cy_uv, cy_dx, cy_dy);
				NORMAL_MAP = textureGrad(tex_normal, cy_uv, cy_dx, cy_dy).rgb;
				NORMAL_MAP_DEPTH = 0.70;
			} else {
				tex_c = textureLod(tex_albedo, cy_uv, v_mip_lod);
				if (u_wetness > 0.02) {
					orm_c = textureLod(tex_orm, cy_uv, v_mip_lod);
				}
			}
			float puddle_c = smoothstep(0.50, 0.88, orm_c.b) * u_wetness;
			float darken_c = mix(1.0, 0.72, u_wetness * 0.55);
			albedo = tex_c.rgb * COLOR.rgb * mix(1.0, 0.94, v_wear) * COLOR.a * darken_c;
			rough = mix(orm_c.g, 0.14, puddle_c);
			spec = mix(0.30, 0.65, u_wetness);
		} else {
			vec4 tex_g = (u_detail_level > 0.5)
				? textureGrad(tex_albedo, gr_uv, wpos_dx * 0.0644, wpos_dy * 0.0644)
				: textureLod(tex_albedo, gr_uv, v_mip_lod);
			vec4 tex_c = (u_detail_level > 0.5)
				? textureGrad(tex_albedo, cy_uv, wpos_dx * 0.1104, wpos_dy * 0.1104)
				: textureLod(tex_albedo, cy_uv, v_mip_lod);
			float darken_c = mix(1.0, 0.72, u_wetness * 0.55);
			albedo = mix(tex_g.rgb, tex_c.rgb * darken_c, urban_blend) * COLOR.rgb * mix(1.0, 0.94, v_wear) * COLOR.a;
			rough = mix(0.88, 0.65, urban_blend);
			spec = mix(0.18, 0.30, urban_blend);
		}
	} else {
		vec2 sw_uv = vec2(0.52, 0.02) + fract(v_wpos_xz * 0.28) * 0.46;
		vec4 tex;
		vec4 orm = vec4(1.0, 0.82, 0.0, 1.0);
		if (u_detail_level > 0.5) {
			vec2 sw_dx = wpos_dx * 0.1288;
			vec2 sw_dy = wpos_dy * 0.1288;
			tex = textureGrad(tex_albedo, sw_uv, sw_dx, sw_dy);
			orm = textureGrad(tex_orm, sw_uv, sw_dx, sw_dy);
			NORMAL_MAP = textureGrad(tex_normal, sw_uv, sw_dx, sw_dy).rgb;
			NORMAL_MAP_DEPTH = 0.65;
		} else {
			tex = textureLod(tex_albedo, sw_uv, v_mip_lod);
			if (u_wetness > 0.02) {
				orm = textureLod(tex_orm, sw_uv, v_mip_lod);
			}
		}
		float puddle = smoothstep(0.55, 0.90, orm.b) * u_wetness;
		float darken = mix(1.0, 0.76, u_wetness * 0.5);

		albedo = tex.rgb * COLOR.rgb * vec3(1.04, 1.01, 0.93) * mix(1.0, 0.93, v_wear) * COLOR.a * darken;
		rough = mix(orm.g, 0.16, puddle);
		spec = mix(0.28, 0.62, u_wetness);
	}

	if (UV.y > 0.50) {
		float grass_mask = 1.0 - smoothstep(0.36, 0.64, UV.x);
		vec3 grass_tint = vec3(0.76, 0.96, 0.72) * (0.93 + 0.09 * v_macro_n);
		vec3 neutral_tint = vec3(0.96 + 0.05 * v_macro_n);
		albedo *= mix(neutral_tint, grass_tint, grass_mask);
	} else {
		albedo *= (0.96 + 0.05 * v_macro_n);
	}
	ALBEDO = clamp(albedo, vec3(0.04), vec3(0.92));
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
}
