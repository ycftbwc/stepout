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

enum SurfaceType {
	CONCRETE,
	GRASS,
	WATER,
}

const CC0_PLAYER_PATH: String = "res://assets/meshes/cc0/player/stepout_human.gltf"

const WALK_SPEED: float = 2.6
const RUN_SPEED: float = 6.2
const SPRINT_SPEED: float = 9.4
const CROUCH_SPEED: float = 2.0
const SWIM_SPEED: float = 2.6
const JUMP_VEL: float = 6.2
const HARD_FALL_SPEED: float = 12.0
const GRAVITY: float = 18.0

const STAND_HEIGHT: float = 1.75
const CROUCH_HEIGHT: float = 1.1
const CAPSULE_RADIUS: float = 0.35

const ANIM_IDLE: Array[StringName] = [&"Idle_Loop", &"Idle"]
const ANIM_WALK: Array[StringName] = [&"Walk_Loop", &"Walk"]
const ANIM_RUN: Array[StringName] = [&"Jog_Fwd_Loop", &"Jog_Fwd"]
const ANIM_SPRINT: Array[StringName] = [&"Sprint_Loop", &"Sprint"]
const ANIM_CROUCH_FWD: Array[StringName] = [&"Crouch_Fwd_Loop", &"Crouch_Fwd"]
const ANIM_CROUCH_IDLE: Array[StringName] = [&"Crouch_Idle_Loop", &"Crouch_Idle"]
const ANIM_JUMP_START: Array[StringName] = [&"Jump_Start"]
const ANIM_JUMP: Array[StringName] = [&"Jump_Loop", &"Jump"]
const ANIM_JUMP_LAND: Array[StringName] = [&"Jump_Land"]
const ANIM_VAULT: Array[StringName] = [&"Jump_Start"]
const ANIM_SWIM_FWD: Array[StringName] = [&"Swim_Fwd_Loop", &"Swim_Fwd"]
const ANIM_SWIM_IDLE: Array[StringName] = [&"Swim_Idle_Loop", &"Swim_Idle"]
const ANIM_STUMBLE: Array[StringName] = [&"Death01", &"Idle_Loop", &"Idle"]
const ANIM_PUNCH_JAB: Array[StringName] = [&"Punch_Jab"]
const ANIM_PUNCH_CROSS: Array[StringName] = [&"Punch_Cross"]
const ANIM_SWORD_ATTACK: Array[StringName] = [&"Sword_Attack"]
const ANIM_PISTOL_SHOOT: Array[StringName] = [&"Pistol_Shoot"]
const ANIM_PISTOL_IDLE: Array[StringName] = [&"Pistol_Idle_Loop"]
const ANIM_SITTING_IDLE: Array[StringName] = [&"Sitting_Idle_Loop"]
const ANIM_INTERACT: Array[StringName] = [&"Interact"]
const ANIM_HIT_CHEST: Array[StringName] = [&"Hit_Chest"]
const ANIM_DEATH: Array[StringName] = [&"Death01"]
const ANIM_DRIVING: Array[StringName] = [&"Driving_Loop"]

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
var _char_rig: Node3D
var _anim_player: AnimationPlayer
var _current_anim: StringName = &""
var _blob_shadow: MeshInstance3D
var _footstep_player: AudioStreamPlayer
var _land_player: AudioStreamPlayer
var _concrete_step_wav: AudioStreamWAV
var _grass_step_wav: AudioStreamWAV
var _splash_step_wav: AudioStreamWAV
var surface_type: int = SurfaceType.CONCRETE

# Fallback articulated rig pivots (used only if CC0 glTF fails to load)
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
var _footstep_cooldown: float = 0.0
var _land_squash: float = 0.0
var _prev_facing_yaw: float = 0.0
var _turn_bank: float = 0.0

var _stumble_timer: float = 0.0
var _vault_timer: float = 0.0
var _vault_start_pos: Vector3 = Vector3.ZERO
var _vault_target_pos: Vector3 = Vector3.ZERO
var _last_air_vy: float = 0.0
var _was_on_floor: bool = true
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0

var _use_scripted_input: bool = false
var _scripted_move: Vector2 = Vector2.ZERO
var _scripted_sprint: bool = false
var _scripted_jump: bool = false
var _scripted_crouch: bool = false

var _touch_move: Vector2 = Vector2.ZERO
var _touch_sprint: bool = false
var _touch_crouch: bool = false
var _touch_jump_queued: bool = false

var _flashlight: SpotLight3D
var speed_multiplier: float = 1.0
var _boost_timer_s: float = 0.0
var is_sitting: bool = false
var _stand_return_pos: Vector3 = Vector3.ZERO
var total_distance_m: float = 0.0
var health: float = 100.0
var max_health: float = 100.0
var armor: float = 0.0
var weapon_slot: int = 0
var cash: int = 250
var in_vehicle: bool = false
var landed_impact_speed: float = 0.0

var _attack_cooldown: float = 0.0
var _attack_anim_timer: float = 0.0
var _jump_start_timer: float = 0.0
var _land_anim_timer: float = 0.0
var _interact_anim_timer: float = 0.0
var _hit_anim_timer: float = 0.0
var _punch_toggle: bool = false
var _attack_player: AudioStreamPlayer
var _punch_wav: AudioStreamWAV
var _pipe_wav: AudioStreamWAV
var _pistol_wav: AudioStreamWAV
var _weapon_pivot: Node3D
var _pipe_mesh: MeshInstance3D
var _pistol_mesh: MeshInstance3D


func enter_vehicle_seat() -> void:
	_ensure_children()
	in_vehicle = true
	physics_frozen = true
	velocity = Vector3.ZERO
	visible = false
	if _collision_shape != null:
		_collision_shape.disabled = true
	if _anim_player != null:
		var drv_anim: StringName = _pick_anim(ANIM_DRIVING)
		if not drv_anim.is_empty():
			_current_anim = drv_anim
			_anim_player.play(drv_anim, 0.12, 1.0)


func exit_vehicle_seat(exit_pos: Vector3) -> void:
	_ensure_children()
	in_vehicle = false
	physics_frozen = false
	visible = true
	if _collision_shape != null:
		_collision_shape.disabled = false
	_set_pos(exit_pos)
	floor_safety_y = exit_pos.y - 0.5
	velocity = Vector3.ZERO
	state = MoveState.IDLE
	_current_anim = &""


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
	_attack_cooldown = maxf(0.0, _attack_cooldown - delta)
	_attack_anim_timer = maxf(0.0, _attack_anim_timer - delta)
	_jump_start_timer = maxf(0.0, _jump_start_timer - delta)
	_land_anim_timer = maxf(0.0, _land_anim_timer - delta)
	_interact_anim_timer = maxf(0.0, _interact_anim_timer - delta)
	_hit_anim_timer = maxf(0.0, _hit_anim_timer - delta)
	_animate_rig(delta)


