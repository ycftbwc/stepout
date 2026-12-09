class_name ChunkCache
extends RefCounted

const MAGIC: int = 0x4B484347 # "GCHK" little-endian
const VERSION: int = 1
const HEADER_SIZE: int = 64
const ANCHOR_EPSILON: float = 1e-6

const FLAG_HAS_DEM: int = 1 << 0
const FLAG_HAS_OSM: int = 1 << 1
const FLAG_PROCEDURAL_FILLER: int = 1 << 2

const DEFAULT_MAX_BYTES: int = 536870912 # 512 MB
const DEFAULT_TARGET_BYTES: int = 469762048 # 448 MB

static var _crc_table: PackedInt64Array = PackedInt64Array()
static var _crc_mutex: Mutex = Mutex.new()


static func _ensure_crc_table() -> void:
	if not _crc_table.is_empty():
		return
	_crc_mutex.lock()
	if _crc_table.is_empty():
		var table: PackedInt64Array = PackedInt64Array()
		table.resize(256)
		for i: int in range(256):
			var c: int = i
			for _bit: int in range(8):
				if (c & 1) != 0:
					c = 0xEDB88320 ^ (c >> 1)
				else:
					c = c >> 1
			table[i] = c & 0xFFFFFFFF
		_crc_table = table
	_crc_mutex.unlock()


static func _crc32(bytes: PackedByteArray) -> int:
	_ensure_crc_table()
	var crc: int = 0xFFFFFFFF
	var n: int = bytes.size()
	for i: int in range(n):
		var b: int = bytes[i]
		crc = _crc_table[(crc ^ b) & 0xFF] ^ (crc >> 8)
	return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF


static func encode_chunk(
	header: Dictionary,
	sec0: PackedByteArray,
	sec1: PackedByteArray,
	sec2: PackedByteArray,
	sec3: PackedByteArray
) -> PackedByteArray:
	var payload: PackedByteArray = PackedByteArray()
	payload.append_array(sec0)
	payload.append_array(sec1)
	payload.append_array(sec2)
	payload.append_array(sec3)

	var payload_crc: int = _crc32(payload)
	var flags: int = int(header.get("flags", 0)) & 0xFFFF
	var anchor_lat: float = float(header.get("anchor_lat", 0.0))
	var anchor_lon: float = float(header.get("anchor_lon", 0.0))
	var cx: int = int(header.get("cx", 0))
	var cz: int = int(header.get("cz", 0))
	var created_unix: int = int(header.get("created_unix", int(Time.get_unix_time_from_system())))

	var sp: StreamPeerBuffer = StreamPeerBuffer.new()
	sp.big_endian = false
	sp.put_u32(MAGIC)
	sp.put_u16(VERSION)
	sp.put_u16(flags)
	sp.put_double(anchor_lat)
	sp.put_double(anchor_lon)
	sp.put_32(cx)
	sp.put_32(cz)
	sp.put_u64(created_unix)
	sp.put_u32(payload_crc)
	sp.put_u32(0) # reserved
	sp.put_u32(sec0.size())
	sp.put_u32(sec1.size())
	sp.put_u32(sec2.size())
	sp.put_u32(sec3.size())
	sp.put_data(payload)
	return sp.data_array


static func decode_chunk(
	bytes: PackedByteArray,
	expected_anchor_lat: float,
	expected_anchor_lon: float
) -> Dictionary:
	if bytes.size() < HEADER_SIZE:
		return {}

	var sp: StreamPeerBuffer = StreamPeerBuffer.new()
	sp.big_endian = false
	sp.data_array = bytes
	sp.seek(0)

	var magic: int = sp.get_u32()
	if magic != MAGIC:
		return {}
	var version: int = sp.get_u16()
	if version != VERSION:
		return {}
	var flags: int = sp.get_u16()
	var anchor_lat: float = sp.get_double()
	var anchor_lon: float = sp.get_double()
	if abs(anchor_lat - expected_anchor_lat) > ANCHOR_EPSILON:
		return {}
	if abs(anchor_lon - expected_anchor_lon) > ANCHOR_EPSILON:
		return {}

	var cx: int = sp.get_32()
	var cz: int = sp.get_32()
	var created_unix: int = sp.get_u64()
	var payload_crc32: int = sp.get_u32()
	var _reserved: int = sp.get_u32()
	var s0: int = sp.get_u32()
	var s1: int = sp.get_u32()
	var s2: int = sp.get_u32()
	var s3: int = sp.get_u32()

	var total_payload_size: int = s0 + s1 + s2 + s3
	if total_payload_size < 0 or HEADER_SIZE + total_payload_size != bytes.size():
		return {}

	var payload: PackedByteArray = bytes.slice(HEADER_SIZE, bytes.size())
	if _crc32(payload) != payload_crc32:
		return {}

	var off0: int = s0
	var off1: int = off0 + s1
	var off2: int = off1 + s2
	var off3: int = off2 + s3

	return {
		"version": version,
		"flags": flags,
		"anchor_lat": anchor_lat,
		"anchor_lon": anchor_lon,
		"cx": cx,
		"cz": cz,
		"created_unix": created_unix,
		"payload_crc32": payload_crc32,
		"sec0": payload.slice(0, off0),
		"sec1": payload.slice(off0, off1),
		"sec2": payload.slice(off1, off2),
		"sec3": payload.slice(off2, off3),
	}


