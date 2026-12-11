class_name OsmWorldMapWidget
extends Control

signal coordinate_picked(lat: float, lon: float)
signal teleport_requested(lat: float, lon: float)
signal route_requested(lat: float, lon: float, label: String)

const TILE_SIZE: float = 256.0
const MIN_ZOOM: int = 2
const MAX_ZOOM: int = 16
const MAX_CACHE_TILES: int = 48
const MAX_INFLIGHT: int = 2
const TILE_DISK_CACHE_DIR: String = "user://osm_tile_cache"
const OSM_TILE_URL := "https://tile.openstreetmap.org/%d/%d/%d.png"
const USER_AGENT := "StepOut/0.1 (Linux; +https://github.com/ycftbwc/stepout)"

var center_lat: float = 36.9914
var center_lon: float = 35.3308
var zoom: int = 13
var pin_lat: float = 36.9914
var pin_lon: float = 35.3308
var has_pin: bool = true
var player_lat: float = 36.9914
var player_lon: float = 35.3308
var player_yaw_rad: float = 0.0
var tiles_enabled: bool = false

var _adana_roads: Array[Dictionary] = []
var _adana_water: Array[Dictionary] = []
var _adana_parks: Array[Dictionary] = []
var _adana_buildings: Array[Dictionary] = []
var _adana_districts: Array[Dictionary] = []
var _has_custom_adana_vectors: bool = false

var _pack_reader: RegionalPackReader = null
var _sb_detail_cache: Dictionary = {}
var _sb_detail_lru: Array[Vector2i] = []
const MAX_SB_DETAIL_CACHE: int = 36

var _nav_route_merc: PackedVector2Array = PackedVector2Array()
var _nav_dest_lat: float = 0.0
var _nav_dest_lon: float = 0.0
var _nav_dest_name: String = ""
var _nav_distance_m: float = 0.0
var _has_nav_route: bool = false

var _http_slots: Array[HTTPRequest] = []
var _inflight: Dictionary = {}
var _tile_queue: Array[Dictionary] = []
var _queued_keys: Dictionary = {}
var _tex_cache: Dictionary = {}
var _tex_lru: Array[String] = []
var _failed_keys: Dictionary = {}

var _dragging: bool = false
var _drag_moved: bool = false
var _drag_start: Vector2 = Vector2.ZERO
var _last_drag_pos: Vector2 = Vector2.ZERO

const CONTINENTS: Array[Dictionary] = [
	{
		"name": "North America",
		"pts": [
			Vector2(70.0, -165.0), Vector2(68.0, -135.0), Vector2(60.0, -95.0),
			Vector2(52.0, -56.0), Vector2(44.0, -64.0), Vector2(41.0, -70.0),
			Vector2(35.0, -75.0), Vector2(30.0, -81.0), Vector2(25.0, -80.0),
			Vector2(28.0, -83.0), Vector2(29.0, -95.0), Vector2(20.0, -96.0),
			Vector2(21.0, -87.0), Vector2(15.0, -84.0), Vector2(8.0, -78.0),
			Vector2(14.0, -92.0), Vector2(23.0, -106.0), Vector2(32.0, -117.0),
			Vector2(38.0, -123.0), Vector2(48.0, -125.0), Vector2(58.0, -137.0),
			Vector2(60.0, -150.0), Vector2(65.0, -168.0)
		]
	},
	{
		"name": "South America",
		"pts": [
			Vector2(11.0, -75.0), Vector2(10.0, -62.0), Vector2(4.0, -51.0),
			Vector2(-6.0, -35.0), Vector2(-23.0, -43.0), Vector2(-35.0, -54.0),
			Vector2(-46.0, -67.0), Vector2(-55.0, -68.0), Vector2(-53.0, -74.0),
			Vector2(-41.0, -74.0), Vector2(-18.0, -71.0), Vector2(-5.0, -81.0),
			Vector2(4.0, -77.0)
		]
	},
	{
		"name": "Europe",
		"pts": [
			Vector2(36.0, -9.0), Vector2(43.0, -9.0), Vector2(44.0, -2.0),
			Vector2(48.0, -5.0), Vector2(51.0, 2.0), Vector2(54.0, 8.0),
			Vector2(57.0, 9.0), Vector2(58.0, 6.0), Vector2(63.0, 5.0),
			Vector2(70.0, 20.0), Vector2(71.0, 28.0), Vector2(69.0, 32.0),
			Vector2(60.0, 30.0), Vector2(55.0, 21.0), Vector2(46.0, 30.0),
			Vector2(45.0, 36.0), Vector2(41.5, 29.0), Vector2(40.5, 26.2),
			Vector2(38.0, 24.0), Vector2(36.8, 22.5), Vector2(39.0, 20.0),
			Vector2(42.0, 19.0), Vector2(45.5, 13.8), Vector2(42.0, 15.0),
			Vector2(38.2, 15.6), Vector2(40.5, 14.0), Vector2(44.4, 8.9),
			Vector2(43.3, 5.4), Vector2(41.4, 2.2), Vector2(36.7, -4.4)
		]
	},
	{
		"name": "Great Britain",
		"pts": [
			Vector2(50.1, -5.5), Vector2(51.5, 1.4), Vector2(53.5, 0.1),
			Vector2(57.5, -1.8), Vector2(58.6, -3.1), Vector2(55.0, -5.0),
			Vector2(53.4, -3.1), Vector2(51.4, -3.2)
		]
	},
	{
		"name": "Anatolia",
		"pts": [
			Vector2(41.2, 29.1), Vector2(41.6, 32.3), Vector2(42.0, 35.1),
			Vector2(41.0, 37.9), Vector2(41.5, 41.5), Vector2(39.7, 44.5),
			Vector2(37.2, 44.8), Vector2(36.8, 41.2), Vector2(36.8, 38.0),
			Vector2(36.1, 36.1), Vector2(36.6, 35.5), Vector2(36.8, 34.6),
			Vector2(36.1, 33.6), Vector2(36.9, 30.7), Vector2(36.2, 29.6),
			Vector2(37.0, 27.4), Vector2(38.4, 27.1), Vector2(39.5, 26.1),
			Vector2(40.4, 26.7)
		]
	},
	{
		"name": "Cyprus",
		"pts": [
			Vector2(35.1, 32.3), Vector2(35.3, 33.4), Vector2(35.7, 34.6),
			Vector2(34.9, 34.0), Vector2(34.6, 33.0), Vector2(34.7, 32.4)
		]
	},
	{
		"name": "Africa",
		"pts": [
			Vector2(35.0, -6.0), Vector2(37.0, 10.0), Vector2(32.0, 15.0),
			Vector2(31.0, 32.0), Vector2(22.0, 37.0), Vector2(12.0, 44.0),
			Vector2(11.0, 51.0), Vector2(2.0, 45.0), Vector2(-11.0, 40.0),
			Vector2(-26.0, 33.0), Vector2(-35.0, 20.0), Vector2(-28.0, 15.0),
			Vector2(-15.0, 12.0), Vector2(-4.0, 9.0), Vector2(4.0, 6.0),
			Vector2(5.0, -8.0), Vector2(15.0, -17.0), Vector2(26.0, -14.0)
		]
	},
	{
		"name": "Asia",
		"pts": [
			Vector2(41.5, 41.5), Vector2(43.0, 47.0), Vector2(47.0, 48.0),
			Vector2(55.0, 60.0), Vector2(70.0, 70.0), Vector2(73.0, 110.0),
			Vector2(68.0, 170.0), Vector2(60.0, 165.0), Vector2(52.0, 141.0),
			Vector2(40.0, 129.0), Vector2(35.0, 129.0), Vector2(31.0, 122.0),
			Vector2(22.0, 114.0), Vector2(10.0, 106.0), Vector2(2.0, 103.0),
			Vector2(16.0, 96.0), Vector2(22.0, 91.0), Vector2(8.0, 77.0),
			Vector2(23.0, 68.0), Vector2(25.0, 57.0), Vector2(29.0, 48.0),
			Vector2(26.0, 50.0), Vector2(13.0, 45.0), Vector2(28.0, 35.0),
			Vector2(33.0, 35.0), Vector2(36.1, 36.1), Vector2(36.8, 38.0),
			Vector2(36.8, 41.2), Vector2(37.2, 44.8), Vector2(39.7, 44.5)
		]
	},
	{
		"name": "Australia",
		"pts": [
			Vector2(-12.0, 131.0), Vector2(-12.0, 142.0), Vector2(-20.0, 149.0),
			Vector2(-28.0, 153.0), Vector2(-38.0, 148.0), Vector2(-38.0, 140.0),
			Vector2(-32.0, 132.0), Vector2(-35.0, 118.0), Vector2(-22.0, 114.0),
			Vector2(-16.0, 123.0)
		]
	}
]

