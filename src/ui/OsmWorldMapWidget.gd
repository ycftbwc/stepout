class_name OsmWorldMapWidget
extends Control

signal coordinate_picked(lat: float, lon: float)
signal teleport_requested(lat: float, lon: float)

const TILE_SIZE: float = 256.0
const MIN_ZOOM: int = 2
const MAX_ZOOM: int = 16
const MAX_CACHE_TILES: int = 48
const MAX_INFLIGHT: int = 2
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
var tiles_enabled: bool = true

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
			Vector2(52.0, -56.0), Vector2(44.0, -64.0), Vector2(30.0, -81.0),
			Vector2(25.0, -80.0), Vector2(28.0, -96.0), Vector2(20.0, -96.0),
			Vector2(15.0, -84.0), Vector2(8.0, -78.0), Vector2(14.0, -92.0),
			Vector2(23.0, -106.0), Vector2(32.0, -117.0), Vector2(48.0, -125.0),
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
			Vector2(58.0, 6.0), Vector2(70.0, 20.0), Vector2(69.0, 32.0),
			Vector2(60.0, 30.0), Vector2(55.0, 21.0), Vector2(46.0, 30.0),
			Vector2(41.0, 29.0), Vector2(38.0, 24.0), Vector2(40.0, 18.0),
			Vector2(44.0, 12.0), Vector2(41.0, 9.0), Vector2(37.0, -2.0)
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
			Vector2(41.0, 29.0), Vector2(42.0, 41.0), Vector2(47.0, 48.0),
			Vector2(55.0, 60.0), Vector2(70.0, 70.0), Vector2(73.0, 110.0),
			Vector2(68.0, 170.0), Vector2(60.0, 165.0), Vector2(52.0, 141.0),
			Vector2(40.0, 129.0), Vector2(35.0, 129.0), Vector2(31.0, 122.0),
			Vector2(22.0, 114.0), Vector2(10.0, 106.0), Vector2(2.0, 103.0),
			Vector2(16.0, 96.0), Vector2(22.0, 91.0), Vector2(8.0, 77.0),
			Vector2(23.0, 68.0), Vector2(25.0, 57.0), Vector2(29.0, 48.0),
			Vector2(36.0, 36.0), Vector2(36.0, 27.0)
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

const CITY_PINS: Array[Dictionary] = [
	{"name": "Adana", "lat": 36.9914, "lon": 35.3308, "min_z": 2},
	{"name": "Seyhan", "lat": 36.9950, "lon": 35.3050, "min_z": 10},
	{"name": "Cukurova", "lat": 37.0400, "lon": 35.2800, "min_z": 10},
	{"name": "Yuregir", "lat": 36.9850, "lon": 35.3650, "min_z": 10},
	{"name": "Saricam", "lat": 37.0250, "lon": 35.3750, "min_z": 10},
	{"name": "Istanbul", "lat": 41.0082, "lon": 28.9784, "min_z": 2},
	{"name": "Paris", "lat": 48.8566, "lon": 2.3522, "min_z": 2},
	{"name": "London", "lat": 51.5074, "lon": -0.1278, "min_z": 2},
	{"name": "New York", "lat": 40.7128, "lon": -74.0060, "min_z": 2},
	{"name": "Tokyo", "lat": 35.6762, "lon": 139.6503, "min_z": 2}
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
	if not tiles_enabled:
		return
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

	var tile_dir: String = XdgPaths.get_cache_dir().path_join("osm_tiles")
	DirAccess.make_dir_recursive_absolute(tile_dir)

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

			var disk_path: String = tile_dir.path_join("%d_%d_%d.png" % [zoom, tx, ty])
			if FileAccess.file_exists(disk_path):
				var img := Image.new()
				if img.load(disk_path) == OK:
					var tex := ImageTexture.create_from_image(img)
					_cache_texture(key, tex)
					queue_redraw()
					continue

			_queued_keys[key] = true
			_tile_queue.append({
				"key": key,
				"path": disk_path,
				"zoom": zoom,
				"tx": tx,
				"ty": ty
			})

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
				img.save_png(disk_path)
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


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color("#0D1B2A"), true)

	# Graticule gridlines
	var grid_col := Color(0.25, 0.38, 0.50, 0.25)
	var lat_step: float = 30.0 if zoom <= 4 else (10.0 if zoom <= 7 else (2.0 if zoom <= 10 else 0.5))
	var lon_step: float = lat_step
	for lat_i in range(-60, 61, int(maxf(1.0, lat_step))):
		var y: float = latlon_to_screen(float(lat_i), center_lon).y
		if y >= -2.0 and y <= size.y + 2.0:
			draw_line(Vector2(0.0, y), Vector2(size.x, y), grid_col, 1.0)
	for lon_i in range(-180, 181, int(maxf(1.0, lon_step))):
		var x: float = latlon_to_screen(center_lat, float(lon_i)).x
		if x >= -2.0 and x <= size.x + 2.0:
			draw_line(Vector2(x, 0.0), Vector2(x, size.y), grid_col, 1.0)

	# World continent polygons
	var land_fill := Color("#1E3027")
	var land_outline := Color("#355444")
	for cont in CONTINENTS:
		var pts_ll: Array = cont["pts"]
		var poly := PackedVector2Array()
		for pt in pts_ll:
			poly.append(latlon_to_screen(pt.x, pt.y))
		if poly.size() >= 3:
			draw_colored_polygon(poly, land_fill)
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
			if _tex_cache.has(key):
				var tex: Texture2D = _tex_cache[key]
				var tile_screen_pos: Vector2 = Vector2(float(tx_raw) * TILE_SIZE, float(ty) * TILE_SIZE) - min_px
				draw_texture_rect(tex, Rect2(tile_screen_pos, Vector2(TILE_SIZE, TILE_SIZE)), false, Color(1.0, 1.0, 1.0, 0.95))

	# Adana offline pack boundary (36.955..37.050, 35.248..35.382)
	var adana_nw: Vector2 = latlon_to_screen(37.050, 35.248)
	var adana_se: Vector2 = latlon_to_screen(36.955, 35.382)
	var adana_rect := Rect2(adana_nw, adana_se - adana_nw)
	draw_rect(adana_rect, Color(1.0, 0.72, 0.2, 0.08), true)
	draw_rect(adana_rect, Color(1.0, 0.72, 0.2, 0.75), false, 1.5)

	# Seyhan River polyline
	var river_pts := PackedVector2Array()
	for rpt in SEYHAN_RIVER_PTS:
		river_pts.append(latlon_to_screen(rpt.x, rpt.y))
	if river_pts.size() >= 2:
		draw_polyline(river_pts, Color(0.22, 0.65, 0.92, 0.85), 2.5, true)

	# City/District pins
	var font: Font = ThemeDB.fallback_font
	for cpin in CITY_PINS:
		if zoom < int(cpin["min_z"]):
			continue
		var sp: Vector2 = latlon_to_screen(float(cpin["lat"]), float(cpin["lon"]))
		if sp.x < -40.0 or sp.x > size.x + 40.0 or sp.y < -20.0 or sp.y > size.y + 20.0:
			continue
		draw_circle(sp, 3.0, Color(0.85, 0.92, 1.0, 0.85))
		draw_string(font, sp + Vector2(6.0, 4.0), str(cpin["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.90, 0.95, 1.0, 0.9))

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
