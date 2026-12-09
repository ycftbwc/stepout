shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, cull_disabled;

uniform sampler2D tex_blob : source_color, filter_linear_mipmap, repeat_disable;

varying float v_fade;

void vertex() {
	VERTEX.y += 0.015;
	v_fade = INSTANCE_CUSTOM.a;
}

void fragment() {
	vec4 tex = texture(tex_blob, UV);
	float alpha = tex.a * clamp(v_fade, 0.0, 1.0);
	ALBEDO = mix(vec3(1.0), tex.rgb, alpha);
}