func trigger_interact_anim() -> void:
	_interact_anim_timer = 0.45


func trigger_hit_anim() -> void:
	_hit_anim_timer = 0.35


func _physics_process(delta: float) -> void:
	if physics_frozen:
		velocity = Vector3.ZERO
		return
	step_movement(delta, camera_yaw_rad)
	if is_inside_tree() and floor_safety_y > -9000.0:
		var cur_pos: Vector3 = _get_pos()
		if cur_pos.y < floor_safety_y - 1.5:
			cur_pos.y = floor_safety_y + 0.15
			_set_pos(cur_pos)
			velocity.y = maxf(0.0, velocity.y)
			_last_air_vy = 0.0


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

	if _boost_timer_s > 0.0:
		_boost_timer_s = maxf(0.0, _boost_timer_s - delta)
		if _boost_timer_s <= 0.0:
			speed_multiplier = 1.0

	var move_input: Vector2 = Vector2.ZERO
	var want_sprint: bool = false
	var want_jump: bool = false
	var want_crouch: bool = false
	var want_walk_mod: bool = false

	if _use_scripted_input:
		move_input = _scripted_move
		want_sprint = _scripted_sprint
		want_jump = _scripted_jump
		want_crouch = _scripted_crouch
	else:
		var vp: Viewport = get_viewport() if is_inside_tree() else null
		var focus_owner: Control = vp.gui_get_focus_owner() if vp != null else null
		var typing_ui: bool = focus_owner is LineEdit or focus_owner is TextEdit
		if not typing_ui:
			var ix: float = Input.get_action_strength(&"move_right") - Input.get_action_strength(&"move_left")
			var iy: float = Input.get_action_strength(&"move_back") - Input.get_action_strength(&"move_forward")
			move_input = Vector2(ix, iy) + _touch_move
			want_sprint = Input.is_action_pressed(&"sprint") or _touch_sprint
			want_jump = Input.is_action_just_pressed(&"jump") or _touch_jump_queued
			want_crouch = Input.is_action_pressed(&"crouch") or _touch_crouch
			want_walk_mod = Input.is_key_pressed(KEY_ALT)
		else:
			move_input = _touch_move
			want_sprint = _touch_sprint
			want_jump = _touch_jump_queued
			want_crouch = _touch_crouch
		_touch_jump_queued = false

	if move_input.length() > 1.0:
		move_input = move_input.normalized()

	if is_sitting:
		if move_input.length() > 0.15 or want_jump:
			toggle_sit(Vector3.ZERO, 0.0)
		else:
			velocity = Vector3.ZERO
			state = MoveState.CROUCH
			stamina = minf(max_stamina, stamina + 36.0 * delta)
			if stamina >= 20.0:
				exhausted = false
			return

	if state == MoveState.STUMBLE_RAGDOLL:
		_stumble_timer -= delta
		velocity.x = move_toward(velocity.x, 0.0, 12.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 12.0 * delta)
		velocity.y -= GRAVITY * delta
		_apply_motion(delta)
		if _stumble_timer <= 0.0:
			state = MoveState.IDLE
		return

	if state == MoveState.VAULT_CLIMB:
		_vault_timer -= delta
		var t: float = clampf(1.0 - (_vault_timer / 0.25), 0.0, 1.0)
		_set_pos(_vault_start_pos.lerp(_vault_target_pos, t))
		velocity = Vector3.ZERO
		if _vault_timer <= 0.0:
			_set_pos(_vault_target_pos)
			state = MoveState.IDLE
		return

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

	landed_impact_speed = 0.0
	if on_floor_now and not _was_on_floor:
		if -_last_air_vy > HARD_FALL_SPEED:
			state = MoveState.STUMBLE_RAGDOLL
			_stumble_timer = 1.2
			velocity = Vector3.ZERO
			_was_on_floor = true
			_play_landing_impact(-_last_air_vy)
			return
		if -_last_air_vy > 2.2:
			_play_landing_impact(-_last_air_vy)
		_land_squash = clampf(-_last_air_vy / 10.0, 0.08, 0.26)
		landing_dip = _land_squash
		_land_anim_timer = 0.22
		_jump_start_timer = 0.0

	var can_sprint: bool = (not exhausted) and want_sprint and move_input.length() > 0.1 and not want_crouch and not want_walk_mod and on_floor_now
	_update_stamina(can_sprint, delta)
	var sprinting: bool = can_sprint and not exhausted

	var is_crouching_now: bool = want_crouch and on_floor_now
	if not is_crouching_now and _capsule != null and _capsule.height < STAND_HEIGHT - 0.01 and not _can_stand_up():
		is_crouching_now = true
	var target_h: float = CROUCH_HEIGHT if is_crouching_now else STAND_HEIGHT
	if _capsule != null and _collision_shape != null:
		_capsule.height = move_toward(_capsule.height, target_h, 4.0 * delta)
		_collision_shape.position.y = _capsule.height * 0.5

	var move_dir: Vector3 = _camera_relative_dir(move_input, p_camera_yaw_rad)
	var target_speed: float = 0.0
	if move_input.length() > 0.05:
		if is_crouching_now:
			target_speed = CROUCH_SPEED
		elif sprinting:
			target_speed = SPRINT_SPEED
		elif want_walk_mod:
			target_speed = WALK_SPEED
		elif move_input.length() > 0.55:
			target_speed = RUN_SPEED
		else:
			target_speed = WALK_SPEED
	target_speed *= speed_multiplier

	var accel: float = (13.5 if target_speed > 0.05 else 19.0) if on_floor_now else 4.5
	velocity.x = move_toward(velocity.x, move_dir.x * target_speed, accel * delta)
	velocity.z = move_toward(velocity.z, move_dir.z * target_speed, accel * delta)

	if on_floor_now:
		_coyote_timer = 0.12
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)
	if want_jump:
		_jump_buffer_timer = 0.12
	else:
		_jump_buffer_timer = maxf(0.0, _jump_buffer_timer - delta)

	var can_jump: bool = _jump_buffer_timer > 0.0 and (on_floor_now or _coyote_timer > 0.0)
	if can_jump:
		if try_vault_or_climb():
			_jump_buffer_timer = 0.0
			_coyote_timer = 0.0
			_was_on_floor = false
			return
		velocity.y = JUMP_VEL
		on_floor_now = false
		_jump_buffer_timer = 0.0
		_coyote_timer = 0.0
		_jump_start_timer = 0.22
		_land_anim_timer = 0.0
	elif on_floor_now:
		if is_inside_tree():
			velocity.y = -0.2
			apply_floor_snap()
		else:
			velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
		if want_jump and try_vault_or_climb():
			_was_on_floor = false
			return

	_last_air_vy = velocity.y
	_was_on_floor = on_floor_now

	if not on_floor_now:
		state = MoveState.JUMP_AIR
	elif is_crouching_now:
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
	if is_inside_tree() and on_floor_now and is_on_wall() and move_dir.length_squared() > 0.01:
		_try_step_up(move_dir, delta)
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

	var down_origin: Vector3 = global_position + forward * 0.85 + Vector3(0.0, 1.65, 0.0)
	var down_end: Vector3 = global_position + forward * 0.85 + Vector3(0.0, 0.25, 0.0)
	var down_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(down_origin, down_end)
	down_query.exclude = [get_rid()]
	var down_hit: Dictionary = space.intersect_ray(down_query)
	if down_hit.is_empty():
		return false

	var ledge_y: float = down_hit.position.y
	var height_diff: float = ledge_y - global_position.y
	if height_diff < 0.2 or height_diff > 1.5:
		return false

	_vault_start_pos = _get_pos()
	_vault_target_pos = Vector3(down_hit.position.x, ledge_y + 0.05, down_hit.position.z)
	_vault_timer = 0.25
	state = MoveState.VAULT_CLIMB
	return true


