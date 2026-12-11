# src/gameplay/ThirdPersonCamera.gd
class_name ThirdPersonCamera
extends Node3D

const MIN_SPRING_LEN: float = 2.4
const MAX_SPRING_LEN: float = 11.5
const CAMERA_DIST_PRESETS: Array[float] = [3.6, 5.2, 7.6]
const DRIVE_DIST_PRESETS: Array[float] = [6.4, 8.2, 10.4]

@export var target: Node3D
@export var mouse_sensitivity: float = 0.0028
@export var key_orbit_speed: float = 2.0
@export var follow_smooth: float = 9.0
@export var auto_follow_strength: float = 1.65

var yaw_rad: float = 0.0
var pitch_rad: float = -0.22
var orbit_enabled: bool = true
var chase_mode: bool = false
var look_back: bool = false
var boost_fov_active: bool = false

var _spring_arm: SpringArm3D
var _camera: Camera3D
var _rmb_dragging: bool = false
var _snapped_once: bool = false
var _cur_shoulder_h: float = 1.54
var _bob_phase: float = 0.0
var _idle_mouse_timer: float = 0.0
var _cam_preset_idx: int = 1
var _target_spring_len: float = 5.2
var _cur_spring_len: float = 5.2
var _trauma: float = 0.0
var _shake_time: float = 0.0
var _excluded_target_rid: RID = RID()
var _ray_accum_s: float = 0.05
var _last_ray_origin: Vector3 = Vector3(1e9, 0.0, 1e9)
var _last_ray_yaw: float = 999.0
var _last_ray_pitch: float = 999.0
var _cached_clamped_len: float = 5.2


func add_trauma(amount: float) -> void:
	_trauma = clampf(_trauma + amount, 0.0, 1.0)


func set_nitro_boost(active: bool) -> void:
	boost_fov_active = active


func set_target_node(new_target: Node3D, is_vehicle: bool = false) -> void:
	target = new_target
	chase_mode = is_vehicle
	var presets: Array[float] = DRIVE_DIST_PRESETS if chase_mode else CAMERA_DIST_PRESETS
	_target_spring_len = presets[clampi(_cam_preset_idx, 0, presets.size() - 1)]
	_excluded_target_rid = RID()
	_idle_mouse_timer = 99.0
	if is_vehicle:
		pitch_rad = clampf(pitch_rad, -0.55, -0.14)
	_ensure_children()
	snap_to_target()


func _ready() -> void:
	_ensure_children()
	if _spring_arm != null:
		_spring_arm.spring_length = _target_spring_len


func cycle_camera_distance() -> void:
	var presets: Array[float] = DRIVE_DIST_PRESETS if chase_mode else CAMERA_DIST_PRESETS
	_cam_preset_idx = (_cam_preset_idx + 1) % presets.size()
	_target_spring_len = presets[_cam_preset_idx]


func add_look_delta(dx_px: float, dy_px: float) -> void:
	if not orbit_enabled:
		return
	yaw_rad -= dx_px * mouse_sensitivity
	pitch_rad = clampf(pitch_rad - dy_px * mouse_sensitivity, -1.18, 0.62)
	_idle_mouse_timer = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if not orbit_enabled:
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_rmb_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if not DisplayServer.get_name().to_lower().contains("headless") and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
				Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_target_spring_len = clampf(_target_spring_len - 0.5, MIN_SPRING_LEN, MAX_SPRING_LEN)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_target_spring_len = clampf(_target_spring_len + 0.5, MIN_SPRING_LEN, MAX_SPRING_LEN)
	elif event is InputEventMouseMotion:
		if _rmb_dragging or Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			var mm: InputEventMouseMotion = event as InputEventMouseMotion
			yaw_rad -= mm.relative.x * mouse_sensitivity
			pitch_rad = clampf(pitch_rad - mm.relative.y * mouse_sensitivity, -1.18, 0.62)
			_idle_mouse_timer = 0.0
	elif event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		if ke.pressed and not ke.echo:
			var vp: Viewport = get_viewport() if is_inside_tree() else null
			var focus_ctrl: Control = vp.gui_get_focus_owner() if vp != null else null
			var text_focused: bool = focus_ctrl is LineEdit or focus_ctrl is TextEdit
			if ke.keycode == KEY_ESCAPE and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED and not text_focused:
				Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
			elif ke.keycode == KEY_V and not text_focused:
				cycle_camera_distance()


