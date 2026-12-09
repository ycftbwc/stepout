shader_type spatial;
render_mode cull_back;

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_orm : filter_linear_mipmap, repeat_enable;
uniform float u_wetness = 0.0;
uniform vec2 u_origin_offset_m = vec2(0.0);

varying float v_wear;

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz + vec3(u_origin_offset_m.x, 0.0, u_origin_offset_m.y);
	v_wear = sin(wpos.x * 0.29 + wpos.z * 0.41) * 0.5 + 0.5;
}

void fragment() {
	vec4 tex = texture(tex_albedo, UV);
	vec4 orm = texture(tex_orm, UV);

	float puddle = smoothstep(0.45, 0.85, orm.b) * u_wetness;
	float darken = mix(1.0, 0.65, u_wetness * (0.65 + 0.35 * puddle));

	ALBEDO = tex.rgb * COLOR.rgb * mix(1.0, 0.92, v_wear) * COLOR.a * darken;
	ROUGHNESS = mix(orm.g, 0.08, puddle);
	SPECULAR = mix(0.35, 0.75, u_wetness);
	METALLIC = 0.0;
}
