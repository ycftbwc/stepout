class_name OsmPbfStreamParser
extends RefCounted

enum PbfState {
	IDLE,
	READ_BLOB_HEADER_LEN,
	READ_BLOB_HEADER,
	READ_BLOB_BODY,
	DECODE_PRIMITIVE_BLOCK,
	DONE,
	ERROR,
}

var state: int = PbfState.IDLE
var error_message: String = ""
var used_zlib_strip_fallback: bool = false

var node_ids: PackedInt64Array = PackedInt64Array()
var node_latlon: PackedVector2Array = PackedVector2Array()
var node_index_by_id: Dictionary = {}
var ways: Array[Dictionary] = []

var culled_node_count: int = 0
var kept_node_count: int = 0

var _file: FileAccess = null
var _buffer: PackedByteArray = PackedByteArray()
var _buf_pos: int = 0
var _use_file: bool = false

var _min_lat: float = -90.0
var _min_lon: float = -180.0
var _max_lat: float = 90.0
var _max_lon: float = 180.0

var _header_len: int = 0
var _blob_type: String = ""
var _blob_datasize: int = 0
var _primitive_block_bytes: PackedByteArray = PackedByteArray()


func open_buffer(
	data: PackedByteArray,
	min_lat: float,
	min_lon: float,
	max_lat: float,
	max_lon: float
) -> void:
	_reset(min_lat, min_lon, max_lat, max_lon)
	_buffer = data
	_buf_pos = 0
	_use_file = false
	state = PbfState.READ_BLOB_HEADER_LEN


func open_file(
	path: String,
	min_lat: float,
	min_lon: float,
	max_lat: float,
	max_lon: float
) -> Error:
	_reset(min_lat, min_lon, max_lat, max_lon)
	_file = FileAccess.open(path, FileAccess.READ)
	if _file == null:
		state = PbfState.ERROR
		error_message = "Failed to open PBF file: %s" % path
		return FileAccess.get_open_error()
	_use_file = true
	state = PbfState.READ_BLOB_HEADER_LEN
	return OK


func _reset(min_lat: float, min_lon: float, max_lat: float, max_lon: float) -> void:
	if _file != null:
		_file.close()
		_file = null
	_buffer = PackedByteArray()
	_buf_pos = 0
	_use_file = false
	_min_lat = min_lat
	_min_lon = min_lon
	_max_lat = max_lat
	_max_lon = max_lon
	node_ids = PackedInt64Array()
	node_latlon = PackedVector2Array()
	node_index_by_id.clear()
	ways.clear()
	culled_node_count = 0
	kept_node_count = 0
	used_zlib_strip_fallback = false
	error_message = ""
	_header_len = 0
	_blob_type = ""
	_blob_datasize = 0
	_primitive_block_bytes = PackedByteArray()
	state = PbfState.IDLE


func step(max_ms: float = 4.0) -> int:
	if state == PbfState.DONE or state == PbfState.ERROR or state == PbfState.IDLE:
		return state

	var start_usec: int = Time.get_ticks_usec()
	var budget_usec: int = int(max_ms * 1000.0)

	while state != PbfState.DONE and state != PbfState.ERROR:
		match state:
			PbfState.READ_BLOB_HEADER_LEN:
				if _bytes_remaining() < 4:
					state = PbfState.DONE
					break
				var len_bytes: PackedByteArray = _read_bytes(4)
				_header_len = (
					(int(len_bytes[0]) << 24)
					| (int(len_bytes[1]) << 16)
					| (int(len_bytes[2]) << 8)
					| int(len_bytes[3])
				)
				if _header_len <= 0 or _header_len > 65536:
					state = PbfState.ERROR
					error_message = "Invalid BlobHeader length: %d" % _header_len
					break
				state = PbfState.READ_BLOB_HEADER

			PbfState.READ_BLOB_HEADER:
				if _bytes_remaining() < _header_len:
					state = PbfState.ERROR
					error_message = "Unexpected EOF reading BlobHeader"
					break
				var hdr_bytes: PackedByteArray = _read_bytes(_header_len)
				_parse_blob_header(hdr_bytes)
				if _blob_datasize <= 0:
					state = PbfState.ERROR
					error_message = "Invalid Blob datasize: %d" % _blob_datasize
					break
				state = PbfState.READ_BLOB_BODY

			PbfState.READ_BLOB_BODY:
				if _bytes_remaining() < _blob_datasize:
					state = PbfState.ERROR
					error_message = "Unexpected EOF reading Blob body"
					break
				var blob_bytes: PackedByteArray = _read_bytes(_blob_datasize)
				if _blob_type == "OSMData":
					_primitive_block_bytes = _decompress_blob(blob_bytes)
					if _primitive_block_bytes.is_empty():
						state = PbfState.ERROR
						error_message = "Failed to decompress OSMData Blob"
						break
					state = PbfState.DECODE_PRIMITIVE_BLOCK
				else:
					# Skip OSMHeader or unknown blob types
					state = PbfState.READ_BLOB_HEADER_LEN

			PbfState.DECODE_PRIMITIVE_BLOCK:
				_parse_primitive_block(_primitive_block_bytes)
				_primitive_block_bytes = PackedByteArray()
				state = PbfState.READ_BLOB_HEADER_LEN

		if Time.get_ticks_usec() - start_usec >= budget_usec:
			break

	return state


