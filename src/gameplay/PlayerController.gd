# src/gameplay/PlayerController.gd
class_name PlayerController
extends CharacterBody3D

enum MoveState {
	IDLE,
	WALK,
	RUN,
	SPRINT,
	JUMP_AIR,
	CROUCH,
	VAULT_CLIMB,
	SWIM,
	STUMBLE_RAGDOLL,
}

const WALK_SPEED: float = 2.4
const RUN_SPEED: float = 4.6
const SPRINT_SPEED: float = 6.8
const CROUCH_SPEED: float = 2.0
const SWIM_SPEED: float = 2.6
const JUMP_VEL: float = 6.2
const HARD_FALL_SPEED: float = 12.0
const GRAVITY: float = 18.0

const STAND_HEIGHT: float = 1.75
const CROUCH_HEIGHT: float = 1.1
const CAPSULE_RADIUS: float = 0.35

@export var max_stamina: float = 100.0
@export var water_level_m: float = -0.5
@export var water_enabled: bool = false
@export var camera_yaw_rad: float = 0.0

var state: MoveState = MoveState.IDLE
var stamina: float = 100.0
var exhausted: bool = false
var floor_safety_y: float = -9999.0
var physics_frozen: bool = false
var landing_dip: float = 0.0

var _collision_shape: CollisionShape3D
var _capsule: CapsuleShape3D
var _visual_root: Node3D
var _blob_shadow: MeshInstance3D
var _footstep_player: AudioStreamPlayer

# Articulated rig pivots
var _hips_pivot: Node3D
var _torso_pivot: Node3D
var _head_pivot: Node3D
var _arm_l_pivot: Node3D
var _forearm_l_pivot: Node3D
var _arm_r_pivot: Node3D
var _forearm_r_pivot: Node3D
var _thigh_l_pivot: Node3D
var _shin_l_pivot: Node3D
var _foot_l_pivot: Node3D
var _thigh_r_pivot: Node3D
var _shin_r_pivot: Node3D
var _foot_r_pivot: Node3D

var _anim_time: float = 0.0
var _stride_phase: float = 0.0
var _prev_stride_sin: float = 0.0
var _land_squash: float = 0.0
var _prev_facing_yaw: float = 0.0
var _turn_bank: float = 0.0

var _stumble_timer: float = 0.0
var _vault_timer: float = 0.0
var _vault_target_pos: Vector3 = Vector3.ZERO
var _last_air_vy: float = 0.0
var _was_on_floor: bool = true

var _use_scripted_input: bool = false
var _scripted_move: Vector2 = Vector2.ZERO
var _scripted_sprint: bool = false
var _scripted_jump: bool = false
var _scripted_crouch: bool = false


func _get_pos() -> Vector3:
	return global_position if is_inside_tree() else position


func _set_pos(p: Vector3) -> void:
	if is_inside_tree():
		global_position = p
	else:
		position = p


func _ready() -> void:
	stamina = max_stamina
	_ensure_children()


func _process(delta: float) -> void:
	_animate_rig(delta)


func _physics_process(delta: float) -> void:
	if physics_frozen:
		velocity = Vector3.ZERO
		return
	step_movement(delta, camera_yaw_rad)
	if is_inside_tree() and floor_safety_y > -9000.0 and position.y < floor_safety_y - 1.5:
		position.y = floor_safety_y + 0.15
		velocity.y = maxf(0.0, velocity.y)


func set_scripted_input(move_vec: Vector2, sprint: bool, jump: bool, crouch: bool) -> void:
	_use_scripted_input = true
	_scripted_move = move_vec
	_scripted_sprint = sprint
	_scripted_jump = jump
	_scripted_crouch = crouch


func clear_scripted_input() -> void:
	_use_scripted_input = false
	_scripted_move = Vector2.ZERO
	_scripted_sprint = false
	_scripted_jump = false
	_scripted_crouch = false


func is_crouching() -> bool:
	return state == MoveState.CROUCH


func get_current_height_m() -> float:
	return _capsule.height if _capsule != null else STAND_HEIGHT


func trigger_hard_fall_landing(down_speed_mps: float) -> void:
	if down_speed_mps > HARD_FALL_SPEED:
		state = MoveState.STUMBLE_RAGDOLL
		_stumble_timer = 1.2
		velocity = Vector3.ZERO


