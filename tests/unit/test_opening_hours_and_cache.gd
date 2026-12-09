extends GdUnitTestSuite

var _test_cache_dir: String = ""


func before_test() -> void:
	_test_cache_dir = "/tmp/stepout_test_cache_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	DirAccess.make_dir_recursive_absolute(_test_cache_dir)


func after_test() -> void:
	if not _test_cache_dir.is_empty() and DirAccess.dir_exists_absolute(_test_cache_dir):
		_remove_dir_recursive(_test_cache_dir)
	_test_cache_dir = ""


func _remove_dir_recursive(path: String) -> void:
	var da: DirAccess = DirAccess.open(path)
	if da == null:
		return
	da.list_dir_begin()
	while true:
		var name: String = da.get_next()
		if name.is_empty():
			break
		if name == "." or name == "..":
			continue
		var child: String = path.path_join(name)
		if da.current_is_dir():
			_remove_dir_recursive(child)
		else:
			DirAccess.remove_absolute(child)
	da.list_dir_end()
	DirAccess.remove_absolute(path)


func test_opening_hours_24_7_and_empty() -> void:
	assert_int(OpeningHoursParser.evaluate("", 0, 600)).is_equal(OpeningHoursParser.OpenState.UNKNOWN)
	assert_int(OpeningHoursParser.evaluate("24/7", 6, 1435)).is_equal(OpeningHoursParser.OpenState.OPEN)
	assert_int(OpeningHoursParser.evaluate("Mo-Su 00:00-24:00", 3, 1435)).is_equal(OpeningHoursParser.OpenState.OPEN)


func test_opening_hours_weekday_and_closing_soon() -> void:
	var expr: String = "Mo-Fr 09:00-18:00"
	# Monday 12:00 -> OPEN
	assert_int(OpeningHoursParser.evaluate(expr, 0, 12 * 60)).is_equal(OpeningHoursParser.OpenState.OPEN)
	# Wednesday 17:45 -> CLOSING_SOON (15 min remaining <= 30)
	assert_int(OpeningHoursParser.evaluate(expr, 2, 17 * 60 + 45)).is_equal(OpeningHoursParser.OpenState.CLOSING_SOON)
	# Friday 18:00 -> CLOSED
	assert_int(OpeningHoursParser.evaluate(expr, 4, 18 * 60)).is_equal(OpeningHoursParser.OpenState.CLOSED)
	# Saturday 12:00 -> CLOSED
	assert_int(OpeningHoursParser.evaluate(expr, 5, 12 * 60)).is_equal(OpeningHoursParser.OpenState.CLOSED)


func test_opening_hours_overnight_span() -> void:
	var expr: String = "Fr-Sa 22:00-02:00"
	# Friday 23:30 -> OPEN
	assert_int(OpeningHoursParser.evaluate(expr, 4, 23 * 60 + 30)).is_equal(OpeningHoursParser.OpenState.OPEN)
	# Saturday 01:15 -> OPEN
	assert_int(OpeningHoursParser.evaluate(expr, 5, 1 * 60 + 15)).is_equal(OpeningHoursParser.OpenState.OPEN)
	# Saturday 01:45 -> CLOSING_SOON
	assert_int(OpeningHoursParser.evaluate(expr, 5, 1 * 60 + 45)).is_equal(OpeningHoursParser.OpenState.CLOSING_SOON)
	# Saturday 02:30 -> CLOSED
	assert_int(OpeningHoursParser.evaluate(expr, 5, 2 * 60 + 30)).is_equal(OpeningHoursParser.OpenState.CLOSED)


func test_opening_hours_public_holiday_and_unknown() -> void:
	var expr: String = "Mo-Fr 09:00-17:00; PH off"
	# Monday 10:00, not a holiday -> OPEN
	assert_int(OpeningHoursParser.evaluate(expr, 0, 10 * 60, false)).is_equal(OpeningHoursParser.OpenState.OPEN)
	# Monday 10:00, public holiday -> CLOSED (last matching rule wins)
	assert_int(OpeningHoursParser.evaluate(expr, 0, 10 * 60, true)).is_equal(OpeningHoursParser.OpenState.CLOSED)
	# Unrecognized complex token -> UNKNOWN
	assert_int(OpeningHoursParser.evaluate("sunrise-sunset", 0, 10 * 60)).is_equal(OpeningHoursParser.OpenState.UNKNOWN)


