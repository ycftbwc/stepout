class_name GoOutsideHud
extends CanvasLayer

signal step_out_requested(lat: float, lon: float, unix_utc: int, offline: bool, preset_idx: int)
signal modal_toggled(is_open: bool)
signal retry_live_osm_requested
signal fallback_offline_requested
signal interact_pressed
signal touch_mode_toggled(enabled: bool)
signal adana_district_selected(idx: int)
signal start_gig_pressed

@export var default_lat: float = 48.8566
@export var default_lon: float = 2.3522

var _http: RateLimitedHttp
var _search_gen: int = 0
var _theme: Theme

# Top-left real-world street & GPS plaque
var _top_left_panel: PanelContainer
var _street_label: Label
var _place_gps_label: Label
var _explorer_label: Label
var _stats_label: Label

# Top-center compass & weather pill
var _top_center_panel: PanelContainer
var _compass_label: Label
var _weather_pill_label: Label

# Top-right location pill
var _top_right_panel: PanelContainer
var _setup_button: Button
var _badge_label: Label
var _wanted_label: Label

# Bottom-left auto-fading controls hint
var _controls_panel: PanelContainer
var _controls_timer: float = 0.0
var _controls_auto_hidden: bool = false
var _controls_user_forced: bool = false

# Bottom-center contextual stamina bar
var _stamina_panel: PanelContainer
var _stamina_bar: ProgressBar

# Bottom-center interactive prompt pill
var _interact_panel: PanelContainer
var _interact_button: Button

# Bottom-right minimap & attribution watermark
var _minimap: MinimapWidget
var _attribution_label: Label
var _vehicle_panel: PanelContainer
var _vehicle_label: Label

# Top-center honest OSM error banner
var _error_banner: PanelContainer
var _error_title_label: Label
var _error_detail_label: Label

# Full-screen reveal fade & location toast
var _fade_rect: ColorRect
var _fade_tween: Tween
var _toast_panel: PanelContainer
var _toast_label: Label
var _toast_tween: Tween

# Setup modal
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
var _touch_check: CheckButton
var _preset_option: OptionButton
var _district_option: OptionButton
var _step_out_button: Button
var _close_button: Button

var _current_unix_utc: int = 0
var _current_weather_label: String = "Clear"
var _current_temp_c: float = 17.6
var _current_status_badge: String = "Offline Fixture"


func _ready() -> void:
	layer = 50
	_current_unix_utc = int(Time.get_unix_time_from_system())
	_theme = _build_dark_glass_theme()
	_build_ui()
	_load_saved_home()
	_set_time_fields_from_unix(_current_unix_utc)
	_refresh_corner_bar()
	set_compass_yaw(0.0)


func _exit_tree() -> void:
	_search_gen += 1


func _process(delta: float) -> void:
	if _controls_panel == null or _controls_user_forced or _controls_auto_hidden:
		return
	_controls_timer += delta
	if _controls_timer >= 8.0:
		_controls_auto_hidden = true
		var tw: Tween = create_tween()
		tw.tween_property(_controls_panel, "modulate:a", 0.0, 0.45)
		tw.tween_callback(func() -> void:
			if _controls_panel != null and _controls_auto_hidden:
				_controls_panel.visible = false
		)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo:
			if key_event.keycode == KEY_TAB:
				toggle_modal()
				get_viewport().set_input_as_handled()
			elif key_event.keycode == KEY_ESCAPE and is_modal_open():
				set_modal_visible(false)
				get_viewport().set_input_as_handled()
			elif key_event.keycode == KEY_H and not is_modal_open():
				_toggle_controls_hint()
				get_viewport().set_input_as_handled()


func _toggle_controls_hint() -> void:
	if _controls_panel == null:
		return
	_controls_user_forced = true
	if _controls_panel.visible and _controls_panel.modulate.a > 0.1:
		_controls_panel.visible = false
	else:
		_controls_panel.visible = true
		_controls_panel.modulate.a = 1.0


func is_modal_visible() -> bool:
	return _modal_panel != null and _modal_panel.visible


func is_modal_open() -> bool:
	return is_modal_visible()


