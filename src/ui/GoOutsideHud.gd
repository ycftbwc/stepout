class_name GoOutsideHud
extends CanvasLayer

signal step_out_requested(lat: float, lon: float, unix_utc: int, offline: bool, preset_idx: int)
signal modal_toggled(is_open: bool)

@export var default_lat: float = 48.8566
@export var default_lon: float = 2.3522

var _http: RateLimitedHttp

var _corner_panel: PanelContainer
var _status_label: Label
var _attribution_label: Label
var _setup_button: Button
var _controls_panel: PanelContainer

var _modal_panel: PanelContainer
var _address_edit: LineEdit
var _search_button: Button
var _search_status_label: Label
var _lat_edit: LineEdit
var _lon_edit: LineEdit
var _now_button: Button
var _noon_button: Button
var _yesterday_button: Button
var _date_edit: LineEdit
var _hour_spin: SpinBox
var _offline_check: CheckButton
var _preset_option: OptionButton
var _step_out_button: Button
var _close_button: Button

var _current_unix_utc: int = 0
var _current_weather_label: String = "Clear"
var _current_temp_c: float = 17.6
var _current_status_badge: String = "Offline Fixture"


func _ready() -> void:
	layer = 50
	_current_unix_utc = int(Time.get_unix_time_from_system())
	_build_ui()
	_load_saved_home()
	_set_time_fields_from_unix(_current_unix_utc)
	_refresh_corner_bar()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo:
			if key_event.keycode == KEY_TAB:
				set_modal_visible(not is_modal_visible())
				get_viewport().set_input_as_handled()
			elif key_event.keycode == KEY_ESCAPE and is_modal_visible():
				set_modal_visible(false)
				get_viewport().set_input_as_handled()


func is_modal_visible() -> bool:
	return _modal_panel != null and _modal_panel.visible


func set_modal_visible(show_modal: bool) -> void:
	if _modal_panel != null:
		_modal_panel.visible = show_modal
		modal_toggled.emit(show_modal)


func set_status(unix_utc: int, weather_label: String, temp_c: float, is_offline: bool) -> void:
	var badge: String = "Offline Fixture" if is_offline else "Cached / Estimate"
	set_status_full(unix_utc, weather_label, temp_c, badge)


func set_status_full(unix_utc: int, weather_label: String, temp_c: float, status_badge: String) -> void:
	_current_unix_utc = unix_utc
	_current_weather_label = weather_label
	_current_temp_c = temp_c
	_current_status_badge = status_badge
	_refresh_corner_bar()


func _refresh_corner_bar() -> void:
	if _status_label != null:
		var dt: Dictionary = Time.get_datetime_dict_from_unix_time(_current_unix_utc)
		var time_str: String = "%04d-%02d-%02d %02d:%02d UTC" % [
			int(dt.get("year", 2026)),
			int(dt.get("month", 1)),
			int(dt.get("day", 1)),
			int(dt.get("hour", 12)),
			int(dt.get("minute", 0)),
		]
		_status_label.text = "%s | %s · %.1f°C" % [time_str, _current_weather_label, _current_temp_c]
	if _attribution_label != null:
		_attribution_label.text = "© OpenStreetMap · Open-Meteo (CC BY 4.0) | %s" % _current_status_badge


func _load_saved_home() -> void:
	var saved: Dictionary = NominatimClient.load_home_location(XdgPaths.get_config_dir())
	var lat: float = float(saved.get("lat", default_lat))
	var lon: float = float(saved.get("lon", default_lon))
	if _lat_edit != null:
		_lat_edit.text = "%.6f" % lat
	if _lon_edit != null:
		_lon_edit.text = "%.6f" % lon
	if _address_edit != null and saved.has("label"):
		_address_edit.text = str(saved["label"])


func _set_time_fields_from_unix(unix_utc: int) -> void:
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(unix_utc)
	if _date_edit != null:
		_date_edit.text = "%04d-%02d-%02d" % [
			int(dt.get("year", 2026)),
			int(dt.get("month", 1)),
			int(dt.get("day", 1)),
		]
	if _hour_spin != null:
		_hour_spin.value = float(int(dt.get("hour", 12)))


func _parse_selected_unix_utc() -> int:
	var date_str: String = _date_edit.text.strip_edges() if _date_edit != null else ""
	var parts: PackedStringArray = date_str.split("-", false)
	var hour_val: int = int(_hour_spin.value) if _hour_spin != null else 12
	if parts.size() == 3 and parts[0].is_valid_int() and parts[1].is_valid_int() and parts[2].is_valid_int():
		var dt: Dictionary = {
			"year": parts[0].to_int(),
			"month": clampi(parts[1].to_int(), 1, 12),
			"day": clampi(parts[2].to_int(), 1, 31),
			"hour": clampi(hour_val, 0, 23),
			"minute": 0,
			"second": 0,
		}
		return int(Time.get_unix_time_from_datetime_dict(dt))
	return int(Time.get_unix_time_from_system())


