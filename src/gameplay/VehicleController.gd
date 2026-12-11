class_name VehicleController
extends RigidBody3D

signal collision_impact(speed_mps: float, hit_pos: Vector3)
signal vehicle_exploded(pos: Vector3)

const MASS_KG: float = 1350.0
const SPRING_K: float = 26000.0
const DAMPER_C: float = 3100.0
const SUSPENSION_REST_M: float = 0.44
const ENGINE_FORCE_MAX: float = 11200.0
const REVERSE_FORCE_MAX: float = 6800.0
const BRAKE_FORCE_MAX: float = 14500.0
const TOP_SPEED_MPS: float = 34.0 # ~122 km/h
const MAX_SKID_MARKS: int = 64
const MAX_SMOKE_PUFFS: int = 20
const NITRO_MAX: float = 100.0
const NITRO_DRAIN_PER_S: float = 28.0
const NITRO_REGEN_PER_S: float = 11.0
const NITRO_DRIFT_REGEN_PER_S: float = 18.0
const NITRO_ENGINE_MULT: float = 1.85
const NITRO_TOP_SPEED_MULT: float = 1.48

@export var vehicle_type: int = VehicleMeshFactory.VehicleType.SEDAN
@export var paint_color: Color = Color(0.84, 0.84, 0.82, 1.0)

var driver_active: bool = false
var ai_active: bool = false
var ai_throttle: float = 0.0
var ai_steer: float = 0.0
var ai_handbrake: bool = false
var siren_active: bool = false
var health: float = 100.0
var is_wrecked: bool = false
var speed_kmh: float = 0.0
var is_drifting: bool = false
var last_impact_intensity: float = 0.0
var nitro_fuel: float = 100.0
var nitro_active: bool = false
var _nitro_lockout: bool = false
var _touch_nitro: bool = false
var _nitro_flame_l: MeshInstance3D
var _nitro_flame_r: MeshInstance3D
var _nitro_mat: StandardMaterial3D
var _nitro_smoke_accum: float = 0.0

var _dims: Dictionary = {}
var _stats: Dictionary = {}
var _visual_root: Node3D
var _chassis_pivot: Node3D
var _chassis_mi: MeshInstance3D
var _wheel_nodes: Array[Node3D] = []
var _wheel_anchor_pts: Array[Vector3] = []
var _prev_susp_comp: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _taillight_mat: StandardMaterial3D
var _siren_l_mat: StandardMaterial3D
var _siren_r_mat: StandardMaterial3D
var _body_mat: StandardMaterial3D
var _collision_shape: CollisionShape3D

var _cur_steer_rad: float = 0.0
var _wheel_spin_rad: float = 0.0
var _visual_roll: float = 0.0
var _visual_pitch: float = 0.0
var _prev_vel: Vector3 = Vector3.ZERO
var _grounded_wheels: int = 0
var _active_smoke_count: int = 0
var _last_braking_state: int = -1
var _impact_cooldown_s: float = 0.0

# Audio
var _engine_player: AudioStreamPlayer
var _screech_player: AudioStreamPlayer
var _impact_player: AudioStreamPlayer
var _horn_player: AudioStreamPlayer
var _siren_player: AudioStreamPlayer
var _siren_flash_t: float = 0.0

# Pooled local/world FX
var _skid_mmi: MultiMeshInstance3D
var _skid_mm: MultiMesh
var _skid_cursor: int = 0
var _skid_accum: float = 0.0
var _smoke_mmi: MultiMeshInstance3D
var _smoke_mm: MultiMesh
var _smoke_records: Array[Dictionary] = []
var _smoke_cursor: int = 0
var _smoke_accum: float = 0.0


func _ready() -> void:
	configure_vehicle(vehicle_type, paint_color)


static func stats_for_type(vtype: int) -> Dictionary:
	match vtype:
		VehicleMeshFactory.VehicleType.HATCHBACK:
			return {
				"mass": 1050.0,
				"engine_max": 10800.0,
				"reverse_max": 6400.0,
				"top_speed": 35.0,
				"drift_grip": 0.34,
				"susp_stiffness": 24500.0,
			}
		VehicleMeshFactory.VehicleType.DOLMUS_VAN:
			return {
				"mass": 2250.0,
				"engine_max": 13800.0,
				"reverse_max": 7200.0,
				"top_speed": 27.5,
				"drift_grip": 0.42,
				"susp_stiffness": 34000.0,
			}
		VehicleMeshFactory.VehicleType.PICKUP:
			return {
				"mass": 1680.0,
				"engine_max": 13200.0,
				"reverse_max": 7600.0,
				"top_speed": 31.5,
				"drift_grip": 0.28,
				"susp_stiffness": 22000.0,
			}
		VehicleMeshFactory.VehicleType.POLICE:
			return {
				"mass": 1420.0,
				"engine_max": 14800.0,
				"reverse_max": 8200.0,
				"top_speed": 42.0,
				"drift_grip": 0.32,
				"susp_stiffness": 29500.0,
			}
		_:
			return {
				"mass": MASS_KG,
				"engine_max": ENGINE_FORCE_MAX,
				"reverse_max": REVERSE_FORCE_MAX,
				"top_speed": TOP_SPEED_MPS,
				"drift_grip": 0.30,
				"susp_stiffness": SPRING_K,
			}


