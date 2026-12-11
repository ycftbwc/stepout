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
var touch_hud: TouchControlsHud
var _touch_layer: CanvasLayer
var traffic_sim: TrafficAndPedestrianSim
var _ambient_player: AudioStreamPlayer
var _chime_player: AudioStreamPlayer
var _sandbox_systems: SandboxSystems
var _active_vehicle: VehicleController = null
var _spawned_vehicles: Array[VehicleController] = []
var _starter_vehicle_spawned: bool = false
var _prev_landing_dip: float = 0.0

var _loc_hud_accum: float = 0.0
var _env_sync_accum: float = 0.0
var _interact_hud_accum: float = 0.0
var _hud_vitals_accum: float = 0.0
var _surf_accum: float = 0.0
var _was_raining: bool = false
var _map_vectors_loaded: bool = false
var _map_vectors_loading: bool = false
var _map_vector_delay_s: float = 2.0
var _traffic_dirty: bool = false
var _last_origin_offset: Vector2i = Vector2i.ZERO
var _discovered_places: Dictionary = {}
var _optional_weather_enabled: bool = false
var _last_district_name: String = ""
var _cached_minimap_base_snap: Dictionary = {}
var _cached_minimap_pos: Vector3 = Vector3.ZERO
var _cached_minimap_chunk: Vector2i = Vector2i.ZERO
var _navigator: RoadNavigator = RoadNavigator.new()
var _nav_active: bool = false
var _nav_dest_lat: float = 0.0
var _nav_dest_lon: float = 0.0
var _nav_dest_label: String = ""
var _nav_pack_pts: PackedVector2Array = PackedVector2Array()
var _nav_latlon_pts: PackedVector2Array = PackedVector2Array()
var _nav_beacon: MeshInstance3D = null
var _pending_nav_req: Dictionary = {}
var _last_stream_pos: Vector3 = Vector3(1e9, 0.0, 1e9)
var _ci_phase1: bool = false
var _ci_smoke: bool = false
var _ci_switch_test: bool = false
var _ci_out_dir: String = ""


func _ready() -> void:
	_setup_input_map()
	_parse_cmdline_args()
	_build_scene_tree()

	var is_ci: bool = _ci_phase1 or _ci_smoke or _ci_switch_test
	chunk_streamer.chunk_data_provider = Callable(go_outside, &"provide_chunk_data")
	if is_ci:
		go_outside.load_adana_offline(
			GoOutsideController.ADANA_LAT,
			GoOutsideController.ADANA_LON,
			GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
			false
		)
		chunk_streamer.use_threads = false
		chunk_streamer.commit_budget_usec = 1000000
	else:
		var now_unix: int = int(Time.get_unix_time_from_system())
		go_outside.load_adana_offline(
			GoOutsideController.ADANA_LAT,
			GoOutsideController.ADANA_LON,
			now_unix,
			_optional_weather_enabled
		)

	player.position = go_outside.doorstep_local_pos
	player.floor_safety_y = go_outside.doorstep_local_pos.y - 0.5
	chunk_streamer.update_player_position(player.position)
	chunk_streamer.flush_chunk_sync(Vector2i.ZERO)
	third_person_cam.snap_to_target()
	_sync_environment()
	_sync_hud_status()
	_sync_radio_context()
	_rebuild_traffic_from_active_chunks()

	if _ci_switch_test:
		_run_ci_switch_test.call_deferred()
	elif _ci_phase1 or _ci_smoke:
		if _ci_phase1:
			_spawn_starter_vehicle_if_needed()
		_run_ci_capture.call_deferred()
	else:
		_spawn_starter_vehicle_if_needed()
		_start_ambient_audio()
		_set_mouse_capture(true)
		if hud_node != null:
			hud_node.set_offline_default(false)
			if go_outside != null and hud_node.has_method(&"set_current_coordinates"):
				hud_node.set_current_coordinates(go_outside.current_lat_deg, go_outside.current_lon_deg)
			if go_outside != null and hud_node.has_method(&"set_weather_mode_ui"):
				hud_node.set_weather_mode_ui(go_outside.weather_mode)
			hud_node.play_reveal_fade()
			hud_node.show_location_toast("Adana · Offline Sandbox")


