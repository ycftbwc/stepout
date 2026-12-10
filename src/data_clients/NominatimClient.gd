class_name NominatimClient
extends RefCounted

const SEARCH_URL := "https://nominatim.openstreetmap.org/search"
const REVERSE_URL := "https://nominatim.openstreetmap.org/reverse"
const HOST := "nominatim.openstreetmap.org"
const MIN_INTERVAL_MS := 1100
const HOME_FILENAME := "home_location.json"


static func build_search_url(query: String, limit: int = 5) -> String:
	return "%s?q=%s&format=jsonv2&limit=%d" % [SEARCH_URL, query.uri_encode(), maxi(1, limit)]


static func build_reverse_url(lat: float, lon: float) -> String:
	return "%s?lat=%.6f&lon=%.6f&format=jsonv2" % [REVERSE_URL, lat, lon]


static func parse_search_json(raw_text: String) -> Array[Dictionary]:
	var text: String = raw_text.strip_edges()
	if not text.begins_with("["):
		return []
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_ARRAY:
		return []
	var results: Array[Dictionary] = []
	for item_v: Variant in (parsed as Array):
		if typeof(item_v) == TYPE_DICTIONARY:
			results.append(item_v as Dictionary)
	return results


static func parse_reverse_json(raw_text: String) -> Dictionary:
	var text: String = raw_text.strip_edges()
	if not text.begins_with("{"):
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) == TYPE_DICTIONARY:
		return parsed as Dictionary
	return {}


static func search(http: RateLimitedHttp, query: String, limit: int = 5) -> Array[Dictionary]:
	if http == null or http.offline_mode:
		return []
	http.configure_host_interval(HOST, MIN_INTERVAL_MS)
	var resp: Dictionary = http.fetch_sync(build_search_url(query, limit))
	if not bool(resp.get("ok", false)):
		return []
	var raw_text: String = (resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
	return parse_search_json(raw_text)


static func reverse(http: RateLimitedHttp, lat: float, lon: float) -> Dictionary:
	if http == null or http.offline_mode:
		return {}
	http.configure_host_interval(HOST, MIN_INTERVAL_MS)
	var resp: Dictionary = http.fetch_sync(build_reverse_url(lat, lon))
	if not bool(resp.get("ok", false)):
		return {}
	var raw_text: String = (resp.get("body", PackedByteArray()) as PackedByteArray).get_string_from_utf8()
	return parse_reverse_json(raw_text)


static func save_home_location(config_dir: String, lat: float, lon: float, label: String) -> Error:
	var dir_err: Error = DirAccess.make_dir_recursive_absolute(config_dir)
	if dir_err != OK:
		return dir_err
	var path: String = config_dir.path_join(HOME_FILENAME)
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var payload: Dictionary = {
		"lat": lat,
		"lon": lon,
		"label": label,
	}
	f.store_string(JSON.stringify(payload))
	f.close()
	FileAccess.set_unix_permissions(
		path,
		FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER
	)
	return OK


static func load_home_location(config_dir: String) -> Dictionary:
	var path: String = config_dir.path_join(HOME_FILENAME)
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text: String = f.get_as_text().strip_edges()
	f.close()
	if not text.begins_with("{"):
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) == TYPE_DICTIONARY:
		return parsed as Dictionary
	return {}
