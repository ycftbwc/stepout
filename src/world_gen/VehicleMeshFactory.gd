class_name VehicleMeshFactory
extends RefCounted

enum VehicleType {
	SEDAN = 0,
	HATCHBACK = 1,
	DOLMUS_VAN = 2,
	PICKUP = 3,
	POLICE = 4,
}

const FLEET_PALETTE: Array[Color] = [
	Color(0.87, 0.86, 0.84, 1.0), # Off-white
	Color(0.66, 0.68, 0.70, 1.0), # Silver
	Color(0.24, 0.26, 0.29, 1.0), # Charcoal
	Color(0.35, 0.38, 0.42, 1.0), # Slate
	Color(0.18, 0.27, 0.39, 1.0), # Deep navy
	Color(0.43, 0.20, 0.22, 1.0), # Burgundy
	Color(0.20, 0.31, 0.24, 1.0), # Forest
	Color(0.82, 0.62, 0.16, 1.0), # Adana taxi / amber
]


static func type_name(vtype: int) -> String:
	match vtype:
		VehicleType.HATCHBACK:
			return "Compact Hatchback"
		VehicleType.DOLMUS_VAN:
			return "Adana Dolmuş"
		VehicleType.PICKUP:
			return "Utility Pickup"
		VehicleType.POLICE:
			return "Polis Patrol"
		_:
			return "Classic Sedan"


static func dimensions_for_type(vtype: int) -> Dictionary:
	match vtype:
		VehicleType.HATCHBACK:
			return {"half_w": 0.88, "half_l": 1.85, "body_h": 1.38, "wheel_r": 0.32, "wheelbase_half": 1.22, "track_half": 0.76}
		VehicleType.DOLMUS_VAN:
			return {"half_w": 0.98, "half_l": 2.48, "body_h": 2.10, "wheel_r": 0.36, "wheelbase_half": 1.62, "track_half": 0.84}
		VehicleType.PICKUP:
			return {"half_w": 0.96, "half_l": 2.35, "body_h": 1.64, "wheel_r": 0.38, "wheelbase_half": 1.52, "track_half": 0.84}
		VehicleType.POLICE:
			return {"half_w": 0.94, "half_l": 2.24, "body_h": 1.42, "wheel_r": 0.34, "wheelbase_half": 1.46, "track_half": 0.82}
		_:
			return {"half_w": 0.92, "half_l": 2.18, "body_h": 1.38, "wheel_r": 0.34, "wheelbase_half": 1.42, "track_half": 0.80}


static func _append_box(
	st: SurfaceTool,
	center: Vector3,
	size: Vector3,
	col: Color
) -> void:
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var p000: Vector3 = center + Vector3(-hx, -hy, -hz)
	var p100: Vector3 = center + Vector3(hx, -hy, -hz)
	var p101: Vector3 = center + Vector3(hx, -hy, hz)
	var p001: Vector3 = center + Vector3(-hx, -hy, hz)
	var p010: Vector3 = center + Vector3(-hx, hy, -hz)
	var p110: Vector3 = center + Vector3(hx, hy, -hz)
	var p111: Vector3 = center + Vector3(hx, hy, hz)
	var p011: Vector3 = center + Vector3(-hx, hy, hz)

	# Outward CCW winding
	_quad(st, p000, p010, p110, p100, Vector3.FORWARD, col)
	_quad(st, p101, p111, p011, p001, Vector3.BACK, col)
	_quad(st, p001, p011, p010, p000, Vector3.LEFT, col)
	_quad(st, p100, p110, p111, p101, Vector3.RIGHT, col)
	_quad(st, p010, p011, p111, p110, Vector3.UP, col)
	_quad(st, p001, p000, p100, p101, Vector3.DOWN, col)


