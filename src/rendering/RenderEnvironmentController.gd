class_name RenderEnvironmentController
extends Node

@export var world_environment: WorldEnvironment
@export var sun_light: DirectionalLight3D
@export var lut_path: String = "res://assets/luts/adana_warm_v1.png"

var material_library: MaterialLibrary
var _sky_material: ShaderMaterial
var _rain_mesh: MeshInstance3D
var _rain_mat: ShaderMaterial
var _base_fog_end: float = 180.0
var _shadows_allowed: bool = true
var _preset_wants_shadows: bool = false
var _lut_tex: ImageTexture3D


func _ready() -> void:
	if material_library == null:
		material_library = MaterialLibrary.new()
	_setup_environment()
	_setup_rain_cylinder()


func _setup_environment() -> void:
	if world_environment == null:
		return
	var env: Environment = world_environment.environment
	if env == null:
		env = Environment.new()
		world_environment.environment = env

	var sky_shader: Shader = load("res://src/rendering/shaders/sky_uber.gdshader") as Shader
	_sky_material = ShaderMaterial.new()
	if sky_shader != null:
		_sky_material.shader = sky_shader

	var sky: Sky = Sky.new()
	sky.sky_material = _sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.96
	env.tonemap_white = 2.4
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.45
	env.ambient_light_energy = 0.46

	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = 58.0
	env.fog_depth_end = 180.0
	env.fog_sky_affect = 0.78

	_lut_tex = _load_lut_3d(lut_path)
	if _lut_tex != null:
		env.adjustment_enabled = true
		env.adjustment_color_correction = _lut_tex
		env.adjustment_saturation = 1.16


func _add_open_cylinder_to_st(
	st: SurfaceTool,
	radius: float,
	height: float,
	segments: int,
	rings: int,
	v_color: Color
) -> void:
	var half_h: float = height * 0.5
	for r: int in range(rings):
		var v0: float = float(r) / float(rings)
		var v1: float = float(r + 1) / float(rings)
		# Map UV.y = 0.0 at top (+half_h) -> 1.0 at bottom (-half_h) so `- TIME` falls downward
		var y0: float = lerpf(half_h, -half_h, v0)
		var y1: float = lerpf(half_h, -half_h, v1)
		for s: int in range(segments):
			var u0: float = float(s) / float(segments)
			var u1: float = float(s + 1) / float(segments)
			var a0: float = u0 * TAU
			var a1: float = u1 * TAU
			var n0: Vector3 = Vector3(cos(a0), 0.0, sin(a0))
			var n1: Vector3 = Vector3(cos(a1), 0.0, sin(a1))

			var p00: Vector3 = Vector3(n0.x * radius, y0, n0.z * radius)
			var p10: Vector3 = Vector3(n1.x * radius, y0, n1.z * radius)
			var p01: Vector3 = Vector3(n0.x * radius, y1, n0.z * radius)
			var p11: Vector3 = Vector3(n1.x * radius, y1, n1.z * radius)

			st.set_color(v_color)
			st.set_normal(n0)
			st.set_uv(Vector2(u0, v0))
			st.add_vertex(p00)

			st.set_color(v_color)
			st.set_normal(n1)
			st.set_uv(Vector2(u1, v0))
			st.add_vertex(p10)

			st.set_color(v_color)
			st.set_normal(n1)
			st.set_uv(Vector2(u1, v1))
			st.add_vertex(p11)

			st.set_color(v_color)
			st.set_normal(n0)
			st.set_uv(Vector2(u0, v0))
			st.add_vertex(p00)

			st.set_color(v_color)
			st.set_normal(n1)
			st.set_uv(Vector2(u1, v1))
			st.add_vertex(p11)

			st.set_color(v_color)
			st.set_normal(n0)
			st.set_uv(Vector2(u0, v1))
			st.add_vertex(p01)


func _setup_rain_cylinder() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_open_cylinder_to_st(st, 3.8, 10.0, 20, 2, Color(0.0, 1.0, 1.0, 1.0))
	_add_open_cylinder_to_st(st, 8.8, 14.5, 24, 2, Color(1.0, 1.0, 1.0, 1.0))
	var rain_array_mesh: ArrayMesh = st.commit()

	var rain_shader: Shader = load("res://src/rendering/shaders/rain_cylinder.gdshader") as Shader
	_rain_mat = ShaderMaterial.new()
	if rain_shader != null:
		_rain_mat.shader = rain_shader

	_rain_mesh = MeshInstance3D.new()
	_rain_mesh.name = "RainCylinder"
	_rain_mesh.mesh = rain_array_mesh
	_rain_mesh.rotation = Vector3(0.055, 0.0, 0.085)
	_rain_mesh.material_override = _rain_mat
	_rain_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain_mesh.visible = false
	add_child(_rain_mesh)


