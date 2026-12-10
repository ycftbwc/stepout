extends GdUnitTestSuite

var _tmp_dir: String = ""


func before_test() -> void:
	_tmp_dir = "/tmp/stepout_dc_test_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	DirAccess.make_dir_recursive_absolute(_tmp_dir)


func after_test() -> void:
	if not _tmp_dir.is_empty() and DirAccess.dir_exists_absolute(_tmp_dir):
		var home_file: String = _tmp_dir.path_join(NominatimClient.HOME_FILENAME)
		if FileAccess.file_exists(home_file):
			DirAccess.remove_absolute(home_file)
		DirAccess.remove_absolute(_tmp_dir)
	_tmp_dir = ""


func test_osm_pbf_stream_parser_bbox_culling() -> void:
	var pbf_bytes: PackedByteArray = FileAccess.get_file_as_bytes("res://tests/fixtures/sample_micro.osm.pbf")
	assert_int(pbf_bytes.size()).is_greater(0)

	var parser: OsmPbfStreamParser = OsmPbfStreamParser.new()
	parser.open_buffer(pbf_bytes, 48.854, 2.349, 48.859, 2.356)
	var guard: int = 0
	while parser.state != OsmPbfStreamParser.PbfState.DONE and parser.state != OsmPbfStreamParser.PbfState.ERROR and guard < 64:
		parser.step(10.0)
		guard += 1

	assert_int(parser.state).is_equal(OsmPbfStreamParser.PbfState.DONE)
	assert_int(parser.kept_node_count).is_equal(4)
	assert_int(parser.culled_node_count).is_equal(2)
	assert_int(parser.node_ids.size()).is_equal(4)
	assert_int(parser.ways.size()).is_equal(2)
	assert_str(str(parser.ways[0]["tags"].get("building", ""))).is_equal("yes")


func test_terrarium_dem_client_sampling_and_fallback() -> void:
	var png_bytes: PackedByteArray = FileAccess.get_file_as_bytes("res://tests/fixtures/terrarium_15_tile.png")
	assert_int(png_bytes.size()).is_greater(0)

	var img: Image = TerrariumDemClient.decode_png_buffer(png_bytes)
	assert_object(img).is_not_null()

	var h00: float = TerrariumDemClient.sample_elevation_bilinear(img, 0.0, 0.0)
	assert_float(h00).is_equal_approx(10.0, 0.02)

	var proj: GeoProjection = GeoProjection.new(48.8566, 2.3522, 0.0)
	var lookup: Callable = func(_tx: int, _ty: int) -> Image:
		return img
	var res: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(proj, Vector2i(0, 0), lookup)
	var heights: PackedFloat32Array = res["heights"]
	assert_int(heights.size()).is_equal(1089)
	assert_bool(bool(res["has_dem"])).is_true()
	assert_float(float(res["max_y"])).is_greater(10.0)

	var null_lookup: Callable = func(_tx: int, _ty: int) -> Variant:
		return null
	var fb: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(proj, Vector2i(0, 0), null_lookup)
	var fb_heights: PackedFloat32Array = fb["heights"]
	assert_int(fb_heights.size()).is_equal(1089)
	assert_bool(bool(fb["has_dem"])).is_false()
	assert_float(fb_heights[0]).is_equal_approx(0.0, 0.001)

	# Missing neighbor DEM tile and black NODATA (0,0,0 -> -32768m) must not create vertical cliffs
	var nodata_img: Image = Image.create(16, 16, false, Image.FORMAT_RGB8)
	nodata_img.fill(Color8(128, 120, 0)) # 120m elevation
	nodata_img.set_pixel(8, 8, Color8(0, 0, 0)) # NODATA -32768m pixel
	var base_slippy: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(48.8566, 2.3522, TerrariumDemClient.TILE_ZOOM)
	var base_tx: int = int(floor(base_slippy[0]))
	var base_ty: int = int(floor(base_slippy[1]))
	var partial_lookup: Callable = func(tx: int, ty: int) -> Variant:
		return nodata_img if (tx == base_tx and ty == base_ty) else null
	var partial_res: Dictionary = TerrariumDemClient.sample_chunk_heightgrid(proj, Vector2i(0, 0), partial_lookup)
	assert_bool(bool(partial_res["has_dem"])).is_true()
	assert_float(float(partial_res["min_y"])).is_greater(50.0)
	assert_float(float(partial_res["max_y"]) - float(partial_res["min_y"])).is_less(10.0)