const SEYHAN_RIVER_PTS: Array[Vector2] = [
	Vector2(37.055, 35.335),
	Vector2(37.032, 35.332),
	Vector2(37.015, 35.336),
	Vector2(36.998, 35.334),
	Vector2(36.985, 35.332),
	Vector2(36.968, 35.326),
	Vector2(36.950, 35.318)
]

const FALLBACK_SEYHAN_LAKE_POLY: Array[Vector2] = [
	Vector2(37.037, 35.316),
	Vector2(37.048, 35.308),
	Vector2(37.065, 35.310),
	Vector2(37.082, 35.324),
	Vector2(37.078, 35.344),
	Vector2(37.058, 35.350),
	Vector2(37.042, 35.342),
	Vector2(37.036, 35.332)
]

const FALLBACK_ADANA_PARKS: Array[Dictionary] = [
	{
		"name": "Merkez Park",
		"pts": [
			Vector2(37.003, 35.328), Vector2(37.003, 35.335),
			Vector2(36.993, 35.334), Vector2(36.993, 35.327)
		]
	},
	{
		"name": "Ataturk Park",
		"pts": [
			Vector2(36.993, 35.321), Vector2(36.993, 35.326),
			Vector2(36.988, 35.326), Vector2(36.988, 35.321)
		]
	}
]

const FALLBACK_ADANA_ROADS: Array[Dictionary] = [
	{
		"name": "D400",
		"class": "trunk",
		"pts": [
			Vector2(36.985, 35.245), Vector2(36.989, 35.285),
			Vector2(36.991, 35.325), Vector2(36.990, 35.355),
			Vector2(36.986, 35.395)
		]
	},
	{
		"name": "O-52",
		"class": "motorway",
		"pts": [
			Vector2(37.022, 35.240), Vector2(37.032, 35.290),
			Vector2(37.036, 35.335), Vector2(37.028, 35.390)
		]
	},
	{
		"name": "Turgut Ozal Blv.",
		"class": "primary",
		"pts": [
			Vector2(37.040, 35.265), Vector2(37.041, 35.295),
			Vector2(37.039, 35.325)
		]
	},
	{
		"name": "Barajyolu",
		"class": "primary",
		"pts": [
			Vector2(36.992, 35.322), Vector2(37.015, 35.324),
			Vector2(37.038, 35.326)
		]
	},
	{
		"name": "Ataturk Cd.",
		"class": "primary",
		"pts": [
			Vector2(36.984, 35.324), Vector2(36.995, 35.325),
			Vector2(37.005, 35.326)
		]
	},
	{
		"name": "Inonu Cd.",
		"class": "secondary",
		"pts": [
			Vector2(36.986, 35.312), Vector2(36.987, 35.326),
			Vector2(36.987, 35.336)
		]
	},
	{
		"name": "Taskopru",
		"class": "secondary",
		"pts": [
			Vector2(36.986, 35.331), Vector2(36.986, 35.338)
		]
	}
]

const CITY_PINS: Array[Dictionary] = [
	{"name": "Adana", "lat": 36.9914, "lon": 35.3308, "min_z": 2},
	{"name": "Seyhan", "lat": 36.9950, "lon": 35.3050, "min_z": 8},
	{"name": "Cukurova", "lat": 37.0400, "lon": 35.2800, "min_z": 8},
	{"name": "Yuregir", "lat": 36.9850, "lon": 35.3650, "min_z": 8},
	{"name": "Saricam", "lat": 37.0250, "lon": 35.3750, "min_z": 8},
	{"name": "Cukurova Univ.", "lat": 37.0490, "lon": 35.3545, "min_z": 11},
	{"name": "Sakirpasa", "lat": 36.9820, "lon": 35.2800, "min_z": 11},
	{"name": "Barajyolu", "lat": 37.0180, "lon": 35.3240, "min_z": 12},
	{"name": "Gazipasa", "lat": 36.9980, "lon": 35.3230, "min_z": 12},
	{"name": "Seyhan Dam", "lat": 37.0465, "lon": 35.3315, "min_z": 10},
	{"name": "Istanbul", "lat": 41.0082, "lon": 28.9784, "min_z": 2},
	{"name": "Ankara", "lat": 39.9334, "lon": 32.8597, "min_z": 4},
	{"name": "Izmir", "lat": 38.4237, "lon": 27.1428, "min_z": 5},
	{"name": "London", "lat": 51.5074, "lon": -0.1278, "min_z": 2},
	{"name": "Paris", "lat": 48.8566, "lon": 2.3522, "min_z": 2},
	{"name": "Berlin", "lat": 52.5200, "lon": 13.4050, "min_z": 3},
	{"name": "Rome", "lat": 41.9028, "lon": 12.4964, "min_z": 3},
	{"name": "Cairo", "lat": 30.0444, "lon": 31.2357, "min_z": 3},
	{"name": "Dubai", "lat": 25.2048, "lon": 55.2708, "min_z": 3},
	{"name": "New York", "lat": 40.7128, "lon": -74.0060, "min_z": 2},
	{"name": "Tokyo", "lat": 35.6762, "lon": 139.6503, "min_z": 2},
	{"name": "Sydney", "lat": -33.8688, "lon": 151.2093, "min_z": 2}
]


func _ready() -> void:
	clip_contents = true
	mouse_filter = MOUSE_FILTER_STOP
	for i in range(MAX_INFLIGHT):
		var req := HTTPRequest.new()
		req.name = "TileHttp_%d" % i
		req.timeout = 6.0
		add_child(req)
		req.request_completed.connect(_on_tile_request_completed.bind(i))
		_http_slots.append(req)
	resized.connect(_on_resized)
	visibility_changed.connect(_on_visibility_changed)
	request_visible_tiles()


func _exit_tree() -> void:
	for req in _http_slots:
		if is_instance_valid(req):
			req.cancel_request()
	_inflight.clear()
	_tile_queue.clear()
	_queued_keys.clear()
	_tex_cache.clear()
	_tex_lru.clear()


func _on_resized() -> void:
	queue_redraw()
	request_visible_tiles()


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		queue_redraw()
		request_visible_tiles()


static func latlon_to_pixel_f64(lat: float, lon: float, p_zoom: int) -> Vector2:
	var slippy: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(lat, lon, p_zoom)
	return Vector2(float(slippy[0]) * TILE_SIZE, float(slippy[1]) * TILE_SIZE)


static func pixel_to_latlon(px: float, py: float, p_zoom: int) -> Vector2:
	var n: float = pow(2.0, float(p_zoom))
	var tx: float = px / TILE_SIZE
	var ty: float = clampf(py / TILE_SIZE, 0.0, n)
	var lon: float = fposmod(tx / n * 360.0, 360.0) - 180.0
	var lat: float = clampf(rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * ty / n)))), -85.0, 85.0)
	return Vector2(lat, lon)


static func _latlon_to_merc(lat: float, lon: float) -> Vector2:
	var clamped_lat: float = clampf(lat, -85.05112878, 85.05112878)
	var x: float = (lon + 180.0) / 360.0
	var lat_rad: float = deg_to_rad(clamped_lat)
	var y: float = (1.0 - asinh(tan(lat_rad)) / PI) * 0.5
	return Vector2(x, clampf(y, 0.0, 1.0))


static func _merc_to_screen(m: Vector2, center_m: Vector2, world_px: float, half_sz: Vector2) -> Vector2:
	return half_sz + (m - center_m) * world_px