func _process(delta: float) -> void:
	_ensure_children()
	_idle_mouse_timer += maxf(0.0, delta)

	if orbit_enabled:
		var vp: Viewport = get_viewport() if is_inside_tree() else null
		var focus: Control = vp.gui_get_focus_owner() if vp != null else null
		if not (focus is LineEdit or focus is TextEdit):
			var orbit_x: float = Input.get_action_strength(&"ui_right") - Input.get_action_strength(&"ui_left")
			var orbit_y: float = Input.get_action_strength(&"ui_down") - Input.get_action_strength(&"ui_up")
			if absf(orbit_x) > 0.01:
				yaw_rad -= orbit_x * key_orbit_speed * delta
				_idle_mouse_timer = 0.0
			if absf(orbit_y) > 0.01:
				pitch_rad = clampf(pitch_rad - orbit_y * key_orbit_speed * delta, -1.18, 0.62)
				_idle_mouse_timer = 0.0

	if _spring_arm != null and delta > 0.0:
		_ray_accum_s += delta
		if _ray_accum_s >= 0.05 and (global_position.distance_squared_to(_last_ray_origin) > 0.002 or absf(yaw_rad - _last_ray_yaw) > 0.002 or absf(pitch_rad - _last_ray_pitch) > 0.002 or absf(_target_spring_len - _cached_clamped_len) > 0.05):
			var clamped_len: float = _target_spring_len
			if is_inside_tree():
				var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
				if space != null:
					var eff_yaw: float = yaw_rad + (PI if look_back else 0.0)
					var look_dir: Vector3 = (Basis(Vector3.UP, eff_yaw) * Basis(Vector3.RIGHT, pitch_rad)) * Vector3(0.0, 0.0, 1.0)
					var origin_p: Vector3 = global_position
					var end_p: Vector3 = origin_p + look_dir * _target_spring_len
					var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin_p, end_p)
					q.collision_mask = 1
					if _excluded_target_rid.is_valid():
						q.exclude = [_excluded_target_rid]
					var hit: Dictionary = space.intersect_ray(q)
					if not hit.is_empty():
						var hit_d: float = origin_p.distance_to(hit.position as Vector3) - 0.35
						clamped_len = clampf(hit_d, 1.1, _target_spring_len)
			_ray_accum_s = 0.0
			_last_ray_origin = global_position
			_last_ray_yaw = yaw_rad
			_last_ray_pitch = pitch_rad
			_cached_clamped_len = clamped_len
		var len_rate: float = 22.0 if _cached_clamped_len < _cur_spring_len else 5.2
		_cur_spring_len = lerpf(_cur_spring_len, _cached_clamped_len, clampf(len_rate * delta, 0.0, 1.0))
		_spring_arm.spring_length = _cur_spring_len

	if target != null and is_instance_valid(target):
		# GTA camera auto-follow: fast chase align in cars, gentle assist when running on foot
		if orbit_enabled and delta > 0.0 and not look_back:
			if chase_mode and _idle_mouse_timer > 0.85:
				var v_fwd: Vector3 = -target.global_transform.basis.z
				var v_spd: float = Vector2(v_fwd.x, v_fwd.z).length()
				if v_spd > 0.01:
					var car_yaw: float = atan2(-v_fwd.x, -v_fwd.z)
					var lin_spd: float = 0.0
					if target is RigidBody3D:
						lin_spd = Vector2((target as RigidBody3D).linear_velocity.x, (target as RigidBody3D).linear_velocity.z).length()
					if lin_spd > 1.8:
						yaw_rad = lerp_angle(yaw_rad, car_yaw, clampf(2.6 * delta, 0.0, 1.0))
						pitch_rad = lerpf(pitch_rad, -0.22, clampf(1.8 * delta, 0.0, 1.0))
			elif _idle_mouse_timer > 1.5 and target is PlayerController:
				var pc: PlayerController = target as PlayerController
				var hv: Vector2 = Vector2(pc.velocity.x, pc.velocity.z)
				if hv.length() > 1.8 and Input.get_action_strength(&"move_forward") > 0.25 and Input.get_action_strength(&"move_back") < 0.05:
					var move_yaw: float = atan2(-hv.x, -hv.y)
					var diff: float = angle_difference(yaw_rad, move_yaw)
					if absf(diff) > 0.08 and absf(diff) < 1.15:
						yaw_rad = lerp_angle(yaw_rad, move_yaw, clampf(auto_follow_strength * 0.55 * delta, 0.0, 1.0))

		var desired_pos: Vector3 = _get_target_pivot_pos(delta)
		if not _snapped_once:
			_set_pos(desired_pos)
			_snapped_once = true
		else:
			var cur_p: Vector3 = _get_pos()
			var xz_rate: float = (7.2 if chase_mode else follow_smooth) * delta
			var y_rate: float = 14.0 * delta
			var nx: float = lerpf(cur_p.x, desired_pos.x, clampf(xz_rate, 0.0, 1.0))
			var nz: float = lerpf(cur_p.z, desired_pos.z, clampf(xz_rate, 0.0, 1.0))
			var ny: float = lerpf(cur_p.y, desired_pos.y, clampf(y_rate, 0.0, 1.0))
			_set_pos(Vector3(nx, ny, nz))

		if _camera != null:
			var target_fov: float = 65.0
			if chase_mode and target is RigidBody3D:
				var car_spd: float = (target as RigidBody3D).linear_velocity.length()
				target_fov = clampf(67.0 + car_spd * 0.52, 67.0, 83.0)
				if boost_fov_active:
					target_fov += 11.0
			elif target is PlayerController:
				var pc2: PlayerController = target as PlayerController
				var horiz_speed: float = Vector2(pc2.velocity.x, pc2.velocity.z).length()
				if pc2.state == PlayerController.MoveState.SPRINT and horiz_speed > 4.0:
					target_fov = 74.0
				elif horiz_speed > 2.0:
					target_fov = 68.5
			_camera.fov = lerpf(_camera.fov, target_fov, clampf(8.0 * delta, 0.0, 1.0))
			_shake_time += maxf(0.0, delta)
			if _trauma > 0.001:
				var shake: float = _trauma * _trauma * 0.14
				_camera.h_offset = sin(_shake_time * 47.0) * shake
				_camera.v_offset = cos(_shake_time * 53.0) * shake * 0.75
				_trauma = maxf(0.0, _trauma - delta * 2.2)
			else:
				_camera.h_offset = 0.0
				_camera.v_offset = 0.0

	var view_yaw: float = yaw_rad + (PI if look_back else 0.0)
	rotation = Vector3(pitch_rad, view_yaw, 0.0)


