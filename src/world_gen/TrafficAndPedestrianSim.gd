class_name TrafficAndPedestrianSim
extends Node3D

const MAX_TRAFFIC_CARS: int = 10
const MAX_PEDS: int = 14
const CAR_SPEED_MPS: float = 9.5
const PED_SPEED_MPS: float = 1.45
const HAZARD_DIST_M: float = 7.5
const MAX_NEAR_CAR_COLLIDERS: int = 4
const NEAR_CAR_COLLIDER_DIST_SQ: float = 2500.0 # 50m radius

const CAR_PALETTE: Array[Color] = [
	Color(0.85, 0.85, 0.83, 1.0),
	Color(0.66, 0.68, 0.70, 1.0),
	Color(0.24, 0.26, 0.29, 1.0),
	Color(0.54, 0.20, 0.19, 1.0),
	Color(0.20, 0.34, 0.52, 1.0),
	Color(0.82, 0.62, 0.16, 1.0),
	Color(0.22, 0.36, 0.28, 1.0),
	Color(0.90, 0.91, 0.93, 1.0),
]

const PED_PALETTE: Array[Color] = [
	Color(0.16, 0.30, 0.58, 1.0), # Adana Demirspor blue
	Color(0.72, 0.26, 0.22, 1.0), # Terracotta red
	Color(0.26, 0.46, 0.32, 1.0), # Olive green
	Color(0.82, 0.62, 0.24, 1.0), # Adana citrus mustard
	Color(0.42, 0.34, 0.52, 1.0), # Plum
	Color(0.84, 0.82, 0.76, 1.0), # Linen cream
	Color(0.18, 0.48, 0.52, 1.0), # Mediterranean teal
	Color(0.56, 0.22, 0.28, 1.0), # Burgundy
	Color(0.24, 0.25, 0.28, 1.0), # Charcoal
	Color(0.76, 0.42, 0.20, 1.0), # Burnt orange
]

var _car_mmi: MultiMeshInstance3D
var _car_mm: MultiMesh
var _type_mmis: Dictionary = {} # vtype -> MultiMeshInstance3D
var _type_mms: Dictionary = {}  # vtype -> MultiMesh
var _ped_mmi: MultiMeshInstance3D
var _ped_mm: MultiMesh

var _car_bodies: Array[AnimatableBody3D] = []
var _car_col_shapes: Array[CollisionShape3D] = []
var _car_shapes: Array[BoxShape3D] = []

var _valid_segs: Array[Dictionary] = []
var _car_agents: Array[Dictionary] = []
var _ped_agents: Array[Dictionary] = []
var _heights_lookup: Callable = Callable()
var _traffic_light_t: float = 0.0
var _scratch_type_xforms: Dictionary = {}
var _scratch_type_cols: Dictionary = {}


func _ready() -> void:
	_ensure_pools()


func _exit_tree() -> void:
	shutdown()


func _ensure_pools() -> void:
	if _type_mmis.is_empty():
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.roughness = 0.36
		mat.metallic = 0.26

		var types: Array[int] = [
			VehicleMeshFactory.VehicleType.SEDAN,
			VehicleMeshFactory.VehicleType.HATCHBACK,
			VehicleMeshFactory.VehicleType.DOLMUS_VAN,
			VehicleMeshFactory.VehicleType.PICKUP,
			VehicleMeshFactory.VehicleType.POLICE,
		]
		for vt: int in types:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.instance_count = MAX_TRAFFIC_CARS
			mm.visible_instance_count = 0
			mm.mesh = VehicleMeshFactory.build_static_merged_vehicle(vt, Color.WHITE)

			var mmi := MultiMeshInstance3D.new()
			mmi.name = "TrafficPool_%d" % vt
			mmi.multimesh = mm
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.material_override = mat
			add_child(mmi)
			_type_mms[vt] = mm
			_type_mmis[vt] = mmi

		_car_mm = _type_mms[VehicleMeshFactory.VehicleType.SEDAN] as MultiMesh
		_car_mmi = _type_mmis[VehicleMeshFactory.VehicleType.SEDAN] as MultiMeshInstance3D

	if _ped_mmi == null:
		_ped_mm = MultiMesh.new()
		_ped_mm.transform_format = MultiMesh.TRANSFORM_3D
		_ped_mm.use_colors = true
		_ped_mm.use_custom_data = true
		_ped_mm.instance_count = MAX_PEDS
		_ped_mm.visible_instance_count = 0
		_ped_mm.mesh = _build_pedestrian_mesh()

		_ped_mmi = MultiMeshInstance3D.new()
		_ped_mmi.name = "AmbientPedestrians"
		_ped_mmi.multimesh = _ped_mm
		_ped_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ped_shader := Shader.new()
		ped_shader.code = """shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

void vertex() {
	float limb_id = UV.x;
	float dist = UV.y;
	float spd = INSTANCE_CUSTOM.r;
	float phase = INSTANCE_CUSTOM.g;
	float knockdown = INSTANCE_CUSTOM.a;

	if (limb_id > 0.5 && knockdown < 0.5 && spd > 0.05) {
		float freq = 5.5 + spd * 1.4;
		float amp = clamp(spd * 0.22, 0.0, 0.65);
		float dir = 1.0;
		if (limb_id > 1.5 && limb_id < 2.5) {
			dir = -1.0;
		} else if (limb_id > 2.5 && limb_id < 3.5) {
			dir = -1.0;
		}
		float ang = sin(TIME * freq + phase) * amp * dir;
		VERTEX.z += -dist * sin(ang);
		VERTEX.y += dist * (1.0 - cos(ang));
	}
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.78;
}
"""
		var ped_mat := ShaderMaterial.new()
		ped_mat.shader = ped_shader
		_ped_mmi.material_override = ped_mat
		add_child(_ped_mmi)

	if _car_bodies.is_empty():
		for i: int in range(MAX_TRAFFIC_CARS):
			var body := AnimatableBody3D.new()
			body.name = "TrafficCarBody_%d" % i
			body.collision_layer = 2
			body.collision_mask = 1 | 2
			body.sync_to_physics = false
			var col_shape := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = Vector3(1.85, 1.45, 4.3)
			col_shape.shape = box
			col_shape.position = Vector3(0.0, 0.725, 0.0)
			col_shape.disabled = true
			body.add_child(col_shape)
			add_child(body)
			_car_bodies.append(body)
			_car_col_shapes.append(col_shape)
			_car_shapes.append(box)


