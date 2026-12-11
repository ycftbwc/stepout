class_name MinimapWidget
extends Control

const MAP_SIZE_PX: float = 216.0
const MAP_SCALE: float = 0.86
const BG_COLOR: Color = Color(0.063, 0.082, 0.110, 0.722) # #10151CB8
const PARK_COLOR: Color = Color(0.24, 0.48, 0.28, 0.72)
const WATER_COLOR: Color = Color(0.18, 0.46, 0.68, 0.82)
const BUILDING_COLOR: Color = Color(0.32, 0.36, 0.44, 0.82)
const ROAD_MAJOR_COLOR: Color = Color(0.86, 0.68, 0.38, 0.90)
const ROAD_MINOR_COLOR: Color = Color(0.62, 0.66, 0.72, 0.80)
const POI_OPEN_COLOR: Color = Color(0.95, 0.72, 0.32, 0.96)
const POI_CLOSED_COLOR: Color = Color(0.45, 0.48, 0.54, 0.68)
const CAR_BLIP_COLOR: Color = Color(0.76, 0.80, 0.86, 0.88)
const OBJECTIVE_COLOR: Color = Color(0.98, 0.78, 0.22, 0.98)
const SERVICE_KEBAP_COLOR: Color = Color(0.96, 0.44, 0.22, 0.96)
const SERVICE_TAMIRHANE_COLOR: Color = Color(0.28, 0.78, 0.96, 0.96)
const PLAYER_COLOR: Color = Color(0.96, 0.97, 0.99, 1.0)
const BEZEL_COLOR: Color = Color(0.04, 0.05, 0.07, 0.94)
const NORTH_COLOR: Color = Color(0.95, 0.72, 0.36, 0.98)

var _snapshot: Dictionary = {}
var _camera_yaw_rad: float = 0.0
var _last_draw_ms: int = 0
var _last_draw_yaw: float = 0.0
var _last_draw_pos: Vector2 = Vector2.ZERO


func _init() -> void:
	custom_minimum_size = Vector2(MAP_SIZE_PX, MAP_SIZE_PX)
	size = Vector2(MAP_SIZE_PX, MAP_SIZE_PX)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func update_snapshot(snap: Dictionary, camera_yaw_rad: float) -> void:
	_snapshot = snap
	_camera_yaw_rad = camera_yaw_rad
	var now_ms: int = Time.get_ticks_msec()
	var player_pos: Vector2 = snap.get("player_xz", Vector2.ZERO) as Vector2 if snap.has("player_xz") else Vector2.ZERO
	var should_redraw: bool = (
		_last_draw_ms == 0
		or absf(angle_difference(_last_draw_yaw, camera_yaw_rad)) >= 0.03
		or _last_draw_pos.distance_squared_to(player_pos) >= 0.36
		or (now_ms - _last_draw_ms) >= 140
	)
	if should_redraw:
		_last_draw_ms = now_ms
		_last_draw_yaw = camera_yaw_rad
		_last_draw_pos = player_pos
		queue_redraw()


func _world_to_minimap(rel_xz: Vector2, center: Vector2, cos_y: float, sin_y: float) -> Vector2:
	var rx: float = rel_xz.x * cos_y - rel_xz.y * sin_y
	var ry: float = rel_xz.x * sin_y + rel_xz.y * cos_y
	return center + Vector2(rx, ry) * MAP_SCALE


func _to_screen_poly(pts: Variant, center: Vector2, cos_y: float, sin_y: float) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	if pts is PackedVector2Array:
		var pva: PackedVector2Array = pts as PackedVector2Array
		out.resize(pva.size())
		for i: int in range(pva.size()):
			out[i] = _world_to_minimap(pva[i], center, cos_y, sin_y)
	elif pts is Array:
		var arr: Array = pts as Array
		for item: Variant in arr:
			if item is Vector2:
				out.append(_world_to_minimap(item as Vector2, center, cos_y, sin_y))
	return out


static func _clip_segment_to_circle(a: Vector2, b: Vector2, center: Vector2, radius: float) -> Array[Vector2]:
	var d: Vector2 = b - a
	var f: Vector2 = a - center
	var a_coeff: float = d.dot(d)
	if a_coeff < 1e-6:
		return []
	var b_coeff: float = 2.0 * f.dot(d)
	var c_coeff: float = f.dot(f) - radius * radius
	var disc: float = b_coeff * b_coeff - 4.0 * a_coeff * c_coeff
	if disc < 0.0:
		return []
	var sqrt_disc: float = sqrt(disc)
	var t0: float = (-b_coeff - sqrt_disc) / (2.0 * a_coeff)
	var t1: float = (-b_coeff + sqrt_disc) / (2.0 * a_coeff)
	if t1 < 0.0 or t0 > 1.0:
		return []
	var ct0: float = maxf(0.0, t0)
	var ct1: float = minf(1.0, t1)
	if ct1 <= ct0 + 1e-4:
		return []
	return [a + d * ct0, a + d * ct1]