func _process(delta: float) -> void:
	if _ci_phase1 or _ci_smoke or _ci_switch_test:
		return
	if not _map_vectors_loaded and not _map_vectors_loading:
		_map_vector_delay_s -= maxf(0.0, delta)
		if _map_vector_delay_s <= 0.0:
			_ensure_adana_map_vectors_async()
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
		if _active_vehicle != null and is_instance_valid(_active_vehicle):
			player.global_position = _active_vehicle.global_position
			_active_vehicle.trigger_horn(Input.is_action_pressed(&"horn"))
		else:
			_surf_accum += maxf(0.0, delta)
			if _surf_accum >= 0.08:
				_surf_accum = 0.0
				player.surface_type = chunk_streamer.get_surface_type_at(player.position)
				player.floor_safety_y = chunk_streamer.get_chunk_height_at(player.position)
			if player.landing_dip > 0.15 and _prev_landing_dip <= 0.15 and third_person_cam != null:
				third_person_cam.add_trauma(0.28)
			_prev_landing_dip = player.landing_dip
		if player.position.distance_squared_to(_last_stream_pos) >= 1.5:
			_last_stream_pos = player.position
			chunk_streamer.update_player_position(player.position)
	if _sandbox_systems != null and player != null:
		_sandbox_systems.update_sandbox(delta, player.position, chunk_streamer, player, _active_vehicle)
		_hud_vitals_accum += maxf(0.0, delta)
		if _hud_vitals_accum >= 0.08:
			_hud_vitals_accum = 0.0
			if hud_node != null:
				var gig_text: String = ""
				if not _sandbox_systems.active_gig.is_empty():
					var dest_p: Vector3 = _sandbox_systems.active_gig.get("dest_pos", player.position) as Vector3
					var d_m: int = int(roundf(player.position.distance_to(dest_p)))
					gig_text = "%s (%dm)" % [str(_sandbox_systems.active_gig.get("title", "Gig")), d_m]
				hud_node.set_player_sandbox_stats(player.health, player.cash, gig_text)
				if hud_node.has_method(&"set_player_gta_vitals"):
					hud_node.set_player_gta_vitals(player.health, player.armor, player.cash, player.get_weapon_name(), gig_text)
				if _active_vehicle != null and is_instance_valid(_active_vehicle):
					hud_node.set_vehicle_hud(
						true,
						VehicleMeshFactory.type_name(_active_vehicle.vehicle_type),
						_active_vehicle.speed_kmh,
						_sandbox_systems.get_radio_display_text(),
						_active_vehicle.nitro_fuel,
						_active_vehicle.nitro_active
					)
					if third_person_cam != null and third_person_cam.has_method(&"set_nitro_boost"):
						third_person_cam.set_nitro_boost(_active_vehicle.nitro_active)
				else:
					hud_node.set_vehicle_hud(false, "", 0.0, _sandbox_systems.get_radio_display_text(), 100.0, false)
					if third_person_cam != null and third_person_cam.has_method(&"set_nitro_boost"):
						third_person_cam.set_nitro_boost(false)
			if touch_hud != null and touch_hud.visible:
				touch_hud.set_vehicle_button(_active_vehicle != null or _has_nearby_vehicle(), _active_vehicle != null)
	if traffic_sim != null and player != null:
		if _traffic_dirty:
			_traffic_dirty = false
			_rebuild_traffic_from_active_chunks()
		var driver_pos: Vector3 = _active_vehicle.global_position if (_active_vehicle != null and is_instance_valid(_active_vehicle)) else Vector3(1e9, 0.0, 1e9)
		var driver_fwd: Vector3 = -_active_vehicle.global_transform.basis.z if (_active_vehicle != null and is_instance_valid(_active_vehicle)) else Vector3.ZERO
		var driver_spd_mps: float = _active_vehicle.speed_kmh / 3.6 if (_active_vehicle != null and is_instance_valid(_active_vehicle)) else 0.0
		var parked_car_positions: Array[Vector3] = chunk_streamer.get_parked_car_positions() if chunk_streamer != null else ([] as Array[Vector3])
		traffic_sim.step(delta, player.position, parked_car_positions, driver_pos, driver_fwd, driver_spd_mps)
		if _active_vehicle != null and is_instance_valid(_active_vehicle) and driver_spd_mps >= 0.8:
			var veh_hit: Dictionary = traffic_sim.interact_with_world(_active_vehicle, player.position, Vector3.ZERO, Vector3.FORWARD, 0.0, 0.0)
			var veh_cash: int = int(veh_hit.get("cash_drop", 0))
			if veh_cash > 0:
				player.cash += veh_cash
			var bump: float = float(veh_hit.get("car_bump", 0.0))
			if bump > 0.0 and third_person_cam != null:
				third_person_cam.add_trauma(clampf(bump * 0.35, 0.12, 0.55))
	_interact_hud_accum += maxf(0.0, delta)
	if _interact_hud_accum >= 0.18:
		_interact_hud_accum = 0.0
		_sync_interactive_hud()
	_env_sync_accum += maxf(0.0, delta)
	if _env_sync_accum >= 0.25:
		_env_sync_accum = 0.0
		_sync_environment()
	if render_env_ctrl != null and third_person_cam != null and go_outside != null:
		var rain_val: float = float(go_outside.current_weather.get("rain_intensity", 0.0))
		var is_raining: bool = rain_val > 0.05
		if is_raining or _was_raining:
			_was_raining = is_raining
			render_env_ctrl.update_rain_camera(third_person_cam.get_camera(), rain_val)
			_update_ambient_audio(rain_val)
	if perf_overlay != null and perf_overlay.visible and chunk_streamer != null:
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
	_sync_interactive_hud()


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
	_cached_minimap_base_snap.clear()
	_clear_navigation_target()
	if player != null and go_outside != null:
		player.position = go_outside.doorstep_local_pos
		player.floor_safety_y = go_outside.doorstep_local_pos.y - 0.5
		if chunk_streamer != null:
			chunk_streamer.reset_for_new_location(player.position)
			_last_stream_pos = player.position
			_last_origin_offset = Vector2i.ZERO
		player.physics_frozen = false
	if third_person_cam != null:
		third_person_cam.snap_to_target()
	_traffic_dirty = true
	_sync_environment()
	_sync_hud_status()
	_sync_radio_context()
	if hud_node != null and go_outside != null and hud_node.has_method(&"set_current_coordinates"):
		hud_node.set_current_coordinates(go_outside.current_lat_deg, go_outside.current_lon_deg)
	if hud_node != null and go_outside != null and hud_node.has_method(&"set_weather_mode_ui"):
		hud_node.set_weather_mode_ui(go_outside.weather_mode)
	if not (_ci_phase1 or _ci_smoke or _ci_switch_test) and hud_node != null:
		if go_outside.last_error_message.is_empty():
			hud_node.hide_osm_error()
			hud_node.show_location_toast(status_text)
		hud_node.play_reveal_fade()


func _on_location_failed(err_title: String, detail: String) -> void:
	if hud_node != null:
		hud_node.show_osm_error(err_title, detail)


func _on_time_changed_requested(unix_utc: int) -> void:
	if go_outside == null:
		return
	go_outside.set_time_utc(unix_utc)
	_sync_environment()
	_sync_hud_status()


func _on_retry_live_osm_requested() -> void:
	if go_outside == null:
		return
	if hud_node != null:
		hud_node.hide_osm_error()
	go_outside.load_location_async(go_outside.current_lat_deg, go_outside.current_lon_deg, go_outside.target_unix_utc, false)


func _on_fallback_offline_requested() -> void:
	if go_outside == null:
		return
	if hud_node != null:
		hud_node.hide_osm_error()
	go_outside.load_location_async(go_outside.current_lat_deg, go_outside.current_lon_deg, go_outside.target_unix_utc, true)


func _on_chunks_streamed(chunks: Array) -> void:
	if chunk_streamer != null:
		chunk_streamer.invalidate_chunks(chunks)
		_traffic_dirty = true


