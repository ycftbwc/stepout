class_name MainScene
extends Node3D

var world_env: WorldEnvironment
var sun_light: DirectionalLight3D
var render_env_ctrl: RenderEnvironmentController
var chunk_streamer: ChunkStreamer
var player: PlayerController
var third_person_cam: ThirdPersonCamera
var adaptive_quality: AdaptiveQuality
var perf_overlay: PerfOverlay
var go_outside: GoOutsideController
var hud_node: GoOutsideHud
var _ambient_player: AudioStreamPlayer

var _loc_hud_accum: float = 0.0
var _env_sync_accum: float = 0.0
var _ci_phase1: bool = false
var _ci_smoke: bool = false
var _ci_switch_test: bool = false
var _ci_out_dir: String = ""


func _ready() -> void:
	_setup_input_map()
	_parse_cmdline_args()
	_build_scene_tree()

	go_outside.configure_location(
		GoOutsideController.DEFAULT_LAT,
		GoOutsideController.DEFAULT_LON,
		GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
		true,
		true
	)

	chunk_streamer.chunk_data_provider = Callable(go_outside, &"provide_chunk_data")
	if _ci_phase1 or _ci_smoke or _ci_switch_test:
		chunk_streamer.use_threads = false
		chunk_streamer.commit_budget_usec = 1000000

	player.position = go_outside.doorstep_local_pos
	player.floor_safety_y = go_outside.doorstep_local_pos.y - 0.5
	chunk_streamer.update_player_position(player.position)
	chunk_streamer.flush_chunk_sync(Vector2i.ZERO)
	third_person_cam.snap_to_target()
	_sync_environment()
	_sync_hud_status()

	if _ci_switch_test:
		_run_ci_switch_test.call_deferred()
	elif _ci_phase1 or _ci_smoke:
		_run_ci_capture.call_deferred()
	else:
		_start_ambient_audio()
		_set_mouse_capture(true)
		if hud_node != null:
			hud_node.play_reveal_fade()
			hud_node.show_location_toast(go_outside.current_place_name + " · Ready")


func _process(delta: float) -> void:
	if _ci_phase1 or _ci_smoke or _ci_switch_test:
		return
	_loc_hud_accum += maxf(0.0, delta)
	if _loc_hud_accum >= 0.25:
		_loc_hud_accum = 0.0
		_sync_live_location_hud()
	if player != null and third_person_cam != null:
		player.camera_yaw_rad = third_person_cam.yaw_rad
		if hud_node != null:
			hud_node.set_compass_yaw(third_person_cam.yaw_rad)
			hud_node.set_stamina(player.stamina)
	if player != null and chunk_streamer != null:
		player.floor_safety_y = chunk_streamer.get_chunk_height_at(player.position)
		chunk_streamer.update_player_position(player.position)
	_env_sync_accum += maxf(0.0, delta)
	if _env_sync_accum >= 0.25:
		_env_sync_accum = 0.0
		_sync_environment()
	if render_env_ctrl != null and third_person_cam != null and go_outside != null:
		var rain_val: float = float(go_outside.current_weather.get("rain_intensity", 0.0))
		render_env_ctrl.update_rain_camera(third_person_cam.get_camera(), rain_val)
		_update_ambient_audio(rain_val)
	if perf_overlay != null and chunk_streamer != null:
		perf_overlay.set_active_chunks(chunk_streamer.get_active_chunk_count())


func _sync_environment() -> void:
	if render_env_ctrl == null or go_outside == null or chunk_streamer == null:
		return
	var offset_m: Vector2 = Vector2(
		float(chunk_streamer.origin_chunk_offset.x) * GeoProjection.CHUNK_SIZE_M,
		float(chunk_streamer.origin_chunk_offset.y) * GeoProjection.CHUNK_SIZE_M
	)
	render_env_ctrl.update_from_sim(
		go_outside.current_astro,
		go_outside.current_weather,
		offset_m,
		0.0
	)
	if chunk_streamer != null and go_outside != null:
		chunk_streamer.set_night_factor(float(go_outside.current_astro.get("night_factor", 0.0)))