func snap_to_target() -> void:
	_ensure_children()
	if target != null and is_instance_valid(target):
		_set_pos(_get_target_pivot_pos(0.0))
		_snapped_once = true
	rotation = Vector3(pitch_rad, yaw_rad, 0.0)
	_ray_accum_s = 0.05
	_last_ray_origin = Vector3(1e9, 0.0, 1e9)


func set_scripted_angles(p_yaw_rad: float, p_pitch_rad: float, p_dist: float = 4.5) -> void:
	_ensure_children()
	yaw_rad = p_yaw_rad
	pitch_rad = clampf(p_pitch_rad, -1.18, 0.62)
	rotation = Vector3(pitch_rad, yaw_rad, 0.0)
	_target_spring_len = clampf(p_dist, MIN_SPRING_LEN, MAX_SPRING_LEN)
	_cur_spring_len = _target_spring_len
	if _spring_arm != null:
		_spring_arm.spring_length = _target_spring_len


func get_camera() -> Camera3D:
	_ensure_children()
	return _camera


func get_spring_arm() -> SpringArm3D:
	_ensure_children()
	return _spring_arm


func _get_pos() -> Vector3:
	return global_position if is_inside_tree() else position


func _set_pos(p: Vector3) -> void:
	if is_inside_tree():
		global_position = p
	else:
		position = p


