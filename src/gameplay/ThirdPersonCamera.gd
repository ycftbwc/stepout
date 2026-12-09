class_name ThirdPersonCamera
extends Node3D

const MIN_SPRING_LEN: float = 2.6
const MAX_SPRING_LEN: float = 9.5

@export var target: Node3D
@export var mouse_sensitivity: float = 0.003
@export var key_orbit_speed: float = 2.0
@export var follow_smooth: float = 12.0

var yaw_rad: float = 0.0
var pitch_rad: float = -0.25
var orbit_enabled: bool = true

var _spring_arm: SpringArm3D
var _camera: Camera3D
var _rmb_dragging: bool = false
var _snapped_once: bool = false
var _cur_shoulder_h: float = 1.55
var _bob_phase: float = 0.0


func _ready() -> void:
	_ensure_children()


func _unhandled_input(event: InputEvent) -> void:
	if not orbit_enabled:
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_rmb_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_ensure_children()
			if _spring_arm != null:
				_spring_arm.spring_length = clampf(_spring_arm.spring_length - 0.5, MIN_SPRING_LEN, MAX_SPRING_LEN)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_ensure_children()
			if _spring_arm != null:
				_spring_arm.spring_length = clampf(_spring_arm.spring_length + 0.5, MIN_SPRING_LEN, MAX_SPRING_LEN)
	elif event is InputEventMouseMotion:
		if _rmb_dragging or Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			var mm: InputEventMouseMotion = event as InputEventMouseMotion
			yaw_rad -= mm.relative.x * mouse_sensitivity
			pitch_rad = clampf(pitch_rad - mm.relative.y * mouse_sensitivity, -1.2, 0.65)


func _process(delta: float) -> void:
	_ensure_children()

	if orbit_enabled:
		var orbit_x: float = Input.get_action_strength(&"ui_right") - Input.get_action_strength(&"ui_left")
		var orbit_y: float = Input.get_action_strength(&"ui_down") - Input.get_action_strength(&"ui_up")
		if absf(orbit_x) > 0.01:
			yaw_rad -= orbit_x * key_orbit_speed * delta
		if absf(orbit_y) > 0.01:
			pitch_rad = clampf(pitch_rad - orbit_y * key_orbit_speed * delta, -1.2, 0.65)

	if target != null and is_instance_valid(target):
		var desired_pos: Vector3 = _get_target_pivot_pos(delta)
		if not _snapped_once:
			_set_pos(desired_pos)
			_snapped_once = true
		else:
			_set_pos(_get_pos().lerp(desired_pos, clampf(follow_smooth * delta, 0.0, 1.0)))

		# Dynamic sprint FOV kick
		if _camera != null:
			var target_fov: float = 65.0
			if target is PlayerController:
				var pc: PlayerController = target as PlayerController
				var horiz_speed: float = Vector2(pc.velocity.x, pc.velocity.z).length()
				if pc.state == PlayerController.MoveState.SPRINT and horiz_speed > 4.0:
					target_fov = 73.0
				elif horiz_speed > 2.2:
					target_fov = 67.5
			_camera.fov = lerpf(_camera.fov, target_fov, clampf(8.0 * delta, 0.0, 1.0))

	rotation = Vector3(pitch_rad, yaw_rad, 0.0)


func snap_to_target() -> void:
	_ensure_children()
	if target != null and is_instance_valid(target):
		_set_pos(_get_target_pivot_pos(0.0))
		_snapped_once = true
	rotation = Vector3(pitch_rad, yaw_rad, 0.0)


func set_scripted_angles(p_yaw_rad: float, p_pitch_rad: float, p_dist: float = 4.5) -> void:
	_ensure_children()
	yaw_rad = p_yaw_rad
	pitch_rad = clampf(p_pitch_rad, -1.2, 0.65)
	rotation = Vector3(pitch_rad, yaw_rad, 0.0)
	if _spring_arm != null:
		_spring_arm.spring_length = clampf(p_dist, MIN_SPRING_LEN, MAX_SPRING_LEN)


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
	var want_h: float = 1.55
	if target.has_method("is_crouching") and bool(target.call("is_crouching")):
		want_h = 1.05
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
			var amp: float = clampf(h_spd / PlayerController.SPRINT_SPEED, 0.0, 1.0) * 0.032
			bob_off = right_vec * (cos(_bob_phase) * amp * 0.6) + Vector3.UP * (absf(sin(_bob_phase)) * amp)

	var base_pos: Vector3 = target.global_position if target.is_inside_tree() else target.position
	return base_pos + right_vec * 0.34 + Vector3(0.0, _cur_shoulder_h - dip, 0.0) + bob_off


func _ensure_children() -> void:
	if _spring_arm == null:
		_spring_arm = get_node_or_null("SpringArm3D") as SpringArm3D
	if _spring_arm == null:
		_spring_arm = SpringArm3D.new()
		_spring_arm.name = "SpringArm3D"
		_spring_arm.spring_length = 4.5
		_spring_arm.collision_mask = 1
		add_child(_spring_arm)

	if _camera == null:
		_camera = _spring_arm.get_node_or_null("Camera3D") as Camera3D
	if _camera == null:
		_camera = Camera3D.new()
		_camera.name = "Camera3D"
		_camera.fov = 65.0
		_camera.far = 650.0
		_spring_arm.add_child(_camera)
