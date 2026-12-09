class_name GoOutsideController
extends Node

const DEFAULT_LAT: float = 48.8566
const DEFAULT_LON: float = 2.3522
const DEFAULT_LABEL: String = "Sample District (Offline Fixture)"
const DEFAULT_FIXTURE_UNIX_UTC: int = 1718452800 # 2024-06-15 12:00:00 UTC (Saturday noon)

const FIXTURE_OVERPASS_PATH: String = "res://tests/fixtures/overpass_sample.json"
const FIXTURE_WEATHER_PATH: String = "res://tests/fixtures/open_meteo_sample.json"
const FIXTURE_DEM_PATH: String = "res://tests/fixtures/terrarium_15_tile.png"

var geo_proj: GeoProjection
var feature_registry: FeatureRegistry
var offline_mode: bool = true
var use_ci_fixture: bool = true
var target_unix_utc: int = DEFAULT_FIXTURE_UNIX_UTC

var current_astro: Dictionary = {}
var current_weather: Dictionary = {}
var current_pois: Array[Dictionary] = []
var doorstep_local_pos: Vector3 = Vector3(96.3, 0.15, 106.0)

var _fixture_buildings: Array[Dictionary] = []
var _fixture_roads: Array[Dictionary] = []
var _fixture_dem_img: Image = null
var _chunk_cache: Dictionary = {}
var _cache_mutex: Mutex = Mutex.new()
var _base_elev_offset_m: float = 0.0
var _plane_sx: float = 0.0
var _plane_sz: float = 0.0


func _init() -> void:
	feature_registry = FeatureRegistry.new()
	feature_registry.register_defaults()


func configure_location(
	lat_deg: float,
	lon_deg: float,
	unix_utc: int,
	p_offline: bool = true,
	p_use_fixture: bool = true
) -> void:
	offline_mode = p_offline
	use_ci_fixture = p_use_fixture
	target_unix_utc = unix_utc

	if feature_registry == null:
		feature_registry = FeatureRegistry.new()
		feature_registry.register_defaults()

	var anchor: Vector2 = GeoProjection.snap_region_anchor(lat_deg, lon_deg)
	geo_proj = GeoProjection.new(anchor.x, anchor.y, 10.0 if p_use_fixture else 0.0)

	current_astro = AstroSolver.solve(lat_deg, lon_deg, unix_utc)
	_load_weather(lat_deg, unix_utc, p_use_fixture or p_offline)
	_load_dem_fixture(p_use_fixture)
	_load_osm_fixture(p_use_fixture or p_offline)

	_cache_mutex.lock()
	_chunk_cache.clear()
	_base_elev_offset_m = 0.0
	_plane_sx = 0.0
	_plane_sz = 0.0
	_cache_mutex.unlock()

	var origin_data: Dictionary = provide_chunk_data(Vector2i.ZERO)
	var heights: PackedFloat32Array = origin_data.get("heights", PackedFloat32Array()) as PackedFloat32Array
	if heights.size() == 1089:
		# Center ground height at (100, 100) near y = 0.0 while keeping C0 continuous slope across Ring 0/1.
		var h_center: float = heights[16 * 33 + 16]
		var h_west: float = heights[16 * 33 + 0]
		var h_east: float = heights[16 * 33 + 32]
		var h_north: float = heights[0 * 33 + 16]
		var h_south: float = heights[32 * 33 + 16]
		_base_elev_offset_m = h_center
		_plane_sx = (h_east - h_west) / GeoProjection.CHUNK_SIZE_M
		_plane_sz = (h_south - h_north) / GeoProjection.CHUNK_SIZE_M

	_cache_mutex.lock()
	_chunk_cache.clear()
	_cache_mutex.unlock()

	origin_data = provide_chunk_data(Vector2i.ZERO)
	heights = origin_data.get("heights", PackedFloat32Array()) as PackedFloat32Array
	var spawn_xz: Vector2 = _find_safe_doorstep_xz()
	var ground_y: float = 0.0
	if heights.size() == 1089:
		ground_y = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, spawn_xz.x, spawn_xz.y, Vector3.ZERO)
	doorstep_local_pos = Vector3(spawn_xz.x, ground_y + TerrainMeshBuilder.ROAD_Y_OFFSET_M + 0.05, spawn_xz.y)


