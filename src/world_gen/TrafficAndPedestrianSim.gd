class_name TrafficAndPedestrianSim
extends Node3D

const MAX_TRAFFIC_CARS: int = 8
const MAX_PEDS: int = 12
const CAR_SPEED_MPS: float = 9.5
const PED_SPEED_MPS: float = 1.45
const HAZARD_DIST_M: float = 6.5

const CAR_PALETTE: Array[Color] = [
	Color(0.76, 0.78, 0.82, 1.0),
	Color(0.22, 0.25, 0.30, 1.0),
	Color(0.62, 0.20, 0.18, 1.0),
	Color(0.20, 0.34, 0.52, 1.0),
	Color(0.45, 0.48, 0.44, 1.0),
	Color(0.78, 0.64, 0.30, 1.0),
]

const PED_PALETTE: Array[Color] = [
	Color(0.22, 0.36, 0.58, 1.0),
	Color(0.64, 0.26, 0.24, 1.0),
	Color(0.28, 0.48, 0.34, 1.0),
	Color(0.74, 0.60, 0.32, 1.0),
	Color(0.40, 0.36, 0.48, 1.0),
	Color(0.78, 0.78, 0.80, 1.0),
]

var _car_mmi: MultiMeshInstance3D
var _ped_mmi: MultiMeshInstance3D
var _car_mm: MultiMesh
var _ped_mm: MultiMesh

var _car_agents: Array[Dictionary] = []
var _ped_agents: Array[Dictionary] = []
var _heights_lookup: Callable = Callable()


func _ready() -> void:
	_ensure_pools()


func _exit_tree() -> void:
	shutdown()


func _ensure_pools() -> void:
	if _car_mmi == null:
		_car_mm = MultiMesh.new()
		_car_mm.transform_format = MultiMesh.TRANSFORM_3D
		_car_mm.use_colors = true
		_car_mm.instance_count = MAX_TRAFFIC_CARS
		_car_mm.visible_instance_count = 0
		_car_mm.mesh = _build_fallback_sedan_mesh()

		_car_mmi = MultiMeshInstance3D.new()
		_car_mmi.name = "TrafficVehicles"
		_car_mmi.multimesh = _car_mm
		_car_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var car_mat := StandardMaterial3D.new()
		car_mat.vertex_color_use_as_albedo = true
		car_mat.roughness = 0.38
		car_mat.metallic = 0.25
		_car_mmi.material_override = car_mat
		add_child(_car_mmi)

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
	if car_mesh != null and _car_mm != null:
		_car_mm.mesh = car_mesh
	if car_mat != null and _car_mmi != null:
		_car_mmi.material_override = car_mat


func rebuild_paths(road_segments: Array[Dictionary], heights_lookup: Callable) -> void:
	_ensure_pools()
	_heights_lookup = heights_lookup
	_car_agents.clear()
	_ped_agents.clear()

	if road_segments.is_empty():
		_car_mm.visible_instance_count = 0
		_ped_mm.visible_instance_count = 0
		return

	var valid_segs: Array[Dictionary] = []
	for seg: Dictionary in road_segments:
		var p0: Vector3 = seg.get("p0", Vector3.ZERO)
		var p1: Vector3 = seg.get("p1", Vector3.ZERO)
		var flat_len: float = Vector2(p1.x - p0.x, p1.z - p0.z).length()
		if flat_len >= 8.0:
			valid_segs.append(seg)

	if valid_segs.is_empty():
		_car_mm.visible_instance_count = 0
		_ped_mm.visible_instance_count = 0
		return

	var car_count: int = mini(MAX_TRAFFIC_CARS, valid_segs.size())
	for i: int in range(car_count):
		var seg: Dictionary = valid_segs[(i * 7) % valid_segs.size()]
		var p0: Vector3 = seg.get("p0", Vector3.ZERO)
		var p1: Vector3 = seg.get("p1", Vector3.ZERO)
		var hw: float = float(seg.get("half_w", 3.5))
		var t: float = fmod(0.15 + float(i) * 0.23, 1.0)
		_car_agents.append({
			"p0": p0,
			"p1": p1,
			"hw": hw,
			"t": t,
			"dir": 1.0 if (i % 2 == 0) else -1.0,
			"speed": CAR_SPEED_MPS * (0.85 + float(i % 3) * 0.12),
			"in_hazard": false,
		})
		_car_mm.set_instance_color(i, CAR_PALETTE[i % CAR_PALETTE.size()])
	_car_mm.visible_instance_count = car_count

	var ped_count: int = mini(MAX_PEDS, valid_segs.size() * 2)
	for i: int in range(ped_count):
		var seg: Dictionary = valid_segs[(i * 5) % valid_segs.size()]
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
		})
		_ped_mm.set_instance_color(i, PED_PALETTE[i % PED_PALETTE.size()])
	_ped_mm.visible_instance_count = ped_count


func rebase_by(shift: Vector3) -> void:
	for a: Dictionary in _car_agents:
		a["p0"] = (a["p0"] as Vector3) + shift
		a["p1"] = (a["p1"] as Vector3) + shift
	for a: Dictionary in _ped_agents:
		a["p0"] = (a["p0"] as Vector3) + shift
		a["p1"] = (a["p1"] as Vector3) + shift