func _on_origin_rebased(new_offset: Vector2i) -> void:
	var delta: Vector2i = new_offset - _last_origin_offset
	_last_origin_offset = new_offset
	if delta == Vector2i.ZERO:
		return
	var shift: Vector3 = Vector3(
		-float(delta.x) * GeoProjection.CHUNK_SIZE_M,
		0.0,
		-float(delta.y) * GeoProjection.CHUNK_SIZE_M
	)
	if player != null:
		player.position += shift
	if third_person_cam != null:
		third_person_cam.global_position += shift
	if traffic_sim != null:
		traffic_sim.rebase_by(shift)
	for v: VehicleController in _spawned_vehicles:
		if is_instance_valid(v):
			v.global_position += shift
			v.rebase_fx(shift)
	_last_stream_pos += shift
	if _nav_beacon != null and is_instance_valid(_nav_beacon) and _nav_beacon.visible:
		_nav_beacon.position += shift
	if _sandbox_systems != null:
		_sandbox_systems.rebase_origin(shift)


func _on_hud_modal_toggled(is_open: bool) -> void:
	if is_open:
		_ensure_adana_map_vectors_async()
	if third_person_cam != null:
		third_person_cam.orbit_enabled = not is_open
	if _touch_layer != null:
		_touch_layer.visible = not is_open
	_set_mouse_capture(not is_open)


func _ensure_adana_map_vectors_async() -> void:
	if _map_vectors_loaded or _map_vectors_loading or go_outside == null or hud_node == null:
		return
	_map_vectors_loading = true
	var go_ref: GoOutsideController = go_outside
	var nav_ref: RoadNavigator = _navigator
	var reader: RegionalPackReader = go_outside.get_regional_pack_reader()
	WorkerThreadPool.add_task(func() -> void:
		if reader != null and nav_ref != null:
			nav_ref.build_from_pack_reader(reader)
		var vec_data: Dictionary = go_ref.get_offline_adana_map_vectors()
		call_deferred(&"_on_map_vectors_ready", vec_data)
	)


func _on_map_vectors_ready(vec_data: Dictionary) -> void:
	_map_vectors_loading = false
	_map_vectors_loaded = true
	if hud_node != null and is_instance_valid(hud_node):
		hud_node.set_offline_adana_vectors(vec_data)
		if go_outside != null and hud_node.has_method(&"set_map_pack_reader"):
			hud_node.set_map_pack_reader(go_outside.get_regional_pack_reader())
		if hud_node.is_modal_open():
			hud_node.queue_redraw()
	if not _pending_nav_req.is_empty():
		var req: Dictionary = _pending_nav_req.duplicate()
		_pending_nav_req.clear()
		_on_navigate_to_pin_requested(
			float(req.get("lat", 0.0)),
			float(req.get("lon", 0.0)),
			str(req.get("label", "Map Pin"))
		)


func _ensure_nav_beacon() -> void:
	if _nav_beacon != null and is_instance_valid(_nav_beacon):
		return
	_nav_beacon = MeshInstance3D.new()
	_nav_beacon.name = "NavBeacon"
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.65
	cyl.bottom_radius = 1.1
	cyl.height = 42.0
	cyl.radial_segments = 12
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(0.65, 0.35, 1.0, 0.42)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_nav_beacon.mesh = cyl
	_nav_beacon.material_override = mat
	_nav_beacon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nav_beacon.visible = false
	add_child(_nav_beacon)


func _on_navigate_to_pin_requested(dest_lat: float, dest_lon: float, label: String) -> void:
	if go_outside == null or player == null or chunk_streamer == null:
		return
	var ctx: Dictionary = go_outside.get_live_location_context(player.position, chunk_streamer.origin_chunk_offset)
	var start_lat: float = float(ctx.get("lat", go_outside.current_lat_deg))
	var start_lon: float = float(ctx.get("lon", go_outside.current_lon_deg))
	var reader: RegionalPackReader = go_outside.get_regional_pack_reader()
	var route_res: Dictionary = {}
	if _navigator != null and _navigator.is_ready():
		route_res = _navigator.find_route_latlon(start_lat, start_lon, dest_lat, dest_lon, reader)
	else:
		_pending_nav_req = {"lat": dest_lat, "lon": dest_lon, "label": label}
		_ensure_adana_map_vectors_async()
		var p_pts: PackedVector2Array = PackedVector2Array()
		var ll_pts: PackedVector2Array = PackedVector2Array()
		if reader != null and reader.is_loaded():
			p_pts.append(reader.wgs84_to_adana_world(start_lat, start_lon))
			p_pts.append(reader.wgs84_to_adana_world(dest_lat, dest_lon))
		ll_pts.append(Vector2(start_lat, start_lon))
		ll_pts.append(Vector2(dest_lat, dest_lon))
		route_res = {
			"pack_world_pts": p_pts,
			"latlon_pts": ll_pts,
			"distance_m": _approx_geo_dist_m(start_lat, start_lon, dest_lat, dest_lon),
		}
	_nav_active = true
	_nav_dest_lat = dest_lat
	_nav_dest_lon = dest_lon
	_nav_dest_label = label if not label.is_empty() else "Map Pin"
	_nav_pack_pts = route_res.get("pack_world_pts", PackedVector2Array()) as PackedVector2Array
	_nav_latlon_pts = route_res.get("latlon_pts", PackedVector2Array()) as PackedVector2Array
	var dist_m: float = float(route_res.get("distance_m", 0.0))
	if hud_node != null and is_instance_valid(hud_node):
		hud_node.set_navigation_route(_nav_latlon_pts, _nav_dest_lat, _nav_dest_lon, _nav_dest_label, dist_m)
		hud_node.show_location_toast("GPS Route: %s (%.0fm)" % [_nav_dest_label, dist_m])
	_ensure_nav_beacon()
	if _nav_beacon != null:
		var dest_xz: Vector2 = go_outside.latlon_to_local_xz(_nav_dest_lat, _nav_dest_lon, chunk_streamer.origin_chunk_offset)
		var hy: float = chunk_streamer.get_chunk_height_at(Vector3(dest_xz.x, 0.0, dest_xz.y))
		_nav_beacon.position = Vector3(dest_xz.x, hy + 21.0, dest_xz.y)
		_nav_beacon.visible = true