func screen_to_latlon(local_pos: Vector2) -> Vector2:
	var center_px: Vector2 = latlon_to_pixel_f64(center_lat, center_lon, zoom)
	var target_px: Vector2 = center_px + (local_pos - size * 0.5)
	return pixel_to_latlon(target_px.x, target_px.y, zoom)


func latlon_to_screen(lat: float, lon: float) -> Vector2:
	var center_px: Vector2 = latlon_to_pixel_f64(center_lat, center_lon, zoom)
	var pt_px: Vector2 = latlon_to_pixel_f64(lat, lon, zoom)
	return size * 0.5 + (pt_px - center_px)


func set_view(lat: float, lon: float, p_zoom: int = -1) -> void:
	center_on(lat, lon, p_zoom)


func center_on(lat: float, lon: float, p_zoom: int = -1) -> void:
	center_lat = clampf(lat, -85.0, 85.0)
	center_lon = fposmod(lon + 180.0, 360.0) - 180.0
	if p_zoom >= 0:
		zoom = clampi(p_zoom, MIN_ZOOM, MAX_ZOOM)
	queue_redraw()
	request_visible_tiles()


func set_pin(lat: float, lon: float) -> void:
	pin_lat = clampf(lat, -85.0, 85.0)
	pin_lon = fposmod(lon + 180.0, 360.0) - 180.0
	has_pin = true
	queue_redraw()


func set_player_location(lat: float, lon: float, yaw_rad: float = 0.0) -> void:
	player_lat = clampf(lat, -85.0, 85.0)
	player_lon = fposmod(lon + 180.0, 360.0) - 180.0
	player_yaw_rad = yaw_rad
	queue_redraw()


func set_pack_reader(reader: RegionalPackReader) -> void:
	_pack_reader = reader
	_sb_detail_cache.clear()
	_sb_detail_lru.clear()
	queue_redraw()


func set_navigation_route(latlon_pts: PackedVector2Array, dest_lat: float, dest_lon: float, dest_name: String = "", distance_m: float = 0.0) -> void:
	_nav_route_merc = PackedVector2Array()
	_nav_route_merc.resize(latlon_pts.size())
	for i: int in range(latlon_pts.size()):
		_nav_route_merc[i] = _latlon_to_merc(latlon_pts[i].x, latlon_pts[i].y)
	_nav_dest_lat = clampf(dest_lat, -85.0, 85.0)
	_nav_dest_lon = fposmod(dest_lon + 180.0, 360.0) - 180.0
	_nav_dest_name = dest_name
	_nav_distance_m = maxf(0.0, distance_m)
	_has_nav_route = not _nav_route_merc.is_empty()
	queue_redraw()


func clear_navigation_route() -> void:
	_nav_route_merc = PackedVector2Array()
	_has_nav_route = false
	_nav_dest_name = ""
	_nav_distance_m = 0.0
	queue_redraw()


func _to_vec2_packed(raw: Variant) -> PackedVector2Array:
	if raw is PackedVector2Array:
		return raw as PackedVector2Array
	var out := PackedVector2Array()
	if raw is Array:
		for pt: Variant in (raw as Array):
			if pt is Vector2:
				out.append(pt as Vector2)
	return out


func _pts_bbox(pts: PackedVector2Array) -> Rect2:
	if pts.is_empty():
		return Rect2()
	var min_v: Vector2 = pts[0]
	var max_v: Vector2 = pts[0]
	for p: Vector2 in pts:
		min_v.x = minf(min_v.x, p.x)
		min_v.y = minf(min_v.y, p.y)
		max_v.x = maxf(max_v.x, p.x)
		max_v.y = maxf(max_v.y, p.y)
	var pad := Vector2(0.0001, 0.0001)
	return Rect2(min_v - pad, (max_v - min_v) + pad * 2.0)


