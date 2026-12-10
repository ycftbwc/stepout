class_name MinimapWidget
extends Control

const MAP_SIZE_PX: float = 150.0
const MAP_SCALE: float = 0.68
const BG_COLOR: Color = Color(0.063, 0.082, 0.110, 0.722) # #10151CB8
const PARK_COLOR: Color = Color(0.24, 0.48, 0.28, 0.7)
const WATER_COLOR: Color = Color(0.18, 0.46, 0.68, 0.8)
const BUILDING_COLOR: Color = Color(0.32, 0.36, 0.44, 0.8)
const ROAD_MAJOR_COLOR: Color = Color(0.86, 0.68, 0.38, 0.88)
const ROAD_MINOR_COLOR: Color = Color(0.62, 0.66, 0.72, 0.78)
const POI_OPEN_COLOR: Color = Color(0.95, 0.72, 0.32, 0.95)
const POI_CLOSED_COLOR: Color = Color(0.45, 0.48, 0.54, 0.65)
const PLAYER_COLOR: Color = Color(0.96, 0.97, 0.99, 1.0)
const BORDER_COLOR: Color = Color(1.0, 1.0, 1.0, 0.18)

var _snapshot: Dictionary = {}
var _camera_yaw_rad: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(MAP_SIZE_PX, MAP_SIZE_PX)
	size = Vector2(MAP_SIZE_PX, MAP_SIZE_PX)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func update_snapshot(snap: Dictionary, camera_yaw_rad: float) -> void:
	_snapshot = snap
	_camera_yaw_rad = camera_yaw_rad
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


func _draw() -> void:
	var center: Vector2 = size * 0.5
	var radius: float = minf(size.x, size.y) * 0.5 - 2.0
	var cos_y: float = cos(-_camera_yaw_rad)
	var sin_y: float = sin(-_camera_yaw_rad)

	# Dark slate circular background
	draw_circle(center, radius, BG_COLOR)

	# Parks
	var parks: Array = _snapshot.get("parks", []) as Array
	for p_var: Variant in parks:
		if p_var is Dictionary:
			var poly: PackedVector2Array = _to_screen_poly((p_var as Dictionary).get("pts", []), center, cos_y, sin_y)
			if poly.size() >= 3:
				draw_colored_polygon(poly, PARK_COLOR)

	# Water
	var water: Array = _snapshot.get("water", []) as Array
	for w_var: Variant in water:
		if w_var is Dictionary:
			var poly: PackedVector2Array = _to_screen_poly((w_var as Dictionary).get("pts", []), center, cos_y, sin_y)
			if poly.size() >= 3:
				draw_colored_polygon(poly, WATER_COLOR)

	# Buildings
	var buildings: Array = _snapshot.get("buildings", []) as Array
	for b_var: Variant in buildings:
		if b_var is Dictionary:
			var poly: PackedVector2Array = _to_screen_poly((b_var as Dictionary).get("pts", []), center, cos_y, sin_y)
			if poly.size() >= 3:
				draw_colored_polygon(poly, BUILDING_COLOR)

	# Roads
	var roads: Array = _snapshot.get("roads", []) as Array
	for r_var: Variant in roads:
		if r_var is Dictionary:
			var r_dict: Dictionary = r_var as Dictionary
			var line_pts: PackedVector2Array = _to_screen_poly(r_dict.get("pts", []), center, cos_y, sin_y)
			if line_pts.size() >= 2:
				var w_m: float = float(r_dict.get("width", 4.0))
				var col: Color = ROAD_MAJOR_COLOR if w_m >= 8.0 else ROAD_MINOR_COLOR
				var px_w: float = clampf(w_m * 0.25, 1.5, 4.0)
				draw_polyline(line_pts, col, px_w, true)

	# POIs
	var pois: Array = _snapshot.get("pois", []) as Array
	for poi_var: Variant in pois:
		if poi_var is Dictionary:
			var poi_dict: Dictionary = poi_var as Dictionary
			var pos_v: Variant = poi_dict.get("pos", Vector2.ZERO)
			if pos_v is Vector2:
				var sp: Vector2 = _world_to_minimap(pos_v as Vector2, center, cos_y, sin_y)
				if sp.distance_to(center) <= radius - 4.0:
					var is_open: bool = bool(poi_dict.get("is_open", true))
					draw_circle(sp, 3.0, POI_OPEN_COLOR if is_open else POI_CLOSED_COLOR)

	# [N] compass tick on rim
	var north_dir: Vector2 = Vector2(-sin_y, -cos_y).normalized()
	var north_pos: Vector2 = center + north_dir * (radius - 9.0)
	var font: Font = ThemeDB.fallback_font
	if font != null:
		draw_string(font, north_pos + Vector2(-4.0, 4.0), "N", HORIZONTAL_ALIGNMENT_CENTER, -1, 10, Color(0.95, 0.72, 0.36, 0.95))

	# Player directional triangle at center (pointing up)
	var tri: PackedVector2Array = PackedVector2Array([
		center + Vector2(0.0, -6.5),
		center + Vector2(4.5, 5.0),
		center + Vector2(0.0, 2.5),
		center + Vector2(-4.5, 5.0),
	])
	draw_colored_polygon(tri, PLAYER_COLOR)

	# Subtle circular border
	draw_arc(center, radius, 0.0, TAU, 48, BORDER_COLOR, 1.5, true)
