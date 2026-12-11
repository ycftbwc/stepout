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


func test_chunk_streamer_car_color_invariance_and_lamp_cleanup() -> void:
	var cs: ChunkStreamer = ChunkStreamer.new()
	cs.use_threads = false
	cs._ready()

	var pos_a: Vector3 = Vector3(12.5, 0.0, -8.0)
	var pos_b: Vector3 = Vector3(44.0, 0.0, 19.5)
	var col_a: Color = ChunkStreamer.get_car_color_for_world_pos(Vector2i(0, 0), pos_a)
	var col_b: Color = ChunkStreamer.get_car_color_for_world_pos(Vector2i(1, -2), pos_b)

	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	var xf_a: Transform3D = Transform3D(Basis.IDENTITY, pos_a)
	var xf_b: Transform3D = Transform3D(Basis.IDENTITY, pos_b)
	var xf_c: Transform3D = Transform3D(Basis.IDENTITY, Vector3(95.0, 0.0, 95.0))
	var col_c: Color = ChunkStreamer.get_car_color_for_world_pos(Vector2i(2, 2), xf_c.origin)
	var mesh_box: ArrayMesh = ArrayMesh.new()
	var xforms_in: Array[Transform3D] = [xf_a, xf_b, xf_c]
	var colors_in: Array[Color] = [col_a, col_b, col_c]
	var capped1: Dictionary = ChunkStreamer._cap_nearest_cars(xforms_in, colors_in, pos_a, 2)
	var out_xf1: Array[Transform3D] = capped1["xforms"] as Array[Transform3D]
	var out_col1: Array[Color] = capped1["colors"] as Array[Color]
	assert_bool(out_xf1[0].origin.is_equal_approx(pos_a)).is_true()
	assert_bool(out_col1[0].is_equal_approx(col_a)).is_true()
	ChunkStreamer._populate_cars_mmi(mmi, mesh_box, out_xf1, out_col1)
	assert_bool(mmi.multimesh != null).is_true()
	assert_bool(mmi.multimesh.use_colors).is_true()
	assert_int(mmi.multimesh.instance_count).is_equal(2)

	# Near pos_b -> order flips cleanly, colors stay glued to each car
	var capped2: Dictionary = ChunkStreamer._cap_nearest_cars(xforms_in, colors_in, pos_b, 2)
	var out_xf2: Array[Transform3D] = capped2["xforms"] as Array[Transform3D]
	var out_col2: Array[Color] = capped2["colors"] as Array[Color]
	assert_bool(out_xf2[0].origin.is_equal_approx(pos_b)).is_true()
	assert_bool(out_col2[0].is_equal_approx(col_b)).is_true()
	assert_bool(out_col2[1].is_equal_approx(col_a)).is_true()
	assert_bool(ChunkStreamer.get_car_color_for_world_pos(Vector2i(1, -2), pos_b).is_equal_approx(col_b)).is_true()
	ChunkStreamer._populate_cars_mmi(mmi, mesh_box, out_xf2, out_col2)
	assert_int(mmi.multimesh.instance_count).is_equal(2)
	mmi.free()

	# Rain streaks scroll downward (UV.y 0=top +half_h -> 1=bottom -half_h => minus TIME)
	var rain_src: String = FileAccess.get_file_as_string("res://src/rendering/shaders/rain_cylinder.gdshader")
	assert_bool(rain_src.contains("base_uv.y * row_scale - TIME")).is_true()
	var env_src: String = FileAccess.get_file_as_string("res://src/rendering/RenderEnvironmentController.gd")
	assert_bool(env_src.contains("lerpf(half_h, -half_h, v0)")).is_true()

	# Soft damped footsteps verify <= 0.45 peak
	var step: AudioStreamWAV = PlayerController.create_footstep_wav()
	assert_int(step.format).is_equal(AudioStreamWAV.FORMAT_16_BITS)
	var step_max: float = 0.0
	for i: int in range(step.data.size() / 2):
		step_max = maxf(step_max, absf(float(step.data.decode_s16(i * 2)) / 32767.0))
	assert_float(step_max).is_less_equal(0.45)

	# Night factor spawns pooled OmniLight3D nodes and shutdown() frees them with 0 orphans
	cs._last_lamp_xforms = [xf_a, xf_b]
	cs.set_omni_lights_enabled(true)
	cs.set_night_factor(1.0)
	assert_int(cs._omni_pool.size()).is_equal(2)
	cs.set_night_factor(0.0)
	for l: OmniLight3D in cs._omni_pool:
		assert_bool(l.visible).is_false()
	cs.shutdown()
	assert_int(cs._omni_pool.size()).is_equal(0)
	cs.free()


