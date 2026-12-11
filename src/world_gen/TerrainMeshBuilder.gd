# src/world_gen/TerrainMeshBuilder.gd
class_name TerrainMeshBuilder
extends RefCounted

const GRID_RES: int = 33
const IMPOSTOR_RES: int = 5
const ROAD_Y_OFFSET_M: float = 0.075
const SIDEWALK_Y_OFFSET_M: float = 0.20
const ROAD_SLAB_THICKNESS_M: float = 0.20
const ROAD_SLAB_OVERLAP_M: float = 0.02
const ROAD_MAX_SEG_LEN_M: float = 12.5
const CURB_WIDTH_M: float = 0.05
const LANE_DASH_WIDTH_M: float = 0.16
const LANE_DASH_LEN_M: float = 2.2
const LANE_DASH_PERIOD_M: float = 6.0
const MARKING_Y_OFFSET_M: float = 0.015


static func sample_heightgrid_bilinear(
	heights: PackedFloat32Array,
	local_x: float,
	local_z: float,
	chunk_origin_local: Vector3,
	chunk_size_m: float = 200.0
) -> float:
	if heights.size() != GRID_RES * GRID_RES or chunk_size_m <= 0.0:
		return chunk_origin_local.y

	var rel_x: float = clampf(local_x - chunk_origin_local.x, 0.0, chunk_size_m)
	var rel_z: float = clampf(local_z - chunk_origin_local.z, 0.0, chunk_size_m)

	var fx: float = (rel_x / chunk_size_m) * float(GRID_RES - 1)
	var fz: float = (rel_z / chunk_size_m) * float(GRID_RES - 1)

	var x0: int = clampi(int(floor(fx)), 0, GRID_RES - 2)
	var z0: int = clampi(int(floor(fz)), 0, GRID_RES - 2)
	var tx: float = fx - float(x0)
	var tz: float = fz - float(z0)

	var h00: float = heights[z0 * GRID_RES + x0]
	var h10: float = heights[z0 * GRID_RES + (x0 + 1)]
	var h01: float = heights[(z0 + 1) * GRID_RES + x0]
	var h11: float = heights[(z0 + 1) * GRID_RES + (x0 + 1)]

	var hx0: float = lerpf(h00, h10, tx)
	var hx1: float = lerpf(h01, h11, tx)
	return lerpf(hx0, hx1, tz)


static func build_chunk_terrain_buffers(
	heights: PackedFloat32Array,
	roads: Array[Dictionary],
	chunk_origin_local: Vector3,
	chunk_size_m: float = 200.0,
	buildings: Array = [],
	parks: Array = [],
	water_polys: Array = []
) -> Dictionary:
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()

	var bldg_aabbs: Array[Rect2] = _collect_building_aabbs(buildings, 3.5)
	var road_aabbs: Array[Rect2] = _collect_road_aabbs(roads, 9.0)
	var park_entries: Array[Dictionary] = _collect_poly_entries(parks)
	var water_entries: Array[Dictionary] = _collect_poly_entries(water_polys)

	_append_terrain_grid(
		heights,
		chunk_origin_local,
		chunk_size_m,
		GRID_RES,
		bldg_aabbs,
		road_aabbs,
		verts,
		normals,
		uvs,
		colors,
		indices,
		park_entries,
		water_entries,
		roads
	)

	var road_slabs: Array[Dictionary] = []
	var road_trimesh_faces: PackedVector3Array = PackedVector3Array()
	for r_idx: int in range(roads.size()):
		_append_road_ribbons(
			roads[r_idx],
			r_idx,
			roads,
			road_aabbs,
			heights,
			chunk_origin_local,
			chunk_size_m,
			verts,
			normals,
			uvs,
			colors,
			indices,
			road_trimesh_faces
		)

	_append_intersection_aprons(
		roads,
		road_aabbs,
		heights,
		chunk_origin_local,
		chunk_size_m,
		verts,
		normals,
		uvs,
		colors,
		indices,
		road_trimesh_faces
	)

	var imp_verts: PackedVector3Array = PackedVector3Array()
	var imp_normals: PackedVector3Array = PackedVector3Array()
	var imp_uvs: PackedVector2Array = PackedVector2Array()
	var imp_colors: PackedColorArray = PackedColorArray()
	var imp_indices: PackedInt32Array = PackedInt32Array()

	_append_terrain_grid(
		heights,
		chunk_origin_local,
		chunk_size_m,
		IMPOSTOR_RES,
		[],
		[],
		imp_verts,
		imp_normals,
		imp_uvs,
		imp_colors,
		imp_indices
	)

	return {
		"mesh_buffers": {
			"verts": verts,
			"normals": normals,
			"uvs": uvs,
			"colors": colors,
			"indices": indices,
		},
		"impostor_buffers": {
			"verts": imp_verts,
			"normals": imp_normals,
			"uvs": imp_uvs,
			"colors": imp_colors,
			"indices": imp_indices,
		},
		"road_slabs": road_slabs,
		"road_trimesh_faces": road_trimesh_faces,
	}