func _clear_navigation_target() -> void:
	_nav_active = false
	_nav_dest_lat = 0.0
	_nav_dest_lon = 0.0
	_nav_dest_label = ""
	_nav_pack_pts = PackedVector2Array()
	_nav_latlon_pts = PackedVector2Array()
	_pending_nav_req.clear()
	if _nav_beacon != null and is_instance_valid(_nav_beacon):
		_nav_beacon.visible = false
	if hud_node != null and is_instance_valid(hud_node):
		hud_node.clear_navigation_route()
		hud_node.set_navigation_status(false, "")


static func _approx_geo_dist_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
	var dlat: float = deg_to_rad(lat2 - lat1)
	var dlon: float = deg_to_rad(lon2 - lon1)
	var a: float = sin(dlat * 0.5) * sin(dlat * 0.5) + cos(deg_to_rad(lat1)) * cos(deg_to_rad(lat2)) * sin(dlon * 0.5) * sin(dlon * 0.5)
	return 6371000.0 * 2.0 * atan2(sqrt(a), sqrt(maxf(0.0, 1.0 - a)))


static func _cardinal_dir(dx: float, dz: float) -> String:
	var ang: float = rad_to_deg(atan2(dx, -dz))
	if ang < 0.0:
		ang += 360.0
	var dirs: Array[String] = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var idx: int = int(roundf(ang / 45.0)) % 8
	return dirs[idx]


func _unhandled_input(event: InputEvent) -> void:
	if _ci_phase1 or _ci_smoke or _ci_switch_test:
		return
	if event.is_action_pressed(&"enter_vehicle"):
		if hud_node == null or not hud_node.is_modal_open():
			_toggle_vehicle()
			return
	if event.is_action_pressed(&"radio_next"):
		if _sandbox_systems != null and (hud_node == null or not hud_node.is_modal_open()):
			_sandbox_systems.cycle_radio()
			return
	if event.is_action_pressed(&"interact"):
		if hud_node == null or not hud_node.is_modal_open():
			_handle_interact()
			return
	if event.is_action_pressed(&"flashlight"):
		if hud_node == null or not hud_node.is_modal_open():
			if player != null:
				player.toggle_flashlight()
			return
	if event.is_action_pressed(&"cycle_weapon"):
		if hud_node == null or not hud_node.is_modal_open():
			if player != null and _active_vehicle == null:
				player.cycle_weapon()
			return
	if event.is_action_pressed(&"attack"):
		if hud_node == null or not hud_node.is_modal_open():
			_handle_attack()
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


func _rebuild_traffic_from_active_chunks() -> void:
	if traffic_sim == null or chunk_streamer == null or player == null:
		return
	var car_data: Dictionary = chunk_streamer.get_car_mesh_and_mat()
	var eff_preset: int = adaptive_quality.effective_preset if adaptive_quality != null else AdaptiveQuality.Preset.LOW
	var use_mesh: ArrayMesh = null if eff_preset == AdaptiveQuality.Preset.LOW else car_data.get("mesh", null)
	traffic_sim.configure_meshes(use_mesh, car_data.get("mat", null))
	var segs: Array[Dictionary] = chunk_streamer.get_active_road_segments_near(player.position, 240.0)
	traffic_sim.rebuild_paths(segs, func(x: float, z: float, _fb: float) -> float:
		return chunk_streamer.get_chunk_height_at(Vector3(x, 0.0, z))
	)


func _sync_interactive_hud() -> void:
	if hud_node == null or go_outside == null or player == null or chunk_streamer == null:
		return
	var yaw: float = third_person_cam.yaw_rad if third_person_cam != null else 0.0
	if _cached_minimap_base_snap.is_empty() or _cached_minimap_chunk != chunk_streamer.origin_chunk_offset or player.position.distance_squared_to(_cached_minimap_pos) >= 6.25:
		_cached_minimap_base_snap = go_outside.get_minimap_snapshot(player.position, chunk_streamer.origin_chunk_offset)
		_cached_minimap_pos = player.position
		_cached_minimap_chunk = chunk_streamer.origin_chunk_offset
	var snap: Dictionary = _cached_minimap_base_snap.duplicate(false)
	snap["player_xz"] = Vector2(player.position.x, player.position.z)
	if traffic_sim != null:
		snap["cars"] = traffic_sim.get_car_blips_relative(player.position)
	if _sandbox_systems != null:
		if _sandbox_systems.has_method(&"get_service_blips"):
			snap["services"] = _sandbox_systems.get_service_blips(player.position, chunk_streamer.origin_chunk_offset, go_outside.geo_proj)
		var obj: Variant = _sandbox_systems.get_objective_blip_relative(player.position)
		if obj != null:
			snap["objective"] = obj
	if _nav_active:
		var rel_nav: Dictionary = go_outside.get_navigation_rel_data(
			_nav_pack_pts,
			_nav_dest_lat,
			_nav_dest_lon,
			player.position,
			chunk_streamer.origin_chunk_offset
		)
		snap["route"] = rel_nav["route"]
		var nav_target: Vector2 = rel_nav["nav_target"] as Vector2
		snap["nav_target"] = nav_target
		var dest_local_xz: Vector2 = rel_nav["dest_local_xz"] as Vector2
		if _nav_beacon != null and is_instance_valid(_nav_beacon) and _nav_beacon.visible:
			var hy: float = chunk_streamer.get_chunk_height_at(Vector3(dest_local_xz.x, 0.0, dest_local_xz.y))
			_nav_beacon.position = Vector3(dest_local_xz.x, hy + 21.0, dest_local_xz.y)
		var dist_m: float = nav_target.length()
		if dist_m <= 20.0:
			var arrived_lbl: String = _nav_dest_label
			_play_discovery_chime()
			hud_node.show_location_toast("Arrived: %s" % arrived_lbl)
			_clear_navigation_target()
		else:
			var dist_str: String = "%dm" % int(roundf(dist_m)) if dist_m < 1000.0 else "%.1fkm" % (dist_m / 1000.0)
			var card: String = _cardinal_dir(nav_target.x, nav_target.y)
			hud_node.set_navigation_status(true, "GPS · %s · %s %s" % [_nav_dest_label, dist_str, card])
	hud_node.update_minimap(snap, yaw)
	_update_interact_prompt()

	if not (_ci_phase1 or _ci_smoke or _ci_switch_test):
		var ctx: Dictionary = go_outside.get_live_location_context(player.position, chunk_streamer.origin_chunk_offset)
		if hud_node.has_method(&"set_current_coordinates"):
			hud_node.set_current_coordinates(float(ctx.get("lat", go_outside.current_lat_deg)), float(ctx.get("lon", go_outside.current_lon_deg)), yaw)
		var district_name: String = str(ctx.get("district", "")).strip_edges()
		if not district_name.is_empty() and district_name != _last_district_name:
			_last_district_name = district_name
			if hud_node.has_method(&"show_district_banner"):
				hud_node.show_district_banner(district_name)
		var street_name: String = str(ctx.get("street", "")).strip_edges()
		if not street_name.is_empty() and street_name != "Unnamed Street" and not _discovered_places.has(street_name):
			_discovered_places[street_name] = true
			_play_discovery_chime()
			hud_node.show_location_toast("Discovered: " + street_name)
	hud_node.set_explorer_stats(_discovered_places.size(), player.total_distance_m)