static func _append_taper_box(
	st: SurfaceTool,
	y_bot: float,
	y_top: float,
	bot_hw: float,
	bot_z0: float,
	bot_z1: float,
	top_hw: float,
	top_z0: float,
	top_z1: float,
	col: Color
) -> void:
	var p000: Vector3 = Vector3(-bot_hw, y_bot, bot_z0)
	var p100: Vector3 = Vector3(bot_hw, y_bot, bot_z0)
	var p101: Vector3 = Vector3(bot_hw, y_bot, bot_z1)
	var p001: Vector3 = Vector3(-bot_hw, y_bot, bot_z1)

	var p010: Vector3 = Vector3(-top_hw, y_top, top_z0)
	var p110: Vector3 = Vector3(top_hw, y_top, top_z0)
	var p111: Vector3 = Vector3(top_hw, y_top, top_z1)
	var p011: Vector3 = Vector3(-top_hw, y_top, top_z1)

	_quad(st, p000, p010, p110, p100, (p010 - p000).cross(p100 - p000).normalized(), col)
	_quad(st, p101, p111, p011, p001, (p111 - p101).cross(p001 - p101).normalized(), col)
	_quad(st, p001, p011, p010, p000, (p011 - p001).cross(p000 - p001).normalized(), col)
	_quad(st, p100, p110, p111, p101, (p110 - p100).cross(p101 - p100).normalized(), col)
	_quad(st, p010, p011, p111, p110, Vector3.UP, col)


static func _quad(st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3, n: Vector3, col: Color) -> void:
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(v0)
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(0.0, 1.0))
	st.add_vertex(v1)
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(v2)

	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(v0)
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(v2)
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(Vector2(1.0, 0.0))
	st.add_vertex(v3)


static func build_wheel_mesh(radius: float = 0.34, width: float = 0.24) -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tire_col: Color = Color(0.11, 0.12, 0.14, 1.0)
	var rim_col: Color = Color(0.68, 0.72, 0.76, 1.0)
	var hw: float = width * 0.5
	var segs: int = 12
	for i: int in range(segs):
		var a0: float = TAU * float(i) / float(segs)
		var a1: float = TAU * float(i + 1) / float(segs)
		var y0: float = cos(a0) * radius
		var z0: float = sin(a0) * radius
		var y1: float = cos(a1) * radius
		var z1: float = sin(a1) * radius
		var ny: float = cos((a0 + a1) * 0.5)
		var nz: float = sin((a0 + a1) * 0.5)
		_quad(st, Vector3(-hw, y0, z0), Vector3(-hw, y1, z1), Vector3(hw, y1, z1), Vector3(hw, y0, z0), Vector3(0.0, ny, nz), tire_col)

		var yr0: float = cos(a0) * (radius * 0.62)
		var zr0: float = sin(a0) * (radius * 0.62)
		var yr1: float = cos(a1) * (radius * 0.62)
		var zr1: float = sin(a1) * (radius * 0.62)
		# Outer left & right tire rings + alloy rim caps
		_quad(st, Vector3(-hw, y0, z0), Vector3(-hw, yr0, zr0), Vector3(-hw, yr1, zr1), Vector3(-hw, y1, z1), Vector3.LEFT, tire_col)
		_quad(st, Vector3(hw, y1, z1), Vector3(hw, yr1, zr1), Vector3(hw, yr0, zr0), Vector3(hw, y0, z0), Vector3.RIGHT, tire_col)

		st.set_normal(Vector3.LEFT); st.set_color(rim_col); st.add_vertex(Vector3(-hw - 0.004, 0.0, 0.0))
		st.set_normal(Vector3.LEFT); st.set_color(rim_col); st.add_vertex(Vector3(-hw - 0.004, yr1, zr1))
		st.set_normal(Vector3.LEFT); st.set_color(rim_col); st.add_vertex(Vector3(-hw - 0.004, yr0, zr0))

		st.set_normal(Vector3.RIGHT); st.set_color(rim_col); st.add_vertex(Vector3(hw + 0.004, 0.0, 0.0))
		st.set_normal(Vector3.RIGHT); st.set_color(rim_col); st.add_vertex(Vector3(hw + 0.004, yr0, zr0))
		st.set_normal(Vector3.RIGHT); st.set_color(rim_col); st.add_vertex(Vector3(hw + 0.004, yr1, zr1))
	return st.commit()