func _pts_to_merc(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(pts.size())
	for i: int in range(pts.size()):
		out[i] = _latlon_to_merc(pts[i].x, pts[i].y)
	return out


func _merc_bbox(mpts: PackedVector2Array) -> Rect2:
	if mpts.is_empty():
		return Rect2()
	var min_v: Vector2 = mpts[0]
	var max_v: Vector2 = mpts[0]
	for p: Vector2 in mpts:
		min_v.x = minf(min_v.x, p.x)
		min_v.y = minf(min_v.y, p.y)
		max_v.x = maxf(max_v.x, p.x)
		max_v.y = maxf(max_v.y, p.y)
	var pad := Vector2(1e-6, 1e-6)
	return Rect2(min_v - pad, (max_v - min_v) + pad * 2.0)


func set_adana_vectors(data: Dictionary) -> void:
	_adana_roads.clear()
	_adana_water.clear()
	_adana_parks.clear()
	_adana_buildings.clear()
	_adana_districts.clear()

	var roads_raw: Variant = data.get("roads", [])
	if roads_raw is Array:
		for r: Variant in (roads_raw as Array):
			if r is Dictionary:
				var rd: Dictionary = r as Dictionary
				var pts: PackedVector2Array = _to_vec2_packed(rd.get("pts", PackedVector2Array()))
				if pts.size() >= 2:
					var cls_s: String = str(rd.get("cls", rd.get("class", "residential"))).to_lower()
					var mpts: PackedVector2Array = _pts_to_merc(pts)
					_adana_roads.append({"pts": pts, "merc": mpts, "cls": cls_s, "bbox": _pts_bbox(pts), "merc_bbox": _merc_bbox(mpts)})

	var water_raw: Variant = data.get("water", [])
	if water_raw is Array:
		for w: Variant in (water_raw as Array):
			var wpts: PackedVector2Array
			var is_poly: bool = true
			if w is Dictionary:
				var wd: Dictionary = w as Dictionary
				wpts = _to_vec2_packed(wd.get("pts", PackedVector2Array()))
				is_poly = bool(wd.get("is_poly", wpts.size() >= 3))
			else:
				wpts = _to_vec2_packed(w)
				is_poly = wpts.size() >= 3
			if wpts.size() >= 2:
				var wmpts: PackedVector2Array = _pts_to_merc(wpts)
				_adana_water.append({"pts": wpts, "merc": wmpts, "is_poly": is_poly, "bbox": _pts_bbox(wpts), "merc_bbox": _merc_bbox(wmpts)})

	var parks_raw: Variant = data.get("parks", [])
	if parks_raw is Array:
		for p: Variant in (parks_raw as Array):
			var ppts: PackedVector2Array = _to_vec2_packed((p as Dictionary).get("pts", PackedVector2Array()) if p is Dictionary else p)
			if ppts.size() >= 3:
				var pmpts: PackedVector2Array = _pts_to_merc(ppts)
				_adana_parks.append({"pts": ppts, "merc": pmpts, "bbox": _pts_bbox(ppts), "merc_bbox": _merc_bbox(pmpts)})

	var buildings_raw: Variant = data.get("buildings", [])
	if buildings_raw is Array:
		for b: Variant in (buildings_raw as Array):
			var bpts: PackedVector2Array = _to_vec2_packed((b as Dictionary).get("pts", PackedVector2Array()) if b is Dictionary else b)
			if bpts.size() >= 3:
				var bmpts: PackedVector2Array = _pts_to_merc(bpts)
				_adana_buildings.append({"pts": bpts, "merc": bmpts, "bbox": _pts_bbox(bpts), "merc_bbox": _merc_bbox(bmpts)})

	var dist_raw: Variant = data.get("districts", [])
	if dist_raw is Array:
		for d: Variant in (dist_raw as Array):
			if d is Dictionary:
				_adana_districts.append(d)

	_has_custom_adana_vectors = (
		not _adana_roads.is_empty()
		or not _adana_water.is_empty()
		or not _adana_parks.is_empty()
		or not _adana_buildings.is_empty()
	)
	queue_redraw()


func zoom_by(delta: int, anchor_local_pos: Vector2 = Vector2(-1.0, -1.0)) -> void:
	var new_zoom: int = clampi(zoom + delta, MIN_ZOOM, MAX_ZOOM)
	if new_zoom == zoom:
		return
	var anchor: Vector2 = anchor_local_pos
	if anchor.x < 0.0 or anchor.y < 0.0:
		anchor = size * 0.5
	var anchor_ll: Vector2 = screen_to_latlon(anchor)
	zoom = new_zoom
	var anchor_px_new: Vector2 = latlon_to_pixel_f64(anchor_ll.x, anchor_ll.y, zoom)
	var center_px_new: Vector2 = anchor_px_new - (anchor - size * 0.5)
	var new_center_ll: Vector2 = pixel_to_latlon(center_px_new.x, center_px_new.y, zoom)
	center_lat = new_center_ll.x
	center_lon = new_center_ll.y
	queue_redraw()
	request_visible_tiles()


func request_visible_tiles() -> void:
	if not is_inside_tree() or not is_visible_in_tree():
		return
	if DisplayServer.get_name() == "headless" or OS.has_feature("headless"):
		return
	if size.x <= 1.0 or size.y <= 1.0:
		return

	var center_px: Vector2 = latlon_to_pixel_f64(center_lat, center_lon, zoom)
	var half_size: Vector2 = size * 0.5
	var min_px: Vector2 = center_px - half_size
	var max_px: Vector2 = center_px + half_size

	var max_tile: int = int(pow(2.0, float(zoom))) - 1
	var min_tx: int = int(floor(min_px.x / TILE_SIZE))
	var max_tx: int = int(floor(max_px.x / TILE_SIZE))
	var min_ty: int = clampi(int(floor(min_px.y / TILE_SIZE)), 0, max_tile)
	var max_ty: int = clampi(int(floor(max_px.y / TILE_SIZE)), 0, max_tile)

	DirAccess.make_dir_recursive_absolute(TILE_DISK_CACHE_DIR)

	var n_tiles: int = max_tile + 1
	for ty in range(min_ty, max_ty + 1):
		for tx_raw in range(min_tx, max_tx + 1):
			var tx: int = posmod(tx_raw, n_tiles)
			var key: String = "%d/%d/%d" % [zoom, tx, ty]
			if _tex_cache.has(key):
				_touch_lru(key)
				continue
			if _failed_keys.has(key) or _queued_keys.has(key):
				continue
			var is_inflight: bool = false
			for slot_idx in _inflight:
				if _inflight[slot_idx].get("key", "") == key:
					is_inflight = true
					break
			if is_inflight:
				continue

			var disk_path: String = TILE_DISK_CACHE_DIR.path_join("%d_%d_%d.png" % [zoom, tx, ty])
			if FileAccess.file_exists(disk_path):
				var img: Image = Image.load_from_file(disk_path)
				if img != null and not img.is_empty():
					var tex := ImageTexture.create_from_image(img)
					_cache_texture(key, tex)
					queue_redraw()
					continue
				else:
					_failed_keys[key] = true
					continue

			if not tiles_enabled:
				continue

			_queued_keys[key] = true
			_tile_queue.append({
				"key": key,
				"path": disk_path,
				"zoom": zoom,
				"tx": tx,
				"ty": ty
			})

	if tiles_enabled:
		_pump_tile_queue()


func _pump_tile_queue() -> void:
	for slot_idx in range(_http_slots.size()):
		if _tile_queue.is_empty():
			return
		if _inflight.has(slot_idx):
			continue
		var req: HTTPRequest = _http_slots[slot_idx]
		if not is_instance_valid(req):
			continue
		var job: Dictionary = _tile_queue.pop_front()
		var key: String = str(job["key"])
		_queued_keys.erase(key)
		var url: String = OSM_TILE_URL % [int(job["zoom"]), int(job["tx"]), int(job["ty"])]
		var headers: PackedStringArray = PackedStringArray(["User-Agent: " + USER_AGENT])
		var err: Error = req.request(url, headers)
		if err == OK:
			_inflight[slot_idx] = job
		else:
			_failed_keys[key] = true


func _on_tile_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, slot_idx: int) -> void:
	var job: Dictionary = _inflight.get(slot_idx, {})
	_inflight.erase(slot_idx)
	var key: String = str(job.get("key", ""))
	if result == HTTPRequest.RESULT_SUCCESS and response_code == 200 and body.size() > 0:
		var img := Image.new()
		if img.load_png_from_buffer(body) == OK:
			var disk_path: String = str(job.get("path", ""))
			if not disk_path.is_empty():
				DirAccess.make_dir_recursive_absolute(TILE_DISK_CACHE_DIR)
				var f: FileAccess = FileAccess.open(disk_path, FileAccess.WRITE)
				if f != null:
					f.store_buffer(body)
					f.close()
			var tex := ImageTexture.create_from_image(img)
			_cache_texture(key, tex)
			queue_redraw()
		else:
			_failed_keys[key] = true
	else:
		if not key.is_empty():
			_failed_keys[key] = true
	_pump_tile_queue()


func _cache_texture(key: String, tex: ImageTexture) -> void:
	_tex_cache[key] = tex
	_touch_lru(key)
	while _tex_lru.size() > MAX_CACHE_TILES:
		var oldest: String = _tex_lru.pop_front()
		_tex_cache.erase(oldest)