func provide_chunk_data(chunk: Vector2i) -> Dictionary:
	_cache_mutex.lock()
	if _chunk_cache.has(chunk):
		var cached: Dictionary = _chunk_cache[chunk] as Dictionary
		_cache_mutex.unlock()
		return cached
	_cache_mutex.unlock()

	var heights: PackedFloat32Array = PackedFloat32Array()
	if chunk == Vector2i.ZERO and _fixture_dem_img != null and geo_proj != null:
		var dem_res: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(
			geo_proj,
			chunk,
			func(_tx: int, _ty: int) -> Image: return _fixture_dem_img
		)
		heights = dem_res.get("heights", PackedFloat32Array()) as PackedFloat32Array
		for i: int in range(heights.size()):
			heights[i] = heights[i] - _base_elev_offset_m

	if heights.size() != 1089:
		heights.resize(1089)
		var step_m: float = GeoProjection.CHUNK_SIZE_M / 32.0
		var base_x: float = float(chunk.x) * GeoProjection.CHUNK_SIZE_M
		var base_z: float = float(chunk.y) * GeoProjection.CHUNK_SIZE_M
		for gz: int in range(33):
			var wz: float = base_z + float(gz) * step_m
			for gx: int in range(33):
				var wx: float = base_x + float(gx) * step_m
				heights[gz * 33 + gx] = _plane_sx * (wx - 100.0) + _plane_sz * (wz - 100.0)

	var buildings: Array[Dictionary] = []
	var roads: Array[Dictionary] = []
	if chunk == Vector2i.ZERO:
		buildings = _fixture_buildings.duplicate()
		roads = _fixture_roads.duplicate()

	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(target_unix_utc)
	# Godot Time.Weekday: 0=Sun..6=Sat -> OpeningHoursParser: 0=Mo..6=Su
	var godot_wd: int = int(dt.get("weekday", 0))
	var weekday: int = (godot_wd + 6) % 7
	var minute_of_day: int = int(dt.get("hour", 12)) * 60 + int(dt.get("minute", 0))

	var data: Dictionary = {
		"heights": heights,
		"buildings": buildings,
		"roads": roads,
		"weekday": weekday,
		"minute_of_day": minute_of_day,
		"is_holiday": false,
	}
	_cache_mutex.lock()
	_chunk_cache[chunk] = data
	_cache_mutex.unlock()
	return data


func set_time_and_weather_override(unix_utc: int, weather_override: Dictionary = {}) -> void:
	target_unix_utc = unix_utc
	var lat: float = geo_proj.anchor_lat if geo_proj != null else DEFAULT_LAT
	var lon: float = geo_proj.anchor_lon if geo_proj != null else DEFAULT_LON
	current_astro = AstroSolver.solve(lat, lon, unix_utc)
	for k: Variant in weather_override.keys():
		current_weather[k] = weather_override[k]