func _update_interact_prompt() -> void:
	if hud_node == null or player == null or go_outside == null or chunk_streamer == null:
		return
	if player.is_sitting:
		hud_node.set_interact_prompt("Stand Up")
		if touch_hud != null:
			touch_hud.set_interact_visible(true, "Stand")
		return
	if _sandbox_systems != null and _sandbox_systems.has_method(&"get_nearest_service_prompt"):
		var svc: Dictionary = _sandbox_systems.get_nearest_service_prompt(player.position, _active_vehicle != null, chunk_streamer.origin_chunk_offset, go_outside.geo_proj)
		if not svc.is_empty():
			var svc_name: String = str(svc.get("name", "Service"))
			var svc_cost: int = int(svc.get("cost", 0))
			var svc_prompt: String = "%s (-₺%d)" % [svc_name, svc_cost]
			hud_node.set_interact_prompt(svc_prompt)
			if touch_hud != null:
				touch_hud.set_interact_visible(true, "Service")
			return
	var nearby: Array[Dictionary] = go_outside.get_nearby_interactables(player.position, chunk_streamer.origin_chunk_offset, 8.0)
	if not nearby.is_empty():
		var poi: Dictionary = nearby[0]
		var poi_name: String = str(poi.get("name", "Place"))
		hud_node.set_interact_prompt("Visit " + poi_name)
		if touch_hud != null:
			touch_hud.set_interact_visible(true, "Visit")
		return
	var bench: Dictionary = chunk_streamer.get_nearest_bench_transform(player.position, 3.0)
	if bool(bench.get("found", false)):
		hud_node.set_interact_prompt("Sit on Bench")
		if touch_hud != null:
			touch_hud.set_interact_visible(true, "Sit")
		return
	hud_node.set_interact_prompt("")
	if touch_hud != null:
		touch_hud.set_interact_visible(false)


func _handle_interact() -> void:
	if player == null or go_outside == null or chunk_streamer == null:
		return
	if player.is_sitting:
		player.toggle_sit(Vector3.ZERO, 0.0)
		return
	if _sandbox_systems != null and _sandbox_systems.has_method(&"activate_service"):
		var svc: Dictionary = _sandbox_systems.get_nearest_service_prompt(player.position, _active_vehicle != null, chunk_streamer.origin_chunk_offset, go_outside.geo_proj)
		if not svc.is_empty():
			var svc_msg: String = _sandbox_systems.activate_service(svc, player, _active_vehicle)
			if not svc_msg.is_empty():
				player.trigger_interact_anim()
				_play_discovery_chime()
				if hud_node != null:
					hud_node.show_location_toast(svc_msg)
				return
	var nearby: Array[Dictionary] = go_outside.get_nearby_interactables(player.position, chunk_streamer.origin_chunk_offset, 8.0)
	if not nearby.is_empty():
		var poi: Dictionary = nearby[0]
		var poi_name: String = str(poi.get("name", "Place"))
		var open_state: String = str(poi.get("open_state", "unknown")).to_lower()
		var is_open: bool = bool(poi.get("is_open", true))
		if not is_open or open_state == "closed":
			if hud_node != null:
				hud_node.show_location_toast(poi_name + " is currently closed")
			return
		player.trigger_interact_anim()
		player.stamina = 100.0
		player.apply_speed_boost(1.22, 30.0)
		if not _discovered_places.has(poi_name):
			_discovered_places[poi_name] = true
		_play_discovery_chime()
		if hud_node != null:
			hud_node.show_location_toast("Visited " + poi_name + " · Stamina Refilled + Speed Boost!")
			hud_node.set_explorer_stats(_discovered_places.size(), player.total_distance_m)
		return
	var bench: Dictionary = chunk_streamer.get_nearest_bench_transform(player.position, 3.0)
	if bool(bench.get("found", false)):
		var xf: Transform3D = bench.get("xform", Transform3D.IDENTITY) as Transform3D
		var seat_pos: Vector3 = xf.origin + Vector3(0.0, 0.22, 0.0)
		var seat_yaw: float = xf.basis.get_euler().y
		player.toggle_sit(seat_pos, seat_yaw)
		if hud_node != null:
			hud_node.show_location_toast("Resting on bench · Recovering stamina")