func configure_vehicle(vtype: int, p_col: Color) -> void:
	vehicle_type = vtype
	paint_color = p_col
	_dims = VehicleMeshFactory.dimensions_for_type(vtype)
	_stats = stats_for_type(vtype)

	mass = float(_stats.get("mass", MASS_KG))
	gravity_scale = 1.0
	linear_damp = 0.08
	angular_damp = 1.45
	can_sleep = false
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, 0.25, 0.0)
	collision_layer = 2
	collision_mask = 1 | 2

	_ensure_children()
	_rebuild_vehicle_visuals()


func get_bounds_xz() -> Vector2:
	return Vector2(float(_dims.get("half_w", 0.92)), float(_dims.get("half_l", 2.18)))


func apply_bumper_impulse(impulse_world: Vector3, contact_offset: Vector3 = Vector3.ZERO) -> void:
	apply_impulse(impulse_world, contact_offset)
	var imp_mag: float = impulse_world.length() / maxf(1.0, mass)
	if imp_mag > 1.5:
		last_impact_intensity = maxf(last_impact_intensity, clampf(imp_mag / 14.0, 0.15, 1.0))
		health = maxf(0.0, health - clampf(imp_mag * 0.45, 0.5, 18.0))
		collision_impact.emit(imp_mag * 0.15, global_position + contact_offset)


func get_driver_exit_position() -> Vector3:
	var hw: float = float(_dims.get("half_w", 0.92))
	var side_offset: Vector3 = global_transform.basis.x * -(hw + 1.15)
	return global_position + side_offset + Vector3(0.0, 0.35, 0.0)


func set_driver_active(active: bool) -> void:
	driver_active = active
	_ensure_children()
	if _engine_player != null:
		if active and not _engine_player.playing:
			_engine_player.play()
		elif not active and _engine_player.playing:
			_engine_player.stop()
	if not active and _screech_player != null and _screech_player.playing:
		_screech_player.stop()


func set_siren_active(active: bool) -> void:
	siren_active = active
	_ensure_children()
	if _siren_player != null:
		if active and not _siren_player.playing:
			_siren_player.play()
		elif not active and _siren_player.playing:
			_siren_player.stop()


func toggle_police_siren() -> bool:
	set_siren_active(not siren_active)
	return siren_active


func trigger_horn(active: bool) -> void:
	_ensure_children()
	if _horn_player != null:
		if active and not _horn_player.playing:
			_horn_player.play()
		elif not active and _horn_player.playing:
			_horn_player.stop()


func repair_and_repaint(new_color: Color) -> void:
	health = 100.0
	is_wrecked = false
	paint_color = new_color
	if _body_mat != null:
		_body_mat.albedo_color = new_color


func rebase_fx(shift: Vector3) -> void:
	if _skid_mm != null:
		for i: int in range(MAX_SKID_MARKS):
			var xf: Transform3D = _skid_mm.get_instance_transform(i)
			if xf.origin.y > -5000.0:
				xf.origin += shift
				_skid_mm.set_instance_transform(i, xf)
	for rec: Dictionary in _smoke_records:
		var life: float = float(rec.get("life", 0.0))
		if life > 0.0:
			rec["pos"] = (rec["pos"] as Vector3) + shift


func set_touch_nitro(active: bool) -> void:
	_touch_nitro = active


func shutdown_fx() -> void:
	for m: MultiMeshInstance3D in [_skid_mmi, _smoke_mmi]:
		if m != null and is_instance_valid(m):
			if m.get_parent() == self:
				remove_child(m)
			m.free()
	for f: MeshInstance3D in [_nitro_flame_l, _nitro_flame_r]:
		if f != null and is_instance_valid(f):
			if f.get_parent() != null:
				f.get_parent().remove_child(f)
			f.free()
	_nitro_flame_l = null
	_nitro_flame_r = null
	_nitro_mat = null
	_skid_mmi = null
	_smoke_mmi = null
	_skid_mm = null
	_smoke_mm = null
	_active_smoke_count = 0


func _exit_tree() -> void:
	for p: AudioStreamPlayer in [_engine_player, _screech_player, _impact_player, _horn_player, _siren_player]:
		if p != null and is_instance_valid(p) and p.playing:
			p.stop()
	_nitro_flame_l = null
	_nitro_flame_r = null
	_nitro_mat = null
	_skid_mmi = null
	_smoke_mmi = null
	_skid_mm = null
	_smoke_mm = null


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	_ensure_children()

	if (not driver_active) and (not ai_active) and (not siren_active) and not is_drifting and health >= 40.0 and _active_smoke_count <= 0 and _grounded_wheels >= 2 and linear_velocity.length_squared() < 0.04 and angular_velocity.length_squared() < 0.02:
		_prev_vel = linear_velocity
		speed_kmh = 0.0
		nitro_active = false
		if _nitro_flame_l != null:
			_nitro_flame_l.visible = false
		if _nitro_flame_r != null:
			_nitro_flame_r.visible = false
		if nitro_fuel < NITRO_MAX:
			nitro_fuel = minf(NITRO_MAX, nitro_fuel + NITRO_REGEN_PER_S * delta)
			if nitro_fuel >= 12.0:
				_nitro_lockout = false
		_impact_cooldown_s = maxf(0.0, _impact_cooldown_s - delta)
		if _screech_player != null and _screech_player.playing:
			_screech_player.stop()
		if _engine_player != null and _engine_player.playing:
			_engine_player.stop()
		if _taillight_mat != null and _last_braking_state != 0:
			_taillight_mat.emission_energy_multiplier = 0.7
			_last_braking_state = 0
		return

	var throttle: float = 0.0
	var steer_in: float = 0.0
	var handbrake: bool = false
	var nitro_in: bool = false
	if driver_active:
		var vp: Viewport = get_viewport() if is_inside_tree() else null
		var focus_ctrl: Control = vp.gui_get_focus_owner() if vp != null else null
		if not (focus_ctrl is LineEdit or focus_ctrl is TextEdit):
			throttle = Input.get_action_strength(&"move_forward") - Input.get_action_strength(&"move_back")
			steer_in = Input.get_action_strength(&"move_left") - Input.get_action_strength(&"move_right")
			handbrake = Input.is_action_pressed(&"jump")
			nitro_in = Input.is_action_pressed(&"nitro") or Input.is_action_pressed(&"sprint") or _touch_nitro
	elif ai_active:
		throttle = ai_throttle
		steer_in = ai_steer
		handbrake = ai_handbrake

	step_physics(delta, throttle, steer_in, handbrake, nitro_in)


