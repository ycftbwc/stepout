class_name OsmWorldMapWidget
extends Control

signal coordinate_picked(lat: float, lon: float)
signal teleport_requested(lat: float, lon: float)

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
var zoom: int = 11
var pin_lat: float = 36.9914
var pin_lon: float = 35.3308
var has_pin: bool = true
var player_lat: float = 36.9914
var player_lon: float = 35.3308
var tiles_enabled: bool = false

var _adana_roads: Array[Dictionary] = []
var _adana_water: Array[Dictionary] = []
var _adana_parks: Array[Dictionary] = []
var _adana_districts: Array[Dictionary] = []
var _has_custom_adana_vectors: bool = false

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


func set_player_location(lat: float, lon: float) -> void:
	player_lat = clampf(lat, -85.0, 85.0)
	player_lon = fposmod(lon + 180.0, 360.0) - 180.0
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
	return Rect2(min_v, max_v - min_v)


func set_adana_vectors(data: Dictionary) -> void:
	_adana_roads.clear()
	_adana_water.clear()
	_adana_parks.clear()
	_adana_districts.clear()

	var roads_raw: Variant = data.get("roads", [])
	if roads_raw is Array:
		for r: Variant in (roads_raw as Array):
			if r is Dictionary:
				var rd: Dictionary = r as Dictionary
				var pts: PackedVector2Array = _to_vec2_packed(rd.get("pts", PackedVector2Array()))
				if pts.size() >= 2:
					var cls_s: String = str(rd.get("cls", rd.get("class", "residential"))).to_lower()
					_adana_roads.append({"pts": pts, "cls": cls_s, "bbox": _pts_bbox(pts)})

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
				_adana_water.append({"pts": wpts, "is_poly": is_poly, "bbox": _pts_bbox(wpts)})

	var parks_raw: Variant = data.get("parks", [])
	if parks_raw is Array:
		for p: Variant in (parks_raw as Array):
			var ppts: PackedVector2Array = _to_vec2_packed((p as Dictionary).get("pts", PackedVector2Array()) if p is Dictionary else p)
			if ppts.size() >= 3:
				_adana_parks.append({"pts": ppts, "bbox": _pts_bbox(ppts)})

	var dist_raw: Variant = data.get("districts", [])
	if dist_raw is Array:
		for d: Variant in (dist_raw as Array):
			if d is Dictionary:
				_adana_districts.append(d)

	_has_custom_adana_vectors = (
		not _adana_roads.is_empty()
		or not _adana_water.is_empty()
		or not _adana_parks.is_empty()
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


func _draw_safe_polygon(spts: PackedVector2Array, fill_col: Color, outline_col: Color) -> void:
	if spts.size() < 3:
		return
	for pt: Vector2 in spts:
		if is_nan(pt.x) or is_nan(pt.y) or absf(pt.x) >= 32000.0 or absf(pt.y) >= 32000.0:
			return
	var tris: PackedInt32Array = Geometry2D.triangulate_polygon(spts)
	if not tris.is_empty():
		draw_colored_polygon(spts, fill_col)
	else:
		var closed := PackedVector2Array(spts)
		closed.append(spts[0])
		draw_polyline(closed, outline_col, 1.5, true)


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
	var bg_col: Color = Color(0.08, 0.12, 0.18) if zoom <= 11 else Color(0.11, 0.14, 0.16)
	draw_rect(rect, bg_col, true)
	if size.x < 24.0 or size.y < 24.0:
		return

	# Graticule gridlines
	var grid_col := Color(0.25, 0.38, 0.50, 0.25)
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

	# World continent polygons (all at zoom <= 6; Anatolia + Cyprus at zoom 7..11)
	var land_fill := Color("#1E3027")
	var land_outline := Color("#355444")
	if zoom <= 6:
		for cont in CONTINENTS:
			var pts_ll: Array = cont["pts"]
			var poly := PackedVector2Array()
			for pt in pts_ll:
				poly.append(latlon_to_screen(pt.x, pt.y))
			_draw_safe_polygon(poly, land_fill, land_outline)
			if poly.size() >= 3:
				var outline := PackedVector2Array(poly)
				outline.append(poly[0])
				draw_polyline(outline, land_outline, 1.5, true)
	elif zoom >= 7 and zoom <= 11:
		for cont in CONTINENTS:
			var cname: String = str(cont.get("name", ""))
			if cname == "Anatolia" or cname == "Cyprus":
				var pts_ll: Array = cont["pts"]
				var poly := PackedVector2Array()
				for pt in pts_ll:
					poly.append(latlon_to_screen(pt.x, pt.y))
				_draw_safe_polygon(poly, land_fill, land_outline)
				if poly.size() >= 3:
					var outline := PackedVector2Array(poly)
					outline.append(poly[0])
					draw_polyline(outline, land_outline, 1.5, true)

	# Cached OSM raster tiles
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

	# Adana offline vector layers (parks, water, roads, districts)
	if zoom >= 8:
		_draw_adana_vectors()

	# City/District pins
	var font: Font = ThemeDB.fallback_font
	var placed_rects: Array[Rect2] = []
	for cpin in CITY_PINS:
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
		for dist in _adana_districts:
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

	# Player marker (cyan)
	var player_sp: Vector2 = latlon_to_screen(player_lat, player_lon)
	draw_circle(player_sp, 6.0, Color(0.1, 0.9, 1.0, 0.35))
	draw_circle(player_sp, 3.5, Color(0.1, 0.95, 1.0, 1.0))

	# Selected pin (bright amber crosshair)
	if has_pin:
		var pin_sp: Vector2 = latlon_to_screen(pin_lat, pin_lon)
		var amber := Color(1.0, 0.75, 0.15, 1.0)
		draw_circle(pin_sp, 7.0, Color(1.0, 0.75, 0.15, 0.25))
		draw_arc(pin_sp, 7.0, 0.0, TAU, 24, amber, 1.5, true)
		draw_line(pin_sp + Vector2(-10.0, 0.0), pin_sp + Vector2(10.0, 0.0), amber, 1.5)
		draw_line(pin_sp + Vector2(0.0, -10.0), pin_sp + Vector2(0.0, 10.0), amber, 1.5)

	# Bottom-left status pill
	var status_txt: String = "Pin: %.4f, %.4f | z=%d | Click: Pin | Dbl-Click: Teleport | Scroll: Zoom" % [pin_lat, pin_lon, zoom]
	var txt_size: Vector2 = font.get_string_size(status_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
	var pill_rect := Rect2(Vector2(10.0, size.y - 30.0), Vector2(txt_size.x + 16.0, 22.0))
	draw_rect(pill_rect, Color(0.04, 0.08, 0.14, 0.82), true)
	draw_rect(pill_rect, Color(0.3, 0.48, 0.65, 0.6), false, 1.0)
	draw_string(font, pill_rect.position + Vector2(8.0, 15.0), status_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.92, 0.96, 1.0, 0.95))


func _draw_adana_vectors() -> void:
	var park_col := Color("#1E4D36")
	var water_col := Color("#184C75")
	var col_major := Color("#F0A840")
	var col_mid := Color("#DCE4EC")
	var col_minor := Color("#5D768E")

	if not _has_custom_adana_vectors:
		# Built-in fallback Adana arterial skeleton on frame 0
		for park in FALLBACK_ADANA_PARKS:
			var p_poly := PackedVector2Array()
			var p_pts: Array = park["pts"]
			for pt in p_pts:
				p_poly.append(latlon_to_screen(pt.x, pt.y))
			_draw_safe_polygon(p_poly, park_col, park_col.lightened(0.2))

		var lake_poly := PackedVector2Array()
		for lpt in FALLBACK_SEYHAN_LAKE_POLY:
			lake_poly.append(latlon_to_screen(lpt.x, lpt.y))
		_draw_safe_polygon(lake_poly, water_col, water_col.lightened(0.2))

		var river_pts := PackedVector2Array()
		for rpt in SEYHAN_RIVER_PTS:
			river_pts.append(latlon_to_screen(rpt.x, rpt.y))
		if river_pts.size() >= 2:
			draw_polyline(river_pts, water_col, maxf(2.5, float(zoom - 7) * 0.8), true)

		for road in FALLBACK_ADANA_ROADS:
			var r_pts: Array = road["pts"]
			var r_poly := PackedVector2Array()
			for pt in r_pts:
				r_poly.append(latlon_to_screen(pt.x, pt.y))
			if r_poly.size() < 2:
				continue
			var r_class: String = str(road.get("class", "primary"))
			var r_col: Color = col_major if (r_class == "motorway" or r_class == "trunk") else col_mid
			var r_width: float = 2.4 if (r_class == "motorway" or r_class == "trunk") else 1.7
			draw_polyline(r_poly, r_col, r_width, true)
		return

	# Custom extracted Adana offline vectors (culled to visible viewport lat/lon rect)
	var nw_ll: Vector2 = screen_to_latlon(Vector2(-32.0, -32.0))
	var se_ll: Vector2 = screen_to_latlon(size + Vector2(32.0, 32.0))
	var min_vis_lat: float = minf(nw_ll.x, se_ll.x)
	var max_vis_lat: float = maxf(nw_ll.x, se_ll.x)
	var min_vis_lon: float = minf(nw_ll.y, se_ll.y)
	var max_vis_lon: float = maxf(nw_ll.y, se_ll.y)
	var vis_rect := Rect2(min_vis_lat, min_vis_lon, maxf(0.0001, max_vis_lat - min_vis_lat), maxf(0.0001, max_vis_lon - min_vis_lon))

	for park: Dictionary in _adana_parks:
		var bbox: Rect2 = park.get("bbox", Rect2()) as Rect2
		if not vis_rect.intersects(bbox):
			continue
		var p_pts: PackedVector2Array = park.get("pts", PackedVector2Array()) as PackedVector2Array
		if p_pts.size() < 3:
			continue
		var p_poly := PackedVector2Array()
		p_poly.resize(p_pts.size())
		for i: int in range(p_pts.size()):
			var pt: Vector2 = p_pts[i]
			p_poly[i] = latlon_to_screen(pt.x, pt.y)
		_draw_safe_polygon(p_poly, park_col, park_col.lightened(0.2))

	for water: Dictionary in _adana_water:
		var bbox: Rect2 = water.get("bbox", Rect2()) as Rect2
		if not vis_rect.intersects(bbox):
			continue
		var w_pts: PackedVector2Array = water.get("pts", PackedVector2Array()) as PackedVector2Array
		if w_pts.size() < 2:
			continue
		var w_poly := PackedVector2Array()
		w_poly.resize(w_pts.size())
		for i: int in range(w_pts.size()):
			var pt: Vector2 = w_pts[i]
			w_poly[i] = latlon_to_screen(pt.x, pt.y)
		var is_poly: bool = bool(water.get("is_poly", w_poly.size() >= 3))
		if is_poly and w_poly.size() >= 3:
			_draw_safe_polygon(w_poly, water_col, water_col.lightened(0.2))
		elif w_poly.size() >= 2:
			draw_polyline(w_poly, water_col, maxf(2.0, float(zoom - 7) * 0.7), true)

	var zoom_scale: float = clampf(float(zoom - 8) * 0.25, 0.75, 2.2)
	for road: Dictionary in _adana_roads:
		var r_class: String = str(road.get("cls", road.get("class", "residential")))
		var is_major: bool = r_class == "motorway" or r_class == "motorway_link" or r_class == "trunk" or r_class == "trunk_link"
		var is_mid: bool = r_class == "primary" or r_class == "primary_link" or r_class == "secondary" or r_class == "secondary_link" or r_class == "tertiary"
		if not is_major and not is_mid and zoom < 13:
			continue
		var bbox: Rect2 = road.get("bbox", Rect2()) as Rect2
		if not vis_rect.intersects(bbox):
			continue
		var r_pts: PackedVector2Array = road.get("pts", PackedVector2Array()) as PackedVector2Array
		if r_pts.size() < 2:
			continue
		var r_poly := PackedVector2Array()
		r_poly.resize(r_pts.size())
		for i: int in range(r_pts.size()):
			var pt: Vector2 = r_pts[i]
			r_poly[i] = latlon_to_screen(pt.x, pt.y)
		var r_col: Color = col_major if is_major else (col_mid if is_mid else col_minor)
		var base_w: float = 2.2 if is_major else (1.5 if is_mid else 1.0)
		var r_width: float = base_w * zoom_scale
		draw_polyline(r_poly, r_col, r_width, true)