func _on_search_pressed() -> void:
	if _offline_check != null and _offline_check.button_pressed:
		if _search_status_label != null:
			_search_status_label.text = "Offline mode enabled; enter Lat/Lon manually."
		return
	var query: String = _address_edit.text.strip_edges() if _address_edit != null else ""
	if query.is_empty():
		if _search_status_label != null:
			_search_status_label.text = "Enter an address to search."
		return
	if _http == null:
		_http = RateLimitedHttp.new()
	_http.offline_mode = false
	var results: Array[Dictionary] = NominatimClient.search(_http, query, 1)
	if results.is_empty():
		if _search_status_label != null:
			_search_status_label.text = "No results found."
		return
	var first: Dictionary = results[0]
	var lat: float = float(first.get("lat", default_lat))
	var lon: float = float(first.get("lon", default_lon))
	if _lat_edit != null:
		_lat_edit.text = "%.6f" % lat
	if _lon_edit != null:
		_lon_edit.text = "%.6f" % lon
	if _search_status_label != null:
		_search_status_label.text = str(first.get("display_name", "Location found"))


func _on_now_pressed() -> void:
	_set_time_fields_from_unix(int(Time.get_unix_time_from_system()))


func _on_noon_pressed() -> void:
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(int(Time.get_unix_time_from_system()))
	dt["hour"] = 12
	dt["minute"] = 0
	dt["second"] = 0
	_set_time_fields_from_unix(int(Time.get_unix_time_from_datetime_dict(dt)))


func _on_yesterday_6pm_pressed() -> void:
	var yesterday_unix: int = int(Time.get_unix_time_from_system()) - 86400
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(yesterday_unix)
	dt["hour"] = 18
	dt["minute"] = 0
	dt["second"] = 0
	_set_time_fields_from_unix(int(Time.get_unix_time_from_datetime_dict(dt)))


func _on_step_out_pressed() -> void:
	var lat: float = default_lat
	var lon: float = default_lon
	if _lat_edit != null and _lat_edit.text.strip_edges().is_valid_float():
		lat = clampf(_lat_edit.text.strip_edges().to_float(), -85.0, 85.0)
	if _lon_edit != null and _lon_edit.text.strip_edges().is_valid_float():
		lon = clampf(_lon_edit.text.strip_edges().to_float(), -180.0, 180.0)

	var label: String = _address_edit.text.strip_edges() if _address_edit != null else ""
	NominatimClient.save_home_location(XdgPaths.get_config_dir(), lat, lon, label)

	var unix_utc: int = _parse_selected_unix_utc()
	var offline: bool = _offline_check.button_pressed if _offline_check != null else true
	var preset_idx: int = _preset_option.selected if _preset_option != null else 0

	set_status_full(unix_utc, _current_weather_label, _current_temp_c, "Loading...")
	set_modal_visible(false)
	step_out_requested.emit(lat, lon, unix_utc, offline, preset_idx)