func _sync_hud_status() -> void:
	if hud_node == null or go_outside == null:
		return
	var w_label: String = str(go_outside.current_weather.get("weather_label", "Clear"))
	var temp_c: float = float(go_outside.current_weather.get("temperature_c", 18.0))
	var badge: String = go_outside.last_status_text
	if go_outside.is_loading:
		badge = "Loading..."
	hud_node.set_status_full(go_outside.target_unix_utc, w_label, temp_c, badge)
	_sync_live_location_hud()


func _on_step_out_requested(lat: float, lon: float, unix_utc: int, offline: bool, preset_idx: int) -> void:
	if player != null:
		player.physics_frozen = true
	if adaptive_quality != null:
		adaptive_quality.apply_preset(preset_idx)
	if hud_node != null and go_outside != null:
		var w_label: String = str(go_outside.current_weather.get("weather_label", "Clear"))
		var temp_c: float = float(go_outside.current_weather.get("temperature_c", 18.0))
		hud_node.set_status_full(unix_utc, w_label, temp_c, "Loading...")
	if go_outside != null:
		go_outside.load_location_async(lat, lon, unix_utc, offline)


func _on_location_loading(_label: String) -> void:
	_sync_hud_status()


func _on_location_ready(status_text: String, _is_live_osm: bool) -> void:
	if player != null and go_outside != null:
		player.position = go_outside.doorstep_local_pos
		player.floor_safety_y = go_outside.doorstep_local_pos.y - 0.5
		if chunk_streamer != null:
			chunk_streamer.reset_for_new_location(player.position)
		player.physics_frozen = false
	if third_person_cam != null:
		third_person_cam.snap_to_target()
	_sync_environment()
	_sync_hud_status()
	if not (_ci_phase1 or _ci_smoke or _ci_switch_test) and hud_node != null:
		hud_node.play_reveal_fade()
		hud_node.show_location_toast(status_text)


func _on_hud_modal_toggled(is_open: bool) -> void:
	if third_person_cam != null:
		third_person_cam.orbit_enabled = not is_open
	_set_mouse_capture(not is_open)


func _unhandled_input(event: InputEvent) -> void:
	if _ci_phase1 or _ci_smoke or _ci_switch_test:
		return
	if event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_ESCAPE:
			if hud_node != null and not hud_node.is_modal_open():
				Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _set_mouse_capture(captured: bool) -> void:
	if _ci_phase1 or _ci_smoke or _ci_switch_test:
		return
	if DisplayServer.get_name().to_lower().contains("headless"):
		return
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE)


func _sync_live_location_hud() -> void:
	if hud_node == null or go_outside == null or player == null or chunk_streamer == null:
		return
	var ctx: Dictionary = go_outside.get_live_location_context(player.position, chunk_streamer.origin_chunk_offset)
	hud_node.set_live_location(ctx)


func _start_ambient_audio() -> void:
	if _ambient_player != null:
		return
	_ambient_player = AudioStreamPlayer.new()
	_ambient_player.name = "AmbientAudioPlayer"
	_ambient_player.volume_db = -34.0
	_ambient_player.stream = create_ambient_wav()
	add_child(_ambient_player)
	_ambient_player.play()


func _update_ambient_audio(rain_val: float) -> void:
	if _ambient_player == null:
		return
	var target_db: float = lerpf(-34.0, -18.0, clampf(rain_val, 0.0, 1.0))
	_ambient_player.volume_db = target_db


static func create_ambient_wav() -> AudioStreamWAV:
	var sample_rate: int = 16000
	var num_samples: int = sample_rate * 2 # 2s seamless breeze/rain loop
	var data: PackedByteArray = PackedByteArray()
	data.resize(num_samples * 2)
	var lp1: float = 0.0
	var lp2: float = 0.0
	var hp_prev: float = 0.0
	var hp_out: float = 0.0
	var seed_val: int = 1337
	for i: int in range(num_samples):
		seed_val = (seed_val * 1103515245 + 12345) & 0x7FFFFFFF
		var rnd: float = (float(seed_val % 2000) / 1000.0) - 1.0
		lp1 = lerpf(lp1, rnd, 0.10)
		lp2 = lerpf(lp2, lp1, 0.18)
		hp_out = 0.96 * (hp_out + lp2 - hp_prev)
		hp_prev = lp2
		var phase: float = float(i) / float(num_samples)
		var edge_fade: float = sin(clampf(phase * 40.0, 0.0, 1.0) * PI * 0.5) * sin(clampf((1.0 - phase) * 40.0, 0.0, 1.0) * PI * 0.5)
		var gust: float = 0.65 + 0.35 * sin(phase * TAU)
		var s: float = clampf(hp_out * gust * edge_fade * 0.18, -0.35, 0.35)
		data.encode_s16(i * 2, int(roundf(s * 32767.0)))
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = num_samples
	wav.data = data
	return wav