func _can_stand_up() -> bool:
	if not is_inside_tree() or _capsule == null:
		return true
	var needed: float = STAND_HEIGHT - _capsule.height
	if needed <= 0.01:
		return true
	return not test_move(global_transform, Vector3.UP * needed)


func _try_step_up(move_dir: Vector3, delta: float) -> void:
	var step_height: float = 0.26
	var horiz_dir: Vector3 = Vector3(move_dir.x, 0.0, move_dir.z)
	if horiz_dir.length_squared() < 0.001:
		return
	horiz_dir = horiz_dir.normalized()
	var horiz_dist: float = maxf(Vector2(velocity.x, velocity.z).length() * delta, 0.08)
	var xform: Transform3D = global_transform
	var col_up: KinematicCollision3D = KinematicCollision3D.new()
	if test_move(xform, Vector3.UP * step_height, col_up):
		return
	xform.origin += Vector3.UP * step_height
	var col_fwd: KinematicCollision3D = KinematicCollision3D.new()
	if test_move(xform, horiz_dir * horiz_dist, col_fwd):
		return
	xform.origin += horiz_dir * horiz_dist
	var col_down: KinematicCollision3D = KinematicCollision3D.new()
	if test_move(xform, Vector3.DOWN * step_height, col_down):
		if col_down.get_normal().y > 0.7:
			global_position = xform.origin + col_down.get_travel()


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
		var prev_pos: Vector3 = global_position
		move_and_slide()
		var dp: Vector3 = global_position - prev_pos
		total_distance_m += Vector2(dp.x, dp.z).length()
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
	var h_spd: float = Vector2(velocity.x, velocity.z).length()
	var spd_t: float = clampf(h_spd / SPRINT_SPEED, 0.0, 1.0)
	var rate: float = lerpf(12.8, 7.6, spd_t)
	_visual_root.rotation.y = lerp_angle(_visual_root.rotation.y, target_yaw, clampf(rate * delta, 0.0, 1.0))


func _animate_rig(delta: float) -> void:
	if _visual_root == null or delta <= 0.0:
		return

	_anim_time += delta
	_land_squash = move_toward(_land_squash, 0.0, 1.8 * delta)
	landing_dip = _land_squash

	var yaw_vel: float = angle_difference(_prev_facing_yaw, _visual_root.rotation.y) / maxf(delta, 0.001)
	_prev_facing_yaw = _visual_root.rotation.y

	var horiz_speed: float = Vector2(velocity.x, velocity.z).length()
	var blend: float = clampf(delta * 14.0, 0.0, 1.0)

	_turn_bank = lerpf(_turn_bank, clampf(-yaw_vel * 0.032, -0.14, 0.14), blend)
	_visual_root.rotation.z = _turn_bank
	if _blob_shadow != null:
		var shadow_s: float = 0.55 if state == MoveState.JUMP_AIR else 1.0
		_blob_shadow.scale = _blob_shadow.scale.lerp(Vector3(shadow_s, shadow_s, shadow_s), blend)

	# Footstep cadence synced across both skeletal and fallback rigs
	_footstep_cooldown = maxf(0.0, _footstep_cooldown - delta)
	if horiz_speed > 0.45 and (state == MoveState.WALK or state == MoveState.RUN or state == MoveState.SPRINT or state == MoveState.CROUCH):
		var speed_norm: float = clampf(horiz_speed / SPRINT_SPEED, 0.15, 1.0)
		var freq: float = lerpf(4.8, 9.2, speed_norm)
		_stride_phase += delta * freq
		var s: float = sin(_stride_phase)
		if (_prev_stride_sin <= 0.0 and s > 0.0) or (_prev_stride_sin >= 0.0 and s < 0.0):
			if _footstep_cooldown <= 0.0:
				_play_footstep()
				_footstep_cooldown = 0.24
		_prev_stride_sin = s

	if _anim_player != null:
		_update_skeletal_anim(horiz_speed)
		return

	if _hips_pivot != null:
		_animate_procedural_rig(delta, horiz_speed, blend)


func _pick_anim(candidates: Array[StringName]) -> StringName:
	if _anim_player == null:
		return &""
	for cand: StringName in candidates:
		if _anim_player.has_animation(cand):
			return cand
	var all_anims: PackedStringArray = _anim_player.get_animation_list()
	if not all_anims.is_empty():
		return StringName(all_anims[0])
	return &""