func _bytes_remaining() -> int:
	if _use_file:
		return _file.get_length() - _file.get_position()
	return _buffer.size() - _buf_pos


func _read_bytes(count: int) -> PackedByteArray:
	if _use_file:
		return _file.get_buffer(count)
	var slice: PackedByteArray = _buffer.slice(_buf_pos, _buf_pos + count)
	_buf_pos += count
	return slice


func _parse_blob_header(data: PackedByteArray) -> void:
	_blob_type = ""
	_blob_datasize = 0
	var pos: int = 0
	var size: int = data.size()
	while pos < size:
		var tag_res: Array = _read_varint(data, pos)
		var tag: int = tag_res[0]
		pos = tag_res[1]
		var field_num: int = tag >> 3
		var wire_type: int = tag & 0x07
		if field_num == 1 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var str_len: int = len_res[0]
			pos = len_res[1]
			_blob_type = data.slice(pos, pos + str_len).get_string_from_utf8()
			pos += str_len
		elif field_num == 3 and wire_type == 0:
			var val_res: Array = _read_varint(data, pos)
			_blob_datasize = val_res[0]
			pos = val_res[1]
		else:
			pos = _skip_field(data, pos, wire_type)


func _decompress_blob(data: PackedByteArray) -> PackedByteArray:
	var raw_bytes: PackedByteArray = PackedByteArray()
	var zlib_bytes: PackedByteArray = PackedByteArray()
	var raw_size: int = -1
	var pos: int = 0
	var size: int = data.size()

	while pos < size:
		var tag_res: Array = _read_varint(data, pos)
		var tag: int = tag_res[0]
		pos = tag_res[1]
		var field_num: int = tag >> 3
		var wire_type: int = tag & 0x07
		if field_num == 1 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			raw_bytes = data.slice(pos, pos + l)
			pos += l
		elif field_num == 2 and wire_type == 0:
			var sz_res: Array = _read_varint(data, pos)
			raw_size = sz_res[0]
			pos = sz_res[1]
		elif field_num == 3 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			zlib_bytes = data.slice(pos, pos + l)
			pos += l
		else:
			pos = _skip_field(data, pos, wire_type)

	if not raw_bytes.is_empty():
		return raw_bytes
	if zlib_bytes.is_empty():
		return PackedByteArray()

	var out: PackedByteArray = PackedByteArray()
	if raw_size > 0:
		out = zlib_bytes.decompress(raw_size, FileAccess.COMPRESSION_DEFLATE)
	else:
		out = zlib_bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)

	if out.is_empty() and zlib_bytes.size() > 6:
		# Fallback: strip 2-byte RFC 1950 zlib header + 4-byte Adler-32 trailer
		var raw_deflate: PackedByteArray = zlib_bytes.slice(2, zlib_bytes.size() - 4)
		if raw_size > 0:
			out = raw_deflate.decompress(raw_size, FileAccess.COMPRESSION_DEFLATE)
		else:
			out = raw_deflate.decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)
		if not out.is_empty():
			used_zlib_strip_fallback = true

	return out