func configure_meshes(car_mesh: ArrayMesh, car_mat: Material) -> void:
	_ensure_pools()
	if car_mesh != null and _type_mms.has(VehicleMeshFactory.VehicleType.SEDAN):
		(_type_mms[VehicleMeshFactory.VehicleType.SEDAN] as MultiMesh).mesh = car_mesh
	if car_mat != null and _type_mmis.has(VehicleMeshFactory.VehicleType.SEDAN):
		(_type_mmis[VehicleMeshFactory.VehicleType.SEDAN] as MultiMeshInstance3D).material_override = car_mat


func rebuild_paths(road_segments: Array[Dictionary], heights_lookup: Callable) -> void:
	_ensure_pools()
	_heights_lookup = heights_lookup
	_car_agents.clear()
	_ped_agents.clear()
	_valid_segs.clear()

	for seg: Dictionary in road_segments:
		var p0: Vector3 = seg.get("p0", Vector3.ZERO)
		var p1: Vector3 = seg.get("p1", Vector3.ZERO)
		var flat_len: float = Vector2(p1.x - p0.x, p1.z - p0.z).length()
		if flat_len >= 8.0:
			_valid_segs.append(seg)

	if _valid_segs.is_empty():
		for mm_v: Variant in _type_mms.values():
			(mm_v as MultiMesh).visible_instance_count = 0
		if _ped_mm != null:
			_ped_mm.visible_instance_count = 0
		for cs: CollisionShape3D in _car_col_shapes:
			cs.disabled = true
		return

	var car_count: int = mini(MAX_TRAFFIC_CARS, _valid_segs.size())
	var spawn_types: Array[int] = [
		VehicleMeshFactory.VehicleType.SEDAN,
		VehicleMeshFactory.VehicleType.HATCHBACK,
		VehicleMeshFactory.VehicleType.DOLMUS_VAN,
		VehicleMeshFactory.VehicleType.PICKUP,
		VehicleMeshFactory.VehicleType.SEDAN,
		VehicleMeshFactory.VehicleType.DOLMUS_VAN,
		VehicleMeshFactory.VehicleType.HATCHBACK,
		VehicleMeshFactory.VehicleType.POLICE,
	]
	for i: int in range(car_count):
		var seg: Dictionary = _valid_segs[(i * 7) % _valid_segs.size()]
		var p0: Vector3 = seg.get("p0", Vector3.ZERO)
		var p1: Vector3 = seg.get("p1", Vector3.ZERO)
		var hw: float = float(seg.get("half_w", 3.5))
		var vt: int = spawn_types[i % spawn_types.size()]
		var t: float = fmod(0.15 + float(i) * 0.23, 1.0)
		var col: Color = Color(0.92, 0.93, 0.95, 1.0) if vt == VehicleMeshFactory.VehicleType.POLICE else CAR_PALETTE[i % CAR_PALETTE.size()]
		var init_pos: Vector3 = p0.lerp(p1, t)
		_car_agents.append({
			"p0": p0,
			"p1": p1,
			"hw": hw,
			"t": t,
			"dir": 1.0 if (i % 2 == 0) else -1.0,
			"speed": CAR_SPEED_MPS * (0.85 + float(i % 3) * 0.14),
			"in_hazard": false,
			"nudge_t": 0.0,
			"nudge_yaw": 0.0,
			"vtype": vt,
			"color": col,
			"pos": init_pos,
			"yaw": 0.0,
			"y_base": init_pos.y,
			"y_sample_pos": Vector2(1e9, 1e9),
		})

	var ped_count: int = mini(MAX_PEDS, _valid_segs.size() * 2)
	for i: int in range(ped_count):
		var seg: Dictionary = _valid_segs[(i * 5) % _valid_segs.size()]
		var p0: Vector3 = seg.get("p0", Vector3.ZERO)
		var p1: Vector3 = seg.get("p1", Vector3.ZERO)
		var hw: float = float(seg.get("half_w", 3.5))
		var t: float = fmod(0.1 + float(i) * 0.19, 1.0)
		var init_ped_pos: Vector3 = p0.lerp(p1, t)
		_ped_agents.append({
			"p0": p0,
			"p1": p1,
			"hw": hw,
			"t": t,
			"dir": 1.0 if (i % 2 == 0) else -1.0,
			"side": 1.0 if (i % 3 != 0) else -1.0,
			"speed": PED_SPEED_MPS * (0.88 + float(i % 4) * 0.08),
			"panic_t": 0.0,
			"knockdown_t": 0.0,
			"pos": init_ped_pos,
			"y_base": init_ped_pos.y,
			"y_sample_pos": Vector2(1e9, 1e9),
			"sidestep": 0.0,
		})
		_ped_mm.set_instance_color(i, PED_PALETTE[i % PED_PALETTE.size()])
	_ped_mm.visible_instance_count = ped_count


