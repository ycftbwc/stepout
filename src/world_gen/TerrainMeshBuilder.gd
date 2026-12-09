# src/world_gen/TerrainMeshBuilder.gd
class_name TerrainMeshBuilder
extends RefCounted

const GRID_RES: int = 33
const IMPOSTOR_RES: int = 5
const ROAD_Y_OFFSET_M: float = 0.13
const SIDEWALK_Y_OFFSET_M: float = 0.10
const ROAD_SLAB_THICKNESS_M: float = 0.20
const ROAD_SLAB_OVERLAP_M: float = 0.02
const ROAD_MAX_SEG_LEN_M: float = 16.0
const CURB_WIDTH_M: float = 0.22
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
	chunk_size_m: float = 200.0
) -> Dictionary:
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()

	_append_terrain_grid(
		heights,
		chunk_origin_local,
		chunk_size_m,
		GRID_RES,
		verts,
		normals,
		uvs,
		colors,
		indices
	)

	var road_slabs: Array[Dictionary] = []
	for road: Dictionary in roads:
		_append_road_ribbons(
			road,
			heights,
			chunk_origin_local,
			chunk_size_m,
			verts,
			normals,
			uvs,
			colors,
			indices,
			road_slabs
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


static func _append_terrain_grid(
	heights: PackedFloat32Array,
	chunk_origin_local: Vector3,
	chunk_size_m: float,
	res: int,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var base_idx: int = verts.size()
	var step: float = chunk_size_m / float(res - 1)
	var grass_col: Color = Color(0.92, 0.94, 0.90, 1.0)

	for iz: int in range(res):
		var v_frac: float = float(iz) / float(res - 1)
		var lz: float = chunk_origin_local.z + float(iz) * step
		for ix: int in range(res):
			var u_frac: float = float(ix) / float(res - 1)
			var lx: float = chunk_origin_local.x + float(ix) * step
			var ly: float = sample_heightgrid_bilinear(heights, lx, lz, chunk_origin_local, chunk_size_m)

			var h_l: float = sample_heightgrid_bilinear(heights, lx - step, lz, chunk_origin_local, chunk_size_m)
			var h_r: float = sample_heightgrid_bilinear(heights, lx + step, lz, chunk_origin_local, chunk_size_m)
			var h_d: float = sample_heightgrid_bilinear(heights, lx, lz - step, chunk_origin_local, chunk_size_m)
			var h_u: float = sample_heightgrid_bilinear(heights, lx, lz + step, chunk_origin_local, chunk_size_m)
			var n: Vector3 = Vector3(h_l - h_r, 2.0 * step, h_d - h_u).normalized()

			verts.append(Vector3(lx, ly, lz))
			normals.append(n)
			uvs.append(Vector2(u_frac * 0.5, 0.5 + v_frac * 0.5))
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


static func _append_road_ribbons(
	road: Dictionary,
	heights: PackedFloat32Array,
	chunk_origin_local: Vector3,
	chunk_size_m: float,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	road_slabs: Array[Dictionary]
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

	var asphalt_col: Color = Color(0.95, 0.95, 0.95, 1.0)
	var sidewalk_col: Color = Color(0.92, 0.92, 0.90, 0.92)
	var curb_col: Color = Color(0.447, 0.439, 0.420, 0.90) # #72706B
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
		var sub_count: int = maxi(1, int(ceil(total_len / ROAD_MAX_SEG_LEN_M)))

		for s_idx: int in range(sub_count):
			var t0: float = float(s_idx) / float(sub_count)
			var t1: float = float(s_idx + 1) / float(sub_count)
			var p0: Vector2 = seg_start.lerp(seg_end, t0)
			var p1: Vector2 = seg_start.lerp(seg_end, t1)
			var sub_len: float = p0.distance_to(p1)
			if sub_len < 0.05:
				continue

			var y0: float = sample_heightgrid_bilinear(heights, p0.x, p0.y, chunk_origin_local, chunk_size_m)
			var y1: float = sample_heightgrid_bilinear(heights, p1.x, p1.y, chunk_origin_local, chunk_size_m)

			# Asphalt ribbon: quad (0.0..0.5, 0.0..0.5)
			_append_ribbon_quad(
				p0 - perp * half_w, y0 + ROAD_Y_OFFSET_M,
				p0 + perp * half_w, y0 + ROAD_Y_OFFSET_M,
				p1 - perp * half_w, y1 + ROAD_Y_OFFSET_M,
				p1 + perp * half_w, y1 + ROAD_Y_OFFSET_M,
				Vector2(0.0, 0.0), Vector2(0.5, 0.5),
				asphalt_col,
				verts, normals, uvs, colors, indices
			)

			# Sidewalk + curb strips: quad (0.5..1.0, 0.0..0.5)
			if has_sidewalk:
				_append_ribbon_quad(
					p0 - perp * (half_w + sidewalk_w), y0 + SIDEWALK_Y_OFFSET_M,
					p0 - perp * (half_w + CURB_WIDTH_M), y0 + SIDEWALK_Y_OFFSET_M,
					p1 - perp * (half_w + sidewalk_w), y1 + SIDEWALK_Y_OFFSET_M,
					p1 - perp * (half_w + CURB_WIDTH_M), y1 + SIDEWALK_Y_OFFSET_M,
					Vector2(0.5, 0.0), Vector2(1.0, 0.5),
					sidewalk_col,
					verts, normals, uvs, colors, indices
				)
				_append_ribbon_quad(
					p0 - perp * (half_w + CURB_WIDTH_M), y0 + ROAD_Y_OFFSET_M - 0.005,
					p0 - perp * half_w, y0 + ROAD_Y_OFFSET_M - 0.005,
					p1 - perp * (half_w + CURB_WIDTH_M), y1 + ROAD_Y_OFFSET_M - 0.005,
					p1 - perp * half_w, y1 + ROAD_Y_OFFSET_M - 0.005,
					Vector2(0.5, 0.0), Vector2(1.0, 0.5),
					curb_col,
					verts, normals, uvs, colors, indices
				)

				_append_ribbon_quad(
					p0 + perp * half_w, y0 + ROAD_Y_OFFSET_M - 0.005,
					p0 + perp * (half_w + CURB_WIDTH_M), y0 + ROAD_Y_OFFSET_M - 0.005,
					p1 + perp * half_w, y1 + ROAD_Y_OFFSET_M - 0.005,
					p1 + perp * (half_w + CURB_WIDTH_M), y1 + ROAD_Y_OFFSET_M - 0.005,
					Vector2(0.5, 0.0), Vector2(1.0, 0.5),
					curb_col,
					verts, normals, uvs, colors, indices
				)
				_append_ribbon_quad(
					p0 + perp * (half_w + CURB_WIDTH_M), y0 + SIDEWALK_Y_OFFSET_M,
					p0 + perp * (half_w + sidewalk_w), y0 + SIDEWALK_Y_OFFSET_M,
					p1 + perp * (half_w + CURB_WIDTH_M), y1 + SIDEWALK_Y_OFFSET_M,
					p1 + perp * (half_w + sidewalk_w), y1 + SIDEWALK_Y_OFFSET_M,
					Vector2(0.5, 0.0), Vector2(1.0, 0.5),
					sidewalk_col,
					verts, normals, uvs, colors, indices
				)

			var mid_xz: Vector2 = (p0 + p1) * 0.5
			var mid_y: float = (y0 + y1) * 0.5 + ROAD_Y_OFFSET_M - ROAD_SLAB_THICKNESS_M * 0.5
			var yaw: float = atan2(dir.x, dir.y)
			road_slabs.append({
				"center": Vector3(mid_xz.x, mid_y, mid_xz.y),
				"size": Vector3(width_m + sidewalk_w * 2.0, ROAD_SLAB_THICKNESS_M, sub_len + ROAD_SLAB_OVERLAP_M),
				"yaw": yaw,
			})

		# Painted center dashed lane lines + stop bars
		if is_marked_road and width_m >= 5.0 and total_len >= 6.0:
			var half_dash_w: float = LANE_DASH_WIDTH_M * 0.5
			var dist: float = 2.0
			while dist + LANE_DASH_LEN_M <= total_len - 2.0:
				var d0: Vector2 = seg_start + dir * dist
				var d1: Vector2 = seg_start + dir * (dist + LANE_DASH_LEN_M)
				var dy0: float = sample_heightgrid_bilinear(heights, d0.x, d0.y, chunk_origin_local, chunk_size_m) + ROAD_Y_OFFSET_M + MARKING_Y_OFFSET_M
				var dy1: float = sample_heightgrid_bilinear(heights, d1.x, d1.y, chunk_origin_local, chunk_size_m) + ROAD_Y_OFFSET_M + MARKING_Y_OFFSET_M
				_append_ribbon_quad(
					d0 - perp * half_dash_w, dy0,
					d0 + perp * half_dash_w, dy0,
					d1 - perp * half_dash_w, dy1,
					d1 + perp * half_dash_w, dy1,
					Vector2(0.5, 0.0), Vector2(1.0, 0.5),
					paint_col,
					verts, normals, uvs, colors, indices
				)
				dist += LANE_DASH_PERIOD_M

			# Stop bar near segment end
			var sb0: Vector2 = seg_end - dir * 1.4
			var sb1: Vector2 = seg_end - dir * 1.05
			var sby: float = sample_heightgrid_bilinear(heights, sb0.x, sb0.y, chunk_origin_local, chunk_size_m) + ROAD_Y_OFFSET_M + MARKING_Y_OFFSET_M
			_append_ribbon_quad(
				sb0 - perp * (half_w - 0.35), sby,
				sb0 + perp * (half_w - 0.35), sby,
				sb1 - perp * (half_w - 0.35), sby,
				sb1 + perp * (half_w - 0.35), sby,
				Vector2(0.5, 0.0), Vector2(1.0, 0.5),
				Color(0.98, 0.96, 0.92, 1.0),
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
	var base: int = verts.size()
	verts.append(Vector3(a0.x, ay0, a0.y))
	verts.append(Vector3(b0.x, by0, b0.y))
	verts.append(Vector3(b1.x, by1, b1.y))
	verts.append(Vector3(a1.x, ay1, a1.y))

	for _k: int in range(4):
		normals.append(Vector3.UP)
		colors.append(col)

	uvs.append(Vector2(uv_min.x + 0.008, uv_min.y + 0.008))
	uvs.append(Vector2(uv_max.x - 0.008, uv_min.y + 0.008))
	uvs.append(Vector2(uv_max.x - 0.008, uv_max.y - 0.008))
	uvs.append(Vector2(uv_min.x + 0.008, uv_max.y - 0.008))

	indices.append(base)
	indices.append(base + 2)
	indices.append(base + 1)
	indices.append(base)
	indices.append(base + 3)
	indices.append(base + 2)