static func build_chassis_mesh(vtype: int, paint_color: Color = Color(0.84, 0.84, 0.82)) -> ArrayMesh:
	var d: Dictionary = dimensions_for_type(vtype)
	var hw: float = float(d["half_w"])
	var hl: float = float(d["half_l"])
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var body_col: Color = paint_color if vtype != VehicleType.POLICE else Color(0.90, 0.91, 0.93)
	var accent_col: Color = Color(0.14, 0.24, 0.44) if vtype == VehicleType.POLICE else Color(paint_color.r * 0.85, paint_color.g * 0.85, paint_color.b * 0.85)
	var trim_col: Color = Color(0.16, 0.17, 0.19)
	var glass_col: Color = Color(0.14, 0.20, 0.27)
	var grille_col: Color = Color(0.24, 0.26, 0.29)
	var headlight_col: Color = Color(0.96, 0.94, 0.78)
	var chrome_col: Color = Color(0.76, 0.78, 0.80)

	# Lower body & wheelhouse sill
	_append_box(st, Vector3(0.0, 0.56, 0.0), Vector3(hw * 1.96, 0.56, hl * 1.94), body_col)
	# Dark rocker skirts + front/rear bumpers
	_append_box(st, Vector3(0.0, 0.28, 0.0), Vector3(hw * 1.92, 0.12, hl * 1.90), trim_col)
	_append_box(st, Vector3(0.0, 0.38, -hl - 0.02), Vector3(hw * 1.94, 0.20, 0.16), trim_col)
	_append_box(st, Vector3(0.0, 0.38, hl + 0.02), Vector3(hw * 1.94, 0.20, 0.16), trim_col)

	# Sculpted hood front bevel
	if vtype != VehicleType.DOLMUS_VAN:
		_append_taper_box(st, 0.68, 0.86, hw * 0.96, -hl * 0.96, -hl * 0.32, hw * 0.88, -hl * 0.88, -hl * 0.34, body_col)

	match vtype:
		VehicleType.HATCHBACK:
			_append_taper_box(st, 0.82, 1.38, hw * 0.90, -hl * 0.38, hl * 0.92, hw * 0.78, -hl * 0.12, hl * 0.78, glass_col)
			_append_box(st, Vector3(0.0, 1.38, hl * 0.33), Vector3(hw * 1.54, 0.06, hl * 0.90), body_col)
		VehicleType.DOLMUS_VAN:
			_append_box(st, Vector3(0.0, 1.32, 0.06), Vector3(hw * 1.88, 1.06, hl * 1.82), glass_col)
			_append_box(st, Vector3(0.0, 1.88, 0.06), Vector3(hw * 1.82, 0.18, hl * 1.78), body_col)
			_append_box(st, Vector3(0.0, 1.00, 0.06), Vector3(hw * 1.94, 0.14, hl * 1.88), Color(0.84, 0.64, 0.18))
		VehicleType.PICKUP:
			_append_taper_box(st, 0.84, 1.56, hw * 0.90, -hl * 0.38, 0.34, hw * 0.80, -hl * 0.12, 0.26, glass_col)
			_append_box(st, Vector3(0.0, 1.56, -0.02), Vector3(hw * 1.56, 0.06, 0.66), body_col)
			# Pickup bed rails & tailgate
			_append_box(st, Vector3(-hw * 0.88, 0.94, hl * 0.58), Vector3(0.14, 0.28, hl * 0.78), accent_col)
			_append_box(st, Vector3(hw * 0.88, 0.94, hl * 0.58), Vector3(0.14, 0.28, hl * 0.78), accent_col)
			_append_box(st, Vector3(0.0, 0.94, hl * 0.92), Vector3(hw * 1.84, 0.28, 0.14), accent_col)
		_:
			# Sedan / Police streamlined cabin + trunk deck
			_append_taper_box(st, 0.82, 1.34, hw * 0.90, -hl * 0.36, hl * 0.64, hw * 0.76, -hl * 0.10, hl * 0.42, glass_col)
			_append_box(st, Vector3(0.0, 1.34, hl * 0.16), Vector3(hw * 1.50, 0.06, hl * 0.54), body_col)
			if vtype == VehicleType.POLICE:
				# Navy patrol doors & hood stripe + push bullbar
				_append_box(st, Vector3(0.0, 0.64, 0.05), Vector3(hw * 2.00, 0.34, hl * 0.88), accent_col)
				_append_box(st, Vector3(0.0, 0.48, -hl - 0.10), Vector3(0.86, 0.34, 0.12), trim_col)
				_append_box(st, Vector3(0.0, 1.42, 0.04), Vector3(1.10, 0.10, 0.22), Color(0.20, 0.22, 0.26))
			else:
				_append_box(st, Vector3(0.0, 0.84, hl * 0.78), Vector3(hw * 1.82, 0.12, hl * 0.38), accent_col)

	# Side mirrors, grille, headlights & license plates
	_append_box(st, Vector3(-hw * 1.04, 0.86, -hl * 0.26), Vector3(0.16, 0.10, 0.14), trim_col)
	_append_box(st, Vector3(hw * 1.04, 0.86, -hl * 0.26), Vector3(0.16, 0.10, 0.14), trim_col)
	_append_box(st, Vector3(0.0, 0.56, -hl + 0.04), Vector3(hw * 0.96, 0.22, 0.08), grille_col)
	_append_box(st, Vector3(-hw * 0.68, 0.58, -hl + 0.03), Vector3(0.32, 0.14, 0.08), headlight_col)
	_append_box(st, Vector3(hw * 0.68, 0.58, -hl + 0.03), Vector3(0.32, 0.14, 0.08), headlight_col)
	_append_box(st, Vector3(0.0, 0.38, -hl - 0.08), Vector3(0.42, 0.11, 0.04), chrome_col)
	_append_box(st, Vector3(0.0, 0.38, hl + 0.08), Vector3(0.42, 0.11, 0.04), chrome_col)

	return st.commit()