func set_shadows_allowed(allowed: bool) -> void:
	_shadows_allowed = allowed
	if sun_light != null:
		sun_light.shadow_enabled = _shadows_allowed and _preset_wants_shadows


func apply_preset(preset_index: int) -> void:
	# Zero expensive PCF shadow pass on LOW preset (Pentium N5000 / UHD 605 target)
	_preset_wants_shadows = preset_index >= 1
	var detail: float = 1.0 if preset_index >= 1 else 0.0
	if material_library != null:
		material_library.set_detail_level(detail)
	if _sky_material != null:
		_sky_material.set_shader_parameter("u_detail_level", detail)

	if sun_light != null:
		sun_light.shadow_enabled = _shadows_allowed and _preset_wants_shadows
		sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun_light.directional_shadow_fade_start = 0.75
		sun_light.directional_shadow_blend_splits = false
		sun_light.shadow_bias = 0.04
		sun_light.shadow_normal_bias = 1.2
		if preset_index <= 1:
			sun_light.directional_shadow_max_distance = 55.0
		else:
			sun_light.directional_shadow_max_distance = 85.0

	if world_environment != null and world_environment.environment != null:
		var env: Environment = world_environment.environment
		if preset_index <= 0:
			env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			env.adjustment_enabled = false
			env.glow_enabled = false
			env.ssao_enabled = false
			env.ssil_enabled = false
			env.ssr_enabled = false
			env.fog_depth_begin = 58.0
			_base_fog_end = 180.0
		else:
			env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.reflected_light_source = Environment.REFLECTION_SOURCE_BG
			env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
			env.adjustment_enabled = (_lut_tex != null)
			if preset_index == 1:
				env.fog_depth_begin = 72.0
				_base_fog_end = 220.0
			else:
				env.fog_depth_begin = 85.0
				_base_fog_end = 260.0
		env.fog_depth_end = _base_fog_end


func update_rain_camera(cam: Camera3D, rain_intensity: float) -> void:
	if _rain_mesh == null:
		return
	var clamped_rain: float = clampf(rain_intensity, 0.0, 1.0)
	if clamped_rain <= 0.05:
		if _rain_mesh.visible:
			_rain_mesh.visible = false
		return
	if cam == null:
		_rain_mesh.visible = false
		return
	_rain_mesh.visible = true
	_rain_mesh.global_position = cam.global_position
	if _rain_mat != null:
		_rain_mat.set_shader_parameter("u_rain_intensity", clamped_rain)