func rebase_by(shift: Vector3) -> void:
	for s: Dictionary in _valid_segs:
		s["p0"] = (s["p0"] as Vector3) + shift
		s["p1"] = (s["p1"] as Vector3) + shift
	for a: Dictionary in _car_agents:
		a["p0"] = (a["p0"] as Vector3) + shift
		a["p1"] = (a["p1"] as Vector3) + shift
		a["pos"] = (a.get("pos", Vector3.ZERO) as Vector3) + shift
	for a: Dictionary in _ped_agents:
		a["p0"] = (a["p0"] as Vector3) + shift
		a["p1"] = (a["p1"] as Vector3) + shift
		a["pos"] = (a.get("pos", Vector3.ZERO) as Vector3) + shift


func trigger_panic_near(world_pos: Vector3, radius_m: float = 24.0) -> void:
	var r2: float = radius_m * radius_m
	for a: Dictionary in _ped_agents:
		var p: Vector3 = a.get("pos", Vector3.ZERO) as Vector3
		var dx: float = p.x - world_pos.x
		var dz: float = p.z - world_pos.z
		if dx * dx + dz * dz <= r2:
			a["panic_t"] = 4.5


func interact_with_world(driver_veh: VehicleController, player_pos: Vector3, melee_origin: Vector3, melee_dir: Vector3, melee_range: float, melee_dmg: float) -> Dictionary:
	var ped_hits: int = 0
	var car_bump: float = 0.0
	var cash_drop: int = 0
	var crime_severity: int = 0
	var hit_pos: Vector3 = player_pos

	if driver_veh != null and is_instance_valid(driver_veh) and not driver_veh.is_wrecked:
		var veh_pos: Vector3 = driver_veh.global_position if driver_veh.is_inside_tree() else driver_veh.position
		var veh_speed: float = driver_veh.speed_kmh
		if veh_speed > 12.0:
			for a: Dictionary in _car_agents:
				var cp: Vector3 = a.get("pos", Vector3.ZERO) as Vector3
				var d2: float = Vector2(cp.x - veh_pos.x, cp.z - veh_pos.z).length()
				if d2 < 3.4:
					var bump: float = clampf(veh_speed / 60.0, 0.2, 1.0)
					car_bump = maxf(car_bump, bump)
					a["nudge_t"] = 1.2
					a["nudge_yaw"] = 0.45 if (int(cp.x) % 2 == 0) else -0.45
					hit_pos = cp
			for a: Dictionary in _ped_agents:
				if float(a.get("knockdown_t", 0.0)) > 0.0:
					continue
				var pp: Vector3 = a.get("pos", Vector3.ZERO) as Vector3
				var d2: float = Vector2(pp.x - veh_pos.x, pp.z - veh_pos.z).length()
				if d2 < 2.3:
					a["knockdown_t"] = 4.5
					ped_hits += 1
					cash_drop += 35
					crime_severity = maxi(crime_severity, 2)
					hit_pos = pp
					trigger_panic_near(pp, 24.0)

	if melee_range > 0.0 and melee_dmg > 0.0:
		var mdir2: Vector2 = Vector2(melee_dir.x, melee_dir.z)
		if mdir2.length_squared() > 0.0001:
			mdir2 = mdir2.normalized()
		for a: Dictionary in _ped_agents:
			if float(a.get("knockdown_t", 0.0)) > 0.0:
				continue
			var pp: Vector3 = a.get("pos", Vector3.ZERO) as Vector3
			var to_ped: Vector2 = Vector2(pp.x - melee_origin.x, pp.z - melee_origin.z)
			var dist: float = to_ped.length()
			if dist <= melee_range:
				var in_cone: bool = true
				if dist > 0.25 and mdir2.length_squared() > 0.0001:
					in_cone = (to_ped / dist).dot(mdir2) >= 0.25
				if in_cone:
					a["knockdown_t"] = 3.5
					ped_hits += 1
					cash_drop += 15
					crime_severity = maxi(crime_severity, 1)
					hit_pos = pp
					trigger_panic_near(pp, 18.0)

	return {
		"ped_hits": ped_hits,
		"car_bump": car_bump,
		"cash_drop": cash_drop,
		"crime_severity": crime_severity,
		"hit_pos": hit_pos,
	}