static func _create_ambient_wav() -> AudioStreamWAV:
	return create_ambient_wav()


func _build_scene_tree() -> void:
	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	add_child(world_env)

	sun_light = DirectionalLight3D.new()
	sun_light.name = "SunLight"
	add_child(sun_light)

	go_outside = GoOutsideController.new()
	go_outside.name = "GoOutsideController"
	add_child(go_outside)
	go_outside.location_loading.connect(_on_location_loading)
	go_outside.location_ready.connect(_on_location_ready)

	render_env_ctrl = RenderEnvironmentController.new()
	render_env_ctrl.name = "RenderEnvironmentController"
	render_env_ctrl.world_environment = world_env
	render_env_ctrl.sun_light = sun_light
	add_child(render_env_ctrl)

	chunk_streamer = ChunkStreamer.new()
	chunk_streamer.name = "ChunkStreamer"
	chunk_streamer.material_library = render_env_ctrl.material_library
	add_child(chunk_streamer)

	player = PlayerController.new()
	player.name = "PlayerController"
	add_child(player)

	third_person_cam = ThirdPersonCamera.new()
	third_person_cam.name = "ThirdPersonCamera"
	third_person_cam.target = player
	add_child(third_person_cam)
	if third_person_cam.get_spring_arm() != null:
		third_person_cam.get_spring_arm().add_excluded_object(player.get_rid())

	adaptive_quality = AdaptiveQuality.new()
	adaptive_quality.name = "AdaptiveQuality"
	adaptive_quality.feature_registry = go_outside.feature_registry
	adaptive_quality.preset = AdaptiveQuality.Preset.AUTO
	add_child(adaptive_quality)
	adaptive_quality.preset_applied.connect(_on_preset_applied)
	adaptive_quality.shed_changed.connect(_on_shed_changed)
	adaptive_quality.apply_preset(adaptive_quality.preset)

	perf_overlay = PerfOverlay.new()
	perf_overlay.name = "PerfOverlay"
	perf_overlay.adaptive_quality = adaptive_quality
	add_child(perf_overlay)

	hud_node = GoOutsideHud.new()
	hud_node.name = "GoOutsideHud"
	add_child(hud_node)
	hud_node.step_out_requested.connect(_on_step_out_requested)
	hud_node.modal_toggled.connect(_on_hud_modal_toggled)


func _on_preset_applied(effective_preset: int, _render_scale: float) -> void:
	if render_env_ctrl != null:
		render_env_ctrl.apply_preset(effective_preset)


func _on_shed_changed(_shed_level: int) -> void:
	if chunk_streamer != null and adaptive_quality != null:
		chunk_streamer.set_ring1_enabled(adaptive_quality.ring1_enabled)
	if render_env_ctrl != null and adaptive_quality != null:
		render_env_ctrl.set_shadows_allowed(adaptive_quality.shed_level < 2)


func _parse_cmdline_args() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--ci-phase1":
			_ci_phase1 = true
		elif arg == "--ci-smoke":
			_ci_smoke = true
		elif arg == "--ci-switch-test":
			_ci_switch_test = true
		elif arg.begins_with("--out-dir="):
			_ci_out_dir = arg.substr(10).strip_edges()
	if not _ci_out_dir.is_empty() and not _ci_out_dir.is_absolute_path():
		var pwd: String = OS.get_environment("PWD").strip_edges()
		if not pwd.is_empty():
			_ci_out_dir = pwd.path_join(_ci_out_dir)
	if (_ci_phase1 or _ci_smoke or _ci_switch_test) and _ci_out_dir.is_empty():
		_ci_out_dir = OS.get_user_data_dir().path_join("ci_phase1")