func test_traffic_touch_minimap_boost_and_zero_orphans() -> void:
	var sim: TrafficAndPedestrianSim = TrafficAndPedestrianSim.new()
	var road_segs: Array[Dictionary] = [
		{
			"p0": Vector3(0.0, 0.0, 10.0),
			"p1": Vector3(100.0, 0.0, 10.0),
			"half_w": 3.5,
		}
	]
	var flat_h: Callable = func(_x: float, _z: float, fallback: float) -> float:
		return fallback
	sim.rebuild_paths(road_segs, flat_h)
	sim.step(0.1, Vector3.ZERO)
	sim.shutdown()
	sim.free()

	var minimap: MinimapWidget = MinimapWidget.new()
	minimap.update_snapshot({
		"roads": [{"pts": PackedVector2Array([Vector2(-40.0, 0.0), Vector2(40.0, 0.0)]), "width": 10.0}],
		"buildings": [{"pts": PackedVector2Array([Vector2(10.0, 10.0), Vector2(25.0, 10.0), Vector2(25.0, 25.0), Vector2(10.0, 25.0)])}],
		"parks": [{"pts": PackedVector2Array([Vector2(-30.0, 10.0), Vector2(-10.0, 10.0), Vector2(-10.0, 30.0), Vector2(-30.0, 30.0)])}],
		"water": [],
		"pois": [{"pos": Vector2(12.0, -8.0), "is_open": true}],
	}, 0.25)
	var batch: Dictionary = minimap.build_batched_canvas_data()
	assert_int((batch["indices"] as PackedInt32Array).size()).is_greater(84)
	assert_int((batch["points"] as PackedVector2Array).size()).is_equal((batch["colors"] as PackedColorArray).size())
	minimap.free()

	var touch_hud: TouchControlsHud = TouchControlsHud.new()
	touch_hud._ready()
	touch_hud.set_interact_visible(true, "Sit")
	touch_hud.set_interact_visible(false)
	touch_hud.free()

	var player: PlayerController = PlayerController.new()
	player._ready()
	player.apply_speed_boost(1.25, 10.0)
	assert_float(player.speed_multiplier).is_greater(1.0)
	player.free()

	var chime: AudioStreamWAV = PlayerController.create_chime_wav()
	assert_int(chime.format).is_equal(AudioStreamWAV.FORMAT_16_BITS)
	assert_int(chime.data.size()).is_greater(0)
	var sum_c: float = 0.0
	var n_c: int = chime.data.size() / 2
	for i: int in range(n_c):
		sum_c += float(chime.data.decode_s16(i * 2)) / 32767.0
	assert_float(absf(sum_c / float(n_c))).is_less(0.02)


func test_vehicle_controller_headless_physics_and_shutdown() -> void:
	var vc: VehicleController = VehicleController.new()
	vc._ready()
	vc.step_physics(0.05, 1.0, 0.2, false)
	vc.shutdown_fx()
	vc.free()


