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

var state: MoveState = MoveState.IDLE
var stamina: float = 100.0
var exhausted: bool = false

var _collision_shape: CollisionShape3D
var _capsule: CapsuleShape3D
var _visual_root: Node3D
var _blob_shadow: MeshInstance3D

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


func _physics_process(delta: float) -> void:
	step_movement(delta, 0.0)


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


func step_movement(delta: float, camera_yaw_rad: float = 0.0) -> void:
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
		var swim_dir: Vector3 = _camera_relative_dir(move_input, camera_yaw_rad)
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

	# Hard-fall stumble detection on landing
	if on_floor_now and not _was_on_floor:
		if -_last_air_vy > HARD_FALL_SPEED:
			state = MoveState.STUMBLE_RAGDOLL
			_stumble_timer = 1.2
			velocity = Vector3.ZERO
			_was_on_floor = true
			return

	# Stamina update
	var can_sprint: bool = (not exhausted) and want_sprint and move_input.length() > 0.1 and not want_crouch and on_floor_now
	_update_stamina(can_sprint, delta)
	var sprinting: bool = can_sprint and not exhausted

	# Crouch capsule height
	var target_h: float = CROUCH_HEIGHT if (want_crouch and on_floor_now) else STAND_HEIGHT
	if _capsule != null and _collision_shape != null:
		_capsule.height = move_toward(_capsule.height, target_h, 4.0 * delta)
		_collision_shape.position.y = _capsule.height * 0.5
	if _visual_root != null:
		_visual_root.scale.y = _capsule.height / STAND_HEIGHT

	# Horizontal movement
	var move_dir: Vector3 = _camera_relative_dir(move_input, camera_yaw_rad)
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
	forward.y = 0.0
	if forward.length_squared() < 0.001:
		forward = Vector3.FORWARD
	forward = forward.normalized()

	# Probe obstacle in front at waist height (0.4m..1.5m)
	var low_origin: Vector3 = global_position + Vector3(0.0, 0.75, 0.0)
	var low_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(low_origin, low_origin + forward * 0.9)
	low_query.exclude = [get_rid()]
	var low_hit: Dictionary = space.intersect_ray(low_query)
	if low_hit.is_empty():
		return false

	# Ensure clear space above obstacle (1.6m)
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


func _camera_relative_dir(move_input: Vector2, camera_yaw_rad: float) -> Vector3:
	if move_input.length_squared() < 0.0001:
		return Vector3.ZERO
	var raw: Vector3 = Vector3(move_input.x, 0.0, move_input.y)
	return raw.rotated(Vector3.UP, camera_yaw_rad).normalized()


func _update_facing(move_dir: Vector3, delta: float) -> void:
	if _visual_root == null or move_dir.length_squared() < 0.001:
		return
	var target_yaw: float = atan2(-move_dir.x, -move_dir.z)
	_visual_root.rotation.y = lerp_angle(_visual_root.rotation.y, target_yaw, clampf(12.0 * delta, 0.0, 1.0))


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
		_visual_root = Node3D.new()
		_visual_root.name = "VisualRoot"
		add_child(_visual_root)

		var jacket_mat: StandardMaterial3D = StandardMaterial3D.new()
		jacket_mat.albedo_color = Color("#2F4663")
		var shirt_mat: StandardMaterial3D = StandardMaterial3D.new()
		shirt_mat.albedo_color = Color("#DEDCD7")
		var skin_mat: StandardMaterial3D = StandardMaterial3D.new()
		skin_mat.albedo_color = Color("#B8AFA2")

		_add_box_part(_visual_root, "Legs", Vector3(0.36, 0.80, 0.22), Vector3(0.0, 0.40, 0.0), shirt_mat)
		_add_box_part(_visual_root, "Torso", Vector3(0.44, 0.62, 0.25), Vector3(0.0, 1.09, 0.0), jacket_mat)
		_add_box_part(_visual_root, "ArmL", Vector3(0.14, 0.54, 0.16), Vector3(-0.30, 1.06, 0.0), jacket_mat)
		_add_box_part(_visual_root, "ArmR", Vector3(0.14, 0.54, 0.16), Vector3(0.30, 1.06, 0.0), jacket_mat)
		_add_box_part(_visual_root, "Neck", Vector3(0.14, 0.12, 0.14), Vector3(0.0, 1.42, 0.0), skin_mat)
		_add_box_part(_visual_root, "Head", Vector3(0.25, 0.27, 0.25), Vector3(0.0, 1.58, 0.0), skin_mat)

	if _blob_shadow == null:
		_blob_shadow = get_node_or_null("BlobShadow") as MeshInstance3D
	if _blob_shadow == null:
		_blob_shadow = MeshInstance3D.new()
		_blob_shadow.name = "BlobShadow"
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(1.0, 1.0)
		_blob_shadow.mesh = quad
		_blob_shadow.rotation_degrees.x = -90.0
		_blob_shadow.position = Vector3(0.0, 0.025, 0.0)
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


static func _add_box_part(parent: Node3D, part_name: String, size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = part_name
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
