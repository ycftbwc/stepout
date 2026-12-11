class_name RegionalPackReader
extends RefCounted

const DEFAULT_PACK_PATH: String = "res://assets/data/adana/adana_pack.bin"
const DEFAULT_MANIFEST_PATH: String = "res://assets/data/adana/adana_manifest.json"
const SUPERBLOCK_CHUNKS: int = 5
const CHUNK_SIZE_M: float = 200.0
const DEM_STEP_M: float = 6.25
const LAT_M_PER_DEG: float = 111320.0
const MAX_CACHED_SUPERBLOCKS: int = 12
const MAP_VECTOR_CACHE_PATH: String = "user://adana_map_vectors_v5.json"

var loaded: bool = false
var pack_path: String = DEFAULT_PACK_PATH
var anchor_lat: float = 36.9914
var anchor_lon: float = 35.3308
var anchor_elev_m: float = 30.0
var bounds: Dictionary = {"min_lat": 36.955, "max_lat": 37.050, "min_lon": 35.248, "max_lon": 35.382}
var districts: Array[Dictionary] = []

var _lat_m_per_deg: float = LAT_M_PER_DEG
var _lon_m_per_deg: float = 88920.0
var _dem_x0: int = 0
var _dem_z0: int = 0
var _dem_w: int = 0
var _dem_h: int = 0
var _dem_elev_m: PackedFloat32Array = PackedFloat32Array()
var _block_index: Dictionary = {} # Vector2i -> {"off": int, "comp": int, "raw": int}
var _superblock_cache: Dictionary = {} # Vector2i -> Dictionary
var _superblock_lru: Array[Vector2i] = []
var _mutex: Mutex = Mutex.new()


static func _zlib_decompress(zlib_bytes: PackedByteArray, raw_size: int) -> PackedByteArray:
	if zlib_bytes.is_empty():
		return PackedByteArray()
	var out: PackedByteArray = zlib_bytes.decompress(raw_size, FileAccess.COMPRESSION_DEFLATE) if raw_size > 0 else zlib_bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)
	if out.is_empty() and zlib_bytes.size() > 6:
		var raw_deflate: PackedByteArray = zlib_bytes.slice(2, zlib_bytes.size() - 4)
		out = raw_deflate.decompress(raw_size, FileAccess.COMPRESSION_DEFLATE) if raw_size > 0 else raw_deflate.decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)
	return out


func load_pack(p_pack_path: String = DEFAULT_PACK_PATH, p_manifest_path: String = DEFAULT_MANIFEST_PATH) -> bool:
	_mutex.lock()
	pack_path = p_pack_path
	loaded = false
	_block_index.clear()
	_superblock_cache.clear()
	_superblock_lru.clear()
	_dem_elev_m.clear()
	districts.clear()

	if FileAccess.file_exists(p_manifest_path):
		var mtext: String = FileAccess.get_file_as_string(p_manifest_path).strip_edges()
		if mtext.begins_with("{"):
			var parsed_m: Variant = JSON.parse_string(mtext)
			if parsed_m is Dictionary:
				var md: Dictionary = parsed_m as Dictionary
				if md.get("bounds") is Dictionary:
					bounds = md["bounds"] as Dictionary
				if md.get("districts") is Array:
					for dv: Variant in (md["districts"] as Array):
						if dv is Dictionary:
							districts.append(dv as Dictionary)

	if not FileAccess.file_exists(p_pack_path):
		_mutex.unlock()
		return false

	var f: FileAccess = FileAccess.open(p_pack_path, FileAccess.READ)
	if f == null:
		_mutex.unlock()
		return false

	var hdr: PackedByteArray = f.get_buffer(64)
	if hdr.size() != 64 or hdr.slice(0, 4).get_string_from_ascii() != "ADPK":
		f.close()
		_mutex.unlock()
		return false

	var version: int = hdr.decode_u32(4)
	if version != 1:
		f.close()
		_mutex.unlock()
		return false

	anchor_lat = hdr.decode_double(8)
	anchor_lon = hdr.decode_double(16)
	anchor_elev_m = hdr.decode_float(24)
	_lon_m_per_deg = LAT_M_PER_DEG * cos(deg_to_rad(anchor_lat))
	_dem_x0 = hdr.decode_s32(28)
	_dem_z0 = hdr.decode_s32(32)
	_dem_w = hdr.decode_u32(36)
	_dem_h = hdr.decode_u32(40)
	var dem_off: int = hdr.decode_u64(44)
	var dem_comp: int = hdr.decode_u32(52)
	var dem_raw: int = hdr.decode_u32(56)
	var num_blocks: int = hdr.decode_u32(60)

	var idx_buf: PackedByteArray = f.get_buffer(num_blocks * 20)
	if idx_buf.size() != num_blocks * 20:
		f.close()
		_mutex.unlock()
		return false

	for i: int in range(num_blocks):
		var o: int = i * 20
		var sbx: int = idx_buf.decode_s32(o)
		var sbz: int = idx_buf.decode_s32(o + 4)
		var off: int = idx_buf.decode_u32(o + 8)
		var comp_len: int = idx_buf.decode_u32(o + 12)
		var raw_len: int = idx_buf.decode_u32(o + 16)
		_block_index[Vector2i(sbx, sbz)] = {"off": off, "comp": comp_len, "raw": raw_len}

	f.seek(dem_off)
	var dem_comp_bytes: PackedByteArray = f.get_buffer(dem_comp)
	f.close()

	var dem_raw_bytes: PackedByteArray = _zlib_decompress(dem_comp_bytes, dem_raw)
	var n_samples: int = _dem_w * _dem_h
	if dem_raw_bytes.size() == n_samples * 2 and n_samples > 0:
		_dem_elev_m.resize(n_samples)
		for i: int in range(n_samples):
			_dem_elev_m[i] = float(dem_raw_bytes.decode_s16(i * 2)) * 0.1
		loaded = true
	else:
		loaded = false

	_mutex.unlock()
	return loaded