static func buffers_to_surface_arrays(buf: Dictionary, include_uv2: bool = false) -> Array:
	if buf.is_empty():
		return []
	var verts: PackedVector3Array = buf.get("verts", PackedVector3Array())
	var indices: PackedInt32Array = buf.get("indices", PackedInt32Array())
	if verts.is_empty() or indices.is_empty():
		return []

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = buf.get("normals", PackedVector3Array())
	arrays[Mesh.ARRAY_TEX_UV] = buf.get("uvs", PackedVector2Array())
	arrays[Mesh.ARRAY_COLOR] = buf.get("colors", PackedColorArray())
	arrays[Mesh.ARRAY_INDEX] = indices
	if include_uv2 and buf.has("uv2s"):
		var uv2s: PackedVector2Array = buf["uv2s"]
		if not uv2s.is_empty():
			arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	return arrays


static func arrays_to_array_mesh(buf: Dictionary, include_uv2: bool = false) -> ArrayMesh:
	var arrays: Array = buffers_to_surface_arrays(buf, include_uv2)
	if arrays.is_empty():
		return null
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _collect_building_aabbs(buildings: Array, pad_m: float) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for b_v: Variant in buildings:
		if not (b_v is Dictionary):
			continue
		var b: Dictionary = b_v as Dictionary
		var fp: PackedVector2Array = b.get("footprint_enu", b.get("footprint", PackedVector2Array()))
		if fp.is_empty():
			continue
		var min_p: Vector2 = fp[0]
		var max_p: Vector2 = fp[0]
		for p: Vector2 in fp:
			min_p.x = minf(min_p.x, p.x)
			min_p.y = minf(min_p.y, p.y)
			max_p.x = maxf(max_p.x, p.x)
			max_p.y = maxf(max_p.y, p.y)
		out.append(Rect2(min_p - Vector2(pad_m, pad_m), (max_p - min_p) + Vector2(pad_m * 2.0, pad_m * 2.0)))
	return out


static func _collect_road_aabbs(roads: Array[Dictionary], pad_m: float) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for r: Dictionary in roads:
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array()))
		if pts.is_empty():
			continue
		var min_p: Vector2 = pts[0]
		var max_p: Vector2 = pts[0]
		for p: Vector2 in pts:
			min_p.x = minf(min_p.x, p.x)
			min_p.y = minf(min_p.y, p.y)
			max_p.x = maxf(max_p.x, p.x)
			max_p.y = maxf(max_p.y, p.y)
		out.append(Rect2(min_p - Vector2(pad_m, pad_m), (max_p - min_p) + Vector2(pad_m * 2.0, pad_m * 2.0)))
	return out


static func _collect_poly_entries(polys: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item: Variant in polys:
		var pts: PackedVector2Array = PackedVector2Array()
		if item is PackedVector2Array:
			pts = item as PackedVector2Array
		elif item is Dictionary:
			var d: Dictionary = item as Dictionary
			pts = d.get("footprint_enu", d.get("points_enu", d.get("footprint", d.get("points", PackedVector2Array()))))
		if pts.size() < 3:
			continue
		var min_p: Vector2 = pts[0]
		var max_p: Vector2 = pts[0]
		for p: Vector2 in pts:
			min_p.x = minf(min_p.x, p.x)
			min_p.y = minf(min_p.y, p.y)
			max_p.x = maxf(max_p.x, p.x)
			max_p.y = maxf(max_p.y, p.y)
		out.append({"rect": Rect2(min_p, max_p - min_p), "poly": pts})
	return out


static func _point_in_poly_entries(pt: Vector2, entries: Array[Dictionary]) -> bool:
	for e: Dictionary in entries:
		var rect: Rect2 = e["rect"] as Rect2
		if rect.has_point(pt):
			var poly: PackedVector2Array = e["poly"] as PackedVector2Array
			if Geometry2D.is_point_in_polygon(pt, poly):
				return true
	return false


static func _point_in_road_aabbs(pt: Vector2, road_aabbs: Array[Rect2]) -> bool:
	for rect: Rect2 in road_aabbs:
		if rect.has_point(pt):
			return true
	return false


static func _is_urban_courtyard(pt: Vector2, bldg_aabbs: Array[Rect2], roads: Array[Dictionary], road_aabbs: Array[Rect2]) -> bool:
	for rect: Rect2 in bldg_aabbs:
		if rect.has_point(pt):
			return true
	for idx: int in range(roads.size()):
		if idx < road_aabbs.size() and not road_aabbs[idx].has_point(pt):
			continue
		var r: Dictionary = roads[idx]
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array()))
		if pts.size() < 2:
			continue
		var half_w: float = maxf(float(r.get("width_m", 6.4)), 2.0) * 0.5
		var has_sw: bool = bool(r.get("has_sidewalk", true))
		var sw_w: float = maxf(float(r.get("sidewalk_width_m", 1.5)), 0.5) if has_sw else 0.0
		var thresh: float = half_w + sw_w + 1.8
		for j: int in range(pts.size() - 1):
			var a: Vector2 = pts[j]
			var b: Vector2 = pts[j + 1]
			var ab: Vector2 = b - a
			var l2: float = ab.length_squared()
			if l2 < 1e-4:
				continue
			var t: float = clampf((pt - a).dot(ab) / l2, 0.0, 1.0)
			if pt.distance_to(a + ab * t) <= thresh:
				return true
	return false