func step_movement(delta: float, p_camera_yaw_rad: float = 0.0) -> void:
	if delta <= 0.0:
		return
	_ensure_children()

	var move_input: Vector2 = Vector2.ZERO
	var want_sprint: bool = false
	var want_jump: bool = false
	var want_crouch: bool = false

	if _use_scripted_input:
		move_input = _scripted_move
		want_sprint = _scripted_sprint
		want_jump = _scripted_jump
		want_crouch = _scripted_crouch
	else:
		var ix: float = Input.get_action_strength(&"move_right") - Input.get_action_strength(&"move_left")
		var iy: float = Input.get_action_strength(&"move_back") - Input.get_action_strength(&"move_forward")
		move_input = Vector2(ix, iy)
		want_sprint = Input.is_action_pressed(&"sprint")
		want_jump = Input.is_action_just_pressed(&"jump")
		want_crouch = Input.is_action_pressed(&"crouch")

	if move_input.length() > 1.0:
		move_input = move_input.normalized()

	# Stumble / Ragdoll recovery
	if state == MoveState.STUMBLE_RAGDOLL:
		_stumble_timer -= delta
		velocity.x = move_toward(velocity.x, 0.0, 12.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 12.0 * delta)
		velocity.y -= GRAVITY * delta
		_apply_motion(delta)
		if _stumble_timer <= 0.0:
			state = MoveState.IDLE
		return

	# Vault / Climb interpolation
	if state == MoveState.VAULT_CLIMB:
		_vault_timer -= delta
		_set_pos(_get_pos().lerp(_vault_target_pos, clampf(delta * 10.0, 0.0, 1.0)))
		velocity = Vector3.ZERO
		if _vault_timer <= 0.0:
			_set_pos(_vault_target_pos)
			state = MoveState.IDLE
		return

	# Water / Swim check
	if water_enabled and _get_pos().y <= water_level_m:
		state = MoveState.SWIM
		var swim_dir: Vector3 = _camera_relative_dir(move_input, p_camera_yaw_rad)
		velocity.x = swim_dir.x * SWIM_SPEED
		velocity.z = swim_dir.z * SWIM_SPEED
		var depth: float = water_level_m - _get_pos().y
		velocity.y = clampf(depth * 6.0, -2.0, 3.0)
		if want_jump and depth < 0.25:
			velocity.y = JUMP_VEL * 0.75
		_update_stamina(false, delta)
		_apply_motion(delta)
		_update_facing(swim_dir, delta)
		return

	var on_floor_now: bool = is_on_floor() if is_inside_tree() else (_get_pos().y <= 0.001 and velocity.y <= 0.0)

	# Hard-fall stumble detection & soft landing squash
	if on_floor_now and not _was_on_floor:
		if -_last_air_vy > HARD_FALL_SPEED:
			state = MoveState.STUMBLE_RAGDOLL
			_stumble_timer = 1.2
			velocity = Vector3.ZERO
			_was_on_floor = true
			return
		_land_squash = clampf(-_last_air_vy / 10.0, 0.08, 0.28)
		landing_dip = _land_squash

	# Stamina update
	var can_sprint: bool = (not exhausted) and want_sprint and move_input.length() > 0.1 and not want_crouch and on_floor_now
	_update_stamina(can_sprint, delta)
	var sprinting: bool = can_sprint and not exhausted

	# Crouch capsule height
	var target_h: float = CROUCH_HEIGHT if (want_crouch and on_floor_now) else STAND_HEIGHT
	if _capsule != null and _collision_shape != null:
		_capsule.height = move_toward(_capsule.height, target_h, 4.0 * delta)
		_collision_shape.position.y = _capsule.height * 0.5

	# Horizontal movement
	var move_dir: Vector3 = _camera_relative_dir(move_input, p_camera_yaw_rad)
	var target_speed: float = 0.0
	if move_input.length() > 0.05:
		if want_crouch and on_floor_now:
			target_speed = CROUCH_SPEED
		elif sprinting:
			target_speed = SPRINT_SPEED
		elif move_input.length() > 0.6:
			target_speed = RUN_SPEED
		else:
			target_speed = WALK_SPEED

	var accel: float = 18.0 if on_floor_now else 6.0
	velocity.x = move_toward(velocity.x, move_dir.x * target_speed, accel * delta)
	velocity.z = move_toward(velocity.z, move_dir.z * target_speed, accel * delta)

	# Vertical & Jump / Vault
	if on_floor_now:
		if want_jump:
			if try_vault_or_climb():
				_was_on_floor = false
				return
			velocity.y = JUMP_VEL
			on_floor_now = false
		else:
			velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
		if want_jump and try_vault_or_climb():
			_was_on_floor = false
			return

	_last_air_vy = velocity.y
	_was_on_floor = on_floor_now

	# State classification
	if not on_floor_now:
		state = MoveState.JUMP_AIR
	elif want_crouch:
		state = MoveState.CROUCH
	elif move_input.length() <= 0.05:
		state = MoveState.IDLE
	elif sprinting:
		state = MoveState.SPRINT
	elif target_speed >= RUN_SPEED - 0.1:
		state = MoveState.RUN
	else:
		state = MoveState.WALK

	_apply_motion(delta)
	_update_facing(move_dir, delta)