func _play_discovery_chime() -> void:
	if _chime_player == null:
		return
	_chime_player.stream = PlayerController.create_chime_wav(660.0)
	_chime_player.play()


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
	go_outside.location_failed.connect(_on_location_failed)
	go_outside.chunks_streamed.connect(_on_chunks_streamed)

	render_env_ctrl = RenderEnvironmentController.new()
	render_env_ctrl.name = "RenderEnvironmentController"
	render_env_ctrl.world_environment = world_env
	render_env_ctrl.sun_light = sun_light
	add_child(render_env_ctrl)

	chunk_streamer = ChunkStreamer.new()
	chunk_streamer.name = "ChunkStreamer"
	chunk_streamer.material_library = render_env_ctrl.material_library
	add_child(chunk_streamer)
	chunk_streamer.origin_rebased.connect(_on_origin_rebased)

	traffic_sim = TrafficAndPedestrianSim.new()
	traffic_sim.name = "TrafficAndPedestrianSim"
	add_child(traffic_sim)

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
	hud_node.populate_adana_districts(go_outside.get_adana_districts())
	hud_node.adana_district_selected.connect(_on_adana_district_selected)
	hud_node.start_gig_pressed.connect(_on_start_gig_pressed)
	hud_node.step_out_requested.connect(_on_step_out_requested)
	hud_node.modal_toggled.connect(_on_hud_modal_toggled)
	hud_node.retry_live_osm_requested.connect(_on_retry_live_osm_requested)
	hud_node.fallback_offline_requested.connect(_on_fallback_offline_requested)
	hud_node.interact_pressed.connect(_handle_interact)
	if hud_node.has_signal(&"optional_weather_toggled"):
		hud_node.optional_weather_toggled.connect(_on_optional_weather_toggled)
	if hud_node.has_signal(&"weather_preset_requested"):
		hud_node.weather_preset_requested.connect(_on_weather_preset_requested)
	if hud_node.has_signal(&"time_changed_requested"):
		hud_node.time_changed_requested.connect(_on_time_changed_requested)
	if hud_node.has_signal(&"radio_station_selected"):
		hud_node.radio_station_selected.connect(_on_radio_station_selected)
	if _sandbox_systems != null and _sandbox_systems.has_signal(&"radio_metadata_changed"):
		_sandbox_systems.radio_metadata_changed.connect(_on_radio_metadata_changed)
	hud_node.touch_mode_toggled.connect(func(enabled: bool) -> void:
		if touch_hud != null:
			touch_hud.force_visible = enabled
	)

	_touch_layer = CanvasLayer.new()
	_touch_layer.name = "TouchControlsLayer"
	_touch_layer.layer = 40
	add_child(_touch_layer)
	touch_hud = TouchControlsHud.new()
	touch_hud.name = "TouchControlsHud"
	_touch_layer.add_child(touch_hud)
	touch_hud.move_changed.connect(player.set_touch_move)
	touch_hud.look_dragged.connect(func(d: Vector2) -> void:
		if third_person_cam != null:
			third_person_cam.add_look_delta(d.x, d.y)
	)
	touch_hud.sprint_toggled.connect(func(active: bool) -> void:
		player.set_touch_sprint(active)
		if _active_vehicle != null and is_instance_valid(_active_vehicle):
			_active_vehicle.set_touch_nitro(active)
	)
	touch_hud.crouch_toggled.connect(player.set_touch_crouch)
	touch_hud.jump_pressed.connect(player.trigger_touch_jump)
	touch_hud.interact_pressed.connect(_handle_interact)
	touch_hud.vehicle_pressed.connect(_toggle_vehicle)
	touch_hud.flashlight_pressed.connect(player.toggle_flashlight)
	if touch_hud.has_signal(&"attack_pressed"):
		touch_hud.attack_pressed.connect(_handle_attack)

	_sandbox_systems = SandboxSystems.new()
	_sandbox_systems.name = "SandboxSystems"
	add_child(_sandbox_systems)
	_sandbox_systems.gig_completed.connect(_on_gig_completed)
	_sandbox_systems.radio_changed.connect(_on_radio_changed)
	if hud_node != null:
		if hud_node.has_signal(&"navigate_to_pin_requested"):
			hud_node.navigate_to_pin_requested.connect(_on_navigate_to_pin_requested)
		if hud_node.has_signal(&"clear_navigation_requested"):
			hud_node.clear_navigation_requested.connect(_clear_navigation_target)
	if _sandbox_systems.has_signal(&"player_wasted"):
		_sandbox_systems.player_wasted.connect(_on_player_wasted)

	_chime_player = AudioStreamPlayer.new()
	_chime_player.name = "DiscoveryChimePlayer"
	_chime_player.volume_db = -12.0
	add_child(_chime_player)


func _on_preset_applied(effective_preset: int, _render_scale: float) -> void:
	if render_env_ctrl != null:
		render_env_ctrl.apply_preset(effective_preset)
	if chunk_streamer != null and chunk_streamer.has_method(&"set_prop_shadows_enabled"):
		chunk_streamer.set_prop_shadows_enabled(effective_preset >= AdaptiveQuality.Preset.HIGH)
	if chunk_streamer != null and chunk_streamer.has_method(&"set_omni_lights_enabled"):
		chunk_streamer.set_omni_lights_enabled(effective_preset >= AdaptiveQuality.Preset.MEDIUM)
	if traffic_sim != null and chunk_streamer != null:
		var car_data: Dictionary = chunk_streamer.get_car_mesh_and_mat()
		var use_mesh: ArrayMesh = null if effective_preset == AdaptiveQuality.Preset.LOW else car_data.get("mesh", null)
		traffic_sim.configure_meshes(use_mesh, car_data.get("mat", null))


func _on_shed_changed(_shed_level: int) -> void:
	if chunk_streamer != null and adaptive_quality != null:
		chunk_streamer.set_ring1_enabled(adaptive_quality.ring1_enabled)
	if render_env_ctrl != null and adaptive_quality != null:
		var shadows_ok: bool = adaptive_quality.shed_level < 2
		if adaptive_quality.effective_preset == AdaptiveQuality.Preset.LOW and adaptive_quality.shed_level >= 1:
			shadows_ok = false
		render_env_ctrl.set_shadows_allowed(shadows_ok)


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
	_ensure_key_action(&"nitro", KEY_SHIFT)
	_ensure_key_action(&"jump", KEY_SPACE)
	_ensure_key_action(&"crouch", KEY_C)
	_ensure_key_action(&"crouch", KEY_CTRL)
	_ensure_key_action(&"toggle_hud", KEY_TAB)
	_ensure_key_action(&"interact", KEY_E)
	_ensure_key_action(&"enter_vehicle", KEY_F)
	_ensure_key_action(&"flashlight", KEY_L)
	_ensure_key_action(&"horn", KEY_G)
	_ensure_key_action(&"radio_next", KEY_R)
	_ensure_key_action(&"look_back", KEY_B)
	_ensure_key_action(&"cycle_weapon", KEY_Q)
	_ensure_mouse_action(&"attack", MOUSE_BUTTON_LEFT)


static func _ensure_key_action(action_name: StringName, keycode: Key) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	for ev: InputEvent in InputMap.action_get_events(action_name):
		if ev is InputEventKey and (ev as InputEventKey).keycode == keycode:
			return
	var key_ev: InputEventKey = InputEventKey.new()
	key_ev.keycode = keycode
	InputMap.action_add_event(action_name, key_ev)


