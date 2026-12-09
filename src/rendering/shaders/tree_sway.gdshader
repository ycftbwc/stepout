shader_type spatial;
render_mode cull_back;

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float sway_mask = smoothstep(1.6, 3.8, VERTEX.y);
	VERTEX.xz += vec2(
		sin(TIME * 1.8 + wpos.x * 0.4 + wpos.z * 0.3),
		cos(TIME * 1.5 + wpos.z * 0.5)
	) * 0.07 * sway_mask;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.85;
	SPECULAR = 0.15;
}