func _get_target_pivot_pos(delta: float) -> Vector3:
	if chase_mode and target != null:
		var car_base: Vector3 = target.global_position if target.is_inside_tree() else target.position
		return car_base + Vector3(0.0, 1.78, 0.0)
	var want_h: float = 1.54
	if target.has_method("is_crouching") and bool(target.call("is_crouching")):
		want_h = 1.04
	_cur_shoulder_h = want_h if delta <= 0.0 else lerpf(_cur_shoulder_h, want_h, clampf(10.0 * delta, 0.0, 1.0))

	var dip: float = 0.0
	var bob_off: Vector3 = Vector3.ZERO
	var right_vec: Vector3 = Vector3(cos(yaw_rad), 0.0, -sin(yaw_rad))
	if target is PlayerController:
		var pc: PlayerController = target as PlayerController
		dip = pc.landing_dip * 0.45
		var h_spd: float = Vector2(pc.velocity.x, pc.velocity.z).length()
		if delta > 0.0 and h_spd > 0.6 and pc.state != PlayerController.MoveState.JUMP_AIR:
			_bob_phase += delta * clampf(h_spd * 1.9, 4.0, 13.0)
			var amp: float = clampf(h_spd / PlayerController.SPRINT_SPEED, 0.0, 1.0) * 0.026
			bob_off = right_vec * (cos(_bob_phase) * amp * 0.5) + Vector3.UP * (absf(sin(_bob_phase)) * amp)

	var dist_t: float = clampf((_target_spring_len - 3.4) / 3.8, 0.0, 1.0)
	var shoulder_x: float = lerpf(0.38, 0.16, dist_t)
	var base_pos: Vector3 = target.global_position if target.is_inside_tree() else target.position
	return base_pos + right_vec * shoulder_x + Vector3(0.0, _cur_shoulder_h - dip, 0.0) + bob_off


func _ensure_children() -> void:
	if _spring_arm == null:
		_spring_arm = get_node_or_null("SpringArm3D") as SpringArm3D
	if _spring_arm == null:
		_spring_arm = SpringArm3D.new()
		_spring_arm.name = "SpringArm3D"
		_spring_arm.spring_length = _target_spring_len
		_spring_arm.collision_mask = 1
		var cam_shape: SphereShape3D = SphereShape3D.new()
		cam_shape.radius = 0.25
		_spring_arm.shape = cam_shape
		_spring_arm.margin = 0.05
		add_child(_spring_arm)

	if _spring_arm != null and target != null and is_instance_valid(target) and target is PhysicsBody3D and target.is_inside_tree():
		var body_rid: RID = (target as PhysicsBody3D).get_rid()
		if _excluded_target_rid != body_rid:
			_spring_arm.add_excluded_object(body_rid)
			_excluded_target_rid = body_rid

	if _camera == null:
		_camera = _spring_arm.get_node_or_null("Camera3D") as Camera3D
	if _camera == null:
		_camera = Camera3D.new()
		_camera.name = "Camera3D"
		_camera.fov = 65.0
		_camera.near = 0.2
		_camera.far = 360.0
		_spring_arm.add_child(_camera)