func try_vault_or_climb() -> bool:
	if not is_inside_tree():
		return false
	var world: World3D = get_world_3d()
	if world == null:
		return false
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	if space == null:
		return false

	var forward: Vector3 = -global_transform.basis.z
	if _visual_root != null:
		forward = -_visual_root.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.001:
		forward = Vector3.FORWARD
	forward = forward.normalized()

	var low_origin: Vector3 = global_position + Vector3(0.0, 0.75, 0.0)
	var low_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(low_origin, low_origin + forward * 0.9)
	low_query.exclude = [get_rid()]
	var low_hit: Dictionary = space.intersect_ray(low_query)
	if low_hit.is_empty():
		return false

	var high_origin: Vector3 = global_position + Vector3(0.0, 1.65, 0.0)
	var high_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(high_origin, high_origin + forward * 1.0)
	high_query.exclude = [get_rid()]
	var high_hit: Dictionary = space.intersect_ray(high_query)
	if not high_hit.is_empty():
		return false

	_vault_target_pos = global_position + forward * 0.85 + Vector3(0.0, 1.15, 0.0)
	_vault_timer = 0.25
	state = MoveState.VAULT_CLIMB
	return true


func _update_stamina(is_sprinting: bool, delta: float) -> void:
	if is_sprinting:
		stamina = maxf(0.0, stamina - 24.0 * delta)
		if stamina <= 0.0:
			exhausted = true
	else:
		stamina = minf(max_stamina, stamina + 18.0 * delta)
		if exhausted and stamina >= 20.0:
			exhausted = false


func _apply_motion(delta: float) -> void:
	if is_inside_tree():
		move_and_slide()
	else:
		position += velocity * delta
		if position.y < 0.0 and not water_enabled:
			position.y = 0.0
			velocity.y = 0.0


func _camera_relative_dir(move_input: Vector2, p_camera_yaw_rad: float) -> Vector3:
	if move_input.length_squared() < 0.0001:
		return Vector3.ZERO
	var raw: Vector3 = Vector3(move_input.x, 0.0, move_input.y)
	return raw.rotated(Vector3.UP, p_camera_yaw_rad).normalized()


func _update_facing(move_dir: Vector3, delta: float) -> void:
	if _visual_root == null or move_dir.length_squared() < 0.001:
		return
	var target_yaw: float = atan2(-move_dir.x, -move_dir.z)
	_visual_root.rotation.y = lerp_angle(_visual_root.rotation.y, target_yaw, clampf(12.0 * delta, 0.0, 1.0))