func _setup_input_map() -> void:
	_ensure_key_action(&"move_forward", KEY_W)
	_ensure_key_action(&"move_back", KEY_S)
	_ensure_key_action(&"move_left", KEY_A)
	_ensure_key_action(&"move_right", KEY_D)
	_ensure_key_action(&"sprint", KEY_SHIFT)
	_ensure_key_action(&"jump", KEY_SPACE)
	_ensure_key_action(&"crouch", KEY_C)
	_ensure_key_action(&"crouch", KEY_CTRL)
	_ensure_key_action(&"toggle_hud", KEY_TAB)


static func _ensure_key_action(action_name: StringName, keycode: Key) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	for ev: InputEvent in InputMap.action_get_events(action_name):
		if ev is InputEventKey and (ev as InputEventKey).keycode == keycode:
			return
	var key_ev: InputEventKey = InputEventKey.new()
	key_ev.keycode = keycode
	InputMap.action_add_event(action_name, key_ev)


func _run_ci_switch_test() -> void:
	go_outside.configure_location(35.6762, 139.6503, 1718452800, true, false)
	player.position = go_outside.doorstep_local_pos
	chunk_streamer.reset_for_new_location(player.position)
	third_person_cam.snap_to_target()
	_sync_environment()
	_sync_hud_status()

	await get_tree().process_frame
	await get_tree().process_frame

	var origin_data: Dictionary = go_outside.provide_chunk_data(Vector2i.ZERO)
	var b_list: Array = origin_data.get("buildings", []) as Array
	if b_list.is_empty():
		push_error("CI switch test failed: buildings == 0")
		get_tree().quit(1)
		return

	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		push_error("CI switch test failed: null viewport image")
		get_tree().quit(1)
		return

	var has_non_black: bool = false
	var w: int = img.get_width()
	var h: int = img.get_height()
	for sy: int in range(0, h, maxi(1, h / 16)):
		for sx: int in range(0, w, maxi(1, w / 16)):
			var c: Color = img.get_pixel(sx, sy)
			if c.r > 0.02 or c.g > 0.02 or c.b > 0.02:
				has_non_black = true
				break
		if has_non_black:
			break

	if not has_non_black:
		push_error("CI switch test failed: viewport image is all black")
		get_tree().quit(1)
		return

	get_tree().quit(0)