func test_traffic_segment_chaining_and_hijack() -> void:
	var sim: TrafficAndPedestrianSim = TrafficAndPedestrianSim.new()
	var segs: Array[Dictionary] = [
		{"p0": Vector3(0.0, 0.0, 10.0), "p1": Vector3(50.0, 0.0, 10.0), "half_w": 3.5},
		{"p0": Vector3(50.0, 0.0, 10.0), "p1": Vector3(100.0, 0.0, 10.0), "half_w": 3.5},
	]
	var flat_h: Callable = func(_x: float, _z: float, fallback: float) -> float:
		return fallback
	sim.rebuild_paths(segs, flat_h)
	sim.step(0.1, Vector3.ZERO)
	var hijacked: Dictionary = sim.take_nearest_car_for_hijack(Vector3(25.0, 0.0, 10.0), 100.0)
	assert_bool(hijacked is Dictionary).is_true()
	sim.shutdown()
	sim.free()


func test_sandbox_systems_radio_and_no_police_orphans() -> void:
	var sb: SandboxSystems = SandboxSystems.new()
	sb._ready()
	assert_bool("wanted_stars" in sb).is_false()
	assert_bool("_police_units" in sb).is_false()
	assert_bool(sb.has_method(&"report_crime")).is_false()
	assert_bool(sb.has_method(&"clear_wanted")).is_false()

	var wav: AudioStreamWAV = SandboxSystems.create_station_wav(0)
	assert_int(wav.format).is_equal(AudioStreamWAV.FORMAT_16_BITS)
	var n: int = wav.data.size() / 2
	assert_int(n).is_greater(0)
	var sum_s: float = 0.0
	var max_abs: float = 0.0
	for i: int in range(n):
		var v: float = float(wav.data.decode_s16(i * 2)) / 32767.0
		sum_s += v
		max_abs = maxf(max_abs, absf(v))
	assert_float(max_abs).is_less_equal(0.45)
	assert_float(absf(sum_s / float(n))).is_less(0.02)

	sb.shutdown()
	assert_int(sb.get_child_count()).is_equal(0)
	sb.free()


func test_player_controller_weapons_armor_wasted_and_respawn() -> void:
	var player: PlayerController = PlayerController.new()
	player._ready()

	var w0: String = player.get_weapon_name()
	assert_bool(w0.is_empty()).is_false()
	player.cycle_weapon()
	var w1: String = player.get_weapon_name()
	assert_bool(w1 != w0).is_true()

	var atk: Dictionary = player.trigger_attack()
	assert_bool(atk.has("damage")).is_true()
	assert_bool(atk.has("range")).is_true()

	player.apply_damage(50.0)
	assert_bool(player.is_wasted()).is_false()
	player.apply_damage(200.0)
	assert_bool(player.is_wasted()).is_true()

	player.respawn_clean(Vector3(10.0, 0.0, 10.0))
	assert_bool(player.is_wasted()).is_false()
	assert_bool(player.position.is_equal_approx(Vector3(10.0, 0.0, 10.0))).is_true()

	player.free()


func test_sandbox_systems_kebap_tamirhane_and_wasted_signal() -> void:
	var sb: SandboxSystems = SandboxSystems.new()
	sb._ready()
	var player: PlayerController = PlayerController.new()
	player._ready()
	var veh: VehicleController = VehicleController.new()
	veh._ready()

	player.apply_damage(40.0)
	var hp_before: float = player.health
	var kebap: Dictionary = sb.get_nearest_service_prompt(Vector3(62.0, 0.0, -48.0), false, Vector2i.ZERO, null)
	assert_str(str(kebap.get("kind", ""))).is_equal("kebap")
	var kebap_msg: String = sb.activate_service(kebap, player, null)
	assert_bool(kebap_msg.is_empty()).is_false()
	assert_float(player.health).is_greater(hp_before)

	var tamir: Dictionary = sb.get_nearest_service_prompt(Vector3(-115.0, 0.0, -34.0), true, Vector2i.ZERO, null)
	assert_str(str(tamir.get("kind", ""))).is_equal("tamirhane")
	var tamir_msg: String = sb.activate_service(tamir, player, veh)
	assert_bool(tamir_msg.is_empty()).is_false()

	var counts: Dictionary = {"wasted": 0}
	sb.player_wasted.connect(func(_fine: int, _pos: Vector3) -> void:
		counts["wasted"] = int(counts["wasted"]) + 1
	)

	sb.trigger_wasted(player, null)
	assert_int(int(counts["wasted"])).is_equal(1)

	veh.shutdown_fx()
	veh.free()
	player.free()
	sb.shutdown()
	sb.free()