static func _point_in_road_carriageway(pt: Vector2, roads: Array[Dictionary], road_aabbs: Array[Rect2]) -> bool:
	for idx: int in range(roads.size()):
		if idx < road_aabbs.size() and not road_aabbs[idx].has_point(pt):
			continue
		var r: Dictionary = roads[idx]
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array()))
		if pts.size() < 2:
			continue
		var thresh: float = maxf(float(r.get("width_m", 6.4)), 2.0) * 0.5 + 0.2
		for j: int in range(pts.size() - 1):
			var a: Vector2 = pts[j]
			var b: Vector2 = pts[j + 1]
			var ab: Vector2 = b - a
			var l2: float = ab.length_squared()
			if l2 < 1e-4:
				continue
			var t: float = clampf((pt - a).dot(ab) / l2, 0.0, 1.0)
			if pt.distance_to(a + ab * t) <= thresh:
				return true
	return false


static func _append_terrain_grid(
	heights: PackedFloat32Array,
	chunk_origin_local: Vector3,
	chunk_size_m: float,
	res: int,
	bldg_aabbs: Array[Rect2],
	road_aabbs: Array[Rect2],
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	park_entries: Array[Dictionary] = [],
	water_entries: Array[Dictionary] = [],
	roads: Array[Dictionary] = []
) -> void:
	var base_idx: int = verts.size()
	var step: float = chunk_size_m / float(res - 1)
	var grass_col: Color = Color(0.86, 0.90, 0.84, 1.0)
	var park_col: Color = Color(0.74, 0.92, 0.70, 1.0)
	var water_col: Color = Color(0.20, 0.44, 0.58, 0.96)
	var courtyard_col: Color = Color(0.86, 0.84, 0.80, 1.0)
	var check_urban: bool = not bldg_aabbs.is_empty()
	var check_parks: bool = not park_entries.is_empty()
	var check_water: bool = not water_entries.is_empty()

	var direct_grid: bool = (res == GRID_RES and heights.size() == GRID_RES * GRID_RES)

	for iz: int in range(res):
		var lz: float = chunk_origin_local.z + float(iz) * step
		for ix: int in range(res):
			var lx: float = chunk_origin_local.x + float(ix) * step
			var ly: float
			var h_l: float
			var h_r: float
			var h_d: float
			var h_u: float
			if direct_grid:
				ly = heights[iz * GRID_RES + ix]
				h_l = heights[iz * GRID_RES + maxi(ix - 1, 0)]
				h_r = heights[iz * GRID_RES + mini(ix + 1, GRID_RES - 1)]
				h_d = heights[maxi(iz - 1, 0) * GRID_RES + ix]
				h_u = heights[mini(iz + 1, GRID_RES - 1) * GRID_RES + ix]
			else:
				ly = sample_heightgrid_bilinear(heights, lx, lz, chunk_origin_local, chunk_size_m)
				h_l = sample_heightgrid_bilinear(heights, lx - step, lz, chunk_origin_local, chunk_size_m)
				h_r = sample_heightgrid_bilinear(heights, lx + step, lz, chunk_origin_local, chunk_size_m)
				h_d = sample_heightgrid_bilinear(heights, lx, lz - step, chunk_origin_local, chunk_size_m)
				h_u = sample_heightgrid_bilinear(heights, lx, lz + step, chunk_origin_local, chunk_size_m)
			var n: Vector3 = Vector3(h_l - h_r, 2.0 * step, h_d - h_u).normalized()
			var pt2: Vector2 = Vector2(lx, lz)
			var cell_slope_m: float = maxf(absf(h_r - h_l), absf(h_u - h_d))
			var is_water: bool = check_water and cell_slope_m < 2.8 and _point_in_poly_entries(pt2, water_entries) and not _point_in_road_aabbs(pt2, road_aabbs)
			if is_water:
				ly -= 0.45
			elif not roads.is_empty() and _point_in_road_carriageway(pt2, roads, road_aabbs):
				ly -= 0.08

			verts.append(Vector3(lx, ly, lz))
			normals.append(n)
			if is_water:
				uvs.append(Vector2(0.76, 0.76))
				colors.append(water_col)
			elif check_parks and _point_in_poly_entries(pt2, park_entries):
				uvs.append(Vector2(0.24, 0.76))
				colors.append(park_col)
			elif check_urban and _is_urban_courtyard(pt2, bldg_aabbs, roads, road_aabbs):
				uvs.append(Vector2(0.76, 0.76))
				colors.append(courtyard_col)
			else:
				uvs.append(Vector2(0.24, 0.76))
				colors.append(grass_col)

	for iz: int in range(res - 1):
		for ix: int in range(res - 1):
			var i00: int = base_idx + iz * res + ix
			var i10: int = i00 + 1
			var i01: int = i00 + res
			var i11: int = i01 + 1

			indices.append(i00)
			indices.append(i10)
			indices.append(i11)

			indices.append(i00)
			indices.append(i11)
			indices.append(i01)


static func _point_in_other_road(pt: Vector2, roads: Array[Dictionary], road_aabbs: Array[Rect2], skip_idx: int, margin: float = 0.15) -> bool:
	for idx: int in range(roads.size()):
		if idx == skip_idx:
			continue
		if idx < road_aabbs.size() and not road_aabbs[idx].has_point(pt):
			continue
		var other: Dictionary = roads[idx]
		var opts: PackedVector2Array = other.get("points_enu", other.get("points", PackedVector2Array()))
		if opts.size() < 2:
			continue
		var ohw: float = maxf(float(other.get("width_m", 6.4)), 2.0) * 0.5 + margin
		for j: int in range(opts.size() - 1):
			var a: Vector2 = opts[j]
			var b: Vector2 = opts[j + 1]
			var ab: Vector2 = b - a
			var l2: float = ab.length_squared()
			if l2 < 1e-4:
				continue
			var t: float = clampf((pt - a).dot(ab) / l2, 0.0, 1.0)
			if pt.distance_to(a + ab * t) <= ohw:
				return true
	return false