func test_overpass_client_parse_sample() -> void:
	var json_text: String = FileAccess.get_file_as_string("res://tests/fixtures/overpass_sample.json")
	assert_bool(json_text.is_empty()).is_false()

	var proj: GeoProjection = GeoProjection.new(48.8566, 2.3522, 0.0)
	var parsed: Dictionary = OverpassClient.parse_overpass_json(json_text, proj)
	var buildings: Array = parsed["buildings"]
	var roads: Array = parsed["roads"]
	var landuses: Array = parsed["landuses"]
	var pois: Array = parsed["pois"]

	assert_int(buildings.size()).is_equal(6)
	assert_int(roads.size()).is_equal(3)
	assert_int(landuses.size()).is_equal(1)
	assert_int(pois.size()).is_equal(2)


func test_open_meteo_client_parse_hourly_and_wetness_carryover() -> void:
	var json_text: String = FileAccess.get_file_as_string("res://tests/fixtures/open_meteo_sample.json")
	assert_bool(json_text.is_empty()).is_false()

	var clear_w: Dictionary = OpenMeteoClient.parse_hourly_json(json_text, 0)
	assert_int(int(clear_w["weather_state"])).is_equal(OpenMeteoClient.WeatherState.CLEAR)
	assert_bool(bool(clear_w["is_fallback"])).is_false()

	var fog_w: Dictionary = OpenMeteoClient.parse_hourly_json(json_text, 8)
	assert_int(int(fog_w["weather_state"])).is_equal(OpenMeteoClient.WeatherState.FOG)

	var rain_w: Dictionary = OpenMeteoClient.parse_hourly_json(json_text, 12)
	assert_int(int(rain_w["weather_state"])).is_equal(OpenMeteoClient.WeatherState.RAIN)
	assert_float(float(rain_w["wetness"])).is_greater(0.0)

	# Hour 18 is first clear hour right after rain at 17 -> lingering wetness > 0
	var after_rain_w: Dictionary = OpenMeteoClient.parse_hourly_json(json_text, 18)
	assert_int(int(after_rain_w["weather_state"])).is_equal(OpenMeteoClient.WeatherState.CLEAR)
	assert_float(float(after_rain_w["wetness"])).is_greater(0.0)


func test_rate_limited_http_offline_and_home_location_roundtrip() -> void:
	var http: RateLimitedHttp = RateLimitedHttp.new()
	http.offline_mode = true
	var resp: Dictionary = http.fetch_sync("https://overpass-api.de/api/interpreter")
	assert_bool(bool(resp["ok"])).is_false()
	assert_bool(bool(resp["offline"])).is_true()
	assert_int(int(resp["status"])).is_equal(0)

	var save_err: Error = NominatimClient.save_home_location(_tmp_dir, 48.8566, 2.3522, "Paris")
	assert_int(save_err).is_equal(OK)

	var loaded: Dictionary = NominatimClient.load_home_location(_tmp_dir)
	assert_float(float(loaded.get("lat", 0.0))).is_equal_approx(48.8566, 0.0001)
	assert_float(float(loaded.get("lon", 0.0))).is_equal_approx(2.3522, 0.0001)
	assert_str(str(loaded.get("label", ""))).is_equal("Paris")