func _touch_lru(key: String) -> void:
	var idx: int = _tex_lru.find(key)
	if idx >= 0:
		_tex_lru.remove_at(idx)
	_tex_lru.append(key)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if mb.double_click:
					var ll_dbl: Vector2 = screen_to_latlon(mb.position)
					set_pin(ll_dbl.x, ll_dbl.y)
					teleport_requested.emit(ll_dbl.x, ll_dbl.y)
					accept_event()
					return
				_dragging = true
				_drag_moved = false
				_drag_start = mb.position
				_last_drag_pos = mb.position
				accept_event()
			else:
				if _dragging:
					_dragging = false
					if not _drag_moved:
						var ll: Vector2 = screen_to_latlon(mb.position)
						set_pin(ll.x, ll.y)
						coordinate_picked.emit(ll.x, ll.y)
					accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			var ll_r: Vector2 = screen_to_latlon(mb.position)
			set_pin(ll_r.x, ll_r.y)
			route_requested.emit(ll_r.x, ll_r.y, "Map Waypoint")
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			zoom_by(1, mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			zoom_by(-1, mb.position)
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			if mm.position.distance_to(_drag_start) > 5.0:
				_drag_moved = true
			if _drag_moved:
				var delta: Vector2 = mm.position - _last_drag_pos
				_last_drag_pos = mm.position
				var center_px: Vector2 = latlon_to_pixel_f64(center_lat, center_lon, zoom)
				var new_center_px: Vector2 = center_px - delta
				var new_ll: Vector2 = pixel_to_latlon(new_center_px.x, new_center_px.y, zoom)
				center_lat = new_ll.x
				center_lon = new_ll.y
				queue_redraw()
				request_visible_tiles()
				accept_event()


static func _clip_poly_to_rect(poly: PackedVector2Array, clip_rect: Rect2) -> PackedVector2Array:
	if poly.size() < 3:
		return PackedVector2Array()
	var min_x: float = clip_rect.position.x
	var max_x: float = clip_rect.position.x + clip_rect.size.x
	var min_y: float = clip_rect.position.y
	var max_y: float = clip_rect.position.y + clip_rect.size.y

	var output: PackedVector2Array = poly
	for edge: int in range(4):
		if output.size() < 3:
			return PackedVector2Array()
		var input: PackedVector2Array = output
		output = PackedVector2Array()
		var prev: Vector2 = input[input.size() - 1]
		var prev_in: bool = false
		match edge:
			0: prev_in = prev.x >= min_x
			1: prev_in = prev.x <= max_x
			2: prev_in = prev.y >= min_y
			3: prev_in = prev.y <= max_y
		for curr: Vector2 in input:
			var curr_in: bool = false
			match edge:
				0: curr_in = curr.x >= min_x
				1: curr_in = curr.x <= max_x
				2: curr_in = curr.y >= min_y
				3: curr_in = curr.y <= max_y
			if curr_in != prev_in:
				var d: Vector2 = curr - prev
				var t: float = 0.0
				match edge:
					0: t = (min_x - prev.x) / d.x if absf(d.x) > 1e-6 else 0.0
					1: t = (max_x - prev.x) / d.x if absf(d.x) > 1e-6 else 0.0
					2: t = (min_y - prev.y) / d.y if absf(d.y) > 1e-6 else 0.0
					3: t = (max_y - prev.y) / d.y if absf(d.y) > 1e-6 else 0.0
				output.append(prev + d * clampf(t, 0.0, 1.0))
			if curr_in:
				output.append(curr)
			prev = curr
			prev_in = curr_in
	if output.size() < 3:
		return PackedVector2Array()
	var cleaned := PackedVector2Array()
	for pt: Vector2 in output:
		if cleaned.is_empty() or cleaned[cleaned.size() - 1].distance_squared_to(pt) >= 0.25:
			cleaned.append(pt)
	if cleaned.size() >= 3 and cleaned[cleaned.size() - 1].distance_squared_to(cleaned[0]) < 0.25:
		cleaned.remove_at(cleaned.size() - 1)
	if cleaned.size() < 3:
		return PackedVector2Array()
	return cleaned


static func _clip_segment_to_rect(a: Vector2, b: Vector2, clip_rect: Rect2) -> Array[Vector2]:
	var min_x: float = clip_rect.position.x
	var max_x: float = clip_rect.position.x + clip_rect.size.x
	var min_y: float = clip_rect.position.y
	var max_y: float = clip_rect.position.y + clip_rect.size.y
	var dx: float = b.x - a.x
	var dy: float = b.y - a.y
	var t0: float = 0.0
	var t1: float = 1.0
	var p_arr: Array[float] = [-dx, dx, -dy, dy]
	var q_arr: Array[float] = [a.x - min_x, max_x - a.x, a.y - min_y, max_y - a.y]
	for i: int in range(4):
		var p: float = p_arr[i]
		var q: float = q_arr[i]
		if absf(p) < 1e-6:
			if q < 0.0:
				return []
		else:
			var r: float = q / p
			if p < 0.0:
				if r > t1:
					return []
				if r > t0:
					t0 = r
			else:
				if r < t0:
					return []
				if r < t1:
					t1 = r
	return [a + Vector2(dx, dy) * t0, a + Vector2(dx, dy) * t1]


static func _append_poly_clipped(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	poly: PackedVector2Array,
	col: Color,
	clip_rect: Rect2
) -> void:
	var clipped: PackedVector2Array = _clip_poly_to_rect(poly, clip_rect)
	if clipped.size() < 3:
		return
	var tri: PackedInt32Array = Geometry2D.triangulate_polygon(clipped)
	if tri.is_empty():
		var deduped := PackedVector2Array()
		for pt: Vector2 in clipped:
			if deduped.is_empty() or deduped[deduped.size() - 1].distance_squared_to(pt) >= 1.0:
				deduped.append(pt)
		if deduped.size() >= 3 and deduped[deduped.size() - 1].distance_squared_to(deduped[0]) < 1.0:
			deduped.remove_at(deduped.size() - 1)
		if deduped.size() >= 3:
			clipped = deduped
			tri = Geometry2D.triangulate_polygon(clipped)
		if tri.is_empty() and clipped.size() >= 3:
			var hull: PackedVector2Array = Geometry2D.convex_hull(clipped)
			if hull.size() >= 3:
				clipped = hull
				tri = Geometry2D.triangulate_polygon(clipped)
		if tri.is_empty():
			return
	var base: int = pts.size()
	pts.append_array(clipped)
	for _i: int in range(clipped.size()):
		cols.append(col)
	for tidx: int in tri:
		idxs.append(base + tidx)


static func _append_road_quad(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	a: Vector2,
	b: Vector2,
	half_w: float,
	col: Color
) -> void:
	var dv: Vector2 = b - a
	if dv.length_squared() < 1e-6:
		return
	var dir: Vector2 = dv.normalized()
	var n: Vector2 = Vector2(-dir.y, dir.x) * half_w
	var base: int = pts.size()
	pts.append(a - n)
	pts.append(a + n)
	pts.append(b + n)
	pts.append(b - n)
	for _k: int in range(4):
		cols.append(col)
	idxs.append_array(PackedInt32Array([base, base + 1, base + 2, base, base + 2, base + 3]))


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
		var dir := Vector2(cos(ang), sin(ang))
		pts.append(center + dir * r_inner)
		cols.append(col)
		pts.append(center + dir * r_outer)
		cols.append(col)
	for i: int in range(segs):
		var i0: int = base + i * 2
		var i1: int = base + ((i + 1) % segs) * 2
		idxs.append_array(PackedInt32Array([i0, i0 + 1, i1 + 1, i0, i1 + 1, i1]))


func _can_place_label(pt: Vector2, text_len: int, placed_rects: Array[Rect2]) -> bool:
	if pt.x < 8.0 or pt.y < 14.0 or pt.x > size.x - 16.0 or pt.y > size.y - 36.0:
		return false
	var w: float = float(maxi(1, text_len)) * 7.0 + 10.0
	var h: float = 16.0
	var candidate := Rect2(pt.x, pt.y - 12.0, w, h)
	for r: Rect2 in placed_rects:
		if r.intersects(candidate):
			return false
	placed_rects.append(candidate)
	return true


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	var bg_col: Color = Color(0.051, 0.086, 0.137) if zoom <= 11 else Color(0.063, 0.082, 0.110)
	draw_rect(rect, bg_col, true)
	if size.x < 24.0 or size.y < 24.0:
		return

	# Graticule gridlines
	var grid_col := Color(0.22, 0.34, 0.46, 0.20)
	if zoom <= 6:
		var lat_step_i: int = 30 if zoom <= 4 else 10
		for lat_i: int in range(-60, 61, lat_step_i):
			var y: float = latlon_to_screen(float(lat_i), center_lon).y
			if y >= -2.0 and y <= size.y + 2.0:
				draw_line(Vector2(0.0, y), Vector2(size.x, y), grid_col, 1.0)
		for lon_i: int in range(-180, 181, lat_step_i):
			var x: float = latlon_to_screen(center_lat, float(lon_i)).x
			if x >= -2.0 and x <= size.x + 2.0:
				draw_line(Vector2(x, 0.0), Vector2(x, size.y), grid_col, 1.0)
	else:
		var step_deg: float = 1.0 if zoom < 9 else 0.1
		var nw_ll: Vector2 = screen_to_latlon(Vector2.ZERO)
		var se_ll: Vector2 = screen_to_latlon(size)
		var min_lat: float = floor(minf(nw_ll.x, se_ll.x) / step_deg) * step_deg
		var max_lat: float = ceil(maxf(nw_ll.x, se_ll.x) / step_deg) * step_deg
		var min_lon: float = floor(minf(nw_ll.y, se_ll.y) / step_deg) * step_deg
		var max_lon: float = ceil(maxf(nw_ll.y, se_ll.y) / step_deg) * step_deg
		var lat_v: float = min_lat
		var guard: int = 0
		while lat_v <= max_lat + step_deg * 0.5 and guard < 200:
			var y: float = latlon_to_screen(lat_v, center_lon).y
			if y >= -2.0 and y <= size.y + 2.0:
				draw_line(Vector2(0.0, y), Vector2(size.x, y), grid_col, 1.0)
			lat_v += step_deg
			guard += 1
		var lon_v: float = min_lon
		guard = 0
		while lon_v <= max_lon + step_deg * 0.5 and guard < 200:
			var x: float = latlon_to_screen(center_lat, lon_v).x
			if x >= -2.0 and x <= size.x + 2.0:
				draw_line(Vector2(x, 0.0), Vector2(x, size.y), grid_col, 1.0)
			lon_v += step_deg
			guard += 1

	# Cached OSM raster tiles (drawn BEFORE vector overlay)
	var center_px: Vector2 = latlon_to_pixel_f64(center_lat, center_lon, zoom)
	var min_px: Vector2 = center_px - size * 0.5
	var max_px: Vector2 = center_px + size * 0.5
	var max_tile: int = int(pow(2.0, float(zoom))) - 1
	var n_tiles: int = max_tile + 1
	var min_tx: int = int(floor(min_px.x / TILE_SIZE))
	var max_tx: int = int(floor(max_px.x / TILE_SIZE))
	var min_ty: int = clampi(int(floor(min_px.y / TILE_SIZE)), 0, max_tile)
	var max_ty: int = clampi(int(floor(max_px.y / TILE_SIZE)), 0, max_tile)

	for ty in range(min_ty, max_ty + 1):
		for tx_raw in range(min_tx, max_tx + 1):
			var tx: int = posmod(tx_raw, n_tiles)
			var key: String = "%d/%d/%d" % [zoom, tx, ty]
			if not _tex_cache.has(key) and not _failed_keys.has(key):
				var disk_path: String = TILE_DISK_CACHE_DIR.path_join("%d_%d_%d.png" % [zoom, tx, ty])
				if FileAccess.file_exists(disk_path):
					var img: Image = Image.load_from_file(disk_path)
					if img != null and not img.is_empty():
						var loaded_tex := ImageTexture.create_from_image(img)
						_cache_texture(key, loaded_tex)
					else:
						_failed_keys[key] = true
			if _tex_cache.has(key):
				var tex: Texture2D = _tex_cache[key]
				var tile_screen_pos: Vector2 = Vector2(float(tx_raw) * TILE_SIZE, float(ty) * TILE_SIZE) - min_px
				draw_texture_rect(tex, Rect2(tile_screen_pos, Vector2(TILE_SIZE, TILE_SIZE)), false, Color(1.0, 1.0, 1.0, 0.95))

	# Batched vector geometry pass
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	var idxs := PackedInt32Array()
	var clip_rect := Rect2(-4.0, -4.0, size.x + 8.0, size.y + 8.0)

	# World continent polygons (all at zoom <= 6; Anatolia + Cyprus at zoom 7..11)
	var land_fill := Color("#161E29")
	if zoom <= 6:
		for cont: Dictionary in CONTINENTS:
			var pts_ll: Array = cont["pts"]
			var poly := PackedVector2Array()
			poly.resize(pts_ll.size())
			for i: int in range(pts_ll.size()):
				var pt: Vector2 = pts_ll[i]
				poly[i] = latlon_to_screen(pt.x, pt.y)
			_append_poly_clipped(pts, cols, idxs, poly, land_fill, clip_rect)
	elif zoom >= 7 and zoom <= 11:
		for cont: Dictionary in CONTINENTS:
			var cname: String = str(cont.get("name", ""))
			if cname == "Anatolia" or cname == "Cyprus":
				var pts_ll: Array = cont["pts"]
				var poly := PackedVector2Array()
				poly.resize(pts_ll.size())
				for i: int in range(pts_ll.size()):
					var pt: Vector2 = pts_ll[i]
					poly[i] = latlon_to_screen(pt.x, pt.y)
				_append_poly_clipped(pts, cols, idxs, poly, land_fill, clip_rect)

	# Adana offline vector layers (parks, water, buildings, cased roads)
	var center_m: Vector2 = _latlon_to_merc(center_lat, center_lon)
	var world_px: float = TILE_SIZE * pow(2.0, float(zoom))
	var half_sz: Vector2 = size * 0.5
	if zoom >= 8:
		_append_adana_vectors_batch(pts, cols, idxs, clip_rect, center_m, world_px, half_sz)

	# GTA GPS Navigation Route
	if _has_nav_route and _nav_route_merc.size() >= 2:
		var nav_casing := Color("#24083B")
		var nav_core := Color("#D45EFF")
		var nav_segs: Array[Array] = []
		var prev_nav: Vector2 = _merc_to_screen(_nav_route_merc[0], center_m, world_px, half_sz)
		for i: int in range(1, _nav_route_merc.size()):
			var curr_nav: Vector2 = _merc_to_screen(_nav_route_merc[i], center_m, world_px, half_sz)
			var seg: Array[Vector2] = _clip_segment_to_rect(prev_nav, curr_nav, clip_rect)
			if seg.size() == 2:
				_append_road_quad(pts, cols, idxs, seg[0], seg[1], 3.8, nav_casing)
				nav_segs.append(seg)
			prev_nav = curr_nav
		for seg: Array in nav_segs:
			_append_road_quad(pts, cols, idxs, seg[0] as Vector2, seg[1] as Vector2, 2.2, nav_core)
		var dest_sp: Vector2 = _merc_to_screen(_latlon_to_merc(_nav_dest_lat, _nav_dest_lon), center_m, world_px, half_sz)
		_append_circle(pts, cols, idxs, dest_sp, 9.0, Color(0.831, 0.369, 1.0, 0.25), 18)
		_append_ring(pts, cols, idxs, dest_sp, 5.5, 7.5, nav_core, 20)

	# Player directional chevron (cyan #1AE5FF matching Minimap hero triangle)
	var player_sp: Vector2 = _merc_to_screen(_latlon_to_merc(player_lat, player_lon), center_m, world_px, half_sz)
	var cyan_halo := Color(0.102, 0.898, 1.0, 0.28)
	var cyan_core := Color("#1AE5FF")
	_append_circle(pts, cols, idxs, player_sp, 9.0, cyan_halo, 16)
	var p_base: int = pts.size()
	var cos_p: float = cos(player_yaw_rad)
	var sin_p: float = sin(player_yaw_rad)
	var chev_pts: Array[Vector2] = [
		Vector2(0.0, -7.0),
		Vector2(5.2, 5.5),
		Vector2(0.0, 2.5),
		Vector2(-5.2, 5.5)
	]
	for cp: Vector2 in chev_pts:
		var rot_cp := Vector2(cp.x * cos_p - cp.y * sin_p, cp.x * sin_p + cp.y * cos_p)
		pts.append(player_sp + rot_cp)
		cols.append(cyan_core)
	idxs.append_array(PackedInt32Array([p_base, p_base + 1, p_base + 2, p_base, p_base + 2, p_base + 3]))

	# Selected pin (amber reticle)
	if has_pin:
		var pin_sp: Vector2 = latlon_to_screen(pin_lat, pin_lon)
		var amber := Color(1.0, 0.75, 0.15, 1.0)
		_append_circle(pts, cols, idxs, pin_sp, 7.0, Color(1.0, 0.75, 0.15, 0.22), 18)
		_append_ring(pts, cols, idxs, pin_sp, 6.2, 7.8, amber, 24)
		_append_road_quad(pts, cols, idxs, pin_sp + Vector2(-10.0, 0.0), pin_sp + Vector2(10.0, 0.0), 0.75, amber)
		_append_road_quad(pts, cols, idxs, pin_sp + Vector2(0.0, -10.0), pin_sp + Vector2(0.0, 10.0), 0.75, amber)

	if not idxs.is_empty():
		RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), idxs, pts, cols)

	# City/District pins & non-overlapping labels
	var font: Font = ThemeDB.fallback_font
	var placed_rects: Array[Rect2] = []
	for cpin: Dictionary in CITY_PINS:
		if zoom < int(cpin["min_z"]):
			continue
		var cname: String = str(cpin["name"])
		if cname == "Adana" and zoom >= 10 and not _adana_districts.is_empty():
			continue
		var sp: Vector2 = latlon_to_screen(float(cpin["lat"]), float(cpin["lon"]))
		if sp.x < -40.0 or sp.x > size.x + 40.0 or sp.y < -20.0 or sp.y > size.y + 20.0:
			continue
		draw_circle(sp, 3.0, Color(0.85, 0.92, 1.0, 0.85))
		var label_pt: Vector2 = sp + Vector2(6.0, 4.0)
		if _can_place_label(label_pt, cname.length(), placed_rects):
			draw_string(font, label_pt, cname, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.90, 0.95, 1.0, 0.9))

	if zoom >= 8 and zoom <= 16 and not _adana_districts.is_empty():
		for dist: Dictionary in _adana_districts:
			var d_min_z: int = int(dist.get("min_z", 8))
			if zoom < d_min_z:
				continue
			var d_lat: float = float(dist.get("lat", 0.0))
			var d_lon: float = float(dist.get("lon", 0.0))
			var d_sp: Vector2 = latlon_to_screen(d_lat, d_lon)
			if d_sp.x < -40.0 or d_sp.x > size.x + 40.0 or d_sp.y < -20.0 or d_sp.y > size.y + 20.0:
				continue
			var d_name: String = str(dist.get("name", ""))
			if not d_name.is_empty():
				var d_label_pt: Vector2 = d_sp + Vector2(6.0, 4.0)
				if _can_place_label(d_label_pt, d_name.length(), placed_rects):
					draw_string(font, d_label_pt, d_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.92, 0.96, 1.0, 0.9))

	# Bottom-left status pill
	var nav_str: String = ""
	if _has_nav_route:
		nav_str = "Nav: %.1f km | " % (_nav_distance_m / 1000.0)
	var status_txt: String = "%sPin: %.4f, %.4f | z=%d | L-Click: Pin | R-Click: Route | Dbl-Click: Teleport" % [nav_str, pin_lat, pin_lon, zoom]
	var txt_size: Vector2 = font.get_string_size(status_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
	var pill_rect := Rect2(Vector2(10.0, size.y - 30.0), Vector2(txt_size.x + 16.0, 22.0))
	draw_rect(pill_rect, Color(0.04, 0.08, 0.14, 0.82), true)
	draw_rect(pill_rect, Color(0.3, 0.48, 0.65, 0.6), false, 1.0)
	draw_string(font, pill_rect.position + Vector2(8.0, 15.0), status_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.92, 0.96, 1.0, 0.95))