func _parse_primitive_block(data: PackedByteArray) -> void:
	var stringtable: PackedStringArray = PackedStringArray()
	var groups: Array[PackedByteArray] = []
	var granularity: int = 100
	var lat_offset: int = 0
	var lon_offset: int = 0

	var pos: int = 0
	var size: int = data.size()
	while pos < size:
		var tag_res: Array = _read_varint(data, pos)
		var tag: int = tag_res[0]
		pos = tag_res[1]
		var field_num: int = tag >> 3
		var wire_type: int = tag & 0x07

		if field_num == 1 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			stringtable = _parse_stringtable(data.slice(pos, pos + l))
			pos += l
		elif field_num == 2 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			groups.append(data.slice(pos, pos + l))
			pos += l
		elif field_num == 17 and wire_type == 0:
			var g_res: Array = _read_varint(data, pos)
			granularity = g_res[0]
			pos = g_res[1]
		elif field_num == 19 and wire_type == 0:
			var lo_res: Array = _read_varint(data, pos)
			lat_offset = lo_res[0]
			pos = lo_res[1]
		elif field_num == 20 and wire_type == 0:
			var lno_res: Array = _read_varint(data, pos)
			lon_offset = lno_res[0]
			pos = lno_res[1]
		else:
			pos = _skip_field(data, pos, wire_type)

	for grp: PackedByteArray in groups:
		_parse_primitive_group(grp, stringtable, granularity, lat_offset, lon_offset)


func _parse_stringtable(data: PackedByteArray) -> PackedStringArray:
	var table: PackedStringArray = PackedStringArray()
	var pos: int = 0
	var size: int = data.size()
	while pos < size:
		var tag_res: Array = _read_varint(data, pos)
		var tag: int = tag_res[0]
		pos = tag_res[1]
		var field_num: int = tag >> 3
		var wire_type: int = tag & 0x07
		if field_num == 1 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			table.append(data.slice(pos, pos + l).get_string_from_utf8())
			pos += l
		else:
			pos = _skip_field(data, pos, wire_type)
	return table


func _parse_primitive_group(
	data: PackedByteArray,
	stringtable: PackedStringArray,
	granularity: int,
	lat_offset: int,
	lon_offset: int
) -> void:
	var pos: int = 0
	var size: int = data.size()
	while pos < size:
		var tag_res: Array = _read_varint(data, pos)
		var tag: int = tag_res[0]
		pos = tag_res[1]
		var field_num: int = tag >> 3
		var wire_type: int = tag & 0x07
		if field_num == 2 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			_parse_dense_nodes(data.slice(pos, pos + l), granularity, lat_offset, lon_offset)
			pos += l
		elif field_num == 3 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			_parse_way(data.slice(pos, pos + l), stringtable)
			pos += l
		else:
			pos = _skip_field(data, pos, wire_type)


func _parse_dense_nodes(
	data: PackedByteArray,
	granularity: int,
	lat_offset: int,
	lon_offset: int
) -> void:
	var ids_bytes: PackedByteArray = PackedByteArray()
	var lats_bytes: PackedByteArray = PackedByteArray()
	var lons_bytes: PackedByteArray = PackedByteArray()
	var kv_bytes: PackedByteArray = PackedByteArray()

	var pos: int = 0
	var size: int = data.size()
	while pos < size:
		var tag_res: Array = _read_varint(data, pos)
		var tag: int = tag_res[0]
		pos = tag_res[1]
		var field_num: int = tag >> 3
		var wire_type: int = tag & 0x07
		if wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			match field_num:
				1:
					ids_bytes = data.slice(pos, pos + l)
				8:
					lats_bytes = data.slice(pos, pos + l)
				9:
					lons_bytes = data.slice(pos, pos + l)
				10:
					kv_bytes = data.slice(pos, pos + l)
			pos += l
		else:
			pos = _skip_field(data, pos, wire_type)

	var id_pos: int = 0
	var lat_pos: int = 0
	var lon_pos: int = 0
	var kv_pos: int = 0
	var kv_size: int = kv_bytes.size()

	var cur_id: int = 0
	var cur_lat: int = 0
	var cur_lon: int = 0

	while id_pos < ids_bytes.size() and lat_pos < lats_bytes.size() and lon_pos < lons_bytes.size():
		var id_res: Array = _read_varint(ids_bytes, id_pos)
		cur_id += _zigzag_decode(id_res[0])
		id_pos = id_res[1]

		var lat_res: Array = _read_varint(lats_bytes, lat_pos)
		cur_lat += _zigzag_decode(lat_res[0])
		lat_pos = lat_res[1]

		var lon_res: Array = _read_varint(lons_bytes, lon_pos)
		cur_lon += _zigzag_decode(lon_res[0])
		lon_pos = lon_res[1]

		var lat_deg: float = 1e-9 * float(lat_offset + granularity * cur_lat)
		var lon_deg: float = 1e-9 * float(lon_offset + granularity * cur_lon)

		# Pre-allocation spatial bbox culling
		if lat_deg >= _min_lat and lat_deg <= _max_lat and lon_deg >= _min_lon and lon_deg <= _max_lon:
			var idx: int = node_ids.size()
			node_ids.append(cur_id)
			node_latlon.append(Vector2(lat_deg, lon_deg))
			node_index_by_id[cur_id] = idx
			kept_node_count += 1
		else:
			culled_node_count += 1

		# Advance keys_vals cursor for this node
		while kv_pos < kv_size:
			var k_res: Array = _read_varint(kv_bytes, kv_pos)
			kv_pos = k_res[1]
			if k_res[0] == 0:
				break
			if kv_pos < kv_size:
				var v_res: Array = _read_varint(kv_bytes, kv_pos)
				kv_pos = v_res[1]