func toggle_modal() -> void:
	set_modal_visible(not is_modal_visible())


func set_modal_visible(show_modal: bool) -> void:
	if _modal_panel != null:
		_modal_panel.visible = show_modal
		if not show_modal and is_inside_tree() and get_viewport() != null:
			var focus_owner: Control = get_viewport().gui_get_focus_owner()
			if focus_owner != null:
				focus_owner.release_focus()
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


func set_live_location(ctx: Dictionary) -> void:
	if _street_label == null or _place_gps_label == null:
		return
	var street: String = str(ctx.get("street", "")).strip_edges()
	var near_poi: String = str(ctx.get("near_poi", "")).strip_edges()
	var place: String = str(ctx.get("place", "Châtelet · Paris, FR")).strip_edges()
	var lat: float = float(ctx.get("lat", default_lat))
	var lon: float = float(ctx.get("lon", default_lon))
	var local_unix: int = int(ctx.get("local_unix", _current_unix_utc))
	var tz_h: int = int(ctx.get("tz_hours", 0))

	if not street.is_empty() and not near_poi.is_empty():
		_street_label.text = "%s · Near %s" % [street, near_poi]
	elif not street.is_empty():
		_street_label.text = street
	elif not near_poi.is_empty():
		_street_label.text = "Near %s" % near_poi
	else:
		_street_label.text = place

	var lat_hem: String = "N" if lat >= 0.0 else "S"
	var lon_hem: String = "E" if lon >= 0.0 else "W"
	var ldt: Dictionary = Time.get_datetime_dict_from_unix_time(local_unix)
	var tz_str: String = "UTC" if tz_h == 0 else ("UTC+%d" % tz_h if tz_h > 0 else "UTC%d" % tz_h)
	_place_gps_label.text = "%s · %.4f°%s %.4f°%s · %02d:%02d (%s)" % [
		place,
		absf(lat), lat_hem,
		absf(lon), lon_hem,
		int(ldt.get("hour", 12)), int(ldt.get("minute", 0)),
		tz_str,
	]


func set_compass_yaw(yaw_rad: float) -> void:
	if _compass_label == null:
		return
	const DIRS: Array[String] = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var deg: float = fposmod(rad_to_deg(-yaw_rad), 360.0)
	var idx: int = int(round(deg / 45.0)) % 8
	var prev_idx: int = (idx + 7) % 8
	var next_idx: int = (idx + 1) % 8
	_compass_label.text = "%s · [ %s ] · %s" % [DIRS[prev_idx], DIRS[idx], DIRS[next_idx]]


func set_stamina(pct: float) -> void:
	if _stamina_panel == null or _stamina_bar == null:
		return
	var clamped: float = clampf(pct, 0.0, 100.0)
	_stamina_bar.value = clamped
	var should_show: bool = clamped < 99.0
	_stamina_panel.visible = should_show


func update_minimap(snap: Dictionary, yaw_rad: float) -> void:
	if _minimap != null:
		_minimap.update_snapshot(snap, yaw_rad)


func set_interact_prompt(text_str: String) -> void:
	if _interact_panel == null or _interact_button == null:
		return
	var clean: String = text_str.strip_edges()
	if clean.is_empty():
		_interact_panel.visible = false
	else:
		_interact_button.text = "[E] %s" % clean
		_interact_panel.visible = true


func set_explorer_stats(places_count: int, distance_m: float) -> void:
	if _explorer_label == null:
		return
	if distance_m < 5.0 and places_count <= 0:
		_explorer_label.visible = false
		return
	_explorer_label.visible = true
	_explorer_label.text = "Explored: %d places · %.0f m" % [places_count, distance_m]