func is_loaded() -> bool:
	return loaded


func contains_latlon(lat: float, lon: float) -> bool:
	if not loaded:
		return false
	return (
		lat >= float(bounds.get("min_lat", 999.0))
		and lat <= float(bounds.get("max_lat", -999.0))
		and lon >= float(bounds.get("min_lon", 999.0))
		and lon <= float(bounds.get("max_lon", -999.0))
	)


func wgs84_to_adana_world(lat: float, lon: float) -> Vector2:
	var wx: float = (lon - anchor_lon) * _lon_m_per_deg + 100.0
	var wz: float = -(lat - anchor_lat) * LAT_M_PER_DEG + 100.0
	return Vector2(wx, wz)


func adana_world_to_wgs84(wx: float, wz: float) -> Dictionary:
	var lat: float = anchor_lat - (wz - 100.0) / _lat_m_per_deg
	var lon: float = anchor_lon + (wx - 100.0) / _lon_m_per_deg
	return {"lat": lat, "lon": lon}


func sample_world_elev_m(wx: float, wz: float) -> float:
	if not loaded or _dem_w < 2 or _dem_h < 2:
		return anchor_elev_m
	var gx_f: float = (wx / DEM_STEP_M) - float(_dem_x0)
	var gz_f: float = (wz / DEM_STEP_M) - float(_dem_z0)
	var gx0: int = clampi(int(floor(gx_f)), 0, _dem_w - 2)
	var gz0: int = clampi(int(floor(gz_f)), 0, _dem_h - 2)
	var tx: float = clampf(gx_f - float(gx0), 0.0, 1.0)
	var tz: float = clampf(gz_f - float(gz0), 0.0, 1.0)
	var i00: int = gz0 * _dem_w + gx0
	var h00: float = _dem_elev_m[i00]
	var h10: float = _dem_elev_m[i00 + 1]
	var h01: float = _dem_elev_m[i00 + _dem_w]
	var h11: float = _dem_elev_m[i00 + _dem_w + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func get_chunk_heights_relative(adana_chunk: Vector2i, base_elev_m: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(1089)
	if not loaded or _dem_w < 33 or _dem_h < 33:
		out.fill(0.0)
		return out
	var base_gx: int = adana_chunk.x * 32 - _dem_x0
	var base_gz: int = adana_chunk.y * 32 - _dem_z0
	for iz: int in range(33):
		var gz: int = clampi(base_gz + iz, 0, _dem_h - 1)
		var row_off: int = gz * _dem_w
		for ix: int in range(33):
			var gx: int = clampi(base_gx + ix, 0, _dem_w - 1)
			out[iz * 33 + ix] = _dem_elev_m[row_off + gx] - base_elev_m
	return out


func _get_superblock_dict(sb: Vector2i) -> Dictionary:
	_mutex.lock()
	if _superblock_cache.has(sb):
		_superblock_lru.erase(sb)
		_superblock_lru.append(sb)
		var cached: Dictionary = _superblock_cache[sb] as Dictionary
		_mutex.unlock()
		return cached
	var meta: Variant = _block_index.get(sb, null)
	_mutex.unlock()

	if not (meta is Dictionary):
		return {}

	var md: Dictionary = meta as Dictionary
	var off: int = int(md.get("off", 0))
	var comp_len: int = int(md.get("comp", 0))
	var raw_len: int = int(md.get("raw", 0))
	var f: FileAccess = FileAccess.open(pack_path, FileAccess.READ)
	if f == null:
		return {}
	f.seek(off)
	var comp_bytes: PackedByteArray = f.get_buffer(comp_len)
	f.close()

	var raw_bytes: PackedByteArray = _zlib_decompress(comp_bytes, raw_len)
	if raw_bytes.is_empty():
		return {}
	var text: String = raw_bytes.get_string_from_utf8()
	if not text.begins_with("{"):
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	var sb_dict: Dictionary = parsed as Dictionary

	_mutex.lock()
	_superblock_cache[sb] = sb_dict
	_superblock_lru.erase(sb)
	_superblock_lru.append(sb)
	while _superblock_lru.size() > MAX_CACHED_SUPERBLOCKS:
		var evict: Vector2i = _superblock_lru.pop_front()
		_superblock_cache.erase(evict)
	_mutex.unlock()
	return sb_dict


static func _decode_vec2_list(flat: Array) -> PackedVector2Array:
	var n: int = flat.size() / 2
	var out: PackedVector2Array = PackedVector2Array()
	out.resize(n)
	for i: int in range(n):
		out[i] = Vector2(float(flat[i * 2]), float(flat[i * 2 + 1]))
	return out


static func _default_opening_hours(cat: String) -> String:
	var lc: String = cat.to_lower()
	if "hospital" in lc or "mosque" in lc or "park" in lc or "atm" in lc or "fuel" in lc or "gas" in lc:
		return "24/7"
	if "pharmacy" in lc:
		return "Mo-Sa 08:30-19:00"
	if "cafe" in lc or "coffee" in lc or "bakery" in lc or "restaurant" in lc or "kebab" in lc or "fast_food" in lc:
		return "Mo-Su 07:30-23:00"
	return "Mo-Sa 09:00-21:00"


func get_chunk_elements(adana_chunk: Vector2i, spawn_chunk: Vector2i) -> Dictionary:
	var empty: Dictionary = {"buildings": [], "roads": [], "parks": [], "water_polys": [], "pois": []}
	if not loaded:
		return empty
	var sbx: int = floori(float(adana_chunk.x) / float(SUPERBLOCK_CHUNKS))
	var sbz: int = floori(float(adana_chunk.y) / float(SUPERBLOCK_CHUNKS))
	var sb_dict: Dictionary = _get_superblock_dict(Vector2i(sbx, sbz))
	if sb_dict.is_empty():
		return empty
	var key_str: String = "%d_%d" % [adana_chunk.x, adana_chunk.y]
	var raw_chunk: Variant = sb_dict.get(key_str, null)
	if not (raw_chunk is Dictionary):
		return empty
	var cd: Dictionary = raw_chunk as Dictionary

	var out_b: Array[Dictionary] = []
	for bv: Variant in (cd.get("b", []) as Array):
		if not (bv is Array):
			continue
		var arr: Array = bv as Array
		if arr.size() < 5:
			continue
		var fp: PackedVector2Array = _decode_vec2_list(arr[4] as Array)
		if fp.size() < 3:
			continue
		var bname: String = str(arr[5]) if arr.size() > 5 else ""
		out_b.append({
			"id": int(arr[0]),
			"height_m": float(arr[1]),
			"building": str(arr[2]),
			"roof_shape": str(arr[3]),
			"footprint_enu": fp,
			"name": bname,
		})

	var out_r: Array[Dictionary] = []
	for rv: Variant in (cd.get("r", []) as Array):
		if not (rv is Array):
			continue
		var rarr: Array = rv as Array
		if rarr.size() < 7:
			continue
		var pts: PackedVector2Array = _decode_vec2_list(rarr[6] as Array)
		if pts.size() < 2:
			continue
		var cls_s: String = str(rarr[1])
		out_r.append({
			"id": int(rarr[0]),
			"road_class": cls_s,
			"highway": cls_s,
			"width_m": float(rarr[2]),
			"sidewalk_width_m": float(rarr[3]),
			"has_sidewalk": int(rarr[4]) == 1,
			"name": str(rarr[5]),
			"points_enu": pts,
		})

	var out_pk: Array[Dictionary] = []
	for pkv: Variant in (cd.get("pk", []) as Array):
		if not (pkv is Array):
			continue
		var pkarr: Array = pkv as Array
		if pkarr.size() < 2:
			continue
		var fp_pk: PackedVector2Array = _decode_vec2_list(pkarr[1] as Array)
		if fp_pk.size() >= 3:
			out_pk.append({"id": int(pkarr[0]), "footprint_enu": fp_pk})

	var out_wt: Array[Dictionary] = []
	for wtv: Variant in (cd.get("wt", []) as Array):
		if not (wtv is Array):
			continue
		var wtarr: Array = wtv as Array
		if wtarr.size() < 2:
			continue
		var fp_wt: PackedVector2Array = _decode_vec2_list(wtarr[1] as Array)
		if fp_wt.size() >= 3:
			out_wt.append({"id": int(wtarr[0]), "footprint_enu": fp_wt})

	var spawn_off_x: float = float(spawn_chunk.x) * CHUNK_SIZE_M
	var spawn_off_z: float = float(spawn_chunk.y) * CHUNK_SIZE_M
	var out_poi: Array[Dictionary] = []
	for poiv: Variant in (cd.get("poi", []) as Array):
		if not (poiv is Array):
			continue
		var parr: Array = poiv as Array
		if parr.size() < 5:
			continue
		var cat_s: String = str(parr[4])
		out_poi.append({
			"id": int(parr[0]),
			"pos_enu": Vector3(float(parr[1]) - spawn_off_x, 0.0, float(parr[2]) - spawn_off_z),
			"name": str(parr[3]),
			"poi_type": cat_s,
			"amenity": cat_s,
			"opening_hours": _default_opening_hours(cat_s),
		})

	return {
		"buildings": out_b,
		"roads": out_r,
		"parks": out_pk,
		"water_polys": out_wt,
		"pois": out_poi,
	}


func _decode_superblock_nocache(sb: Vector2i) -> Dictionary:
	_mutex.lock()
	if _superblock_cache.has(sb):
		var cached: Dictionary = _superblock_cache[sb] as Dictionary
		_mutex.unlock()
		return cached
	var meta: Variant = _block_index.get(sb, null)
	_mutex.unlock()

	if not (meta is Dictionary):
		return {}

	var md: Dictionary = meta as Dictionary
	var off: int = int(md.get("off", 0))
	var comp_len: int = int(md.get("comp", 0))
	var raw_len: int = int(md.get("raw", 0))
	var f: FileAccess = FileAccess.open(pack_path, FileAccess.READ)
	if f == null:
		return {}
	f.seek(off)
	var comp_bytes: PackedByteArray = f.get_buffer(comp_len)
	f.close()

	var raw_bytes: PackedByteArray = _zlib_decompress(comp_bytes, raw_len)
	if raw_bytes.is_empty():
		return {}
	var text: String = raw_bytes.get_string_from_utf8()
	if not text.begins_with("{"):
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {}
	return parsed as Dictionary


func _world_pts_to_latlon(pts_enu: PackedVector2Array) -> PackedVector2Array:
	## Converts world (wx, wz) points to PackedVector2Array of Vector2(lat, lon).
	var out: PackedVector2Array = PackedVector2Array()
	var n: int = pts_enu.size()
	out.resize(n)
	for i: int in range(n):
		var p: Vector2 = pts_enu[i]
		var ll: Dictionary = adana_world_to_wgs84(p.x, p.y)
		out[i] = Vector2(float(ll["lat"]), float(ll["lon"]))
	return out


static func _decimate_polyline(pts: PackedVector2Array) -> PackedVector2Array:
	var n: int = pts.size()
	if n <= 6:
		return pts
	var out: PackedVector2Array = PackedVector2Array()
	var i: int = 0
	while i < n:
		out.append(pts[i])
		i += 2
	if (n - 1) % 2 != 0:
		out.append(pts[n - 1])
	return out


static func _is_valid_polygon(pts: PackedVector2Array, min_diag_deg: float = 0.00018) -> bool:
	var n: int = pts.size()
	if n < 3:
		return false
	var min_x: float = pts[0].x
	var max_x: float = pts[0].x
	var min_y: float = pts[0].y
	var max_y: float = pts[0].y
	for i: int in range(1, n):
		var p: Vector2 = pts[i]
		if p.x < min_x:
			min_x = p.x
		elif p.x > max_x:
			max_x = p.x
		if p.y < min_y:
			min_y = p.y
		elif p.y > max_y:
			max_y = p.y
	var dx: float = max_x - min_x
	var dy: float = max_y - min_y
	return sqrt(dx * dx + dy * dy) >= min_diag_deg


static func _pack_vec2_array(pts: PackedVector2Array) -> Array:
	var out: Array = []
	out.resize(pts.size())
	for i: int in range(pts.size()):
		var p: Vector2 = pts[i]
		out[i] = [p.x, p.y]
	return out


static func _unpack_vec2_array(raw: Variant) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	if not (raw is Array):
		return out
	var arr: Array = raw as Array
	out.resize(arr.size())
	var idx: int = 0
	for item: Variant in arr:
		if item is Array:
			var pair: Array = item as Array
			if pair.size() >= 2:
				out[idx] = Vector2(float(pair[0]), float(pair[1]))
				idx += 1
	if idx < out.size():
		out.resize(idx)
	return out


func extract_offline_map_vectors() -> Dictionary:
	## Extracts offline map vectors across all superblocks without evicting _superblock_cache.
	## Each polyline/polygon point is stored as Vector2(lat, lon).
	var major_roads: Array[Dictionary] = []
	var minor_roads: Array[Dictionary] = []
	var water: Array[PackedVector2Array] = []
	var parks: Array[PackedVector2Array] = []
	var raw_buildings: Array[PackedVector2Array] = []
	if not loaded:
		return {"roads": [], "water": water, "parks": parks, "buildings": raw_buildings, "districts": districts.duplicate()}

	if FileAccess.file_exists(MAP_VECTOR_CACHE_PATH):
		var rf: FileAccess = FileAccess.open(MAP_VECTOR_CACHE_PATH, FileAccess.READ)
		if rf != null:
			var raw_json: String = rf.get_as_text()
			rf.close()
			var parsed: Variant = JSON.parse_string(raw_json)
			if typeof(parsed) == TYPE_DICTIONARY:
				var pd: Dictionary = parsed as Dictionary
				var raw_roads: Variant = pd.get("roads", [])
				if raw_roads is Array and not (raw_roads as Array).is_empty():
					var cached_roads: Array[Dictionary] = []
					for rv: Variant in (raw_roads as Array):
						if rv is Dictionary:
							var rd: Dictionary = rv as Dictionary
							cached_roads.append({
								"pts": _unpack_vec2_array(rd.get("pts", [])),
								"cls": str(rd.get("cls", "")),
								"name": str(rd.get("name", "")),
							})
					var cached_water: Array[PackedVector2Array] = []
					var raw_water: Variant = pd.get("water", [])
					if raw_water is Array:
						for wv: Variant in (raw_water as Array):
							cached_water.append(_unpack_vec2_array(wv))
					var cached_parks: Array[PackedVector2Array] = []
					var raw_parks: Variant = pd.get("parks", [])
					if raw_parks is Array:
						for pv: Variant in (raw_parks as Array):
							cached_parks.append(_unpack_vec2_array(pv))
					var cached_buildings: Array[PackedVector2Array] = []
					var raw_blds: Variant = pd.get("buildings", [])
					if raw_blds is Array:
						for bv: Variant in (raw_blds as Array):
							cached_buildings.append(_unpack_vec2_array(bv))
					var cached_districts: Variant = pd.get("districts", districts.duplicate())
					return {
						"roads": cached_roads,
						"water": cached_water,
						"parks": cached_parks,
						"buildings": cached_buildings,
						"districts": cached_districts if cached_districts is Array else districts.duplicate(),
					}

	var major_classes: PackedStringArray = PackedStringArray(["motorway", "trunk", "primary", "secondary", "tertiary"])
	var minor_classes: PackedStringArray = PackedStringArray(["residential", "unclassified", "living_street"])

	_mutex.lock()
	var sb_keys: Array = _block_index.keys()
	_mutex.unlock()

	for sb_v: Variant in sb_keys:
		if not (sb_v is Vector2i):
			continue
		var sb_dict: Dictionary = _decode_superblock_nocache(sb_v as Vector2i)
		if sb_dict.is_empty():
			continue
		for key_v: Variant in sb_dict.keys():
			var ckey: String = str(key_v)
			var parts: PackedStringArray = ckey.split("_")
			if parts.size() != 2:
				continue
			var cx: int = int(parts[0])
			var cz: int = int(parts[1])
			var chunk_world_off: Vector2 = Vector2(float(cx) * CHUNK_SIZE_M, float(cz) * CHUNK_SIZE_M)
			var chunk_v: Variant = sb_dict[key_v]
			if not (chunk_v is Dictionary):
				continue
			var cd: Dictionary = chunk_v as Dictionary

			for rv: Variant in (cd.get("r", []) as Array):
				if not (rv is Array):
					continue
				var rarr: Array = rv as Array
				if rarr.size() < 7:
					continue
				var cls_s: String = str(rarr[1])
				var is_major: bool = cls_s in major_classes
				var is_minor: bool = (not is_major) and (cls_s in minor_classes)
				if not is_major and not is_minor:
					continue
				var pts_enu: PackedVector2Array = _decode_vec2_list(rarr[6] as Array)
				if pts_enu.size() < 2:
					continue
				for idx: int in range(pts_enu.size()):
					pts_enu[idx] += chunk_world_off
				var pts_ll: PackedVector2Array = _decimate_polyline(_world_pts_to_latlon(pts_enu))
				var entry: Dictionary = {
					"pts": pts_ll,
					"cls": cls_s,
					"name": str(rarr[5]),
				}
				if is_major:
					major_roads.append(entry)
				else:
					minor_roads.append(entry)

			for wtv: Variant in (cd.get("wt", []) as Array):
				if not (wtv is Array):
					continue
				var wtarr: Array = wtv as Array
				if wtarr.size() < 2:
					continue
				var fp_wt: PackedVector2Array = _decode_vec2_list(wtarr[1] as Array)
				if fp_wt.size() >= 3:
					for idx: int in range(fp_wt.size()):
						fp_wt[idx] += chunk_world_off
					var wt_ll: PackedVector2Array = _world_pts_to_latlon(fp_wt)
					if _is_valid_polygon(wt_ll):
						water.append(wt_ll)

			for pkv: Variant in (cd.get("pk", []) as Array):
				if not (pkv is Array):
					continue
				var pkarr: Array = pkv as Array
				if pkarr.size() < 2:
					continue
				var fp_pk: PackedVector2Array = _decode_vec2_list(pkarr[1] as Array)
				if fp_pk.size() >= 3:
					for idx: int in range(fp_pk.size()):
						fp_pk[idx] += chunk_world_off
					var pk_ll: PackedVector2Array = _world_pts_to_latlon(fp_pk)
					if _is_valid_polygon(pk_ll):
						parks.append(pk_ll)

			for bv: Variant in (cd.get("b", []) as Array):
				if not (bv is Array):
					continue
				var barr: Array = bv as Array
				if barr.size() < 5:
					continue
				var fp_b: PackedVector2Array = _decode_vec2_list(barr[4] as Array)
				if fp_b.size() >= 3:
					if fp_b.size() > 8:
						fp_b = _decimate_polyline(fp_b)
					for idx: int in range(fp_b.size()):
						fp_b[idx] += chunk_world_off
					var b_ll: PackedVector2Array = _world_pts_to_latlon(fp_b)
					if _is_valid_polygon(b_ll, 0.00007):
						raw_buildings.append(b_ll)

	const MAX_MAJOR_ROADS: int = 20000
	const MAX_MINOR_ROADS: int = 8000
	var roads: Array[Dictionary] = []
	if major_roads.size() <= MAX_MAJOR_ROADS:
		roads.append_array(major_roads)
	else:
		var step_maj: float = float(major_roads.size()) / float(MAX_MAJOR_ROADS)
		for i: int in range(MAX_MAJOR_ROADS):
			roads.append(major_roads[int(floor(float(i) * step_maj))])

	if minor_roads.size() <= MAX_MINOR_ROADS:
		roads.append_array(minor_roads)
	else:
		var step_min: float = float(minor_roads.size()) / float(MAX_MINOR_ROADS)
		for i: int in range(MAX_MINOR_ROADS):
			roads.append(minor_roads[int(floor(float(i) * step_min))])

	const MAX_MAP_BUILDINGS: int = 12000
	var buildings: Array[PackedVector2Array] = []
	if raw_buildings.size() <= MAX_MAP_BUILDINGS:
		buildings.append_array(raw_buildings)
	else:
		var step_b: float = float(raw_buildings.size()) / float(MAX_MAP_BUILDINGS)
		for i: int in range(MAX_MAP_BUILDINGS):
			buildings.append(raw_buildings[int(floor(float(i) * step_b))])

	var wf: FileAccess = FileAccess.open(MAP_VECTOR_CACHE_PATH, FileAccess.WRITE)
	if wf != null:
		var roads_ser: Array = []
		roads_ser.resize(roads.size())
		for i: int in range(roads.size()):
			var r: Dictionary = roads[i]
			roads_ser[i] = {
				"pts": _pack_vec2_array(r["pts"] as PackedVector2Array),
				"cls": r["cls"],
				"name": r["name"],
			}
		var water_ser: Array = []
		water_ser.resize(water.size())
		for i: int in range(water.size()):
			water_ser[i] = _pack_vec2_array(water[i])
		var parks_ser: Array = []
		parks_ser.resize(parks.size())
		for i: int in range(parks.size()):
			parks_ser[i] = _pack_vec2_array(parks[i])
		var buildings_ser: Array = []
		buildings_ser.resize(buildings.size())
		for i: int in range(buildings.size()):
			buildings_ser[i] = _pack_vec2_array(buildings[i])
		var payload: Dictionary = {
			"roads": roads_ser,
			"water": water_ser,
			"parks": parks_ser,
			"buildings": buildings_ser,
			"districts": districts.duplicate(),
		}
		wf.store_string(JSON.stringify(payload))
		wf.close()

	return {
		"roads": roads,
		"water": water,
		"parks": parks,
		"buildings": buildings,
		"districts": districts.duplicate(),
	}


func get_map_superblock_bounds() -> Array[Dictionary]:
	## Returns [{"sb": Vector2i, "bbox_ll": Rect2}] for every superblock in _block_index.
	## Rect2 is in (lat, lon) coordinates, padded by 0.001 deg. Thread-safe.
	var out: Array[Dictionary] = []
	if not loaded:
		return out
	_mutex.lock()
	var sb_keys: Array = _block_index.keys()
	_mutex.unlock()

	var sb_size_m: float = float(SUPERBLOCK_CHUNKS) * CHUNK_SIZE_M
	const PAD_DEG: float = 0.001
	for sb_v: Variant in sb_keys:
		if not (sb_v is Vector2i):
			continue
		var sb: Vector2i = sb_v as Vector2i
		var min_wx: float = float(sb.x) * sb_size_m
		var max_wx: float = float(sb.x + 1) * sb_size_m
		var min_wz: float = float(sb.y) * sb_size_m
		var max_wz: float = float(sb.y + 1) * sb_size_m
		var ll_nw: Dictionary = adana_world_to_wgs84(min_wx, min_wz)
		var ll_se: Dictionary = adana_world_to_wgs84(max_wx, max_wz)
		var min_lat: float = minf(float(ll_nw["lat"]), float(ll_se["lat"])) - PAD_DEG
		var max_lat: float = maxf(float(ll_nw["lat"]), float(ll_se["lat"])) + PAD_DEG
		var min_lon: float = minf(float(ll_nw["lon"]), float(ll_se["lon"])) - PAD_DEG
		var max_lon: float = maxf(float(ll_nw["lon"]), float(ll_se["lon"])) + PAD_DEG
		out.append({
			"sb": sb,
			"bbox_ll": Rect2(min_lat, min_lon, max_lat - min_lat, max_lon - min_lon),
		})
	return out


func get_map_superblock_detail(sb: Vector2i) -> Dictionary:
	## Extracts ALL minor/local roads and ALL buildings (>= 3 verts) in superblock `sb`
	## using the thread-safe LRU-cached _get_superblock_dict(sb).
	var roads: Array[Dictionary] = []
	var buildings: Array[PackedVector2Array] = []
	if not loaded:
		return {"roads": roads, "buildings": buildings}

	var sb_dict: Dictionary = _get_superblock_dict(sb)
	if sb_dict.is_empty():
		return {"roads": roads, "buildings": buildings}

	var detail_road_classes: PackedStringArray = PackedStringArray([
		"residential", "unclassified", "living_street", "service", "pedestrian",
	])

	for key_v: Variant in sb_dict.keys():
		var ckey: String = str(key_v)
		var parts: PackedStringArray = ckey.split("_")
		if parts.size() != 2:
			continue
		var cx: int = int(parts[0])
		var cz: int = int(parts[1])
		var chunk_world_off: Vector2 = Vector2(float(cx) * CHUNK_SIZE_M, float(cz) * CHUNK_SIZE_M)
		var chunk_v: Variant = sb_dict[key_v]
		if not (chunk_v is Dictionary):
			continue
		var cd: Dictionary = chunk_v as Dictionary

		for rv: Variant in (cd.get("r", []) as Array):
			if not (rv is Array):
				continue
			var rarr: Array = rv as Array
			if rarr.size() < 7:
				continue
			var cls_s: String = str(rarr[1])
			if not (cls_s in detail_road_classes):
				continue
			var pts_enu: PackedVector2Array = _decode_vec2_list(rarr[6] as Array)
			if pts_enu.size() < 2:
				continue
			for idx: int in range(pts_enu.size()):
				pts_enu[idx] += chunk_world_off
			roads.append({
				"pts": _world_pts_to_latlon(pts_enu),
				"cls": cls_s,
			})

		for bv: Variant in (cd.get("b", []) as Array):
			if not (bv is Array):
				continue
			var barr: Array = bv as Array
			if barr.size() < 5:
				continue
			var fp_b: PackedVector2Array = _decode_vec2_list(barr[4] as Array)
			if fp_b.size() >= 3:
				for idx: int in range(fp_b.size()):
					fp_b[idx] += chunk_world_off
				buildings.append(_world_pts_to_latlon(fp_b))

	return {"roads": roads, "buildings": buildings}


func extract_offline_routing_segments() -> Array[Dictionary]:
	## Scans all superblocks via _decode_superblock_nocache for drivable road classes.
	## Returns [{"pts_world": PackedVector2Array, "weight": float}] in Adana world (wx, wz).
	var out: Array[Dictionary] = []
	if not loaded:
		return out

	var weights: Dictionary = {
		"motorway": 0.55,
		"motorway_link": 0.55,
		"trunk": 0.65,
		"trunk_link": 0.65,
		"primary": 0.75,
		"primary_link": 0.75,
		"secondary": 0.85,
		"secondary_link": 0.85,
		"tertiary": 0.95,
		"tertiary_link": 0.95,
		"residential": 1.15,
		"unclassified": 1.15,
		"living_street": 1.15,
	}

	_mutex.lock()
	var sb_keys: Array = _block_index.keys()
	_mutex.unlock()

	for sb_v: Variant in sb_keys:
		if not (sb_v is Vector2i):
			continue
		var sb_dict: Dictionary = _decode_superblock_nocache(sb_v as Vector2i)
		if sb_dict.is_empty():
			continue
		for key_v: Variant in sb_dict.keys():
			var ckey: String = str(key_v)
			var parts: PackedStringArray = ckey.split("_")
			if parts.size() != 2:
				continue
			var cx: int = int(parts[0])
			var cz: int = int(parts[1])
			var chunk_world_off: Vector2 = Vector2(float(cx) * CHUNK_SIZE_M, float(cz) * CHUNK_SIZE_M)
			var chunk_v: Variant = sb_dict[key_v]
			if not (chunk_v is Dictionary):
				continue
			var cd: Dictionary = chunk_v as Dictionary

			for rv: Variant in (cd.get("r", []) as Array):
				if not (rv is Array):
					continue
				var rarr: Array = rv as Array
				if rarr.size() < 7:
					continue
				var cls_s: String = str(rarr[1])
				if not weights.has(cls_s):
					continue
				var pts_enu: PackedVector2Array = _decode_vec2_list(rarr[6] as Array)
				if pts_enu.size() < 2:
					continue
				for idx: int in range(pts_enu.size()):
					pts_enu[idx] += chunk_world_off
				out.append({
					"pts_world": pts_enu,
					"weight": float(weights[cls_s]),
				})

	return out