static func _clip_poly_halfplane(poly: PackedVector2Array, origin: Vector2, inward_n: Vector2) -> PackedVector2Array:
	var n: int = poly.size()
	if n < 3:
		return PackedVector2Array()
	var out: PackedVector2Array = PackedVector2Array()
	var prev: Vector2 = poly[n - 1]
	var prev_d: float = (prev - origin).dot(inward_n)
	for i: int in range(n):
		var cur: Vector2 = poly[i]
		var cur_d: float = (cur - origin).dot(inward_n)
		if cur_d >= 0.0:
			if prev_d < 0.0:
				var t: float = prev_d / (prev_d - cur_d)
				out.append(prev.lerp(cur, clampf(t, 0.0, 1.0)))
			out.append(cur)
		elif prev_d >= 0.0:
			var t2: float = prev_d / (prev_d - cur_d)
			out.append(prev.lerp(cur, clampf(t2, 0.0, 1.0)))
		prev = cur
		prev_d = cur_d
	return out


static func _clip_poly_to_octagon(poly: PackedVector2Array, center: Vector2, radius: float) -> PackedVector2Array:
	var clipped: PackedVector2Array = poly
	var inv_s2: float = 0.70710678
	var dirs: Array[Vector2] = [
		Vector2(1.0, 0.0), Vector2(-1.0, 0.0), Vector2(0.0, 1.0), Vector2(0.0, -1.0),
		Vector2(inv_s2, inv_s2), Vector2(-inv_s2, inv_s2), Vector2(inv_s2, -inv_s2), Vector2(-inv_s2, -inv_s2),
	]
	for d: Vector2 in dirs:
		clipped = _clip_poly_halfplane(clipped, center + d * radius, -d)
		if clipped.size() < 3:
			return PackedVector2Array()
	return clipped


static func _append_circle(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	center: Vector2,
	r: float,
	col: Color,
	segs: int
) -> void:
	var base: int = pts.size()
	pts.append(center)
	cols.append(col)
	for i: int in range(segs):
		var ang: float = TAU * float(i) / float(segs)
		pts.append(center + Vector2(cos(ang), sin(ang)) * r)
		cols.append(col)
	for i: int in range(segs):
		idxs.append(base)
		idxs.append(base + 1 + i)
		idxs.append(base + 1 + ((i + 1) % segs))


static func _append_poly(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	poly: PackedVector2Array,
	col: Color,
	center: Vector2,
	clip_r: float
) -> void:
	var clipped: PackedVector2Array = _clip_poly_to_octagon(poly, center, clip_r)
	if clipped.size() < 3:
		return
	var tri: PackedInt32Array = Geometry2D.triangulate_polygon(clipped)
	if tri.is_empty():
		return
	var base: int = pts.size()
	pts.append_array(clipped)
	for _i: int in range(clipped.size()):
		cols.append(col)
	for tidx: int in tri:
		idxs.append(base + tidx)


static func _append_segment(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	a: Vector2,
	b: Vector2,
	half_w: float,
	col: Color,
	center: Vector2,
	clip_r: float
) -> void:
	var seg: Array[Vector2] = _clip_segment_to_circle(a, b, center, clip_r)
	if seg.size() != 2:
		return
	var p0: Vector2 = seg[0]
	var p1: Vector2 = seg[1]
	var dv: Vector2 = p1 - p0
	if dv.length_squared() < 1e-6:
		return
	var dir: Vector2 = dv.normalized()
	var n: Vector2 = Vector2(-dir.y, dir.x) * half_w
	var base: int = pts.size()
	pts.append(p0 - n)
	pts.append(p0 + n)
	pts.append(p1 + n)
	pts.append(p1 - n)
	for _k: int in range(4):
		cols.append(col)
	idxs.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))


static func _append_ring(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	center: Vector2,
	r_inner: float,
	r_outer: float,
	col: Color,
	segs: int
) -> void:
	var base: int = pts.size()
	for i: int in range(segs):
		var ang: float = TAU * float(i) / float(segs)
		var dir: Vector2 = Vector2(cos(ang), sin(ang))
		pts.append(center + dir * r_inner)
		pts.append(center + dir * r_outer)
		cols.append(col)
		cols.append(col)
	for i: int in range(segs):
		var ni: int = (i + 1) % segs
		var i0: int = base + i * 2
		var i1: int = base + i * 2 + 1
		var j0: int = base + ni * 2
		var j1: int = base + ni * 2 + 1
		idxs.append_array(PackedInt32Array([i0, i1, j1, i0, j1, j0]))


