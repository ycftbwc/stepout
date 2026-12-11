class_name GoOutsideController
extends Node

signal location_loading(label: String)
signal location_ready(status_text: String, is_live_osm: bool)
signal location_failed(error_title: String, detail_msg: String)
signal chunks_streamed(chunks: Array)

const DEFAULT_LAT: float = 48.8566
const DEFAULT_LON: float = 2.3522
const DEFAULT_LABEL: String = "Sample District (Offline Fixture)"
const ADANA_LAT: float = 36.9914
const ADANA_LON: float = 35.3308
const ADANA_LABEL: String = "Adana Offline (Overture+OSM)"
const DEFAULT_FIXTURE_UNIX_UTC: int = 1718452800 # 2024-06-15 12:00:00 UTC (Saturday noon)
const MAX_CHUNK_CACHE: int = 48

const BUNDLED_OVERPASS_PATH: String = "res://assets/data/sample_district/overpass_sample.json"
const BUNDLED_WEATHER_PATH: String = "res://assets/data/sample_district/open_meteo_sample.json"
const BUNDLED_DEM_PATH: String = "res://assets/data/sample_district/terrarium_15_tile.png"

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
var weather_mode: String = "sunny"
var current_pois: Array[Dictionary] = []
var current_lat_deg: float = ADANA_LAT
var current_lon_deg: float = ADANA_LON
var current_place_name: String = "Merkez · Adana, TR"
var _fallback_street_name: String = ""
var _gps_ref_proj: GeoProjection
var doorstep_local_pos: Vector3 = Vector3(96.3, 0.15, 106.0)
var last_status_text: String = DEFAULT_LABEL
var is_loading: bool = false
var is_live_osm: bool = false
var last_error_message: String = ""

var _fixture_buildings: Array[Dictionary] = []
var _fixture_roads: Array[Dictionary] = []
var _chunk_buildings: Dictionary = {}
var _chunk_roads: Dictionary = {}
var _chunk_parks: Dictionary = {}
var _chunk_water: Dictionary = {}
var _fetched_osm_blocks: Dictionary = {}
var _pending_osm_blocks: Dictionary = {}
var _fixture_dem_img: Image = null
var _dem_tiles: Dictionary = {}
var _chunk_cache: Dictionary = {}
var _chunk_cache_order: Array[Vector2i] = []
var _cache_mutex: Mutex = Mutex.new()
var _worker_thread: Thread = null
var _load_generation: int = 0
var _base_elev_offset_m: float = 0.0
var _plane_sx: float = 0.0
var _plane_sz: float = 0.0
var _regional_pack: RegionalPackReader = null
var _use_regional_pack: bool = false
var _regional_spawn_chunk: Vector2i = Vector2i.ZERO
var _regional_base_elev_m: float = 30.0
var _regional_poi_ids: Dictionary = {}


func ensure_regional_pack_loaded() -> bool:
	if _regional_pack != null:
		return _regional_pack.is_loaded()
	var rp: RegionalPackReader = RegionalPackReader.new()
	if rp.load_pack():
		_regional_pack = rp
		return true
	return false


func get_adana_districts() -> Array[Dictionary]:
	if ensure_regional_pack_loaded():
		return _regional_pack.districts.duplicate()
	return []


func set_time_utc(unix_utc: int) -> void:
	target_unix_utc = unix_utc
	current_astro = AstroSolver.solve(current_lat_deg, current_lon_deg, unix_utc)


func _resolve_adana_district_name(lat_deg: float, lon_deg: float) -> String:
	if ensure_regional_pack_loaded() and not _regional_pack.districts.is_empty():
		var best_name: String = "Merkez · Adana, TR"
		var best_d2: float = 1e9
		for d: Dictionary in _regional_pack.districts:
			var dlat: float = float(d.get("lat", 0.0)) - lat_deg
			var dlon: float = float(d.get("lon", 0.0)) - lon_deg
			var d2: float = dlat * dlat + dlon * dlon
			if d2 < best_d2:
				best_d2 = d2
				best_name = "%s · Adana, TR" % str(d.get("name", "Adana"))
		return best_name
	return "Seyhan · Adana, TR"


func _init() -> void:
	feature_registry = FeatureRegistry.new()
	feature_registry.register_defaults()


func _exit_tree() -> void:
	shutdown()


func shutdown() -> void:
	if _worker_thread != null and _worker_thread.is_started():
		_worker_thread.wait_to_finish()
	_worker_thread = null


func configure_location(
	lat_deg: float,
	lon_deg: float,
	unix_utc: int,
	p_offline: bool = true,
	p_use_fixture: bool = true
) -> void:
	shutdown()
	_load_generation += 1
	offline_mode = p_offline
	use_ci_fixture = p_use_fixture
	target_unix_utc = unix_utc
	current_lat_deg = lat_deg
	current_lon_deg = lon_deg
	_gps_ref_proj = GeoProjection.new(lat_deg, lon_deg, 0.0)
	_fallback_street_name = ""

	if feature_registry == null:
		feature_registry = FeatureRegistry.new()
		feature_registry.register_defaults()

	var anchor: Vector2 = GeoProjection.snap_region_anchor(lat_deg, lon_deg)
	var new_proj: GeoProjection = GeoProjection.new(anchor.x, anchor.y, 10.0 if p_use_fixture else 0.0)
	var new_dem_fix: Image = _decode_dem_fixture_image() if p_use_fixture else null

	_cache_mutex.lock()
	geo_proj = new_proj
	_fixture_dem_img = new_dem_fix
	_chunk_buildings.clear()
	_chunk_roads.clear()
	_chunk_parks.clear()
	_chunk_water.clear()
	_fetched_osm_blocks.clear()
	_pending_osm_blocks.clear()
	_dem_tiles.clear()
	_chunk_cache.clear()
	_chunk_cache_order.clear()
	_base_elev_offset_m = 0.0
	_plane_sx = 0.0
	_plane_sz = 0.0
	_use_regional_pack = false
	_regional_spawn_chunk = Vector2i.ZERO
	_regional_poi_ids.clear()
	_cache_mutex.unlock()
	is_live_osm = false
	last_error_message = ""

	current_astro = AstroSolver.solve(lat_deg, lon_deg, unix_utc)
	_load_weather(lat_deg, unix_utc, p_use_fixture or p_offline)

	if not p_use_fixture and ensure_regional_pack_loaded() and _regional_pack.contains_latlon(lat_deg, lon_deg):
		var wp: Vector2 = _regional_pack.wgs84_to_adana_world(lat_deg, lon_deg)
		var sp_chunk: Vector2i = Vector2i(floori(wp.x / GeoProjection.CHUNK_SIZE_M), floori(wp.y / GeoProjection.CHUNK_SIZE_M))
		var base_elev: float = _regional_pack.sample_world_elev_m(float(sp_chunk.x) * 200.0 + 100.0, float(sp_chunk.y) * 200.0 + 100.0)
		var rp_proj: GeoProjection = GeoProjection.new(_regional_pack.anchor_lat, _regional_pack.anchor_lon, base_elev)
		_regional_spawn_chunk = sp_chunk
		_regional_base_elev_m = base_elev
		_use_regional_pack = true
		var init_b: Dictionary = {}
		var init_r: Dictionary = {}
		var init_pk: Dictionary = {}
		var init_wt: Dictionary = {}
		var init_pois: Array[Dictionary] = []
		for dz: int in [-1, 0, 1]:
			for dx: int in [-1, 0, 1]:
				var lc: Vector2i = Vector2i(dx, dz)
				var elems: Dictionary = _regional_pack.get_chunk_elements(lc + sp_chunk, sp_chunk)
				init_b[lc] = elems.get("buildings", [])
				init_r[lc] = elems.get("roads", [])
				init_pk[lc] = elems.get("parks", [])
				init_wt[lc] = elems.get("water_polys", [])
				for pv: Variant in (elems.get("pois", []) as Array):
					if pv is Dictionary:
						var pd: Dictionary = pv as Dictionary
						var pid: int = int(pd.get("id", 0))
						if not _regional_poi_ids.has(pid):
							_regional_poi_ids[pid] = true
							init_pois.append(pd)
		_cache_mutex.lock()
		geo_proj = rp_proj
		_chunk_buildings = init_b
		_chunk_roads = init_r
		_chunk_parks = init_pk
		_chunk_water = init_wt
		current_pois.assign(init_pois)
		_cache_mutex.unlock()
		current_place_name = _resolve_adana_district_name(lat_deg, lon_deg)
		if _fallback_street_name.is_empty():
			_fallback_street_name = current_place_name
		last_status_text = ADANA_LABEL
		var origin_heights: PackedFloat32Array = _regional_pack.get_chunk_heights_relative(sp_chunk, base_elev)
		var spawn_xz_adana: Vector2 = _find_safe_doorstep_xz()
		var gy_adana: float = TerrainMeshBuilder.sample_heightgrid_bilinear(origin_heights, spawn_xz_adana.x, spawn_xz_adana.y, Vector3.ZERO)
		doorstep_local_pos = Vector3(spawn_xz_adana.x, gy_adana + TerrainMeshBuilder.ROAD_Y_OFFSET_M + 0.05, spawn_xz_adana.y)
		return

	var is_default_paris: bool = absf(lat_deg - DEFAULT_LAT) <= 0.01 and absf(lon_deg - DEFAULT_LON) <= 0.01
	if p_use_fixture or is_default_paris:
		_load_osm_fixture(true)
		var surr_b: Dictionary = {}
		var surr_r: Dictionary = {}
		_build_procedural_district_into("paris_surround_488566", surr_b, surr_r, true, 115.4, 100.0, true)
		_cache_mutex.lock()
		_chunk_buildings = surr_b
		_chunk_roads = surr_r
		_chunk_buildings[Vector2i.ZERO] = _fixture_buildings.duplicate()
		_chunk_roads[Vector2i.ZERO] = _fixture_roads.duplicate()
		_cache_mutex.unlock()
		current_place_name = "Châtelet · Paris, FR"
		last_status_text = DEFAULT_LABEL
	else:
		_generate_procedural_district(GeoProjection.region_id(anchor))
		current_place_name = "%.4f°, %.4f°" % [lat_deg, lon_deg]
		last_status_text = "Procedural District (%.4f, %.4f)" % [lat_deg, lon_deg]

	var origin_data: Dictionary = provide_chunk_data(Vector2i.ZERO)
	var heights: PackedFloat32Array = origin_data.get("heights", PackedFloat32Array()) as PackedFloat32Array
	_cache_mutex.lock()
	if heights.size() == 1089:
		var h_center: float = heights[16 * 33 + 16]
		var h_west: float = heights[16 * 33 + 0]
		var h_east: float = heights[16 * 33 + 32]
		var h_north: float = heights[0 * 33 + 16]
		var h_south: float = heights[32 * 33 + 16]
		_base_elev_offset_m = h_center
		_plane_sx = (h_east - h_west) / GeoProjection.CHUNK_SIZE_M
		_plane_sz = (h_south - h_north) / GeoProjection.CHUNK_SIZE_M
	_chunk_cache.clear()
	_chunk_cache_order.clear()
	_cache_mutex.unlock()

	origin_data = provide_chunk_data(Vector2i.ZERO)
	heights = origin_data.get("heights", PackedFloat32Array()) as PackedFloat32Array
	var spawn_xz: Vector2 = _find_safe_doorstep_xz()
	var ground_y: float = 0.0
	if heights.size() == 1089:
		ground_y = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, spawn_xz.x, spawn_xz.y, Vector3.ZERO)
	doorstep_local_pos = Vector3(spawn_xz.x, ground_y + TerrainMeshBuilder.ROAD_Y_OFFSET_M + 0.05, spawn_xz.y)


