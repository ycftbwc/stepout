extends Node3D

const LUT_PATH := "res://assets/luts/stepout_neutral_v1.png"
const LUT_SIZE := 16
const CI_WAIT_FRAMES := 30

var _ci_smoke: bool = false
var _out_dir: String = ""
var _frame_count: int = 0
var _lut_tex: ImageTexture3D = null
var _hud_label: Label = null


func _ready() -> void:
	_parse_user_args()
	_build_environment()
	_build_lighting()
	_build_geometry()
	_build_camera()
	_build_hud()


func _parse_user_args() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for arg: String in args:
		if arg == "--ci-smoke":
			_ci_smoke = true
		elif arg.begins_with("--out-dir="):
			_out_dir = arg.substr("--out-dir=".length()).strip_edges()
	if not _out_dir.is_empty() and not _out_dir.is_absolute_path():
		var pwd: String = OS.get_environment("PWD").strip_edges()
		if not pwd.is_empty():
			_out_dir = pwd.path_join(_out_dir)


func _load_lut_3d() -> ImageTexture3D:
	var tex: Texture2D = ResourceLoader.load(LUT_PATH) as Texture2D
	if tex == null:
		return null
	var src_img: Image = tex.get_image()
	if src_img == null:
		return null
	if src_img.is_compressed():
		var decomp_err: Error = src_img.decompress()
		if decomp_err != OK:
			return null
	if src_img.get_width() != LUT_SIZE * LUT_SIZE or src_img.get_height() != LUT_SIZE:
		return null

	var slices: Array[Image] = []
	slices.resize(LUT_SIZE)
	for z: int in range(LUT_SIZE):
		var slice_img: Image = Image.create(LUT_SIZE, LUT_SIZE, false, src_img.get_format())
		slice_img.blit_rect(src_img, Rect2i(z * LUT_SIZE, 0, LUT_SIZE, LUT_SIZE), Vector2i.ZERO)
		slices[z] = slice_img

	var lut3d: ImageTexture3D = ImageTexture3D.new()
	var err: Error = lut3d.create(src_img.get_format(), LUT_SIZE, LUT_SIZE, LUT_SIZE, false, slices)
	if err != OK:
		return null
	return lut3d


func _build_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.28, 0.45, 0.72)
	sky_mat.sky_horizon_color = Color(0.65, 0.74, 0.84)
	sky_mat.ground_bottom_color = Color(0.18, 0.20, 0.22)
	sky_mat.ground_horizon_color = Color(0.45, 0.48, 0.52)

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.fog_enabled = true
	env.fog_light_color = Color(0.65, 0.74, 0.84)
	env.fog_density = 0.004

	_lut_tex = _load_lut_3d()
	if _lut_tex != null:
		env.adjustment_enabled = true
		env.adjustment_color_correction = _lut_tex

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_lighting() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = false
	sun.light_energy = 1.15
	sun.rotation_degrees = Vector3(-45.0, 35.0, 0.0)
	add_child(sun)


func _build_geometry() -> void:
	var ground_mesh := PlaneMesh.new()
	ground_mesh.size = Vector2(40.0, 40.0)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color("#3A3D42")
	ground_mat.roughness = 0.9
	ground_mesh.material = ground_mat

	var ground := MeshInstance3D.new()
	ground.name = "GroundQuad"
	ground.mesh = ground_mesh
	add_child(ground)

	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(2.5, 2.5, 2.5)
	var box_mat := StandardMaterial3D.new()
	box_mat.albedo_color = Color("#C4B9A8")
	box_mat.roughness = 0.75
	box_mesh.material = box_mat

	var box := MeshInstance3D.new()
	box.name = "MaquetteBox"
	box.mesh = box_mesh
	box.position = Vector3(0.0, 1.25, 0.0)
	add_child(box)


func _build_camera() -> void:
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	cam.position = Vector3(5.5, 4.0, 6.5)
	cam.current = true
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.0, 0.0), Vector3.UP)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HudLayer"
	add_child(layer)

	_hud_label = Label.new()
	_hud_label.position = Vector2(12.0, 12.0)
	_hud_label.text = "StepOut CI Smoke | Method: %s | GL: %s" % [
		RenderingServer.get_current_rendering_method(),
		RenderingServer.get_video_adapter_name()
	]
	layer.add_child(_hud_label)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and key_ev.keycode == KEY_ESCAPE:
			get_tree().quit(0)


func _process(_delta: float) -> void:
	if not _ci_smoke:
		return
	_frame_count += 1
	if _frame_count == CI_WAIT_FRAMES:
		_run_ci_capture_and_quit()


func _read_vm_rss_kb() -> int:
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f == null:
		return -1
	while not f.eof_reached():
		var line: String = f.get_line()
		if line.begins_with("VmRSS:"):
			var parts: PackedStringArray = line.substr(6).strip_edges().split(" ", false)
			if parts.size() > 0:
				return parts[0].to_int()
	return -1


func _run_ci_capture_and_quit() -> void:
	if _lut_tex == null or not _lut_tex.get_rid().is_valid():
		push_error("CI Smoke failed: ImageTexture3D LUT is invalid.")
		get_tree().quit(1)
		return

	if _out_dir.is_empty():
		push_error("CI Smoke failed: --out-dir=<dir> is required.")
		get_tree().quit(1)
		return

	var mk_err: Error = DirAccess.make_dir_recursive_absolute(_out_dir)
	if mk_err != OK:
		push_error("CI Smoke failed: could not create out-dir: %s" % _out_dir)
		get_tree().quit(1)
		return

	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		push_error("CI Smoke failed: viewport image is null.")
		get_tree().quit(1)
		return

	var png_path: String = _out_dir.path_join("cam_01.png")
	var png_err: Error = img.save_png(png_path)
	if png_err != OK:
		push_error("CI Smoke failed: could not save %s" % png_path)
		get_tree().quit(1)
		return

	var rss_kb: int = _read_vm_rss_kb()
	var rss_mb: float = round(float(rss_kb) / 1024.0 * 10.0) / 10.0 if rss_kb >= 0 else -1.0
	var render_method: String = RenderingServer.get_current_rendering_method()
	var renderer_tag: String = "opengl3" if render_method == "gl_compatibility" else render_method

	var telemetry: Dictionary = {
		"renderer": renderer_tag,
		"rendering_method": render_method,
		"adapter_name": RenderingServer.get_video_adapter_name(),
		"adapter_vendor": RenderingServer.get_video_adapter_vendor(),
		"adapter_api_version": RenderingServer.get_video_adapter_api_version(),
		"resolution": "%dx%d" % [get_viewport().size.x, get_viewport().size.y],
		"frames_sampled": _frame_count,
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"vm_rss_kb": rss_kb,
		"rss_mb_peak": rss_mb,
		"lut_valid": true,
	}

	var json_path: String = _out_dir.path_join("telemetry.json")
	var jf := FileAccess.open(json_path, FileAccess.WRITE)
	if jf == null:
		push_error("CI Smoke failed: could not write %s" % json_path)
		get_tree().quit(1)
		return
	jf.store_string(JSON.stringify(telemetry, "\t"))
	jf.close()

	get_tree().quit(0)