func _update_skeletal_anim(horiz_speed: float) -> void:
	var target_anim: StringName = &""
	var play_speed: float = 1.0

	if _hit_anim_timer > 0.0:
		target_anim = _pick_anim(ANIM_DEATH if state == MoveState.STUMBLE_RAGDOLL else ANIM_HIT_CHEST)
		play_speed = 1.15
	elif _attack_anim_timer > 0.0:
		match weapon_slot:
			1:
				target_anim = _pick_anim(ANIM_SWORD_ATTACK)
				play_speed = 1.35
			2:
				target_anim = _pick_anim(ANIM_PISTOL_SHOOT)
				play_speed = 1.4
			_:
				target_anim = _pick_anim(ANIM_PUNCH_CROSS if _punch_toggle else ANIM_PUNCH_JAB)
				play_speed = 1.35
	elif _interact_anim_timer > 0.0:
		target_anim = _pick_anim(ANIM_INTERACT)
		play_speed = 1.2
	elif is_sitting:
		target_anim = _pick_anim(ANIM_SITTING_IDLE)
	elif _jump_start_timer > 0.0:
		target_anim = _pick_anim(ANIM_JUMP_START)
		play_speed = 1.25
	elif _land_anim_timer > 0.0 and state != MoveState.JUMP_AIR:
		target_anim = _pick_anim(ANIM_JUMP_LAND)
		play_speed = 1.25
	else:
		match state:
			MoveState.IDLE:
				if weapon_slot == 2:
					target_anim = _pick_anim(ANIM_PISTOL_IDLE)
				else:
					target_anim = _pick_anim(ANIM_IDLE)
			MoveState.WALK:
				target_anim = _pick_anim(ANIM_WALK)
				play_speed = clampf(horiz_speed / WALK_SPEED, 0.8, 1.3)
			MoveState.RUN:
				target_anim = _pick_anim(ANIM_RUN)
				play_speed = clampf(horiz_speed / RUN_SPEED, 0.85, 1.3)
			MoveState.SPRINT:
				target_anim = _pick_anim(ANIM_SPRINT)
				play_speed = clampf(horiz_speed / SPRINT_SPEED, 0.9, 1.35)
			MoveState.CROUCH:
				if horiz_speed > 0.35:
					target_anim = _pick_anim(ANIM_CROUCH_FWD)
					play_speed = clampf(horiz_speed / CROUCH_SPEED, 0.8, 1.25)
				else:
					target_anim = _pick_anim(ANIM_CROUCH_IDLE)
			MoveState.JUMP_AIR:
				target_anim = _pick_anim(ANIM_JUMP)
			MoveState.VAULT_CLIMB:
				target_anim = _pick_anim(ANIM_VAULT)
				play_speed = 1.4
			MoveState.SWIM:
				if horiz_speed > 0.35:
					target_anim = _pick_anim(ANIM_SWIM_FWD)
				else:
					target_anim = _pick_anim(ANIM_SWIM_IDLE)
			MoveState.STUMBLE_RAGDOLL:
				target_anim = _pick_anim(ANIM_STUMBLE)
				play_speed = 0.8

	if target_anim.is_empty():
		return
	if _current_anim != target_anim:
		_current_anim = target_anim
		_anim_player.play(target_anim, 0.16, play_speed)
	else:
		_anim_player.speed_scale = play_speed

	if _char_rig != null:
		_char_rig.position.y = -_land_squash * 0.25


func _animate_procedural_rig(delta: float, horiz_speed: float, blend: float) -> void:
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
	var target_forearm_l: float = 0.18
	var target_arm_r_x: float = 0.0
	var target_arm_r_z: float = -0.06
	var target_forearm_r: float = 0.18

	match state:
		MoveState.IDLE:
			var breath: float = sin(_anim_time * 2.2)
			target_hips_y = 0.86 + breath * 0.012 - _land_squash * 0.55
			target_torso_pitch = breath * 0.025
			target_arm_l_x = sin(_anim_time * 1.4) * 0.03
			target_arm_r_x = -sin(_anim_time * 1.4) * 0.03
			target_forearm_l = 0.22
			target_forearm_r = 0.22

		MoveState.WALK, MoveState.RUN, MoveState.SPRINT:
			var speed_norm: float = clampf(horiz_speed / SPRINT_SPEED, 0.15, 1.0)
			var s: float = sin(_stride_phase)
			var c: float = cos(_stride_phase)
			var swing: float = lerpf(0.45, 0.85, speed_norm)
			target_hips_y = 0.86 + absf(c) * lerpf(0.025, 0.065, speed_norm) - _land_squash * 0.55
			target_hips_x = -s * 0.035 * speed_norm
			target_hips_yaw = s * 0.14 * speed_norm
			target_torso_pitch = -lerpf(0.06, 0.20, speed_norm)
			target_torso_yaw = -s * lerpf(0.06, 0.16, speed_norm)

			# Knee bends BACKWARD (-rotation.x), elbow bends FORWARD (+rotation.x)
			target_thigh_l = s * swing
			target_thigh_r = -s * swing
			target_shin_l = -clampf(-c * lerpf(0.45, 0.95, speed_norm), 0.05, 0.95)
			target_shin_r = -clampf(c * lerpf(0.45, 0.95, speed_norm), 0.05, 0.95)
			target_foot_l = clampf(-s * 0.28, -0.35, 0.35)
			target_foot_r = clampf(s * 0.28, -0.35, 0.35)

			target_arm_l_x = -s * swing * 0.85
			target_arm_r_x = s * swing * 0.85
			target_forearm_l = lerpf(0.28, 0.90, speed_norm) + maxf(0.0, s) * 0.2
			target_forearm_r = lerpf(0.28, 0.90, speed_norm) + maxf(0.0, -s) * 0.2

		MoveState.CROUCH:
			var c_move: float = clampf(horiz_speed / CROUCH_SPEED, 0.0, 1.0)
			var cs: float = sin(_stride_phase) * c_move
			target_hips_y = 0.51 + (1.0 - absf(cs)) * 0.02 - _land_squash * 0.35
			target_torso_pitch = -0.30
			target_head_pitch = 0.20
			target_thigh_l = 0.72 + cs * 0.35
			target_thigh_r = 0.72 - cs * 0.35
			target_shin_l = -1.10
			target_shin_r = -1.10
			target_foot_l = 0.32
			target_foot_r = 0.32
			target_arm_l_x = 0.22 - cs * 0.25
			target_arm_r_x = 0.22 + cs * 0.25
			target_forearm_l = 0.55
			target_forearm_r = 0.55

		MoveState.JUMP_AIR:
			target_hips_y = 0.82
			target_torso_pitch = -0.10
			target_thigh_l = 0.55
			target_shin_l = -0.80
			target_foot_l = 0.22
			target_thigh_r = 0.20
			target_shin_r = -0.50
			target_foot_r = 0.25
			target_arm_l_x = -0.40
			target_arm_l_z = 0.35
			target_arm_r_x = -0.40
			target_arm_r_z = -0.35
			target_forearm_l = 0.45
			target_forearm_r = 0.45

		MoveState.VAULT_CLIMB:
			target_hips_y = 0.78
			target_torso_pitch = -0.32
			target_thigh_l = 0.85
			target_shin_l = -0.95
			target_arm_l_x = 1.15
			target_arm_r_x = 1.15
			target_forearm_l = 0.35
			target_forearm_r = 0.35

		MoveState.SWIM:
			_stride_phase += delta * 6.5
			var sw: float = sin(_stride_phase)
			target_hips_y = 0.70
			target_hips_pitch = -1.15
			target_head_pitch = 0.75
			target_thigh_l = sw * 0.35
			target_thigh_r = -sw * 0.35
			target_shin_l = -0.25
			target_shin_r = -0.25
			target_arm_l_x = 0.8 + sw * 0.75
			target_arm_r_x = 0.8 - sw * 0.75
			target_arm_l_z = 0.25
			target_arm_r_z = -0.25
			target_forearm_l = 0.30
			target_forearm_r = 0.30

		MoveState.STUMBLE_RAGDOLL:
			target_hips_y = 0.55
			target_hips_pitch = -0.45
			target_hips_roll = 0.25
			target_torso_pitch = -0.35
			target_thigh_l = 0.35
			target_shin_l = -0.75
			target_thigh_r = -0.25
			target_shin_r = -0.45

	if _attack_anim_timer > 0.0:
		var atk_p: float = sin(clampf(_attack_anim_timer / 0.22, 0.0, 1.0) * PI)
		if weapon_slot == 2:
			target_arm_r_x = -1.35 - atk_p * 0.25
			target_forearm_r = 0.12
		elif weapon_slot == 1:
			target_arm_r_x = -1.15 * atk_p
			target_torso_yaw += 0.35 * atk_p
			target_forearm_r = 0.25
		else:
			if _punch_toggle:
				target_arm_l_x = -1.45 * atk_p
				target_forearm_l = 0.15
				target_torso_yaw -= 0.28 * atk_p
			else:
				target_arm_r_x = -1.45 * atk_p
				target_forearm_r = 0.15
				target_torso_yaw += 0.28 * atk_p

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
	if _footstep_player == null:
		return
	if surface_type == SurfaceType.WATER and _splash_step_wav != null:
		_footstep_player.stream = _splash_step_wav
		_footstep_player.volume_db = -21.0
	elif surface_type == SurfaceType.GRASS and _grass_step_wav != null:
		_footstep_player.stream = _grass_step_wav
		_footstep_player.volume_db = -25.0
	elif _concrete_step_wav != null:
		_footstep_player.stream = _concrete_step_wav
		_footstep_player.volume_db = -24.0
	if _footstep_player.stream == null:
		return
	_footstep_player.pitch_scale = randf_range(0.90, 1.12)
	_footstep_player.play()


