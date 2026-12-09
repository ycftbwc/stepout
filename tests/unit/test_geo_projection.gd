extends GdUnitTestSuite


func test_snap_region_anchor_and_region_id() -> void:
	var anchor: Vector2 = GeoProjection.snap_region_anchor(48.18, -123.10)
	assert_float(anchor.x).is_equal_approx(48.125, 1e-6)
	assert_float(anchor.y).is_equal_approx(-123.125, 1e-6)
	assert_str(GeoProjection.region_id(anchor)).is_equal("r_+48125_-123125")

	var clamped: Vector2 = GeoProjection.snap_region_anchor(89.5, 185.0)
	assert_float(clamped.x).is_less_equal(85.25)
	assert_float(clamped.y).is_greater_equal(-180.0)
	assert_float(clamped.y).is_less(180.0)


func test_enu_sign_conventions() -> void:
	var proj := GeoProjection.new(48.8566, 2.3522, 35.0)
	var north_pos: Vector3 = proj.wgs84_to_enu(48.8666, 2.3522, 35.0)
	var east_pos: Vector3 = proj.wgs84_to_enu(48.8566, 2.3622, 35.0)
	var up_pos: Vector3 = proj.wgs84_to_enu(48.8566, 2.3522, 50.0)

	assert_float(north_pos.z).is_less(0.0)
	assert_float(absf(north_pos.x)).is_less(1e-5)
	assert_float(east_pos.x).is_greater(0.0)
	assert_float(absf(east_pos.z)).is_less(1e-5)
	assert_float(up_pos.y).is_equal_approx(15.0, 1e-5)


func test_wgs84_enu_roundtrip() -> void:
	var proj := GeoProjection.new(48.8566, 2.3522, 35.0)
	var target_lat := 48.86123
	var target_lon := 2.34105
	var target_elev := 42.75

	var enu: Vector3 = proj.wgs84_to_enu(target_lat, target_lon, target_elev)
	var back: Dictionary = proj.enu_to_wgs84(enu)
	var enu_back: Vector3 = proj.wgs84_to_enu(float(back["lat"]), float(back["lon"]), float(back["elev_m"]))

	assert_float(enu.distance_to(enu_back)).is_less(1e-4)
	assert_float(float(back["elev_m"])).is_equal_approx(target_elev, 1e-4)


func test_floating_origin_rebase_preserves_wgs84_and_chunk() -> void:
	var proj := GeoProjection.new(48.8566, 2.3522, 0.0)
	var local_pos := Vector3(2150.0, 12.0, -2050.0)
	var wgs_before: Dictionary = proj.enu_to_wgs84(local_pos, Vector2i.ZERO)
	var chunk_before: Vector2i = GeoProjection.enu_to_chunk(local_pos, Vector2i.ZERO)

	var delta: Vector2i = GeoProjection.compute_rebase_delta(local_pos)
	assert_vector(delta).is_not_equal(Vector2i.ZERO)

	var rebased_pos := Vector3(
		local_pos.x - float(delta.x) * GeoProjection.CHUNK_SIZE_M,
		local_pos.y,
		local_pos.z - float(delta.y) * GeoProjection.CHUNK_SIZE_M
	)
	var wgs_after: Dictionary = proj.enu_to_wgs84(rebased_pos, delta)
	var chunk_after: Vector2i = GeoProjection.enu_to_chunk(rebased_pos, delta)

	assert_vector(chunk_after).is_equal(chunk_before)
	assert_float(absf(float(wgs_after["lat"]) - float(wgs_before["lat"]))).is_less(1e-8)
	assert_float(absf(float(wgs_after["lon"]) - float(wgs_before["lon"]))).is_less(1e-8)
	assert_float(absf(float(wgs_after["elev_m"]) - float(wgs_before["elev_m"]))).is_less(1e-4)

	var origin_enu: Vector3 = GeoProjection.chunk_origin_enu(chunk_after, delta)
	assert_float(origin_enu.x).is_less_equal(rebased_pos.x)
	assert_float(origin_enu.z).is_less_equal(rebased_pos.z)


func test_slippy_tile_paris_z15() -> void:
	var lat := 48.8566
	var lon := 2.3522
	var zoom := 15
	var slippy: Vector2 = GeoProjection.latlon_to_slippy(lat, lon, zoom)
	var tx: int = floori(slippy.x)
	var ty: int = floori(slippy.y)
	var bounds: Dictionary = GeoProjection.slippy_to_bounds(tx, ty, zoom)

	assert_float(lat).is_greater_equal(float(bounds["south"]))
	assert_float(lat).is_less_equal(float(bounds["north"]))
	assert_float(lon).is_greater_equal(float(bounds["west"]))
	assert_float(lon).is_less_equal(float(bounds["east"]))