func _load_weather(lat_deg: float, unix_utc: int, use_fixture: bool) -> void:
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(unix_utc)
	var hour_idx: int = clampi(int(dt.get("hour", 12)), 0, 23)
	if not use_fixture:
		var http: RateLimitedHttp = RateLimitedHttp.new()
		var date_str: String = "%04d-%02d-%02d" % [int(dt.get("year", 2026)), int(dt.get("month", 4)), int(dt.get("day", 12))]
		var is_hist: bool = unix_utc < (int(Time.get_unix_time_from_system()) - 86400)
		var url: String = OpenMeteoClient.build_url(lat_deg, geo_proj.anchor_lon if geo_proj != null else DEFAULT_LON, date_str, date_str, is_hist)
		var resp: Dictionary = http.fetch_sync(url)
		if bool(resp.get("ok", false)):
			var body_text: String = (resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
			if not body_text.is_empty():
				current_weather = OpenMeteoClient.parse_hourly_json(body_text, hour_idx)
				return

	if use_fixture and FileAccess.file_exists(FIXTURE_WEATHER_PATH):
		var json_text: String = FileAccess.get_file_as_string(FIXTURE_WEATHER_PATH)
		current_weather = OpenMeteoClient.parse_hourly_json(json_text, hour_idx)
		return
	current_weather = OpenMeteoClient.offline_default(lat_deg)


func _load_dem_fixture(use_fixture: bool) -> void:
	_fixture_dem_img = null
	if use_fixture and FileAccess.file_exists(FIXTURE_DEM_PATH):
		var png_bytes: PackedByteArray = FileAccess.get_file_as_bytes(FIXTURE_DEM_PATH)
		_fixture_dem_img = TerrariumDemClient.decode_png_buffer(png_bytes)


func _load_osm_fixture(use_fixture: bool) -> void:
	_fixture_buildings.clear()
	_fixture_roads.clear()
	current_pois.clear()

	if not use_fixture or not FileAccess.file_exists(FIXTURE_OVERPASS_PATH) or geo_proj == null:
		return

	var json_text: String = FileAccess.get_file_as_string(FIXTURE_OVERPASS_PATH)
	var parsed: Dictionary = OverpassClient.parse_overpass_json(json_text, geo_proj, Vector2i.ZERO)
	var raw_buildings: Array = parsed.get("buildings", []) as Array
	var raw_roads: Array = parsed.get("roads", []) as Array
	var raw_pois: Array = parsed.get("pois", []) as Array

	var min_pt: Vector2 = Vector2(INF, INF)
	var max_pt: Vector2 = Vector2(-INF, -INF)
	for b_v: Variant in raw_buildings:
		var b: Dictionary = b_v as Dictionary
		var fp: PackedVector2Array = b.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in fp:
			min_pt = min_pt.min(p)
			max_pt = max_pt.max(p)
	for r_v: Variant in raw_roads:
		var r: Dictionary = r_v as Dictionary
		var pts: PackedVector2Array = r.get("points_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in pts:
			min_pt = min_pt.min(p)
			max_pt = max_pt.max(p)

	var offset: Vector2 = Vector2.ZERO
	if min_pt.x != INF:
		var center: Vector2 = (min_pt + max_pt) * 0.5
		offset = Vector2(100.0, 100.0) - center

	for b_v: Variant in raw_buildings:
		var b: Dictionary = (b_v as Dictionary).duplicate()
		var fp: PackedVector2Array = b.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
		var local_fp: PackedVector2Array = PackedVector2Array()
		local_fp.resize(fp.size())
		for i: int in range(fp.size()):
			local_fp[i] = fp[i] + offset
		b["footprint_enu"] = local_fp
		_fixture_buildings.append(b)

	for r_v: Variant in raw_roads:
		var r: Dictionary = (r_v as Dictionary).duplicate()
		var pts: PackedVector2Array = r.get("points_enu", PackedVector2Array()) as PackedVector2Array
		var local_pts: PackedVector2Array = PackedVector2Array()
		local_pts.resize(pts.size())
		for i: int in range(pts.size()):
			local_pts[i] = pts[i] + offset
		r["points_enu"] = local_pts
		_fixture_roads.append(r)

	for p_v: Variant in raw_pois:
		var p: Dictionary = (p_v as Dictionary).duplicate()
		var pos: Vector3 = p.get("pos_enu", Vector3.ZERO) as Vector3
		p["pos_enu"] = pos + Vector3(offset.x, 0.0, offset.y)
		current_pois.append(p)


func _find_safe_doorstep_xz() -> Vector2:
	var candidate: Vector2 = Vector2(96.3, 106.0)
	if not _fixture_roads.is_empty():
		var first_pts: PackedVector2Array = _fixture_roads[0].get("points_enu", PackedVector2Array()) as PackedVector2Array
		if first_pts.size() >= 2:
			candidate = first_pts[1] + Vector2(0.0, 8.0)

	for _attempt: int in range(8):
		if not _is_inside_any_building(candidate):
			return candidate
		candidate.y -= 3.0
	return Vector2(100.0, 100.0)


func _is_inside_any_building(pt: Vector2) -> bool:
	for b: Dictionary in _fixture_buildings:
		var fp: PackedVector2Array = b.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
		if fp.is_empty():
			continue
		var bmin: Vector2 = Vector2(INF, INF)
		var bmax: Vector2 = Vector2(-INF, -INF)
		for v: Vector2 in fp:
			bmin = bmin.min(v)
			bmax = bmax.max(v)
		if pt.x >= bmin.x - 1.5 and pt.x <= bmax.x + 1.5 and pt.y >= bmin.y - 1.5 and pt.y <= bmax.y + 1.5:
			return true
	return false