func _play_landing_impact(impact_vy: float) -> void:
	landed_impact_speed = impact_vy
	if _land_player == null or _land_player.stream == null:
		return
	var db: float = lerpf(-26.0, -14.0, clampf(impact_vy / 12.0, 0.0, 1.0))
	_land_player.volume_db = db
	_land_player.pitch_scale = randf_range(0.92, 1.06)
	_land_player.play()


func _ensure_children() -> void:
	floor_snap_length = 0.28
	floor_max_angle = deg_to_rad(46.0)
	floor_constant_speed = true
	floor_stop_on_slope = true
	safe_margin = 0.008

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

	if _flashlight == null and _visual_root != null:
		_flashlight = _visual_root.get_node_or_null("Flashlight") as SpotLight3D
	if _flashlight == null and _visual_root != null:
		_flashlight = SpotLight3D.new()
		_flashlight.name = "Flashlight"
		_flashlight.visible = false
		_flashlight.position = Vector3(0.0, 1.38, -0.25)
		_flashlight.spot_range = 24.0
		_flashlight.spot_angle = 36.0
		_flashlight.light_energy = 2.6
		_flashlight.light_color = Color(1.0, 0.96, 0.88)
		_flashlight.shadow_enabled = false
		_visual_root.add_child(_flashlight)

	_ensure_weapon_and_combat_nodes()

	if _blob_shadow == null:
		_blob_shadow = get_node_or_null("BlobShadow") as MeshInstance3D
	if _blob_shadow == null:
		_blob_shadow = MeshInstance3D.new()
		_blob_shadow.name = "BlobShadow"
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(0.95, 0.95)
		_blob_shadow.mesh = quad
		_blob_shadow.rotation_degrees.x = -90.0
		_blob_shadow.position = Vector3(0.0, 0.02, 0.0)
		var shadow_mat: StandardMaterial3D = StandardMaterial3D.new()
		if ResourceLoader.exists("res://assets/atlases/fx_blob_shadow.png"):
			shadow_mat.albedo_texture = ResourceLoader.load("res://assets/atlases/fx_blob_shadow.png") as Texture2D
			shadow_mat.albedo_color = Color.WHITE
		else:
			shadow_mat.albedo_color = Color(0.08, 0.09, 0.11, 0.42)
		shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_blob_shadow.material_override = shadow_mat
		add_child(_blob_shadow)

	if _footstep_player == null:
		_footstep_player = get_node_or_null("FootstepPlayer") as AudioStreamPlayer
	if _concrete_step_wav == null:
		_concrete_step_wav = create_footstep_wav(SurfaceType.CONCRETE)
		_grass_step_wav = create_footstep_wav(SurfaceType.GRASS)
		_splash_step_wav = create_footstep_wav(SurfaceType.WATER)
	if _footstep_player == null:
		_footstep_player = AudioStreamPlayer.new()
		_footstep_player.name = "FootstepPlayer"
		_footstep_player.max_polyphony = 2
		_footstep_player.volume_db = -24.0
		_footstep_player.stream = _concrete_step_wav
		add_child(_footstep_player)

	if _land_player == null:
		_land_player = get_node_or_null("LandImpactPlayer") as AudioStreamPlayer
	if _land_player == null:
		_land_player = AudioStreamPlayer.new()
		_land_player.name = "LandImpactPlayer"
		_land_player.volume_db = -20.0
		_land_player.stream = create_land_thud_wav()
		add_child(_land_player)