func test_traffic_step_and_interact_with_world_zero_orphans() -> void:
	var sim: TrafficAndPedestrianSim = TrafficAndPedestrianSim.new()
	var segs: Array[Dictionary] = [
		{"p0": Vector3(0.0, 0.0, 10.0), "p1": Vector3(60.0, 0.0, 10.0), "half_w": 3.5},
	]
	var flat_h: Callable = func(_x: float, _z: float, fallback: float) -> float:
		return fallback
	sim.rebuild_paths(segs, flat_h)
	sim.step(0.1, Vector3(10.0, 0.0, 10.0))
	var res: Dictionary = sim.interact_with_world(null, Vector3(10.0, 0.0, 10.0), Vector3(10.0, 0.0, 10.0), Vector3(1.0, 0.0, 0.0), 3.0, 25.0)
	assert_bool(res is Dictionary).is_true()
	sim.shutdown()
	sim.free()


func test_osm_world_map_widget_pick_zoom_and_zero_orphans() -> void:
	var w: OsmWorldMapWidget = OsmWorldMapWidget.new()
	w.size = Vector2(560.0, 200.0)
	w.tiles_enabled = false

	# Roundtrip accuracy at zoom = 2 (world) and zoom = 12 (Adana & Tokyo)
	var samples: Array[Dictionary] = [
		{"lat": 36.9914, "lon": 35.3308, "zoom": 2},
		{"lat": 35.6762, "lon": 139.6503, "zoom": 2},
		{"lat": 36.9914, "lon": 35.3308, "zoom": 12},
		{"lat": 35.6762, "lon": 139.6503, "zoom": 12},
	]
	for s in samples:
		var lat: float = float(s["lat"])
		var lon: float = float(s["lon"])
		var z: int = int(s["zoom"])
		var px: Vector2 = OsmWorldMapWidget.latlon_to_pixel_f64(lat, lon, z)
		var back: Vector2 = OsmWorldMapWidget.pixel_to_latlon(px.x, px.y, z)
		assert_float(back.x).is_equal_approx(lat, 0.01)
		assert_float(back.y).is_equal_approx(lon, 0.01)

	# center_on + zoom_by(-5) stays clamped [MIN_ZOOM, MAX_ZOOM]
	w.center_on(35.6762, 139.6503, 12)
	w.zoom_by(-5)
	assert_int(w.zoom).is_between(OsmWorldMapWidget.MIN_ZOOM, OsmWorldMapWidget.MAX_ZOOM)

	# screen_to_latlon at widget center matches (center_lat, center_lon)
	var center_ll: Vector2 = w.screen_to_latlon(Vector2(280.0, 100.0))
	assert_float(center_ll.x).is_equal_approx(w.center_lat, 0.01)
	assert_float(center_ll.y).is_equal_approx(w.center_lon, 0.01)

	# Clicking/picking updates pin + emits coordinate_picked
	var picked: Dictionary = {"count": 0, "lat": 0.0, "lon": 0.0}
	w.coordinate_picked.connect(func(lat: float, lon: float) -> void:
		picked["count"] = int(picked["count"]) + 1
		picked["lat"] = lat
		picked["lon"] = lon
	)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = Vector2(280.0, 100.0)
	w._gui_input(ev)
	var ev_rel := InputEventMouseButton.new()
	ev_rel.button_index = MOUSE_BUTTON_LEFT
	ev_rel.pressed = false
	ev_rel.position = Vector2(280.0, 100.0)
	w._gui_input(ev_rel)

	assert_int(int(picked["count"])).is_greater_equal(1)
	assert_float(float(picked["lat"])).is_equal_approx(w.pin_lat, 0.01)
	assert_float(float(picked["lon"])).is_equal_approx(w.pin_lon, 0.01)

	# Verify set_adana_vectors ingests RegionalPackReader's PackedVector2Array format cleanly
	w.set_adana_vectors({
		"roads": [{"pts": PackedVector2Array([Vector2(36.99, 35.33), Vector2(36.995, 35.335)]), "cls": "primary"}],
		"water": [PackedVector2Array([Vector2(36.98, 35.33), Vector2(36.985, 35.332), Vector2(36.982, 35.336)])],
		"parks": [PackedVector2Array([Vector2(36.99, 35.32), Vector2(36.992, 35.32), Vector2(36.992, 35.324)])],
	})
	assert_int(w._adana_roads.size()).is_equal(1)
	assert_int(w._adana_water.size()).is_equal(1)
	assert_int(w._adana_parks.size()).is_equal(1)

	w.free()