func _get_sb_detail_cached(sb: Vector2i) -> Dictionary:
	if _sb_detail_cache.has(sb):
		var idx: int = _sb_detail_lru.find(sb)
		if idx >= 0:
			_sb_detail_lru.remove_at(idx)
		_sb_detail_lru.append(sb)
		return _sb_detail_cache[sb] as Dictionary
	if _pack_reader == null or not _pack_reader.has_method("get_map_superblock_detail"):
		return {}
	var raw: Dictionary = _pack_reader.call("get_map_superblock_detail", sb) as Dictionary
	var roads_out: Array[Dictionary] = []
	for r: Variant in (raw.get("roads", []) as Array):
		if r is Dictionary:
			var rd: Dictionary = r as Dictionary
			var rpts: PackedVector2Array = _to_vec2_packed(rd.get("pts", PackedVector2Array()))
			if rpts.size() >= 2:
				var mpts: PackedVector2Array = _pts_to_merc(rpts)
				roads_out.append({
					"merc": mpts,
					"merc_bbox": _merc_bbox(mpts),
					"cls": str(rd.get("cls", rd.get("class", "residential"))).to_lower()
				})
	var bldgs_out: Array[Dictionary] = []
	for b: Variant in (raw.get("buildings", []) as Array):
		var bpts: PackedVector2Array = _to_vec2_packed((b as Dictionary).get("pts", PackedVector2Array()) if b is Dictionary else b)
		if bpts.size() >= 3:
			var bmpts: PackedVector2Array = _pts_to_merc(bpts)
			bldgs_out.append({"merc": bmpts, "merc_bbox": _merc_bbox(bmpts)})
	var entry: Dictionary = {"roads": roads_out, "buildings": bldgs_out}
	_sb_detail_cache[sb] = entry
	_sb_detail_lru.append(sb)
	while _sb_detail_lru.size() > MAX_SB_DETAIL_CACHE:
		var oldest: Vector2i = _sb_detail_lru.pop_front()
		_sb_detail_cache.erase(oldest)
	return entry