static func create_footstep_wav(surf: int = SurfaceType.CONCRETE) -> AudioStreamWAV:
	var sample_rate: int = 22050
	var dur: float = 0.13 if surf == SurfaceType.WATER else 0.085
	var num_samples: int = int(sample_rate * dur)
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(num_samples)
	var cutoff_hz: float = 280.0
	if surf == SurfaceType.GRASS:
		cutoff_hz = 520.0
	elif surf == SurfaceType.WATER:
		cutoff_hz = 740.0
	var dt: float = 1.0 / float(sample_rate)
	var rc: float = 1.0 / (2.0 * PI * cutoff_hz)
	var alpha: float = dt / (rc + dt)
	var lp1: float = 0.0
	var lp2: float = 0.0
	var sum_s: float = 0.0
	for i: int in range(num_samples):
		var t: float = float(i) / float(num_samples)
		var t_sec: float = float(i) / float(sample_rate)
		var env: float = exp(-t * (5.2 if surf == SurfaceType.WATER else 7.5)) * sin(minf(t * 14.0, PI * 0.5))
		var noise: float = randf_range(-1.0, 1.0)
		lp1 = lerpf(lp1, noise, alpha)
		lp2 = lerpf(lp2, lp1, alpha)
		var thump_freq: float = 120.0 if surf == SurfaceType.WATER else 85.0
		var thump_amp: float = 0.16 if surf == SurfaceType.GRASS else 0.35
		var body_thump: float = sin(2.0 * PI * thump_freq * t_sec) * exp(-t * 8.0) * thump_amp
		var s: float = (lp2 * 1.4 + body_thump) * env
		samples[i] = s
		sum_s += s

	var mean_s: float = sum_s / float(num_samples)
	var peak: float = 0.0
	for i: int in range(num_samples):
		samples[i] -= mean_s
		peak = maxf(peak, absf(samples[i]))

	var scale: float = 1.0 if peak <= 0.42 else (0.42 / peak)
	var data: PackedByteArray = PackedByteArray()
	data.resize(num_samples * 2)
	for i: int in range(num_samples):
		var s_out: float = clampf(samples[i] * scale, -0.45, 0.45)
		data.encode_s16(i * 2, int(roundf(s_out * 32767.0)))

	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	wav.data = data
	return wav


static func create_land_thud_wav() -> AudioStreamWAV:
	var sample_rate: int = 22050
	var num_samples: int = int(sample_rate * 0.14)
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(num_samples)
	var lp: float = 0.0
	var sum_s: float = 0.0
	for i: int in range(num_samples):
		var t: float = float(i) / float(num_samples)
		var t_sec: float = float(i) / float(sample_rate)
		lp = lerpf(lp, randf_range(-1.0, 1.0), 0.12)
		var thud: float = sin(2.0 * PI * (68.0 - 24.0 * t) * t_sec) * exp(-t * 9.5) * 0.55
		var s: float = (thud + lp * exp(-t * 11.0) * 0.45) * sin(minf(t * 25.0, PI * 0.5))
		samples[i] = s
		sum_s += s
	var mean_s: float = sum_s / float(num_samples)
	var data: PackedByteArray = PackedByteArray()
	data.resize(num_samples * 2)
	for i: int in range(num_samples):
		var s_out: float = clampf(samples[i] - mean_s, -0.42, 0.42)
		data.encode_s16(i * 2, int(roundf(s_out * 32767.0)))
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	wav.data = data
	return wav


static func _create_footstep_wav() -> AudioStreamWAV:
	return create_footstep_wav()


func _build_articulated_rig() -> void:
	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	if ResourceLoader.exists(CC0_PLAYER_PATH):
		var packed: PackedScene = load(CC0_PLAYER_PATH) as PackedScene
		if packed != null:
			var inst: Node = packed.instantiate()
			if inst is Node3D:
				_char_rig = inst as Node3D
				_char_rig.name = "CharacterRig"
				# stepout_human.gltf faces +Z in bind pose; rotate PI so toes & gaze align with Godot -Z forward
				_char_rig.rotation.y = PI
				_visual_root.add_child(_char_rig)
				_configure_cc0_rig(_char_rig)
				if _anim_player != null:
					var idle_anim: StringName = _pick_anim([&"Idle", &"Idle_Loop"])
					if not idle_anim.is_empty():
						_anim_player.play(idle_anim)
						_anim_player.advance(0.10)
						_current_anim = idle_anim
					return
			if inst != null:
				inst.free()

	_build_fallback_articulated_rig()


func _configure_cc0_rig(node: Node) -> void:
	if node is AnimationPlayer:
		_anim_player = node as AnimationPlayer
		for anim_name: StringName in _anim_player.get_animation_list():
			var anim: Animation = _anim_player.get_animation(anim_name)
			var s_name: String = String(anim_name)
			if anim != null and (s_name.ends_with("_Loop") or s_name in ["Idle", "Walk", "Jog_Fwd", "Sprint", "Crouch_Idle", "Crouch_Fwd", "Jump", "Swim_Idle", "Swim_Fwd"]):
				anim.loop_mode = Animation.LOOP_LINEAR
	elif node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null:
			for s_i: int in range(mi.mesh.get_surface_count()):
				var base_m: Material = mi.mesh.surface_get_material(s_i)
				var smat: StandardMaterial3D = (base_m.duplicate() as StandardMaterial3D) if (base_m is StandardMaterial3D) else StandardMaterial3D.new()
				smat.vertex_color_use_as_albedo = true
				smat.albedo_color = Color(1.04, 0.98, 0.90)
				smat.metallic = 0.0
				smat.roughness = 0.84
				smat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
				mi.set_surface_override_material(s_i, smat)

	for ch: Node in node.get_children():
		_configure_cc0_rig(ch)


