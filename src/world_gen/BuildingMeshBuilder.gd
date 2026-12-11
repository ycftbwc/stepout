class_name BuildingMeshBuilder
extends RefCounted

const MAX_FOOTPRINT_VERTS: int = 16
const FLOOR_HEIGHT_M: float = 3.0
const GABLE_RIDGE_HEIGHT_M: float = 2.0

const FACADE_SWATCHES: Array[Color] = [
	Color(0.922, 0.878, 0.796, 1.0), # warm cream
	Color(0.898, 0.733, 0.588, 1.0), # apricot stucco
	Color(0.737, 0.427, 0.329, 1.0), # terracotta rust
	Color(0.808, 0.620, 0.604, 1.0), # dusty rose
	Color(0.855, 0.816, 0.737, 1.0), # travertine
	Color(0.725, 0.745, 0.635, 1.0), # pale olive plaster
	Color(0.749, 0.761, 0.753, 1.0), # coastal limestone grey
	Color(0.478, 0.533, 0.588, 1.0), # slate blue-grey
	Color(0.824, 0.659, 0.369, 1.0), # mustard ochre
	Color(0.835, 0.745, 0.608, 1.0), # sandy sandstone
	Color(0.588, 0.400, 0.322, 1.0), # brick brown
	Color(0.412, 0.545, 0.569, 1.0), # modern reflective glass teal-grey
	Color(0.933, 0.922, 0.894, 1.0), # whitewashed plaster
	Color(0.678, 0.624, 0.569, 1.0), # taupe
	Color(0.784, 0.678, 0.549, 1.0), # warm ochre-beige
	Color(0.616, 0.643, 0.667, 1.0), # weathered concrete
]


static func douglas_peucker(pts: PackedVector2Array, epsilon: float = 0.5) -> PackedVector2Array:
	var work: PackedVector2Array = pts
	if work.size() > 3 and work[0].distance_to(work[work.size() - 1]) < 0.01:
		work = work.slice(0, work.size() - 1)
	var eps: float = maxf(0.05, epsilon)
	var res: PackedVector2Array = _dp_recursive(work, eps)
	var guard: int = 0
	while res.size() > MAX_FOOTPRINT_VERTS and guard < 8:
		eps *= 1.5
		res = _dp_recursive(work, eps)
		guard += 1
	if res.size() < 3 and work.size() >= 3:
		return PackedVector2Array([work[0], work[work.size() / 3], work[(2 * work.size()) / 3]])
	return res


static func _dp_recursive(pts: PackedVector2Array, epsilon: float) -> PackedVector2Array:
	var n: int = pts.size()
	if n <= 3:
		return pts

	var dmax: float = 0.0
	var index: int = 0
	var p_start: Vector2 = pts[0]
	var p_end: Vector2 = pts[n - 1]

	for i: int in range(1, n - 1):
		var d: float = _point_segment_distance(pts[i], p_start, p_end)
		if d > dmax:
			index = i
			dmax = d

	if dmax > epsilon:
		var left: PackedVector2Array = _dp_recursive(pts.slice(0, index + 1), epsilon)
		var right: PackedVector2Array = _dp_recursive(pts.slice(index, n), epsilon)
		var out: PackedVector2Array = PackedVector2Array()
		for i: int in range(left.size() - 1):
			out.append(left[i])
		for i: int in range(right.size()):
			out.append(right[i])
		return out

	return PackedVector2Array([p_start, p_end])


static func compute_obb_2d(pts: PackedVector2Array) -> Dictionary:
	if pts.is_empty():
		return {
			"center": Vector2.ZERO,
			"half_extents": Vector2(1.0, 1.0),
			"yaw": 0.0,
		}

	var best_area: float = INF
	var best_center: Vector2 = pts[0]
	var best_half: Vector2 = Vector2(1.0, 1.0)
	var best_yaw: float = 0.0

	var n: int = pts.size()
	for i: int in range(n):
		var p0: Vector2 = pts[i]
		var p1: Vector2 = pts[(i + 1) % n]
		var edge: Vector2 = p1 - p0
		if edge.length_squared() < 1e-6:
			continue

		var ux: Vector2 = edge.normalized()
		var uy: Vector2 = Vector2(-ux.y, ux.x)

		var min_x: float = INF
		var max_x: float = -INF
		var min_y: float = INF
		var max_y: float = -INF

		for j: int in range(n):
			var px: float = pts[j].dot(ux)
			var py: float = pts[j].dot(uy)
			min_x = minf(min_x, px)
			max_x = maxf(max_x, px)
			min_y = minf(min_y, py)
			max_y = maxf(max_y, py)

		var w: float = maxf(max_x - min_x, 0.5)
		var h: float = maxf(max_y - min_y, 0.5)
		var area: float = w * h
		if area < best_area:
			best_area = area
			var cx_proj: float = (min_x + max_x) * 0.5
			var cy_proj: float = (min_y + max_y) * 0.5
			best_center = ux * cx_proj + uy * cy_proj
			best_half = Vector2(w * 0.5, h * 0.5)
			best_yaw = atan2(ux.y, ux.x)

	return {
		"center": best_center,
		"half_extents": best_half,
		"yaw": best_yaw,
	}