func step_physics(delta: float, throttle: float, steer_in: float, handbrake: bool, nitro_in: bool = false) -> void:
	if delta <= 0.0:
		return
	if _stats.is_empty():
		_stats = stats_for_type(vehicle_type)
	if is_wrecked:
		throttle = 0.0
		handbrake = true

	var stat_mass: float = float(_stats.get("mass", MASS_KG))
	var stat_engine: float = float(_stats.get("engine_max", ENGINE_FORCE_MAX))
	var stat_reverse: float = float(_stats.get("reverse_max", REVERSE_FORCE_MAX))
	var stat_top_spd: float = float(_stats.get("top_speed", TOP_SPEED_MPS))
	var stat_drift_grip: float = float(_stats.get("drift_grip", 0.30))
	var stat_susp_k: float = float(_stats.get("susp_stiffness", SPRING_K))

	var basis_car: Basis = global_transform.basis if is_inside_tree() else transform.basis
	var fwd: Vector3 = -basis_car.z
	var right: Vector3 = basis_car.x
	var up: Vector3 = basis_car.y

	var fwd_speed: float = linear_velocity.dot(fwd)
	var lat_speed: float = linear_velocity.dot(right)
	speed_kmh = absf(fwd_speed) * 3.6

	var can_nitro: bool = driver_active and not is_wrecked and nitro_in and (throttle > 0.1 or fwd_speed > 2.5) and not _nitro_lockout and nitro_fuel > 0.5
	nitro_active = can_nitro
	if nitro_active:
		nitro_fuel = maxf(0.0, nitro_fuel - NITRO_DRAIN_PER_S * delta)
		if nitro_fuel <= 0.5:
			_nitro_lockout = true
	else:
		var regen_rate: float = NITRO_DRIFT_REGEN_PER_S if is_drifting else NITRO_REGEN_PER_S
		nitro_fuel = minf(NITRO_MAX, nitro_fuel + regen_rate * delta)
		if nitro_fuel >= 12.0:
			_nitro_lockout = false

	var eff_top_spd: float = stat_top_spd * (NITRO_TOP_SPEED_MULT if nitro_active else 1.0)
	var eff_engine: float = stat_engine * (NITRO_ENGINE_MULT if nitro_active else 1.0)

	var spd_norm: float = clampf(absf(fwd_speed) / maxf(1.0, eff_top_spd), 0.0, 1.0)
	var max_steer: float = lerpf(0.52, 0.22, spd_norm)
	_cur_steer_rad = move_toward(_cur_steer_rad, steer_in * max_steer, 2.8 * delta)

	var wr: float = float(_dims.get("wheel_r", 0.34))
	_wheel_spin_rad = fposmod(_wheel_spin_rad - (fwd_speed * delta) / maxf(0.1, wr), TAU)

	var braking_or_reversing: bool = (throttle < -0.1 and fwd_speed > 0.6) or (handbrake and absf(fwd_speed) > 0.5) or throttle < -0.1
	var braking_state: int = 1 if braking_or_reversing else 0
	if _taillight_mat != null and braking_state != _last_braking_state:
		_last_braking_state = braking_state
		_taillight_mat.emission_energy_multiplier = 2.6 if braking_or_reversing else 0.7

	_impact_cooldown_s = maxf(0.0, _impact_cooldown_s - delta)
	var accel_vec: Vector3 = (linear_velocity - _prev_vel) / maxf(delta, 0.001)
	_prev_vel = linear_velocity
	var impact_mag: float = accel_vec.length()
	if impact_mag > 42.0 and is_inside_tree() and _grounded_wheels > 0 and _impact_cooldown_s <= 0.0:
		_impact_cooldown_s = 0.25
		var imp_norm: float = clampf((impact_mag - 42.0) / 80.0, 0.15, 1.0)
		last_impact_intensity = imp_norm
		health = maxf(0.0, health - imp_norm * 14.0)
		collision_impact.emit(impact_mag * 0.03, global_position)
		if _impact_player != null:
			_impact_player.volume_db = lerpf(-24.0, -10.0, imp_norm)
			_impact_player.pitch_scale = randf_range(0.85, 1.15)
			_impact_player.play()
		_spawn_smoke(global_position + fwd * 1.4 + Vector3.UP * 0.8, 0.55)

	_grounded_wheels = 0
	var drift_intensity: float = 0.0

	if is_inside_tree() and get_world_3d() != null and get_world_3d().direct_space_state != null:
		var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
		var my_rid: RID = get_rid()
		var slip_ratio: float = absf(lat_speed) / maxf(2.0, absf(fwd_speed) + 1.0)
		is_drifting = driver_active and (handbrake or slip_ratio > 0.32) and absf(fwd_speed) > 4.5

		for wi: int in range(4):
			var local_anchor: Vector3 = _wheel_anchor_pts[wi]
			var world_anchor: Vector3 = global_transform * local_anchor
			var ray_len: float = SUSPENSION_REST_M + wr
			var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
				world_anchor,
				world_anchor - up * ray_len
			)
			q.collision_mask = 1
			q.exclude = [my_rid]
			var hit: Dictionary = space.intersect_ray(q)

			var visual_drop: float = SUSPENSION_REST_M
			if not hit.is_empty():
				_grounded_wheels += 1
				var dist: float = world_anchor.distance_to(hit.position as Vector3)
				var comp: float = clampf(SUSPENSION_REST_M - (dist - wr), 0.0, SUSPENSION_REST_M)
				visual_drop = clampf(dist - wr, 0.0, SUSPENSION_REST_M)
				var prev_comp: float = _prev_susp_comp[wi]
				var vel_comp: float = (comp - prev_comp) / maxf(delta, 0.001)
				_prev_susp_comp[wi] = comp

				var susp_f: float = clampf(comp * stat_susp_k + vel_comp * DAMPER_C, 0.0, stat_mass * 16.0)
				apply_force(up * susp_f, world_anchor - global_position)

				var is_front: bool = wi < 2
				var wheel_steer: float = _cur_steer_rad if is_front else 0.0
				var w_fwd: Vector3 = fwd.rotated(up, wheel_steer)
				var w_right: Vector3 = right.rotated(up, wheel_steer)

				var pt_vel: Vector3 = linear_velocity + angular_velocity.cross(world_anchor - global_position)
				var w_fwd_spd: float = pt_vel.dot(w_fwd)
				var w_lat_spd: float = pt_vel.dot(w_right)

				# Drive / brake torque
				var long_f: float = 0.0
				if (driver_active or ai_active) and not is_wrecked:
					if handbrake and not is_front:
						long_f = -clampf(w_fwd_spd * 3200.0, -BRAKE_FORCE_MAX, BRAKE_FORCE_MAX)
					elif throttle > 0.05:
						if w_fwd_spd < eff_top_spd:
							long_f = throttle * (eff_engine * 0.25) * (1.0 - spd_norm * 0.45)
					elif throttle < -0.05:
						if w_fwd_spd > 1.2:
							long_f = -BRAKE_FORCE_MAX * 0.25
						elif w_fwd_spd > -12.0:
							long_f = throttle * (stat_reverse * 0.25)
					else:
						long_f = -w_fwd_spd * 120.0
				else:
					# Parked or wrecked car rolling resistance
					long_f = -w_fwd_spd * 1400.0

				# Lateral tire cornering force (handbrake drops rear lateral grip to induce slide)
				var grip_mult: float = 1.0 if (is_front or not handbrake) else stat_drift_grip
				var lat_stiff: float = 3400.0 * grip_mult
				var max_lat: float = 7500.0 * grip_mult
				var lat_f: float = clampf(-w_lat_spd * lat_stiff, -max_lat, max_lat)

				apply_force(w_fwd * long_f + w_right * lat_f, world_anchor - global_position)

				if not is_front and (handbrake or absf(w_lat_spd) > 3.8) and absf(fwd_speed) > 4.0:
					drift_intensity = maxf(drift_intensity, clampf(absf(w_lat_spd) / 9.0, 0.2, 1.0))
					_emit_skid_and_smoke(hit.position as Vector3, w_fwd, delta)
			else:
				_prev_susp_comp[wi] = 0.0

			if wi < _wheel_nodes.size():
				var wn: Node3D = _wheel_nodes[wi]
				wn.position = Vector3(local_anchor.x, local_anchor.y - visual_drop, local_anchor.z)
				wn.rotation.y = _cur_steer_rad if wi < 2 else 0.0
				wn.rotation.x = _wheel_spin_rad
	else:
		# Headless/out-of-tree fallback kinematic step for unit testing
		var sim_accel: float = throttle * (14.0 * (NITRO_ENGINE_MULT if nitro_active else 1.0)) if not is_wrecked else 0.0
		var v_f: float = clampf(fwd_speed + sim_accel * delta, -12.0, eff_top_spd)
		if absf(throttle) < 0.05 or is_wrecked:
			v_f = move_toward(v_f, 0.0, 6.0 * delta)
		linear_velocity = fwd * v_f
		position += linear_velocity * delta
		rotate_y(_cur_steer_rad * clampf(v_f / 8.0, -1.0, 1.0) * delta)
		is_drifting = handbrake and absf(v_f) > 4.0
		for wi: int in range(mini(4, _wheel_nodes.size())):
			var wn: Node3D = _wheel_nodes[wi]
			wn.rotation.y = _cur_steer_rad if wi < 2 else 0.0
			wn.rotation.x = _wheel_spin_rad

	if nitro_active and _grounded_wheels > 0:
		apply_central_force(fwd * stat_mass * 4.5)

	if nitro_active:
		var flicker: float = 0.85 + 0.35 * sin(float(Time.get_ticks_msec()) * 0.045)
		if _nitro_flame_l != null:
			_nitro_flame_l.visible = true
			_nitro_flame_l.scale = Vector3(1.0, flicker, 1.0)
		if _nitro_flame_r != null:
			_nitro_flame_r.visible = true
			_nitro_flame_r.scale = Vector3(1.0, flicker, 1.0)
		if is_inside_tree():
			_nitro_smoke_accum += delta
			if _nitro_smoke_accum >= 0.08:
				_nitro_smoke_accum = 0.0
				var hl_n: float = float(_dims.get("half_l", 2.18))
				_spawn_smoke(global_position - fwd * (hl_n + 0.35) + Vector3.UP * 0.28, 0.28)
	else:
		if _nitro_flame_l != null:
			_nitro_flame_l.visible = false
		if _nitro_flame_r != null:
			_nitro_flame_r.visible = false

	# Visual chassis roll & pitch weight transfer
	var lat_accel: float = accel_vec.dot(right)
	var fwd_accel: float = accel_vec.dot(fwd)
	_visual_roll = lerpf(_visual_roll, clampf(-lat_accel * 0.0045 + _cur_steer_rad * spd_norm * 0.09, -0.09, 0.09), clampf(10.0 * delta, 0.0, 1.0))
	_visual_pitch = lerpf(_visual_pitch, clampf(fwd_accel * 0.0035, -0.07, 0.07), clampf(10.0 * delta, 0.0, 1.0))
	if _chassis_pivot != null:
		_chassis_pivot.rotation.z = _visual_roll
		_chassis_pivot.rotation.x = _visual_pitch

	# Police strobe lightbar + engine damage smoke
	if vehicle_type == VehicleMeshFactory.VehicleType.POLICE and siren_active:
		_siren_flash_t += delta * 9.0
		var phase_a: bool = fmod(_siren_flash_t, 2.0) < 1.0
		if _siren_l_mat != null:
			_siren_l_mat.emission_energy_multiplier = 4.2 if phase_a else 0.2
		if _siren_r_mat != null:
			_siren_r_mat.emission_energy_multiplier = 0.2 if phase_a else 4.2
	elif _siren_l_mat != null and _siren_r_mat != null:
		_siren_l_mat.emission_energy_multiplier = 0.2
		_siren_r_mat.emission_energy_multiplier = 0.2

	if health <= 0.0 and not is_wrecked:
		is_wrecked = true
		set_driver_active(false)
		set_siren_active(false)
		if _body_mat != null:
			_body_mat.albedo_color = Color(0.14, 0.13, 0.13, 1.0)
		var exp_pos: Vector3 = global_position if is_inside_tree() else position
		for _b: int in range(5):
			_spawn_smoke(exp_pos + Vector3(randf_range(-0.9, 0.9), randf_range(0.5, 1.4), randf_range(-1.1, 1.1)), 0.95)
		vehicle_exploded.emit(exp_pos)

	if health < 40.0 and is_inside_tree():
		_smoke_accum += delta
		if _smoke_accum >= 0.14:
			_smoke_accum = 0.0
			_spawn_smoke(global_position + fwd * float(_dims.get("half_l", 2.0)) * 0.72 + Vector3.UP * 0.9, 0.55 if is_wrecked else 0.45)

	if driver_active or (_screech_player != null and _screech_player.playing) or (_engine_player != null and _engine_player.playing):
		_update_audio(absf(fwd_speed), throttle, drift_intensity)
	_update_smoke_particles(delta)