func take_nearest_car_for_hijack(world_pos: Vector3, max_dist_m: float = 5.5) -> Dictionary:
	var best_idx: int = -1
	var best_d: float = max_dist_m
	for i: int in range(_car_agents.size()):
		var a: Dictionary = _car_agents[i]
		var cp: Vector3 = a.get("pos", Vector3.ZERO) as Vector3
		var d: float = Vector2(cp.x - world_pos.x, cp.z - world_pos.z).length()
		if d < best_d:
			best_d = d
			best_idx = i
	if best_idx < 0:
		return {}
	var chosen: Dictionary = _car_agents[best_idx]
	_car_agents.remove_at(best_idx)
	return {
		"found": true,
		"pos": chosen.get("pos", world_pos),
		"yaw": float(chosen.get("yaw", 0.0)),
		"vtype": int(chosen.get("vtype", VehicleMeshFactory.VehicleType.SEDAN)),
		"color": chosen.get("color", Color.WHITE),
		"was_moving": true,
	}


func get_car_blips_relative(player_pos: Vector3) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for a: Dictionary in _car_agents:
		var cp: Vector3 = a.get("pos", Vector3.ZERO) as Vector3
		out.append(Vector2(cp.x - player_pos.x, cp.z - player_pos.z))
	return out


func _advance_to_connected_segment(a: Dictionary, exit_pos: Vector3, fwd2: Vector2) -> bool:
	if _valid_segs.is_empty():
		return false
	var best_score: float = -999.0
	var best_seg: Dictionary = {}
	var best_dir: float = 1.0
	for seg: Dictionary in _valid_segs:
		var sp0: Vector3 = seg["p0"] as Vector3
		var sp1: Vector3 = seg["p1"] as Vector3
		var d0: float = Vector2(sp0.x - exit_pos.x, sp0.z - exit_pos.z).length()
		var d1: float = Vector2(sp1.x - exit_pos.x, sp1.z - exit_pos.z).length()
		if d0 > 5.0 and d1 > 5.0:
			continue
		var svec: Vector2 = Vector2(sp1.x - sp0.x, sp1.z - sp0.z).normalized()
		if d0 <= 5.0:
			var align0: float = fwd2.dot(svec)
			if align0 > -0.25 and align0 > best_score:
				best_score = align0
				best_seg = seg
				best_dir = 1.0
		if d1 <= 5.0:
			var align1: float = fwd2.dot(-svec)
			if align1 > -0.25 and align1 > best_score:
				best_score = align1
				best_seg = seg
				best_dir = -1.0
	if best_seg.is_empty():
		return false
	a["p0"] = best_seg["p0"]
	a["p1"] = best_seg["p1"]
	a["hw"] = float(best_seg.get("half_w", 3.5))
	a["dir"] = best_dir
	a["t"] = 0.04 if best_dir > 0.0 else 0.96
	return true


static func _vehicle_box_dims(vtype: int) -> Vector3:
	match vtype:
		VehicleMeshFactory.VehicleType.HATCHBACK:
			return Vector3(1.78, 1.45, 3.8)
		VehicleMeshFactory.VehicleType.DOLMUS_VAN:
			return Vector3(1.98, 2.05, 4.8)
		VehicleMeshFactory.VehicleType.PICKUP:
			return Vector3(1.95, 1.75, 4.7)
		VehicleMeshFactory.VehicleType.POLICE:
			return Vector3(1.88, 1.50, 4.4)
		_:
			return Vector3(1.85, 1.45, 4.3)


