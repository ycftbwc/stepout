class_name TrafficAndPedestrianSim
extends Node3D

const MAX_TRAFFIC_CARS: int = 10
const MAX_PEDS: int = 14
const CAR_SPEED_MPS: float = 9.5
const PED_SPEED_MPS: float = 1.45
const HAZARD_DIST_M: float = 7.5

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

var _valid_segs: Array[Dictionary] = []
var _car_agents: Array[Dictionary] = []
var _ped_agents: Array[Dictionary] = []
var _heights_lookup: Callable = Callable()
var _traffic_light_t: float = 0.0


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
		_ped_mm.instance_count = MAX_PEDS
		_ped_mm.visible_instance_count = 0
		_ped_mm.mesh = _build_pedestrian_mesh()

		_ped_mmi = MultiMeshInstance3D.new()
		_ped_mmi.name = "AmbientPedestrians"
		_ped_mmi.multimesh = _ped_mm
		_ped_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ped_mat := StandardMaterial3D.new()
		ped_mat.vertex_color_use_as_albedo = true
		ped_mat.roughness = 0.78
		_ped_mmi.material_override = ped_mat
		add_child(_ped_mmi)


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
			"pos": p0.lerp(p1, t),
			"yaw": 0.0,
		})

	var ped_count: int = mini(MAX_PEDS, _valid_segs.size() * 2)
	for i: int in range(ped_count):
		var seg: Dictionary = _valid_segs[(i * 5) % _valid_segs.size()]
		var p0: Vector3 = seg.get("p0", Vector3.ZERO)
		var p1: Vector3 = seg.get("p1", Vector3.ZERO)
		var hw: float = float(seg.get("half_w", 3.5))
		var t: float = fmod(0.1 + float(i) * 0.19, 1.0)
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
			"pos": p0.lerp(p1, t),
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


func step(delta: float, player_pos: Vector3) -> bool:
	if _type_mmis.is_empty() or _ped_mm == null:
		return false

	_traffic_light_t += delta
	var ns_green: bool = fmod(_traffic_light_t, 18.0) < 9.0

	var new_hazard_triggered: bool = false
	var per_type_xforms: Dictionary = {}
	var per_type_cols: Dictionary = {}
	for vt_k: Variant in _type_mms.keys():
		per_type_xforms[vt_k] = [] as Array[Transform3D]
		per_type_cols[vt_k] = [] as Array[Color]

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
		var y_base: float = lerpf(p0.y, p1.y, t)
		if _heights_lookup.is_valid():
			y_base = float(_heights_lookup.call(pos2.x, pos2.y, y_base))

		var to_player: Vector2 = Vector2(player_pos.x - pos2.x, player_pos.z - pos2.y)
		var dist_to_player: float = to_player.length()
		var in_front: bool = dist_to_player < HAZARD_DIST_M and to_player.dot(fwd2) > 0.2
		var speed_scale: float = clampf((dist_to_player - 2.8) / 4.2, 0.0, 1.0) if in_front else 1.0

		# Car-ahead spacing check so traffic queues instead of ghosting through itself
		for j: int in range(_car_agents.size()):
			if i == j:
				continue
			var o_pos: Vector3 = _car_agents[j].get("pos", Vector3.ZERO) as Vector3
			var to_other: Vector2 = Vector2(o_pos.x - pos2.x, o_pos.z - pos2.y)
			var od: float = to_other.length()
			if od < 8.5 and to_other.dot(fwd2) > 0.55 * od:
				speed_scale = minf(speed_scale, clampf((od - 5.2) / 3.3, 0.0, 1.0))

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
		(per_type_xforms[vt] as Array).append(xform)
		(per_type_cols[vt] as Array).append(a.get("color", Color.WHITE) as Color)

	for vt_k: Variant in _type_mms.keys():
		var mm: MultiMesh = _type_mms[vt_k] as MultiMesh
		var xfs: Array = per_type_xforms[vt_k] as Array
		var cols: Array = per_type_cols[vt_k] as Array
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

		var t: float = float(a["t"])
		t += (float(a["speed"]) * spd_mult * delta / seg_len) * dir_sign
		if t > 1.0:
			t = 1.0
			a["dir"] = -1.0
		elif t < 0.0:
			t = 0.0
			a["dir"] = 1.0
		a["t"] = t

		var pos2: Vector2 = Vector2(lerpf(p0.x, p1.x, t), lerpf(p0.z, p1.z, t)) + perp2 * ((hw + 0.85) * side_sign)
		var y_base: float = lerpf(p0.y, p1.y, t)
		if _heights_lookup.is_valid():
			y_base = float(_heights_lookup.call(pos2.x, pos2.y, y_base))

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


static func _build_pedestrian_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var jacket_col := Color(0.95, 0.95, 0.95, 1.0)
	var legs_col := Color(0.24, 0.26, 0.30, 1.0)
	var skin_col := Color(0.84, 0.68, 0.56, 1.0)
	_append_box(st, Vector3(0.0, 0.42, 0.0), Vector3(0.32, 0.84, 0.20), legs_col)
	_append_box(st, Vector3(0.0, 1.12, 0.0), Vector3(0.42, 0.58, 0.24), jacket_col)
	_append_box(st, Vector3(0.0, 1.56, 0.0), Vector3(0.22, 0.24, 0.22), skin_col)
	return st.commit()


static func _append_box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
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
	_append_quad(st, p000, p010, p110, p100, Vector3.FORWARD, col)
	_append_quad(st, p101, p111, p011, p001, Vector3.BACK, col)
	_append_quad(st, p001, p011, p010, p000, Vector3.LEFT, col)
	_append_quad(st, p100, p110, p111, p101, Vector3.RIGHT, col)
	_append_quad(st, p010, p011, p111, p110, Vector3.UP, col)
	_append_quad(st, p001, p000, p100, p101, Vector3.DOWN, col)


static func _append_quad(st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3, n: Vector3, col: Color) -> void:
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v0)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v1)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v2)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v0)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v2)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(v3)