func test_player_controller_animation_states_and_triggers() -> void:
	var player: PlayerController = PlayerController.new()
	player._ready()

	# Jump triggers JUMP_AIR state cleanly
	player.set_scripted_input(Vector2.ZERO, false, true, false)
	player.step_movement(0.05, 0.0)
	assert_int(player.state).is_equal(PlayerController.MoveState.JUMP_AIR)

	# Touch down to floor and verify crouch + animation triggers
	player.position = Vector3.ZERO
	player.velocity = Vector3.ZERO
	player.trigger_hard_fall_landing(5.0)
	player.set_scripted_input(Vector2.ZERO, false, false, true)
	player.step_movement(0.05, 0.0)
	assert_bool(player.is_crouching()).is_true()

	var atk: Dictionary = player.trigger_attack()
	assert_bool(bool(atk.get("fired", false))).is_true()
	assert_float(player._attack_anim_timer).is_greater(0.0)

	player.trigger_interact_anim()
	assert_float(player._interact_anim_timer).is_greater(0.0)

	player.trigger_hit_anim()
	assert_float(player._hit_anim_timer).is_greater(0.0)

	player.free()


func test_osm_world_map_safe_polygons_and_zoom_bounds() -> void:
	var w: OsmWorldMapWidget = OsmWorldMapWidget.new()
	w.size = Vector2(440.0, 380.0)
	w.set_adana_vectors({
		"roads": [{"pts": PackedVector2Array([Vector2(36.99, 35.33), Vector2(36.995, 35.335)]), "cls": "primary"}],
		"water": [PackedVector2Array([Vector2(36.98, 35.33), Vector2(36.985, 35.332)])], # 2-pt degenerate check
		"parks": [PackedVector2Array([Vector2(36.99, 35.32), Vector2(36.992, 35.32), Vector2(36.991, 35.321), Vector2(36.993, 35.324), Vector2(36.989, 35.324)])],
	})
	for z: int in [4, 8, 13]:
		w.center_on(36.9914, 35.3308, z)
		assert_int(w.zoom).is_equal(z)
	# Empty/degenerate polygon checks via batched clipped polygon helpers
	var clip_rect: Rect2 = Rect2(Vector2.ZERO, w.size)
	var pts: PackedVector2Array = PackedVector2Array()
	var cols: PackedColorArray = PackedColorArray()
	var idxs: PackedInt32Array = PackedInt32Array()
	assert_bool(OsmWorldMapWidget._clip_poly_to_rect(PackedVector2Array(), clip_rect).is_empty()).is_true()
	assert_bool(OsmWorldMapWidget._clip_poly_to_rect(PackedVector2Array([Vector2.ZERO, Vector2(10.0, 10.0)]), clip_rect).is_empty()).is_true()
	OsmWorldMapWidget._append_poly_clipped(pts, cols, idxs, PackedVector2Array(), Color.GREEN, clip_rect)
	OsmWorldMapWidget._append_poly_clipped(pts, cols, idxs, PackedVector2Array([Vector2.ZERO, Vector2(10.0, 10.0)]), Color.GREEN, clip_rect)
	assert_bool(pts.is_empty()).is_true()
	assert_bool(idxs.is_empty()).is_true()
	# Non-degenerate triangle produces clipped vertices and triangle indices
	var tri_poly: PackedVector2Array = PackedVector2Array([Vector2(10.0, 10.0), Vector2(60.0, 10.0), Vector2(35.0, 50.0)])
	assert_int(OsmWorldMapWidget._clip_poly_to_rect(tri_poly, clip_rect).size()).is_equal(3)
	OsmWorldMapWidget._append_poly_clipped(pts, cols, idxs, tri_poly, Color.GREEN, clip_rect)
	assert_int(pts.size()).is_equal(3)
	assert_int(cols.size()).is_equal(3)
	assert_int(idxs.size()).is_equal(3)
	w.free()