func update_from_sim(
	astro_state: Dictionary,
	weather_state: Dictionary,
	origin_offset_m: Vector2,
	power_cut: float = 0.0
) -> void:
	var sun_elev_deg: float = float(astro_state.get("sun_elevation_deg", 35.0))
	var sun_dir_enu: Vector3 = astro_state.get("sun_dir_enu", Vector3(0.4, 0.7, -0.5)) as Vector3
	var moon_dir_enu: Vector3 = astro_state.get("moon_dir_enu", Vector3(-0.3, 0.6, 0.4)) as Vector3
	var cloud_cover: float = clampf(float(weather_state.get("cloud_cover", 0.2)), 0.0, 1.0)
	var rain_intensity: float = clampf(float(weather_state.get("rain_intensity", 0.0)), 0.0, 1.0)
	var wetness: float = clampf(float(weather_state.get("wetness", 0.0)), 0.0, 1.0)
	var visibility_m: float = maxf(250.0, float(weather_state.get("visibility_m", 24000.0)))

	var night_factor: float = clampf(1.0 - smoothstep(-6.0, 6.0, sun_elev_deg), 0.0, 1.0)
	var day_factor: float = 1.0 - night_factor

	var dusk_factor: float = clampf(1.0 - absf(sun_elev_deg) / 16.0, 0.0, 1.0) * day_factor
	var sun_col: Color = Color(1.0, 0.94, 0.84).lerp(
		Color(0.96, 0.52, 0.34),
		dusk_factor
	)
	var night_col: Color = Color(0.60, 0.72, 0.94)
	var active_light_col: Color = sun_col.lerp(night_col, night_factor)

	var light_dir: Vector3 = sun_dir_enu.lerp(moon_dir_enu, night_factor).normalized()
	if light_dir.length_squared() < 0.001:
		light_dir = Vector3(0.4, 0.7, -0.5).normalized()
	light_dir.y = maxf(light_dir.y, lerpf(0.14, 0.24, night_factor))
	light_dir = light_dir.normalized()

	if sun_light != null:
		var up_vec: Vector3 = Vector3.FORWARD if absf(light_dir.dot(Vector3.UP)) > 0.98 else Vector3.UP
		sun_light.transform = Transform3D(Basis.looking_at(-light_dir, up_vec), Vector3.ZERO)

		var day_energy: float = 1.36 * lerpf(1.0, 0.54, cloud_cover) * lerpf(1.0, 0.68, rain_intensity)
		var night_energy: float = 0.58
		sun_light.light_energy = lerpf(day_energy, night_energy, night_factor)
		sun_light.light_color = active_light_col

	var day_horizon: Color = Color(0.76, 0.72, 0.64).lerp(Color(0.84, 0.52, 0.38), dusk_factor * 0.75)
	var horizon_col: Color = day_horizon.lerp(Color(0.11, 0.16, 0.28), night_factor)
	horizon_col = horizon_col.lerp(Color(0.58, 0.56, 0.54), cloud_cover * 0.45 * day_factor)
	horizon_col = horizon_col.lerp(Color(0.36, 0.42, 0.50), rain_intensity * 0.55 * day_factor)
	horizon_col = Color(maxf(horizon_col.r, 0.11), maxf(horizon_col.g, 0.16), maxf(horizon_col.b, 0.28))

	var sky_top_col: Color = Color(0.16, 0.42, 0.78).lerp(Color(0.05, 0.09, 0.18), night_factor)
	sky_top_col = Color(maxf(sky_top_col.r, 0.05), maxf(sky_top_col.g, 0.09), maxf(sky_top_col.b, 0.18))

	var ground_bot_col: Color = Color(0.14, 0.16, 0.18).lerp(Color(0.16, 0.20, 0.27), night_factor)
	ground_bot_col = Color(maxf(ground_bot_col.r, 0.16), maxf(ground_bot_col.g, 0.20), maxf(ground_bot_col.b, 0.27))

	if _sky_material != null:
		_sky_material.set_shader_parameter("u_sky_top_col", sky_top_col)
		_sky_material.set_shader_parameter("u_horizon_col", horizon_col)
		_sky_material.set_shader_parameter("u_ground_col", ground_bot_col)
		_sky_material.set_shader_parameter("u_sun_col", sun_col)
		_sky_material.set_shader_parameter("u_sun_dir", light_dir)
		_sky_material.set_shader_parameter("u_cloud_cover", cloud_cover)
		_sky_material.set_shader_parameter("u_night_factor", night_factor)

	if world_environment != null and world_environment.environment != null:
		var env: Environment = world_environment.environment
		env.ambient_light_sky_contribution = 0.45
		env.ambient_light_energy = lerpf(0.46, 0.50, night_factor)
		var ambient_col: Color = Color(0.10, 0.16, 0.30) if night_factor > 0.5 else horizon_col.lerp(sky_top_col, 0.35)
		env.ambient_light_color = ambient_col
		if night_factor > 0.5:
			env.ambient_light_energy = maxf(env.ambient_light_energy, 0.34)
		env.fog_light_color = horizon_col
		var rain_fog_cap: float = lerpf(_base_fog_end, 115.0, rain_intensity)
		env.fog_depth_end = minf(_base_fog_end, minf(rain_fog_cap, maxf(80.0, visibility_m * 0.25)))
		env.fog_depth_begin = lerpf(58.0, 24.0, rain_intensity)

	if material_library != null:
		material_library.update_environment_uniforms(origin_offset_m, wetness, night_factor, power_cut)


func _load_lut_3d(path: String) -> ImageTexture3D:
	if not ResourceLoader.exists(path):
		return null
	var tex: Texture2D = load(path) as Texture2D
	if tex == null:
		return null
	var img: Image = tex.get_image()
	if img == null:
		return null
	if img.is_compressed():
		img.decompress()
	if img.get_width() != 256 or img.get_height() != 16:
		return null

	var slices: Array[Image] = []
	slices.resize(16)
	for z: int in range(16):
		var slice_img: Image = Image.create(16, 16, false, img.get_format())
		slice_img.blit_rect(img, Rect2i(z * 16, 0, 16, 16), Vector2i.ZERO)
		slices[z] = slice_img

	var lut: ImageTexture3D = ImageTexture3D.new()
	if lut.create(img.get_format(), 16, 16, 16, false, slices) != OK:
		return null
	return lut