static func _ensure_mouse_action(action_name: StringName, button_index: MouseButton) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	for ev: InputEvent in InputMap.action_get_events(action_name):
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).button_index == button_index:
			return
	var mb_ev: InputEventMouseButton = InputEventMouseButton.new()
	mb_ev.button_index = button_index
	InputMap.action_add_event(action_name, mb_ev)


func _run_ci_switch_test() -> void:
	go_outside.load_adana_offline(36.9866, 35.3347, GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC, false)
	player.position = go_outside.doorstep_local_pos
	chunk_streamer.reset_for_new_location(player.position)
	_last_stream_pos = player.position
	third_person_cam.snap_to_target()
	_sync_environment()
	_sync_hud_status()
	_rebuild_traffic_from_active_chunks()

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
		if traffic_sim != null:
			traffic_sim.step(0.05, player.position)
		_sync_environment()
		var dc: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		var tris: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
		var rss: float = AdaptiveQuality.read_process_rss_mb()
		draw_calls_max = maxi(draw_calls_max, dc)
		triangles_max = maxi(triangles_max, tris)
		rss_mb_peak = maxf(rss_mb_peak, rss)

	player.clear_scripted_input()
	_sync_interactive_hud()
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
	if traffic_sim != null and player != null:
		traffic_sim.step(0.05, player.position)
	await get_tree().process_frame
	if traffic_sim != null and player != null:
		traffic_sim.step(0.05, player.position)
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		var full_path: String = _ci_out_dir.path_join(filename)
		img.save_png(full_path)
		out_list.append(filename)


func _exit_tree() -> void:
	for v: VehicleController in _spawned_vehicles:
		if is_instance_valid(v):
			v.set_driver_active(false)
	_spawned_vehicles.clear()
	_active_vehicle = null
	if _sandbox_systems != null and is_instance_valid(_sandbox_systems):
		_sandbox_systems.shutdown()
	if traffic_sim != null and is_instance_valid(traffic_sim):
		traffic_sim.shutdown()
	if _ambient_player != null and is_instance_valid(_ambient_player):
		_ambient_player.stop()
		_ambient_player = null
	if _chime_player != null and is_instance_valid(_chime_player):
		_chime_player.stop()
		_chime_player = null
	if _nav_beacon != null and is_instance_valid(_nav_beacon):
		_nav_beacon.queue_free()
		_nav_beacon = null


func _on_adana_district_selected(idx: int) -> void:
	if go_outside == null:
		return
	var districts: Array[Dictionary] = go_outside.get_adana_districts()
	if idx < 0 or idx >= districts.size():
		return
	var d: Dictionary = districts[idx]
	var lat: float = float(d.get("lat", GoOutsideController.ADANA_LAT))
	var lon: float = float(d.get("lon", GoOutsideController.ADANA_LON))
	var now_unix: int = int(Time.get_unix_time_from_system())
	if player != null:
		player.physics_frozen = true
	go_outside.load_location_async(lat, lon, now_unix, false)


func _on_start_gig_pressed() -> void:
	if _sandbox_systems == null or player == null or chunk_streamer == null or go_outside == null:
		return
	var gig: Dictionary = _sandbox_systems.start_adana_gig(
		player.position,
		chunk_streamer,
		chunk_streamer.origin_chunk_offset,
		go_outside.get_adana_districts(),
		go_outside.geo_proj
	)
	if hud_node != null and not gig.is_empty():
		hud_node.show_location_toast("Gig Started: %s ($%d)" % [str(gig.get("title", "Delivery")), int(gig.get("reward", 200))])


func _on_gig_completed(title: String, reward: int) -> void:
	if player != null:
		player.cash += reward
	_play_discovery_chime()
	if hud_node != null:
		hud_node.show_location_toast("Gig Complete: %s (+$%d)" % [title, reward])


func _on_radio_changed(station_name: String) -> void:
	if hud_node != null:
		hud_node.show_location_toast("Radio: " + station_name)


func _on_weather_preset_requested(mode: String) -> void:
	if go_outside == null:
		return
	go_outside.set_weather_preset(mode)
	_optional_weather_enabled = (mode == "auto")
	_sync_environment()
	_sync_hud_status()
	_sync_radio_context()


func _sync_radio_context() -> void:
	if _sandbox_systems == null or go_outside == null:
		return
	_sandbox_systems.set_radio_offline_mode(_ci_phase1 or _ci_smoke or _ci_switch_test or DisplayServer.get_name().to_lower().contains("headless"))
	var ctx: String = "%s · %s %.0f°C" % [
		go_outside.current_place_name,
		str(go_outside.current_weather.get("weather_label", "Clear")),
		float(go_outside.current_weather.get("temperature_c", 22.0))
	]
	_sandbox_systems.set_radio_context(ctx)


func _on_radio_station_selected(idx: int) -> void:
	if _sandbox_systems != null:
		_sandbox_systems.select_radio_station(idx)


func _on_radio_metadata_changed(display_text: String) -> void:
	if hud_node != null and _sandbox_systems != null and hud_node.has_method(&"set_radio_status_ui"):
		hud_node.set_radio_status_ui(_sandbox_systems.current_station_idx, display_text)


func _on_optional_weather_toggled(enabled: bool) -> void:
	_on_weather_preset_requested("auto" if enabled else "sunny")


func _on_player_wasted(fine: int = 100, _hospital_pos: Vector3 = Vector3.ZERO) -> void:
	if player != null:
		player.trigger_hit_anim()
	if _active_vehicle != null and is_instance_valid(_active_vehicle):
		_active_vehicle.set_driver_active(false)
		_active_vehicle = null
	if third_person_cam != null and player != null:
		third_person_cam.set_target_node(player, false)
		third_person_cam.snap_to_target()
	if _sandbox_systems != null:
		_sandbox_systems.set_in_vehicle(false)
	if hud_node != null and hud_node.has_method(&"show_state_banner"):
		hud_node.show_state_banner("WASTED", "Adana Şehir Hastanesi (-₺%d)" % fine)