func test_vehicle_idle_and_radio_offline_flag_zero_orphans() -> void:
	var veh: VehicleController = VehicleController.new()
	veh.configure_vehicle(VehicleMeshFactory.VehicleType.SEDAN, Color.WHITE)
	veh._ensure_children()
	veh.step_physics(0.016, 0.5, 0.1, false)
	assert_bool(veh.speed_kmh >= 0.0).is_true()
	veh._grounded_wheels = 2
	veh.linear_velocity = Vector3.ZERO
	veh._physics_process(0.016)
	assert_float(veh.speed_kmh).is_equal_approx(0.0, 0.001)
	veh.shutdown_fx()
	assert_int(veh._active_smoke_count).is_equal(0)
	veh.free()

	var sb: SandboxSystems = SandboxSystems.new()
	sb._ready()
	sb.set_radio_offline_mode(true)
	assert_bool(sb.offline_radio_mode).is_true()
	sb.set_radio_offline_mode(false)
	assert_bool(sb.offline_radio_mode).is_false()
	sb.shutdown()
	assert_int(sb.get_child_count()).is_equal(0)
	sb.free()

	var client: RadioStreamClient = RadioStreamClient.new()
	var fallback_wav: AudioStreamWAV = SandboxSystems.create_station_wav(1)
	client.play_station("Barış Radyo 104.8 (Adana)", "https://yayin2.canliyayin.org:9350/stream?/;stream.mp3", fallback_wav, false)
	assert_int(client.get_child_count()).is_equal(2)
	client.shutdown()
	assert_int(client.get_child_count()).is_equal(0)
	client.free()


func test_radio_stream_client_and_sandbox_radio_zero_orphans() -> void:
	# 1. RadioStreamClient offline fallback & clean shutdown/free (0 orphans)
	var client: RadioStreamClient = RadioStreamClient.new()
	var fallback_wav: AudioStreamWAV = SandboxSystems.create_station_wav(1)
	client.play_station("Barış Radyo 104.8 (Adana)", "https://yayin2.canliyayin.org:9350/stream?/;stream.mp3", fallback_wav, false)
	assert_int(client.get_child_count()).is_equal(2)
	client.shutdown()
	assert_int(client.get_child_count()).is_equal(0)
	client.free()

	# 2. SandboxSystems select_radio_station / cycle_radio / get_radio_display_text
	var sb: SandboxSystems = SandboxSystems.new()
	sb.set_radio_offline_mode(true)
	var st1: String = sb.select_radio_station(1)
	assert_str(st1).is_equal(SandboxSystems.RADIO_STATIONS[1])
	var disp1: String = sb.get_radio_display_text()
	assert_bool(disp1.contains("Barış Radyo")).is_true()

	var st2: String = sb.cycle_radio()
	assert_str(st2).is_equal(SandboxSystems.RADIO_STATIONS[2])
	assert_int(sb.current_station_idx).is_equal(2)

	# 3. create_station_wav(1..4) 16-bit PCM, zero DC (< 0.02), peak <= 0.45
	for idx: int in range(1, 5):
		var wav: AudioStreamWAV = SandboxSystems.create_station_wav(idx)
		assert_int(wav.format).is_equal(AudioStreamWAV.FORMAT_16_BITS)
		var bytes: PackedByteArray = wav.data
		var sample_count: int = bytes.size() / 2
		assert_int(sample_count).is_greater(0)
		var sum_s: float = 0.0
		var peak_s: float = 0.0
		for i: int in range(0, sample_count, 4):
			var s: float = float(bytes.decode_s16(i * 2)) / 32767.0
			sum_s += s
			peak_s = maxf(peak_s, absf(s))
		var mean_s: float = sum_s / float(maxi(1, sample_count / 4))
		assert_float(absf(mean_s)).is_less(0.02)
		assert_float(peak_s).is_less_equal(0.45)

	sb.shutdown()
	assert_int(sb.get_child_count()).is_equal(0)
	sb.free()


