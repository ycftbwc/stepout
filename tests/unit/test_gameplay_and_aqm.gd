extends GdUnitTestSuite


func test_player_controller_stamina_crouch_swim_and_stumble() -> void:
	var player: PlayerController = PlayerController.new()
	player._ready()
	player.water_enabled = true
	player.water_level_m = -0.5
	player.position = Vector3(0.0, 0.0, 0.0)

	# Sprint drains stamina
	var start_stamina: float = player.stamina
	player.set_scripted_input(Vector2(0.0, -1.0), true, false, false)
	player.step_movement(0.5, 0.0)
	assert_float(player.stamina).is_less(start_stamina)
	assert_int(player.state).is_equal(PlayerController.MoveState.SPRINT)

	# Idle regenerates stamina
	var drained_stamina: float = player.stamina
	player.set_scripted_input(Vector2.ZERO, false, false, false)
	player.step_movement(1.0, 0.0)
	assert_float(player.stamina).is_greater(drained_stamina)

	# Crouch reduces capsule height
	player.set_scripted_input(Vector2.ZERO, false, false, true)
	player.step_movement(0.2, 0.0)
	assert_bool(player.is_crouching()).is_true()
	assert_float(player.get_current_height_m()).is_less(PlayerController.STAND_HEIGHT)

	# Swim mode when below water_level_m
	player.position.y = -1.2
	player.set_scripted_input(Vector2(0.0, -1.0), false, false, false)
	player.step_movement(0.1, 0.0)
	assert_int(player.state).is_equal(PlayerController.MoveState.SWIM)

	# Hard-fall stumble trigger
	player.position.y = 0.0
	player.trigger_hard_fall_landing(15.0)
	assert_int(player.state).is_equal(PlayerController.MoveState.STUMBLE_RAGDOLL)

	player.free()


func test_third_person_camera_angles_and_spring_arm() -> void:
	var cam_rig: ThirdPersonCamera = ThirdPersonCamera.new()
	cam_rig._ready()
	assert_object(cam_rig.get_spring_arm()).is_not_null()
	assert_object(cam_rig.get_camera()).is_not_null()
	cam_rig.set_scripted_angles(0.75, -0.35, 5.0)
	assert_float(cam_rig.yaw_rad).is_equal_approx(0.75, 0.001)
	assert_float(cam_rig.pitch_rad).is_equal_approx(-0.35, 0.001)
	assert_float(cam_rig.get_spring_arm().spring_length).is_equal_approx(5.0, 0.001)
	cam_rig.free()


func test_adaptive_quality_hysteresis_step_down_and_up() -> void:
	var reg: FeatureRegistry = FeatureRegistry.new()
	reg.register_defaults()

	var aqm: AdaptiveQuality = AdaptiveQuality.new()
	aqm.feature_registry = reg
	aqm.apply_preset(AdaptiveQuality.Preset.AUTO)

	# Feed sustained 35ms frame times so EMA crosses 31ms and sustains >= 2s
	for _i: int in range(30):
		aqm.evaluate_sample(0.5, 35.0, 850.0)
	assert_int(aqm.shed_level).is_greater_equal(1)
	assert_bool(reg.is_enabled(&"living_world_audio")).is_false()

	# Feed sustained 16ms frame times with 700 MB UMA so EMA drops < 22ms and restores
	for _i: int in range(100):
		aqm.evaluate_sample(0.5, 16.0, 700.0)
	assert_int(aqm.shed_level).is_equal(0)
	assert_bool(reg.is_enabled(&"living_world_audio")).is_true()

	aqm.free()


func test_perf_overlay_report_privacy_and_schema() -> void:
	var report: String = PerfOverlay.build_report_text({
		"cpu_name": "Pentium N5000",
		"gpu_name": "UHD Graphics 605",
		"preset_name": "Low",
		"render_scale": 0.85,
		"fps": 30.2,
		"p50_ms": 27.5,
		"p95_ms": 31.8,
		"draw_calls": 72,
		"triangles": 64000,
		"rss_mb": 690.0,
		"vram_mb": 210.0,
		"active_chunks": 9,
	})
	assert_bool(report.contains("=== STEPOUT PERF REPORT ===")).is_true()
	assert_bool(report.contains("DrawCalls: 72")).is_true()
	assert_bool(report.contains("home_location")).is_false()
	assert_bool(report.contains("lat")).is_false()
	assert_bool(report.contains("lon")).is_false()



func test_audio_wav_is_signed_16bit_no_dc_scream() -> void:
	var amb: AudioStreamWAV = MainScene.create_ambient_wav()
	assert_int(amb.format).is_equal(AudioStreamWAV.FORMAT_16_BITS)
	assert_bool(amb.data.size() >= 16000 * 2).is_true()
	var sum_s: float = 0.0
	var max_abs: float = 0.0
	var n: int = amb.data.size() / 2
	for i: int in range(n):
		var v: float = float(amb.data.decode_s16(i * 2)) / 32767.0
		sum_s += v
		max_abs = maxf(max_abs, absf(v))
	assert_float(absf(sum_s / float(n))).is_less(0.02)
	assert_float(max_abs).is_less(0.36)

	var step: AudioStreamWAV = PlayerController.create_footstep_wav()
	assert_int(step.format).is_equal(AudioStreamWAV.FORMAT_16_BITS)
	assert_bool(step.data.size() >= 1000).is_true()
	var step_sum: float = 0.0
	var step_n: int = step.data.size() / 2
	for i: int in range(step_n):
		step_sum += float(step.data.decode_s16(i * 2)) / 32767.0
	assert_float(absf(step_sum / float(step_n))).is_less(0.03)


func test_overpass_street_name_and_live_location_context() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(
		GoOutsideController.DEFAULT_LAT,
		GoOutsideController.DEFAULT_LON,
		GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
		true,
		true
	)
	var ctx: Dictionary = ctrl.get_live_location_context(ctrl.doorstep_local_pos, Vector2i.ZERO)
	assert_bool(str(ctx.get("place", "")).contains("Paris")).is_true()
	assert_bool(not str(ctx.get("street", "")).is_empty()).is_true()
	assert_float(absf(float(ctx.get("lat", 0.0)) - GoOutsideController.DEFAULT_LAT)).is_less(0.02)
	assert_float(absf(float(ctx.get("lon", 0.0)) - GoOutsideController.DEFAULT_LON)).is_less(0.02)
	ctrl.free()