func _build_fallback_articulated_rig() -> void:
	var jacket_mat: StandardMaterial3D = _make_mat("#9e472a", 0.78)
	var shirt_mat: StandardMaterial3D = _make_mat("#efe2cf", 0.85)
	var trouser_mat: StandardMaterial3D = _make_mat("#2d3138", 0.85)
	var skin_mat: StandardMaterial3D = _make_mat("#d19b72", 0.72)
	var hair_mat: StandardMaterial3D = _make_mat("#231c18", 0.88)
	var sneaker_mat: StandardMaterial3D = _make_mat("#d9dee5", 0.75)
	var sole_mat: StandardMaterial3D = _make_mat("#1e2126", 0.90)
	var pack_mat: StandardMaterial3D = _make_mat("#4e3c2d", 0.82)
	var eye_mat: StandardMaterial3D = _make_mat("#1b1e24", 0.45)

	_hips_pivot = Node3D.new()
	_hips_pivot.name = "HipsPivot"
	_hips_pivot.position = Vector3(0.0, 0.86, 0.0)
	_visual_root.add_child(_hips_pivot)
	_add_capsule_part(_hips_pivot, "Pelvis", 0.145, 0.24, Vector3(0.0, 0.0, 0.0), Vector3(1.12, 0.82, 0.76), trouser_mat)

	_torso_pivot = Node3D.new()
	_torso_pivot.name = "TorsoPivot"
	_torso_pivot.position = Vector3(0.0, 0.08, 0.0)
	_hips_pivot.add_child(_torso_pivot)
	_add_capsule_part(_torso_pivot, "JacketTorso", 0.175, 0.48, Vector3(0.0, 0.22, 0.0), Vector3(1.12, 1.0, 0.72), jacket_mat)
	_add_capsule_part(_torso_pivot, "UndershirtCollar", 0.095, 0.16, Vector3(0.0, 0.42, -0.02), Vector3(1.0, 1.0, 0.85), shirt_mat)
	_add_capsule_part(_torso_pivot, "CourierPack", 0.125, 0.34, Vector3(0.0, 0.24, 0.14), Vector3(1.15, 1.0, 0.65), pack_mat)

	_head_pivot = Node3D.new()
	_head_pivot.name = "HeadPivot"
	_head_pivot.position = Vector3(0.0, 0.47, 0.0)
	_torso_pivot.add_child(_head_pivot)
	_add_capsule_part(_head_pivot, "Neck", 0.055, 0.14, Vector3(0.0, 0.05, 0.0), Vector3.ONE, skin_mat)
	_add_sphere_part(_head_pivot, "Head", 0.115, Vector3(0.0, 0.18, 0.0), Vector3(0.95, 1.08, 1.02), skin_mat)
	_add_sphere_part(_head_pivot, "HairCap", 0.120, Vector3(0.0, 0.21, 0.015), Vector3(1.0, 1.02, 1.05), hair_mat)
	_add_capsule_part(_head_pivot, "BrowVisor", 0.022, 0.13, Vector3(0.0, 0.19, -0.105), Vector3(1.0, 0.65, 0.55), eye_mat, Vector3(0.0, 0.0, PI * 0.5))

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


static func _add_box_part(parent: Node3D, part_name: String, part_size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = part_name
	var box: BoxMesh = BoxMesh.new()
	box.size = part_size
	mi.mesh = box
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)


static func _add_capsule_part(parent: Node3D, part_name: String, radius: float, height: float, pos: Vector3, part_scale: Vector3, mat: Material, rot_rad: Vector3 = Vector3.ZERO) -> void:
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


static func _add_sphere_part(parent: Node3D, part_name: String, radius: float, pos: Vector3, part_scale: Vector3, mat: Material) -> void:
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


func set_touch_move(v: Vector2) -> void:
	_touch_move = v


func set_touch_sprint(on: bool) -> void:
	_touch_sprint = on


func set_touch_crouch(on: bool) -> void:
	_touch_crouch = on


func trigger_touch_jump() -> void:
	_touch_jump_queued = true


func toggle_flashlight() -> void:
	_ensure_children()
	if _flashlight != null:
		_flashlight.visible = not _flashlight.visible


func apply_speed_boost(mult: float, duration_s: float) -> void:
	speed_multiplier = maxf(1.0, mult)
	_boost_timer_s = maxf(0.0, duration_s)


func toggle_sit(seat_pos: Vector3, seat_yaw: float) -> void:
	_ensure_children()
	if not is_sitting:
		_stand_return_pos = _get_pos()
		is_sitting = true
		velocity = Vector3.ZERO
		state = MoveState.CROUCH
		_set_pos(seat_pos)
		if _visual_root != null:
			_visual_root.rotation.y = seat_yaw
		if _capsule != null and _collision_shape != null:
			_capsule.height = CROUCH_HEIGHT
			_collision_shape.position.y = CROUCH_HEIGHT * 0.5
	else:
		is_sitting = false
		if _stand_return_pos.length_squared() > 0.001:
			_set_pos(_stand_return_pos)
		state = MoveState.IDLE
		if _capsule != null and _collision_shape != null:
			_capsule.height = STAND_HEIGHT
			_collision_shape.position.y = STAND_HEIGHT * 0.5


static func create_chime_wav(freq_hz: float = 660.0) -> AudioStreamWAV:
	var sample_rate: int = 22050
	var duration_s: float = 0.18
	var num_samples: int = int(sample_rate * duration_s)
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(num_samples)
	var mean_acc: float = 0.0
	for i: int in range(num_samples):
		var t: float = float(i) / float(sample_rate)
		var env: float = sin(PI * clampf(t / duration_s, 0.0, 1.0)) * exp(-t * 10.0)
		var s: float = (sin(TAU * freq_hz * t) * 0.65 + sin(TAU * freq_hz * 1.5 * t) * 0.35) * env * 0.45
		samples[i] = s
		mean_acc += s
	var dc: float = mean_acc / float(maxi(1, num_samples))
	var pcm: PackedByteArray = PackedByteArray()
	pcm.resize(num_samples * 2)
	for i: int in range(num_samples):
		var v: int = clampi(int(roundf((samples[i] - dc) * 32767.0)), -32768, 32767)
		pcm[i * 2] = v & 0xFF
		pcm[i * 2 + 1] = (v >> 8) & 0xFF
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	wav.data = pcm
	return wav