func _append_adana_vectors_batch(
	pts: PackedVector2Array,
	cols: PackedColorArray,
	idxs: PackedInt32Array,
	clip_rect: Rect2,
	center_m: Vector2,
	world_px: float,
	half_sz: Vector2
) -> void:
	var park_col := Color(0.18, 0.42, 0.25, 0.85)
	var water_col := Color(0.14, 0.40, 0.65, 0.90)
	var building_col := Color(0.28, 0.33, 0.42, 0.86)
	var casing_col := Color(0.04, 0.06, 0.09, 0.9)
	var col_major := Color(0.88, 0.66, 0.32, 0.95)
	var col_mid := Color(0.78, 0.83, 0.90, 0.92)
	var col_minor := Color(0.46, 0.54, 0.64, 0.85)

	if not _has_custom_adana_vectors:
		for park: Dictionary in FALLBACK_ADANA_PARKS:
			var p_pts: Array = park["pts"]
			var p_poly := PackedVector2Array()
			p_poly.resize(p_pts.size())
			for i: int in range(p_pts.size()):
				var pt: Vector2 = p_pts[i]
				p_poly[i] = latlon_to_screen(pt.x, pt.y)
			_append_poly_clipped(pts, cols, idxs, p_poly, park_col, clip_rect)

		var lake_poly := PackedVector2Array()
		lake_poly.resize(FALLBACK_SEYHAN_LAKE_POLY.size())
		for i: int in range(FALLBACK_SEYHAN_LAKE_POLY.size()):
			var lpt: Vector2 = FALLBACK_SEYHAN_LAKE_POLY[i]
			lake_poly[i] = latlon_to_screen(lpt.x, lpt.y)
		_append_poly_clipped(pts, cols, idxs, lake_poly, water_col, clip_rect)

		var river_half_w: float = maxf(1.25, float(zoom - 7) * 0.4)
		for i: int in range(SEYHAN_RIVER_PTS.size() - 1):
			var a: Vector2 = latlon_to_screen(SEYHAN_RIVER_PTS[i].x, SEYHAN_RIVER_PTS[i].y)
			var b: Vector2 = latlon_to_screen(SEYHAN_RIVER_PTS[i + 1].x, SEYHAN_RIVER_PTS[i + 1].y)
			var seg: Array[Vector2] = _clip_segment_to_rect(a, b, clip_rect)
			if seg.size() == 2:
				_append_road_quad(pts, cols, idxs, seg[0], seg[1], river_half_w, water_col)

		var fb_segs: Array[Dictionary] = []
		for road: Dictionary in FALLBACK_ADANA_ROADS:
			var r_pts: Array = road["pts"]
			if r_pts.size() < 2:
				continue
			var r_class: String = str(road.get("class", "primary"))
			var is_maj: bool = (r_class == "motorway" or r_class == "trunk")
			var r_col: Color = col_major if is_maj else col_mid
			var half_w: float = 1.2 if is_maj else 0.85
			for i: int in range(r_pts.size() - 1):
				var a: Vector2 = latlon_to_screen(r_pts[i].x, r_pts[i].y)
				var b: Vector2 = latlon_to_screen(r_pts[i + 1].x, r_pts[i + 1].y)
				var seg: Array[Vector2] = _clip_segment_to_rect(a, b, clip_rect)
				if seg.size() == 2:
					_append_road_quad(pts, cols, idxs, seg[0], seg[1], half_w + 0.8, casing_col)
					fb_segs.append({"a": seg[0], "b": seg[1], "hw": half_w, "col": r_col})
		for s: Dictionary in fb_segs:
			_append_road_quad(pts, cols, idxs, s["a"] as Vector2, s["b"] as Vector2, float(s["hw"]), s["col"] as Color)
		return

	# Custom extracted Adana offline vectors (culled to visible viewport Mercator rect)
	var nw_m: Vector2 = center_m + (Vector2(-32.0, -32.0) - half_sz) / world_px
	var se_m: Vector2 = center_m + (size + Vector2(32.0, 32.0) - half_sz) / world_px
	var vis_merc_rect := Rect2(nw_m, (se_m - nw_m).max(Vector2(1e-6, 1e-6)))

	var nw_ll: Vector2 = screen_to_latlon(Vector2(-32.0, -32.0))
	var se_ll: Vector2 = screen_to_latlon(size + Vector2(32.0, 32.0))
	var min_vis_lat: float = minf(nw_ll.x, se_ll.x)
	var max_vis_lat: float = maxf(nw_ll.x, se_ll.x)
	var min_vis_lon: float = minf(nw_ll.y, se_ll.y)
	var max_vis_lon: float = maxf(nw_ll.y, se_ll.y)
	var vis_rect := Rect2(min_vis_lat, min_vis_lon, maxf(0.0001, max_vis_lat - min_vis_lat), maxf(0.0001, max_vis_lon - min_vis_lon))

	for park: Dictionary in _adana_parks:
		var bbox: Rect2 = park.get("merc_bbox", Rect2()) as Rect2
		if not vis_merc_rect.intersects(bbox):
			continue
		var p_mpts: PackedVector2Array = park.get("merc", PackedVector2Array()) as PackedVector2Array
		if p_mpts.size() < 3:
			continue
		var p_poly := PackedVector2Array()
		p_poly.resize(p_mpts.size())
		for i: int in range(p_mpts.size()):
			p_poly[i] = _merc_to_screen(p_mpts[i], center_m, world_px, half_sz)
		_append_poly_clipped(pts, cols, idxs, p_poly, park_col, clip_rect)

	for water: Dictionary in _adana_water:
		var bbox: Rect2 = water.get("merc_bbox", Rect2()) as Rect2
		if not vis_merc_rect.intersects(bbox):
			continue
		var w_mpts: PackedVector2Array = water.get("merc", PackedVector2Array()) as PackedVector2Array
		if w_mpts.size() < 2:
			continue
		var w_poly := PackedVector2Array()
		w_poly.resize(w_mpts.size())
		for i: int in range(w_mpts.size()):
			w_poly[i] = _merc_to_screen(w_mpts[i], center_m, world_px, half_sz)
		var is_poly: bool = bool(water.get("is_poly", w_poly.size() >= 3))
		if is_poly and w_poly.size() >= 3:
			_append_poly_clipped(pts, cols, idxs, w_poly, water_col, clip_rect)
		elif w_poly.size() >= 2:
			var w_hw: float = maxf(1.0, float(zoom - 7) * 0.35)
			for i: int in range(w_poly.size() - 1):
				var seg: Array[Vector2] = _clip_segment_to_rect(w_poly[i], w_poly[i + 1], clip_rect)
				if seg.size() == 2:
					_append_road_quad(pts, cols, idxs, seg[0], seg[1], w_hw, water_col)

	if zoom >= 13 and not _adana_buildings.is_empty():
		for bldg: Dictionary in _adana_buildings:
			var bbox: Rect2 = bldg.get("merc_bbox", Rect2()) as Rect2
			if not vis_merc_rect.intersects(bbox):
				continue
			var b_mpts: PackedVector2Array = bldg.get("merc", PackedVector2Array()) as PackedVector2Array
			if b_mpts.size() < 3:
				continue
			var b_poly := PackedVector2Array()
			b_poly.resize(b_mpts.size())
			for i: int in range(b_mpts.size()):
				b_poly[i] = _merc_to_screen(b_mpts[i], center_m, world_px, half_sz)
			_append_poly_clipped(pts, cols, idxs, b_poly, building_col, clip_rect)

	# Cased roads: major from zoom >= 8, mid from zoom >= 10, local/residential from zoom >= 11
	var zoom_scale: float = clampf(float(zoom - 8) * 0.25, 0.75, 2.2)
	var road_cores: Array[Dictionary] = []
	for road: Dictionary in _adana_roads:
		var r_class: String = str(road.get("cls", road.get("class", "residential")))
		var is_major: bool = r_class == "motorway" or r_class == "motorway_link" or r_class == "trunk" or r_class == "trunk_link"
		var is_mid: bool = r_class == "primary" or r_class == "primary_link" or r_class == "secondary" or r_class == "secondary_link" or r_class == "tertiary"
		if is_major:
			if zoom < 8:
				continue
		elif is_mid:
			if zoom < 10:
				continue
		else:
			if zoom < 11:
				continue
		var bbox: Rect2 = road.get("merc_bbox", Rect2()) as Rect2
		if not vis_merc_rect.intersects(bbox):
			continue
		var r_mpts: PackedVector2Array = road.get("merc", PackedVector2Array()) as PackedVector2Array
		if r_mpts.size() < 2:
			continue
		var r_col: Color = col_major if is_major else (col_mid if is_mid else col_minor)
		var base_w: float = 2.2 if is_major else (1.5 if is_mid else 1.0)
		var half_w: float = (base_w * zoom_scale) * 0.5
		var prev_pt: Vector2 = _merc_to_screen(r_mpts[0], center_m, world_px, half_sz)
		for i: int in range(1, r_mpts.size()):
			var curr_pt: Vector2 = _merc_to_screen(r_mpts[i], center_m, world_px, half_sz)
			var seg: Array[Vector2] = _clip_segment_to_rect(prev_pt, curr_pt, clip_rect)
			if seg.size() == 2:
				_append_road_quad(pts, cols, idxs, seg[0], seg[1], half_w + 0.8, casing_col)
				road_cores.append({"a": seg[0], "b": seg[1], "hw": half_w, "col": r_col})
			prev_pt = curr_pt

	# Superblock full-detail streaming (zoom >= 11 local streets, zoom >= 13 buildings)
	if zoom >= 11 and _pack_reader != null and _pack_reader.has_method("get_map_superblock_bounds"):
		var sb_bounds: Array = _pack_reader.call("get_map_superblock_bounds") as Array
		var streamed_count: int = 0
		for sb_entry: Variant in sb_bounds:
			if streamed_count >= 60:
				break
			if not (sb_entry is Dictionary):
				continue
			var sbd: Dictionary = sb_entry as Dictionary
			var sb_rect: Rect2 = sbd.get("bbox_ll", sbd.get("rect", Rect2())) as Rect2
			if not vis_rect.intersects(sb_rect):
				continue
			var sb_id: Vector2i = sbd.get("sb", Vector2i.ZERO) as Vector2i
			var detail: Dictionary = _get_sb_detail_cached(sb_id)
			if detail.is_empty():
				continue
			streamed_count += 1
			if zoom >= 13:
				for bldg: Dictionary in (detail.get("buildings", []) as Array):
					var b_bbox: Rect2 = bldg.get("merc_bbox", Rect2()) as Rect2
					if not vis_merc_rect.intersects(b_bbox):
						continue
					var b_mpts: PackedVector2Array = bldg.get("merc", PackedVector2Array()) as PackedVector2Array
					if b_mpts.size() < 3:
						continue
					var b_poly := PackedVector2Array()
					b_poly.resize(b_mpts.size())
					for i: int in range(b_mpts.size()):
						b_poly[i] = _merc_to_screen(b_mpts[i], center_m, world_px, half_sz)
					_append_poly_clipped(pts, cols, idxs, b_poly, building_col, clip_rect)
			for sroad: Dictionary in (detail.get("roads", []) as Array):
				var s_bbox: Rect2 = sroad.get("merc_bbox", Rect2()) as Rect2
				if not vis_merc_rect.intersects(s_bbox):
					continue
				var s_mpts: PackedVector2Array = sroad.get("merc", PackedVector2Array()) as PackedVector2Array
				if s_mpts.size() < 2:
					continue
				var s_hw: float = (1.0 * zoom_scale) * 0.5
				var prev_sp: Vector2 = _merc_to_screen(s_mpts[0], center_m, world_px, half_sz)
				for i: int in range(1, s_mpts.size()):
					var curr_sp: Vector2 = _merc_to_screen(s_mpts[i], center_m, world_px, half_sz)
					var seg: Array[Vector2] = _clip_segment_to_rect(prev_sp, curr_sp, clip_rect)
					if seg.size() == 2:
						_append_road_quad(pts, cols, idxs, seg[0], seg[1], s_hw + 0.8, casing_col)
						road_cores.append({"a": seg[0], "b": seg[1], "hw": s_hw, "col": col_minor})
					prev_sp = curr_sp

	for rc: Dictionary in road_cores:
		_append_road_quad(pts, cols, idxs, rc["a"] as Vector2, rc["b"] as Vector2, float(rc["hw"]), rc["col"] as Color)