static func weather_dict_for_preset(mode: String, lat_deg: float = ADANA_LAT) -> Dictionary:
	match mode:
		"partly_cloudy":
			return {
				"wetness": 0.0,
				"rain_intensity": 0.0,
				"cloud_cover": 0.42,
				"visibility_m": 20000.0,
				"weather_label": "Partly Cloudy",
				"temperature_c": 23.0,
			}
		"overcast":
			return {
				"wetness": 0.08,
				"rain_intensity": 0.0,
				"cloud_cover": 0.85,
				"visibility_m": 12000.0,
				"weather_label": "Overcast",
				"temperature_c": 20.0,
			}
		"rain":
			return {
				"wetness": 0.88,
				"rain_intensity": 0.78,
				"cloud_cover": 0.94,
				"visibility_m": 6500.0,
				"weather_label": "Rain",
				"temperature_c": 17.0,
			}
		"fog":
			return {
				"wetness": 0.18,
				"rain_intensity": 0.0,
				"cloud_cover": 0.65,
				"visibility_m": 320.0,
				"weather_label": "Foggy",
				"temperature_c": 16.0,
			}
		_:
			return {
				"wetness": 0.0,
				"rain_intensity": 0.0,
				"cloud_cover": 0.08,
				"visibility_m": 24000.0,
				"weather_label": "Clear",
				"temperature_c": clampf(29.0 - absf(lat_deg - 28.0) * 0.16, 16.0, 32.0),
			}


func set_weather_preset(mode: String) -> void:
	var norm: String = mode.strip_edges().to_lower()
	if norm not in ["sunny", "partly_cloudy", "overcast", "rain", "fog", "auto"]:
		norm = "sunny"
	weather_mode = norm
	if norm == "auto":
		if not offline_mode and not use_ci_fixture:
			if _worker_thread != null and _worker_thread.is_started():
				_worker_thread.wait_to_finish()
				_worker_thread = null
			_worker_thread = Thread.new()
			_worker_thread.start(_worker_fetch_optional_weather.bind(current_lat_deg, current_lon_deg, target_unix_utc, _load_generation))
		else:
			current_weather = OpenMeteoClient.offline_default(current_lat_deg)
	else:
		current_weather = weather_dict_for_preset(norm, current_lat_deg)


func load_adana_offline(
	lat_deg: float,
	lon_deg: float,
	unix_utc: int,
	fetch_optional_weather: bool = false
) -> void:
	configure_location(lat_deg, lon_deg, unix_utc, true, false)
	is_loading = false
	location_ready.emit(last_status_text, false)
	if fetch_optional_weather or weather_mode == "auto":
		var gen: int = _load_generation
		_worker_thread = Thread.new()
		_worker_thread.start(_worker_fetch_optional_weather.bind(lat_deg, lon_deg, unix_utc, gen))
	elif weather_mode != "auto":
		current_weather = weather_dict_for_preset(weather_mode, lat_deg)