func _emit_skid_and_smoke(hit_pos: Vector3, dir_fwd: Vector3, delta: float) -> void:
	_skid_accum += delta
	if _skid_accum >= 0.035 and _skid_mm != null:
		_skid_accum = 0.0
		var yaw: float = atan2(dir_fwd.x, dir_fwd.z)
		var xf: Transform3D = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(0.26, 1.0, 0.72)), hit_pos + Vector3(0.0, 0.03, 0.0))
		_skid_mm.set_instance_transform(_skid_cursor, xf)
		_skid_cursor = (_skid_cursor + 1) % MAX_SKID_MARKS
	_smoke_accum += delta
	if _smoke_accum >= 0.06:
		_smoke_accum = 0.0
		_spawn_smoke(hit_pos + Vector3.UP * 0.15, 0.35)


func _spawn_smoke(world_pos: Vector3, start_scale: float) -> void:
	if _smoke_mm == null or _smoke_records.size() < MAX_SMOKE_PUFFS:
		return
	var idx: int = _smoke_cursor
	_smoke_cursor = (_smoke_cursor + 1) % MAX_SMOKE_PUFFS
	_active_smoke_count = mini(MAX_SMOKE_PUFFS, _active_smoke_count + 1)
	_smoke_records[idx] = {
		"pos": world_pos,
		"vel": Vector3(randf_range(-0.6, 0.6), randf_range(1.2, 2.2), randf_range(-0.6, 0.6)),
		"life": 0.65,
		"max_life": 0.65,
		"scale": start_scale,
	}