func _build_ui() -> void:
	var bg_style: StyleBoxFlat = StyleBoxFlat.new()
	bg_style.bg_color = Color(0.078, 0.086, 0.102, 0.80) # #14161A @ 80% alpha
	bg_style.set_content_margin_all(10)
	bg_style.set_corner_radius_all(6)

	# Top-right compact HUD corner bar
	_corner_panel = PanelContainer.new()
	_corner_panel.anchor_left = 1.0
	_corner_panel.anchor_right = 1.0
	_corner_panel.anchor_top = 0.0
	_corner_panel.anchor_bottom = 0.0
	_corner_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_corner_panel.offset_left = -460.0
	_corner_panel.offset_right = -12.0
	_corner_panel.offset_top = 12.0
	_corner_panel.offset_bottom = 86.0
	_corner_panel.add_theme_stylebox_override("panel", bg_style)
	add_child(_corner_panel)

	var corner_vbox: VBoxContainer = VBoxContainer.new()
	_corner_panel.add_child(corner_vbox)

	var top_row: HBoxContainer = HBoxContainer.new()
	corner_vbox.add_child(top_row)

	_status_label = Label.new()
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(_status_label)

	_setup_button = Button.new()
	_setup_button.text = "Setup [Tab]"
	_setup_button.pressed.connect(func() -> void: set_modal_visible(not is_modal_visible()))
	top_row.add_child(_setup_button)

	_attribution_label = Label.new()
	_attribution_label.add_theme_font_size_override("font_size", 11)
	_attribution_label.modulate = Color(0.82, 0.82, 0.80, 0.9)
	corner_vbox.add_child(_attribution_label)

	# Bottom-left compact controls bar
	var controls_style: StyleBoxFlat = StyleBoxFlat.new()
	controls_style.bg_color = Color(0.078, 0.086, 0.102, 0.65)
	controls_style.set_content_margin_all(6)
	controls_style.set_corner_radius_all(4)

	_controls_panel = PanelContainer.new()
	_controls_panel.anchor_left = 0.0
	_controls_panel.anchor_right = 0.0
	_controls_panel.anchor_top = 1.0
	_controls_panel.anchor_bottom = 1.0
	_controls_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_controls_panel.offset_left = 12.0
	_controls_panel.offset_right = 680.0
	_controls_panel.offset_top = -38.0
	_controls_panel.offset_bottom = -10.0
	_controls_panel.add_theme_stylebox_override("panel", controls_style)
	add_child(_controls_panel)

	var controls_lbl: Label = Label.new()
	controls_lbl.text = "WASD Walk · Shift Sprint · C Crouch · Space Jump · RMB Drag Orbit · Scroll Zoom · Tab Setup · F3 Stats"
	controls_lbl.add_theme_font_size_override("font_size", 11)
	controls_lbl.modulate = Color(0.88, 0.88, 0.86, 0.9)
	_controls_panel.add_child(controls_lbl)

	# Center setup modal panel
	_modal_panel = PanelContainer.new()
	_modal_panel.visible = false
	_modal_panel.anchor_left = 0.5
	_modal_panel.anchor_right = 0.5
	_modal_panel.anchor_top = 0.5
	_modal_panel.anchor_bottom = 0.5
	_modal_panel.offset_left = -240.0
	_modal_panel.offset_right = 240.0
	_modal_panel.offset_top = -190.0
	_modal_panel.offset_bottom = 190.0
	_modal_panel.add_theme_stylebox_override("panel", bg_style)
	add_child(_modal_panel)

	var modal_vbox: VBoxContainer = VBoxContainer.new()
	modal_vbox.add_theme_constant_override("separation", 8)
	_modal_panel.add_child(modal_vbox)

	var title_lbl: Label = Label.new()
	title_lbl.text = "Go Outside Setup"
	modal_vbox.add_child(title_lbl)

	var addr_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(addr_row)

	_address_edit = LineEdit.new()
	_address_edit.placeholder_text = "Address or neighborhood..."
	_address_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	addr_row.add_child(_address_edit)

	_search_button = Button.new()
	_search_button.text = "Search Address"
	_search_button.pressed.connect(_on_search_pressed)
	addr_row.add_child(_search_button)

	_search_status_label = Label.new()
	_search_status_label.add_theme_font_size_override("font_size", 11)
	modal_vbox.add_child(_search_status_label)

	var coord_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(coord_row)

	var lat_lbl: Label = Label.new()
	lat_lbl.text = "Lat:"
	coord_row.add_child(lat_lbl)

	_lat_edit = LineEdit.new()
	_lat_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	coord_row.add_child(_lat_edit)

	var lon_lbl: Label = Label.new()
	lon_lbl.text = "Lon:"
	coord_row.add_child(lon_lbl)

	_lon_edit = LineEdit.new()
	_lon_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	coord_row.add_child(_lon_edit)

	var time_btn_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(time_btn_row)

	_now_button = Button.new()
	_now_button.text = "Now"
	_now_button.pressed.connect(_on_now_pressed)
	time_btn_row.add_child(_now_button)

	_noon_button = Button.new()
	_noon_button.text = "Daylight (Noon)"
	_noon_button.pressed.connect(_on_noon_pressed)
	time_btn_row.add_child(_noon_button)

	_yesterday_button = Button.new()
	_yesterday_button.text = "Yesterday 6 PM"
	_yesterday_button.pressed.connect(_on_yesterday_6pm_pressed)
	time_btn_row.add_child(_yesterday_button)

	var custom_time_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(custom_time_row)

	var date_lbl: Label = Label.new()
	date_lbl.text = "UTC Date:"
	custom_time_row.add_child(date_lbl)

	_date_edit = LineEdit.new()
	_date_edit.placeholder_text = "YYYY-MM-DD"
	_date_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_time_row.add_child(_date_edit)

	var hour_lbl: Label = Label.new()
	hour_lbl.text = "Hour:"
	custom_time_row.add_child(hour_lbl)

	_hour_spin = SpinBox.new()
	_hour_spin.min_value = 0.0
	_hour_spin.max_value = 23.0
	_hour_spin.step = 1.0
	custom_time_row.add_child(_hour_spin)

	var opts_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(opts_row)

	_offline_check = CheckButton.new()
	_offline_check.text = "Offline Mode"
	_offline_check.button_pressed = true
	opts_row.add_child(_offline_check)

	var preset_lbl: Label = Label.new()
	preset_lbl.text = "Quality:"
	opts_row.add_child(preset_lbl)

	_preset_option = OptionButton.new()
	_preset_option.add_item("Low", 0)
	_preset_option.add_item("Medium", 1)
	_preset_option.add_item("High", 2)
	_preset_option.add_item("Auto", 3)
	_preset_option.selected = 0
	opts_row.add_child(_preset_option)

	var action_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(action_row)

	_step_out_button = Button.new()
	_step_out_button.text = "Step Out"
	_step_out_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_step_out_button.pressed.connect(_on_step_out_pressed)
	action_row.add_child(_step_out_button)

	_close_button = Button.new()
	_close_button.text = "Close"
	_close_button.pressed.connect(func() -> void: set_modal_visible(false))
	action_row.add_child(_close_button)