func step(delta: float, player_pos: Vector3, parked_cars: Array[Vector3] = [], driver_veh_pos: Vector3 = Vector3(1e9, 0.0, 1e9), _driver_veh_fwd: Vector3 = Vector3.ZERO, _driver_veh_spd: float = 0.0) -> bool:
	if _type_mmis.is_empty() or _ped_mm == null:
		return false

	_traffic_light_t += delta
	var ns_green: bool = fmod(_traffic_light_t, 18.0) < 9.0

	var new_hazard_triggered: bool = false
	for vt_k: Variant in _type_mms.keys():
		if not _scratch_type_xforms.has(vt_k):
			_scratch_type_xforms[vt_k] = [] as Array[Transform3D]
		else:
			(_scratch_type_xforms[vt_k] as Array).clear()
		if not _scratch_type_cols.has(vt_k):
			_scratch_type_cols[vt_k] = [] as Array[Color]
		else:
			(_scratch_type_cols[vt_k] as Array).clear()

	var enabled_colliders: int = 0

	for i: int in range(_car_agents.size()):
		var a: Dictionary = _car_agents[i]
		var p0: Vector3 = a["p0"]
		var p1: Vector3 = a["p1"]
		var hw: float = float(a["hw"])
		var dir_sign: float = float(a["dir"])
		var seg_vec: Vector2 = Vector2(p1.x - p0.x, p1.z - p0.z)
		var seg_len: float = maxf(seg_vec.length(), 0.1)
		var fwd2: Vector2 = (seg_vec / seg_len) * dir_sign
		var perp2: Vector2 = Vector2(-fwd2.y, fwd2.x)

		var t: float = float(a["t"])
		var pos2: Vector2 = Vector2(lerpf(p0.x, p1.x, t), lerpf(p0.z, p1.z, t)) + perp2 * (hw * 0.42)
		var y_base: float = float(a.get("y_base", lerpf(p0.y, p1.y, t)))
		var last_sample: Vector2 = a.get("y_sample_pos", Vector2(1e9, 1e9)) as Vector2
		if pos2.distance_squared_to(last_sample) >= 2.25:
			y_base = lerpf(p0.y, p1.y, t)
			if _heights_lookup.is_valid():
				y_base = float(_heights_lookup.call(pos2.x, pos2.y, y_base))
			a["y_base"] = y_base
			a["y_sample_pos"] = pos2

		var to_player: Vector2 = Vector2(player_pos.x - pos2.x, player_pos.z - pos2.y)
		var dist_to_player: float = to_player.length()
		var in_front: bool = dist_to_player < HAZARD_DIST_M and to_player.dot(fwd2) > 0.2
		var speed_scale: float = clampf((dist_to_player - 2.8) / 4.2, 0.0, 1.0) if in_front else 1.0

		# Driver vehicle awareness
		if driver_veh_pos.x < 1e8:
			var to_drv: Vector2 = Vector2(driver_veh_pos.x - pos2.x, driver_veh_pos.z - pos2.y)
			var drv_fwd: float = to_drv.dot(fwd2)
			var drv_lat: float = absf(to_drv.dot(perp2))
			if drv_fwd >= -1.5 and drv_fwd <= 11.0 and drv_lat < 3.4:
				speed_scale = minf(speed_scale, clampf((drv_fwd - 4.2) / 6.8, 0.0, 1.0))

		# Parked cars awareness
		for pc: Vector3 in parked_cars:
			var to_pc: Vector2 = Vector2(pc.x - pos2.x, pc.z - pos2.y)
			var pc_fwd: float = to_pc.dot(fwd2)
			var pc_lat: float = absf(to_pc.dot(perp2))
			if pc_fwd >= -1.5 and pc_fwd <= 11.0 and pc_lat < 3.4:
				speed_scale = minf(speed_scale, clampf((pc_fwd - 4.2) / 6.8, 0.0, 1.0))

		# Car-ahead & perpendicular cross-traffic check
		for j: int in range(_car_agents.size()):
			if i == j:
				continue
			var o_pos: Vector3 = _car_agents[j].get("pos", Vector3.ZERO) as Vector3
			var to_other: Vector2 = Vector2(o_pos.x - pos2.x, o_pos.z - pos2.y)
			var fwd_proj: float = to_other.dot(fwd2)
			var lat: float = absf(to_other.dot(perp2))
			if fwd_proj >= -1.5 and fwd_proj <= 11.0 and lat < 3.4:
				speed_scale = minf(speed_scale, clampf((fwd_proj - 4.2) / 6.8, 0.0, 1.0))

		var is_ns: bool = absf(fwd2.y) >= absf(fwd2.x)
		var near_end: bool = (dir_sign > 0.0 and t > 0.86) or (dir_sign < 0.0 and t < 0.14)
		if near_end and is_ns != ns_green:
			speed_scale = 0.0

		var nudge_t: float = float(a.get("nudge_t", 0.0))
		var nudge_yaw: float = 0.0
		if nudge_t > 0.0:
			nudge_t = maxf(0.0, nudge_t - delta)
			a["nudge_t"] = nudge_t
			speed_scale = minf(speed_scale, 0.25)
			nudge_yaw = float(a.get("nudge_yaw", 0.0)) * (nudge_t / 1.2)

		var was_hazard: bool = bool(a.get("in_hazard", false))
		if in_front and not was_hazard:
			new_hazard_triggered = true
		a["in_hazard"] = in_front

		t += (float(a["speed"]) * speed_scale * delta / seg_len) * dir_sign
		if t > 1.0:
			if not _advance_to_connected_segment(a, p1, fwd2):
				a["t"] = 1.0
				a["dir"] = -1.0
		elif t < 0.0:
			if not _advance_to_connected_segment(a, p0, fwd2):
				a["t"] = 0.0
				a["dir"] = 1.0
		else:
			a["t"] = t

		var yaw: float = atan2(-fwd2.x, -fwd2.y) + nudge_yaw
		var world_p: Vector3 = Vector3(pos2.x, y_base + 0.02, pos2.y)
		a["pos"] = world_p
		a["yaw"] = yaw
		var vt: int = int(a.get("vtype", VehicleMeshFactory.VehicleType.SEDAN))
		var xform := Transform3D(Basis(Vector3.UP, yaw), world_p)
		(_scratch_type_xforms[vt] as Array).append(xform)
		(_scratch_type_cols[vt] as Array).append(a.get("color", Color.WHITE) as Color)
		if i < _car_bodies.size():
			var near_player: bool = world_p.distance_squared_to(player_pos) <= NEAR_CAR_COLLIDER_DIST_SQ
			var near_driver: bool = driver_veh_pos.x < 1e8 and world_p.distance_squared_to(driver_veh_pos) <= NEAR_CAR_COLLIDER_DIST_SQ
			if enabled_colliders < MAX_NEAR_CAR_COLLIDERS and (near_player or near_driver):
				var dims: Vector3 = _vehicle_box_dims(vt)
				_car_shapes[i].size = dims
				_car_col_shapes[i].position = Vector3(0.0, dims.y * 0.5, 0.0)
				_car_col_shapes[i].disabled = false
				_car_bodies[i].transform = xform
				enabled_colliders += 1
			else:
				_car_col_shapes[i].disabled = true

	for k_unused: int in range(_car_agents.size(), _car_col_shapes.size()):
		_car_col_shapes[k_unused].disabled = true

	for vt_k: Variant in _type_mms.keys():
		var mm: MultiMesh = _type_mms[vt_k] as MultiMesh
		var xfs: Array = _scratch_type_xforms[vt_k] as Array
		var cols: Array = _scratch_type_cols[vt_k] as Array
		var cnt: int = mini(xfs.size(), mm.instance_count)
		mm.visible_instance_count = cnt
		for k: int in range(cnt):
			mm.set_instance_transform(k, xfs[k] as Transform3D)
			mm.set_instance_color(k, cols[k] as Color)

	for i: int in range(_ped_agents.size()):
		var a: Dictionary = _ped_agents[i]
		var p0: Vector3 = a["p0"]
		var p1: Vector3 = a["p1"]
		var hw: float = float(a["hw"])
		var dir_sign: float = float(a["dir"])
		var side_sign: float = float(a["side"])
		var seg_vec: Vector2 = Vector2(p1.x - p0.x, p1.z - p0.z)
		var seg_len: float = maxf(seg_vec.length(), 0.1)
		var fwd2: Vector2 = (seg_vec / seg_len) * dir_sign
		var perp2: Vector2 = Vector2(-fwd2.y, fwd2.x)

		var knockdown_t: float = float(a.get("knockdown_t", 0.0))
		var panic_t: float = float(a.get("panic_t", 0.0))
		var spd_mult: float = 1.0
		if knockdown_t > 0.0:
			knockdown_t = maxf(0.0, knockdown_t - delta)
			a["knockdown_t"] = knockdown_t
			spd_mult = 0.0
		elif panic_t > 0.0:
			panic_t = maxf(0.0, panic_t - delta)
			a["panic_t"] = panic_t
			spd_mult = 2.4

		var cur_pos: Vector3 = a.get("pos", p0.lerp(p1, float(a["t"])))
		var t: float = float(a["t"])

		# Curb pause when a fast traffic car or player car (< 7.5m approaching) is crossing their path
		if spd_mult > 0.0 and (t < 0.08 or t > 0.92):
			if _driver_veh_spd > 4.0 and driver_veh_pos.distance_squared_to(cur_pos) < 56.25:
				if (cur_pos - driver_veh_pos).dot(_driver_veh_fwd) > 0.0:
					spd_mult = 0.0
			if spd_mult > 0.0 and cur_pos.distance_squared_to(player_pos) <= 5625.0:
				for c: Dictionary in _car_agents:
					var c_spd: float = float(c.get("speed", 0.0))
					if c_spd > 4.0:
						var c_pos: Vector3 = c.get("pos", Vector3.ZERO)
						if c_pos.distance_squared_to(cur_pos) < 56.25:
							var c_p0: Vector3 = c["p0"]
							var c_p1: Vector3 = c["p1"]
							var c_fwd: Vector3 = (c_p1 - c_p0).normalized() * float(c.get("dir", 1.0))
							if (cur_pos - c_pos).dot(c_fwd) > 0.0:
								spd_mult = 0.0
								break

		var eff_speed: float = float(a["speed"]) * spd_mult
		t += (eff_speed * delta / seg_len) * dir_sign
		if t > 1.0 or t < 0.0:
			var end_pt: Vector3 = p1 if t > 1.0 else p0
			var switched: bool = false
			for seg: Dictionary in _valid_segs:
				var sp0: Vector3 = seg.get("p0", Vector3.ZERO)
				var sp1: Vector3 = seg.get("p1", Vector3.ZERO)
				if sp0.is_equal_approx(p0) and sp1.is_equal_approx(p1):
					continue
				var d0: float = sp0.distance_squared_to(end_pt)
				var d1: float = sp1.distance_squared_to(end_pt)
				if d0 < 144.0 or d1 < 144.0:
					a["p0"] = sp0
					a["p1"] = sp1
					a["hw"] = float(seg.get("half_w", 3.5))
					p0 = sp0
					p1 = sp1
					hw = float(a["hw"])
					if d0 <= d1:
						t = 0.0
						a["dir"] = 1.0
					else:
						t = 1.0
						a["dir"] = -1.0
					dir_sign = float(a["dir"])
					seg_vec = Vector2(p1.x - p0.x, p1.z - p0.z)
					seg_len = maxf(seg_vec.length(), 0.1)
					fwd2 = (seg_vec / seg_len) * dir_sign
					perp2 = Vector2(-fwd2.y, fwd2.x)
					switched = true
					break
			if not switched:
				t = clampf(t, 0.0, 1.0)
				a["dir"] = -dir_sign
		a["t"] = t

		var base_pos2: Vector2 = Vector2(lerpf(p0.x, p1.x, t), lerpf(p0.z, p1.z, t)) + perp2 * ((hw + 0.85) * side_sign)

		# Lateral vehicle dodge (sidestep) away from any approaching vehicle within 4.0m
		var target_sidestep: float = 0.0
		if knockdown_t <= 0.0:
			if driver_veh_pos.distance_squared_to(cur_pos) < 16.0:
				var to_ped: Vector2 = base_pos2 - Vector2(driver_veh_pos.x, driver_veh_pos.z)
				target_sidestep = (1.0 if to_ped.dot(perp2) >= 0.0 else -1.0) * 1.1
			else:
				for c: Dictionary in _car_agents:
					var c_pos: Vector3 = c.get("pos", Vector3.ZERO)
					if c_pos.distance_squared_to(cur_pos) < 16.0:
						var to_ped: Vector2 = base_pos2 - Vector2(c_pos.x, c_pos.z)
						target_sidestep = (1.0 if to_ped.dot(perp2) >= 0.0 else -1.0) * 1.1
						break
		var sidestep: float = lerpf(float(a.get("sidestep", 0.0)), target_sidestep, minf(1.0, delta * 8.0))
		a["sidestep"] = sidestep
		var pos2: Vector2 = base_pos2 + perp2 * sidestep

		# y_base caching (sample height lookup only when moved >= 1.5m)
		var last_sample: Vector2 = a.get("y_sample_pos", Vector2(1e9, 1e9))
		var y_base: float = float(a.get("y_base", lerpf(p0.y, p1.y, t)))
		if pos2.distance_squared_to(last_sample) >= 2.25:
			y_base = lerpf(p0.y, p1.y, t)
			if _heights_lookup.is_valid():
				y_base = float(_heights_lookup.call(pos2.x, pos2.y, y_base))
			a["y_base"] = y_base
			a["y_sample_pos"] = pos2

		var world_p: Vector3 = Vector3(pos2.x, y_base + 0.20, pos2.y)
		a["pos"] = world_p
		var yaw: float = atan2(fwd2.x, fwd2.y)
		var ped_basis: Basis = Basis(Vector3.UP, yaw)
		var base_col: Color = PED_PALETTE[i % PED_PALETTE.size()]
		if knockdown_t > 0.0:
			ped_basis = ped_basis * Basis(Vector3.RIGHT, PI * 0.48)
			var fade: float = clampf(knockdown_t / 1.5, 0.25, 1.0)
			_ped_mm.set_instance_color(i, Color(base_col.r * fade, base_col.g * fade, base_col.b * fade, fade))
		else:
			_ped_mm.set_instance_color(i, base_col)
		var xform := Transform3D(ped_basis, world_p)
		_ped_mm.set_instance_transform(i, xform)
		_ped_mm.set_instance_custom_data(i, Color(eff_speed, float(i) * 1.37, 0.0, 1.0 if knockdown_t > 0.0 else 0.0))

	return new_hazard_triggered