func _update_smoke_particles(delta: float) -> void:
	if _smoke_mm == null or _active_smoke_count <= 0:
		return
	var still_alive: int = 0
	for i: int in range(_smoke_records.size()):
		var rec: Dictionary = _smoke_records[i]
		var life: float = float(rec.get("life", 0.0))
		if life <= 0.0:
			if life > -100.0:
				rec["life"] = -999.0
				_smoke_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(0.0, -9999.0, 0.0)))
			continue
		still_alive += 1
		life -= delta
		rec["life"] = life
		var pos: Vector3 = (rec["pos"] as Vector3) + (rec["vel"] as Vector3) * delta
		rec["pos"] = pos
		var age_t: float = 1.0 - clampf(life / maxf(0.01, float(rec["max_life"])), 0.0, 1.0)
		var sc: float = float(rec["scale"]) * (1.0 + age_t * 2.2) * (1.0 - age_t * 0.6)
		_smoke_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3(sc, sc, sc)), pos))
	_active_smoke_count = still_alive


func _update_audio(abs_spd: float, throttle: float, drift_intensity: float) -> void:
	if _engine_player != null and driver_active:
		# Simulated 4-speed gear RPM sawtooth pitch for authentic engine climb
		var norm_spd: float = clampf(abs_spd / TOP_SPEED_MPS, 0.0, 1.0)
		var gear_rpm: float = fmod(norm_spd * 3.4, 1.0)
		var base_rpm: float = clampf(0.20 + norm_spd * 0.45 + gear_rpm * 0.45 + absf(throttle) * 0.14, 0.15, 1.0)
		_engine_player.pitch_scale = lerpf(0.75, 2.05, base_rpm) + (0.28 if nitro_active else 0.0)
		_engine_player.volume_db = lerpf(-24.0, -16.0, clampf(absf(throttle) * 0.6 + norm_spd * 0.4, 0.0, 1.0))

	if _screech_player != null:
		if drift_intensity > 0.12 and driver_active:
			_screech_player.volume_db = lerpf(-34.0, -15.0, drift_intensity)
			_screech_player.pitch_scale = lerpf(0.92, 1.16, drift_intensity)
			if not _screech_player.playing:
				_screech_player.play()
		elif _screech_player.playing:
			_screech_player.stop()


