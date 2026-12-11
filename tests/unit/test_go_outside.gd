extends GdUnitTestSuite


func test_configure_location_and_doorstep() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(
		GoOutsideController.DEFAULT_LAT,
		GoOutsideController.DEFAULT_LON,
		GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
		true,
		true
	)

	assert_object(ctrl.geo_proj).is_not_null()
	assert_object(ctrl.feature_registry).is_not_null()
	assert_bool(ctrl.current_astro.has("sun_elevation_deg")).is_true()
	assert_bool(ctrl.current_weather.has("temperature_c")).is_true()
	assert_bool(is_finite(ctrl.doorstep_local_pos.x) and is_finite(ctrl.doorstep_local_pos.y) and is_finite(ctrl.doorstep_local_pos.z)).is_true()
	assert_float(absf(ctrl.doorstep_local_pos.y)).is_less(5.0)

	ctrl.free()


func test_provide_chunk_data_origin() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(
		GoOutsideController.DEFAULT_LAT,
		GoOutsideController.DEFAULT_LON,
		GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
		true,
		true
	)

	var data: Dictionary = ctrl.provide_chunk_data(Vector2i.ZERO)
	var heights: PackedFloat32Array = data.get("heights", PackedFloat32Array()) as PackedFloat32Array
	var buildings: Array = data.get("buildings", []) as Array
	var roads: Array = data.get("roads", []) as Array

	assert_int(heights.size()).is_equal(1089)
	assert_int(buildings.size()).is_equal(6)
	assert_int(roads.size()).is_equal(3)

	for b_v: Variant in buildings:
		var b: Dictionary = b_v as Dictionary
		var fp: PackedVector2Array = b.get("footprint_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in fp:
			assert_float(p.x).is_between(0.0, 200.0)
			assert_float(p.y).is_between(0.0, 200.0)

	for r_v: Variant in roads:
		var r: Dictionary = r_v as Dictionary
		var pts: PackedVector2Array = r.get("points_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in pts:
			assert_float(p.x).is_between(0.0, 200.0)
			assert_float(p.y).is_between(0.0, 200.0)

	var neighbor: Dictionary = ctrl.provide_chunk_data(Vector2i(1, 0))
	var nh: PackedFloat32Array = neighbor.get("heights", PackedFloat32Array()) as PackedFloat32Array
	assert_int(nh.size()).is_equal(1089)
	assert_float(absf(heights[16 * 33 + 32] - nh[16 * 33 + 0])).is_less(0.25)

	ctrl.free()


func test_custom_coordinate_procedural_fallback_is_populated() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(35.6762, 139.6503, 1718452800, true, false)
	var data: Dictionary = ctrl.provide_chunk_data(Vector2i.ZERO)
	var buildings: Array = data.get("buildings", []) as Array
	var roads: Array = data.get("roads", []) as Array
	assert_int(buildings.size()).is_greater(0)
	assert_int(roads.size()).is_greater(0)
	ctrl.free()


func test_time_and_weather_override() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(
		GoOutsideController.DEFAULT_LAT,
		GoOutsideController.DEFAULT_LON,
		GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
		true,
		true
	)

	ctrl.set_time_and_weather_override(1718492400, {"wetness": 0.85})
	assert_float(float(ctrl.current_astro.get("night_factor", 0.0))).is_greater(0.5)
	assert_float(float(ctrl.current_weather.get("wetness", 0.0))).is_equal_approx(0.85, 0.001)

	ctrl.free()


func test_non_paris_coordinate_never_returns_paris_names() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(37.0000, 35.3213, 1718452800, true, false)

	var ctx: Dictionary = ctrl.get_live_location_context(ctrl.doorstep_local_pos)
	var street: String = str(ctx.get("street", ""))
	var place: String = str(ctx.get("place", ""))

	assert_bool(street.contains("Rue de Rivoli")).is_false()
	assert_bool(place.contains("Châtelet · Paris")).is_false()
	assert_bool(street.is_empty()).is_false()

	ctrl.free()


func test_road_clipping_and_minimap_snapshot() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(
		GoOutsideController.DEFAULT_LAT,
		GoOutsideController.DEFAULT_LON,
		GoOutsideController.DEFAULT_FIXTURE_UNIX_UTC,
		true,
		true
	)

	var snap: Dictionary = ctrl.get_minimap_snapshot(ctrl.doorstep_local_pos)
	assert_bool(snap.has("roads")).is_true()
	assert_bool(snap.has("buildings")).is_true()
	assert_bool(snap.has("pois")).is_true()

	# Multi-chunk road clipping keeps all road points within [0, 200] per chunk
	var c0: Dictionary = ctrl.provide_chunk_data(Vector2i.ZERO)
	var c1: Dictionary = ctrl.provide_chunk_data(Vector2i(1, 0))
	for r_v: Variant in (c0.get("roads", []) as Array):
		var pts: PackedVector2Array = (r_v as Dictionary).get("points_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in pts:
			assert_float(p.x).is_between(0.0, 200.0)
			assert_float(p.y).is_between(0.0, 200.0)
	for r_v: Variant in (c1.get("roads", []) as Array):
		var pts: PackedVector2Array = (r_v as Dictionary).get("points_enu", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in pts:
			assert_float(p.x).is_between(0.0, 200.0)
			assert_float(p.y).is_between(0.0, 200.0)

	ctrl.free()


func test_live_failure_does_not_generate_fake_grid() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl._apply_loaded_location({
		"gen": ctrl._load_generation,
		"is_live": false,
		"is_error": true,
		"buildings": {},
		"roads": {},
		"parks": {},
		"water": {},
		"pois": [],
	})

	assert_bool(ctrl.is_live_osm).is_false()
	assert_bool(ctrl._chunk_roads.is_empty()).is_true()
	assert_bool(ctrl.current_place_name.contains("Procedural District")).is_false()

	ctrl.free()


func test_load_adana_offline_populates_state_cleanly() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.load_adana_offline(GoOutsideController.ADANA_LAT, GoOutsideController.ADANA_LON, 1718452800, false)

	assert_object(ctrl.geo_proj).is_not_null()
	assert_object(ctrl.feature_registry).is_not_null()
	assert_bool(ctrl.is_live_osm).is_false()
	assert_bool(ctrl.current_place_name.contains("Adana")).is_true()

	var data: Dictionary = ctrl.provide_chunk_data(Vector2i.ZERO)
	assert_int((data.get("buildings", []) as Array).size()).is_greater(0)
	assert_int((data.get("roads", []) as Array).size()).is_greater(0)

	ctrl.free()


func test_set_time_utc_and_hud_defaults() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	ctrl.configure_location(36.9914, 35.3308, 1718452800, true, false)

	var lat_before: float = ctrl.current_lat_deg
	var lon_before: float = ctrl.current_lon_deg
	var new_unix: int = 1718492400

	ctrl.set_time_utc(new_unix)

	assert_int(ctrl.target_unix_utc).is_equal(new_unix)
	assert_float(ctrl.current_lat_deg).is_equal_approx(lat_before, 0.0001)
	assert_float(ctrl.current_lon_deg).is_equal_approx(lon_before, 0.0001)
	assert_bool(ctrl.current_astro.has("sun_elevation_deg")).is_true()
	assert_float(float(ctrl.current_astro.get("night_factor", 0.0))).is_greater(0.5)

	ctrl.free()

	var hud: GoOutsideHud = GoOutsideHud.new()
	assert_float(hud.default_lat).is_equal_approx(36.9914, 0.0001)
	assert_float(hud.default_lon).is_equal_approx(35.3308, 0.0001)
	assert_bool(hud.has_signal("time_changed_requested")).is_true()

	hud.free()


func test_adana_wgs84_roundtrip_and_offline_map_vectors() -> void:
	var reader: RegionalPackReader = RegionalPackReader.new()
	var districts: Array = [
		[36.9914, 35.3308], # Seyhan / Taskopru
		[37.0420, 35.2850], # Cukurova
		[37.0015, 35.3580], # Yuregir
		[37.0260, 35.3890], # Saricam
		[36.7740, 35.3740], # Karatas
		[37.0200, 35.8100], # Ceyhan
		[37.4500, 35.8100], # Kozan
		[37.2600, 35.0600], # Karaisali
	]
	for d_v: Variant in districts:
		var d: Array = d_v as Array
		var lat: float = float(d[0])
		var lon: float = float(d[1])
		var w: Vector2 = reader.wgs84_to_adana_world(lat, lon)
		var back: Dictionary = reader.adana_world_to_wgs84(w.x, w.y)
		assert_float(absf(float(back.get("lat", 0.0)) - lat)).is_less(0.0001)
		assert_float(absf(float(back.get("lon", 0.0)) - lon)).is_less(0.0001)

	if reader.load_pack():
		var vecs: Dictionary = reader.extract_offline_map_vectors()
		var roads: Array = vecs.get("roads", []) as Array
		var water: Array = vecs.get("water", []) as Array
		var parks: Array = vecs.get("parks", []) as Array
		assert_int(roads.size()).is_greater(0)
		assert_int(water.size()).is_greater(0)
		assert_int(parks.size()).is_greater(0)


func test_go_outside_live_location_context_taskopru_and_cukurova() -> void:
	var coords: Array = [
		[36.9860, 35.3350], # Taskopru
		[37.0420, 35.2850], # Cukurova
	]
	for c_v: Variant in coords:
		var c: Array = c_v as Array
		var lat: float = float(c[0])
		var lon: float = float(c[1])
		var ctrl: GoOutsideController = GoOutsideController.new()
		ctrl.configure_location(lat, lon, 1718452800, true, false)
		var ctx: Dictionary = ctrl.get_live_location_context(ctrl.doorstep_local_pos)
		assert_float(absf(float(ctx.get("lat", 0.0)) - lat)).is_less_equal(0.002)
		assert_float(absf(float(ctx.get("lon", 0.0)) - lon)).is_less_equal(0.002)
		assert_float(absf(ctrl.current_lat_deg - lat)).is_less_equal(0.002)
		assert_float(absf(ctrl.current_lon_deg - lon)).is_less_equal(0.002)
		ctrl.free()


func test_weather_presets_default_sunny_and_chunk_cache_cap() -> void:
	var ctrl: GoOutsideController = GoOutsideController.new()
	assert_str(ctrl.weather_mode).is_equal("sunny")
	ctrl.configure_location(36.9914, 35.3308, 1718452800, true, false)
	assert_float(float(ctrl.current_weather.get("rain_intensity", 1.0))).is_equal_approx(0.0, 0.001)

	ctrl.set_weather_preset("rain")
	assert_str(ctrl.weather_mode).is_equal("rain")
	assert_float(float(ctrl.current_weather.get("rain_intensity", 0.0))).is_greater(0.5)

	ctrl.set_weather_preset("fog")
	assert_float(float(ctrl.current_weather.get("visibility_m", 10000.0))).is_less(500.0)

	ctrl.set_weather_preset("overcast")
	assert_float(float(ctrl.current_weather.get("cloud_cover", 0.0))).is_greater(0.7)

	ctrl.set_weather_preset("sunny")
	assert_float(float(ctrl.current_weather.get("cloud_cover", 1.0))).is_less(0.2)

	ctrl.set_weather_preset("auto")
	assert_str(ctrl.weather_mode).is_equal("auto")

	# Populate > MAX_CHUNK_CACHE synthetic chunks and verify LRU eviction
	for i: int in range(GoOutsideController.MAX_CHUNK_CACHE + 12):
		ctrl.provide_chunk_data(Vector2i(1000 + i, 0))
	assert_int(ctrl._chunk_cache.size()).is_less_equal(GoOutsideController.MAX_CHUNK_CACHE)

	ctrl.shutdown()
	ctrl.free()


func test_go_outside_hud_weather_signal_and_zero_orphans() -> void:
	var hud: GoOutsideHud = GoOutsideHud.new()
	hud._ready()
	assert_bool(hud.has_signal(&"weather_preset_requested")).is_true()
	hud.set_weather_mode_ui("rain")
	if hud._weather_select != null:
		assert_int(hud._weather_select.selected).is_equal(3)
	hud.free()


func test_offline_map_vectors_span_multiple_chunks() -> void:
	var reader: RegionalPackReader = RegionalPackReader.new()
	if not reader.load_pack():
		return
	var vecs: Dictionary = reader.extract_offline_map_vectors()
	var roads: Array = vecs.get("roads", []) as Array
	assert_int(roads.size()).is_greater(0)
	var min_lat: float = 999.0
	var max_lat: float = -999.0
	var min_lon: float = 999.0
	var max_lon: float = -999.0
	for rv: Variant in roads:
		if not (rv is Dictionary):
			continue
		var pts: PackedVector2Array = (rv as Dictionary).get("pts", PackedVector2Array()) as PackedVector2Array
		for p: Vector2 in pts:
			min_lat = minf(min_lat, p.x)
			max_lat = maxf(max_lat, p.x)
			min_lon = minf(min_lon, p.y)
			max_lon = maxf(max_lon, p.y)
	assert_float(max_lat - min_lat).is_greater(0.02)
	assert_float(max_lon - min_lon).is_greater(0.02)


func test_go_outside_hud_radio_signal_and_status_ui_zero_orphans() -> void:
	var hud: GoOutsideHud = GoOutsideHud.new()
	hud._ready()
	assert_bool(hud.has_signal(&"radio_station_selected")).is_true()
	hud.set_radio_status_ui(1, "Barış Radyo · Test")
	if hud._radio_select != null:
		assert_int(hud._radio_select.selected).is_equal(1)
	if hud._radio_rds_label != null:
		assert_str(hud._radio_rds_label.text).is_equal("♪ Barış Radyo · Test")
	hud.free()


func test_regional_pack_reader_extract_offline_map_vectors_buildings_schema() -> void:
	var reader: RegionalPackReader = RegionalPackReader.new()
	# Unloaded schema check
	var empty_vecs: Dictionary = reader.extract_offline_map_vectors()
	assert_bool(empty_vecs.has("buildings")).is_true()
	assert_bool(empty_vecs.get("buildings") is Array).is_true()
	assert_bool(empty_vecs.has("roads")).is_true()
	assert_bool(empty_vecs.has("water")).is_true()
	assert_bool(empty_vecs.has("parks")).is_true()
	assert_bool(empty_vecs.has("districts")).is_true()

	if reader.load_pack():
		var vecs: Dictionary = reader.extract_offline_map_vectors()
		assert_bool(vecs.has("buildings")).is_true()
		var buildings: Array = vecs.get("buildings", []) as Array
		assert_int(buildings.size()).is_greater(0)
		assert_int(buildings.size()).is_less_equal(6500)


func test_minimap_widget_size_and_no_police_zero_orphans() -> void:
	assert_float(MinimapWidget.MAP_SIZE_PX).is_greater_equal(200.0)
	assert_float(MinimapWidget.MAP_SIZE_PX).is_equal_approx(216.0, 0.01)
	assert_float(MinimapWidget.MAP_SCALE).is_equal_approx(0.86, 0.01)

	var mm: MinimapWidget = MinimapWidget.new()
	mm.update_snapshot({
		"player_xz": Vector2.ZERO,
		"parks": [],
		"water": [],
		"buildings": [],
		"roads": [],
		"pois": [],
		"cars": [],
		"services": [],
	}, 0.0)
	var batch: Dictionary = mm.build_batched_canvas_data()
	assert_bool(batch.has("points")).is_true()
	assert_bool(batch.has("colors")).is_true()
	assert_bool(batch.has("indices")).is_true()
	assert_int((batch["indices"] as PackedInt32Array).size()).is_greater(0)
	mm.free()


func test_osm_world_map_clip_and_adana_vectors_zero_orphans() -> void:
	var clip_rect: Rect2 = Rect2(0.0, 0.0, 100.0, 100.0)
	# Empty / degenerate poly returns empty
	assert_int(OsmWorldMapWidget._clip_poly_to_rect(PackedVector2Array(), clip_rect).size()).is_equal(0)
	assert_int(OsmWorldMapWidget._clip_poly_to_rect(PackedVector2Array([Vector2(10.0, 10.0), Vector2(20.0, 20.0)]), clip_rect).size()).is_equal(0)
	# Fully outside poly returns empty
	var outside: PackedVector2Array = PackedVector2Array([Vector2(200.0, 200.0), Vector2(250.0, 200.0), Vector2(250.0, 250.0)])
	assert_int(OsmWorldMapWidget._clip_poly_to_rect(outside, clip_rect).size()).is_equal(0)
	# Overlapping quad clips cleanly into bounds
	var overlap: PackedVector2Array = PackedVector2Array([
		Vector2(-20.0, 20.0), Vector2(50.0, 20.0), Vector2(50.0, 120.0), Vector2(-20.0, 120.0)
	])
	var clipped: PackedVector2Array = OsmWorldMapWidget._clip_poly_to_rect(overlap, clip_rect)
	assert_int(clipped.size()).is_greater_equal(3)
	for p: Vector2 in clipped:
		assert_float(p.x).is_between(0.0, 100.0)
		assert_float(p.y).is_between(0.0, 100.0)

	var map_w: OsmWorldMapWidget = OsmWorldMapWidget.new()
	map_w.set_adana_vectors({
		"roads": [
			{"pts": PackedVector2Array([Vector2(36.990, 35.330), Vector2(36.992, 35.332)]), "cls": "primary"},
		],
		"buildings": [
			PackedVector2Array([Vector2(36.991, 35.330), Vector2(36.9915, 35.330), Vector2(36.9915, 35.3305), Vector2(36.991, 35.3305)]),
		],
	})
	assert_int(map_w._adana_roads.size()).is_equal(1)
	assert_int(map_w._adana_buildings.size()).is_equal(1)
	assert_bool(map_w._has_custom_adana_vectors).is_true()
	map_w.free()


func test_regional_pack_superblocks_and_routing_segments() -> void:
	var reader: RegionalPackReader = RegionalPackReader.new()
	var ok: bool = reader.load_pack()
	assert_bool(ok).is_true()
	assert_bool(reader.is_loaded()).is_true()

	var bounds: Array[Dictionary] = reader.get_map_superblock_bounds()
	assert_int(bounds.size()).is_greater(0)

	var first_sb: Vector2i = bounds[0].get("sb", Vector2i.ZERO)
	var detail: Dictionary = reader.get_map_superblock_detail(first_sb)
	assert_bool(detail is Dictionary).is_true()
	assert_bool(detail.has("roads") or detail.has("buildings") or detail.has("water")).is_true()

	var segs: Array[Dictionary] = reader.extract_offline_routing_segments()
	assert_int(segs.size()).is_greater(0)


func test_osm_world_map_navigation_and_axis_bbox_zero_orphans() -> void:
	var map_w: OsmWorldMapWidget = OsmWorldMapWidget.new()
	var vertical_pts: PackedVector2Array = PackedVector2Array([
		Vector2(35.330, 36.990),
		Vector2(35.330, 36.995),
	])
	var bbox: Rect2 = map_w._pts_bbox(vertical_pts)
	assert_bool(bbox.size.x > 0.0 and bbox.size.y > 0.0).is_true()

	var route_pts: PackedVector2Array = PackedVector2Array([
		Vector2(36.990, 35.330),
		Vector2(36.992, 35.332),
		Vector2(36.994, 35.334),
	])
	map_w.set_navigation_route(route_pts, 36.994, 35.334, "Seyhan", 450.0)
	map_w.set_player_location(36.99, 35.33, 0.7)
	map_w.clear_navigation_route()
	map_w.free()

	var mm: MinimapWidget = MinimapWidget.new()
	mm.set_snapshot({
		"player_pos": Vector2(0.0, 0.0),
		"player_yaw": 0.0,
		"route": PackedVector2Array([Vector2(0.0, 0.0), Vector2(30.0, 40.0)]),
		"nav_target": Vector2(30.0, 40.0),
	})
	var data: Dictionary = mm.build_batched_canvas_data()
	assert_bool(data is Dictionary).is_true()
	mm.free()


func test_go_outside_hud_nitro_bar_and_nav_status_zero_orphans() -> void:
	var hud: GoOutsideHud = GoOutsideHud.new()
	hud.set_vehicle_hud(true, "Sedan", 110.0, "Barış Radyo", 65.0, true)
	hud.set_navigation_status(true, "GPS · 450m")
	hud.clear_navigation_route()
	hud.free()