func shutdown() -> void:
	_car_agents.clear()
	_ped_agents.clear()
	_valid_segs.clear()
	for mmi_v: Variant in _type_mmis.values():
		var mmi: MultiMeshInstance3D = mmi_v as MultiMeshInstance3D
		if mmi != null:
			if mmi.get_parent() == self:
				remove_child(mmi)
			mmi.free()
	_type_mmis.clear()
	_type_mms.clear()
	_car_mmi = null
	_car_mm = null
	if _ped_mmi != null:
		if _ped_mmi.get_parent() == self:
			remove_child(_ped_mmi)
		_ped_mmi.free()
		_ped_mmi = null
	_ped_mm = null
	for body: AnimatableBody3D in _car_bodies:
		if is_instance_valid(body):
			if body.get_parent() == self:
				remove_child(body)
			body.free()
	_car_bodies.clear()
	_car_col_shapes.clear()
	_car_shapes.clear()
	_scratch_type_xforms.clear()
	_scratch_type_cols.clear()


static func _build_pedestrian_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var jacket_col := Color(0.95, 0.95, 0.95, 1.0)
	var legs_col := Color(0.24, 0.26, 0.30, 1.0)
	var skin_col := Color(0.84, 0.68, 0.56, 1.0)
	# Torso & head (limb_id = 0.0)
	_append_box(st, Vector3(0.0, 1.12, 0.0), Vector3(0.40, 0.56, 0.22), jacket_col, 0.0, 0.0)
	_append_box(st, Vector3(0.0, 1.54, 0.0), Vector3(0.22, 0.24, 0.22), skin_col, 0.0, 0.0)
	# Left & right arms (limb_id = 1.0, 2.0, shoulder pivot_y = 1.36)
	_append_box(st, Vector3(-0.27, 1.09, 0.0), Vector3(0.13, 0.54, 0.14), jacket_col, 1.0, 1.36)
	_append_box(st, Vector3(0.27, 1.09, 0.0), Vector3(0.13, 0.54, 0.14), jacket_col, 2.0, 1.36)
	# Left & right legs (limb_id = 3.0, 4.0, hip pivot_y = 0.84)
	_append_box(st, Vector3(-0.10, 0.42, 0.0), Vector3(0.15, 0.84, 0.17), legs_col, 3.0, 0.84)
	_append_box(st, Vector3(0.10, 0.42, 0.0), Vector3(0.15, 0.84, 0.17), legs_col, 4.0, 0.84)
	return st.commit()