func _ensure_children() -> void:
	if _collision_shape == null:
		_collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if _collision_shape == null:
		_collision_shape = CollisionShape3D.new()
		_collision_shape.name = "CollisionShape3D"
		add_child(_collision_shape)

	var hw: float = float(_dims.get("half_w", 0.92))
	var hl: float = float(_dims.get("half_l", 2.18))
	var bh: float = float(_dims.get("body_h", 1.38))
	if not (_collision_shape.shape is BoxShape3D):
		_collision_shape.shape = BoxShape3D.new()
	(_collision_shape.shape as BoxShape3D).size = Vector3(hw * 1.9, bh * 0.72, hl * 1.9)
	_collision_shape.position = Vector3(0.0, 0.36 + bh * 0.36, 0.0)

	if _visual_root == null:
		_visual_root = get_node_or_null("VisualRoot") as Node3D
	if _visual_root == null:
		_visual_root = Node3D.new()
		_visual_root.name = "VisualRoot"
		add_child(_visual_root)

	if _chassis_pivot == null:
		_chassis_pivot = _visual_root.get_node_or_null("ChassisPivot") as Node3D
	if _chassis_pivot == null:
		_chassis_pivot = Node3D.new()
		_chassis_pivot.name = "ChassisPivot"
		_visual_root.add_child(_chassis_pivot)

	if _nitro_flame_l == null or _nitro_flame_r == null:
		if _nitro_mat == null:
			_nitro_mat = StandardMaterial3D.new()
			_nitro_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			_nitro_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			_nitro_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			_nitro_mat.albedo_color = Color(0.25, 0.85, 1.0, 0.92)
		var flame_mesh: CylinderMesh = CylinderMesh.new()
		flame_mesh.top_radius = 0.02
		flame_mesh.bottom_radius = 0.11
		flame_mesh.height = 0.65
		flame_mesh.radial_segments = 8
		if _nitro_flame_l == null:
			_nitro_flame_l = MeshInstance3D.new()
			_nitro_flame_l.name = "NitroFlameL"
			_nitro_flame_l.mesh = flame_mesh
			_nitro_flame_l.material_override = _nitro_mat
			_nitro_flame_l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_nitro_flame_l.rotation.x = deg_to_rad(90.0)
			_nitro_flame_l.position = Vector3(-0.48, 0.28, hl + 0.14)
			_nitro_flame_l.visible = false
			_visual_root.add_child(_nitro_flame_l)
		if _nitro_flame_r == null:
			_nitro_flame_r = MeshInstance3D.new()
			_nitro_flame_r.name = "NitroFlameR"
			_nitro_flame_r.mesh = flame_mesh
			_nitro_flame_r.material_override = _nitro_mat
			_nitro_flame_r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_nitro_flame_r.rotation.x = deg_to_rad(90.0)
			_nitro_flame_r.position = Vector3(0.48, 0.28, hl + 0.14)
			_nitro_flame_r.visible = false
			_visual_root.add_child(_nitro_flame_r)

	if _engine_player == null:
		_engine_player = AudioStreamPlayer.new()
		_engine_player.name = "EnginePlayer"
		_engine_player.stream = create_engine_loop_wav()
		_engine_player.volume_db = -24.0
		add_child(_engine_player)

	if _screech_player == null:
		_screech_player = AudioStreamPlayer.new()
		_screech_player.name = "TireScreechPlayer"
		_screech_player.stream = create_tire_screech_wav()
		_screech_player.volume_db = -30.0
		add_child(_screech_player)

	if _impact_player == null:
		_impact_player = AudioStreamPlayer.new()
		_impact_player.name = "ImpactPlayer"
		_impact_player.stream = create_crash_wav()
		_impact_player.volume_db = -18.0
		add_child(_impact_player)

	if _horn_player == null:
		_horn_player = AudioStreamPlayer.new()
		_horn_player.name = "HornPlayer"
		_horn_player.stream = create_horn_wav()
		_horn_player.volume_db = -18.0
		add_child(_horn_player)

	if _siren_player == null:
		_siren_player = AudioStreamPlayer.new()
		_siren_player.name = "SirenPlayer"
		_siren_player.stream = create_siren_wav()
		_siren_player.volume_db = -22.0
		add_child(_siren_player)

	if is_inside_tree() and _skid_mmi == null:
		_skid_mm = MultiMesh.new()
		_skid_mm.transform_format = MultiMesh.TRANSFORM_3D
		_skid_mm.instance_count = MAX_SKID_MARKS
		var sq: PlaneMesh = PlaneMesh.new()
		sq.size = Vector2(1.0, 1.0)
		var smat: StandardMaterial3D = StandardMaterial3D.new()
		smat.albedo_color = Color(0.08, 0.08, 0.09, 0.65)
		smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sq.material = smat
		_skid_mm.mesh = sq
		for i: int in range(MAX_SKID_MARKS):
			_skid_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(0.0, -9999.0, 0.0)))
		_skid_mmi = MultiMeshInstance3D.new()
		_skid_mmi.name = "SkidMarks"
		_skid_mmi.top_level = true
		_skid_mmi.multimesh = _skid_mm
		add_child(_skid_mmi)

		_smoke_mm = MultiMesh.new()
		_smoke_mm.transform_format = MultiMesh.TRANSFORM_3D
		_smoke_mm.instance_count = MAX_SMOKE_PUFFS
		var smesh: SphereMesh = SphereMesh.new()
		smesh.radius = 0.55
		smesh.height = 1.1
		smesh.radial_segments = 6
		smesh.rings = 3
		var spmat: StandardMaterial3D = StandardMaterial3D.new()
		spmat.albedo_color = Color(0.76, 0.77, 0.79, 0.48)
		spmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		spmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		smesh.material = spmat
		_smoke_mm.mesh = smesh
		_smoke_records.resize(MAX_SMOKE_PUFFS)
		for i: int in range(MAX_SMOKE_PUFFS):
			_smoke_records[i] = {"pos": Vector3(0, -9999, 0), "vel": Vector3.ZERO, "life": 0.0, "max_life": 0.5, "scale": 0.4}
			_smoke_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(0.0, -9999.0, 0.0)))
		_smoke_mmi = MultiMeshInstance3D.new()
		_smoke_mmi.name = "TireSmoke"
		_smoke_mmi.top_level = true
		_smoke_mmi.multimesh = _smoke_mm
		add_child(_smoke_mmi)