func set_player_sandbox_stats(health: float, cash: int, wanted_stars: int, evading: bool, gig_text: String = "") -> void:
	if _stats_label != null:
		var base_txt: String = "HP %d · ₺%d" % [int(roundf(clampf(health, 0.0, 100.0))), cash]
		if not gig_text.is_empty():
			base_txt += " · " + gig_text
		_stats_label.text = base_txt
	if _wanted_label != null:
		var stars: int = clampi(wanted_stars, 0, 5)
		if stars <= 0:
			_wanted_label.visible = false
		else:
			_wanted_label.visible = true
			var s: String = ""
			for i: int in range(stars):
				s += "★"
			if evading:
				s += " (Evading)"
				_wanted_label.modulate = Color(0.95, 0.80, 0.32, 1.0)
			else:
				_wanted_label.modulate = Color(1.0, 0.32, 0.28, 1.0)
			_wanted_label.text = s


func set_vehicle_hud(in_vehicle: bool, vehicle_name: String, speed_kmh: float, station_name: String) -> void:
	if _vehicle_panel == null or _vehicle_label == null:
		return
	if not in_vehicle:
		_vehicle_panel.visible = false
		return
	_vehicle_panel.visible = true
	var radio_txt: String = station_name if not station_name.is_empty() else "Radio Off"
	_vehicle_label.text = "%s · %d km/h · ♪ %s" % [vehicle_name, int(roundf(speed_kmh)), radio_txt]


func populate_adana_districts(districts: Array) -> void:
	if _district_option == null:
		return
	_district_option.clear()
	for i: int in range(districts.size()):
		var item: Variant = districts[i]
		var d_name: String = ""
		if item is Dictionary:
			d_name = str((item as Dictionary).get("name", "District %d" % (i + 1)))
		else:
			d_name = str(item)
		_district_option.add_item(d_name, i)
	if _district_option.item_count > 0:
		_district_option.selected = 0


func show_osm_error(title: String, detail: String) -> void:
	if _error_banner == null:
		return
	if _error_title_label != null:
		_error_title_label.text = title
	if _error_detail_label != null:
		_error_detail_label.text = detail
	_error_banner.visible = true


func hide_osm_error() -> void:
	if _error_banner != null:
		_error_banner.visible = false


func set_offline_default(is_off: bool) -> void:
	if _offline_check != null:
		_offline_check.button_pressed = is_off