static func build_static_merged_vehicle(vtype: int, paint_color: Color = Color(0.84, 0.84, 0.82)) -> ArrayMesh:
	"""Combined low-poly vehicle + 4 wheels mesh for pooled parked/traffic instances."""
	var d: Dictionary = dimensions_for_type(vtype)
	var wr: float = float(d["wheel_r"])
	var wb: float = float(d["wheelbase_half"])
	var tr: float = float(d["track_half"])

	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var chassis: ArrayMesh = build_chassis_mesh(vtype, paint_color)
	var wheel: ArrayMesh = build_wheel_mesh(wr, 0.24)
	_append_mesh(st, chassis, Vector3.ZERO)
	for wp: Vector3 in [
		Vector3(-tr, wr, -wb),
		Vector3(tr, wr, -wb),
		Vector3(-tr, wr, wb),
		Vector3(tr, wr, wb),
	]:
		_append_mesh(st, wheel, wp)
	return st.commit()


static func _append_mesh(dst: SurfaceTool, src: ArrayMesh, offset: Vector3) -> void:
	for s_i: int in range(src.get_surface_count()):
		var arrs: Array = src.surface_get_arrays(s_i)
		var v_var: Variant = arrs[Mesh.ARRAY_VERTEX]
		var n_var: Variant = arrs[Mesh.ARRAY_NORMAL]
		var c_var: Variant = arrs[Mesh.ARRAY_COLOR]
		var i_var: Variant = arrs[Mesh.ARRAY_INDEX]
		if not (v_var is PackedVector3Array):
			continue
		var verts: PackedVector3Array = v_var as PackedVector3Array
		var norms: PackedVector3Array = (n_var as PackedVector3Array) if n_var is PackedVector3Array else PackedVector3Array()
		var cols: PackedColorArray = (c_var as PackedColorArray) if c_var is PackedColorArray else PackedColorArray()
		var idxs: PackedInt32Array = (i_var as PackedInt32Array) if i_var is PackedInt32Array else PackedInt32Array()
		var use_idx: bool = not idxs.is_empty()
		var cnt: int = idxs.size() if use_idx else verts.size()
		for k: int in range(cnt):
			var vi: int = idxs[k] if use_idx else k
			if norms.size() > vi:
				dst.set_normal(norms[vi])
			if cols.size() > vi:
				dst.set_color(cols[vi])
			dst.add_vertex(verts[vi] + offset)