func _rebuild_vehicle_visuals() -> void:
	for ch: Node in _chassis_pivot.get_children():
		_chassis_pivot.remove_child(ch)
		ch.free()
	for wn: Node3D in _wheel_nodes:
		if is_instance_valid(wn):
			wn.free()
	_wheel_nodes.clear()

	_body_mat = StandardMaterial3D.new()
	_body_mat.vertex_color_use_as_albedo = true
	_body_mat.roughness = 0.36
	_body_mat.metallic = 0.25

	_chassis_mi = MeshInstance3D.new()
	_chassis_mi.name = "Chassis"
	_chassis_mi.mesh = VehicleMeshFactory.build_chassis_mesh(vehicle_type, paint_color)
	_chassis_mi.material_override = _body_mat
	_chassis_pivot.add_child(_chassis_mi)

	# Brake / taillights bar
	_taillight_mat = StandardMaterial3D.new()
	_taillight_mat.albedo_color = Color(0.75, 0.08, 0.08)
	_taillight_mat.emission_enabled = true
	_taillight_mat.emission = Color(1.0, 0.14, 0.10)
	_taillight_mat.emission_energy_multiplier = 0.7
	var hl: float = float(_dims.get("half_l", 2.18))
	var hw: float = float(_dims.get("half_w", 0.92))
	for sx: float in [-1.0, 1.0]:
		var tl: MeshInstance3D = MeshInstance3D.new()
		var bmesh: BoxMesh = BoxMesh.new()
		bmesh.size = Vector3(0.32, 0.12, 0.06)
		tl.mesh = bmesh
		tl.material_override = _taillight_mat
		tl.position = Vector3(sx * hw * 0.68, 0.60, hl - 0.03)
		_chassis_pivot.add_child(tl)

	if vehicle_type == VehicleMeshFactory.VehicleType.POLICE:
		_siren_l_mat = StandardMaterial3D.new()
		_siren_l_mat.albedo_color = Color(0.95, 0.15, 0.15)
		_siren_l_mat.emission_enabled = true
		_siren_l_mat.emission = Color(1.0, 0.15, 0.12)
		_siren_l_mat.emission_energy_multiplier = 0.2
		_siren_r_mat = StandardMaterial3D.new()
		_siren_r_mat.albedo_color = Color(0.15, 0.45, 0.98)
		_siren_r_mat.emission_enabled = true
		_siren_r_mat.emission = Color(0.15, 0.55, 1.0)
		_siren_r_mat.emission_energy_multiplier = 0.2
		for idx_s: int in range(2):
			var sm: MeshInstance3D = MeshInstance3D.new()
			var sb: BoxMesh = BoxMesh.new()
			sb.size = Vector3(0.42, 0.12, 0.20)
			sm.mesh = sb
			sm.material_override = _siren_l_mat if idx_s == 0 else _siren_r_mat
			sm.position = Vector3(-0.34 if idx_s == 0 else 0.34, 1.44, 0.04)
			_chassis_pivot.add_child(sm)

	var wr: float = float(_dims.get("wheel_r", 0.34))
	var wb: float = float(_dims.get("wheelbase_half", 1.42))
	var tr: float = float(_dims.get("track_half", 0.80))
	var wmesh: ArrayMesh = VehicleMeshFactory.build_wheel_mesh(wr, 0.24)
	_wheel_anchor_pts = [
		Vector3(-tr, wr + SUSPENSION_REST_M * 0.5, -wb),
		Vector3(tr, wr + SUSPENSION_REST_M * 0.5, -wb),
		Vector3(-tr, wr + SUSPENSION_REST_M * 0.5, wb),
		Vector3(tr, wr + SUSPENSION_REST_M * 0.5, wb),
	]
	for wi: int in range(4):
		var wn: Node3D = Node3D.new()
		wn.name = "Wheel_%d" % wi
		wn.position = Vector3(_wheel_anchor_pts[wi].x, wr, _wheel_anchor_pts[wi].z)
		var wmi: MeshInstance3D = MeshInstance3D.new()
		wmi.mesh = wmesh
		wmi.material_override = _body_mat
		wn.add_child(wmi)
		_visual_root.add_child(wn)
		_wheel_nodes.append(wn)


