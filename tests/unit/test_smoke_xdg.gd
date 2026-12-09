extends GdUnitTestSuite

var _orig_config: String = ""
var _orig_data: String = ""
var _orig_cache: String = ""
var _orig_home: String = ""
var _temp_root: String = ""


func before_test() -> void:
	_orig_config = OS.get_environment("XDG_CONFIG_HOME")
	_orig_data = OS.get_environment("XDG_DATA_HOME")
	_orig_cache = OS.get_environment("XDG_CACHE_HOME")
	_orig_home = OS.get_environment("HOME")
	_temp_root = "/tmp/stepout_xdg_test_%d" % OS.get_process_id()


func after_test() -> void:
	OS.set_environment("XDG_CONFIG_HOME", _orig_config)
	OS.set_environment("XDG_DATA_HOME", _orig_data)
	OS.set_environment("XDG_CACHE_HOME", _orig_cache)
	OS.set_environment("HOME", _orig_home)
	if not _temp_root.is_empty() and DirAccess.dir_exists_absolute(_temp_root):
		_remove_dir_recursive(_temp_root)


func _remove_dir_recursive(path: String) -> void:
	var da := DirAccess.open(path)
	if da == null:
		return
	da.list_dir_begin()
	var item: String = da.get_next()
	while not item.is_empty():
		if item != "." and item != "..":
			var full: String = path.path_join(item)
			if da.current_is_dir():
				_remove_dir_recursive(full)
			else:
				DirAccess.remove_absolute(full)
		item = da.get_next()
	da.list_dir_end()
	DirAccess.remove_absolute(path)


func test_xdg_defaults_use_home() -> void:
	OS.set_environment("XDG_CONFIG_HOME", "")
	OS.set_environment("XDG_DATA_HOME", "")
	OS.set_environment("XDG_CACHE_HOME", "")
	OS.set_environment("HOME", "/tmp/stepout_test_home")

	assert_str(XdgPaths.get_config_dir()).is_equal("/tmp/stepout_test_home/.config/stepout")
	assert_str(XdgPaths.get_data_dir()).is_equal("/tmp/stepout_test_home/.local/share/stepout")
	assert_str(XdgPaths.get_cache_dir()).is_equal("/tmp/stepout_test_home/.cache/stepout")


func test_xdg_env_overrides_and_ensure_dirs() -> void:
	OS.set_environment("XDG_CONFIG_HOME", _temp_root.path_join("cfg"))
	OS.set_environment("XDG_DATA_HOME", _temp_root.path_join("dat"))
	OS.set_environment("XDG_CACHE_HOME", _temp_root.path_join("cac"))

	assert_str(XdgPaths.get_config_dir()).is_equal(_temp_root.path_join("cfg/stepout"))
	assert_str(XdgPaths.get_data_dir()).is_equal(_temp_root.path_join("dat/stepout"))
	assert_str(XdgPaths.get_cache_dir()).is_equal(_temp_root.path_join("cac/stepout"))
	assert_int(XdgPaths.ensure_dirs()).is_equal(OK)
	assert_bool(DirAccess.dir_exists_absolute(XdgPaths.get_cache_dir().path_join("chunks"))).is_true()