func _ensure_weapon_and_combat_nodes() -> void:
	if _weapon_pivot == null and _visual_root != null:
		var hand_parent: Node3D = _forearm_r_pivot if _forearm_r_pivot != null else _visual_root
		_weapon_pivot = Node3D.new()
		_weapon_pivot.name = "WeaponPivot"
		if _forearm_r_pivot != null:
			_weapon_pivot.position = Vector3(0.0, -0.24, -0.04)
		else:
			_weapon_pivot.position = Vector3(0.32, 0.98, -0.22)
		hand_parent.add_child(_weapon_pivot)

		var pipe_cyl: CylinderMesh = CylinderMesh.new()
		pipe_cyl.top_radius = 0.022
		pipe_cyl.bottom_radius = 0.024
		pipe_cyl.height = 0.52
		pipe_cyl.radial_segments = 8
		_pipe_mesh = MeshInstance3D.new()
		_pipe_mesh.name = "IronPipeMesh"
		_pipe_mesh.mesh = pipe_cyl
		_pipe_mesh.rotation_degrees.x = 78.0
		_pipe_mesh.position = Vector3(0.0, -0.02, -0.20)
		_pipe_mesh.material_override = _make_mat("#5a626b", 0.42)
		_weapon_pivot.add_child(_pipe_mesh)

		var pistol_box: BoxMesh = BoxMesh.new()
		pistol_box.size = Vector3(0.036, 0.095, 0.19)
		_pistol_mesh = MeshInstance3D.new()
		_pistol_mesh.name = "PistolMesh"
		_pistol_mesh.mesh = pistol_box
		_pistol_mesh.position = Vector3(0.0, 0.02, -0.10)
		_pistol_mesh.material_override = _make_mat("#1e2024", 0.35)
		_weapon_pivot.add_child(_pistol_mesh)
		_update_weapon_visuals()

	if _attack_player == null:
		_attack_player = AudioStreamPlayer.new()
		_attack_player.name = "AttackPlayer"
		_attack_player.volume_db = -4.0
		add_child(_attack_player)
	if _punch_wav == null:
		_punch_wav = _create_attack_wav(0)
	if _pipe_wav == null:
		_pipe_wav = _create_attack_wav(1)
	if _pistol_wav == null:
		_pistol_wav = _create_attack_wav(2)


func _update_weapon_visuals() -> void:
	if _pipe_mesh != null:
		_pipe_mesh.visible = (weapon_slot == 1)
	if _pistol_mesh != null:
		_pistol_mesh.visible = (weapon_slot == 2)


func cycle_weapon() -> int:
	_ensure_children()
	weapon_slot = (weapon_slot + 1) % 3
	_update_weapon_visuals()
	return weapon_slot


func get_weapon_name() -> String:
	match weapon_slot:
		1:
			return "Iron Pipe"
		2:
			return "9mm Pistol"
		_:
			return "Fists"


func trigger_attack() -> Dictionary:
	_ensure_children()
	if _attack_cooldown > 0.0:
		return {
			"fired": false,
			"slot": weapon_slot,
			"origin": Vector3.ZERO,
			"dir": Vector3.ZERO,
			"range": 0.0,
			"damage": 0.0,
		}
	var atk_range: float = 1.9
	var atk_dmg: float = 18.0
	var wav: AudioStreamWAV = _punch_wav
	match weapon_slot:
		1:
			_attack_cooldown = 0.52
			atk_range = 2.4
			atk_dmg = 34.0
			wav = _pipe_wav
		2:
			_attack_cooldown = 0.28
			atk_range = 42.0
			atk_dmg = 38.0
			wav = _pistol_wav
		_:
			_attack_cooldown = 0.38
			atk_range = 1.9
			atk_dmg = 18.0
			wav = _punch_wav
	_attack_anim_timer = 0.22
	if weapon_slot == 0:
		_punch_toggle = not _punch_toggle
	if _attack_player != null and wav != null and is_inside_tree():
		_attack_player.stream = wav
		_attack_player.play()
	var origin: Vector3 = _get_pos() + Vector3(0.0, 1.35, 0.0)
	var dir: Vector3 = (-_visual_root.global_transform.basis.z if (_visual_root != null and is_inside_tree()) else Vector3(0.0, 0.0, -1.0)).normalized()
	return {
		"fired": true,
		"slot": weapon_slot,
		"origin": origin,
		"dir": dir,
		"range": atk_range,
		"damage": atk_dmg,
	}


func apply_damage(amount: float) -> void:
	if amount <= 0.0:
		return
	var absorbed: float = minf(armor, amount)
	armor = maxf(0.0, armor - absorbed)
	var rem: float = amount - absorbed
	health = maxf(0.0, health - rem)


func heal(amount: float) -> void:
	if amount <= 0.0:
		return
	health = minf(max_health, health + amount)


func is_wasted() -> bool:
	return health <= 0.0


func respawn_clean(pos: Vector3) -> void:
	health = max_health
	armor = 0.0
	stamina = max_stamina
	exhausted = false
	velocity = Vector3.ZERO
	state = MoveState.IDLE
	physics_frozen = false
	in_vehicle = false
	visible = true
	_set_pos(pos)
	floor_safety_y = pos.y - 0.5


static func _create_attack_wav(slot: int) -> AudioStreamWAV:
	var sample_rate: int = 22050
	var duration_s: float = 0.14 if slot != 2 else 0.18
	var num_samples: int = int(sample_rate * duration_s)
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(num_samples)
	var mean_acc: float = 0.0
	var rng_state: int = 1337 + slot * 97
	for i: int in range(num_samples):
		var t: float = float(i) / float(sample_rate)
		rng_state = (rng_state * 1664525 + 1013904223) & 0x7FFFFFFF
		var noise: float = (float(rng_state) / 1073741823.5) - 1.0
		var s: float = 0.0
		if slot == 0:
			var env: float = exp(-t * 24.0)
			s = (sin(TAU * 115.0 * t) * 0.55 + noise * 0.45) * env * 0.36
		elif slot == 1:
			var env: float = exp(-t * 18.0)
			s = (sin(TAU * 420.0 * t) * 0.45 + sin(TAU * 890.0 * t) * 0.30 + noise * 0.25) * env * 0.38
		else:
			var env: float = exp(-t * 28.0)
			s = (noise * 0.72 + sin(TAU * 180.0 * t) * 0.28) * env * 0.40
		samples[i] = s
		mean_acc += s
	var dc: float = mean_acc / float(maxi(1, num_samples))
	var peak: float = 0.0001
	for i: int in range(num_samples):
		samples[i] -= dc
		peak = maxf(peak, absf(samples[i]))
	var scale_f: float = minf(1.0, 0.40 / peak)
	var pcm: PackedByteArray = PackedByteArray()
	pcm.resize(num_samples * 2)
	for i: int in range(num_samples):
		var v: int = clampi(int(roundf(samples[i] * scale_f * 32767.0)), -32768, 32767)
		pcm[i * 2] = v & 0xFF
		pcm[i * 2 + 1] = (v >> 8) & 0xFF
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = sample_rate
	wav.stereo = false
	wav.data = pcm
	return wav


func _exit_tree() -> void:
	var nodes_to_free: Array[Node] = [
		_pipe_mesh,
		_pistol_mesh,
		_weapon_pivot,
		_attack_player,
		_footstep_player,
		_land_player,
		_flashlight,
		_blob_shadow,
		_char_rig,
		_visual_root,
		_collision_shape,
	]
	for n: Node in nodes_to_free:
		if n != null and is_instance_valid(n) and not n.is_queued_for_deletion():
			n.queue_free()