func _animate_rig(delta: float) -> void:
	if _hips_pivot == null or delta <= 0.0:
		return

	_anim_time += delta
	_land_squash = move_toward(_land_squash, 0.0, 1.8 * delta)
	landing_dip = _land_squash

	var yaw_vel: float = angle_difference(_prev_facing_yaw, _visual_root.rotation.y) / maxf(delta, 0.001)
	_prev_facing_yaw = _visual_root.rotation.y

	var horiz_speed: float = Vector2(velocity.x, velocity.z).length()
	var blend: float = clampf(delta * 14.0, 0.0, 1.0)

	_turn_bank = lerpf(_turn_bank, clampf(-yaw_vel * 0.045, -0.18, 0.18), blend)
	_visual_root.rotation.z = _turn_bank
	if _blob_shadow != null:
		var shadow_s: float = 0.55 if state == MoveState.JUMP_AIR else 1.0
		_blob_shadow.scale = _blob_shadow.scale.lerp(Vector3(shadow_s, shadow_s, shadow_s), blend)

	var target_hips_x: float = 0.0
	var target_hips_y: float = 0.86 - _land_squash * 0.55
	var target_hips_yaw: float = 0.0
	var target_hips_pitch: float = 0.0
	var target_hips_roll: float = 0.0
	var target_torso_pitch: float = 0.0
	var target_torso_yaw: float = 0.0
	var target_head_pitch: float = 0.0
	var head_yaw_diff: float = clampf(angle_difference(_visual_root.rotation.y, camera_yaw_rad), -0.7, 0.7)
	var target_head_yaw: float = head_yaw_diff * 0.5

	var target_thigh_l: float = 0.0
	var target_shin_l: float = 0.0
	var target_foot_l: float = 0.0
	var target_thigh_r: float = 0.0
	var target_shin_r: float = 0.0
	var target_foot_r: float = 0.0

	var target_arm_l_x: float = 0.0
	var target_arm_l_z: float = 0.06
	var target_forearm_l: float = -0.15
	var target_arm_r_x: float = 0.0
	var target_arm_r_z: float = -0.06
	var target_forearm_r: float = -0.15

	match state:
		MoveState.IDLE:
			var breath: float = sin(_anim_time * 2.2)
			target_hips_y = 0.86 + breath * 0.012 - _land_squash * 0.55
			target_torso_pitch = breath * 0.025
			target_arm_l_x = sin(_anim_time * 1.4) * 0.03
			target_arm_r_x = -sin(_anim_time * 1.4) * 0.03
			target_forearm_l = -0.18
			target_forearm_r = -0.18

		MoveState.WALK, MoveState.RUN, MoveState.SPRINT:
			var speed_norm: float = clampf(horiz_speed / SPRINT_SPEED, 0.15, 1.0)
			var freq: float = lerpf(5.5, 11.5, speed_norm)
			_stride_phase += delta * freq
			var s: float = sin(_stride_phase)
			var c: float = cos(_stride_phase)
			var swing: float = lerpf(0.45, 0.85, speed_norm)

			# Trigger synthesized footstep on stride zero-crossing
			if is_inside_tree() and ((_prev_stride_sin < 0.0 and s >= 0.0) or (_prev_stride_sin > 0.0 and s <= 0.0)):
				_play_footstep()
			_prev_stride_sin = s

			# Biomechanical gait: lowest at split (s = +-1), highest at mid-stance pass (s = 0)
			target_hips_y = 0.86 + (1.0 - absf(s)) * lerpf(0.025, 0.065, speed_norm) - _land_squash * 0.55
			target_hips_x = -s * 0.035 * speed_norm
			target_hips_yaw = s * 0.14 * speed_norm
			target_torso_pitch = lerpf(0.08, 0.24, speed_norm)
			target_torso_yaw = -s * lerpf(0.06, 0.16, speed_norm)

			target_thigh_l = s * swing
			target_thigh_r = -s * swing
			target_shin_l = clampf(-c * lerpf(0.45, 0.95, speed_norm), 0.05, 0.95)
			target_shin_r = clampf(c * lerpf(0.45, 0.95, speed_norm), 0.05, 0.95)
			# Dynamic ankle plantarflexion / dorsiflexion
			target_foot_l = clampf(-s * 0.35 + maxf(0.0, -c) * 0.25, -0.45, 0.45)
			target_foot_r = clampf(s * 0.35 + maxf(0.0, c) * 0.25, -0.45, 0.45)

			target_arm_l_x = -s * swing * 0.85
			target_arm_r_x = s * swing * 0.85
			target_forearm_l = -lerpf(0.25, 0.85, speed_norm) + maxf(0.0, s) * 0.2
			target_forearm_r = -lerpf(0.25, 0.85, speed_norm) + maxf(0.0, -s) * 0.2

		MoveState.CROUCH:
			var c_move: float = clampf(horiz_speed / CROUCH_SPEED, 0.0, 1.0)
			_stride_phase += delta * (5.0 * c_move)
			var cs: float = sin(_stride_phase) * c_move
			target_hips_y = 0.51 + (1.0 - absf(cs)) * 0.02 - _land_squash * 0.35
			target_torso_pitch = 0.36
			target_head_pitch = -0.22
			target_thigh_l = 0.75 + cs * 0.35
			target_thigh_r = 0.75 - cs * 0.35
			target_shin_l = 1.15
			target_shin_r = 1.15
			target_foot_l = -0.35
			target_foot_r = -0.35
			target_arm_l_x = -0.25 - cs * 0.25
			target_arm_r_x = -0.25 + cs * 0.25
			target_forearm_l = -0.55
			target_forearm_r = -0.55

		MoveState.JUMP_AIR:
			target_hips_y = 0.82
			target_torso_pitch = 0.12
			target_thigh_l = 0.55
			target_shin_l = 0.85
			target_foot_l = -0.25
			target_thigh_r = 0.25
			target_shin_r = 0.55
			target_foot_r = -0.30
			target_arm_l_x = 0.45
			target_arm_l_z = 0.35
			target_arm_r_x = 0.45
			target_arm_r_z = -0.35
			target_forearm_l = -0.45
			target_forearm_r = -0.45

		MoveState.VAULT_CLIMB:
			target_hips_y = 0.78
			target_torso_pitch = 0.35
			target_thigh_l = 0.85
			target_shin_l = 0.95
			target_thigh_r = -0.20
			target_shin_r = 0.30
			target_arm_l_x = 1.15
			target_arm_r_x = 1.15
			target_forearm_l = -0.35
			target_forearm_r = -0.35

		MoveState.SWIM:
			_stride_phase += delta * 6.5
			var sw: float = sin(_stride_phase)
			target_hips_y = 0.70
			target_hips_pitch = 1.15
			target_head_pitch = -0.85
			target_head_yaw = 0.0
			target_thigh_l = sw * 0.35
			target_thigh_r = -sw * 0.35
			target_shin_l = 0.25
			target_shin_r = 0.25
			target_foot_l = -0.35
			target_foot_r = -0.35
			target_arm_l_x = 0.8 + sw * 0.75
			target_arm_r_x = 0.8 - sw * 0.75
			target_arm_l_z = 0.25
			target_arm_r_z = -0.25
			target_forearm_l = -0.3
			target_forearm_r = -0.3

		MoveState.STUMBLE_RAGDOLL:
			target_hips_y = 0.55
			target_hips_pitch = 0.55
			target_hips_roll = 0.28
			target_torso_pitch = 0.45
			target_thigh_l = 0.35
			target_shin_l = 0.75
			target_thigh_r = -0.25
			target_shin_r = 0.45
			target_arm_l_x = 0.65
			target_arm_l_z = 0.45
			target_arm_r_x = -0.35
			target_arm_r_z = -0.40

	_hips_pivot.position.x = lerpf(_hips_pivot.position.x, target_hips_x, blend)
	_hips_pivot.position.y = lerpf(_hips_pivot.position.y, target_hips_y, blend)
	_hips_pivot.rotation.x = lerpf(_hips_pivot.rotation.x, target_hips_pitch, blend)
	_hips_pivot.rotation.y = lerpf(_hips_pivot.rotation.y, target_hips_yaw, blend)
	_hips_pivot.rotation.z = lerpf(_hips_pivot.rotation.z, target_hips_roll, blend)

	_torso_pivot.rotation.x = lerpf(_torso_pivot.rotation.x, target_torso_pitch, blend)
	_torso_pivot.rotation.y = lerpf(_torso_pivot.rotation.y, target_torso_yaw, blend)
	_head_pivot.rotation.x = lerpf(_head_pivot.rotation.x, target_head_pitch, blend)
	_head_pivot.rotation.y = lerpf(_head_pivot.rotation.y, target_head_yaw, blend * 0.5)

	_thigh_l_pivot.rotation.x = lerpf(_thigh_l_pivot.rotation.x, target_thigh_l, blend)
	_shin_l_pivot.rotation.x = lerpf(_shin_l_pivot.rotation.x, target_shin_l, blend)
	_foot_l_pivot.rotation.x = lerpf(_foot_l_pivot.rotation.x, target_foot_l, blend)
	_thigh_r_pivot.rotation.x = lerpf(_thigh_r_pivot.rotation.x, target_thigh_r, blend)
	_shin_r_pivot.rotation.x = lerpf(_shin_r_pivot.rotation.x, target_shin_r, blend)
	_foot_r_pivot.rotation.x = lerpf(_foot_r_pivot.rotation.x, target_foot_r, blend)

	_arm_l_pivot.rotation.x = lerpf(_arm_l_pivot.rotation.x, target_arm_l_x, blend)
	_arm_l_pivot.rotation.z = lerpf(_arm_l_pivot.rotation.z, target_arm_l_z, blend)
	_forearm_l_pivot.rotation.x = lerpf(_forearm_l_pivot.rotation.x, target_forearm_l, blend)
	_arm_r_pivot.rotation.x = lerpf(_arm_r_pivot.rotation.x, target_arm_r_x, blend)
	_arm_r_pivot.rotation.z = lerpf(_arm_r_pivot.rotation.z, target_arm_r_z, blend)
	_forearm_r_pivot.rotation.x = lerpf(_forearm_r_pivot.rotation.x, target_forearm_r, blend)