func step(delta: float, player_pos: Vector3) -> bool:
	if _car_mm == null or _ped_mm == null:
		return false

	var new_hazard_triggered: bool = false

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
		var in_front: bool = dist_to_player < HAZARD_DIST_M and to_player.dot(fwd2) > 0.0
		var was_hazard: bool = bool(a.get("in_hazard", false))
		if in_front and not was_hazard:
			new_hazard_triggered = true
		a["in_hazard"] = in_front

		var speed_scale: float = clampf((dist_to_player - 2.5) / 4.0, 0.0, 1.0) if in_front else 1.0
		t += (float(a["speed"]) * speed_scale * delta / seg_len) * dir_sign
		if t > 1.0:
			t = 1.0
			a["dir"] = -1.0
		elif t < 0.0:
			t = 0.0
			a["dir"] = 1.0
		a["t"] = t

		var yaw: float = atan2(fwd2.x, fwd2.y)
		var xform := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos2.x, y_base + 0.06, pos2.y))
		_car_mm.set_instance_transform(i, xform)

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

		var t: float = float(a["t"])
		t += (float(a["speed"]) * delta / seg_len) * dir_sign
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

		var yaw: float = atan2(fwd2.x, fwd2.y)
		var xform := Transform3D(Basis(Vector3.UP, yaw), Vector3(pos2.x, y_base + 0.20, pos2.y))
		_ped_mm.set_instance_transform(i, xform)

	return new_hazard_triggered


func shutdown() -> void:
	_car_agents.clear()
	_ped_agents.clear()
	if _car_mmi != null:
		if _car_mmi.get_parent() == self:
			remove_child(_car_mmi)
		_car_mmi.free()
		_car_mmi = null
	if _ped_mmi != null:
		if _ped_mmi.get_parent() == self:
			remove_child(_ped_mmi)
		_ped_mmi.free()
		_ped_mmi = null
	_car_mm = null
	_ped_mm = null


static func _build_fallback_sedan_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_append_box(st, Vector3(0.0, 0.52, 0.0), Vector3(1.82, 0.56, 4.15), Color.WHITE)
	_append_box(st, Vector3(0.0, 1.02, -0.14), Vector3(1.54, 0.48, 2.08), Color.WHITE)
	_append_box(st, Vector3(0.0, 1.00, -0.14), Vector3(1.56, 0.34, 1.88), Color(0.16, 0.22, 0.28, 1.0))
	for wx: float in [-0.82, 0.82]:
		for wz: float in [-1.25, 1.25]:
			_append_box(st, Vector3(wx, 0.28, wz), Vector3(0.22, 0.56, 0.56), Color(0.12, 0.13, 0.14, 1.0))
	return st.commit()


static func _build_pedestrian_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Legs
	_append_box(st, Vector3(-0.10, 0.40, 0.0), Vector3(0.14, 0.80, 0.16), Color(0.20, 0.22, 0.28, 1.0))
	_append_box(st, Vector3(0.10, 0.40, 0.0), Vector3(0.14, 0.80, 0.16), Color(0.20, 0.22, 0.28, 1.0))
	# Torso
	_append_box(st, Vector3(0.0, 1.12, 0.0), Vector3(0.40, 0.64, 0.22), Color.WHITE)
	# Head
	_append_box(st, Vector3(0.0, 1.58, 0.0), Vector3(0.22, 0.24, 0.22), Color(0.92, 0.78, 0.68, 1.0))
	return st.commit()


static func _append_box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var p000 := center + Vector3(-hx, -hy, -hz)
	var p100 := center + Vector3(hx, -hy, -hz)
	var p110 := center + Vector3(hx, hy, -hz)
	var p010 := center + Vector3(-hx, hy, -hz)
	var p001 := center + Vector3(-hx, -hy, hz)
	var p101 := center + Vector3(hx, -hy, hz)
	var p111 := center + Vector3(hx, hy, hz)
	var p011 := center + Vector3(-hx, hy, hz)

	var quads: Array[Array] = [
		[p001, p101, p111, p011, Vector3(0.0, 0.0, 1.0)],
		[p100, p000, p010, p110, Vector3(0.0, 0.0, -1.0)],
		[p101, p100, p110, p111, Vector3(1.0, 0.0, 0.0)],
		[p000, p001, p011, p010, Vector3(-1.0, 0.0, 0.0)],
		[p011, p111, p110, p010, Vector3.UP],
		[p000, p100, p101, p001, Vector3.DOWN],
	]
	for q: Array in quads:
		var a: Vector3 = q[0] as Vector3
		var b: Vector3 = q[1] as Vector3
		var c: Vector3 = q[2] as Vector3
		var d: Vector3 = q[3] as Vector3
		var n: Vector3 = q[4] as Vector3
		st.set_color(col)
		st.set_normal(n)
		if (c - a).cross(b - a).dot(n) >= 0.0:
			st.add_vertex(a); st.add_vertex(b); st.add_vertex(c)
			st.add_vertex(a); st.add_vertex(c); st.add_vertex(d)
		else:
			st.add_vertex(a); st.add_vertex(c); st.add_vertex(b)
			st.add_vertex(a); st.add_vertex(d); st.add_vertex(c)