static func build_chunk_buildings_buffers(
	buildings: Array[Dictionary],
	heights: PackedFloat32Array,
	chunk_origin_local: Vector3,
	chunk_size_m: float = 200.0,
	weekday: int = 0,
	minute_of_day: int = 720,
	is_holiday: bool = false
) -> Dictionary:
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var uv2s: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()

	var imp_verts: PackedVector3Array = PackedVector3Array()
	var imp_normals: PackedVector3Array = PackedVector3Array()
	var imp_uvs: PackedVector2Array = PackedVector2Array()
	var imp_colors: PackedColorArray = PackedColorArray()
	var imp_indices: PackedInt32Array = PackedInt32Array()

	var colliders: Array[Dictionary] = []

	for b: Dictionary in buildings:
		var osm_id: int = int(b.get("id", b.get("osm_id", 0)))
		if osm_id == 727030139:
			continue
		var raw_fp: PackedVector2Array = b.get("footprint_enu", b.get("footprint", PackedVector2Array()))
		if raw_fp.size() < 3:
			continue

		var fp: PackedVector2Array = raw_fp
		if fp.size() > 10:
			fp = douglas_peucker(fp, 0.75)
		if fp.size() < 3:
			continue

		fp = _ensure_ccw(fp)
		var obb: Dictionary = compute_obb_2d(fp)
		var center_xz: Vector2 = obb["center"]
		var half_ext: Vector2 = obb["half_extents"]
		var yaw: float = float(obb["yaw"])

		var center_y: float = TerrainMeshBuilder.sample_heightgrid_bilinear(
			heights, center_xz.x, center_xz.y, chunk_origin_local, chunk_size_m
		)
		var min_base_y: float = center_y
		var max_base_y: float = center_y
		for p: Vector2 in fp:
			var py: float = TerrainMeshBuilder.sample_heightgrid_bilinear(
				heights, p.x, p.y, chunk_origin_local, chunk_size_m
			)
			min_base_y = minf(min_base_y, py)
			max_base_y = maxf(max_base_y, py)
		var wall_base_y: float = max_base_y
		var height_m: float = clampf(float(b.get("height_m", 6.2)), 2.5, 160.0)
		var roof_shape: String = String(b.get("roof_shape", "flat")).to_lower()
		var bldg_seed: float = 0.05 + (float(abs(osm_id) % 900) / 1000.0)
		var tags_dict: Dictionary = b.get("tags", {}) as Dictionary
		var btype_lc: String = String(b.get("building", tags_dict.get("building", "yes"))).to_lower()
		var bname_lc: String = String(b.get("name", "")).to_lower()
		var is_mosque: bool = (btype_lc == "mosque" or "mosque" in btype_lc or "cami" in bname_lc)
		var base_span: float = max_base_y - min_base_y
		if base_span <= 0.35 and not is_mosque:
			wall_base_y = min_base_y - 0.5
		var is_institutional: bool = is_mosque or (btype_lc in ["college", "university", "college_university", "school", "hospital", "dormitory", "library", "civic", "public", "stadium"])
		var oh_expr: String = String(b.get("opening_hours", tags_dict.get("opening_hours", "")))
		var open_state: int = OpeningHoursParser.evaluate(oh_expr, weekday, minute_of_day, is_holiday)
		var open_ratio: float = 0.35
		if open_state == OpeningHoursParser.OpenState.OPEN or open_state == OpeningHoursParser.OpenState.CLOSING_SOON:
			open_ratio = 1.0
		elif open_state == OpeningHoursParser.OpenState.CLOSED:
			open_ratio = 0.0

		var wall_col_idx: float = _resolve_wall_col_idx(b, tags_dict, osm_id)
		var base_rgb: Color = _resolve_building_color(b, osm_id)
		var bay_width_m: float = 2.6 + (float(abs(osm_id) % 13) / 12.0) * 1.2
		var floor_h: float = 2.8 + (float(abs(osm_id) % 7) / 6.0) * 0.75
		if is_mosque:
			var stone_var: float = (float(abs(osm_id) % 11) - 5.0) * 0.008
			base_rgb = Color(0.91 + stone_var, 0.88 + stone_var, 0.81 + stone_var, 1.0)
			wall_col_idx = 1.0
			bay_width_m = 4.2
			floor_h = maxf(4.2, height_m * 0.5)

		var wall_uv2: Vector2 = Vector2(wall_col_idx + bldg_seed, open_ratio)
		var roof_uv2: Vector2 = Vector2(3.0 + bldg_seed, 0.0)
		var hvac_uv2: Vector2 = Vector2(2.0 + bldg_seed, 0.0)

		_append_building_walls(fp, wall_base_y, height_m, base_rgb, wall_uv2, verts, normals, uvs, uv2s, colors, indices, bay_width_m, floor_h)

		# Deep grounded foundation plinth flush below facade (min_base_y - 3.6 up to wall_base_y + 0.03)
		if base_span > 0.35 or is_mosque:
			var plinth_col: Color = Color(base_rgb.r * 0.74, base_rgb.g * 0.74, base_rgb.b * 0.74, 0.76)
			var plinth_bottom_y: float = min_base_y - 3.6
			var plinth_h: float = (wall_base_y + 0.03) - plinth_bottom_y
			_append_extruded_band(
				fp, plinth_bottom_y, plinth_h, plinth_col, roof_uv2,
				verts, normals, uvs, uv2s, colors, indices, false
			)

		# Perimeter parapet band on clean footprint + non-self-intersecting flat roof cap
		if is_mosque or height_m >= 18.0:
			var cornice_col: Color = Color(base_rgb.r * 0.88, base_rgb.g * 0.88, base_rgb.b * 0.88, 0.90)
			_append_extruded_band(
				fp, wall_base_y + height_m - 0.30, 0.30, cornice_col, roof_uv2,
				verts, normals, uvs, uv2s, colors, indices, false
			)

		var poly_area: float = _poly_area_abs(fp)
		if roof_shape == "gabled" and fp.size() <= 8 and not is_mosque:
			_append_gabled_roof(obb, wall_base_y + height_m, base_rgb, roof_uv2, verts, normals, uvs, uv2s, colors, indices)
		else:
			_append_flat_roof(fp, wall_base_y + height_m, base_rgb, roof_uv2, verts, normals, uvs, uv2s, colors, indices)
			if is_mosque:
				var dome_r: float = clampf(minf(half_ext.x, half_ext.y) * 0.62, 3.0, 11.0)
				var dome_h: float = dome_r * 0.72
				var dome_col: Color = Color(0.58, 0.63, 0.68, 1.0)
				_append_dome_cap(
					center_xz, dome_r, wall_base_y + height_m, dome_h,
					base_rgb, dome_col, roof_uv2,
					verts, normals, uvs, uv2s, colors, indices
				)
				var m_ux: Vector2 = Vector2(cos(yaw), sin(yaw))
				var m_uy: Vector2 = Vector2(-m_ux.y, m_ux.x)
				var minaret_xz: Vector2 = center_xz + m_ux * (half_ext.x * 0.72) + m_uy * (half_ext.y * 0.72)
				var minaret_top_y: float = wall_base_y + height_m + maxf(10.0, height_m * 0.7)
				var minaret_h: float = minaret_top_y - wall_base_y
				_append_oriented_box(
					Vector3(minaret_xz.x, wall_base_y + minaret_h * 0.5, minaret_xz.y),
					Vector3(1.7, minaret_h, 1.7),
					yaw,
					base_rgb,
					wall_uv2,
					verts, normals, uvs, uv2s, colors, indices
				)
				_append_conical_spire(
					minaret_xz, 0.95, minaret_top_y, 3.5,
					dome_col, roof_uv2,
					verts, normals, uvs, uv2s, colors, indices
				)
			# Rooftop Mechanical HVAC Box & Water Tank on flat roofs
			elif not is_mosque and poly_area >= 95.0 and height_m >= 9.0 and half_ext.x >= 2.0 and half_ext.y >= 2.0 and Geometry2D.is_point_in_polygon(center_xz, fp):
				var hvac_col: Color = Color(0.55, 0.57, 0.60, 0.85)
				var ux: Vector2 = Vector2(cos(yaw), sin(yaw))
				var uy: Vector2 = Vector2(-ux.y, ux.x)
				var hvac_offset: Vector2 = ux * (half_ext.x * 0.28) + uy * (half_ext.y * 0.22)
				_append_oriented_box(
					Vector3(center_xz.x + hvac_offset.x, wall_base_y + height_m + 0.60, center_xz.y + hvac_offset.y),
					Vector3(1.8, 1.2, 2.2),
					yaw,
					hvac_col,
					hvac_uv2,
					verts, normals, uvs, uv2s, colors, indices
				)
				if height_m >= 16.0 and abs(osm_id) % 2 == 0:
					var tank_col: Color = Color(0.68, 0.70, 0.72, 0.90)
					var tank_offset: Vector2 = -ux * (half_ext.x * 0.24) - uy * (half_ext.y * 0.20)
					_append_oriented_box(
						Vector3(center_xz.x + tank_offset.x, wall_base_y + height_m + 0.50, center_xz.y + tank_offset.y),
						Vector3(1.1, 1.0, 1.1),
						yaw,
						tank_col,
						hvac_uv2,
						verts, normals, uvs, uv2s, colors, indices
					)
				if height_m >= 16.0 and abs(osm_id) % 3 == 0:
					var solar_tank_col: Color = Color(0.84, 0.86, 0.88, 0.95)
					var solar_panel_col: Color = Color(0.14, 0.20, 0.34, 0.95)
					var solar_offset: Vector2 = -ux * (half_ext.x * 0.22) + uy * (half_ext.y * 0.26)
					_append_oriented_box(
						Vector3(center_xz.x + solar_offset.x, wall_base_y + height_m + 0.78, center_xz.y + solar_offset.y),
						Vector3(1.2, 0.42, 0.42),
						yaw,
						solar_tank_col,
						hvac_uv2,
						verts, normals, uvs, uv2s, colors, indices
					)
					var panel_offset: Vector2 = solar_offset + uy * 0.65
					_append_oriented_box(
						Vector3(center_xz.x + panel_offset.x, wall_base_y + height_m + 0.38, center_xz.y + panel_offset.y),
						Vector3(1.3, 0.14, 0.95),
						yaw,
						solar_panel_col,
						roof_uv2,
						verts, normals, uvs, uv2s, colors, indices
					)

		# Upper-floor balcony slabs (>= 2 levels) along longest straight exterior wall
		var levels: int = int(floor(height_m / floor_h))
		if not is_institutional and levels >= 2 and height_m >= 6.0:
			var b_best_len: float = 0.0
			var b_best_mid: Vector2 = center_xz
			var b_best_yaw: float = yaw
			var b_best_n: Vector2 = Vector2.ZERO
			for ei: int in range(fp.size()):
				var ep0: Vector2 = fp[ei]
				var ep1: Vector2 = fp[(ei + 1) % fp.size()]
				var ed: Vector2 = ep1 - ep0
				var elen: float = ed.length()
				if elen > b_best_len:
					b_best_len = elen
					b_best_mid = (ep0 + ep1) * 0.5
					b_best_n = Vector2(ed.y, -ed.x).normalized()
					b_best_yaw = atan2(ed.y, ed.x)
			if b_best_len >= 4.0:
				var balc_col: Color = Color(base_rgb.r * 0.86, base_rgb.g * 0.86, base_rgb.b * 0.86, 0.92)
				var balc_pos: Vector2 = b_best_mid + b_best_n * 0.52
				var balc_w: float = clampf(b_best_len * 0.38, 2.0, 4.5)
				var max_balc: int = mini(levels - 1, 2)
				for lvl: int in range(1, max_balc + 1):
					_append_oriented_box(
						Vector3(balc_pos.x, wall_base_y + float(lvl) * floor_h, balc_pos.y),
						Vector3(balc_w, 0.22, 1.05),
						b_best_yaw,
						balc_col,
						roof_uv2,
						verts, normals, uvs, uv2s, colors, indices
					)

		# Shopfront Awning attached directly flush along the longest straight exterior wall
		var is_shopfront: bool = open_ratio >= 0.9 or tags_dict.has("shop") or tags_dict.has("amenity")
		if not is_institutional and is_shopfront and height_m >= 3.5:
			var best_len: float = 0.0
			var best_mid: Vector2 = center_xz
			var best_yaw: float = yaw
			var best_n: Vector2 = Vector2.ZERO
			for ei: int in range(fp.size()):
				var ep0: Vector2 = fp[ei]
				var ep1: Vector2 = fp[(ei + 1) % fp.size()]
				var ed: Vector2 = ep1 - ep0
				var elen: float = ed.length()
				if elen > best_len:
					best_len = elen
					best_mid = (ep0 + ep1) * 0.5
					best_n = Vector2(ed.y, -ed.x).normalized()
					best_yaw = atan2(ed.y, ed.x)
			if best_len >= 3.0:
				var awning_palette: Array[Color] = [
					Color(0.545, 0.173, 0.196, 0.95), # burgundy
					Color(0.165, 0.435, 0.424, 0.95), # teal
					Color(0.180, 0.310, 0.545, 0.95), # cobalt
					Color(0.376, 0.447, 0.235, 0.95), # olive
					Color(0.769, 0.541, 0.165, 0.95), # saffron
				]
				var awning_col: Color = awning_palette[abs(osm_id) % awning_palette.size()]
				var awning_pos: Vector2 = best_mid + best_n * 0.55
				var awning_w: float = clampf(best_len * 0.52, 2.2, 6.5)
				_append_oriented_box(
					Vector3(awning_pos.x, wall_base_y + 3.0, awning_pos.y),
					Vector3(awning_w, 0.22, 1.1),
					best_yaw,
					awning_col,
					roof_uv2,
					verts, normals, uvs, uv2s, colors, indices
				)

		_append_impostor_prism(center_xz, half_ext, yaw, wall_base_y, height_m, base_rgb, imp_verts, imp_normals, imp_uvs, imp_colors, imp_indices)

		var col_min_y: float = min_base_y - 3.6
		var col_max_y: float = wall_base_y + height_m
		var col_h: float = maxf(col_max_y - col_min_y, 1.0)
		var col_cy: float = (col_min_y + col_max_y) * 0.5
		var hull: PackedVector2Array = Geometry2D.convex_hull(fp)
		var hull_area: float = _poly_area_abs(hull)
		if fp.size() > 5 and hull_area > poly_area * 1.28 and poly_area > 80.0:
			for ci: int in range(fp.size()):
				var cp0: Vector2 = fp[ci]
				var cp1: Vector2 = fp[(ci + 1) % fp.size()]
				var ced: Vector2 = cp1 - cp0
				var clen: float = ced.length()
				if clen < 2.0:
					continue
				var cmid: Vector2 = (cp0 + cp1) * 0.5
				var cn_in: Vector2 = Vector2(-ced.y, ced.x).normalized()
				var wall_c: Vector2 = cmid + cn_in * 0.65
				colliders.append({
					"center": Vector3(wall_c.x, col_cy, wall_c.y),
					"size": Vector3(clen, col_h, 1.3),
					"yaw": atan2(ced.y, ced.x),
				})
		else:
			colliders.append({
				"center": Vector3(center_xz.x, col_cy, center_xz.y),
				"size": Vector3(half_ext.x * 2.0, col_h, half_ext.y * 2.0),
				"yaw": yaw,
			})

	return {
		"mesh_buffers": {
			"verts": verts,
			"normals": normals,
			"uvs": uvs,
			"uv2s": uv2s,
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
		"colliders": colliders,
	}


static func _offset_polygon_outward(fp: PackedVector2Array, dist: float) -> PackedVector2Array:
	var n: int = fp.size()
	var out: PackedVector2Array = PackedVector2Array()
	out.resize(n)
	for i: int in range(n):
		var prev_p: Vector2 = fp[(i - 1 + n) % n]
		var curr_p: Vector2 = fp[i]
		var next_p: Vector2 = fp[(i + 1) % n]

		var e0: Vector2 = (curr_p - prev_p).normalized()
		var e1: Vector2 = (next_p - curr_p).normalized()
		var n0: Vector2 = Vector2(e0.y, -e0.x)
		var n1: Vector2 = Vector2(e1.y, -e1.x)

		var bisector: Vector2 = n0 + n1
		var len_sq: float = bisector.length_squared()
		if len_sq < 1e-5:
			out[i] = curr_p + n0 * dist
		else:
			var miter_dir: Vector2 = bisector / sqrt(len_sq)
			var denom: float = maxf(miter_dir.dot(n0), 0.35)
			var miter_len: float = minf(dist / denom, dist * 2.5)
			out[i] = curr_p + miter_dir * miter_len
	return out


static func _append_extruded_band(
	fp: PackedVector2Array,
	y_bot: float,
	band_h: float,
	col: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	cap_top: bool = true
) -> void:
	var n: int = fp.size()
	var y_top: float = y_bot + band_h

	for i: int in range(n):
		var p0: Vector2 = fp[i]
		var p1: Vector2 = fp[(i + 1) % n]
		var edge: Vector2 = p1 - p0
		if edge.length_squared() < 0.0025:
			continue
		var out_n2: Vector2 = Vector2(edge.y, -edge.x).normalized()
		var normal: Vector3 = Vector3(out_n2.x, 0.0, out_n2.y)
		_append_quad_checked(
			Vector3(p0.x, y_bot, p0.y),
			Vector3(p1.x, y_bot, p1.y),
			Vector3(p1.x, y_top, p1.y),
			Vector3(p0.x, y_top, p0.y),
			normal, col, uv2_val,
			verts, normals, uvs, uv2s, colors, indices
		)

	if cap_top:
		_append_flat_roof(fp, y_top, col, uv2_val, verts, normals, uvs, uv2s, colors, indices)



static func _append_oriented_box(
	center: Vector3,
	size: Vector3,
	yaw: float,
	col: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5

	var ux: Vector2 = Vector2(cos(yaw), sin(yaw))
	var uz: Vector2 = Vector2(-ux.y, ux.x)

	var dx: Vector3 = Vector3(ux.x, 0.0, ux.y) * hx
	var dy: Vector3 = Vector3(0.0, hy, 0.0)
	var dz: Vector3 = Vector3(uz.x, 0.0, uz.y) * hz

	var p000: Vector3 = center - dx - dy - dz
	var p100: Vector3 = center + dx - dy - dz
	var p101: Vector3 = center + dx - dy + dz
	var p001: Vector3 = center - dx - dy + dz

	var p010: Vector3 = center - dx + dy - dz
	var p110: Vector3 = center + dx + dy - dz
	var p111: Vector3 = center + dx + dy + dz
	var p011: Vector3 = center - dx + dy + dz

	var nx: Vector3 = Vector3(ux.x, 0.0, ux.y)
	var nz: Vector3 = Vector3(uz.x, 0.0, uz.y)

	_append_quad_checked(p001, p101, p111, p011, nz, col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_quad_checked(p100, p000, p010, p110, -nz, col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_quad_checked(p101, p100, p110, p111, nx, col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_quad_checked(p000, p001, p011, p010, -nx, col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_quad_checked(p011, p111, p110, p010, Vector3.UP, col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_quad_checked(p000, p100, p101, p001, Vector3.DOWN, col, uv2_val, verts, normals, uvs, uv2s, colors, indices)


static func _append_quad_checked(
	v0: Vector3,
	v1: Vector3,
	v2: Vector3,
	v3: Vector3,
	n: Vector3,
	col: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var b: int = verts.size()
	verts.append(v0)
	verts.append(v1)
	verts.append(v2)
	verts.append(v3)
	for _k: int in range(4):
		normals.append(n)
		uv2s.append(uv2_val)
		colors.append(col)
	uvs.append(Vector2(0.0, 0.0))
	uvs.append(Vector2(1.0, 0.0))
	uvs.append(Vector2(1.0, 1.0))
	uvs.append(Vector2(0.0, 1.0))

	if (v2 - v0).cross(v1 - v0).dot(n) >= 0.0:
		indices.append(b)
		indices.append(b + 1)
		indices.append(b + 2)
		indices.append(b)
		indices.append(b + 2)
		indices.append(b + 3)
	else:
		indices.append(b)
		indices.append(b + 2)
		indices.append(b + 1)
		indices.append(b)
		indices.append(b + 3)
		indices.append(b + 2)


static func _append_building_walls(
	fp: PackedVector2Array,
	base_y: float,
	height_m: float,
	rgb: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array,
	bay_width_m: float = 3.0,
	floor_h: float = FLOOR_HEIGHT_M
) -> void:
	var n: int = fp.size()
	var floors_v: float = maxf(1.0, roundf(height_m / floor_h))
	var col_bot: Color = Color(rgb.r, rgb.g, rgb.b, 0.55)
	var col_top: Color = Color(rgb.r, rgb.g, rgb.b, 1.0)

	for i: int in range(n):
		var p0: Vector2 = fp[i]
		var p1: Vector2 = fp[(i + 1) % n]
		var edge: Vector2 = p1 - p0
		var edge_len: float = edge.length()
		if edge_len < 0.05:
			continue

		var out_n2: Vector2 = Vector2(edge.y, -edge.x).normalized()
		var normal: Vector3 = Vector3(out_n2.x, 0.0, out_n2.y)
		var u_tiles: float = maxf(1.0, roundf(edge_len / bay_width_m))

		var b: int = verts.size()
		verts.append(Vector3(p0.x, base_y, p0.y))
		verts.append(Vector3(p1.x, base_y, p1.y))
		verts.append(Vector3(p1.x, base_y + height_m, p1.y))
		verts.append(Vector3(p0.x, base_y + height_m, p0.y))

		for _k: int in range(4):
			normals.append(normal)
			uv2s.append(uv2_val)

		uvs.append(Vector2(0.0, 0.0))
		uvs.append(Vector2(u_tiles, 0.0))
		uvs.append(Vector2(u_tiles, floors_v))
		uvs.append(Vector2(0.0, floors_v))

		colors.append(col_bot)
		colors.append(col_bot)
		colors.append(col_top)
		colors.append(col_top)

		indices.append(b)
		indices.append(b + 1)
		indices.append(b + 2)
		indices.append(b)
		indices.append(b + 2)
		indices.append(b + 3)


static func _append_flat_roof(
	fp: PackedVector2Array,
	roof_y: float,
	rgb: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var n: int = fp.size()
	if n < 3:
		return

	var roof_col: Color = Color(rgb.r * 0.85, rgb.g * 0.85, rgb.b * 0.85, 1.0)
	var b: int = verts.size()
	for i: int in range(n):
		verts.append(Vector3(fp[i].x, roof_y, fp[i].y))
		normals.append(Vector3.UP)
		uvs.append(Vector2(fp[i].x * 0.1, fp[i].y * 0.1))
		uv2s.append(uv2_val)
		colors.append(roof_col)

	var tris: PackedInt32Array = Geometry2D.triangulate_polygon(fp)
	if tris.size() >= 3:
		var i: int = 0
		while i + 2 < tris.size():
			var i0: int = tris[i]
			var i1: int = tris[i + 1]
			var i2: int = tris[i + 2]
			var v0: Vector3 = verts[b + i0]
			var v1: Vector3 = verts[b + i1]
			var v2: Vector3 = verts[b + i2]
			if (v2 - v0).cross(v1 - v0).y >= 0.0:
				indices.append(b + i0)
				indices.append(b + i1)
				indices.append(b + i2)
			else:
				indices.append(b + i0)
				indices.append(b + i2)
				indices.append(b + i1)
			i += 3
	else:
		var hull: PackedVector2Array = Geometry2D.convex_hull(fp)
		if hull.size() >= 3:
			var hb: int = verts.size()
			for hp: Vector2 in hull:
				verts.append(Vector3(hp.x, roof_y, hp.y))
				normals.append(Vector3.UP)
				uvs.append(Vector2(hp.x * 0.1, hp.y * 0.1))
				uv2s.append(uv2_val)
				colors.append(roof_col)
			for i: int in range(1, hull.size() - 1):
				var v0: Vector3 = verts[hb]
				var v1: Vector3 = verts[hb + i]
				var v2: Vector3 = verts[hb + i + 1]
				if (v2 - v0).cross(v1 - v0).y >= 0.0:
					indices.append(hb)
					indices.append(hb + i)
					indices.append(hb + i + 1)
				else:
					indices.append(hb)
					indices.append(hb + i + 1)
					indices.append(hb + i)


static func _poly_area_abs(pts: PackedVector2Array) -> float:
	if pts.size() < 3:
		return 0.0
	var a2: float = 0.0
	var n: int = pts.size()
	for i: int in range(n):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % n]
		a2 += (a.x * b.y - b.x * a.y)
	return absf(0.5 * a2)


static func _append_gabled_roof(
	obb: Dictionary,
	eave_y: float,
	rgb: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var c: Vector2 = obb["center"]
	var he: Vector2 = obb["half_extents"]
	var yaw: float = float(obb["yaw"])
	var ux: Vector2 = Vector2(cos(yaw), sin(yaw))
	var uy: Vector2 = Vector2(-ux.y, ux.x)

	var p00: Vector2 = c - ux * he.x - uy * he.y
	var p10: Vector2 = c + ux * he.x - uy * he.y
	var p11: Vector2 = c + ux * he.x + uy * he.y
	var p01: Vector2 = c - ux * he.x + uy * he.y
	var r0: Vector2 = c - ux * he.x
	var r1: Vector2 = c + ux * he.x

	var roof_col: Color = Color(rgb.r * 0.80, rgb.g * 0.80, rgb.b * 0.80, 1.0)
	var ridge_y: float = eave_y + GABLE_RIDGE_HEIGHT_M

	var v00: Vector3 = Vector3(p00.x, eave_y, p00.y)
	var v10: Vector3 = Vector3(p10.x, eave_y, p10.y)
	var v11: Vector3 = Vector3(p11.x, eave_y, p11.y)
	var v01: Vector3 = Vector3(p01.x, eave_y, p01.y)
	var vr0: Vector3 = Vector3(r0.x, ridge_y, r0.y)
	var vr1: Vector3 = Vector3(r1.x, ridge_y, r1.y)

	_append_tri(v00, v10, vr1, roof_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_tri(v00, vr1, vr0, roof_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_tri(v11, v01, vr0, roof_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_tri(v11, vr0, vr1, roof_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_tri(v01, v00, vr0, roof_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
	_append_tri(v10, v11, vr1, roof_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)


static func _append_tri(
	a: Vector3,
	b: Vector3,
	c: Vector3,
	col: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var n: Vector3 = (c - a).cross(b - a).normalized()
	if n.length_squared() < 0.5:
		n = Vector3.UP
	var idx: int = verts.size()
	verts.append(a)
	verts.append(b)
	verts.append(c)
	for _k: int in range(3):
		normals.append(n)
		uv2s.append(uv2_val)
		colors.append(col)
	uvs.append(Vector2(0.0, 0.0))
	uvs.append(Vector2(1.0, 0.0))
	uvs.append(Vector2(0.5, 1.0))
	indices.append(idx)
	indices.append(idx + 1)
	indices.append(idx + 2)


static func _append_impostor_prism(
	c: Vector2,
	he: Vector2,
	yaw: float,
	base_y: float,
	height_m: float,
	rgb: Color,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var ux: Vector2 = Vector2(cos(yaw), sin(yaw))
	var uy: Vector2 = Vector2(-ux.y, ux.x)
	var corners: Array[Vector2] = [
		c - ux * he.x - uy * he.y,
		c + ux * he.x - uy * he.y,
		c + ux * he.x + uy * he.y,
		c - ux * he.x + uy * he.y,
	]
	var col: Color = Color(rgb.r, rgb.g, rgb.b, 0.75)

	for i: int in range(4):
		var p0: Vector2 = corners[i]
		var p1: Vector2 = corners[(i + 1) % 4]
		var e: Vector2 = p1 - p0
		var n2: Vector2 = Vector2(e.y, -e.x).normalized()
		var n3: Vector3 = Vector3(n2.x, 0.0, n2.y)
		var b: int = verts.size()
		verts.append(Vector3(p0.x, base_y, p0.y))
		verts.append(Vector3(p1.x, base_y, p1.y))
		verts.append(Vector3(p1.x, base_y + height_m, p1.y))
		verts.append(Vector3(p0.x, base_y + height_m, p0.y))
		for _k: int in range(4):
			normals.append(n3)
			colors.append(col)
		uvs.append(Vector2(0.0, 0.0))
		uvs.append(Vector2(1.0, 0.0))
		uvs.append(Vector2(1.0, 1.0))
		uvs.append(Vector2(0.0, 1.0))
		indices.append(b)
		indices.append(b + 1)
		indices.append(b + 2)
		indices.append(b)
		indices.append(b + 2)
		indices.append(b + 3)


static func _resolve_wall_col_idx(b: Dictionary, tags_dict: Dictionary, osm_id: int) -> float:
	var mat_str: String = String(b.get("material", tags_dict.get("building:material", ""))).to_lower()
	if mat_str in ["brick", "clinker", "terracotta"]:
		return 2.0
	if mat_str in ["glass", "concrete", "metal", "steel", "panel"]:
		return 0.0
	if mat_str in ["plaster", "stucco", "stone", "sandstone", "limestone"]:
		return 1.0

	var btype: String = String(b.get("building", tags_dict.get("building", "yes"))).to_lower()
	if btype in ["commercial", "office", "retail", "supermarket", "shop", "civic", "public", "hospital"]:
		return 0.0
	if btype in ["industrial", "warehouse", "factory", "garage", "terrace"]:
		return 2.0

	var cstr: String = String(b.get("colour", tags_dict.get("building:colour", ""))).strip_edges()
	if not cstr.is_empty() and Color.html_is_valid(cstr):
		var c: Color = Color.html(cstr)
		if c.r > c.b + 0.14 and c.r > 0.45:
			return 2.0
		if c.s < 0.15 and c.v < 0.65:
			return 0.0
		return 1.0

	return float(abs(osm_id) % 3)


static func _resolve_building_color(b: Dictionary, osm_id: int) -> Color:
	var raw_col: Color = FACADE_SWATCHES[abs(osm_id) % FACADE_SWATCHES.size()]
	if b.has("color") and b["color"] is Color:
		raw_col = b["color"]
	else:
		var cstr: String = String(b.get("colour", "")).strip_edges()
		if not cstr.is_empty() and Color.html_is_valid(cstr):
			raw_col = Color.html(cstr)
	var h_jitter: float = (float(abs(osm_id) % 17) / 16.0 - 0.5) * 0.04
	var v_jitter: float = (float((abs(osm_id) / 17) % 11) / 10.0 - 0.5) * 0.10
	var h: float = fposmod(raw_col.h + h_jitter, 1.0)
	var s: float = minf(raw_col.s, 0.54)
	var v: float = clampf(raw_col.v + v_jitter, 0.24, 0.90)
	return Color.from_hsv(h, s, v, 1.0)


static func _ensure_ccw(pts: PackedVector2Array) -> PackedVector2Array:
	var area2: float = 0.0
	var n: int = pts.size()
	for i: int in range(n):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % n]
		area2 += (a.x * b.y - b.x * a.y)
	if area2 < 0.0:
		var rev: PackedVector2Array = PackedVector2Array()
		rev.resize(n)
		for i: int in range(n):
			rev[i] = pts[n - 1 - i]
		return rev
	return pts


static func _point_segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab: Vector2 = b - a
	var len_sq: float = ab.length_squared()
	if len_sq < 1e-8:
		return p.distance_to(a)
	var t: float = clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	var proj: Vector2 = a + ab * t
	return p.distance_to(proj)


static func _append_dome_cap(
	center_xz: Vector2,
	radius: float,
	base_y: float,
	dome_h: float,
	drum_col: Color,
	dome_col: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var segs: int = 10
	var drum_h: float = clampf(dome_h * 0.25, 0.8, 2.2)
	var dome_base_y: float = base_y + drum_h

	# Octagonal/decagonal drum
	for i: int in range(segs):
		var a0: float = TAU * float(i) / float(segs)
		var a1: float = TAU * float(i + 1) / float(segs)
		var p0: Vector3 = Vector3(center_xz.x + cos(a0) * radius, base_y, center_xz.y + sin(a0) * radius)
		var p1: Vector3 = Vector3(center_xz.x + cos(a1) * radius, base_y, center_xz.y + sin(a1) * radius)
		var p2: Vector3 = Vector3(p1.x, dome_base_y, p1.z)
		var p3: Vector3 = Vector3(p0.x, dome_base_y, p0.z)
		var a_mid: float = (a0 + a1) * 0.5
		var drum_n: Vector3 = Vector3(cos(a_mid), 0.0, sin(a_mid))
		_append_quad_checked(p0, p1, p2, p3, drum_n, drum_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)

	# Hemisphere cap (3 rings + apex)
	var rings: int = 3
	for r_idx: int in range(rings):
		var phi0: float = (PI * 0.5) * float(r_idx) / float(rings)
		var phi1: float = (PI * 0.5) * float(r_idx + 1) / float(rings)
		var rad0: float = radius * cos(phi0)
		var rad1: float = radius * cos(phi1)
		var y0: float = dome_base_y + dome_h * sin(phi0)
		var y1: float = dome_base_y + dome_h * sin(phi1)
		for i: int in range(segs):
			var a0: float = TAU * float(i) / float(segs)
			var a1: float = TAU * float(i + 1) / float(segs)
			var b0: Vector3 = Vector3(center_xz.x + cos(a0) * rad0, y0, center_xz.y + sin(a0) * rad0)
			var b1: Vector3 = Vector3(center_xz.x + cos(a1) * rad0, y0, center_xz.y + sin(a1) * rad0)
			if r_idx == rings - 1:
				var apex: Vector3 = Vector3(center_xz.x, dome_base_y + dome_h, center_xz.y)
				_append_tri(b0, b1, apex, dome_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
			else:
				var t0: Vector3 = Vector3(center_xz.x + cos(a0) * rad1, y1, center_xz.y + sin(a0) * rad1)
				var t1: Vector3 = Vector3(center_xz.x + cos(a1) * rad1, y1, center_xz.y + sin(a1) * rad1)
				var a_mid: float = (a0 + a1) * 0.5
				var phi_mid: float = (phi0 + phi1) * 0.5
				var dome_n: Vector3 = Vector3(cos(a_mid) * cos(phi_mid), sin(phi_mid), sin(a_mid) * cos(phi_mid)).normalized()
				_append_quad_checked(b0, b1, t1, t0, dome_n, dome_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)


static func _append_conical_spire(
	center_xz: Vector2,
	radius: float,
	base_y: float,
	spire_h: float,
	spire_col: Color,
	uv2_val: Vector2,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uv2s: PackedVector2Array,
	colors: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var segs: int = 8
	var apex: Vector3 = Vector3(center_xz.x, base_y + spire_h, center_xz.y)
	for i: int in range(segs):
		var a0: float = TAU * float(i) / float(segs)
		var a1: float = TAU * float(i + 1) / float(segs)
		var b0: Vector3 = Vector3(center_xz.x + cos(a0) * radius, base_y, center_xz.y + sin(a0) * radius)
		var b1: Vector3 = Vector3(center_xz.x + cos(a1) * radius, base_y, center_xz.y + sin(a1) * radius)
		_append_tri(b0, b1, apex, spire_col, uv2_val, verts, normals, uvs, uv2s, colors, indices)
