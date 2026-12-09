class_name XdgPaths
extends RefCounted

const APP_SLUG := "stepout"


static func _resolve_base(env_var: String, home_fallback_rel: String) -> String:
	var val: String = OS.get_environment(env_var).strip_edges()
	if val.is_empty() or not val.is_absolute_path():
		var home: String = OS.get_environment("HOME").strip_edges()
		if home.is_empty():
			home = OS.get_user_data_dir()
		return home.path_join(home_fallback_rel)
	return val


static func get_config_dir() -> String:
	return _resolve_base("XDG_CONFIG_HOME", ".config").path_join(APP_SLUG)


static func get_data_dir() -> String:
	return _resolve_base("XDG_DATA_HOME", ".local/share").path_join(APP_SLUG)


static func get_cache_dir() -> String:
	return _resolve_base("XDG_CACHE_HOME", ".cache").path_join(APP_SLUG)


static func ensure_dirs() -> Error:
	var dirs: PackedStringArray = PackedStringArray([
		get_config_dir(),
		get_data_dir().path_join("saves"),
		get_data_dir().path_join("trips"),
		get_data_dir().path_join("mods"),
		get_cache_dir().path_join("chunks"),
		get_cache_dir().path_join("raw_osm"),
		get_cache_dir().path_join("raw_dem"),
		get_cache_dir().path_join("raw_gtfs"),
		get_cache_dir().path_join("raw_weather"),
	])
	for d: String in dirs:
		var err: Error = DirAccess.make_dir_recursive_absolute(d)
		if err != OK:
			return err
	return OK