static func _append_box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color, limb_id: float, pivot_y: float) -> void:
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var hz := size.z * 0.5
	var p000 := center + Vector3(-hx, -hy, -hz)
	var p100 := center + Vector3(hx, -hy, -hz)
	var p101 := center + Vector3(hx, -hy, hz)
	var p001 := center + Vector3(-hx, -hy, hz)
	var p010 := center + Vector3(-hx, hy, -hz)
	var p110 := center + Vector3(hx, hy, -hz)
	var p111 := center + Vector3(hx, hy, hz)
	var p011 := center + Vector3(-hx, hy, hz)
	_append_quad(st, p000, p010, p110, p100, Vector3.FORWARD, col, limb_id, pivot_y)
	_append_quad(st, p101, p111, p011, p001, Vector3.BACK, col, limb_id, pivot_y)
	_append_quad(st, p001, p011, p010, p000, Vector3.LEFT, col, limb_id, pivot_y)
	_append_quad(st, p100, p110, p111, p101, Vector3.RIGHT, col, limb_id, pivot_y)
	_append_quad(st, p010, p011, p111, p110, Vector3.UP, col, limb_id, pivot_y)
	_append_quad(st, p001, p000, p100, p101, Vector3.DOWN, col, limb_id, pivot_y)


static func _append_quad(st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3, n: Vector3, col: Color, limb_id: float, pivot_y: float) -> void:
	var verts: Array[Vector3] = [v0, v1, v2, v0, v2, v3]
	for v: Vector3 in verts:
		var dist: float = maxf(0.0, pivot_y - v.y) if limb_id > 0.5 else 0.0
		st.set_uv(Vector2(limb_id, dist))
		st.set_normal(n)
		st.set_color(col)
		st.add_vertex(v)
