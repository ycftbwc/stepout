class_name RenderEnvironmentController
extends Node

@export var world_environment: WorldEnvironment
@export var sun_light: DirectionalLight3D
@export var lut_path: String = "res://assets/luts/stepout_neutral_v1.png"

var material_library: MaterialLibrary
var _sky_material: ProceduralSkyMaterial
var _base_fog_end: float = 260.0


func _ready() -> void:
	if material_library == null:
		material_library = MaterialLibrary.new()
	_setup_environment()


func _setup_environment() -> void:
	if world_environment == null:
		return
	var env: Environment = world_environment.environment
	if env == null:
		env = Environment.new()
		world_environment.environment = env

	_sky_material = ProceduralSkyMaterial.new()
	var sky: Sky = Sky.new()
	sky.sky_material = _sky_material
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.85
	env.ambient_light_energy = 1.0

	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = 140.0
	env.fog_depth_end = 260.0

	var lut_tex: ImageTexture3D = _load_lut_3d(lut_path)
	if lut_tex != null:
		env.adjustment_enabled = true
		env.adjustment_color_correction = lut_tex


func apply_preset(preset_index: int) -> void:
	if sun_light != null:
		sun_light.shadow_enabled = (preset_index >= 2)
		if sun_light.shadow_enabled:
			sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			sun_light.directional_shadow_max_distance = 60.0

	if world_environment != null and world_environment.environment != null:
		var env: Environment = world_environment.environment
		if preset_index <= 0:
			env.fog_depth_begin = 140.0
			_base_fog_end = 260.0
		elif preset_index == 1:
			env.fog_depth_begin = 220.0
			_base_fog_end = 400.0
		else:
			env.fog_depth_begin = 300.0
			_base_fog_end = 550.0
		env.fog_depth_end = _base_fog_end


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
	var wetness: float = clampf(float(weather_state.get("wetness", 0.0)), 0.0, 1.0)
	var visibility_m: float = maxf(250.0, float(weather_state.get("visibility_m", 24000.0)))

	var night_factor: float = clampf(1.0 - smoothstep(-6.0, 6.0, sun_elev_deg), 0.0, 1.0)
	var day_factor: float = 1.0 - night_factor

	if sun_light != null:
		var light_dir: Vector3 = sun_dir_enu.lerp(moon_dir_enu, night_factor).normalized()
		if light_dir.length_squared() < 0.001:
			light_dir = Vector3(0.4, 0.7, -0.5).normalized()
		light_dir.y = maxf(light_dir.y, 0.35)
		light_dir = light_dir.normalized()

		var up_vec: Vector3 = Vector3.FORWARD if absf(light_dir.dot(Vector3.UP)) > 0.98 else Vector3.UP
		sun_light.look_at_from_position(Vector3.ZERO, -light_dir, up_vec)

		var day_energy: float = 1.18 * lerpf(1.0, 0.55, cloud_cover)
		var night_energy: float = 0.45
		sun_light.light_energy = lerpf(day_energy, night_energy, night_factor)

		var day_col: Color = Color(0.98, 0.94, 0.88).lerp(
			Color(0.85, 0.55, 0.42),
			clampf(1.0 - absf(sun_elev_deg) / 15.0, 0.0, 1.0) * day_factor
		)
		var night_col: Color = Color(0.68, 0.78, 0.96)
		sun_light.light_color = day_col.lerp(night_col, night_factor)

	var horizon_col: Color = Color(0.72, 0.79, 0.86).lerp(Color(0.16, 0.21, 0.32), night_factor)
	horizon_col = horizon_col.lerp(Color(0.55, 0.58, 0.62), cloud_cover * 0.45 * day_factor)
	horizon_col = Color(
		maxf(horizon_col.r, 0.16),
		maxf(horizon_col.g, 0.21),
		maxf(horizon_col.b, 0.32)
	)

	var sky_top_col: Color = Color(0.32, 0.52, 0.78).lerp(Color(0.08, 0.12, 0.21), night_factor)
	sky_top_col = Color(
		maxf(sky_top_col.r, 0.08),
		maxf(sky_top_col.g, 0.12),
		maxf(sky_top_col.b, 0.21)
	)

	var ground_bot_col: Color = Color(0.14, 0.16, 0.18).lerp(Color(0.09, 0.11, 0.15), night_factor)
	ground_bot_col = Color(
		maxf(ground_bot_col.r, 0.09),
		maxf(ground_bot_col.g, 0.11),
		maxf(ground_bot_col.b, 0.15)
	)

	if _sky_material != null:
		_sky_material.sky_horizon_color = horizon_col
		_sky_material.ground_horizon_color = horizon_col
		_sky_material.sky_top_color = sky_top_col
		_sky_material.ground_bottom_color = ground_bot_col

	if world_environment != null and world_environment.environment != null:
		world_environment.environment.fog_light_color = horizon_col
		world_environment.environment.fog_depth_end = minf(_base_fog_end, maxf(80.0, visibility_m * 0.25))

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