static func create_engine_loop_wav() -> AudioStreamWAV:
	var sr: int = 16000
	var n: int = sr # Exact 1s seamless fundamental
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	for i: int in range(n):
		var t: float = float(i) / float(sr)
		var f0: float = 48.0
		var s: float = (
			sin(TAU * f0 * t) * 0.42
			+ sin(TAU * f0 * 2.0 * t) * 0.24
			+ sin(TAU * f0 * 3.0 * t) * 0.12
			+ sin(TAU * f0 * 0.5 * t) * 0.18
		) * 0.28
		data.encode_s16(i * 2, int(roundf(clampf(s, -0.40, 0.40) * 32767.0)))
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = n
	w.data = data
	return w


static func create_tire_screech_wav() -> AudioStreamWAV:
	var sr: int = 16000
	var n: int = sr / 2
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	var lp: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / float(sr)
		lp = lerpf(lp, randf_range(-1.0, 1.0), 0.18)
		var tone: float = sin(TAU * 920.0 * t + sin(TAU * 18.0 * t) * 1.4) * 0.22 + lp * 0.18
		var s: float = tone * 0.45
		data.encode_s16(i * 2, int(roundf(clampf(s, -0.38, 0.38) * 32767.0)))
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = n
	w.data = data
	return w


static func create_crash_wav() -> AudioStreamWAV:
	var sr: int = 16000
	var n: int = int(sr * 0.24)
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	var lp: float = 0.0
	for i: int in range(n):
		var frac: float = float(i) / float(n)
		var t: float = float(i) / float(sr)
		lp = lerpf(lp, randf_range(-1.0, 1.0), 0.28)
		var s: float = (lp * 0.6 + sin(TAU * 110.0 * t) * 0.4) * exp(-frac * 6.5) * 0.42
		data.encode_s16(i * 2, int(roundf(clampf(s, -0.45, 0.45) * 32767.0)))
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.data = data
	return w


static func create_horn_wav() -> AudioStreamWAV:
	var sr: int = 16000
	var n: int = sr / 2
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	for i: int in range(n):
		var t: float = float(i) / float(sr)
		var s: float = (sin(TAU * 392.0 * t) * 0.5 + sin(TAU * 493.88 * t) * 0.45) * 0.26
		data.encode_s16(i * 2, int(roundf(clampf(s, -0.40, 0.40) * 32767.0)))
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = n
	w.data = data
	return w


static func create_siren_wav() -> AudioStreamWAV:
	var sr: int = 16000
	var n: int = sr
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	var phase: float = 0.0
	for i: int in range(n):
		var frac: float = float(i) / float(n)
		var freq: float = lerpf(640.0, 920.0, 0.5 - 0.5 * cos(TAU * frac))
		phase += TAU * freq / float(sr)
		var s: float = sin(phase) * 0.22
		data.encode_s16(i * 2, int(roundf(clampf(s, -0.35, 0.35) * 32767.0)))
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = n
	w.data = data
	return w
