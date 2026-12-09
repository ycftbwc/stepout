class_name ThirdPersonCamera
extends Node3D

@export var target: Node3D
@export var mouse_sensitivity: float = 0.003
@export var key_orbit_speed: float = 2.0
@export var follow_smooth: float = 12.0

var yaw_rad: float = 0.0
var pitch_rad: float = -0.25

var _spring_arm: SpringArm3D
var _camera: Camera3D


func _ready() -> void:
	_ensure_children()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		yaw_rad -= mm.relative.x * mouse_sensitivity
		pitch_rad = clampf(pitch_rad - mm.relative.y * mouse_sensitivity, -1.2, 0.65)


func _process(delta: float) -> void:
	_ensure_children()

	var orbit_x: float = Input.get_action_strength(&"ui_right") - Input.get_action_strength(&"ui_left")
	var orbit_y: float = Input.get_action_strength(&"ui_down") - Input.get_action_strength(&"ui_up")
	if absf(orbit_x) > 0.01:
		yaw_rad -= orbit_x * key_orbit_speed * delta
	if absf(orbit_y) > 0.01:
		pitch_rad = clampf(pitch_rad - orbit_y * key_orbit_speed * delta, -1.2, 0.65)

	if target != null:
		var shoulder_h: float = 1.55
		if target.has_method("is_crouching") and bool(target.call("is_crouching")):
			shoulder_h = 1.05
		var desired_pos: Vector3 = target.global_position + Vector3(0.0, shoulder_h, 0.0)
		global_position = global_position.lerp(desired_pos, clampf(follow_smooth * delta, 0.0, 1.0))

	rotation = Vector3(pitch_rad, yaw_rad, 0.0)


func set_scripted_angles(p_yaw_rad: float, p_pitch_rad: float, p_dist: float = 4.5) -> void:
	_ensure_children()
	yaw_rad = p_yaw_rad
	pitch_rad = clampf(p_pitch_rad, -1.2, 0.65)
	rotation = Vector3(pitch_rad, yaw_rad, 0.0)
	if _spring_arm != null:
		_spring_arm.spring_length = p_dist


func get_camera() -> Camera3D:
	_ensure_children()
	return _camera


func get_spring_arm() -> SpringArm3D:
	_ensure_children()
	return _spring_arm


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
		_camera.far = 600.0
		_spring_arm.add_child(_camera)