func _play_footstep() -> void:
	if _footstep_player == null or _footstep_player.stream == null:
		return
	_footstep_player.pitch_scale = randf_range(0.90, 1.12)
	_footstep_player.play()


func _ensure_children() -> void:
	if _collision_shape == null:
		_collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if _collision_shape == null:
		_collision_shape = CollisionShape3D.new()
		_collision_shape.name = "CollisionShape3D"
		_capsule = CapsuleShape3D.new()
		_capsule.radius = CAPSULE_RADIUS
		_capsule.height = STAND_HEIGHT
		_collision_shape.shape = _capsule
		_collision_shape.position = Vector3(0.0, STAND_HEIGHT * 0.5, 0.0)
		add_child(_collision_shape)
	elif _collision_shape.shape is CapsuleShape3D:
		_capsule = _collision_shape.shape as CapsuleShape3D

	if _visual_root == null:
		_visual_root = get_node_or_null("VisualRoot") as Node3D
	if _visual_root == null:
		_build_articulated_rig()

	if _blob_shadow == null:
		_blob_shadow = get_node_or_null("BlobShadow") as MeshInstance3D
	if _blob_shadow == null:
		_blob_shadow = MeshInstance3D.new()
		_blob_shadow.name = "BlobShadow"
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(1.0, 1.0)
		_blob_shadow.mesh = quad
		_blob_shadow.rotation_degrees.x = -90.0
		_blob_shadow.position = Vector3(0.0, 0.03, 0.0)
		var shadow_mat: StandardMaterial3D = StandardMaterial3D.new()
		if ResourceLoader.exists("res://assets/atlases/fx_blob_shadow.png"):
			shadow_mat.albedo_texture = ResourceLoader.load("res://assets/atlases/fx_blob_shadow.png") as Texture2D
			shadow_mat.albedo_color = Color.WHITE
		else:
			shadow_mat.albedo_color = Color(0.08, 0.09, 0.11, 0.45)
		shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_blob_shadow.material_override = shadow_mat
		add_child(_blob_shadow)

	if _footstep_player == null:
		_footstep_player = get_node_or_null("FootstepPlayer") as AudioStreamPlayer
	if _footstep_player == null:
		_footstep_player = AudioStreamPlayer.new()
		_footstep_player.name = "FootstepPlayer"
		_footstep_player.max_polyphony = 2
		_footstep_player.volume_db = -14.0
		_footstep_player.stream = _create_footstep_wav()
		add_child(_footstep_player)