func test_chunk_streamer_hero_landmark_and_water_prop_exclusion() -> void:
	# 1. HeroLandmark_SabanciCamii positioned near wx ~ 386m, wz ~ 50..100m (+100m offset applied)
	var cs: ChunkStreamer = ChunkStreamer.new()
	cs.origin_chunk_offset = Vector2i.ZERO
	cs._ensure_hero_landmarks()
	var lm_chunk: Vector2i = GeoProjection.enu_to_chunk(Vector3(385.0, 0.0, 100.0), Vector2i.ZERO)
	cs._chunks[lm_chunk] = {"state": ChunkStreamer.ChunkState.ACTIVE, "heights": PackedFloat32Array()}
	cs._update_hero_landmarks()

	var found_camii: bool = false
	for mi: MeshInstance3D in cs._hero_landmarks:
		if is_instance_valid(mi) and mi.name == "HeroLandmark_SabanciCamii":
			found_camii = true
			assert_float(mi.position.x).is_between(370.0, 405.0)
			assert_float(mi.position.z).is_between(50.0, 105.0)
			break
	assert_bool(found_camii).is_true()

	cs.shutdown()
	cs.free()

	# 2. _sample_street_props skips water polygons
	var flat_heights: PackedFloat32Array = PackedFloat32Array()
	flat_heights.resize(33 * 33)
	flat_heights.fill(0.0)
	var roads: Array[Dictionary] = [
		{
			"points_enu": PackedVector2Array([Vector2(20.0, 100.0), Vector2(180.0, 100.0)]),
			"width_m": 6.4,
			"road_class": "residential",
		}
	]
	var full_water_poly: PackedVector2Array = PackedVector2Array([
		Vector2(0.0, 0.0), Vector2(200.0, 0.0), Vector2(200.0, 200.0), Vector2(0.0, 200.0)
	])
	var water_entries: Array[Dictionary] = [
		{"rect": Rect2(0.0, 0.0, 200.0, 200.0), "poly": full_water_poly}
	]
	var dry_props: Dictionary = ChunkStreamer._sample_street_props(roads, [], flat_heights, [])
	var wet_props: Dictionary = ChunkStreamer._sample_street_props(roads, [], flat_heights, water_entries)
	assert_int((dry_props["lamps"] as Array).size()).is_greater(0)
	assert_int((wet_props["lamps"] as Array).size()).is_equal(0)
	assert_int((wet_props["trees"] as Array).size()).is_equal(0)
	assert_int((wet_props["benches"] as Array).size()).is_equal(0)


func test_vehicle_nitro_drain_regen_and_shutdown_zero_orphans() -> void:
	var vc: VehicleController = VehicleController.new()
	vc.configure_vehicle(VehicleMeshFactory.VehicleType.SEDAN, Color.WHITE)
	vc.driver_active = true
	vc._grounded_wheels = 2

	vc.step_physics(0.15, 1.0, 0.0, false, true)
	assert_bool(vc.nitro_active).is_true()
	assert_float(vc.nitro_fuel).is_less(100.0)
	var after_drain: float = vc.nitro_fuel

	vc.step_physics(0.25, 1.0, 0.0, false, false)
	assert_bool(vc.nitro_active).is_false()
	assert_float(vc.nitro_fuel).is_greater(after_drain)

	vc.shutdown_fx()
	vc.free()