func test_overpass_parses_parks_and_waterways() -> void:
	var synthetic_json: String = JSON.stringify({
		"elements": [
			{"type": "node", "id": 1, "lat": 48.8566, "lon": 2.3522},
			{"type": "node", "id": 2, "lat": 48.8569, "lon": 2.3522},
			{"type": "node", "id": 3, "lat": 48.8569, "lon": 2.3527},
			{"type": "node", "id": 4, "lat": 48.8566, "lon": 2.3527},
			{"type": "node", "id": 10, "lat": 48.8572, "lon": 2.3518},
			{"type": "node", "id": 11, "lat": 48.8574, "lon": 2.3529},
			{"type": "way", "id": 100, "nodes": [1, 2, 3, 4, 1], "tags": {"leisure": "park", "name": "Parc Test"}},
			{"type": "way", "id": 101, "nodes": [10, 11], "tags": {"waterway": "river", "name": "Seine Test"}}
		]
	})
	var proj: GeoProjection = GeoProjection.new(48.8566, 2.3522, 0.0)
	var parsed: Dictionary = OverpassClient.parse_overpass_json(synthetic_json, proj)
	var parks: Array = parsed.get("parks", []) as Array
	var water_polys: Array = parsed.get("water_polys", []) as Array

	assert_int(parks.size()).is_equal(1)
	assert_int(water_polys.size()).is_equal(1)
	var wp: Dictionary = water_polys[0] as Dictionary
	var fp: PackedVector2Array = wp.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
	assert_int(fp.size()).is_greater_equal(4)


func test_regional_pack_reader_adana_queries_and_dem_continuity() -> void:
	var reader: RegionalPackReader = RegionalPackReader.new()
	assert_bool(reader.load_pack("res://assets/data/adana/adana_pack.bin")).is_true()
	assert_bool(reader.is_loaded()).is_true()
	assert_bool(reader.contains_latlon(36.9914, 35.3308)).is_true()
	assert_bool(reader.contains_latlon(48.8566, 2.3522)).is_false()

	var elems: Dictionary = reader.get_chunk_elements(Vector2i(0, 0), Vector2i(0, 0))
	assert_int((elems.get("buildings", []) as Array).size()).is_greater(0)
	assert_int((elems.get("roads", []) as Array).size()).is_greater(0)
	assert_int((elems.get("pois", []) as Array).size()).is_greater(0)

	# Smooth DEM elevation continuity across chunk (0,0) right edge and chunk (1,0) left edge
	var h0: PackedFloat32Array = reader.get_chunk_heights_relative(Vector2i(0, 0), reader.anchor_elev_m)
	var h1: PackedFloat32Array = reader.get_chunk_heights_relative(Vector2i(1, 0), reader.anchor_elev_m)
	assert_int(h0.size()).is_equal(1089)
	assert_int(h1.size()).is_equal(1089)
	for iz: int in range(33):
		assert_float(h0[iz * 33 + 32]).is_equal_approx(h1[iz * 33 + 0], 0.001)


func test_non_json_429_guards_for_clients() -> void:
	var proj: GeoProjection = GeoProjection.new(36.9914, 35.3308, 0.0)
	var ov: Dictionary = OverpassClient.parse_overpass_json("<html>429 Too Many Requests</html>", proj)
	assert_int((ov.get("buildings", []) as Array).size()).is_equal(0)
	assert_int((ov.get("roads", []) as Array).size()).is_equal(0)
	assert_int((ov.get("pois", []) as Array).size()).is_equal(0)

	var nom_search: Array = NominatimClient.parse_search_json("Too Many Requests")
	assert_int(nom_search.size()).is_equal(0)
	var nom_rev: Dictionary = NominatimClient.parse_reverse_json("429 Too Many Requests")
	assert_bool(nom_rev.is_empty()).is_true()

	var meteo: Dictionary = OpenMeteoClient.parse_hourly_json("429 Too Many Requests", 0)
	assert_bool(bool(meteo.get("is_fallback", false))).is_true()