static func _create_footstep_wav() -> AudioStreamWAV:
	var sample_rate: int = 22050
	var num_samples: int = int(sample_rate * 0.045) # 45ms
	var data: PackedByteArray = PackedByteArray()
	data.resize(num_samples)
	var lp: float = 0.0
	for i: int in range(num_samples):
		var t: float = float(i) / float(num_samples)
		var env: float = exp(-t * 9.5)
		var noise: float = randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.32)
		var sample_f: float = clampf(lp * env * 0.9, -1.0, 1.0)
		data[i] = int(roundf((sample_f * 0.5 + 0.5) * 255.0))
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	wav.data = data
	return wav


func _build_articulated_rig() -> void:
	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	var jacket_mat: StandardMaterial3D = _make_mat("#2F4663", 0.72)
	var shirt_mat: StandardMaterial3D = _make_mat("#E6E2DC", 0.85)
	var trouser_mat: StandardMaterial3D = _make_mat("#364152", 0.80)
	var sneaker_mat: StandardMaterial3D = _make_mat("#D8D6D0", 0.65)
	var sole_mat: StandardMaterial3D = _make_mat("#26292E", 0.90)
	var skin_mat: StandardMaterial3D = _make_mat("#D4B499", 0.70)
	var hair_mat: StandardMaterial3D = _make_mat("#2E2723", 0.82)
	var pack_mat: StandardMaterial3D = _make_mat("#624C3C", 0.82)
	var eye_mat: StandardMaterial3D = _make_mat("#1C1E22", 0.35)

	# 1. Hips / Pelvis
	_hips_pivot = Node3D.new()
	_hips_pivot.name = "HipsPivot"
	_hips_pivot.position = Vector3(0.0, 0.86, 0.0)
	_visual_root.add_child(_hips_pivot)
	_add_capsule_part(_hips_pivot, "Pelvis", 0.145, 0.24, Vector3(0.0, 0.02, 0.0), Vector3(1.15, 1.0, 0.78), trouser_mat)

	# 2. Torso + Jacket + Collar + Backpack
	_torso_pivot = Node3D.new()
	_torso_pivot.name = "TorsoPivot"
	_torso_pivot.position = Vector3(0.0, 0.08, 0.0)
	_hips_pivot.add_child(_torso_pivot)
	_add_capsule_part(_torso_pivot, "JacketTorso", 0.175, 0.48, Vector3(0.0, 0.22, 0.0), Vector3(1.12, 1.0, 0.72), jacket_mat)
	_add_capsule_part(_torso_pivot, "UndershirtCollar", 0.095, 0.16, Vector3(0.0, 0.42, -0.02), Vector3(1.0, 1.0, 0.85), shirt_mat)
	_add_capsule_part(_torso_pivot, "CourierPack", 0.125, 0.34, Vector3(0.0, 0.24, 0.14), Vector3(1.15, 1.0, 0.65), pack_mat)

	# 3. Neck + Head + Hair + Eyes/Brow facing -Z
	_head_pivot = Node3D.new()
	_head_pivot.name = "HeadPivot"
	_head_pivot.position = Vector3(0.0, 0.47, 0.0)
	_torso_pivot.add_child(_head_pivot)
	_add_capsule_part(_head_pivot, "Neck", 0.055, 0.14, Vector3(0.0, 0.05, 0.0), Vector3.ONE, skin_mat)
	_add_sphere_part(_head_pivot, "Head", 0.115, Vector3(0.0, 0.18, 0.0), Vector3(0.95, 1.08, 1.02), skin_mat)
	_add_sphere_part(_head_pivot, "HairCap", 0.120, Vector3(0.0, 0.21, 0.015), Vector3(1.0, 1.02, 1.05), hair_mat)
	_add_capsule_part(_head_pivot, "BrowVisor", 0.022, 0.13, Vector3(0.0, 0.19, -0.105), Vector3(1.0, 0.65, 0.55), eye_mat, Vector3(0.0, 0.0, PI * 0.5))

	# 4. Left Arm + Forearm
	_arm_l_pivot = Node3D.new()
	_arm_l_pivot.name = "ArmLPivot"
	_arm_l_pivot.position = Vector3(-0.22, 0.40, 0.0)
	_torso_pivot.add_child(_arm_l_pivot)
	_add_capsule_part(_arm_l_pivot, "UpperArmL", 0.062, 0.28, Vector3(0.0, -0.12, 0.0), Vector3.ONE, jacket_mat)

	_forearm_l_pivot = Node3D.new()
	_forearm_l_pivot.name = "ForearmLPivot"
	_forearm_l_pivot.position = Vector3(0.0, -0.24, 0.0)
	_arm_l_pivot.add_child(_forearm_l_pivot)
	_add_capsule_part(_forearm_l_pivot, "ForearmL", 0.052, 0.26, Vector3(0.0, -0.11, 0.0), Vector3.ONE, jacket_mat)
	_add_sphere_part(_forearm_l_pivot, "HandL", 0.045, Vector3(0.0, -0.25, 0.0), Vector3(0.85, 1.1, 0.85), skin_mat)

	# 5. Right Arm + Forearm
	_arm_r_pivot = Node3D.new()
	_arm_r_pivot.name = "ArmRPivot"
	_arm_r_pivot.position = Vector3(0.22, 0.40, 0.0)
	_torso_pivot.add_child(_arm_r_pivot)
	_add_capsule_part(_arm_r_pivot, "UpperArmR", 0.062, 0.28, Vector3(0.0, -0.12, 0.0), Vector3.ONE, jacket_mat)

	_forearm_r_pivot = Node3D.new()
	_forearm_r_pivot.name = "ForearmRPivot"
	_forearm_r_pivot.position = Vector3(0.0, -0.24, 0.0)
	_arm_r_pivot.add_child(_forearm_r_pivot)
	_add_capsule_part(_forearm_r_pivot, "ForearmR", 0.052, 0.26, Vector3(0.0, -0.11, 0.0), Vector3.ONE, jacket_mat)
	_add_sphere_part(_forearm_r_pivot, "HandR", 0.045, Vector3(0.0, -0.25, 0.0), Vector3(0.85, 1.1, 0.85), skin_mat)

	# 6. Left Leg (Thigh + Shin + Foot Pivot with Toe & Sole)
	_thigh_l_pivot = Node3D.new()
	_thigh_l_pivot.name = "ThighLPivot"
	_thigh_l_pivot.position = Vector3(-0.10, -0.02, 0.0)
	_hips_pivot.add_child(_thigh_l_pivot)
	_add_capsule_part(_thigh_l_pivot, "ThighL", 0.082, 0.42, Vector3(0.0, -0.19, 0.0), Vector3.ONE, trouser_mat)

	_shin_l_pivot = Node3D.new()
	_shin_l_pivot.name = "ShinLPivot"
	_shin_l_pivot.position = Vector3(0.0, -0.39, 0.0)
	_thigh_l_pivot.add_child(_shin_l_pivot)
	_add_capsule_part(_shin_l_pivot, "ShinL", 0.068, 0.40, Vector3(0.0, -0.18, 0.0), Vector3.ONE, trouser_mat)

	_foot_l_pivot = Node3D.new()
	_foot_l_pivot.name = "FootLPivot"
	_foot_l_pivot.position = Vector3(0.0, -0.38, 0.0)
	_shin_l_pivot.add_child(_foot_l_pivot)
	_add_box_part(_foot_l_pivot, "SneakerL", Vector3(0.105, 0.075, 0.22), Vector3(0.0, -0.015, -0.045), sneaker_mat)
	_add_box_part(_foot_l_pivot, "SoleL", Vector3(0.11, 0.028, 0.225), Vector3(0.0, -0.055, -0.045), sole_mat)

	# 7. Right Leg (Thigh + Shin + Foot Pivot with Toe & Sole)

	# 7. Right Leg (Thigh + Shin + Foot Pivot with Toe & Sole)
	_thigh_r_pivot = Node3D.new()
	_thigh_r_pivot.name = "ThighRPivot"
	_thigh_r_pivot.position = Vector3(0.10, -0.02, 0.0)
	_hips_pivot.add_child(_thigh_r_pivot)
	_add_capsule_part(_thigh_r_pivot, "ThighR", 0.082, 0.42, Vector3(0.0, -0.19, 0.0), Vector3.ONE, trouser_mat)

	_shin_r_pivot = Node3D.new()
	_shin_r_pivot.name = "ShinRPivot"
	_shin_r_pivot.position = Vector3(0.0, -0.39, 0.0)
	_thigh_r_pivot.add_child(_shin_r_pivot)
	_add_capsule_part(_shin_r_pivot, "ShinR", 0.068, 0.40, Vector3(0.0, -0.18, 0.0), Vector3.ONE, trouser_mat)

	_foot_r_pivot = Node3D.new()
	_foot_r_pivot.name = "FootRPivot"
	_foot_r_pivot.position = Vector3(0.0, -0.38, 0.0)
	_shin_r_pivot.add_child(_foot_r_pivot)
	_add_box_part(_foot_r_pivot, "SneakerR", Vector3(0.105, 0.075, 0.22), Vector3(0.0, -0.015, -0.045), sneaker_mat)
	_add_box_part(_foot_r_pivot, "SoleR", Vector3(0.11, 0.028, 0.225), Vector3(0.0, -0.055, -0.045), sole_mat)