func _parse_way(data: PackedByteArray, stringtable: PackedStringArray) -> void:
	var way_id: int = 0
	var keys: PackedInt32Array = PackedInt32Array()
	var vals: PackedInt32Array = PackedInt32Array()
	var refs: PackedInt64Array = PackedInt64Array()

	var pos: int = 0
	var size: int = data.size()
	while pos < size:
		var tag_res: Array = _read_varint(data, pos)
		var tag: int = tag_res[0]
		pos = tag_res[1]
		var field_num: int = tag >> 3
		var wire_type: int = tag & 0x07

		if field_num == 1 and wire_type == 0:
			var id_res: Array = _read_varint(data, pos)
			way_id = id_res[0]
			pos = id_res[1]
		elif field_num == 2 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			var end_p: int = pos + l
			while pos < end_p:
				var k_res: Array = _read_varint(data, pos)
				keys.append(k_res[0])
				pos = k_res[1]
		elif field_num == 3 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			var end_p: int = pos + l
			while pos < end_p:
				var v_res: Array = _read_varint(data, pos)
				vals.append(v_res[0])
				pos = v_res[1]
		elif field_num == 8 and wire_type == 2:
			var len_res: Array = _read_varint(data, pos)
			var l: int = len_res[0]
			pos = len_res[1]
			var end_p: int = pos + l
			var cur_ref: int = 0
			while pos < end_p:
				var r_res: Array = _read_varint(data, pos)
				cur_ref += _zigzag_decode(r_res[0])
				refs.append(cur_ref)
				pos = r_res[1]
		else:
			pos = _skip_field(data, pos, wire_type)

	var touches_bbox: bool = false
	for r: int in refs:
		if node_index_by_id.has(r):
			touches_bbox = true
			break

	if not touches_bbox:
		return

	var tags: Dictionary = {}
	var pair_count: int = mini(keys.size(), vals.size())
	var st_size: int = stringtable.size()
	for i: int in range(pair_count):
		var ki: int = keys[i]
		var vi: int = vals[i]
		if ki >= 0 and ki < st_size and vi >= 0 and vi < st_size:
			tags[stringtable[ki]] = stringtable[vi]

	ways.append({
		"id": way_id,
		"node_refs": refs,
		"tags": tags,
	})


static func _read_varint(data: PackedByteArray, pos: int) -> Array:
	var result: int = 0
	var shift: int = 0
	var size: int = data.size()
	while pos < size:
		var b: int = data[pos]
		pos += 1
		result |= (b & 0x7F) << shift
		if (b & 0x80) == 0:
			break
		shift += 7
	return [result, pos]


static func _zigzag_decode(n: int) -> int:
	return ((n >> 1) & 0x7FFFFFFFFFFFFFFF) ^ -(n & 1)


static func _skip_field(data: PackedByteArray, pos: int, wire_type: int) -> int:
	match wire_type:
		0:
			var res: Array = _read_varint(data, pos)
			return res[1]
		1:
			return pos + 8
		2:
			var len_res: Array = _read_varint(data, pos)
			return len_res[1] + len_res[0]
		5:
			return pos + 4
		_:
			return data.size()