static func _append_collision_quad(
	a0: Vector3,
	b0: Vector3,
	a1: Vector3,
	b1: Vector3,
	faces: PackedVector3Array
) -> void:
	if (b1 - a0).cross(b0 - a0).dot(Vector3.UP) >= 0.0:
		faces.append(a0); faces.append(b0); faces.append(b1)
		faces.append(a0); faces.append(b1); faces.append(a1)
	else:
		faces.append(a0); faces.append(b1); faces.append(b0)
		faces.append(a0); faces.append(a1); faces.append(b1)


static func _append_road_ribbons(
	road: Dictionary,
	road_idx: int,
	all_roads: Array[Dictionary],
	road_aabbs: Array[Rect2],
	heights: PackedFloat32Array,
	chunk_origin_local: Vector3,
	chunk_size_m: float,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	road_trimesh_faces: PackedVector3Array
) -> void:
	var pts: PackedVector2Array = road.get("points_enu", road.get("points", PackedVector2Array()))
	if pts.size() < 2:
		return

	var width_m: float = maxf(float(road.get("width_m", 6.4)), 2.0)
	var half_w: float = width_m * 0.5
	var has_sidewalk: bool = bool(road.get("has_sidewalk", true))
	var sidewalk_w: float = maxf(float(road.get("sidewalk_width_m", 1.5)), 0.5) if has_sidewalk else 0.0
	var road_class: String = String(road.get("road_class", road.get("highway", "residential"))).to_lower()
	var is_marked_road: bool = road_class in ["primary", "secondary", "tertiary", "residential", "trunk"]
	var is_primary: bool = road_class in ["primary", "trunk"]

	var class_y_bias: float = 0.001 + float(road_idx % 7) * 0.0012
	if is_primary:
		class_y_bias = 0.010 + float(road_idx % 5) * 0.0010
	elif road_class == "secondary":
		class_y_bias = 0.006 + float(road_idx % 5) * 0.0010
	class_y_bias = clampf(class_y_bias, 0.001, 0.014)
	var road_y_off: float = ROAD_Y_OFFSET_M + class_y_bias

	var asphalt_col: Color = Color(0.95, 0.95, 0.95, 1.0)
	var sidewalk_col: Color = Color(0.84, 0.84, 0.82, 0.92)
	var curb_col: Color = Color(0.55, 0.55, 0.55, 0.90)
	var paint_col: Color = Color(0.98, 0.88, 0.42, 1.0) if is_primary else Color(0.98, 0.96, 0.92, 1.0)

	for i: int in range(pts.size() - 1):
		var seg_start: Vector2 = pts[i]
		var seg_end: Vector2 = pts[i + 1]
		var total_seg: Vector2 = seg_end - seg_start
		var total_len: float = total_seg.length()
		if total_len < 0.05:
			continue

		var dir: Vector2 = total_seg / total_len
		var perp: Vector2 = Vector2(-dir.y, dir.x)
		var seg_yl0: float = sample_heightgrid_bilinear(heights, seg_start.x - perp.x * half_w, seg_start.y - perp.y * half_w, chunk_origin_local, chunk_size_m)
		var seg_yr0: float = sample_heightgrid_bilinear(heights, seg_start.x + perp.x * half_w, seg_start.y + perp.y * half_w, chunk_origin_local, chunk_size_m)
		var seg_yl1: float = sample_heightgrid_bilinear(heights, seg_end.x - perp.x * half_w, seg_end.y - perp.y * half_w, chunk_origin_local, chunk_size_m)
		var seg_yr1: float = sample_heightgrid_bilinear(heights, seg_end.x + perp.x * half_w, seg_end.y + perp.y * half_w, chunk_origin_local, chunk_size_m)
		var max_seg_len: float = 6.5 if (absf(seg_yl1 - seg_yl0) > 1.2 or absf(seg_yr1 - seg_yr0) > 1.2) else ROAD_MAX_SEG_LEN_M
		var sub_count: int = maxi(1, int(ceil(total_len / max_seg_len)))

		for s_idx: int in range(sub_count):
			var t0: float = float(s_idx) / float(sub_count)
			var t1: float = float(s_idx + 1) / float(sub_count)
			var p0: Vector2 = seg_start.lerp(seg_end, t0)
			var p1: Vector2 = seg_start.lerp(seg_end, t1)
			var sub_len: float = p0.distance_to(p1)
			if sub_len < 0.05:
				continue

			var l0: Vector2 = p0 - perp * half_w
			var r0: Vector2 = p0 + perp * half_w
			var l1: Vector2 = p1 - perp * half_w
			var r1: Vector2 = p1 + perp * half_w

			var yl0: float = sample_heightgrid_bilinear(heights, l0.x, l0.y, chunk_origin_local, chunk_size_m)
			var yr0: float = sample_heightgrid_bilinear(heights, r0.x, r0.y, chunk_origin_local, chunk_size_m)
			var yl1: float = sample_heightgrid_bilinear(heights, l1.x, l1.y, chunk_origin_local, chunk_size_m)
			var yr1: float = sample_heightgrid_bilinear(heights, r1.x, r1.y, chunk_origin_local, chunk_size_m)

			var ym0: float = (yl0 + yr0) * 0.5
			var yd0: float = clampf(yr0 - yl0, -0.45, 0.45) * 0.5
			var yl0_eff: float = ym0 - yd0
			var yr0_eff: float = ym0 + yd0
			var ym1: float = (yl1 + yr1) * 0.5
			var yd1: float = clampf(yr1 - yl1, -0.45, 0.45) * 0.5
			var yl1_eff: float = ym1 - yd1
			var yr1_eff: float = ym1 + yd1

			_append_ribbon_quad(
				l0, yl0_eff + road_y_off,
				r0, yr0_eff + road_y_off,
				l1, yl1_eff + road_y_off,
				r1, yr1_eff + road_y_off,
				Vector2(0.0, 0.0), Vector2(0.48, 0.48),
				asphalt_col,
				verts, normals, uvs, colors, indices
			)
			_append_collision_quad(
				Vector3(l0.x, yl0_eff + ROAD_Y_OFFSET_M, l0.y),
				Vector3(r0.x, yr0_eff + ROAD_Y_OFFSET_M, r0.y),
				Vector3(l1.x, yl1_eff + ROAD_Y_OFFSET_M, l1.y),
				Vector3(r1.x, yr1_eff + ROAD_Y_OFFSET_M, r1.y),
				road_trimesh_faces
			)

			if has_sidewalk:
				var mid_seg: Vector2 = (p0 + p1) * 0.5
				var left_mid: Vector2 = mid_seg - perp * (half_w + sidewalk_w * 0.5)
				var right_mid: Vector2 = mid_seg + perp * (half_w + sidewalk_w * 0.5)
				var sl0_out: Vector2 = p0 - perp * (half_w + sidewalk_w)
				var sl0_in: Vector2 = p0 - perp * (half_w + CURB_WIDTH_M)
				var sl1_out: Vector2 = p1 - perp * (half_w + sidewalk_w)
				var sl1_in: Vector2 = p1 - perp * (half_w + CURB_WIDTH_M)
				var sr0_in: Vector2 = p0 + perp * (half_w + CURB_WIDTH_M)
				var sr0_out: Vector2 = p0 + perp * (half_w + sidewalk_w)
				var sr1_in: Vector2 = p1 + perp * (half_w + CURB_WIDTH_M)
				var sr1_out: Vector2 = p1 + perp * (half_w + sidewalk_w)
				var skip_left: bool = _point_in_other_road(left_mid, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sl0_out, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sl1_out, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sl0_in, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sl1_in, all_roads, road_aabbs, road_idx, 0.30)
				var skip_right: bool = _point_in_other_road(right_mid, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sr0_out, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sr1_out, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sr0_in, all_roads, road_aabbs, road_idx, 0.30) or _point_in_other_road(sr1_in, all_roads, road_aabbs, road_idx, 0.30)
				var left_curb_n: Vector3 = Vector3(perp.x, 0.0, perp.y)
				var right_curb_n: Vector3 = Vector3(-perp.x, 0.0, -perp.y)

				if not skip_left:
					_append_ribbon_quad_normal(
						sl0_out, yl0 + SIDEWALK_Y_OFFSET_M - 2.60,
						sl0_out, yl0 + SIDEWALK_Y_OFFSET_M,
						sl1_out, yl1 + SIDEWALK_Y_OFFSET_M - 2.60,
						sl1_out, yl1 + SIDEWALK_Y_OFFSET_M,
						right_curb_n,
						Vector2(0.52, 0.02), Vector2(0.98, 0.48),
						curb_col,
						verts, normals, uvs, colors, indices
					)
					_append_ribbon_quad(
						sl0_out, yl0 + SIDEWALK_Y_OFFSET_M,
						sl0_in, yl0 + SIDEWALK_Y_OFFSET_M,
						sl1_out, yl1 + SIDEWALK_Y_OFFSET_M,
						sl1_in, yl1 + SIDEWALK_Y_OFFSET_M,
						Vector2(0.52, 0.02), Vector2(0.98, 0.48),
						sidewalk_col,
						verts, normals, uvs, colors, indices
					)
					_append_ribbon_quad_normal(
						sl0_in, yl0 + SIDEWALK_Y_OFFSET_M,
						l0, yl0 + road_y_off,
						sl1_in, yl1 + SIDEWALK_Y_OFFSET_M,
						l1, yl1 + road_y_off,
						left_curb_n,
						Vector2(0.52, 0.02), Vector2(0.98, 0.48),
						curb_col,
						verts, normals, uvs, colors, indices
					)
					var ramp_l0: Vector2 = l0 - perp * 0.28
					var ramp_l1: Vector2 = l1 - perp * 0.28
					_append_collision_quad(
						Vector3(ramp_l0.x, yl0 + SIDEWALK_Y_OFFSET_M, ramp_l0.y),
						Vector3(l0.x, yl0 + ROAD_Y_OFFSET_M, l0.y),
						Vector3(ramp_l1.x, yl1 + SIDEWALK_Y_OFFSET_M, ramp_l1.y),
						Vector3(l1.x, yl1 + ROAD_Y_OFFSET_M, l1.y),
						road_trimesh_faces
					)
					_append_collision_quad(
						Vector3(sl0_out.x, yl0 + SIDEWALK_Y_OFFSET_M, sl0_out.y),
						Vector3(sl0_in.x, yl0 + SIDEWALK_Y_OFFSET_M, sl0_in.y),
						Vector3(sl1_out.x, yl1 + SIDEWALK_Y_OFFSET_M, sl1_out.y),
						Vector3(sl1_in.x, yl1 + SIDEWALK_Y_OFFSET_M, sl1_in.y),
						road_trimesh_faces
					)

				if not skip_right:
					_append_ribbon_quad_normal(
						r0, yr0 + road_y_off,
						sr0_in, yr0 + SIDEWALK_Y_OFFSET_M,
						r1, yr1 + road_y_off,
						sr1_in, yr1 + SIDEWALK_Y_OFFSET_M,
						right_curb_n,
						Vector2(0.52, 0.02), Vector2(0.98, 0.48),
						curb_col,
						verts, normals, uvs, colors, indices
					)
					_append_ribbon_quad(
						sr0_in, yr0 + SIDEWALK_Y_OFFSET_M,
						sr0_out, yr0 + SIDEWALK_Y_OFFSET_M,
						sr1_in, yr1 + SIDEWALK_Y_OFFSET_M,
						sr1_out, yr1 + SIDEWALK_Y_OFFSET_M,
						Vector2(0.52, 0.02), Vector2(0.98, 0.48),
						sidewalk_col,
						verts, normals, uvs, colors, indices
					)
					_append_ribbon_quad_normal(
						sr0_out, yr0 + SIDEWALK_Y_OFFSET_M,
						sr0_out, yr0 + SIDEWALK_Y_OFFSET_M - 2.60,
						sr1_out, yr1 + SIDEWALK_Y_OFFSET_M,
						sr1_out, yr1 + SIDEWALK_Y_OFFSET_M - 2.60,
						left_curb_n,
						Vector2(0.52, 0.02), Vector2(0.98, 0.48),
						curb_col,
						verts, normals, uvs, colors, indices
					)
					var ramp_r0: Vector2 = r0 + perp * 0.28
					var ramp_r1: Vector2 = r1 + perp * 0.28
					_append_collision_quad(
						Vector3(r0.x, yr0 + ROAD_Y_OFFSET_M, r0.y),
						Vector3(ramp_r0.x, yr0 + SIDEWALK_Y_OFFSET_M, ramp_r0.y),
						Vector3(r1.x, yr1 + ROAD_Y_OFFSET_M, r1.y),
						Vector3(ramp_r1.x, yr1 + SIDEWALK_Y_OFFSET_M, ramp_r1.y),
						road_trimesh_faces
					)
					_append_collision_quad(
						Vector3(sr0_in.x, yr0 + SIDEWALK_Y_OFFSET_M, sr0_in.y),
						Vector3(sr0_out.x, yr0 + SIDEWALK_Y_OFFSET_M, sr0_out.y),
						Vector3(sr1_in.x, yr1 + SIDEWALK_Y_OFFSET_M, sr1_in.y),
						Vector3(sr1_out.x, yr1 + SIDEWALK_Y_OFFSET_M, sr1_out.y),
						road_trimesh_faces
					)

		if is_marked_road and width_m >= 5.0 and total_len >= 10.0:
			var half_dash_w: float = LANE_DASH_WIDTH_M * 0.5
			var dist: float = 7.2
			while dist + LANE_DASH_LEN_M <= total_len - 7.2:
				var d0: Vector2 = seg_start + dir * dist
				var d1: Vector2 = seg_start + dir * (dist + LANE_DASH_LEN_M)
				var dmid: Vector2 = (d0 + d1) * 0.5
				if not _point_in_other_road(dmid, all_roads, road_aabbs, road_idx):
					var d_y_off: float = road_y_off + MARKING_Y_OFFSET_M + 0.014
					var dl0: Vector2 = d0 - perp * half_dash_w
					var dr0: Vector2 = d0 + perp * half_dash_w
					var dl1: Vector2 = d1 - perp * half_dash_w
					var dr1: Vector2 = d1 + perp * half_dash_w
					var dyl0: float = sample_heightgrid_bilinear(heights, dl0.x, dl0.y, chunk_origin_local, chunk_size_m) + d_y_off
					var dyr0: float = sample_heightgrid_bilinear(heights, dr0.x, dr0.y, chunk_origin_local, chunk_size_m) + d_y_off
					var dyl1: float = sample_heightgrid_bilinear(heights, dl1.x, dl1.y, chunk_origin_local, chunk_size_m) + d_y_off
					var dyr1: float = sample_heightgrid_bilinear(heights, dr1.x, dr1.y, chunk_origin_local, chunk_size_m) + d_y_off
					_append_ribbon_quad(
						dl0, dyl0,
						dr0, dyr0,
						dl1, dyl1,
						dr1, dyr1,
						Vector2(0.52, 0.02), Vector2(0.98, 0.48),
						paint_col,
						verts, normals, uvs, colors, indices
					)
				dist += LANE_DASH_PERIOD_M

			if total_len >= 16.0:
				var zebra_col: Color = Color(0.96, 0.95, 0.91, 1.0)
				var z_y_off: float = road_y_off + MARKING_Y_OFFSET_M + 0.014
				for end_dist: float in [4.6, total_len - 6.8]:
					var z0: Vector2 = seg_start + dir * end_dist
					var z1: Vector2 = seg_start + dir * (end_dist + 2.2)
					var zmid: Vector2 = (z0 + z1) * 0.5
					if _point_in_other_road(z0, all_roads, road_aabbs, road_idx) or _point_in_other_road(z1, all_roads, road_aabbs, road_idx) or _point_in_other_road(zmid, all_roads, road_aabbs, road_idx):
						continue
					var usable_w: float = width_m - 0.8
					var stripe_w: float = usable_w / 9.0
					for s_i: int in range(5):
						var lat_c: float = -usable_w * 0.5 + stripe_w * (0.5 + float(s_i) * 2.0)
						var hw: float = stripe_w * 0.5
						var zl0: Vector2 = z0 + perp * (lat_c - hw)
						var zr0: Vector2 = z0 + perp * (lat_c + hw)
						var zl1: Vector2 = z1 + perp * (lat_c - hw)
						var zr1: Vector2 = z1 + perp * (lat_c + hw)
						var zyl0: float = sample_heightgrid_bilinear(heights, zl0.x, zl0.y, chunk_origin_local, chunk_size_m) + z_y_off
						var zyr0: float = sample_heightgrid_bilinear(heights, zr0.x, zr0.y, chunk_origin_local, chunk_size_m) + z_y_off
						var zyl1: float = sample_heightgrid_bilinear(heights, zl1.x, zl1.y, chunk_origin_local, chunk_size_m) + z_y_off
						var zyr1: float = sample_heightgrid_bilinear(heights, zr1.x, zr1.y, chunk_origin_local, chunk_size_m) + z_y_off
						_append_ribbon_quad(
							zl0, zyl0,
							zr0, zyr0,
							zl1, zyl1,
							zr1, zyr1,
							Vector2(0.52, 0.02), Vector2(0.98, 0.48),
							zebra_col,
							verts, normals, uvs, colors, indices
						)