static func _append_north_marker(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	pos: Vector2,
	col: Color
) -> void:
	var hw: float = 2.8
	var hh: float = 3.8
	var strokes: Array[Array] = [
		[pos + Vector2(-hw, hh), pos + Vector2(-hw, -hh)],
		[pos + Vector2(-hw, -hh), pos + Vector2(hw, hh)],
		[pos + Vector2(hw, hh), pos + Vector2(hw, -hh)],
	]
	for st: Array in strokes:
		var p0: Vector2 = st[0] as Vector2
		var p1: Vector2 = st[1] as Vector2
		var dir: Vector2 = (p1 - p0).normalized()
		var n: Vector2 = Vector2(-dir.y, dir.x) * 0.85
		var base: int = pts.size()
		pts.append_array(PackedVector2Array([p0 - n, p0 + n, p1 + n, p1 - n]))
		for _k: int in range(4):
			cols.append(col)
		idxs.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))


func build_batched_canvas_data() -> Dictionary:
	var center: Vector2 = size * 0.5
	var radius: float = minf(size.x, size.y) * 0.5 - 2.0
	var clip_r: float = maxf(8.0, radius - 2.0)
	var cos_y: float = cos(-_camera_yaw_rad)
	var sin_y: float = sin(-_camera_yaw_rad)

	var pts: PackedVector2Array = PackedVector2Array()
	var cols: PackedColorArray = PackedColorArray()
	var idxs: PackedInt32Array = PackedInt32Array()

	_append_circle(pts, cols, idxs, center, radius, BG_COLOR, 28)

	var parks: Array = _snapshot.get("parks", []) as Array
	for p_var: Variant in parks:
		if p_var is Dictionary:
			var poly: PackedVector2Array = _to_screen_poly((p_var as Dictionary).get("pts", []), center, cos_y, sin_y)
			if poly.size() >= 3:
				_append_poly(pts, cols, idxs, poly, PARK_COLOR, center, clip_r)

	var water: Array = _snapshot.get("water", []) as Array
	for w_var: Variant in water:
		if w_var is Dictionary:
			var poly: PackedVector2Array = _to_screen_poly((w_var as Dictionary).get("pts", []), center, cos_y, sin_y)
			if poly.size() >= 3:
				_append_poly(pts, cols, idxs, poly, WATER_COLOR, center, clip_r)

	var buildings: Array = _snapshot.get("buildings", []) as Array
	for b_var: Variant in buildings:
		if b_var is Dictionary:
			var poly: PackedVector2Array = _to_screen_poly((b_var as Dictionary).get("pts", []), center, cos_y, sin_y)
			if poly.size() >= 3:
				_append_poly(pts, cols, idxs, poly, BUILDING_COLOR, center, clip_r)

	var roads: Array = _snapshot.get("roads", []) as Array
	for r_var: Variant in roads:
		if r_var is Dictionary:
			var r_dict: Dictionary = r_var as Dictionary
			var line_pts: PackedVector2Array = _to_screen_poly(r_dict.get("pts", []), center, cos_y, sin_y)
			if line_pts.size() >= 2:
				var w_m: float = float(r_dict.get("width", 4.0))
				var col: Color = ROAD_MAJOR_COLOR if w_m >= 8.0 else ROAD_MINOR_COLOR
				var half_w: float = clampf(w_m * 0.25, 1.5, 4.0) * 0.5
				for i: int in range(line_pts.size() - 1):
					_append_segment(pts, cols, idxs, line_pts[i], line_pts[i + 1], half_w, col, center, clip_r)

	var pois: Array = _snapshot.get("pois", []) as Array
	for poi_var: Variant in pois:
		if poi_var is Dictionary:
			var poi_dict: Dictionary = poi_var as Dictionary
			var pos_v: Variant = poi_dict.get("pos", Vector2.ZERO)
			if pos_v is Vector2:
				var sp: Vector2 = _world_to_minimap(pos_v as Vector2, center, cos_y, sin_y)
				if sp.distance_to(center) <= clip_r - 3.0:
					var is_open: bool = bool(poi_dict.get("is_open", true))
					_append_circle(pts, cols, idxs, sp, 3.0, POI_OPEN_COLOR if is_open else POI_CLOSED_COLOR, 8)

	var cars: Array = _snapshot.get("cars", []) as Array
	for car_rel_v: Variant in cars:
		if car_rel_v is Vector2:
			var sc: Vector2 = _world_to_minimap(car_rel_v as Vector2, center, cos_y, sin_y)
			if sc.distance_to(center) <= clip_r - 3.0:
				_append_circle(pts, cols, idxs, sc, 2.3, CAR_BLIP_COLOR, 6)

	var obj_v: Variant = _snapshot.get("objective", null)
	if obj_v is Vector2:
		var sp_obj: Vector2 = _world_to_minimap(obj_v as Vector2, center, cos_y, sin_y)
		var obj_off: Vector2 = sp_obj - center
		if obj_off.length() > clip_r - 5.0:
			sp_obj = center + obj_off.normalized() * (clip_r - 5.0)
		_append_circle(pts, cols, idxs, sp_obj, 4.2, OBJECTIVE_COLOR, 8)

	var services: Array = _snapshot.get("services", []) as Array
	for svc_var: Variant in services:
		if svc_var is Dictionary:
			var svc_dict: Dictionary = svc_var as Dictionary
			var rel_v: Variant = svc_dict.get("rel", null)
			if rel_v is Vector2:
				var sp_svc: Vector2 = _world_to_minimap(rel_v as Vector2, center, cos_y, sin_y)
				var svc_off: Vector2 = sp_svc - center
				if svc_off.length() > clip_r - 4.0:
					sp_svc = center + svc_off.normalized() * (clip_r - 4.0)
				var kind: String = str(svc_dict.get("kind", ""))
				var svc_col: Color = SERVICE_KEBAP_COLOR if kind == "kebap" else SERVICE_TAMIRHANE_COLOR
				_append_circle(pts, cols, idxs, sp_svc, 3.2, svc_col, 6)

	# GTA GPS route & destination ring (drawn before player chevron)
	var route_pts: Variant = _snapshot.get("route", null)
	if route_pts != null:
		var r_screen: PackedVector2Array = _to_screen_poly(route_pts, center, cos_y, sin_y)
		if r_screen.size() >= 2:
			var route_casing := Color(0.141, 0.031, 0.231, 0.95)
			var route_core := Color(0.75, 0.34, 1.0, 0.96)
			for i: int in range(r_screen.size() - 1):
				_append_segment(pts, cols, idxs, r_screen[i], r_screen[i + 1], 3.2, route_casing, center, clip_r)
			for i: int in range(r_screen.size() - 1):
				_append_segment(pts, cols, idxs, r_screen[i], r_screen[i + 1], 1.9, route_core, center, clip_r)

	var nav_target_v: Variant = _snapshot.get("nav_target", null)
	if nav_target_v is Vector2:
		var sp_nav: Vector2 = _world_to_minimap(nav_target_v as Vector2, center, cos_y, sin_y)
		var nav_off: Vector2 = sp_nav - center
		if nav_off.length() > clip_r - 5.0:
			sp_nav = center + nav_off.normalized() * (clip_r - 5.0)
		var nav_col := Color(0.83, 0.37, 1.0, 1.0)
		_append_circle(pts, cols, idxs, sp_nav, 5.5, Color(0.83, 0.37, 1.0, 0.28), 12)
		_append_ring(pts, cols, idxs, sp_nav, 3.2, 4.8, nav_col, 14)

	# Player directional triangle at center (pointing up)
	var base_p: int = pts.size()
	pts.append_array(PackedVector2Array([
		center + Vector2(0.0, -6.5),
		center + Vector2(4.5, 5.0),
		center + Vector2(0.0, 2.5),
		center + Vector2(-4.5, 5.0),
	]))
	for _k: int in range(4):
		cols.append(PLAYER_COLOR)
	idxs.append_array(PackedInt32Array([base_p, base_p + 1, base_p + 2, base_p, base_p + 2, base_p + 3]))

	# Thick GTA dark outer circular bezel + [N] rim marker in single batch
	_append_ring(pts, cols, idxs, center, maxf(8.0, radius - 5.0), radius + 1.5, BEZEL_COLOR, 48)
	var north_dir: Vector2 = Vector2(-sin_y, -cos_y).normalized()
	var north_pos: Vector2 = center + north_dir * (radius - 2.0)
	_append_north_marker(pts, cols, idxs, north_pos, NORTH_COLOR)

	return {"points": pts, "colors": cols, "indices": idxs, "center": center, "radius": radius, "cos_y": cos_y, "sin_y": sin_y}


func _draw() -> void:
	var data: Dictionary = build_batched_canvas_data()
	var pts: PackedVector2Array = data["points"]
	var cols: PackedColorArray = data["colors"]
	var idxs: PackedInt32Array = data["indices"]
	if not idxs.is_empty():
		RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), idxs, pts, cols)