func _handle_attack() -> void:
	if player == null or _active_vehicle != null:
		return
	var atk: Dictionary = player.trigger_attack()
	if not bool(atk.get("fired", false)):
		return
	if traffic_sim != null:
		var fwd: Vector3 = -player.global_transform.basis.z
		var hit: Dictionary = traffic_sim.interact_with_world(
			null,
			player.position,
			player.position,
			fwd,
			float(atk.get("range", 2.5)),
			float(atk.get("damage", 25.0))
		)
		var cash_drop: int = int(hit.get("cash_drop", 0))
		if cash_drop > 0:
			player.cash += cash_drop


func _spawn_starter_vehicle_if_needed() -> void:
	if _starter_vehicle_spawned or (_ci_smoke and not _ci_phase1) or _ci_switch_test:
		return
	if player == null or chunk_streamer == null:
		return
	_starter_vehicle_spawned = true
	var spawn_pos: Vector3 = player.position + Vector3(8.0, 0.0, 0.0)
	var segs: Array[Dictionary] = chunk_streamer.get_active_road_segments_near(player.position, 60.0)
	if not segs.is_empty():
		var seg: Dictionary = segs[0]
		var p0: Vector3 = seg.get("p0", spawn_pos) as Vector3
		var p1: Vector3 = seg.get("p1", spawn_pos) as Vector3
		spawn_pos = (p0 + p1) * 0.5
	var gy: float = chunk_streamer.get_chunk_height_at(spawn_pos)
	spawn_pos.y = gy + 0.8
	var veh: VehicleController = VehicleController.new()
	veh.name = "StarterVehicle"
	add_child(veh)
	veh.configure_vehicle(VehicleMeshFactory.VehicleType.DOLMUS_VAN, VehicleMeshFactory.FLEET_PALETTE[0])
	veh.global_position = spawn_pos
	veh.collision_impact.connect(_on_vehicle_collision_impact)
	_spawned_vehicles.append(veh)


func _on_vehicle_collision_impact(speed_mps: float, _hit_pos: Vector3) -> void:
	if third_person_cam != null and speed_mps > 4.0:
		third_person_cam.add_trauma(clampf(speed_mps / 25.0, 0.15, 0.75))


func _has_nearby_vehicle() -> bool:
	if player == null:
		return false
	for v: VehicleController in _spawned_vehicles:
		if is_instance_valid(v) and v.global_position.distance_to(player.position) <= 5.5:
			return true
	if chunk_streamer != null:
		var parked: Dictionary = chunk_streamer.get_nearest_parked_car(player.position, 5.5)
		if bool(parked.get("found", false)):
			return true
	return false


func _toggle_vehicle() -> void:
	if player == null:
		return
	if _active_vehicle != null and is_instance_valid(_active_vehicle):
		var exit_pos: Vector3 = _active_vehicle.get_driver_exit_position()
		if chunk_streamer != null:
			exit_pos.y = maxf(exit_pos.y, chunk_streamer.get_chunk_height_at(exit_pos) + 0.25)
		_active_vehicle.set_driver_active(false)
		_active_vehicle.set_touch_nitro(false)
		_active_vehicle.trigger_horn(false)
		_active_vehicle = null
		player.exit_vehicle_seat(exit_pos)
		if chunk_streamer != null:
			player.floor_safety_y = chunk_streamer.get_chunk_height_at(exit_pos)
		if third_person_cam != null:
			third_person_cam.set_target_node(player, false)
			if third_person_cam.has_method(&"set_nitro_boost"):
				third_person_cam.set_nitro_boost(false)
		if _sandbox_systems != null:
			_sandbox_systems.set_in_vehicle(false)
		if hud_node != null:
			hud_node.set_vehicle_hud(false, "", 0.0, "", 100.0, false)
		return

	var target_veh: VehicleController = null
	var best_d: float = 5.5
	for v: VehicleController in _spawned_vehicles:
		if is_instance_valid(v):
			var d: float = v.global_position.distance_to(player.position)
			if d <= best_d:
				best_d = d
				target_veh = v

	if target_veh == null and chunk_streamer != null:
		var parked: Dictionary = chunk_streamer.get_nearest_parked_car(player.position, 5.5)
		if bool(parked.get("found", false)):
			var p_chunk: Vector2i = parked.get("chunk", Vector2i.ZERO) as Vector2i
			var p_idx: int = int(parked.get("idx", -1))
			chunk_streamer.remove_parked_car(p_chunk, p_idx)
			var veh: VehicleController = VehicleController.new()
			veh.name = "ParkedVehicle_%d" % _spawned_vehicles.size()
			add_child(veh)
			var vtype: int = int(parked.get("vtype", VehicleMeshFactory.VehicleType.SEDAN))
			var col: Color = parked.get("color", VehicleMeshFactory.FLEET_PALETTE[1]) as Color
			veh.configure_vehicle(vtype, col)
			if parked.has("xform"):
				veh.global_transform = parked["xform"] as Transform3D
			elif parked.has("pos"):
				veh.global_position = parked["pos"] as Vector3
			veh.collision_impact.connect(_on_vehicle_collision_impact)
			_spawned_vehicles.append(veh)
			target_veh = veh

	if target_veh == null and traffic_sim != null:
		var hijack: Dictionary = traffic_sim.take_nearest_car_for_hijack(player.position, 5.5)
		if bool(hijack.get("found", false)):
			var veh: VehicleController = VehicleController.new()
			veh.name = "HijackedVehicle_%d" % _spawned_vehicles.size()
			add_child(veh)
			var vtype: int = int(hijack.get("vtype", VehicleMeshFactory.VehicleType.SEDAN))
			var col: Color = hijack.get("color", VehicleMeshFactory.FLEET_PALETTE[2]) as Color
			veh.configure_vehicle(vtype, col)
			veh.global_position = hijack.get("pos", player.position) as Vector3
			veh.rotation.y = float(hijack.get("yaw", 0.0))
			veh.collision_impact.connect(_on_vehicle_collision_impact)
			_spawned_vehicles.append(veh)
			target_veh = veh
			traffic_sim.trigger_panic_near(player.position, 24.0)

	if target_veh != null:
		_active_vehicle = target_veh
		_active_vehicle.set_driver_active(true)
		player.enter_vehicle_seat()
		if third_person_cam != null:
			third_person_cam.set_target_node(_active_vehicle, true)
		if _sandbox_systems != null:
			_sandbox_systems.set_in_vehicle(true)