static func serialize_heightmap(heights: PackedFloat32Array, min_y: float, max_y: float) -> PackedByteArray:
	var sp: StreamPeerBuffer = StreamPeerBuffer.new()
	sp.big_endian = false
	sp.put_float(min_y)
	sp.put_float(max_y)
	sp.put_u32(heights.size())
	if not heights.is_empty():
		sp.put_data(heights.to_byte_array())
	return sp.data_array


static func deserialize_heightmap(buf: PackedByteArray) -> Dictionary:
	if buf.size() < 12:
		return {}
	var sp: StreamPeerBuffer = StreamPeerBuffer.new()
	sp.big_endian = false
	sp.data_array = buf
	sp.seek(0)
	var min_y: float = sp.get_float()
	var max_y: float = sp.get_float()
	var count: int = sp.get_u32()
	if buf.size() != 12 + count * 4:
		return {}
	var heights: PackedFloat32Array = PackedFloat32Array()
	if count > 0:
		heights = buf.slice(12, buf.size()).to_float32_array()
	return {
		"min_y": min_y,
		"max_y": max_y,
		"heights": heights,
	}


static func write_chunk_atomic(
	cache_dir: String,
	region_id: String,
	cx: int,
	cz: int,
	blob: PackedByteArray
) -> Error:
	var region_dir: String = cache_dir.path_join(region_id)
	var mk_err: Error = DirAccess.make_dir_recursive_absolute(region_dir)
	if mk_err != OK and mk_err != ERR_ALREADY_EXISTS:
		return mk_err

	var target_path: String = region_dir.path_join("%d_%d.gchk" % [cx, cz])
	var tmp_path: String = "%s.tmp.%d.%d" % [target_path, OS.get_process_id(), OS.get_thread_caller_id()]

	var fa: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if fa == null:
		return FileAccess.get_open_error()
	fa.store_buffer(blob)
	fa.flush()
	var write_err: Error = fa.get_error()
	fa.close()
	if write_err != OK:
		DirAccess.remove_absolute(tmp_path)
		return write_err

	var ren_err: Error = DirAccess.rename_absolute(tmp_path, target_path)
	if ren_err != OK:
		DirAccess.remove_absolute(tmp_path)
		return ren_err
	return OK


static func read_chunk(
	cache_dir: String,
	region_id: String,
	cx: int,
	cz: int,
	anchor_lat: float,
	anchor_lon: float
) -> Dictionary:
	var target_path: String = cache_dir.path_join(region_id).path_join("%d_%d.gchk" % [cx, cz])
	if not FileAccess.file_exists(target_path):
		return {}

	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(target_path)
	if bytes.is_empty():
		DirAccess.remove_absolute(target_path)
		return {}

	var decoded: Dictionary = decode_chunk(bytes, anchor_lat, anchor_lon)
	if decoded.is_empty():
		DirAccess.remove_absolute(target_path)
		return {}
	return decoded


static func evict_lru(
	chunks_root: String,
	max_bytes: int = DEFAULT_MAX_BYTES,
	target_bytes: int = DEFAULT_TARGET_BYTES
) -> int:
	if not DirAccess.dir_exists_absolute(chunks_root):
		return 0

	var entries: Array[Dictionary] = []
	var total_bytes: int = _scan_gchk_files(chunks_root, entries)
	if total_bytes <= max_bytes:
		return 0

	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ma: int = int(a["mtime"])
		var mb: int = int(b["mtime"])
		if ma != mb:
			return ma < mb
		return String(a["path"]) < String(b["path"])
	)

	var deleted_count: int = 0
	for entry: Dictionary in entries:
		if total_bytes <= target_bytes:
			break
		var path: String = String(entry["path"])
		var sz: int = int(entry["size"])
		if DirAccess.remove_absolute(path) == OK:
			total_bytes -= sz
			deleted_count += 1

	return deleted_count


static func _scan_gchk_files(dir_path: String, out_entries: Array[Dictionary]) -> int:
	var da: DirAccess = DirAccess.open(dir_path)
	if da == null:
		return 0

	var total: int = 0
	da.list_dir_begin()
	while true:
		var name: String = da.get_next()
		if name.is_empty():
			break
		if name == "." or name == "..":
			continue
		var full_path: String = dir_path.path_join(name)
		if da.current_is_dir():
			total += _scan_gchk_files(full_path, out_entries)
		elif name.ends_with(".gchk"):
			var fa: FileAccess = FileAccess.open(full_path, FileAccess.READ)
			var sz: int = 0
			if fa != null:
				sz = int(fa.get_length())
				fa.close()
			var mtime: int = int(FileAccess.get_modified_time(full_path))
			out_entries.append({
				"path": full_path,
				"size": sz,
				"mtime": mtime,
			})
			total += sz
	da.list_dir_end()
	return total