func _run_ci_capture() -> void:
	DirAccess.make_dir_recursive_absolute(_ci_out_dir)

	go_outside.set_time_and_weather_override(
		GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
		{"wetness": 0.0, "rain_intensity": 0.0, "cloud_cover": 0.15, "visibility_m": 24000.0, "weather_label": "Clear"}
	)
	_sync_environment()
	_sync_hud_status()

	var start_pos: Vector3 = player.position
	var draw_calls_max: int = 0
	var triangles_max: int = 0
	var rss_mb_peak: float = 0.0

	player.set_scripted_input(Vector2(0.0, -1.0), false, false, false)
	for _i: int in range(25):
		await get_tree().process_frame
		chunk_streamer.update_player_position(player.position)
		_sync_environment()
		var dc: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		var tris: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
		var rss: float = AdaptiveQuality.read_process_rss_mb()
		draw_calls_max = maxi(draw_calls_max, dc)
		triangles_max = maxi(triangles_max, tris)
		rss_mb_peak = maxf(rss_mb_peak, rss)

	player.clear_scripted_input()
	var player_moved_m: float = player.position.distance_to(start_pos)

	var screenshots: Array[String] = []

	if _ci_smoke and not _ci_phase1:
		var cam: Camera3D = third_person_cam.get_camera()
		if cam != null:
			cam.current = true
		third_person_cam.snap_to_target()
		await get_tree().process_frame
		await get_tree().process_frame
		var img: Image = get_viewport().get_texture().get_image()
		if img != null:
			img.save_png(_ci_out_dir.path_join("cam_01.png"))
			screenshots.append("cam_01.png")
	else:
		var ci_cam: Camera3D = Camera3D.new()
		ci_cam.name = "CiPhase1Camera"
		ci_cam.fov = 65.0
		ci_cam.far = 600.0
		add_child(ci_cam)
		ci_cam.current = true

		var base_p: Vector3 = player.position

		# 1. Street eye-level day (Noon clear)
		render_env_ctrl.update_rain_camera(ci_cam, 0.0)
		await _capture_angle(
			ci_cam,
			base_p + Vector3(2.8, 1.8, 16.0),
			base_p + Vector3(-4.0, 4.5, -35.0),
			"01_street_eye_day.png",
			screenshots
		)

		# 2. Street eye-level rain dusk (~20:05 UTC sunset + wet puddles + lit open shops + rain streaks)
		var dusk_unix: int = GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC + 29100
		go_outside.set_time_and_weather_override(
			dusk_unix,
			{"wetness": 0.85, "rain_intensity": 0.7, "cloud_cover": 0.65, "visibility_m": 4500.0, "weather_label": "Rain"}
		)
		_sync_environment()
		_sync_hud_status()
		render_env_ctrl.update_rain_camera(ci_cam, 0.7)
		await _capture_angle(
			ci_cam,
			base_p + Vector3(2.8, 1.8, 16.0),
			base_p + Vector3(-4.0, 4.5, -35.0),
			"02_street_eye_rain_dusk.png",
			screenshots
		)

		# Restore day clear for angles 3-5
		go_outside.set_time_and_weather_override(
			GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
			{"wetness": 0.0, "rain_intensity": 0.0, "cloud_cover": 0.15, "visibility_m": 24000.0, "weather_label": "Clear"}
		)
		render_env_ctrl.apply_preset(adaptive_quality.effective_preset)
		_sync_environment()
		_sync_hud_status()
		render_env_ctrl.update_rain_camera(ci_cam, 0.0)

		# 3. Intersection elevated (12m height, ~35 deg downward pitch)
		await _capture_angle(
			ci_cam,
			base_p + Vector3(-16.0, 12.0, 22.0),
			base_p + Vector3(0.0, 0.0, -4.0),
			"03_intersection_elevated.png",
			screenshots
		)

		# 4. Horizon Ring 1 vista (25m height looking out over Ring 0 -> Ring 1 fog)
		await _capture_angle(
			ci_cam,
			base_p + Vector3(0.0, 25.0, 32.0),
			base_p + Vector3(0.0, 6.0, -210.0),
			"04_horizon_ring1.png",
			screenshots
		)

		# 5. Closeup hero (3.2m from player on street)
		await _capture_angle(
			ci_cam,
			base_p + Vector3(1.8, 1.35, 2.65),
			base_p + Vector3(0.0, 0.9, 0.0),
			"05_closeup_hero.png",
			screenshots
		)

		ci_cam.queue_free()

	var render_method: String = RenderingServer.get_current_rendering_method()
	var renderer_tag: String = "opengl3" if render_method == "gl_compatibility" else render_method
	var vram_est_mb: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / (1024.0 * 1024.0)

	var o_data: Dictionary = go_outside.provide_chunk_data(Vector2i.ZERO)
	var o_bldgs: int = (o_data.get("buildings", []) as Array).size()
	var o_roads: int = (o_data.get("roads", []) as Array).size()
	var telemetry: Dictionary = {
		"renderer": renderer_tag,
		"adapter_name": RenderingServer.get_video_adapter_name(),
		"draw_calls_max": draw_calls_max,
		"triangles_max": triangles_max,
		"rss_mb_peak": rss_mb_peak,
		"vram_est_mb": vram_est_mb,
		"active_chunks": chunk_streamer.get_active_chunk_count(),
		"impostor_chunks": chunk_streamer.get_impostor_chunk_count(),
		"origin_buildings": o_bldgs,
		"origin_roads": o_roads,
		"player_moved_m": player_moved_m,
		"screenshots": screenshots,
	}

	var tel_name: String = "telemetry.json" if (_ci_smoke and not _ci_phase1) else "phase1_telemetry.json"
	var tel_path: String = _ci_out_dir.path_join(tel_name)
	var f: FileAccess = FileAccess.open(tel_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(telemetry, "\t"))
		f.close()

	get_tree().quit(0)


func _capture_angle(
	cam: Camera3D,
	cam_pos: Vector3,
	look_target: Vector3,
	filename: String,
	out_list: Array[String]
) -> void:
	cam.look_at_from_position(cam_pos, look_target, Vector3.UP)
	if render_env_ctrl != null and go_outside != null:
		render_env_ctrl.update_rain_camera(cam, float(go_outside.current_weather.get("rain_intensity", 0.0)))
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		var full_path: String = _ci_out_dir.path_join(filename)
		img.save_png(full_path)
		out_list.append(filename)
