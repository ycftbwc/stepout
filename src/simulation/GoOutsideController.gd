class_name GoOutsideController
extends Node

signal location_loading(label: String)
signal location_ready(status_text: String, is_live_osm: bool)

const DEFAULT_LAT: float = 48.8566
const DEFAULT_LON: float = 2.3522
const DEFAULT_LABEL: String = "Sample District (Offline Fixture)"
const DEFAULT_FIXTURE_UNIX_UTC: int = 1718452800 # 2024-06-15 12:00:00 UTC (Saturday noon)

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
var current_pois: Array[Dictionary] = []
var current_lat_deg: float = DEFAULT_LAT
var current_lon_deg: float = DEFAULT_LON
var current_place_name: String = "Châtelet · Paris, FR"
var _fallback_street_name: String = ""
var _gps_ref_proj: GeoProjection
var doorstep_local_pos: Vector3 = Vector3(96.3, 0.15, 106.0)
var last_status_text: String = DEFAULT_LABEL
var is_loading: bool = false

var _fixture_buildings: Array[Dictionary] = []
var _fixture_roads: Array[Dictionary] = []
var _chunk_buildings: Dictionary = {}
var _chunk_roads: Dictionary = {}
var _fixture_dem_img: Image = null
var _dem_tiles: Dictionary = {}
var _chunk_cache: Dictionary = {}
var _cache_mutex: Mutex = Mutex.new()
var _worker_thread: Thread = null
var _load_generation: int = 0
var _base_elev_offset_m: float = 0.0
var _plane_sx: float = 0.0
var _plane_sz: float = 0.0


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
	_dem_tiles.clear()
	_chunk_cache.clear()
	_base_elev_offset_m = 0.0
	_plane_sx = 0.0
	_plane_sz = 0.0
	_cache_mutex.unlock()

	current_astro = AstroSolver.solve(lat_deg, lon_deg, unix_utc)
	_load_weather(lat_deg, unix_utc, p_use_fixture or p_offline)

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
	_cache_mutex.unlock()

	origin_data = provide_chunk_data(Vector2i.ZERO)
	heights = origin_data.get("heights", PackedFloat32Array()) as PackedFloat32Array
	var spawn_xz: Vector2 = _find_safe_doorstep_xz()
	var ground_y: float = 0.0
	if heights.size() == 1089:
		ground_y = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, spawn_xz.x, spawn_xz.y, Vector3.ZERO)
	doorstep_local_pos = Vector3(spawn_xz.x, ground_y + TerrainMeshBuilder.ROAD_Y_OFFSET_M + 0.05, spawn_xz.y)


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
	var weather: Dictionary = OpenMeteoClient.offline_default(lat_deg)

	var new_buildings: Dictionary = {}
	var new_roads: Dictionary = {}
	var new_pois: Array[Dictionary] = []
	var new_dem_tiles: Dictionary = {}
	var is_live: bool = false
	var status_msg: String = ""
	var resolved_place: String = "%.4f°, %.4f°" % [lat_deg, lon_deg]
	var resolved_street: String = ""

	if not p_offline:
		var http: RateLimitedHttp = RateLimitedHttp.new()
		http.max_retries = 1

		# 1) Open-Meteo Weather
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
			if not w_text.is_empty():
				weather = OpenMeteoClient.parse_hourly_json(w_text, hour_idx)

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
		var bbox: String = "%.6f,%.6f,%.6f,%.6f" % [lat_deg - d_lat, lon_deg - d_lon, lat_deg + d_lat, lon_deg + d_lon]
		var osm_cache_key: String = "%.4f_%.4f" % [lat_deg, lon_deg]
		var osm_cache_dir: String = XdgPaths.get_cache_dir().path_join("raw_osm")
		DirAccess.make_dir_recursive_absolute(osm_cache_dir)
		var osm_cache_path: String = osm_cache_dir.path_join("area_%s.json" % osm_cache_key)
		var osm_text: String = ""
		if FileAccess.file_exists(osm_cache_path):
			osm_text = FileAccess.get_file_as_string(osm_cache_path)
		else:
			var query: String = "[out:json][timeout:14];(way[\"building\"](%s);way[\"highway\"](%s);node[\"amenity\"](%s);node[\"shop\"](%s););out body;>;out skel qt;" % [
				bbox, bbox, bbox, bbox
			]
			var osm_headers: PackedStringArray = PackedStringArray(["Content-Type: application/x-www-form-urlencoded"])
			var osm_body: String = "data=" + query.uri_encode()
			var osm_resp: Dictionary = http.fetch_sync(OverpassClient.ENDPOINT, HTTPClient.METHOD_POST, osm_body, osm_headers, 16000)
			if not bool(osm_resp.get("ok", false)) or (osm_resp.get("body", PackedByteArray()) as PackedByteArray).is_empty():
				osm_resp = http.fetch_sync("https://overpass.kumi.systems/api/interpreter", HTTPClient.METHOD_POST, osm_body, osm_headers, 16000)
			if bool(osm_resp.get("ok", false)):
				osm_text = (osm_resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
				if not osm_text.is_empty():
					var f_osm: FileAccess = FileAccess.open(osm_cache_path, FileAccess.WRITE)
					if f_osm != null:
						f_osm.store_string(osm_text)
						f_osm.close()

		if not osm_text.is_empty():
			var local_proj: GeoProjection = GeoProjection.new(lat_deg, lon_deg, 0.0)
			var parsed: Dictionary = OverpassClient.parse_overpass_json(osm_text, local_proj, Vector2i.ZERO)
			var raw_b: Array = parsed.get("buildings", []) as Array
			var raw_r: Array = parsed.get("roads", []) as Array
			var raw_p: Array = parsed.get("pois", []) as Array

			if not raw_b.is_empty() or not raw_r.is_empty():
				is_live = true
				var center_shift: Vector2 = Vector2(100.0, 100.0)
				_bucket_elements_into_chunks(raw_b, raw_r, center_shift, new_buildings, new_roads)
				for p_v: Variant in raw_p:
					var p: Dictionary = (p_v as Dictionary).duplicate()
					var pos: Vector3 = p.get("pos_enu", Vector3.ZERO) as Vector3
					p["pos_enu"] = pos + Vector3(center_shift.x, 0.0, center_shift.y)
					new_pois.append(p)
				status_msg = "Live OSM (%.4f, %.4f)" % [lat_deg, lon_deg]

		# 4) Nominatim reverse geocode (cached) so player always knows city/district/street
		DirAccess.make_dir_recursive_absolute(XdgPaths.get_cache_dir())
		var rev_cache_path: String = XdgPaths.get_cache_dir().path_join("rev_%.4f_%.4f.json" % [lat_deg, lon_deg])
		var rev_dict: Dictionary = {}
		if FileAccess.file_exists(rev_cache_path):
			var parsed_rev: Variant = JSON.parse_string(FileAccess.get_file_as_string(rev_cache_path))
			if parsed_rev is Dictionary:
				rev_dict = parsed_rev as Dictionary
		else:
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
	if not is_live:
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

	var base_offset: float = 0.0
	var psx: float = 0.0
	var psz: float = 0.0
	var heights: PackedFloat32Array = PackedFloat32Array()
	if not new_dem_tiles.is_empty():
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

	if heights.size() == 1089:
		base_offset = heights[16 * 33 + 16]
		psx = (heights[16 * 33 + 32] - heights[16 * 33 + 0]) / GeoProjection.CHUNK_SIZE_M
		psz = (heights[32 * 33 + 16] - heights[0 * 33 + 16]) / GeoProjection.CHUNK_SIZE_M
		for i: int in range(heights.size()):
			heights[i] -= base_offset
	else:
		heights.resize(1089)
		heights.fill(0.0)

	var spawn_xz: Vector2 = _find_safe_doorstep_xz_from(
		new_buildings.get(Vector2i.ZERO, []) as Array,
		new_roads.get(Vector2i.ZERO, []) as Array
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
		"dem_tiles": new_dem_tiles,
		"fix_dem": fix_dem,
		"base_offset": base_offset,
		"plane_sx": psx,
		"plane_sz": psz,
		"doorstep": doorstep,
		"status_msg": status_msg,
		"is_live": is_live,
	}
	_apply_loaded_location.call_deferred(payload)


func _apply_loaded_location(payload: Dictionary) -> void:
	if int(payload.get("gen", -1)) != _load_generation:
		return
	_cache_mutex.lock()
	geo_proj = payload.get("proj", geo_proj) as GeoProjection
	current_astro = payload.get("astro", {}) as Dictionary
	current_weather = payload.get("weather", {}) as Dictionary
	current_pois.assign(payload.get("pois", []) as Array)
	_chunk_buildings = payload.get("buildings", {}) as Dictionary
	_chunk_roads = payload.get("roads", {}) as Dictionary
	_dem_tiles = payload.get("dem_tiles", {}) as Dictionary
	_fixture_dem_img = payload.get("fix_dem", null) as Image
	_base_elev_offset_m = float(payload.get("base_offset", 0.0))
	_plane_sx = float(payload.get("plane_sx", 0.0))
	_plane_sz = float(payload.get("plane_sz", 0.0))
	_chunk_cache.clear()
	_cache_mutex.unlock()

	current_lat_deg = float(payload.get("lat", current_lat_deg))
	current_lon_deg = float(payload.get("lon", current_lon_deg))
	current_place_name = str(payload.get("place_name", "%.4f°, %.4f°" % [current_lat_deg, current_lon_deg]))
	_fallback_street_name = str(payload.get("fallback_street", ""))
	_gps_ref_proj = GeoProjection.new(current_lat_deg, current_lon_deg, 0.0)
	doorstep_local_pos = payload.get("doorstep", Vector3(96.3, 0.2, 106.0)) as Vector3
	last_status_text = str(payload.get("status_msg", DEFAULT_LABEL))
	is_loading = false
	location_ready.emit(last_status_text, bool(payload.get("is_live", false)))


func provide_chunk_data(chunk: Vector2i) -> Dictionary:
	_cache_mutex.lock()
	if _chunk_cache.has(chunk):
		var cached: Dictionary = _chunk_cache[chunk] as Dictionary
		_cache_mutex.unlock()
		return cached
	var dem_tiles_copy: Dictionary = _dem_tiles.duplicate()
	var b_list: Array = _chunk_buildings.get(chunk, []) as Array
	var r_list: Array = _chunk_roads.get(chunk, []) as Array
	var proj_ref: GeoProjection = geo_proj
	var base_off: float = _base_elev_offset_m
	var psx: float = _plane_sx
	var psz: float = _plane_sz
	var fix_dem: Image = _fixture_dem_img
	_cache_mutex.unlock()

	var heights: PackedFloat32Array = PackedFloat32Array()
	if not dem_tiles_copy.is_empty() and proj_ref != null:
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
	out_r: Dictionary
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
		var cx: int = clampi(floori(centroid.x / GeoProjection.CHUNK_SIZE_M), -1, 1)
		var cz: int = clampi(floori(centroid.y / GeoProjection.CHUNK_SIZE_M), -1, 1)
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
		var r: Dictionary = (r_v as Dictionary).duplicate()
		var pts: PackedVector2Array = r.get("points_enu", PackedVector2Array()) as PackedVector2Array
		if pts.size() < 2:
			continue
		var mid: Vector2 = pts[pts.size() / 2] + shift
		var cx: int = clampi(floori(mid.x / GeoProjection.CHUNK_SIZE_M), -1, 1)
		var cz: int = clampi(floori(mid.y / GeoProjection.CHUNK_SIZE_M), -1, 1)
		var key: Vector2i = Vector2i(cx, cz)
		var chunk_origin: Vector2 = Vector2(float(cx) * GeoProjection.CHUNK_SIZE_M, float(cz) * GeoProjection.CHUNK_SIZE_M)
		var local_pts: PackedVector2Array = PackedVector2Array()
		local_pts.resize(pts.size())
		for i: int in range(pts.size()):
			local_pts[i] = (pts[i] + shift) - chunk_origin
		r["points_enu"] = local_pts
		if not out_r.has(key):
			out_r[key] = []
		(out_r[key] as Array).append(r)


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


func _find_safe_doorstep_xz_from(buildings: Array, roads: Array) -> Vector2:
	var candidate: Vector2 = Vector2(96.3, 106.0)
	var best_dist_sq: float = INF
	for r_v: Variant in roads:
		var r_dict: Dictionary = r_v as Dictionary
		var pts: PackedVector2Array = r_dict.get("points_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in pts:
			var clamped: Vector2 = Vector2(clampf(p.x, 16.0, 184.0), clampf(p.y, 16.0, 184.0))
			var d2: float = clamped.distance_squared_to(Vector2(100.0, 100.0))
			if d2 < best_dist_sq:
				best_dist_sq = d2
				candidate = clamped + Vector2(0.0, 6.0)

	for offset_v: Vector2 in [Vector2.ZERO, Vector2(0.0, -6.0), Vector2(4.0, 0.0), Vector2(-4.0, 0.0), Vector2(0.0, 8.0), Vector2(8.0, 0.0)]:
		var probe: Vector2 = Vector2(clampf(candidate.x + offset_v.x, 12.0, 188.0), clampf(candidate.y + offset_v.y, 12.0, 188.0))
		if not _is_inside_any_building_list(probe, buildings):
			return probe
	return Vector2(100.0, 100.0)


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


func get_live_location_context(local_pos: Vector3, origin_offset: Vector2i = Vector2i.ZERO) -> Dictionary:
	if _gps_ref_proj == null:
		_gps_ref_proj = GeoProjection.new(current_lat_deg, current_lon_deg, 0.0)
	var rel_enu: Vector3 = Vector3(local_pos.x - 100.0, local_pos.y, local_pos.z - 100.0)
	var gps: Dictionary = _gps_ref_proj.enu_to_wgs84(rel_enu, origin_offset)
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
	_cache_mutex.unlock()

	if best_street.is_empty() and not _fallback_street_name.is_empty():
		best_street = _fallback_street_name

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