func test_chunk_cache_roundtrip_and_heightmap() -> void:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(33 * 33)
	for i: int in range(heights.size()):
		heights[i] = float(i) * 0.25

	var sec0: PackedByteArray = ChunkCache.serialize_heightmap(heights, 0.0, 272.0)
	var sec1: PackedByteArray = PackedByteArray([1, 2, 3, 4])
	var sec2: PackedByteArray = PackedByteArray([10, 20, 30])
	var sec3: PackedByteArray = PackedByteArray([99])

	var header: Dictionary = {
		"flags": ChunkCache.FLAG_HAS_DEM | ChunkCache.FLAG_HAS_OSM,
		"anchor_lat": 43.75,
		"anchor_lon": -79.25,
		"cx": 3,
		"cz": -2,
		"created_unix": 1700000000,
	}

	var blob: PackedByteArray = ChunkCache.encode_chunk(header, sec0, sec1, sec2, sec3)
	var write_err: Error = ChunkCache.write_chunk_atomic(_test_cache_dir, "reg_01", 3, -2, blob)
	assert_int(write_err).is_equal(OK)

	var decoded: Dictionary = ChunkCache.read_chunk(_test_cache_dir, "reg_01", 3, -2, 43.75, -79.25)
	assert_dict(decoded).is_not_empty()
	assert_int(int(decoded["cx"])).is_equal(3)
	assert_int(int(decoded["cz"])).is_equal(-2)
	assert_bool(decoded["sec1"] == sec1).is_true()
	assert_bool(decoded["sec2"] == sec2).is_true()
	assert_bool(decoded["sec3"] == sec3).is_true()

	var hm: Dictionary = ChunkCache.deserialize_heightmap(decoded["sec0"])
	assert_dict(hm).is_not_empty()
	assert_float(float(hm["min_y"])).is_equal_approx(0.0, 1e-4)
	assert_float(float(hm["max_y"])).is_equal_approx(272.0, 1e-4)
	var out_heights: PackedFloat32Array = hm["heights"]
	assert_int(out_heights.size()).is_equal(33 * 33)
	assert_float(out_heights[100]).is_equal_approx(25.0, 1e-4)


func test_chunk_cache_crc_corruption_deletes_file() -> void:
	var sec0: PackedByteArray = ChunkCache.serialize_heightmap(PackedFloat32Array([1.0, 2.0]), 1.0, 2.0)
	var blob: PackedByteArray = ChunkCache.encode_chunk(
		{"flags": ChunkCache.FLAG_HAS_DEM, "anchor_lat": 10.0, "anchor_lon": 20.0, "cx": 0, "cz": 0},
		sec0,
		PackedByteArray([5, 6]),
		PackedByteArray(),
		PackedByteArray()
	)
	assert_int(ChunkCache.write_chunk_atomic(_test_cache_dir, "reg_crc", 0, 0, blob)).is_equal(OK)

	var file_path: String = _test_cache_dir.path_join("reg_crc").path_join("0_0.gchk")
	assert_bool(FileAccess.file_exists(file_path)).is_true()

	# Flip 1 byte in payload
	var corrupted: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
	corrupted[corrupted.size() - 1] = corrupted[corrupted.size() - 1] ^ 0xFF
	var fa: FileAccess = FileAccess.open(file_path, FileAccess.WRITE)
	fa.store_buffer(corrupted)
	fa.close()

	var res: Dictionary = ChunkCache.read_chunk(_test_cache_dir, "reg_crc", 0, 0, 10.0, 20.0)
	assert_dict(res).is_empty()
	assert_bool(FileAccess.file_exists(file_path)).is_false()


func test_chunk_cache_evict_lru() -> void:
	var payload: PackedByteArray = PackedByteArray()
	payload.resize(200)
	payload.fill(7)

	for i: int in range(4):
		var blob: PackedByteArray = ChunkCache.encode_chunk(
			{"anchor_lat": 0.0, "anchor_lon": 0.0, "cx": i, "cz": 0},
			payload,
			PackedByteArray(),
			PackedByteArray(),
			PackedByteArray()
		)
		assert_int(ChunkCache.write_chunk_atomic(_test_cache_dir, "reg_lru", i, 0, blob)).is_equal(OK)
		var p: String = _test_cache_dir.path_join("reg_lru").path_join("%d_0.gchk" % i)
		OS.execute("touch", ["-d", "@%d" % (1700000000 + i * 100), p])

	# Each file is 64 + 200 = 264 bytes; 4 files = 1056 bytes.
	# Cap max=800, target=550 -> must delete 2 oldest files (0_0 and 1_0), leaving 528 bytes.
	var deleted: int = ChunkCache.evict_lru(_test_cache_dir, 800, 550)
	assert_int(deleted).is_equal(2)

	var base: String = _test_cache_dir.path_join("reg_lru")
	assert_bool(FileAccess.file_exists(base.path_join("0_0.gchk"))).is_false()
	assert_bool(FileAccess.file_exists(base.path_join("1_0.gchk"))).is_false()
	assert_bool(FileAccess.file_exists(base.path_join("2_0.gchk"))).is_true()
	assert_bool(FileAccess.file_exists(base.path_join("3_0.gchk"))).is_true()