static func _append_ribbon_quad(
	a0: Vector2, ay0: float,
	b0: Vector2, by0: float,
	a1: Vector2, ay1: float,
	b1: Vector2, by1: float,
	uv_min: Vector2,
	uv_max: Vector2,
	col: Color,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	_append_ribbon_quad_normal(
		a0, ay0, b0, by0, a1, ay1, b1, by1,
		Vector3.UP, uv_min, uv_max, col,
		verts, normals, uvs, colors, indices
	)


static func _append_ribbon_quad_normal(
	a0: Vector2, ay0: float,
	b0: Vector2, by0: float,
	a1: Vector2, ay1: float,
	b1: Vector2, by1: float,
	n: Vector3,
	uv_min: Vector2,
	uv_max: Vector2,
	col: Color,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var base: int = verts.size()
	var v0: Vector3 = Vector3(a0.x, ay0, a0.y)
	var v1: Vector3 = Vector3(b0.x, by0, b0.y)
	var v2: Vector3 = Vector3(b1.x, by1, b1.y)
	var v3: Vector3 = Vector3(a1.x, ay1, a1.y)
	verts.append(v0)
	verts.append(v1)
	verts.append(v2)
	verts.append(v3)

	for _k: int in range(4):
		normals.append(n)
		colors.append(col)

	uvs.append(Vector2(uv_min.x + 0.008, uv_min.y + 0.008))
	uvs.append(Vector2(uv_max.x - 0.008, uv_min.y + 0.008))
	uvs.append(Vector2(uv_max.x - 0.008, uv_max.y - 0.008))
	uvs.append(Vector2(uv_min.x + 0.008, uv_max.y - 0.008))

	if (v2 - v0).cross(v1 - v0).dot(n) >= 0.0:
		indices.append(base); indices.append(base + 1); indices.append(base + 2)
		indices.append(base); indices.append(base + 2); indices.append(base + 3)
	else:
		indices.append(base); indices.append(base + 2); indices.append(base + 1)
		indices.append(base); indices.append(base + 3); indices.append(base + 2)


static func _append_intersection_aprons(
	roads: Array[Dictionary],
	road_aabbs: Array[Rect2],
	heights: PackedFloat32Array,
	chunk_origin_local: Vector3,
	chunk_size_m: float,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	road_trimesh_faces: PackedVector3Array
) -> void:
	if roads.is_empty():
		return

	var junctions: Array[Dictionary] = []
	# Polyline bend caps so curved streets never crack on exterior corners
	for r: Dictionary in roads:
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array()))
		if pts.size() < 3:
			continue
		var hw: float = maxf(float(r.get("width_m", 6.4)), 2.0) * 0.5
		for j: int in range(1, pts.size() - 1):
			junctions.append({"pos": pts[j], "rad": hw, "y_bias": 0.011})

	# Distinct road crossings & T-junctions
	for a_idx: int in range(roads.size()):
		var ra: Dictionary = roads[a_idx]
		var pts_a: PackedVector2Array = ra.get("points_enu", ra.get("points", PackedVector2Array()))
		var hwa: float = maxf(float(ra.get("width_m", 6.4)), 2.0) * 0.5
		for b_idx: int in range(a_idx + 1, roads.size()):
			if a_idx < road_aabbs.size() and b_idx < road_aabbs.size() and not road_aabbs[a_idx].intersects(road_aabbs[b_idx]):
				continue
			var rb: Dictionary = roads[b_idx]
			var pts_b: PackedVector2Array = rb.get("points_enu", rb.get("points", PackedVector2Array()))
			var hwb: float = maxf(float(rb.get("width_m", 6.4)), 2.0) * 0.5
			var pad_rad: float = maxf(hwa, hwb) + 0.25
			for ia: int in range(pts_a.size() - 1):
				var a0: Vector2 = pts_a[ia]
				var a1: Vector2 = pts_a[ia + 1]
				for ib: int in range(pts_b.size() - 1):
					var b0: Vector2 = pts_b[ib]
					var b1: Vector2 = pts_b[ib + 1]
					var hit: Variant = Geometry2D.segment_intersects_segment(a0, a1, b0, b1)
					if hit is Vector2:
						junctions.append({"pos": hit as Vector2, "rad": pad_rad, "y_bias": 0.015})
					else:
						for ep: Vector2 in [a0, a1]:
							var ab: Vector2 = b1 - b0
							var l2: float = ab.length_squared()
							if l2 < 1e-4:
								continue
							var t: float = clampf((ep - b0).dot(ab) / l2, 0.0, 1.0)
							var closest: Vector2 = b0 + ab * t
							if ep.distance_to(closest) <= hwb + 0.6:
								junctions.append({"pos": closest, "rad": pad_rad, "y_bias": 0.015})

	var dedup_junctions: Array[Dictionary] = []
	for cand: Dictionary in junctions:
		var c_pos: Vector2 = cand["pos"] as Vector2
		var c_rad: float = float(cand["rad"])
		var merged: bool = false
		for existing: Dictionary in dedup_junctions:
			var e_pos: Vector2 = existing["pos"] as Vector2
			var e_rad: float = float(existing["rad"])
			if c_pos.distance_to(e_pos) < 3.5 and e_rad >= c_rad:
				merged = true
				break
		if not merged:
			dedup_junctions.append(cand)

	var asphalt_col: Color = Color(0.95, 0.95, 0.95, 1.0)
	for j_d: Dictionary in dedup_junctions:
		var c: Vector2 = j_d["pos"] as Vector2
		var rad: float = float(j_d["rad"])
		var y_bias: float = float(j_d["y_bias"])
		var cy_ground: float = sample_heightgrid_bilinear(heights, c.x, c.y, chunk_origin_local, chunk_size_m)
		var cy_vis: float = cy_ground + ROAD_Y_OFFSET_M + y_bias
		var c_col: Vector3 = Vector3(c.x, cy_ground + ROAD_Y_OFFSET_M, c.y)
		var base: int = verts.size()
		verts.append(Vector3(c.x, cy_vis, c.y))
		normals.append(Vector3.UP)
		uvs.append(Vector2(0.24, 0.24))
		colors.append(asphalt_col)
		var segs: int = 8
		var rim_col: Array[Vector3] = []
		for k: int in range(segs):
			var ang: float = (float(k) / float(segs)) * TAU
			var ox: float = cos(ang) * rad
			var oz: float = sin(ang) * rad
			var rx: float = c.x + ox
			var rz: float = c.y + oz
			var ry_ground: float = sample_heightgrid_bilinear(heights, rx, rz, chunk_origin_local, chunk_size_m)
			ry_ground = lerpf(ry_ground, cy_ground, 0.25)
			var ry_vis: float = ry_ground + ROAD_Y_OFFSET_M + y_bias
			verts.append(Vector3(rx, ry_vis, rz))
			normals.append(Vector3.UP)
			uvs.append(Vector2(0.24 + 0.18 * cos(ang), 0.24 + 0.18 * sin(ang)))
			colors.append(asphalt_col)
			rim_col.append(Vector3(rx, ry_ground + ROAD_Y_OFFSET_M, rz))
		var skirt_base: int = verts.size()
		for k: int in range(segs):
			var ang: float = (float(k) / float(segs)) * TAU
			var rx: float = c.x + cos(ang) * rad
			var rz: float = c.y + sin(ang) * rad
			var ry_top: float = rim_col[k].y + y_bias
			var out_n: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
			verts.append(Vector3(rx, ry_top, rz))
			normals.append(out_n)
			uvs.append(Vector2(0.24, 0.24))
			colors.append(asphalt_col)
			verts.append(Vector3(rx, ry_top - 1.2, rz))
			normals.append(out_n)
			uvs.append(Vector2(0.24, 0.24))
			colors.append(asphalt_col)
		for k: int in range(segs):
			var next_k: int = (k + 1) % segs
			indices.append(base)
			indices.append(base + 1 + k)
			indices.append(base + 1 + next_k)
			var s0_top: int = skirt_base + k * 2
			var s0_bot: int = s0_top + 1
			var s1_top: int = skirt_base + next_k * 2
			var s1_bot: int = s1_top + 1
			indices.append(s0_top)
			indices.append(s0_bot)
			indices.append(s1_top)
			indices.append(s1_top)
			indices.append(s0_bot)
			indices.append(s1_bot)
			road_trimesh_faces.append(c_col)
			road_trimesh_faces.append(rim_col[k])
			road_trimesh_faces.append(rim_col[next_k])