func _worker_fetch_optional_weather(
	lat_deg: float,
	lon_deg: float,
	unix_utc: int,
	gen: int
) -> void:
	var http: RateLimitedHttp = RateLimitedHttp.new()
	http.max_retries = 1
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(unix_utc)
	var hour_idx: int = clampi(int(dt.get("hour", 12)), 0, 23)
	var date_str: String = "%04d-%02d-%02d" % [
		int(dt.get("year", 2026)),
		int(dt.get("month", 4)),
		int(dt.get("day", 12))
	]
	var is_hist: bool = unix_utc < (int(Time.get_unix_time_from_system()) - 86400)
	var w_url: String = OpenMeteoClient.build_url(lat_deg, lon_deg, date_str, date_str, is_hist)
	var w_resp: Dictionary = http.fetch_sync(w_url, HTTPClient.METHOD_GET, "", PackedStringArray(), 6000)
	if bool(w_resp.get("ok", false)):
		var w_text: String = (w_resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
		if w_text.strip_edges().begins_with("{"):
			var parsed_w: Dictionary = OpenMeteoClient.parse_hourly_json(w_text, hour_idx)
			_apply_optional_weather.call_deferred(parsed_w, gen)


func _apply_optional_weather(weather: Dictionary, gen: int) -> void:
	if gen != _load_generation or weather.is_empty() or weather_mode != "auto":
		return
	current_weather = weather


func load_location_async(
	lat_deg: float,
	lon_deg: float,
	unix_utc: int,
	p_offline: bool
) -> void:
	shutdown()
	_load_generation += 1
	var gen: int = _load_generation
	is_loading = true
	offline_mode = p_offline
	target_unix_utc = unix_utc
	location_loading.emit("Loading %.4f, %.4f..." % [lat_deg, lon_deg])

	_worker_thread = Thread.new()
	_worker_thread.start(_worker_load_location.bind(lat_deg, lon_deg, unix_utc, p_offline, gen))


func _worker_load_location(
	lat_deg: float,
	lon_deg: float,
	unix_utc: int,
	p_offline: bool,
	gen: int
) -> void:
	XdgPaths.ensure_dirs()
	var anchor: Vector2 = GeoProjection.snap_region_anchor(lat_deg, lon_deg)
	var proj: GeoProjection = GeoProjection.new(lat_deg, lon_deg, 0.0)
	var astro: Dictionary = AstroSolver.solve(lat_deg, lon_deg, unix_utc)
	var weather: Dictionary = OpenMeteoClient.offline_default(lat_deg) if weather_mode == "auto" else weather_dict_for_preset(weather_mode, lat_deg)

	var new_buildings: Dictionary = {}
	var new_roads: Dictionary = {}
	var new_parks: Dictionary = {}
	var new_water: Dictionary = {}
	var new_pois: Array[Dictionary] = []
	var new_dem_tiles: Dictionary = {}
	var is_live: bool = false
	var is_error: bool = false
	var osm_err_detail: String = ""
	var status_msg: String = ""
	var resolved_place: String = "%.4f°, %.4f°" % [lat_deg, lon_deg]
	var resolved_street: String = ""

	var use_adana_pack: bool = ensure_regional_pack_loaded() and _regional_pack.contains_latlon(lat_deg, lon_deg)
	var adana_sp_chunk: Vector2i = Vector2i.ZERO
	var adana_base_elev: float = 30.0
	var base_offset: float = 0.0
	var psx: float = 0.0
	var psz: float = 0.0
	var heights: PackedFloat32Array = PackedFloat32Array()
	var http: RateLimitedHttp = null

	if not p_offline:
		http = RateLimitedHttp.new()
		http.max_retries = 1

		# 1) Open-Meteo Weather
		if weather_mode == "auto":
			var dt: Dictionary = Time.get_datetime_dict_from_unix_time(unix_utc)
			var hour_idx: int = clampi(int(dt.get("hour", 12)), 0, 23)
			var date_str: String = "%04d-%02d-%02d" % [
				int(dt.get("year", 2026)),
				int(dt.get("month", 4)),
				int(dt.get("day", 12))
			]
			var is_hist: bool = unix_utc < (int(Time.get_unix_time_from_system()) - 86400)
			var w_url: String = OpenMeteoClient.build_url(lat_deg, lon_deg, date_str, date_str, is_hist)
			var w_resp: Dictionary = http.fetch_sync(w_url, HTTPClient.METHOD_GET, "", PackedStringArray(), 6000)
			if bool(w_resp.get("ok", false)):
				var w_text: String = (w_resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
				if w_text.strip_edges().begins_with("{"):
					weather = OpenMeteoClient.parse_hourly_json(w_text, hour_idx)

	var target_chunk_xz: Vector2 = Vector2(100.0, 100.0)
	if use_adana_pack:
		var wp: Vector2 = _regional_pack.wgs84_to_adana_world(lat_deg, lon_deg)
		adana_sp_chunk = Vector2i(floori(wp.x / GeoProjection.CHUNK_SIZE_M), floori(wp.y / GeoProjection.CHUNK_SIZE_M))
		target_chunk_xz = wp - Vector2(float(adana_sp_chunk.x) * GeoProjection.CHUNK_SIZE_M, float(adana_sp_chunk.y) * GeoProjection.CHUNK_SIZE_M)
		adana_base_elev = _regional_pack.sample_world_elev_m(float(adana_sp_chunk.x) * 200.0 + 100.0, float(adana_sp_chunk.y) * 200.0 + 100.0)
		proj = GeoProjection.new(_regional_pack.anchor_lat, _regional_pack.anchor_lon, adana_base_elev)
		var seen_ids: Dictionary = {}
		for dz: int in [-1, 0, 1]:
			for dx: int in [-1, 0, 1]:
				var lc: Vector2i = Vector2i(dx, dz)
				var elems: Dictionary = _regional_pack.get_chunk_elements(lc + adana_sp_chunk, adana_sp_chunk)
				new_buildings[lc] = elems.get("buildings", [])
				new_roads[lc] = elems.get("roads", [])
				new_parks[lc] = elems.get("parks", [])
				new_water[lc] = elems.get("water_polys", [])
				for pv: Variant in (elems.get("pois", []) as Array):
					if pv is Dictionary:
						var pd: Dictionary = pv as Dictionary
						var pid: int = int(pd.get("id", 0))
						if not seen_ids.has(pid):
							seen_ids[pid] = true
							new_pois.append(pd)
		heights = _regional_pack.get_chunk_heights_relative(adana_sp_chunk, adana_base_elev)
		resolved_place = _resolve_adana_district_name(lat_deg, lon_deg)
		if resolved_street.is_empty():
			resolved_street = resolved_place
		status_msg = ADANA_LABEL
		is_live = false
		is_error = false
	elif not p_offline:

		# 2) Terrarium DEM zoom-15 tiles covering Ring-1 world bounds (-450m .. +450m)
		var raw_dem_dir: String = XdgPaths.get_cache_dir().path_join("raw_dem")
		DirAccess.make_dir_recursive_absolute(raw_dem_dir)
		var dem_tile_coords: Dictionary = {}
		var slippy: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(lat_deg, lon_deg, TerrariumDemClient.TILE_ZOOM)
		dem_tile_coords[Vector2i(int(floor(slippy[0])), int(floor(slippy[1])))] = true
		for corner_z: float in [-450.0, 450.0]:
			for corner_x: float in [-450.0, 450.0]:
				var cwgs: Dictionary = proj.enu_to_wgs84(Vector3(corner_x, 0.0, corner_z))
				var cs: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(float(cwgs["lat"]), float(cwgs["lon"]), TerrariumDemClient.TILE_ZOOM)
				dem_tile_coords[Vector2i(int(floor(cs[0])), int(floor(cs[1])))] = true
		for tile_coord: Vector2i in dem_tile_coords.keys():
			var tx: int = tile_coord.x
			var ty: int = tile_coord.y
			var dem_cache_path: String = raw_dem_dir.path_join("15_%d_%d.png" % [tx, ty])
			var dem_bytes: PackedByteArray = PackedByteArray()
			if FileAccess.file_exists(dem_cache_path):
				dem_bytes = FileAccess.get_file_as_bytes(dem_cache_path)
			else:
				if http != null:
					var dem_url: String = TerrariumDemClient.TILE_URL_TEMPLATE % [tx, ty]
					var dem_resp: Dictionary = http.fetch_sync(dem_url, HTTPClient.METHOD_GET, "", PackedStringArray(), 5000)
					if bool(dem_resp.get("ok", false)):
						dem_bytes = dem_resp.get("body", PackedByteArray()) as PackedByteArray
						if not dem_bytes.is_empty():
							var f_dem: FileAccess = FileAccess.open(dem_cache_path, FileAccess.WRITE)
							if f_dem != null:
								f_dem.store_buffer(dem_bytes)
								f_dem.close()
			if not dem_bytes.is_empty():
				var dem_img: Image = TerrariumDemClient.decode_png_buffer(dem_bytes)
				if dem_img != null:
					new_dem_tiles[tile_coord] = dem_img

		# 3) Overpass API tight 460m x 460m query centered on (lat_deg, lon_deg)
		var d_lat: float = 230.0 / proj.lat_m_per_deg
		var d_lon: float = 230.0 / maxf(1.0, proj.lon_m_per_deg)
		var osm_cache_key: String = "%.4f_%.4f" % [lat_deg, lon_deg]
		var osm_cache_dir: String = XdgPaths.get_cache_dir().path_join("raw_osm")
		DirAccess.make_dir_recursive_absolute(osm_cache_dir)
		var osm_cache_path: String = osm_cache_dir.path_join("area_%s.json" % osm_cache_key)
		var osm_text: String = ""
		var osm_fetch_ok: bool = false
		if FileAccess.file_exists(osm_cache_path):
			osm_text = FileAccess.get_file_as_string(osm_cache_path)
			if osm_text.strip_edges().begins_with("{"):
				var chk_cached: Variant = JSON.parse_string(osm_text)
				if chk_cached is Dictionary and (chk_cached as Dictionary).has("elements"):
					osm_fetch_ok = true
				else:
					osm_text = ""
			else:
				osm_text = ""
		if not osm_fetch_ok:
			var query: String = OverpassClient.build_bbox_query(lat_deg - d_lat, lon_deg - d_lon, lat_deg + d_lat, lon_deg + d_lon)
			var osm_headers: PackedStringArray = PackedStringArray(["Content-Type: application/x-www-form-urlencoded"])
			var osm_body: String = "data=" + query.uri_encode()
			var endpoints: PackedStringArray = PackedStringArray([
				"https://overpass-api.de/api/interpreter",
				"https://overpass.kumi.systems/api/interpreter",
				"https://overpass.openstreetmap.fr/api/interpreter",
			])
			for ep: String in endpoints:
				if http == null:
					osm_err_detail = "HTTP client unavailable"
					break
				var osm_resp: Dictionary = http.fetch_sync(ep, HTTPClient.METHOD_POST, osm_body, osm_headers, 16000)
				if bool(osm_resp.get("ok", false)):
					var candidate_text: String = (osm_resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
					if candidate_text.strip_edges().begins_with("{"):
						var parsed_chk: Variant = JSON.parse_string(candidate_text)
						if parsed_chk is Dictionary and (parsed_chk as Dictionary).has("elements"):
							osm_text = candidate_text
							osm_fetch_ok = true
							var f_osm: FileAccess = FileAccess.open(osm_cache_path, FileAccess.WRITE)
							if f_osm != null:
								f_osm.store_string(osm_text)
								f_osm.close()
							break
						else:
							osm_err_detail = "Invalid JSON from %s" % ep
					else:
						osm_err_detail = "Non-JSON response from %s" % ep
				else:
					var st: int = int(osm_resp.get("status", 0))
					var err_s: String = str(osm_resp.get("error", ""))
					osm_err_detail = "HTTP %d (%s)" % [st, err_s] if not err_s.is_empty() else "HTTP %d" % st

		if osm_fetch_ok and not osm_text.is_empty():
			var local_proj: GeoProjection = GeoProjection.new(lat_deg, lon_deg, 0.0)
			var parsed: Dictionary = OverpassClient.parse_overpass_json(osm_text, local_proj, Vector2i.ZERO)
			var raw_b: Array = parsed.get("buildings", []) as Array
			var raw_r: Array = parsed.get("roads", []) as Array
			var raw_pk: Array = parsed.get("parks", []) as Array
			var raw_wt: Array = parsed.get("water_polys", []) as Array
			var raw_p: Array = parsed.get("pois", []) as Array

			is_live = true
			var center_shift: Vector2 = Vector2(100.0, 100.0)
			_bucket_elements_into_chunks(raw_b, raw_r, center_shift, new_buildings, new_roads, raw_pk, raw_wt, new_parks, new_water)
			for p_v: Variant in raw_p:
				var p: Dictionary = (p_v as Dictionary).duplicate()
				var pos: Vector3 = p.get("pos_enu", Vector3.ZERO) as Vector3
				p["pos_enu"] = pos + Vector3(center_shift.x, 0.0, center_shift.y)
				new_pois.append(p)
			status_msg = "Live OSM (%.4f, %.4f)" % [lat_deg, lon_deg]
		else:
			is_error = true
			if osm_err_detail.is_empty():
				osm_err_detail = "All Overpass endpoints failed"
			status_msg = "OSM Error"

		# 4) Nominatim reverse geocode (cached) so player always knows city/district/street
		DirAccess.make_dir_recursive_absolute(XdgPaths.get_cache_dir())
		var rev_cache_path: String = XdgPaths.get_cache_dir().path_join("rev_%.4f_%.4f.json" % [lat_deg, lon_deg])
		var rev_dict: Dictionary = {}
		if FileAccess.file_exists(rev_cache_path):
			var rev_raw: String = FileAccess.get_file_as_string(rev_cache_path).strip_edges()
			if rev_raw.begins_with("{"):
				var parsed_rev: Variant = JSON.parse_string(rev_raw)
				if parsed_rev is Dictionary:
					rev_dict = parsed_rev as Dictionary
		else:
			if http != null:
				rev_dict = NominatimClient.reverse(http, lat_deg, lon_deg)
				if not rev_dict.is_empty():
					var f_rev: FileAccess = FileAccess.open(rev_cache_path, FileAccess.WRITE)
					if f_rev != null:
						f_rev.store_string(JSON.stringify(rev_dict))
						f_rev.close()
		if not rev_dict.is_empty():
			var addr: Dictionary = rev_dict.get("address", {}) as Dictionary
			resolved_street = str(addr.get("road", addr.get("pedestrian", addr.get("footway", ""))))
			var hood: String = str(addr.get("neighbourhood", addr.get("suburb", addr.get("quarter", ""))))
			var city: String = str(addr.get("city", addr.get("town", addr.get("village", addr.get("state", "")))))
			var cc: String = str(addr.get("country_code", "")).to_upper()
			var parts: Array[String] = []
			if not hood.is_empty():
				parts.append(hood)
			if not city.is_empty() and city != hood:
				parts.append(city)
			var base_place: String = " · ".join(parts) if not parts.is_empty() else str(rev_dict.get("display_name", "")).split(",")[0]
			if not cc.is_empty() and not base_place.is_empty():
				resolved_place = "%s, %s" % [base_place, cc]
			elif not base_place.is_empty():
				resolved_place = base_place

	var is_default_paris: bool = absf(lat_deg - DEFAULT_LAT) <= 0.01 and absf(lon_deg - DEFAULT_LON) <= 0.01
	var fix_dem: Image = null
	if use_adana_pack:
		pass
	elif p_offline and not is_live:
		if is_default_paris:
			_build_procedural_district_into("paris_surround_488566", new_buildings, new_roads, true, 115.4, 100.0, true)
			var paris_anchor: Vector2 = GeoProjection.snap_region_anchor(lat_deg, lon_deg)
			var fix_proj: GeoProjection = GeoProjection.new(paris_anchor.x, paris_anchor.y, 10.0)
			var parsed_fix: Dictionary = _parse_osm_fixture_with_proj(fix_proj)
			new_buildings[Vector2i.ZERO] = parsed_fix.get("buildings", []) as Array
			new_roads[Vector2i.ZERO] = parsed_fix.get("roads", []) as Array
			new_pois.assign(parsed_fix.get("pois", []) as Array)
			fix_dem = _decode_dem_fixture_image()
			if new_dem_tiles.is_empty() and fix_dem != null:
				proj = fix_proj
			if resolved_place.contains("°"):
				resolved_place = "Châtelet · Paris, FR"
			status_msg = DEFAULT_LABEL
		else:
			_build_procedural_district_into(GeoProjection.region_id(anchor), new_buildings, new_roads, false, 100.0, 100.0, false, resolved_street)
			status_msg = "Procedural District (%.4f, %.4f)" % [lat_deg, lon_deg]

	if use_adana_pack:
		pass
	elif not new_dem_tiles.is_empty():
		var dem_shift: Vector2 = Vector2(100.0, 100.0)
		var dem_res: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(
			proj,
			Vector2i.ZERO,
			func(tx_k: int, ty_k: int) -> Variant: return new_dem_tiles.get(Vector2i(tx_k, ty_k), null),
			dem_shift
		)
		if bool(dem_res.get("has_dem", false)):
			heights = dem_res.get("heights", PackedFloat32Array()) as PackedFloat32Array
	elif fix_dem != null:
		var dem_res: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(
			proj,
			Vector2i.ZERO,
			func(_tx_k: int, _ty_k: int) -> Image: return fix_dem
		)
		heights = dem_res.get("heights", PackedFloat32Array()) as PackedFloat32Array

	if not use_adana_pack and heights.size() == 1089:
		base_offset = heights[16 * 33 + 16]
		psx = (heights[16 * 33 + 32] - heights[16 * 33 + 0]) / GeoProjection.CHUNK_SIZE_M
		psz = (heights[32 * 33 + 16] - heights[0 * 33 + 16]) / GeoProjection.CHUNK_SIZE_M
		for i: int in range(heights.size()):
			heights[i] -= base_offset
	elif heights.size() != 1089:
		heights.resize(1089)
		heights.fill(0.0)

	var spawn_xz: Vector2 = _find_safe_doorstep_xz_from(
		new_buildings.get(Vector2i.ZERO, []) as Array,
		new_roads.get(Vector2i.ZERO, []) as Array,
		target_chunk_xz
	)
	var ground_y: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, spawn_xz.x, spawn_xz.y, Vector3.ZERO)
	var doorstep: Vector3 = Vector3(spawn_xz.x, ground_y + TerrainMeshBuilder.ROAD_Y_OFFSET_M + 0.05, spawn_xz.y)

	var payload: Dictionary = {
		"gen": gen,
		"lat": lat_deg,
		"lon": lon_deg,
		"place_name": resolved_place,
		"fallback_street": resolved_street,
		"proj": proj,
		"astro": astro,
		"weather": weather,
		"pois": new_pois,
		"buildings": new_buildings,
		"roads": new_roads,
		"parks": new_parks,
		"water": new_water,
		"dem_tiles": new_dem_tiles,
		"fix_dem": fix_dem,
		"base_offset": base_offset,
		"plane_sx": psx,
		"plane_sz": psz,
		"doorstep": doorstep,
		"status_msg": status_msg,
		"is_live": is_live,
		"is_error": is_error,
		"err_detail": osm_err_detail,
		"use_adana_pack": use_adana_pack,
		"adana_spawn_chunk": adana_sp_chunk,
		"adana_base_elev": adana_base_elev,
	}
	_apply_loaded_location.call_deferred(payload)


func _apply_loaded_location(payload: Dictionary) -> void:
	if int(payload.get("gen", -1)) != _load_generation:
		return
	var is_live_val: bool = bool(payload.get("is_live", false))
	var is_err_val: bool = bool(payload.get("is_error", false))
	_cache_mutex.lock()
	geo_proj = payload.get("proj", geo_proj) as GeoProjection
	current_astro = payload.get("astro", {}) as Dictionary
	current_weather = payload.get("weather", {}) as Dictionary
	current_pois.assign(payload.get("pois", []) as Array)
	_chunk_buildings = payload.get("buildings", {}) as Dictionary
	_chunk_roads = payload.get("roads", {}) as Dictionary
	_chunk_parks = payload.get("parks", {}) as Dictionary
	_chunk_water = payload.get("water", {}) as Dictionary
	_fetched_osm_blocks.clear()
	_pending_osm_blocks.clear()
	if is_live_val:
		_fetched_osm_blocks[Vector2i(0, 0)] = true
	_dem_tiles = payload.get("dem_tiles", {}) as Dictionary
	_fixture_dem_img = payload.get("fix_dem", null) as Image
	_base_elev_offset_m = float(payload.get("base_offset", 0.0))
	_plane_sx = float(payload.get("plane_sx", 0.0))
	_plane_sz = float(payload.get("plane_sz", 0.0))
	_use_regional_pack = bool(payload.get("use_adana_pack", false))
	_regional_spawn_chunk = payload.get("adana_spawn_chunk", Vector2i.ZERO) as Vector2i
	_regional_base_elev_m = float(payload.get("adana_base_elev", 30.0))
	_regional_poi_ids.clear()
	for p_item: Variant in current_pois:
		if p_item is Dictionary:
			_regional_poi_ids[int((p_item as Dictionary).get("id", 0))] = true
	_chunk_cache.clear()
	_chunk_cache_order.clear()
	_cache_mutex.unlock()

	current_lat_deg = float(payload.get("lat", current_lat_deg))
	current_lon_deg = float(payload.get("lon", current_lon_deg))
	current_place_name = str(payload.get("place_name", "%.4f°, %.4f°" % [current_lat_deg, current_lon_deg]))
	_fallback_street_name = str(payload.get("fallback_street", ""))
	_gps_ref_proj = GeoProjection.new(current_lat_deg, current_lon_deg, 0.0)
	doorstep_local_pos = payload.get("doorstep", Vector3(96.3, 0.2, 106.0)) as Vector3
	last_status_text = str(payload.get("status_msg", DEFAULT_LABEL))
	is_live_osm = is_live_val
	is_loading = false
	if is_err_val:
		last_error_message = str(payload.get("err_detail", "Unable to reach Overpass API"))
		location_failed.emit("Live OpenStreetMap Unavailable", last_error_message)
		location_ready.emit("OSM Error · Retry [Tab]", false)
	else:
		last_error_message = ""
		location_ready.emit(last_status_text, is_live_osm)


func _append_regional_pois(new_list: Array) -> void:
	for pv: Variant in new_list:
		if not (pv is Dictionary):
			continue
		var pd: Dictionary = pv as Dictionary
		var pid: int = int(pd.get("id", 0))
		if _regional_poi_ids.has(pid):
			continue
		_regional_poi_ids[pid] = true
		if current_pois.size() >= 280:
			current_pois.pop_front()
		current_pois.append(pd)


func provide_chunk_data(chunk: Vector2i) -> Dictionary:
	_cache_mutex.lock()
	if _chunk_cache.has(chunk):
		var cached: Dictionary = _chunk_cache[chunk] as Dictionary
		_cache_mutex.unlock()
		return cached
	var dem_tiles_copy: Dictionary = _dem_tiles.duplicate()
	var b_list: Array = _chunk_buildings.get(chunk, []) as Array
	var r_list: Array = _chunk_roads.get(chunk, []) as Array
	var p_list: Array = _chunk_parks.get(chunk, []) as Array
	var w_list: Array = _chunk_water.get(chunk, []) as Array
	var proj_ref: GeoProjection = geo_proj
	var base_off: float = _base_elev_offset_m
	var psx: float = _plane_sx
	var psz: float = _plane_sz
	var fix_dem: Image = _fixture_dem_img
	var use_rp: bool = _use_regional_pack and _regional_pack != null
	var rp_spawn_chunk: Vector2i = _regional_spawn_chunk
	var rp_base_elev: float = _regional_base_elev_m
	var has_chunk_elems: bool = _chunk_buildings.has(chunk) or _chunk_roads.has(chunk)
	_cache_mutex.unlock()

	var heights: PackedFloat32Array = PackedFloat32Array()
	if use_rp:
		var ac: Vector2i = chunk + rp_spawn_chunk
		if not has_chunk_elems:
			var elems: Dictionary = _regional_pack.get_chunk_elements(ac, rp_spawn_chunk)
			b_list = elems.get("buildings", []) as Array
			r_list = elems.get("roads", []) as Array
			p_list = elems.get("parks", []) as Array
			w_list = elems.get("water_polys", []) as Array
			var discovered_pois: Array = elems.get("pois", []) as Array
			_cache_mutex.lock()
			_chunk_buildings[chunk] = b_list
			_chunk_roads[chunk] = r_list
			_chunk_parks[chunk] = p_list
			_chunk_water[chunk] = w_list
			_cache_mutex.unlock()
			if not discovered_pois.is_empty():
				_append_regional_pois.call_deferred(discovered_pois)
		heights = _regional_pack.get_chunk_heights_relative(ac, rp_base_elev)
	elif not dem_tiles_copy.is_empty() and proj_ref != null:
		var dem_res: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(
			proj_ref,
			chunk,
			func(tx: int, ty: int) -> Variant: return dem_tiles_copy.get(Vector2i(tx, ty), null),
			Vector2(100.0, 100.0)
		)
		if bool(dem_res.get("has_dem", false)):
			heights = dem_res.get("heights", PackedFloat32Array()) as PackedFloat32Array
			for i: int in range(heights.size()):
				heights[i] = heights[i] - base_off
	elif chunk == Vector2i.ZERO and fix_dem != null and proj_ref != null:
		var dem_res: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(
			proj_ref,
			chunk,
			func(_tx: int, _ty: int) -> Image: return fix_dem
		)
		if bool(dem_res.get("has_dem", false)):
			heights = dem_res.get("heights", PackedFloat32Array()) as PackedFloat32Array
			for i: int in range(heights.size()):
				heights[i] = heights[i] - base_off

	if heights.size() != 1089:
		heights.resize(1089)
		var step_m: float = GeoProjection.CHUNK_SIZE_M / 32.0
		var base_x: float = float(chunk.x) * GeoProjection.CHUNK_SIZE_M
		var base_z: float = float(chunk.y) * GeoProjection.CHUNK_SIZE_M
		for gz: int in range(33):
			var wz: float = base_z + float(gz) * step_m
			for gx: int in range(33):
				var wx: float = base_x + float(gx) * step_m
				heights[gz * 33 + gx] = psx * (wx - 100.0) + psz * (wz - 100.0)

	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(target_unix_utc)
	var godot_wd: int = int(dt.get("weekday", 0))
	var weekday: int = (godot_wd + 6) % 7
	var minute_of_day: int = int(dt.get("hour", 12)) * 60 + int(dt.get("minute", 0))

	var data: Dictionary = {
		"heights": heights,
		"buildings": b_list.duplicate(),
		"roads": r_list.duplicate(),
		"parks": p_list.duplicate(),
		"water_polys": w_list.duplicate(),
		"weekday": weekday,
		"minute_of_day": minute_of_day,
		"is_holiday": false,
	}
	_cache_mutex.lock()
	_chunk_cache[chunk] = data
	_chunk_cache_order.erase(chunk)
	_chunk_cache_order.append(chunk)
	while _chunk_cache.size() > MAX_CHUNK_CACHE and not _chunk_cache_order.is_empty():
		var evict: Vector2i = _chunk_cache_order[0]
		_chunk_cache_order.remove_at(0)
		_chunk_cache.erase(evict)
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
	if weather_mode != "auto":
		current_weather = weather_dict_for_preset(weather_mode, lat_deg)
		return
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(unix_utc)
	var hour_idx: int = clampi(int(dt.get("hour", 12)), 0, 23)
	if not use_fixture:
		var http: RateLimitedHttp = RateLimitedHttp.new()
		http.max_retries = 1
		var date_str: String = "%04d-%02d-%02d" % [int(dt.get("year", 2026)), int(dt.get("month", 4)), int(dt.get("day", 12))]
		var is_hist: bool = unix_utc < (int(Time.get_unix_time_from_system()) - 86400)
		var url: String = OpenMeteoClient.build_url(lat_deg, geo_proj.anchor_lon if geo_proj != null else DEFAULT_LON, date_str, date_str, is_hist)
		var resp: Dictionary = http.fetch_sync(url, HTTPClient.METHOD_GET, "", PackedStringArray(), 6000)
		if bool(resp.get("ok", false)):
			var body_text: String = (resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
			if not body_text.is_empty():
				current_weather = OpenMeteoClient.parse_hourly_json(body_text, hour_idx)
				return

	var w_path: String = BUNDLED_WEATHER_PATH if FileAccess.file_exists(BUNDLED_WEATHER_PATH) else FIXTURE_WEATHER_PATH
	if use_fixture and FileAccess.file_exists(w_path):
		var json_text: String = FileAccess.get_file_as_string(w_path)
		current_weather = OpenMeteoClient.parse_hourly_json(json_text, hour_idx)
		return
	current_weather = OpenMeteoClient.offline_default(lat_deg)


func _load_dem_fixture(use_fixture: bool) -> void:
	_fixture_dem_img = _decode_dem_fixture_image() if use_fixture else null


static func _decode_dem_fixture_image() -> Image:
	for dem_path: String in [BUNDLED_DEM_PATH, FIXTURE_DEM_PATH]:
		if ResourceLoader.exists(dem_path):
			var tex: Texture2D = load(dem_path) as Texture2D
			if tex != null:
				var img: Image = tex.get_image()
				if img != null:
					if img.is_compressed():
						img.decompress()
					return img
		if FileAccess.file_exists(dem_path):
			var png_bytes: PackedByteArray = FileAccess.get_file_as_bytes(dem_path)
			var decoded: Image = TerrariumDemClient.decode_png_buffer(png_bytes)
			if decoded != null:
				return decoded
	return null


func _load_osm_fixture(use_fixture: bool) -> void:
	_fixture_buildings.clear()
	_fixture_roads.clear()
	current_pois.clear()
	if not use_fixture or geo_proj == null:
		return
	var res: Dictionary = _parse_osm_fixture_with_proj(geo_proj)
	_fixture_buildings.assign(res.get("buildings", []) as Array)
	_fixture_roads.assign(res.get("roads", []) as Array)
	current_pois.assign(res.get("pois", []) as Array)


static func _parse_osm_fixture_with_proj(p_proj: GeoProjection) -> Dictionary:
	var out_b: Array[Dictionary] = []
	var out_r: Array[Dictionary] = []
	var out_p: Array[Dictionary] = []
	if p_proj == null:
		return {"buildings": out_b, "roads": out_r, "pois": out_p}

	var osm_path: String = BUNDLED_OVERPASS_PATH if FileAccess.file_exists(BUNDLED_OVERPASS_PATH) else FIXTURE_OVERPASS_PATH
	if not FileAccess.file_exists(osm_path):
		return {"buildings": out_b, "roads": out_r, "pois": out_p}

	var json_text: String = FileAccess.get_file_as_string(osm_path)
	var parsed: Dictionary = OverpassClient.parse_overpass_json(json_text, p_proj, Vector2i.ZERO)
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
		out_b.append(b)

	for r_v: Variant in raw_roads:
		var r: Dictionary = (r_v as Dictionary).duplicate()
		var pts: PackedVector2Array = r.get("points_enu", PackedVector2Array()) as PackedVector2Array
		var local_pts: PackedVector2Array = PackedVector2Array()
		local_pts.resize(pts.size())
		for i: int in range(pts.size()):
			local_pts[i] = pts[i] + offset
		r["points_enu"] = local_pts
		out_r.append(r)

	for p_v: Variant in raw_pois:
		var p: Dictionary = (p_v as Dictionary).duplicate()
		var pos: Vector3 = p.get("pos_enu", Vector3.ZERO) as Vector3
		p["pos_enu"] = pos + Vector3(offset.x, 0.0, offset.y)
		out_p.append(p)

	return {"buildings": out_b, "roads": out_r, "pois": out_p}


func _bucket_elements_into_chunks(
	raw_b: Array,
	raw_r: Array,
	shift: Vector2,
	out_b: Dictionary,
	out_r: Dictionary,
	raw_parks: Array = [],
	raw_water: Array = [],
	out_parks: Dictionary = {},
	out_water: Dictionary = {}
) -> void:
	for b_v: Variant in raw_b:
		var b: Dictionary = (b_v as Dictionary).duplicate()
		var fp: PackedVector2Array = b.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
		if fp.is_empty():
			continue
		var centroid: Vector2 = Vector2.ZERO
		for p: Vector2 in fp:
			centroid += p + shift
		centroid /= float(fp.size())
		var cx: int = floori(centroid.x / GeoProjection.CHUNK_SIZE_M)
		var cz: int = floori(centroid.y / GeoProjection.CHUNK_SIZE_M)
		var key: Vector2i = Vector2i(cx, cz)
		var chunk_origin: Vector2 = Vector2(float(cx) * GeoProjection.CHUNK_SIZE_M, float(cz) * GeoProjection.CHUNK_SIZE_M)
		var local_fp: PackedVector2Array = PackedVector2Array()
		local_fp.resize(fp.size())
		for i: int in range(fp.size()):
			local_fp[i] = (fp[i] + shift) - chunk_origin
		b["footprint_enu"] = local_fp
		if not out_b.has(key):
			out_b[key] = []
		(out_b[key] as Array).append(b)

	for r_v: Variant in raw_r:
		var r_orig: Dictionary = r_v as Dictionary
		var pts: PackedVector2Array = r_orig.get("points_enu", PackedVector2Array()) as PackedVector2Array
		if pts.size() < 2:
			continue
		var rmin: Vector2 = Vector2(INF, INF)
		var rmax: Vector2 = Vector2(-INF, -INF)
		for p: Vector2 in pts:
			var wp: Vector2 = p + shift
			rmin = rmin.min(wp)
			rmax = rmax.max(wp)
		var min_cx: int = floori((rmin.x - 12.0) / GeoProjection.CHUNK_SIZE_M)
		var max_cx: int = floori((rmax.x + 12.0) / GeoProjection.CHUNK_SIZE_M)
		var min_cz: int = floori((rmin.y - 12.0) / GeoProjection.CHUNK_SIZE_M)
		var max_cz: int = floori((rmax.y + 12.0) / GeoProjection.CHUNK_SIZE_M)
		for cz: int in range(min_cz, max_cz + 1):
			for cx: int in range(min_cx, max_cx + 1):
				var key: Vector2i = Vector2i(cx, cz)
				var chunk_origin: Vector2 = Vector2(float(cx) * GeoProjection.CHUNK_SIZE_M, float(cz) * GeoProjection.CHUNK_SIZE_M)
				var local_pts: PackedVector2Array = PackedVector2Array()
				local_pts.resize(pts.size())
				for i: int in range(pts.size()):
					local_pts[i] = (pts[i] + shift) - chunk_origin
				var r_copy: Dictionary = r_orig.duplicate()
				r_copy["points_enu"] = local_pts
				if not out_r.has(key):
					out_r[key] = []
				(out_r[key] as Array).append(r_copy)

	for pk_v: Variant in raw_parks:
		var pk: Dictionary = pk_v as Dictionary
		var fp: PackedVector2Array = pk.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
		if fp.size() < 3:
			continue
		var pmin: Vector2 = Vector2(INF, INF)
		var pmax: Vector2 = Vector2(-INF, -INF)
		for p: Vector2 in fp:
			var sp: Vector2 = p + shift
			pmin = pmin.min(sp)
			pmax = pmax.max(sp)
		var min_cx: int = floori(pmin.x / GeoProjection.CHUNK_SIZE_M)
		var max_cx: int = floori(pmax.x / GeoProjection.CHUNK_SIZE_M)
		var min_cz: int = floori(pmin.y / GeoProjection.CHUNK_SIZE_M)
		var max_cz: int = floori(pmax.y / GeoProjection.CHUNK_SIZE_M)
		for cz: int in range(min_cz, max_cz + 1):
			for cx: int in range(min_cx, max_cx + 1):
				var key: Vector2i = Vector2i(cx, cz)
				var chunk_origin: Vector2 = Vector2(float(cx) * GeoProjection.CHUNK_SIZE_M, float(cz) * GeoProjection.CHUNK_SIZE_M)
				var pk_copy: Dictionary = pk.duplicate()
				var local_fp: PackedVector2Array = PackedVector2Array()
				local_fp.resize(fp.size())
				for i: int in range(fp.size()):
					local_fp[i] = (fp[i] + shift) - chunk_origin
				pk_copy["footprint_enu"] = local_fp
				if not out_parks.has(key):
					out_parks[key] = []
				(out_parks[key] as Array).append(pk_copy)

	for wt_v: Variant in raw_water:
		var wt: Dictionary = wt_v as Dictionary
		var fp: PackedVector2Array = wt.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
		if fp.size() < 3:
			continue
		var wmin: Vector2 = Vector2(INF, INF)
		var wmax: Vector2 = Vector2(-INF, -INF)
		for p: Vector2 in fp:
			var sp: Vector2 = p + shift
			wmin = wmin.min(sp)
			wmax = wmax.max(sp)
		var min_cx: int = floori(wmin.x / GeoProjection.CHUNK_SIZE_M)
		var max_cx: int = floori(wmax.x / GeoProjection.CHUNK_SIZE_M)
		var min_cz: int = floori(wmin.y / GeoProjection.CHUNK_SIZE_M)
		var max_cz: int = floori(wmax.y / GeoProjection.CHUNK_SIZE_M)
		for cz: int in range(min_cz, max_cz + 1):
			for cx: int in range(min_cx, max_cx + 1):
				var key: Vector2i = Vector2i(cx, cz)
				var chunk_origin: Vector2 = Vector2(float(cx) * GeoProjection.CHUNK_SIZE_M, float(cz) * GeoProjection.CHUNK_SIZE_M)
				var wt_copy: Dictionary = wt.duplicate()
				var local_fp: PackedVector2Array = PackedVector2Array()
				local_fp.resize(fp.size())
				for i: int in range(fp.size()):
					local_fp[i] = (fp[i] + shift) - chunk_origin
				wt_copy["footprint_enu"] = local_fp
				if not out_water.has(key):
					out_water[key] = []
				(out_water[key] as Array).append(wt_copy)


func _generate_procedural_district(reg_id: String) -> void:
	var new_b: Dictionary = {}
	var new_r: Dictionary = {}
	_build_procedural_district_into(reg_id, new_b, new_r)
	_cache_mutex.lock()
	_chunk_buildings = new_b
	_chunk_roads = new_r
	_cache_mutex.unlock()


func _build_procedural_district_into(
	reg_id: String,
	out_b: Dictionary,
	out_r: Dictionary,
	skip_origin: bool = false,
	avenue_x: float = 100.0,
	avenue_z: float = 100.0,
	is_paris: bool = false,
	resolved_street: String = ""
) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(reg_id)

	var roof_choices: PackedStringArray = PackedStringArray(["flat", "gabled", "hipped"])
	var material_choices: PackedStringArray = PackedStringArray(["brick", "plaster", "concrete", "stone"])
	var street_names_ew: PackedStringArray = PackedStringArray(["Rue de Rivoli", "Avenue Victoria", "Rue Saint-Antoine", "Boulevard Morland"]) if is_paris else PackedStringArray(["Central Boulevard", "Market Street", "Station Road", "Park Avenue"])
	var street_names_ns: PackedStringArray = PackedStringArray(["Rue Saint-Martin", "Boulevard Sébastopol", "Rue du Temple", "Rue de Turenne"]) if is_paris else PackedStringArray(["Main Avenue", "Cross Avenue", "Harbor Street", "Civic Way"])
	var stone_tones: PackedStringArray = PackedStringArray(["#c8beae", "#b7a38e", "#d4cab8", "#a89886", "#9f8772"])
	var b_id: int = 90000
	var r_id: int = 80000

	for cz: int in range(-2, 3):
		for cx: int in range(-2, 3):
			var key: Vector2i = Vector2i(cx, cz)
			if skip_origin and key == Vector2i.ZERO:
				continue
			var roads: Array[Dictionary] = []
			var buildings: Array[Dictionary] = []

			var ew_name: String = street_names_ew[absi(cz) % street_names_ew.size()]
			if not is_paris and not resolved_street.is_empty() and key == Vector2i.ZERO:
				ew_name = resolved_street
			var ns_name: String = street_names_ns[absi(cx) % street_names_ns.size()]
			roads.append({
				"id": r_id,
				"name": ew_name,
				"points_enu": PackedVector2Array([Vector2(0.0, avenue_z), Vector2(200.0, avenue_z)]),
				"highway": "secondary",
				"lanes": 2,
				"oneway": false,
				"width_m": 8.4,
			})
			r_id += 1
			roads.append({
				"id": r_id,
				"name": ns_name,
				"points_enu": PackedVector2Array([Vector2(avenue_x, 0.0), Vector2(avenue_x, 200.0)]),
				"highway": "residential",
				"lanes": 2,
				"oneway": false,
				"width_m": 7.0,
			})
			r_id += 1

			var x_left: float = maxf(16.0, avenue_x - 62.0)
			var x_right: float = minf(138.0, avenue_x + 16.0)
			var z_top: float = maxf(16.0, avenue_z - 58.0)
			var z_bot: float = minf(142.0, avenue_z + 16.0)
			var quadrants: Array[Rect2] = [
				Rect2(x_left, z_top, maxf(24.0, (avenue_x - 16.0) - x_left), maxf(24.0, (avenue_z - 16.0) - z_top)),
				Rect2(x_right, z_top, maxf(24.0, 184.0 - x_right), maxf(24.0, (avenue_z - 16.0) - z_top)),
				Rect2(x_left, z_bot, maxf(24.0, (avenue_x - 16.0) - x_left), maxf(24.0, 184.0 - z_bot)),
				Rect2(x_right, z_bot, maxf(24.0, 184.0 - x_right), maxf(24.0, 184.0 - z_bot)),
			]
			for q_rect: Rect2 in quadrants:
				var sub_count: int = rng.randi_range(2, 3)
				var split_horiz: bool = q_rect.size.x >= q_rect.size.y
				var slot_gap: float = 4.0
				for s_idx: int in range(sub_count):
					var sub_rect: Rect2
					if split_horiz:
						var slot_w: float = (q_rect.size.x - slot_gap * float(sub_count - 1)) / float(sub_count)
						sub_rect = Rect2(q_rect.position.x + float(s_idx) * (slot_w + slot_gap), q_rect.position.y, maxf(10.0, slot_w), q_rect.size.y)
					else:
						var slot_h: float = (q_rect.size.y - slot_gap * float(sub_count - 1)) / float(sub_count)
						sub_rect = Rect2(q_rect.position.x, q_rect.position.y + float(s_idx) * (slot_h + slot_gap), q_rect.size.x, maxf(10.0, slot_h))

					var bw: float = clampf(sub_rect.size.x * rng.randf_range(0.76, 0.96), 8.0, sub_rect.size.x)
					var bd: float = clampf(sub_rect.size.y * rng.randf_range(0.74, 0.96), 8.0, sub_rect.size.y)
					var qx: float = sub_rect.position.x + rng.randf_range(0.0, maxf(0.0, sub_rect.size.x - bw))
					var qz: float = sub_rect.position.y + rng.randf_range(0.0, maxf(0.0, sub_rect.size.y - bd))
					var levels: int = rng.randi_range(2, 8)
					var roof: String = roof_choices[rng.randi_range(0, roof_choices.size() - 1)]
					var mat: String = material_choices[rng.randi_range(0, material_choices.size() - 1)]
					var is_shop: bool = (s_idx == 0 and rng.randf() < 0.65) or rng.randf() < 0.35
					var col_hex: String = stone_tones[rng.randi_range(0, stone_tones.size() - 1)]
					var fp: PackedVector2Array = PackedVector2Array([
						Vector2(qx, qz),
						Vector2(qx + bw, qz),
						Vector2(qx + bw, qz + bd),
						Vector2(qx, qz + bd),
					])
					buildings.append({
						"id": b_id,
						"name": "",
						"addr_street": ew_name,
						"addr_city": "",
						"footprint_enu": fp,
						"levels": levels,
						"height_m": float(levels) * 3.1,
						"roof_shape": roof,
						"colour": col_hex,
						"material": mat,
						"tags": {"shop": "convenience"} if is_shop else {"building": "apartments"},
					})
					b_id += 1

			out_r[key] = roads
			out_b[key] = buildings


func _find_safe_doorstep_xz() -> Vector2:
	_cache_mutex.lock()
	var b0: Array = _chunk_buildings.get(Vector2i.ZERO, []) as Array
	var r0: Array = _chunk_roads.get(Vector2i.ZERO, []) as Array
	_cache_mutex.unlock()
	return _find_safe_doorstep_xz_from(b0, r0)


func _find_safe_doorstep_xz_from(buildings: Array, roads: Array, preferred_xz: Vector2 = Vector2(100.0, 100.0)) -> Vector2:
	var candidate: Vector2 = Vector2(96.3, 106.0)
	var best_dist_sq: float = INF
	for r_v: Variant in roads:
		var r_dict: Dictionary = r_v as Dictionary
		var pts: PackedVector2Array = r_dict.get("points_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in pts:
			var clamped: Vector2 = Vector2(clampf(p.x, 16.0, 184.0), clampf(p.y, 16.0, 184.0))
			var d2: float = clamped.distance_squared_to(preferred_xz)
			if d2 < best_dist_sq:
				best_dist_sq = d2
				candidate = clamped + Vector2(0.0, 6.0)

	for offset_v: Vector2 in [Vector2.ZERO, Vector2(0.0, -6.0), Vector2(4.0, 0.0), Vector2(-4.0, 0.0), Vector2(0.0, 8.0), Vector2(8.0, 0.0)]:
		var probe: Vector2 = Vector2(clampf(candidate.x + offset_v.x, 12.0, 188.0), clampf(candidate.y + offset_v.y, 12.0, 188.0))
		if not _is_inside_any_building_list(probe, buildings):
			return probe
	return preferred_xz


func _is_inside_any_building_list(pt: Vector2, buildings: Array) -> bool:
	for b_v: Variant in buildings:
		var b: Dictionary = b_v as Dictionary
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


func get_offline_adana_map_vectors() -> Dictionary:
	if _regional_pack != null:
		return _regional_pack.extract_offline_map_vectors()
	return {}


func get_live_location_context(local_pos: Vector3, origin_offset: Vector2i = Vector2i.ZERO) -> Dictionary:
	if _gps_ref_proj == null:
		_gps_ref_proj = GeoProjection.new(current_lat_deg, current_lon_deg, 0.0)
	var rel_enu: Vector3 = Vector3(local_pos.x - 100.0, local_pos.y, local_pos.z - 100.0)
	var gps: Dictionary
	if _use_regional_pack and _regional_pack != null:
		var wx: float = local_pos.x + float(origin_offset.x + _regional_spawn_chunk.x) * GeoProjection.CHUNK_SIZE_M
		var wz: float = local_pos.z + float(origin_offset.y + _regional_spawn_chunk.y) * GeoProjection.CHUNK_SIZE_M
		gps = _regional_pack.adana_world_to_wgs84(wx, wz)
	else:
		gps = _gps_ref_proj.enu_to_wgs84(rel_enu, origin_offset)
	var lat: float = float(gps.get("lat", current_lat_deg))
	var lon: float = float(gps.get("lon", current_lon_deg))

	var c: Vector2i = GeoProjection.enu_to_chunk(local_pos, origin_offset)
	var abs_x: float = local_pos.x + float(origin_offset.x) * GeoProjection.CHUNK_SIZE_M
	var abs_z: float = local_pos.z + float(origin_offset.y) * GeoProjection.CHUNK_SIZE_M
	var pt_chunk: Vector2 = Vector2(
		abs_x - float(c.x) * GeoProjection.CHUNK_SIZE_M,
		abs_z - float(c.y) * GeoProjection.CHUNK_SIZE_M
	)

	var best_street: String = ""
	var best_dist: float = 34.0
	_cache_mutex.lock()
	var r_list: Array = _chunk_roads.get(c, []) as Array
	if r_list.is_empty() and c == Vector2i.ZERO:
		r_list = _fixture_roads
	for r_v: Variant in r_list:
		if not (r_v is Dictionary):
			continue
		var rd: Dictionary = r_v as Dictionary
		var rname: String = str(rd.get("name", "")).strip_edges()
		if rname.is_empty():
			continue
		var pts: PackedVector2Array = rd.get("points_enu", rd.get("points", PackedVector2Array())) as PackedVector2Array
		for i: int in range(pts.size() - 1):
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[i + 1]
			var ab: Vector2 = b - a
			var l2: float = ab.length_squared()
			if l2 < 1e-4:
				continue
			var t: float = clampf((pt_chunk - a).dot(ab) / l2, 0.0, 1.0)
			var d: float = pt_chunk.distance_to(a + ab * t)
			if d < best_dist:
				best_dist = d
				best_street = rname
	if best_street.is_empty():
		best_dist = 140.0
		for dz: int in [-1, 0, 1]:
			for dx: int in [-1, 0, 1]:
				var nc: Vector2i = c + Vector2i(dx, dz)
				var nr_list: Array = _chunk_roads.get(nc, []) as Array
				if nr_list.is_empty() and nc == Vector2i.ZERO:
					nr_list = _fixture_roads
				if nr_list.is_empty():
					continue
				var pt_nc: Vector2 = pt_chunk - Vector2(float(dx) * GeoProjection.CHUNK_SIZE_M, float(dz) * GeoProjection.CHUNK_SIZE_M)
				for r_v: Variant in nr_list:
					if not (r_v is Dictionary):
						continue
					var rd: Dictionary = r_v as Dictionary
					var rname: String = str(rd.get("name", "")).strip_edges()
					if rname.is_empty():
						continue
					var pts: PackedVector2Array = rd.get("points_enu", rd.get("points", PackedVector2Array())) as PackedVector2Array
					for i: int in range(pts.size() - 1):
						var a: Vector2 = pts[i]
						var b: Vector2 = pts[i + 1]
						var ab: Vector2 = b - a
						var l2: float = ab.length_squared()
						if l2 < 1e-4:
							continue
						var t: float = clampf((pt_nc - a).dot(ab) / l2, 0.0, 1.0)
						var d: float = pt_nc.distance_to(a + ab * t)
						if d < best_dist:
							best_dist = d
							best_street = rname
	_cache_mutex.unlock()

	if best_street.is_empty():
		if not _fallback_street_name.is_empty():
			best_street = _fallback_street_name
		elif not current_place_name.is_empty():
			best_street = current_place_name

	var near_poi: String = ""
	var best_poi_d: float = 48.0
	var pt_world: Vector2 = Vector2(abs_x, abs_z)
	for p_v: Variant in current_pois:
		if not (p_v is Dictionary):
			continue
		var pd: Dictionary = p_v as Dictionary
		var pname: String = str(pd.get("name", "")).strip_edges()
		if pname.is_empty():
			continue
		var ppos: Vector3 = pd.get("pos_enu", Vector3.ZERO) as Vector3
		var d_poi: float = pt_world.distance_to(Vector2(ppos.x, ppos.z))
		if d_poi < best_poi_d:
			best_poi_d = d_poi
			near_poi = pname

	var tz_hours: int = clampi(roundi(lon / 15.0), -12, 12)
	var local_unix: int = target_unix_utc + tz_hours * 3600
	return {
		"lat": lat,
		"lon": lon,
		"place": current_place_name,
		"street": best_street,
		"near_poi": near_poi,
		"tz_hours": tz_hours,
		"local_unix": local_unix,
	}


static func _chunk_bounds_to_blocks(c: Vector2i) -> Array[Vector2i]:
	var x0: float = float(c.x) * 200.0 + 10.0
	var z0: float = float(c.y) * 200.0 + 10.0
	var x1: float = float(c.x) * 200.0 + 190.0
	var z1: float = float(c.y) * 200.0 + 190.0
	var bx0: int = floori((x0 + 100.0) / 400.0)
	var bz0: int = floori((z0 + 100.0) / 400.0)
	var bx1: int = floori((x1 + 100.0) / 400.0)
	var bz1: int = floori((z1 + 100.0) / 400.0)
	var out: Array[Vector2i] = []
	for bz: int in range(bz0, bz1 + 1):
		for bx: int in range(bx0, bx1 + 1):
			var b: Vector2i = Vector2i(bx, bz)
			if not out.has(b):
				out.append(b)
	return out


func request_stream_around_chunk(center_chunk: Vector2i) -> void:
	if _use_regional_pack or not is_live_osm or offline_mode or use_ci_fixture or geo_proj == null:
		return
	var missing: Array[Vector2i] = []
	_cache_mutex.lock()
	for dz: int in [-1, 0, 1]:
		for dx: int in [-1, 0, 1]:
			var c: Vector2i = center_chunk + Vector2i(dx, dz)
			var blocks: Array[Vector2i] = _chunk_bounds_to_blocks(c)
			for b: Vector2i in blocks:
				if not _fetched_osm_blocks.has(b) and not _pending_osm_blocks.has(b) and not missing.has(b):
					missing.append(b)
					if missing.size() >= 2:
						break
			if missing.size() >= 2:
				break
		if missing.size() >= 2:
			break
	for b: Vector2i in missing:
		_pending_osm_blocks[b] = true
	var gen: int = _load_generation
	var proj: GeoProjection = geo_proj
	var lat0: float = current_lat_deg
	var lon0: float = current_lon_deg
	_cache_mutex.unlock()

	for b: Vector2i in missing:
		WorkerThreadPool.add_task(_worker_stream_osm_block.bind(b, gen, proj, lat0, lon0))


func _worker_stream_osm_block(b: Vector2i, gen: int, proj: GeoProjection, lat0: float, lon0: float) -> void:
	var min_x: float = float(b.x) * 400.0 - 100.0 - 20.0
	var max_x: float = float(b.x) * 400.0 + 300.0 + 20.0
	var min_z: float = float(b.y) * 400.0 - 100.0 - 20.0
	var max_z: float = float(b.y) * 400.0 + 300.0 + 20.0

	var sw: Dictionary = proj.enu_to_wgs84(Vector3(min_x - 100.0, 0.0, max_z - 100.0))
	var ne: Dictionary = proj.enu_to_wgs84(Vector3(max_x - 100.0, 0.0, min_z - 100.0))
	var south: float = float(sw.get("lat", lat0))
	var west: float = float(sw.get("lon", lon0))
	var north: float = float(ne.get("lat", lat0))
	var east: float = float(ne.get("lon", lon0))

	var http: RateLimitedHttp = RateLimitedHttp.new()
	http.min_interval_ms = 1200

	var osm_cache_dir: String = XdgPaths.get_cache_dir().path_join("raw_osm")
	var cache_path: String = osm_cache_dir.path_join("stream_%.4f_%.4f_%d_%d.json" % [lat0, lon0, b.x, b.y])
	var osm_text: String = ""
	var osm_ok: bool = false
	if FileAccess.file_exists(cache_path):
		osm_text = FileAccess.get_file_as_string(cache_path)
		if osm_text.strip_edges().begins_with("{"):
			var chk_cached: Variant = JSON.parse_string(osm_text)
			if chk_cached is Dictionary and (chk_cached as Dictionary).has("elements"):
				osm_ok = true
			else:
				osm_text = ""
		else:
			osm_text = ""
	if not osm_ok:
		var query: String = OverpassClient.build_bbox_query(south, west, north, east)
		var osm_headers: PackedStringArray = PackedStringArray(["Content-Type: application/x-www-form-urlencoded"])
		var osm_body: String = "data=" + query.uri_encode()
		var endpoints: PackedStringArray = PackedStringArray([
			"https://overpass-api.de/api/interpreter",
			"https://overpass.kumi.systems/api/interpreter",
			"https://overpass.openstreetmap.fr/api/interpreter",
		])
		for ep: String in endpoints:
			var resp: Dictionary = http.fetch_sync(ep, HTTPClient.METHOD_POST, osm_body, osm_headers, 15000)
			if bool(resp.get("ok", false)):
				var candidate: String = (resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
				if candidate.strip_edges().begins_with("{"):
					var parsed_chk: Variant = JSON.parse_string(candidate)
					if parsed_chk is Dictionary and (parsed_chk as Dictionary).has("elements"):
						osm_text = candidate
						osm_ok = true
						DirAccess.make_dir_recursive_absolute(osm_cache_dir)
						var f: FileAccess = FileAccess.open(cache_path, FileAccess.WRITE)
						if f != null:
							f.store_string(osm_text)
							f.close()
						break

	var new_dem_tiles: Dictionary = {}
	var raw_dem_dir: String = XdgPaths.get_cache_dir().path_join("raw_dem")
	var s_nw: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(north, west, TerrariumDemClient.TILE_ZOOM)
	var s_se: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(south, east, TerrariumDemClient.TILE_ZOOM)
	var tx_min: int = floori(minf(s_nw[0], s_se[0]))
	var tx_max: int = floori(maxf(s_nw[0], s_se[0]))
	var ty_min: int = floori(minf(s_nw[1], s_se[1]))
	var ty_max: int = floori(maxf(s_nw[1], s_se[1]))
	for ty: int in range(ty_min, ty_max + 1):
		for tx: int in range(tx_min, tx_max + 1):
			var tkey: Vector2i = Vector2i(tx, ty)
			_cache_mutex.lock()
			var has_tile: bool = _dem_tiles.has(tkey)
			_cache_mutex.unlock()
			if has_tile:
				continue
			var dem_cache_path: String = raw_dem_dir.path_join("15_%d_%d.png" % [tx, ty])
			var dem_bytes: PackedByteArray = PackedByteArray()
			if FileAccess.file_exists(dem_cache_path):
				dem_bytes = FileAccess.get_file_as_bytes(dem_cache_path)
			else:
				var dem_url: String = TerrariumDemClient.TILE_URL_TEMPLATE % [tx, ty]
				var dresp: Dictionary = http.fetch_sync(dem_url, HTTPClient.METHOD_GET, "", PackedStringArray(), 8000)
				if bool(dresp.get("ok", false)):
					dem_bytes = dresp.get("body", PackedByteArray()) as PackedByteArray
					if not dem_bytes.is_empty():
						DirAccess.make_dir_recursive_absolute(raw_dem_dir)
						var df: FileAccess = FileAccess.open(dem_cache_path, FileAccess.WRITE)
						if df != null:
							df.store_buffer(dem_bytes)
							df.close()
			if not dem_bytes.is_empty():
				var img: Image = TerrariumDemClient.decode_png_buffer(dem_bytes)
				if img != null:
					new_dem_tiles[tkey] = img

	var out_b: Dictionary = {}
	var out_r: Dictionary = {}
	var out_parks: Dictionary = {}
	var out_water: Dictionary = {}
	var new_pois: Array[Dictionary] = []
	if osm_ok and not osm_text.is_empty():
		var parsed: Dictionary = OverpassClient.parse_overpass_json(osm_text, proj, Vector2i.ZERO)
		var raw_b: Array = parsed.get("buildings", []) as Array
		var raw_r: Array = parsed.get("roads", []) as Array
		var raw_pk: Array = parsed.get("parks", []) as Array
		var raw_wt: Array = parsed.get("water_polys", []) as Array
		var raw_p: Array = parsed.get("pois", []) as Array
		_bucket_elements_into_chunks(raw_b, raw_r, Vector2(100.0, 100.0), out_b, out_r, raw_pk, raw_wt, out_parks, out_water)
		for pv: Variant in raw_p:
			if pv is Dictionary:
				var pd: Dictionary = (pv as Dictionary).duplicate()
				var pos: Vector3 = pd.get("pos_enu", Vector3.ZERO) as Vector3
				pd["pos_enu"] = pos + Vector3(100.0, 0.0, 100.0)
				new_pois.append(pd)

	_on_stream_block_ready.call_deferred({
		"block": b,
		"gen": gen,
		"buildings": out_b,
		"roads": out_r,
		"parks": out_parks,
		"water": out_water,
		"pois": new_pois,
		"dem_tiles": new_dem_tiles,
	})


func _on_stream_block_ready(payload: Dictionary) -> void:
	var b: Vector2i = payload.get("block", Vector2i.ZERO) as Vector2i
	if int(payload.get("gen", -1)) != _load_generation:
		return

	var affected_map: Dictionary = {}
	_cache_mutex.lock()
	_pending_osm_blocks.erase(b)
	_fetched_osm_blocks[b] = true

	var new_dem: Dictionary = payload.get("dem_tiles", {}) as Dictionary
	for tkey: Variant in new_dem.keys():
		if not _dem_tiles.has(tkey):
			_dem_tiles[tkey] = new_dem[tkey]

	var b_in: Dictionary = payload.get("buildings", {}) as Dictionary
	for ck: Variant in b_in.keys():
		affected_map[ck] = true
		if not _chunk_buildings.has(ck):
			_chunk_buildings[ck] = []
		var dst: Array = _chunk_buildings[ck] as Array
		var existing_ids: Dictionary = {}
		for item: Variant in dst:
			if item is Dictionary:
				existing_ids[(item as Dictionary).get("id", -1)] = true
		for item: Variant in (b_in[ck] as Array):
			if item is Dictionary:
				var eid: Variant = (item as Dictionary).get("id", -1)
				if not existing_ids.has(eid):
					existing_ids[eid] = true
					dst.append(item)

	var r_in: Dictionary = payload.get("roads", {}) as Dictionary
	for ck: Variant in r_in.keys():
		affected_map[ck] = true
		if not _chunk_roads.has(ck):
			_chunk_roads[ck] = []
		var dst_r: Array = _chunk_roads[ck] as Array
		var existing_r_ids: Dictionary = {}
		for item: Variant in dst_r:
			if item is Dictionary:
				existing_r_ids[(item as Dictionary).get("id", -1)] = true
		for item: Variant in (r_in[ck] as Array):
			if item is Dictionary:
				var eid_r: Variant = (item as Dictionary).get("id", -1)
				if not existing_r_ids.has(eid_r):
					existing_r_ids[eid_r] = true
					dst_r.append(item)

	var pk_in: Dictionary = payload.get("parks", {}) as Dictionary
	for ck: Variant in pk_in.keys():
		affected_map[ck] = true
		if not _chunk_parks.has(ck):
			_chunk_parks[ck] = []
		var dst_pk: Array = _chunk_parks[ck] as Array
		var existing_pk_ids: Dictionary = {}
		for item: Variant in dst_pk:
			if item is Dictionary:
				existing_pk_ids[(item as Dictionary).get("id", -1)] = true
		for item: Variant in (pk_in[ck] as Array):
			if item is Dictionary:
				var eid_pk: Variant = (item as Dictionary).get("id", -1)
				if not existing_pk_ids.has(eid_pk):
					existing_pk_ids[eid_pk] = true
					dst_pk.append(item)

	var wt_in: Dictionary = payload.get("water", {}) as Dictionary
	for ck: Variant in wt_in.keys():
		affected_map[ck] = true
		if not _chunk_water.has(ck):
			_chunk_water[ck] = []
		var dst_wt: Array = _chunk_water[ck] as Array
		var existing_wt_ids: Dictionary = {}
		for item: Variant in dst_wt:
			if item is Dictionary:
				existing_wt_ids[(item as Dictionary).get("id", -1)] = true
		for item: Variant in (wt_in[ck] as Array):
			if item is Dictionary:
				var eid_wt: Variant = (item as Dictionary).get("id", -1)
				if not existing_wt_ids.has(eid_wt):
					existing_wt_ids[eid_wt] = true
					dst_wt.append(item)

	for ck: Variant in affected_map.keys():
		_chunk_cache.erase(ck)
		if ck is Vector2i:
			_chunk_cache_order.erase(ck as Vector2i)
	_cache_mutex.unlock()

	var existing_poi_ids: Dictionary = {}
	for p_v: Variant in current_pois:
		if p_v is Dictionary:
			existing_poi_ids[(p_v as Dictionary).get("id", -1)] = true
	var new_pois: Array = payload.get("pois", []) as Array
	for p_v: Variant in new_pois:
		if p_v is Dictionary:
			var pid: Variant = (p_v as Dictionary).get("id", -1)
			if not existing_poi_ids.has(pid):
				existing_poi_ids[pid] = true
				current_pois.append(p_v as Dictionary)

	var affected_chunks: Array = affected_map.keys()
	if not affected_chunks.is_empty():
		chunks_streamed.emit(affected_chunks)


func get_nearby_interactables(local_pos: Vector3, origin_offset: Vector2i = Vector2i.ZERO, radius_m: float = 16.0) -> Array[Dictionary]:
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(target_unix_utc)
	var wd: int = (int(dt.get("weekday", 0)) + 6) % 7
	var min_of_day: int = int(dt.get("hour", 12)) * 60 + int(dt.get("minute", 0))
	var off_xz: Vector3 = Vector3(float(origin_offset.x) * 200.0, 0.0, float(origin_offset.y) * 200.0)
	var out: Array[Dictionary] = []
	for p_v: Variant in current_pois:
		if not (p_v is Dictionary):
			continue
		var pd: Dictionary = p_v as Dictionary
		var pos_enu: Vector3 = pd.get("pos_enu", Vector3.ZERO) as Vector3
		var pos_local: Vector3 = pos_enu - off_xz
		var dist_m: float = Vector2(local_pos.x, local_pos.z).distance_to(Vector2(pos_local.x, pos_local.z))
		if dist_m > radius_m:
			continue
		var oh: String = str(pd.get("opening_hours", ""))
		var eval_state: int = OpeningHoursParser.evaluate(oh, wd, min_of_day, false)
		var open_state: String = "open"
		if eval_state == OpeningHoursParser.OpenState.CLOSING_SOON:
			open_state = "closing_soon"
		elif eval_state == OpeningHoursParser.OpenState.CLOSED:
			open_state = "closed"
		elif eval_state == OpeningHoursParser.OpenState.UNKNOWN:
			open_state = "unknown"
		var is_open: bool = eval_state != OpeningHoursParser.OpenState.CLOSED
		out.append({
			"id": pd.get("id", 0),
			"name": str(pd.get("name", "")),
			"poi_type": str(pd.get("poi_type", pd.get("amenity", "poi"))),
			"pos_local": pos_local,
			"dist_m": dist_m,
			"open_state": open_state,
			"is_open": is_open,
			"opening_hours": oh,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("dist_m", 0.0)) < float(b.get("dist_m", 0.0)))
	return out


func get_minimap_snapshot(local_pos: Vector3, origin_offset: Vector2i = Vector2i.ZERO, radius_m: float = 110.0) -> Dictionary:
	var player_abs_xz: Vector2 = Vector2(
		local_pos.x + float(origin_offset.x) * 200.0,
		local_pos.z + float(origin_offset.y) * 200.0
	)
	var center_cx: int = floori(player_abs_xz.x / 200.0)
	var center_cz: int = floori(player_abs_xz.y / 200.0)
	var r_sq: float = radius_m * radius_m

	var roads_out: Array[Dictionary] = []
	var buildings_out: Array[Dictionary] = []
	var parks_out: Array[Dictionary] = []
	var water_out: Array[Dictionary] = []
	var pois_out: Array[Dictionary] = []

	_cache_mutex.lock()
	for dz: int in [-1, 0, 1]:
		for dx: int in [-1, 0, 1]:
			var ck: Vector2i = Vector2i(center_cx + dx, center_cz + dz)
			var c_origin: Vector2 = Vector2(float(ck.x) * 200.0, float(ck.y) * 200.0)

			for r_v: Variant in (_chunk_roads.get(ck, []) as Array):
				if r_v is Dictionary:
					var rd: Dictionary = r_v as Dictionary
					var pts: PackedVector2Array = rd.get("points_enu", PackedVector2Array()) as PackedVector2Array
					if pts.size() >= 2:
						var rel: PackedVector2Array = PackedVector2Array()
						rel.resize(pts.size())
						for i: int in range(pts.size()):
							rel[i] = (pts[i] + c_origin) - player_abs_xz
						roads_out.append({"pts": rel, "width": float(rd.get("width_m", 4.0))})

			for b_v: Variant in (_chunk_buildings.get(ck, []) as Array):
				if b_v is Dictionary:
					var bd: Dictionary = b_v as Dictionary
					var fp: PackedVector2Array = bd.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
					if fp.size() >= 3:
						var rel_b: PackedVector2Array = PackedVector2Array()
						rel_b.resize(fp.size())
						for i: int in range(fp.size()):
							rel_b[i] = (fp[i] + c_origin) - player_abs_xz
						buildings_out.append({"pts": rel_b})

			for pk_v: Variant in (_chunk_parks.get(ck, []) as Array):
				if pk_v is Dictionary:
					var pkd: Dictionary = pk_v as Dictionary
					var fp_pk: PackedVector2Array = pkd.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
					if fp_pk.size() >= 3:
						var rel_pk: PackedVector2Array = PackedVector2Array()
						rel_pk.resize(fp_pk.size())
						for i: int in range(fp_pk.size()):
							rel_pk[i] = (fp_pk[i] + c_origin) - player_abs_xz
						parks_out.append({"pts": rel_pk})

			for wt_v: Variant in (_chunk_water.get(ck, []) as Array):
				if wt_v is Dictionary:
					var wtd: Dictionary = wt_v as Dictionary
					var fp_wt: PackedVector2Array = wtd.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
					if fp_wt.size() >= 3:
						var rel_wt: PackedVector2Array = PackedVector2Array()
						rel_wt.resize(fp_wt.size())
						for i: int in range(fp_wt.size()):
							rel_wt[i] = (fp_wt[i] + c_origin) - player_abs_xz
						water_out.append({"pts": rel_wt})
	_cache_mutex.unlock()

	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(target_unix_utc)
	var wd: int = (int(dt.get("weekday", 0)) + 6) % 7
	var min_of_day: int = int(dt.get("hour", 12)) * 60 + int(dt.get("minute", 0))
	for p_v: Variant in current_pois:
		if not (p_v is Dictionary):
			continue
		var pd: Dictionary = p_v as Dictionary
		var ppos: Vector3 = pd.get("pos_enu", Vector3.ZERO) as Vector3
		var rel_p: Vector2 = Vector2(ppos.x, ppos.z) - player_abs_xz
		if rel_p.length_squared() <= r_sq:
			var oh: String = str(pd.get("opening_hours", ""))
			var eval_state: int = OpeningHoursParser.evaluate(oh, wd, min_of_day, false)
			var is_open: bool = eval_state != OpeningHoursParser.OpenState.CLOSED
			pois_out.append({
				"pos": rel_p,
				"is_open": is_open,
				"name": str(pd.get("name", "")),
				"type": str(pd.get("poi_type", pd.get("amenity", "poi"))),
			})

	return {
		"roads": roads_out,
		"buildings": buildings_out,
		"parks": parks_out,
		"water": water_out,
		"pois": pois_out,
	}


func get_regional_pack_reader() -> RegionalPackReader:
	return _regional_pack if ensure_regional_pack_loaded() else null


func local_pos_to_pack_xz(local_pos: Vector3, origin_offset: Vector2i = Vector2i.ZERO) -> Vector2:
	return Vector2(local_pos.x, local_pos.z) + Vector2(
		float(_regional_spawn_chunk.x + origin_offset.x),
		float(_regional_spawn_chunk.y + origin_offset.y)
	) * GeoProjection.CHUNK_SIZE_M


func latlon_to_local_xz(lat: float, lon: float, origin_offset: Vector2i = Vector2i.ZERO) -> Vector2:
	if _use_regional_pack and _regional_pack != null and _regional_pack.is_loaded():
		var wp: Vector2 = _regional_pack.wgs84_to_adana_world(lat, lon)
		return wp - Vector2(
			float(_regional_spawn_chunk.x + origin_offset.x),
			float(_regional_spawn_chunk.y + origin_offset.y)
		) * GeoProjection.CHUNK_SIZE_M
	elif geo_proj != null:
		var p: Vector3 = geo_proj.wgs84_to_enu(lat, lon, 0.0, origin_offset)
		return Vector2(p.x, p.z)
	return Vector2.ZERO


func get_navigation_rel_data(
	pack_world_pts: PackedVector2Array,
	dest_lat: float,
	dest_lon: float,
	player_pos: Vector3,
	origin_offset: Vector2i = Vector2i.ZERO
) -> Dictionary:
	var dest_local_xz: Vector2 = latlon_to_local_xz(dest_lat, dest_lon, origin_offset)
	var player_xz: Vector2 = Vector2(player_pos.x, player_pos.z)
	var nav_target: Vector2 = dest_local_xz - player_xz
	var rel_pts: PackedVector2Array = PackedVector2Array()
	if _use_regional_pack and not pack_world_pts.is_empty():
		var shift: Vector2 = Vector2(
			float(_regional_spawn_chunk.x + origin_offset.x),
			float(_regional_spawn_chunk.y + origin_offset.y)
		) * GeoProjection.CHUNK_SIZE_M + player_xz
		rel_pts.resize(pack_world_pts.size())
		for i: int in range(pack_world_pts.size()):
			rel_pts[i] = pack_world_pts[i] - shift
	else:
		rel_pts.append(Vector2.ZERO)
		rel_pts.append(nav_target)
	return {
		"route": rel_pts,
		"nav_target": nav_target,
		"dest_local_xz": dest_local_xz,
	}