static func _make_mat(hex_color: String, roughness: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(hex_color)
	mat.roughness = roughness
	return mat


static func _add_box_part(
	parent: Node3D,
	part_name: String,
	part_size: Vector3,
	pos: Vector3,
	mat: Material
) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = part_name
	var box: BoxMesh = BoxMesh.new()
	box.size = part_size
	mi.mesh = box
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)


static func _add_capsule_part(
	parent: Node3D,
	part_name: String,
	radius: float,
	height: float,
	pos: Vector3,
	part_scale: Vector3,
	mat: Material,
	rot_rad: Vector3 = Vector3.ZERO
) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = part_name
	var cap: CapsuleMesh = CapsuleMesh.new()
	cap.radius = radius
	cap.height = height
	cap.radial_segments = 10
	cap.rings = 4
	mi.mesh = cap
	mi.position = pos
	mi.scale = part_scale
	mi.rotation = rot_rad
	mi.material_override = mat
	parent.add_child(mi)


static func _add_sphere_part(
	parent: Node3D,
	part_name: String,
	radius: float,
	pos: Vector3,
	part_scale: Vector3,
	mat: Material
) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = part_name
	var sph: SphereMesh = SphereMesh.new()
	sph.radius = radius
	sph.height = radius * 2.0
	sph.radial_segments = 12
	sph.rings = 6
	mi.mesh = sph
	mi.position = pos
	mi.scale = part_scale
	mi.material_override = mat
	parent.add_child(mi)
