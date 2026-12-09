// src/rendering/shaders/road_terrain_uber.gdshader
shader_type spatial;
render_mode cull_back;

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_orm : filter_linear_mipmap, repeat_enable;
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
	vec4 tex = texture(tex_albedo, UV);
	vec4 orm = texture(tex_orm, UV);

	bool is_asphalt = (UV.x < 0.48 && UV.y < 0.48);
	bool is_grass = (UV.x < 0.48 && UV.y > 0.52);
	bool is_paint = (COLOR.r > 0.96 && COLOR.g > 0.85);

	vec3 albedo = tex.rgb * COLOR.rgb;
	float rough = orm.g;
	float spec = 0.35;

	if (is_paint) {
		albedo *= mix(1.0, 0.97, v_wear) * COLOR.a;
		rough = mix(0.65, 0.22, u_wetness);
		spec = mix(0.35, 0.65, u_wetness);
	} else if (is_asphalt) {
		float grain = sin(v_wpos_xz.x * 5.7 + v_wpos_xz.y * 4.3) * cos(v_wpos_xz.x * 3.1 - v_wpos_xz.y * 6.9) * 0.004;
		float puddle = smoothstep(0.45, 0.85, orm.b) * u_wetness;
		float darken = mix(1.0, 0.65, u_wetness * (0.65 + 0.35 * puddle));
		albedo = (albedo + vec3(grain)) * mix(1.0, 0.92, v_wear) * COLOR.a * darken;
		rough = mix(orm.g, 0.08, puddle);
		spec = mix(0.35, 0.75, u_wetness);
	} else if (is_grass) {
		float m1 = sin(v_wpos_xz.x * 0.13 + v_wpos_xz.y * 0.09) * 0.5 + 0.5;
		float m2 = cos(v_wpos_xz.x * 0.37 - v_wpos_xz.y * 0.31) * 0.5 + 0.5;
		float mottle = m1 * 0.65 + m2 * 0.35;
		vec3 clover_tint = vec3(0.92, 1.04, 0.88);
		vec3 olive_tint = vec3(1.06, 0.98, 0.84);
		albedo *= mix(clover_tint, olive_tint, mottle) * mix(1.0, 0.94, v_wear) * COLOR.a;
		rough = clamp(orm.g + (mottle - 0.5) * 0.12, 0.55, 0.98);
		spec = 0.20;
	} else {
		float puddle = smoothstep(0.55, 0.90, orm.b) * u_wetness;
		float darken = mix(1.0, 0.78, u_wetness * 0.5);
		albedo *= mix(1.0, 0.92, v_wear) * COLOR.a * darken;
		rough = mix(orm.g, 0.16, puddle);
		spec = mix(0.32, 0.65, u_wetness);
	}

	ALBEDO = clamp(albedo, vec3(0.05), vec3(0.92));
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
}