func play_reveal_fade() -> void:
	if _fade_rect == null:
		return
	if _fade_tween != null and _fade_tween.is_running():
		_fade_tween.kill()
	_fade_rect.visible = true
	_fade_rect.color = Color(0.04, 0.05, 0.06, 1.0)
	_fade_tween = create_tween()
	_fade_tween.tween_property(_fade_rect, "color:a", 0.0, 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_fade_tween.tween_callback(func() -> void:
		if _fade_rect != null:
			_fade_rect.visible = false
	)


func show_location_toast(title: String) -> void:
	if _toast_panel == null or _toast_label == null:
		return
	if _toast_tween != null and _toast_tween.is_running():
		_toast_tween.kill()
	_toast_label.text = title
	_toast_panel.visible = true
	_toast_panel.modulate.a = 0.0
	_toast_tween = create_tween()
	_toast_tween.tween_property(_toast_panel, "modulate:a", 1.0, 0.25)
	_toast_tween.tween_interval(2.4)
	_toast_tween.tween_property(_toast_panel, "modulate:a", 0.0, 0.45)
	_toast_tween.tween_callback(func() -> void:
		if _toast_panel != null:
			_toast_panel.visible = false
	)


func _refresh_corner_bar() -> void:
	if _weather_pill_label != null:
		var dt: Dictionary = Time.get_datetime_dict_from_unix_time(_current_unix_utc)
		var time_str: String = "%02d:%02d UTC" % [
			int(dt.get("hour", 12)),
			int(dt.get("minute", 0)),
		]
		_weather_pill_label.text = "%s · %.1f°C %s" % [time_str, _current_temp_c, _current_weather_label]
	if _badge_label != null:
		_badge_label.text = _current_status_badge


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
	_http.configure_host_interval("nominatim.openstreetmap.org", 1000)

	_search_gen += 1
	var gen: int = _search_gen
	if _search_button != null:
		_search_button.disabled = true
	if _search_status_label != null:
		_search_status_label.text = "Searching..."

	var http_ref: RateLimitedHttp = _http
	WorkerThreadPool.add_task(func() -> void:
		var results: Array[Dictionary] = NominatimClient.search(http_ref, query, 1)
		call_deferred("_on_search_completed", gen, results)
	)


func _on_search_completed(gen: int, results: Array[Dictionary]) -> void:
	if gen != _search_gen or not is_inside_tree():
		return
	if _search_button != null:
		_search_button.disabled = false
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

	if _street_label != null:
		_street_label.text = "Locating district..."
	set_status_full(unix_utc, _current_weather_label, _current_temp_c, "Loading...")
	set_modal_visible(false)
	step_out_requested.emit(lat, lon, unix_utc, offline, preset_idx)


func _make_glass_style(bg_col: Color, border_col: Color, radius: int, pad_x: int, pad_y: int) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg_col
	sb.border_color = border_col
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = float(pad_x)
	sb.content_margin_right = float(pad_x)
	sb.content_margin_top = float(pad_y)
	sb.content_margin_bottom = float(pad_y)
	return sb


func _build_dark_glass_theme() -> Theme:
	var t: Theme = Theme.new()
	var glass_bg: Color = Color(0.063, 0.075, 0.094, 0.847) # #101318D8
	var border_col: Color = Color(1.0, 1.0, 1.0, 0.102)     # #FFFFFF1A
	var ctrl_bg: Color = Color(0.11, 0.13, 0.165, 0.90)
	var ctrl_hover: Color = Color(0.16, 0.185, 0.23, 0.95)
	var ctrl_press: Color = Color(0.08, 0.095, 0.12, 0.95)
	var text_col: Color = Color(0.93, 0.94, 0.96, 1.0)

	t.set_color("font_color", "Label", text_col)
	t.set_font_size("font_size", "Label", 13)

	var panel_sb: StyleBoxFlat = _make_glass_style(glass_bg, border_col, 6, 12, 8)
	t.set_stylebox("panel", "PanelContainer", panel_sb)

	var btn_norm: StyleBoxFlat = _make_glass_style(ctrl_bg, border_col, 6, 10, 6)
	var btn_hover: StyleBoxFlat = _make_glass_style(ctrl_hover, Color(1.0, 1.0, 1.0, 0.22), 6, 10, 6)
	var btn_press: StyleBoxFlat = _make_glass_style(ctrl_press, Color(1.0, 1.0, 1.0, 0.18), 6, 10, 6)
	for cls_name: String in ["Button", "OptionButton", "CheckButton"]:
		t.set_stylebox("normal", cls_name, btn_norm)
		t.set_stylebox("hover", cls_name, btn_hover)
		t.set_stylebox("pressed", cls_name, btn_press)
		t.set_stylebox("focus", cls_name, btn_hover)
		t.set_color("font_color", cls_name, text_col)
		t.set_color("font_hover_color", cls_name, Color.WHITE)
		t.set_font_size("font_size", cls_name, 13)

	var edit_norm: StyleBoxFlat = _make_glass_style(Color(0.045, 0.055, 0.07, 0.92), border_col, 6, 8, 5)
	var edit_focus: StyleBoxFlat = _make_glass_style(Color(0.055, 0.065, 0.085, 0.95), Color(0.91, 0.659, 0.353, 0.65), 6, 8, 5)
	t.set_stylebox("normal", "LineEdit", edit_norm)
	t.set_stylebox("focus", "LineEdit", edit_focus)
	t.set_color("font_color", "LineEdit", text_col)
	t.set_font_size("font_size", "LineEdit", 13)

	t.set_stylebox("panel", "PopupMenu", panel_sb)
	t.set_stylebox("hover", "PopupMenu", btn_hover)
	t.set_color("font_color", "PopupMenu", text_col)
	t.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	t.set_font_size("font_size", "PopupMenu", 13)

	return t


func _build_ui() -> void:
	# Top-left real-world street, neighborhood, GPS & local solar time plaque
	_top_left_panel = PanelContainer.new()
	_top_left_panel.theme = _theme
	_top_left_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_left_panel.anchor_left = 0.0
	_top_left_panel.anchor_right = 0.0
	_top_left_panel.anchor_top = 0.0
	_top_left_panel.anchor_bottom = 0.0
	_top_left_panel.offset_left = 12.0
	_top_left_panel.offset_top = 12.0
	add_child(_top_left_panel)

	var tl_vbox: VBoxContainer = VBoxContainer.new()
	tl_vbox.add_theme_constant_override("separation", 2)
	_top_left_panel.add_child(tl_vbox)

	_street_label = Label.new()
	_street_label.text = ""
	_street_label.add_theme_font_size_override("font_size", 13)
	_street_label.modulate = Color(0.95, 0.80, 0.48, 1.0)
	tl_vbox.add_child(_street_label)

	_place_gps_label = Label.new()
	_place_gps_label.text = "Adana · Seyhan, TR"
	_place_gps_label.add_theme_font_size_override("font_size", 11)
	_place_gps_label.modulate = Color(0.84, 0.87, 0.91, 0.90)
	tl_vbox.add_child(_place_gps_label)

	_explorer_label = Label.new()
	_explorer_label.visible = false
	_explorer_label.text = ""
	_explorer_label.add_theme_font_size_override("font_size", 11)
	_explorer_label.modulate = Color(0.72, 0.88, 0.78, 0.92)
	tl_vbox.add_child(_explorer_label)

	_stats_label = Label.new()
	_stats_label.text = "HP 100 · ₺250"
	_stats_label.add_theme_font_size_override("font_size", 11)
	_stats_label.modulate = Color(0.92, 0.94, 0.96, 0.95)
	tl_vbox.add_child(_stats_label)

	# Top-center compass + weather pill
	_top_center_panel = PanelContainer.new()
	_top_center_panel.theme = _theme
	_top_center_panel.anchor_left = 0.5
	_top_center_panel.anchor_right = 0.5
	_top_center_panel.anchor_top = 0.0
	_top_center_panel.anchor_bottom = 0.0
	_top_center_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_top_center_panel.offset_top = 12.0
	_top_center_panel.offset_bottom = 48.0
	add_child(_top_center_panel)

	var tc_hbox: HBoxContainer = HBoxContainer.new()
	tc_hbox.add_theme_constant_override("separation", 14)
	_top_center_panel.add_child(tc_hbox)

	_compass_label = Label.new()
	_compass_label.text = "NW · [ N ] · NE"
	_compass_label.add_theme_font_size_override("font_size", 12)
	_compass_label.modulate = Color(0.91, 0.659, 0.353, 0.95)
	tc_hbox.add_child(_compass_label)

	_weather_pill_label = Label.new()
	_weather_pill_label.text = "12:00 UTC · 18.0°C Clear"
	_weather_pill_label.add_theme_font_size_override("font_size", 12)
	tc_hbox.add_child(_weather_pill_label)

	# Top-right compact location pill
	_top_right_panel = PanelContainer.new()
	_top_right_panel.theme = _theme
	_top_right_panel.anchor_left = 1.0
	_top_right_panel.anchor_right = 1.0
	_top_right_panel.anchor_top = 0.0
	_top_right_panel.anchor_bottom = 0.0
	_top_right_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_top_right_panel.offset_right = -12.0
	_top_right_panel.offset_top = 12.0
	add_child(_top_right_panel)

	var tr_hbox: HBoxContainer = HBoxContainer.new()
	tr_hbox.add_theme_constant_override("separation", 10)
	_top_right_panel.add_child(tr_hbox)

	_wanted_label = Label.new()
	_wanted_label.visible = false
	_wanted_label.text = ""
	_wanted_label.add_theme_font_size_override("font_size", 13)
	_wanted_label.modulate = Color(1.0, 0.32, 0.28, 1.0)
	tr_hbox.add_child(_wanted_label)

	_badge_label = Label.new()
	_badge_label.add_theme_font_size_override("font_size", 11)
	_badge_label.modulate = Color(0.78, 0.80, 0.84, 0.85)
	tr_hbox.add_child(_badge_label)

	_setup_button = Button.new()
	_setup_button.text = "Location [Tab]"
	_setup_button.focus_mode = Control.FOCUS_NONE
	_setup_button.pressed.connect(toggle_modal)
	tr_hbox.add_child(_setup_button)

	# Bottom-left auto-fading controls hint
	_controls_panel = PanelContainer.new()
	_controls_panel.theme = _theme
	_controls_panel.anchor_left = 0.0
	_controls_panel.anchor_right = 0.0
	_controls_panel.anchor_top = 1.0
	_controls_panel.anchor_bottom = 1.0
	_controls_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_controls_panel.offset_left = 12.0
	_controls_panel.offset_bottom = -12.0
	add_child(_controls_panel)

	var controls_lbl: Label = Label.new()
	controls_lbl.text = "WASD Move/Drive · F Car · G Horn/Siren · R Radio · Space Brake/Jump · V Cam · H Hints · Tab Map"
	controls_lbl.add_theme_font_size_override("font_size", 11)
	controls_lbl.modulate = Color(0.86, 0.88, 0.90, 0.9)
	_controls_panel.add_child(controls_lbl)

	# Bottom-center contextual 4px stamina bar
	_stamina_panel = PanelContainer.new()
	_stamina_panel.visible = false
	_stamina_panel.anchor_left = 0.5
	_stamina_panel.anchor_right = 0.5
	_stamina_panel.anchor_top = 1.0
	_stamina_panel.anchor_bottom = 1.0
	_stamina_panel.offset_left = -110.0
	_stamina_panel.offset_right = 110.0
	_stamina_panel.offset_top = -24.0
	_stamina_panel.offset_bottom = -16.0
	_stamina_panel.add_theme_stylebox_override("panel", _make_glass_style(Color(0.06, 0.07, 0.09, 0.7), Color(1, 1, 1, 0.12), 2, 2, 2))
	add_child(_stamina_panel)

	_stamina_bar = ProgressBar.new()
	_stamina_bar.min_value = 0.0
	_stamina_bar.max_value = 100.0
	_stamina_bar.value = 100.0
	_stamina_bar.show_percentage = false
	_stamina_bar.custom_minimum_size = Vector2(216.0, 4.0)
	var fill_sb: StyleBoxFlat = StyleBoxFlat.new()
	fill_sb.bg_color = Color(0.91, 0.659, 0.353, 0.95)
	fill_sb.set_corner_radius_all(2)
	_stamina_bar.add_theme_stylebox_override("fill", fill_sb)
	var bg_bar_sb: StyleBoxFlat = StyleBoxFlat.new()
	bg_bar_sb.bg_color = Color(1.0, 1.0, 1.0, 0.1)
	_stamina_bar.add_theme_stylebox_override("background", bg_bar_sb)
	_stamina_panel.add_child(_stamina_bar)

	# Bottom-center interactive [E] prompt pill
	_interact_panel = PanelContainer.new()
	_interact_panel.theme = _theme
	_interact_panel.visible = false
	_interact_panel.anchor_left = 0.5
	_interact_panel.anchor_right = 0.5
	_interact_panel.anchor_top = 1.0
	_interact_panel.anchor_bottom = 1.0
	_interact_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_interact_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_interact_panel.offset_bottom = -42.0
	add_child(_interact_panel)

	_interact_button = Button.new()
	_interact_button.text = "[E] Use"
	_interact_button.focus_mode = Control.FOCUS_NONE
	_interact_button.pressed.connect(func() -> void: interact_pressed.emit())
	_interact_panel.add_child(_interact_button)

	# Bottom-right vehicle HUD pill above minimap
	_vehicle_panel = PanelContainer.new()
	_vehicle_panel.theme = _theme
	_vehicle_panel.visible = false
	_vehicle_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vehicle_panel.anchor_left = 1.0
	_vehicle_panel.anchor_right = 1.0
	_vehicle_panel.anchor_top = 1.0
	_vehicle_panel.anchor_bottom = 1.0
	_vehicle_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_vehicle_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_vehicle_panel.offset_right = -12.0
	_vehicle_panel.offset_bottom = -186.0
	add_child(_vehicle_panel)

	_vehicle_label = Label.new()
	_vehicle_label.text = ""
	_vehicle_label.add_theme_font_size_override("font_size", 11)
	_vehicle_label.modulate = Color(0.95, 0.85, 0.55, 0.96)
	_vehicle_panel.add_child(_vehicle_label)

	# Bottom-right minimap above attribution watermark
	_minimap = MinimapWidget.new()
	_minimap.anchor_left = 1.0
	_minimap.anchor_right = 1.0
	_minimap.anchor_top = 1.0
	_minimap.anchor_bottom = 1.0
	_minimap.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_minimap.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_minimap.offset_right = -12.0
	_minimap.offset_bottom = -30.0
	_minimap.offset_left = -162.0
	_minimap.offset_top = -180.0
	add_child(_minimap)

	# Bottom-right low-opacity attribution watermark
	_attribution_label = Label.new()
	_attribution_label.text = "© OpenStreetMap · Open-Meteo CC BY 4.0"
	_attribution_label.anchor_left = 1.0
	_attribution_label.anchor_right = 1.0
	_attribution_label.anchor_top = 1.0
	_attribution_label.anchor_bottom = 1.0
	_attribution_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_attribution_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_attribution_label.offset_right = -12.0
	_attribution_label.offset_bottom = -10.0
	_attribution_label.add_theme_font_size_override("font_size", 10)
	_attribution_label.modulate = Color(1.0, 1.0, 1.0, 0.55)
	add_child(_attribution_label)

	# Location toast
	_toast_panel = PanelContainer.new()
	_toast_panel.theme = _theme
	_toast_panel.visible = false
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.anchor_left = 0.5
	_toast_panel.anchor_right = 0.5
	_toast_panel.anchor_top = 0.14
	_toast_panel.anchor_bottom = 0.14
	_toast_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	add_child(_toast_panel)

	_toast_label = Label.new()
	_toast_label.add_theme_font_size_override("font_size", 14)
	_toast_panel.add_child(_toast_label)

	# Top-center honest OSM error banner (below compass)
	_error_banner = PanelContainer.new()
	_error_banner.theme = _theme
	_error_banner.visible = false
	_error_banner.anchor_left = 0.5
	_error_banner.anchor_right = 0.5
	_error_banner.anchor_top = 0.0
	_error_banner.anchor_bottom = 0.0
	_error_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_error_banner.offset_top = 56.0
	_error_banner.add_theme_stylebox_override("panel", _make_glass_style(Color(0.16, 0.07, 0.07, 0.90), Color(0.95, 0.42, 0.38, 0.55), 6, 12, 8))
	add_child(_error_banner)

	var err_vbox: VBoxContainer = VBoxContainer.new()
	err_vbox.add_theme_constant_override("separation", 4)
	_error_banner.add_child(err_vbox)

	_error_title_label = Label.new()
	_error_title_label.text = "Live OSM Error"
	_error_title_label.add_theme_font_size_override("font_size", 13)
	_error_title_label.modulate = Color(1.0, 0.78, 0.72, 1.0)
	err_vbox.add_child(_error_title_label)

	_error_detail_label = Label.new()
	_error_detail_label.text = ""
	_error_detail_label.add_theme_font_size_override("font_size", 11)
	_error_detail_label.modulate = Color(0.92, 0.88, 0.88, 0.92)
	err_vbox.add_child(_error_detail_label)

	var err_btn_row: HBoxContainer = HBoxContainer.new()
	err_btn_row.add_theme_constant_override("separation", 8)
	err_vbox.add_child(err_btn_row)

	var retry_btn: Button = Button.new()
	retry_btn.text = "Retry Live OSM"
	retry_btn.focus_mode = Control.FOCUS_NONE
	retry_btn.pressed.connect(func() -> void: retry_live_osm_requested.emit())
	err_btn_row.add_child(retry_btn)

	var offline_btn: Button = Button.new()
	offline_btn.text = "Offline Sample"
	offline_btn.focus_mode = Control.FOCUS_NONE
	offline_btn.pressed.connect(func() -> void: fallback_offline_requested.emit())
	err_btn_row.add_child(offline_btn)

	var setup_err_btn: Button = Button.new()
	setup_err_btn.text = "Setup [Tab]"
	setup_err_btn.focus_mode = Control.FOCUS_NONE
	setup_err_btn.pressed.connect(func() -> void: set_modal_visible(true))
	err_btn_row.add_child(setup_err_btn)

	# Center setup modal panel
	_modal_panel = PanelContainer.new()
	_modal_panel.theme = _theme
	_modal_panel.visible = false
	_modal_panel.anchor_left = 0.5
	_modal_panel.anchor_right = 0.5
	_modal_panel.anchor_top = 0.5
	_modal_panel.anchor_bottom = 0.5
	_modal_panel.offset_left = -250.0
	_modal_panel.offset_right = 250.0
	_modal_panel.offset_top = -220.0
	_modal_panel.offset_bottom = 220.0
	add_child(_modal_panel)

	var modal_vbox: VBoxContainer = VBoxContainer.new()
	modal_vbox.add_theme_constant_override("separation", 8)
	_modal_panel.add_child(modal_vbox)

	var title_lbl: Label = Label.new()
	title_lbl.text = "Go Outside Setup"
	title_lbl.add_theme_font_size_override("font_size", 15)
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
	_search_status_label.modulate = Color(0.8, 0.82, 0.86, 0.85)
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
	_offline_check.button_pressed = false
	opts_row.add_child(_offline_check)

	_touch_check = CheckButton.new()
	_touch_check.text = "Touch Controls"
	_touch_check.button_pressed = DisplayServer.is_touchscreen_available() or OS.has_feature("android")
	_touch_check.toggled.connect(func(on: bool) -> void: touch_mode_toggled.emit(on))
	opts_row.add_child(_touch_check)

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

	var adana_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(adana_row)

	var adana_lbl: Label = Label.new()
	adana_lbl.text = "Adana:"
	adana_row.add_child(adana_lbl)

	_district_option = OptionButton.new()
	_district_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	adana_row.add_child(_district_option)

	var adana_go_btn: Button = Button.new()
	adana_go_btn.text = "Go"
	adana_go_btn.pressed.connect(func() -> void: adana_district_selected.emit(_district_option.selected))
	adana_row.add_child(adana_go_btn)

	var gig_btn: Button = Button.new()
	gig_btn.text = "Courier Gig"
	gig_btn.pressed.connect(func() -> void: start_gig_pressed.emit())
	adana_row.add_child(gig_btn)

	var action_row: HBoxContainer = HBoxContainer.new()
	modal_vbox.add_child(action_row)

	_step_out_button = Button.new()
	_step_out_button.text = "Step Out"
	_step_out_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_step_out_button.pressed.connect(_on_step_out_pressed)
	var cta_norm: StyleBoxFlat = _make_glass_style(Color(0.91, 0.659, 0.353, 0.92), Color(1.0, 1.0, 1.0, 0.25), 6, 12, 7)
	var cta_hover: StyleBoxFlat = _make_glass_style(Color(0.95, 0.72, 0.42, 1.0), Color(1.0, 1.0, 1.0, 0.4), 6, 12, 7)
	_step_out_button.add_theme_stylebox_override("normal", cta_norm)
	_step_out_button.add_theme_stylebox_override("hover", cta_hover)
	_step_out_button.add_theme_color_override("font_color", Color(0.06, 0.07, 0.09, 1.0))
	_step_out_button.add_theme_color_override("font_hover_color", Color(0.04, 0.05, 0.06, 1.0))
	action_row.add_child(_step_out_button)

	_close_button = Button.new()
	_close_button.text = "Close"
	_close_button.pressed.connect(func() -> void: set_modal_visible(false))
	action_row.add_child(_close_button)

	# Full-screen reveal fade overlay
	_fade_rect = ColorRect.new()
	_fade_rect.visible = false
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_rect.anchor_left = 0.0
	_fade_rect.anchor_top = 0.0
	_fade_rect.anchor_right = 1.0
	_fade_rect.anchor_bottom = 1.0
	_fade_rect.color = Color(0.04, 0.05, 0.06, 0.0)
	add_child(_fade_rect)
