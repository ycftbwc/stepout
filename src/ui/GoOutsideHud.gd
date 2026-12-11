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
signal optional_weather_toggled(enabled: bool)
signal time_changed_requested(unix_utc: int)
signal weather_preset_requested(mode: String)
signal radio_station_selected(idx: int)
signal navigate_to_pin_requested(lat: float, lon: float, label: String)
signal clear_navigation_requested()

const WEATHER_PRESETS: Array[Array] = [
	["sunny", "Weather: Sunny / Clear"],
	["partly_cloudy", "Weather: Partly Cloudy"],
	["overcast", "Weather: Cloudy / Overcast"],
	["rain", "Weather: Rain"],
	["fog", "Weather: Foggy"],
	["auto", "Weather: Auto (Live Optional)"],
]

@export var default_lat: float = 36.9914
@export var default_lon: float = 35.3308

var _active_lat: float = 36.9914
var _active_lon: float = 35.3308

var _http: RateLimitedHttp
var _search_gen: int = 0
var _theme: Theme

# Top-left real-world street & GPS plaque
var _top_left_panel: PanelContainer
var _street_label: Label
var _place_gps_label: Label
var _explorer_label: Label
var _nav_label: Label
var _stats_label: Label

# Top-center compass & weather pill
var _top_center_panel: PanelContainer
var _compass_label: Label
var _weather_pill_label: Label

# Top-right GTA SA/VC Rack
var _top_right_panel: PanelContainer
var _setup_button: Button
var _badge_label: Label
var _weapon_label: Label
var _clock_label: Label
var _cash_label: Label
var _health_bar: ProgressBar
var _armor_bar: ProgressBar

# Radio Tuner & Live RDS
var _radio_select: OptionButton
var _radio_rds_label: Label
var _current_radio_display: String = ""

# Bottom-center auto-fading controls hint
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

# Bottom-left minimap & bottom-right attribution/banners
var _minimap: MinimapWidget
var _attribution_label: Label
var _vehicle_panel: PanelContainer
var _vehicle_label: Label
var _nitro_row: HBoxContainer
var _nitro_bar: ProgressBar
var _district_banner_panel: PanelContainer
var _district_banner_label: Label
var _district_banner_tween: Tween

# Centered WASTED state banner
var _state_banner_panel: PanelContainer
var _state_title_label: Label
var _state_subtitle_label: Label
var _state_banner_tween: Tween

# Full-screen reveal fade & location toast
var _fade_rect: ColorRect
var _fade_tween: Tween
var _toast_panel: PanelContainer
var _toast_label: Label
var _toast_tween: Tween

# World Travel / Adana Map / Pause Menu modal
var _modal_panel: PanelContainer
var _world_map: OsmWorldMapWidget
var _address_edit: LineEdit
var _search_btn: Button
var _search_status_label: Label
var _lat_edit: LineEdit
var _lon_edit: LineEdit
var _offline_check: CheckButton
var _online_tiles_check: CheckButton
var _date_edit: LineEdit
var _hour_spin: SpinBox
var _minute_spin: SpinBox
var _touch_check: CheckButton
var _preset_option: OptionButton
var _weather_select: OptionButton
var _district_option: OptionButton
var _close_button: Button

# Honest OSM error banner
var _osm_error_panel: PanelContainer
var _osm_error_title: Label
var _osm_error_detail: Label

var _current_unix_utc: int = 0
var _current_weather_label: String = "Clear"
var _current_temp_c: float = 17.6
var _current_status_badge: String = "Offline Fixture"


func _ready() -> void:
	layer = 50
	_current_unix_utc = int(Time.get_unix_time_from_system())
	_theme = _build_dark_glass_theme()
	_build_ui()
	_refresh_corner_bar()
	set_compass_yaw(0.0)


func _exit_tree() -> void:
	_search_gen += 1


func _process(delta: float) -> void:
	if _controls_panel == null or _controls_user_forced or _controls_auto_hidden:
		set_process(false)
		return
	_controls_timer += delta
	if _controls_timer >= 8.0:
		_controls_auto_hidden = true
		set_process(false)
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
			if key_event.keycode == KEY_TAB or key_event.keycode == KEY_M:
				toggle_modal()
				get_viewport().set_input_as_handled()
			elif key_event.keycode == KEY_ESCAPE:
				toggle_modal()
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


func set_weather_mode_ui(mode: String) -> void:
	if _weather_select == null:
		return
	for i: int in range(WEATHER_PRESETS.size()):
		if str(WEATHER_PRESETS[i][0]) == mode:
			_weather_select.select(i)
			return


func is_modal_visible() -> bool:
	return _modal_panel != null and _modal_panel.visible


func is_modal_open() -> bool:
	return is_modal_visible()


func toggle_modal() -> void:
	set_modal_visible(not is_modal_visible())


func set_modal_visible(show_modal: bool) -> void:
	if _modal_panel != null:
		_modal_panel.visible = show_modal
		if show_modal and _world_map != null:
			_world_map.tiles_enabled = _online_tiles_check != null and _online_tiles_check.button_pressed
			var target_zoom: int = maxi(_world_map.zoom, 13) if _world_map.zoom < 10 else _world_map.zoom
			_world_map.center_on(_active_lat, _active_lon, target_zoom)
			_world_map.set_pin(_active_lat, _active_lon)
			if _world_map.tiles_enabled:
				_world_map.request_visible_tiles()
		if not show_modal and is_inside_tree() and get_viewport() != null:
			var focus_owner: Control = get_viewport().gui_get_focus_owner()
			if focus_owner != null:
				focus_owner.release_focus()
		modal_toggled.emit(show_modal)


func set_offline_adana_vectors(data: Dictionary) -> void:
	if _world_map != null:
		_world_map.set_adana_vectors(data)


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
	var place: String = str(ctx.get("place", "Merkez · Adana, TR")).strip_edges()
	var lat: float = float(ctx.get("lat", _active_lat))
	var lon: float = float(ctx.get("lon", _active_lon))
	_active_lat = lat
	_active_lon = lon
	set_current_coordinates(lat, lon)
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


func set_player_sandbox_stats(health: float, cash: int, gig_text: String = "") -> void:
	set_player_gta_vitals(health, 0.0, cash, "Fist", gig_text)


func set_player_gta_vitals(health: float, armor: float, cash: int, weapon_name: String = "Fist", gig_text: String = "") -> void:
	var hp_val: float = clampf(health, 0.0, 100.0)
	var ar_val: float = clampf(armor, 0.0, 100.0)
	if _health_bar != null:
		_health_bar.value = hp_val
	if _armor_bar != null:
		_armor_bar.value = ar_val
		_armor_bar.visible = ar_val > 0.5
	if _cash_label != null:
		_cash_label.text = "₺%06d" % maxi(0, cash)
	if _weapon_label != null:
		var w_clean: String = weapon_name.strip_edges()
		_weapon_label.text = w_clean if not w_clean.is_empty() else "Fist"
	if _stats_label != null:
		if gig_text.is_empty():
			_stats_label.visible = false
		else:
			_stats_label.visible = true
			_stats_label.text = gig_text


func set_vehicle_hud(in_vehicle: bool, vehicle_name: String, speed_kmh: float, radio_station: String = "", nitro_pct: float = 100.0, nitro_active: bool = false) -> void:
	if _vehicle_panel == null or _vehicle_label == null:
		return
	if not in_vehicle:
		if _nitro_row != null:
			_nitro_row.visible = false
		if not radio_station.is_empty() and radio_station != "Radio Off":
			_vehicle_panel.visible = true
			_vehicle_label.text = "♪ " + radio_station
		else:
			_vehicle_panel.visible = false
		return
	_vehicle_panel.visible = true
	var radio_txt: String = radio_station if not radio_station.is_empty() else "Radio Off"
	_vehicle_label.text = "%s · %d km/h · ♪ %s" % [vehicle_name, int(roundf(speed_kmh)), radio_txt]
	if _nitro_row != null:
		_nitro_row.visible = true
	if _nitro_bar != null:
		_nitro_bar.value = clampf(nitro_pct, 0.0, 100.0)
		_nitro_bar.modulate = Color(1.0, 0.85, 0.35, 1.0) if nitro_active else Color(0.35, 0.88, 1.0, 0.92)


func set_navigation_status(active: bool, text: String = "") -> void:
	if _nav_label == null:
		return
	_nav_label.visible = active and not text.is_empty()
	_nav_label.text = text


func set_navigation_route(latlon_pts: PackedVector2Array, dest_lat: float, dest_lon: float, dest_name: String = "", distance_m: float = 0.0) -> void:
	if _world_map != null:
		_world_map.set_navigation_route(latlon_pts, dest_lat, dest_lon, dest_name, distance_m)


func clear_navigation_route() -> void:
	if _world_map != null:
		_world_map.clear_navigation_route()
	if _nav_label != null:
		_nav_label.visible = false


func set_map_pack_reader(reader: RegionalPackReader) -> void:
	if _world_map != null and _world_map.has_method(&"set_pack_reader"):
		_world_map.set_pack_reader(reader)


func set_radio_status_ui(station_idx: int, display_text: String) -> void:
	if _radio_select != null and station_idx >= 0 and station_idx < _radio_select.item_count:
		_radio_select.select(station_idx)
	_current_radio_display = display_text
	if _radio_rds_label != null:
		_radio_rds_label.text = ("♪ " + display_text) if not display_text.is_empty() else "♪ Radio Off"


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


func set_current_coordinates(lat: float, lon: float, yaw_rad: float = 0.0) -> void:
	_active_lat = lat
	_active_lon = lon
	if _lat_edit != null and not _lat_edit.has_focus():
		_lat_edit.text = "%.4f" % lat
	if _lon_edit != null and not _lon_edit.has_focus():
		_lon_edit.text = "%.4f" % lon
	if _world_map != null:
		_world_map.set_player_location(lat, lon, yaw_rad)


func show_osm_error(title: String, detail: String) -> void:
	if _osm_error_panel == null:
		return
	if _osm_error_title != null:
		_osm_error_title.text = title if not title.is_empty() else "Live OSM Unavailable"
	if _osm_error_detail != null:
		_osm_error_detail.text = detail
	_osm_error_panel.visible = true


func hide_osm_error() -> void:
	if _osm_error_panel != null:
		_osm_error_panel.visible = false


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


func show_district_banner(title: String) -> void:
	if _district_banner_panel == null or _district_banner_label == null:
		return
	if _district_banner_tween != null and _district_banner_tween.is_running():
		_district_banner_tween.kill()
	_district_banner_label.text = title
	_district_banner_panel.visible = true
	_district_banner_panel.modulate.a = 0.0
	_district_banner_tween = create_tween()
	_district_banner_tween.tween_property(_district_banner_panel, "modulate:a", 1.0, 0.25)
	_district_banner_tween.tween_interval(3.0)
	_district_banner_tween.tween_property(_district_banner_panel, "modulate:a", 0.0, 0.5)
	_district_banner_tween.tween_callback(func() -> void:
		if _district_banner_panel != null:
			_district_banner_panel.visible = false
	)


func show_state_banner(title: String, subtitle: String) -> void:
	if _state_banner_panel == null or _state_title_label == null or _state_subtitle_label == null:
		return
	if _state_banner_tween != null and _state_banner_tween.is_running():
		_state_banner_tween.kill()
	_state_title_label.text = title
	_state_subtitle_label.text = subtitle
	_state_subtitle_label.visible = not subtitle.strip_edges().is_empty()
	_state_banner_panel.visible = true
	_state_banner_panel.modulate.a = 0.0
	_state_banner_tween = create_tween()
	_state_banner_tween.tween_property(_state_banner_panel, "modulate:a", 1.0, 0.25)
	_state_banner_tween.tween_interval(2.8)
	_state_banner_tween.tween_property(_state_banner_panel, "modulate:a", 0.0, 0.5)
	_state_banner_tween.tween_callback(func() -> void:
		if _state_banner_panel != null:
			_state_banner_panel.visible = false
	)


func _refresh_corner_bar() -> void:
	var tz_h: int = clampi(int(roundf(_active_lon / 15.0)), -12, 14)
	var tz_label: String = "TRT" if (_active_lon >= 26.0 and _active_lon <= 45.0 and _active_lat >= 36.0 and _active_lat <= 42.5) else ("UTC" if tz_h == 0 else ("UTC+%d" % tz_h if tz_h > 0 else "UTC%d" % tz_h))
	var dt_local: Dictionary = Time.get_datetime_dict_from_unix_time(_current_unix_utc + tz_h * 3600)
	var local_str: String = "%02d:%02d" % [
		int(dt_local.get("hour", 12)),
		int(dt_local.get("minute", 0)),
	]
	if _clock_label != null:
		_clock_label.text = local_str
	if _weather_pill_label != null:
		_weather_pill_label.text = "%s %s · %.1f°C %s" % [local_str, tz_label, _current_temp_c, _current_weather_label]
	if _badge_label != null:
		_badge_label.text = _current_status_badge


func _sync_time_inputs_from_unix(unix_utc: int) -> void:
	var dt: Dictionary = Time.get_datetime_dict_from_unix_time(unix_utc)
	if _date_edit != null and not _date_edit.has_focus():
		_date_edit.text = "%04d-%02d-%02d" % [int(dt.get("year", 2026)), int(dt.get("month", 1)), int(dt.get("day", 1))]
	if _hour_spin != null:
		_hour_spin.value = float(int(dt.get("hour", 12)))
	if _minute_spin != null:
		_minute_spin.value = float(int(dt.get("minute", 0)))


func _compute_modal_unix_utc() -> int:
	var base_dt: Dictionary = Time.get_datetime_dict_from_unix_time(_current_unix_utc)
	if _date_edit != null:
		var parts: PackedStringArray = _date_edit.text.strip_edges().split("-")
		if parts.size() == 3 and parts[0].is_valid_int() and parts[1].is_valid_int() and parts[2].is_valid_int():
			base_dt["year"] = clampi(int(parts[0]), 1970, 2100)
			base_dt["month"] = clampi(int(parts[1]), 1, 12)
			base_dt["day"] = clampi(int(parts[2]), 1, 31)
	if _hour_spin != null:
		base_dt["hour"] = clampi(int(_hour_spin.value), 0, 23)
	if _minute_spin != null:
		base_dt["minute"] = clampi(int(_minute_spin.value), 0, 59)
	base_dt["second"] = 0
	return int(Time.get_unix_time_from_datetime_dict(base_dt))


func _apply_time_preset(hour_local: int, minute_local: int = 0, use_now: bool = false) -> void:
	var new_unix_utc: int = int(Time.get_unix_time_from_system())
	if not use_now:
		var tz_h: int = clampi(int(roundf(_active_lon / 15.0)), -12, 14)
		var dt: Dictionary = Time.get_datetime_dict_from_unix_time(_current_unix_utc + tz_h * 3600)
		dt["hour"] = clampi(hour_local, 0, 23)
		dt["minute"] = clampi(minute_local, 0, 59)
		dt["second"] = 0
		new_unix_utc = int(Time.get_unix_time_from_datetime_dict(dt)) - tz_h * 3600
	_sync_time_inputs_from_unix(new_unix_utc)
	set_status_full(new_unix_utc, _current_weather_label, _current_temp_c, _current_status_badge)
	time_changed_requested.emit(new_unix_utc)


func _apply_custom_time() -> void:
	var new_unix_utc: int = _compute_modal_unix_utc()
	set_status_full(new_unix_utc, _current_weather_label, _current_temp_c, _current_status_badge)
	time_changed_requested.emit(new_unix_utc)


func _on_search_address_pressed() -> void:
	if _address_edit == null:
		return
	var query: String = _address_edit.text.strip_edges()
	if query.is_empty():
		if _search_status_label != null:
			_search_status_label.text = "Enter a city, street, or landmark."
		return
	if _http == null:
		_http = RateLimitedHttp.new()
	_search_gen += 1
	var my_gen: int = _search_gen
	if _search_status_label != null:
		_search_status_label.text = "Searching OpenStreetMap..."
	if _search_btn != null:
		_search_btn.disabled = true
	var http_ref: RateLimitedHttp = _http
	WorkerThreadPool.add_task(func() -> void:
		var results: Array[Dictionary] = NominatimClient.search(http_ref, query, 3)
		call_deferred(&"_on_search_address_done", my_gen, results)
	)


func _on_search_address_done(gen: int, results: Array) -> void:
	if gen != _search_gen:
		return
	if _search_btn != null:
		_search_btn.disabled = false
	if results.is_empty():
		if _search_status_label != null:
			_search_status_label.text = "No OSM results found. Try Lat/Lon or check network."
		return
	var first: Dictionary = results[0] as Dictionary
	var lat: float = float(first.get("lat", _active_lat))
	var lon: float = float(first.get("lon", _active_lon))
	var disp: String = str(first.get("display_name", "%.4f, %.4f" % [lat, lon]))
	if disp.length() > 54:
		disp = disp.substr(0, 51) + "..."
	if _lat_edit != null:
		_lat_edit.text = "%.4f" % lat
	if _lon_edit != null:
		_lon_edit.text = "%.4f" % lon
	if _search_status_label != null:
		_search_status_label.text = "Found: %s" % disp
	if _world_map != null:
		_world_map.set_pin(lat, lon)
		_world_map.center_on(lat, lon, 13)
	if _offline_check != null:
		_offline_check.button_pressed = false


func _sync_pin_to_edits(lat: float, lon: float) -> void:
	if _lat_edit != null:
		_lat_edit.text = "%.4f" % lat
	if _lon_edit != null:
		_lon_edit.text = "%.4f" % lon
	if _search_status_label != null:
		_search_status_label.text = "Map Pin: %.4f, %.4f (double-click map or click Teleport to Pin)" % [lat, lon]


func _on_go_to_place_pressed() -> void:
	var lat: float = _active_lat
	var lon: float = _active_lon
	if _lat_edit != null and _lat_edit.text.strip_edges().is_valid_float():
		lat = clampf(float(_lat_edit.text.strip_edges()), -85.0, 85.0)
	if _lon_edit != null and _lon_edit.text.strip_edges().is_valid_float():
		lon = clampf(float(_lon_edit.text.strip_edges()), -180.0, 180.0)
	var unix_utc: int = _compute_modal_unix_utc()
	var offline: bool = _offline_check.button_pressed if _offline_check != null else true
	var preset_idx: int = _preset_option.selected if _preset_option != null else 0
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

	_nav_label = Label.new()
	_nav_label.visible = false
	_nav_label.text = ""
	_nav_label.add_theme_font_size_override("font_size", 11)
	_nav_label.modulate = Color(0.84, 0.56, 1.0, 0.98)
	tl_vbox.add_child(_nav_label)

	_stats_label = Label.new()
	_stats_label.text = ""
	_stats_label.visible = false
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

	# Top-right GTA SA/VC Rack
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

	var tr_vbox: VBoxContainer = VBoxContainer.new()
	tr_vbox.add_theme_constant_override("separation", 4)
	_top_right_panel.add_child(tr_vbox)

	var tr_top_row: HBoxContainer = HBoxContainer.new()
	tr_top_row.add_theme_constant_override("separation", 10)
	tr_vbox.add_child(tr_top_row)

	_weapon_label = Label.new()
	_weapon_label.text = "Fist"
	_weapon_label.add_theme_font_size_override("font_size", 12)
	_weapon_label.modulate = Color(0.95, 0.85, 0.55, 1.0)
	tr_top_row.add_child(_weapon_label)

	_clock_label = Label.new()
	_clock_label.text = "12:00"
	_clock_label.add_theme_font_size_override("font_size", 14)
	_clock_label.modulate = Color(0.92, 0.94, 0.96, 1.0)
	tr_top_row.add_child(_clock_label)

	_cash_label = Label.new()
	_cash_label.text = "₺000250"
	_cash_label.add_theme_font_size_override("font_size", 15)
	_cash_label.modulate = Color(0.28, 0.88, 0.42, 1.0)
	tr_top_row.add_child(_cash_label)

	_badge_label = Label.new()
	_badge_label.visible = false
	_badge_label.add_theme_font_size_override("font_size", 11)
	_badge_label.modulate = Color(0.78, 0.80, 0.84, 0.85)
	tr_top_row.add_child(_badge_label)

	_setup_button = Button.new()
	_setup_button.text = "Map [Tab]"
	_setup_button.focus_mode = Control.FOCUS_NONE
	_setup_button.pressed.connect(toggle_modal)
	tr_top_row.add_child(_setup_button)

	_health_bar = ProgressBar.new()
	_health_bar.min_value = 0.0
	_health_bar.max_value = 100.0
	_health_bar.value = 100.0
	_health_bar.show_percentage = false
	_health_bar.custom_minimum_size = Vector2(180.0, 7.0)
	var hp_fill: StyleBoxFlat = StyleBoxFlat.new()
	hp_fill.bg_color = Color(0.85, 0.16, 0.20, 1.0)
	hp_fill.set_corner_radius_all(2)
	_health_bar.add_theme_stylebox_override("fill", hp_fill)
	var bar_bg: StyleBoxFlat = StyleBoxFlat.new()
	bar_bg.bg_color = Color(0.08, 0.09, 0.11, 0.85)
	bar_bg.set_corner_radius_all(2)
	_health_bar.add_theme_stylebox_override("background", bar_bg)
	tr_vbox.add_child(_health_bar)

	_armor_bar = ProgressBar.new()
	_armor_bar.min_value = 0.0
	_armor_bar.max_value = 100.0
	_armor_bar.value = 0.0
	_armor_bar.visible = false
	_armor_bar.show_percentage = false
	_armor_bar.custom_minimum_size = Vector2(180.0, 6.0)
	var ar_fill: StyleBoxFlat = StyleBoxFlat.new()
	ar_fill.bg_color = Color(0.20, 0.78, 0.92, 1.0)
	ar_fill.set_corner_radius_all(2)
	_armor_bar.add_theme_stylebox_override("fill", ar_fill)
	_armor_bar.add_theme_stylebox_override("background", bar_bg)
	tr_vbox.add_child(_armor_bar)

	# Bottom-center auto-fading controls hint (zero overlap with bottom-left minimap)
	_controls_panel = PanelContainer.new()
	_controls_panel.theme = _theme
	_controls_panel.anchor_left = 0.5
	_controls_panel.anchor_right = 0.5
	_controls_panel.anchor_top = 1.0
	_controls_panel.anchor_bottom = 1.0
	_controls_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_controls_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_controls_panel.offset_bottom = -10.0
	add_child(_controls_panel)

	var controls_lbl: Label = Label.new()
	controls_lbl.text = "WASD Move/Drive · Shift Sprint/Nitro · F Car · G Horn · R Radio · Tab Map/GPS · H Hints"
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
	_stamina_panel.offset_top = -42.0
	_stamina_panel.offset_bottom = -34.0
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
	_interact_panel.offset_bottom = -52.0
	add_child(_interact_panel)

	_interact_button = Button.new()
	_interact_button.text = "[E] Use"
	_interact_button.focus_mode = Control.FOCUS_NONE
	_interact_button.pressed.connect(func() -> void: interact_pressed.emit())
	_interact_panel.add_child(_interact_button)

	# Bottom-right transient Vehicle/Radio banner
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
	_vehicle_panel.offset_bottom = -32.0
	add_child(_vehicle_panel)

	var veh_vbox: VBoxContainer = VBoxContainer.new()
	veh_vbox.add_theme_constant_override("separation", 3)
	_vehicle_panel.add_child(veh_vbox)

	_vehicle_label = Label.new()
	_vehicle_label.text = ""
	_vehicle_label.add_theme_font_size_override("font_size", 12)
	_vehicle_label.modulate = Color(0.95, 0.85, 0.55, 0.96)
	veh_vbox.add_child(_vehicle_label)

	_nitro_row = HBoxContainer.new()
	_nitro_row.add_theme_constant_override("separation", 6)
	_nitro_row.visible = false
	veh_vbox.add_child(_nitro_row)

	var nitro_lbl: Label = Label.new()
	nitro_lbl.text = "N2O"
	nitro_lbl.add_theme_font_size_override("font_size", 10)
	nitro_lbl.modulate = Color(0.55, 0.92, 1.0, 0.95)
	_nitro_row.add_child(nitro_lbl)

	_nitro_bar = ProgressBar.new()
	_nitro_bar.min_value = 0.0
	_nitro_bar.max_value = 100.0
	_nitro_bar.value = 100.0
	_nitro_bar.show_percentage = false
	_nitro_bar.custom_minimum_size = Vector2(110.0, 8.0)
	_nitro_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_nitro_bar.modulate = Color(0.35, 0.88, 1.0, 0.92)
	_nitro_row.add_child(_nitro_bar)

	# Bottom-right transient District Arrival Banner
	_district_banner_panel = PanelContainer.new()
	_district_banner_panel.theme = _theme
	_district_banner_panel.visible = false
	_district_banner_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_district_banner_panel.anchor_left = 1.0
	_district_banner_panel.anchor_right = 1.0
	_district_banner_panel.anchor_top = 1.0
	_district_banner_panel.anchor_bottom = 1.0
	_district_banner_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_district_banner_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_district_banner_panel.offset_right = -12.0
	_district_banner_panel.offset_bottom = -70.0
	add_child(_district_banner_panel)

	_district_banner_label = Label.new()
	_district_banner_label.text = ""
	_district_banner_label.add_theme_font_size_override("font_size", 15)
	_district_banner_label.modulate = Color(0.95, 0.82, 0.45, 1.0)
	_district_banner_panel.add_child(_district_banner_label)

	# Bottom-left minimap
	_minimap = MinimapWidget.new()
	_minimap.anchor_left = 0.0
	_minimap.anchor_right = 0.0
	_minimap.anchor_top = 1.0
	_minimap.anchor_bottom = 1.0
	_minimap.grow_horizontal = Control.GROW_DIRECTION_END
	_minimap.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_minimap.offset_left = 14.0
	_minimap.offset_bottom = -14.0
	_minimap.offset_right = 230.0
	_minimap.offset_top = -230.0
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

	# Centered WASTED state banner
	_state_banner_panel = PanelContainer.new()
	_state_banner_panel.theme = _theme
	_state_banner_panel.visible = false
	_state_banner_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_state_banner_panel.anchor_left = 0.5
	_state_banner_panel.anchor_right = 0.5
	_state_banner_panel.anchor_top = 0.5
	_state_banner_panel.anchor_bottom = 0.5
	_state_banner_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_state_banner_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_state_banner_panel.add_theme_stylebox_override("panel", _make_glass_style(Color(0.12, 0.03, 0.04, 0.90), Color(0.95, 0.30, 0.28, 0.65), 8, 28, 18))
	add_child(_state_banner_panel)

	var state_vbox: VBoxContainer = VBoxContainer.new()
	state_vbox.add_theme_constant_override("separation", 6)
	_state_banner_panel.add_child(state_vbox)

	_state_title_label = Label.new()
	_state_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_state_title_label.add_theme_font_size_override("font_size", 32)
	_state_title_label.modulate = Color(0.95, 0.25, 0.22, 1.0)
	state_vbox.add_child(_state_title_label)

	_state_subtitle_label = Label.new()
	_state_subtitle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_state_subtitle_label.add_theme_font_size_override("font_size", 14)
	_state_subtitle_label.modulate = Color(0.92, 0.90, 0.90, 0.95)
	state_vbox.add_child(_state_subtitle_label)

	# World Travel / Adana Map / Pause Menu modal (two-column horizontal dashboard)
	_modal_panel = PanelContainer.new()
	_modal_panel.theme = _theme
	_modal_panel.visible = false
	_modal_panel.anchor_left = 0.5
	_modal_panel.anchor_right = 0.5
	_modal_panel.anchor_top = 0.5
	_modal_panel.anchor_bottom = 0.5
	_modal_panel.offset_left = -440.0
	_modal_panel.offset_right = 440.0
	_modal_panel.offset_top = -260.0
	_modal_panel.offset_bottom = 260.0
	add_child(_modal_panel)

	var modal_vbox: VBoxContainer = VBoxContainer.new()
	modal_vbox.add_theme_constant_override("separation", 10)
	_modal_panel.add_child(modal_vbox)

	# Top bar: Title + Resume [Tab]
	var top_bar: HBoxContainer = HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 8)
	modal_vbox.add_child(top_bar)

	var title_lbl: Label = Label.new()
	title_lbl.text = "WORLD MAP · TELEPORT · SKY & TIME"
	title_lbl.add_theme_font_size_override("font_size", 16)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_bar.add_child(title_lbl)

	_close_button = Button.new()
	_close_button.text = "Resume [Tab]"
	_close_button.pressed.connect(func() -> void: set_modal_visible(false))
	var cta_norm: StyleBoxFlat = _make_glass_style(Color(0.91, 0.659, 0.353, 0.92), Color(1.0, 1.0, 1.0, 0.25), 6, 12, 6)
	var cta_hover: StyleBoxFlat = _make_glass_style(Color(0.95, 0.72, 0.42, 1.0), Color(1.0, 1.0, 1.0, 0.4), 6, 12, 6)
	_close_button.add_theme_stylebox_override("normal", cta_norm)
	_close_button.add_theme_stylebox_override("hover", cta_hover)
	_close_button.add_theme_color_override("font_color", Color(0.06, 0.07, 0.09, 1.0))
	_close_button.add_theme_color_override("font_hover_color", Color(0.04, 0.05, 0.06, 1.0))
	top_bar.add_child(_close_button)

	# Main two-column body
	var body_hbox: HBoxContainer = HBoxContainer.new()
	body_hbox.add_theme_constant_override("separation", 14)
	body_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	modal_vbox.add_child(body_hbox)

	# Left Column: Interactive OSM World Map + Map Toolbar
	var left_col: VBoxContainer = VBoxContainer.new()
	left_col.custom_minimum_size = Vector2(460.0, 0.0)
	left_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_col.add_theme_constant_override("separation", 8)
	body_hbox.add_child(left_col)

	_world_map = OsmWorldMapWidget.new()
	_world_map.tiles_enabled = false
	_world_map.custom_minimum_size = Vector2(440.0, 380.0)
	_world_map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_world_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_world_map.coordinate_picked.connect(_sync_pin_to_edits)
	_world_map.route_requested.connect(func(lat: float, lon: float, lbl: String) -> void: navigate_to_pin_requested.emit(lat, lon, lbl))
	_world_map.teleport_requested.connect(func(lat: float, lon: float) -> void:
		if _lat_edit != null:
			_lat_edit.text = "%.4f" % lat
		if _lon_edit != null:
			_lon_edit.text = "%.4f" % lon
		_on_go_to_place_pressed()
	)
	left_col.add_child(_world_map)

	var map_bar: HBoxContainer = HBoxContainer.new()
	map_bar.add_theme_constant_override("separation", 6)
	left_col.add_child(map_bar)

	var zoom_out_btn: Button = Button.new()
	zoom_out_btn.text = "-"
	zoom_out_btn.pressed.connect(func() -> void: _world_map.zoom_by(-1))
	map_bar.add_child(zoom_out_btn)

	var zoom_in_btn: Button = Button.new()
	zoom_in_btn.text = "+"
	zoom_in_btn.pressed.connect(func() -> void: _world_map.zoom_by(1))
	map_bar.add_child(zoom_in_btn)

	var world_btn: Button = Button.new()
	world_btn.text = "World"
	world_btn.pressed.connect(func() -> void: _world_map.center_on(28.0, 15.0, 2))
	map_bar.add_child(world_btn)

	var adana_pin_btn: Button = Button.new()
	adana_pin_btn.text = "Adana"
	adana_pin_btn.pressed.connect(func() -> void:
		_world_map.set_pin(36.9914, 35.3308)
		_world_map.center_on(36.9914, 35.3308, 12)
		_sync_pin_to_edits(36.9914, 35.3308)
	)
	map_bar.add_child(adana_pin_btn)

	var teleport_pin_btn: Button = Button.new()
	teleport_pin_btn.text = "Teleport to Pin"
	teleport_pin_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tp_norm: StyleBoxFlat = _make_glass_style(Color(0.91, 0.659, 0.353, 0.92), Color(1.0, 1.0, 1.0, 0.25), 6, 10, 5)
	var tp_hover: StyleBoxFlat = _make_glass_style(Color(0.95, 0.72, 0.42, 1.0), Color(1.0, 1.0, 1.0, 0.4), 6, 10, 5)
	teleport_pin_btn.add_theme_stylebox_override("normal", tp_norm)
	teleport_pin_btn.add_theme_stylebox_override("hover", tp_hover)
	teleport_pin_btn.add_theme_color_override("font_color", Color(0.06, 0.07, 0.09, 1.0))
	teleport_pin_btn.add_theme_color_override("font_hover_color", Color(0.04, 0.05, 0.06, 1.0))
	teleport_pin_btn.pressed.connect(_on_go_to_place_pressed)
	map_bar.add_child(teleport_pin_btn)

	var route_pin_btn: Button = Button.new()
	route_pin_btn.text = "Route to Pin"
	var rt_norm: StyleBoxFlat = _make_glass_style(Color(0.22, 0.714, 1.0, 0.90), Color(1.0, 1.0, 1.0, 0.25), 6, 10, 5)
	var rt_hover: StyleBoxFlat = _make_glass_style(Color(0.32, 0.78, 1.0, 1.0), Color(1.0, 1.0, 1.0, 0.4), 6, 10, 5)
	route_pin_btn.add_theme_stylebox_override("normal", rt_norm)
	route_pin_btn.add_theme_stylebox_override("hover", rt_hover)
	route_pin_btn.add_theme_color_override("font_color", Color(0.06, 0.07, 0.09, 1.0))
	route_pin_btn.add_theme_color_override("font_hover_color", Color(0.04, 0.05, 0.06, 1.0))
	route_pin_btn.pressed.connect(func() -> void:
		var lat: float = float(_lat_edit.text) if _lat_edit != null and _lat_edit.text.is_valid_float() else _world_map.pin_lat
		var lon: float = float(_lon_edit.text) if _lon_edit != null and _lon_edit.text.is_valid_float() else _world_map.pin_lon
		navigate_to_pin_requested.emit(lat, lon, "Map Pin")
	)
	map_bar.add_child(route_pin_btn)

	var clear_nav_btn: Button = Button.new()
	clear_nav_btn.text = "Clear Nav"
	clear_nav_btn.pressed.connect(func() -> void: clear_navigation_requested.emit())
	map_bar.add_child(clear_nav_btn)

	# Right Column: ScrollContainer with Teleport, Weather, Time & Quality Controls
	var right_scroll: ScrollContainer = ScrollContainer.new()
	right_scroll.custom_minimum_size = Vector2(376.0, 0.0)
	right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_hbox.add_child(right_scroll)

	var right_vbox: VBoxContainer = VBoxContainer.new()
	right_vbox.add_theme_constant_override("separation", 7)
	right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_scroll.add_child(right_vbox)

	var adana_row: HBoxContainer = HBoxContainer.new()
	adana_row.add_theme_constant_override("separation", 6)
	right_vbox.add_child(adana_row)

	_district_option = OptionButton.new()
	_district_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	adana_row.add_child(_district_option)

	var adana_go_btn: Button = Button.new()
	adana_go_btn.text = "Go Adana"
	adana_go_btn.pressed.connect(func() -> void:
		adana_district_selected.emit(_district_option.selected)
		set_modal_visible(false)
	)
	adana_row.add_child(adana_go_btn)

	var gig_btn: Button = Button.new()
	gig_btn.text = "Courier"
	gig_btn.pressed.connect(func() -> void:
		start_gig_pressed.emit()
		set_modal_visible(false)
	)
	adana_row.add_child(gig_btn)

	# OpenStreetMap World Search
	var search_row: HBoxContainer = HBoxContainer.new()
	search_row.add_theme_constant_override("separation", 6)
	right_vbox.add_child(search_row)

	_address_edit = LineEdit.new()
	_address_edit.placeholder_text = "Search any city, street, or landmark (OSM)..."
	_address_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_address_edit.text_submitted.connect(func(_t: String) -> void: _on_search_address_pressed())
	search_row.add_child(_address_edit)

	_search_btn = Button.new()
	_search_btn.text = "Search"
	_search_btn.pressed.connect(_on_search_address_pressed)
	search_row.add_child(_search_btn)

	_search_status_label = Label.new()
	_search_status_label.text = ""
	_search_status_label.add_theme_font_size_override("font_size", 11)
	_search_status_label.modulate = Color(0.76, 0.86, 0.94, 0.92)
	right_vbox.add_child(_search_status_label)

	# Lat / Lon + Go to Place
	var coord_row: HBoxContainer = HBoxContainer.new()
	coord_row.add_theme_constant_override("separation", 6)
	right_vbox.add_child(coord_row)

	var lat_lbl: Label = Label.new()
	lat_lbl.text = "Lat:"
	coord_row.add_child(lat_lbl)

	_lat_edit = LineEdit.new()
	_lat_edit.text = "%.4f" % _active_lat
	_lat_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	coord_row.add_child(_lat_edit)

	var lon_lbl: Label = Label.new()
	lon_lbl.text = "Lon:"
	coord_row.add_child(lon_lbl)

	_lon_edit = LineEdit.new()
	_lon_edit.text = "%.4f" % _active_lon
	_lon_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	coord_row.add_child(_lon_edit)

	var go_place_btn: Button = Button.new()
	go_place_btn.text = "Go"
	go_place_btn.pressed.connect(_on_go_to_place_pressed)
	coord_row.add_child(go_place_btn)

	# Sky / Weather Selector
	var weather_row: HBoxContainer = HBoxContainer.new()
	weather_row.add_theme_constant_override("separation", 6)
	right_vbox.add_child(weather_row)

	var sky_lbl: Label = Label.new()
	sky_lbl.text = "Sky:"
	weather_row.add_child(sky_lbl)

	_weather_select = OptionButton.new()
	_weather_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i: int in range(WEATHER_PRESETS.size()):
		_weather_select.add_item(str(WEATHER_PRESETS[i][1]), i)
	_weather_select.selected = 0
	_weather_select.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < WEATHER_PRESETS.size():
			weather_preset_requested.emit(str(WEATHER_PRESETS[idx][0]))
	)
	weather_row.add_child(_weather_select)

	# Radio Tuner & Live RDS
	var radio_row: HBoxContainer = HBoxContainer.new()
	radio_row.add_theme_constant_override("separation", 6)
	right_vbox.add_child(radio_row)

	var radio_lbl: Label = Label.new()
	radio_lbl.text = "Radio:"
	radio_row.add_child(radio_lbl)

	_radio_select = OptionButton.new()
	_radio_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var radio_stations: Array[String] = ["Radio Off", "Barış Radyo 104.8 (Adana)", "JoyTurk FM", "Metro FM", "Anadolu Türkü FM"]
	for i: int in range(radio_stations.size()):
		_radio_select.add_item(radio_stations[i], i)
	_radio_select.selected = 0
	_radio_select.item_selected.connect(func(idx: int) -> void:
		radio_station_selected.emit(idx)
	)
	radio_row.add_child(_radio_select)

	_radio_rds_label = Label.new()
	_radio_rds_label.text = "♪ Off (Press R in car or on foot)"
	_radio_rds_label.add_theme_color_override("font_color", Color(0.68, 0.86, 0.96))
	_radio_rds_label.add_theme_font_size_override("font_size", 12)
	_radio_rds_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right_vbox.add_child(_radio_rds_label)

	# Quick Time-of-Day presets
	var time_row: HBoxContainer = HBoxContainer.new()
	time_row.add_theme_constant_override("separation", 6)
	right_vbox.add_child(time_row)

	var dawn_btn: Button = Button.new()
	dawn_btn.text = "Dawn"
	dawn_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dawn_btn.pressed.connect(func() -> void: _apply_time_preset(6, 30))
	time_row.add_child(dawn_btn)

	var noon_btn: Button = Button.new()
	noon_btn.text = "Noon"
	noon_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	noon_btn.pressed.connect(func() -> void: _apply_time_preset(12, 0))
	time_row.add_child(noon_btn)

	var dusk_btn: Button = Button.new()
	dusk_btn.text = "Dusk"
	dusk_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dusk_btn.pressed.connect(func() -> void: _apply_time_preset(18, 30))
	time_row.add_child(dusk_btn)

	var night_btn: Button = Button.new()
	night_btn.text = "Night"
	night_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	night_btn.pressed.connect(func() -> void: _apply_time_preset(23, 0))
	time_row.add_child(night_btn)

	# Custom UTC Date / Hour / Minute + Apply
	var custom_time_row: HBoxContainer = HBoxContainer.new()
	custom_time_row.add_theme_constant_override("separation", 6)
	right_vbox.add_child(custom_time_row)

	_date_edit = LineEdit.new()
	_date_edit.placeholder_text = "YYYY-MM-DD"
	_date_edit.custom_minimum_size = Vector2(96.0, 0.0)
	custom_time_row.add_child(_date_edit)

	_hour_spin = SpinBox.new()
	_hour_spin.min_value = 0
	_hour_spin.max_value = 23
	_hour_spin.step = 1
	custom_time_row.add_child(_hour_spin)

	_minute_spin = SpinBox.new()
	_minute_spin.min_value = 0
	_minute_spin.max_value = 59
	_minute_spin.step = 1
	custom_time_row.add_child(_minute_spin)

	var apply_time_btn: Button = Button.new()
	apply_time_btn.text = "Apply"
	apply_time_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	apply_time_btn.pressed.connect(_apply_custom_time)
	custom_time_row.add_child(apply_time_btn)
	_sync_time_inputs_from_unix(_current_unix_utc)

	# Network & Touch toggles
	var net_row: HBoxContainer = HBoxContainer.new()
	net_row.add_theme_constant_override("separation", 8)
	right_vbox.add_child(net_row)

	_offline_check = CheckButton.new()
	_offline_check.text = "Offline Adana Map"
	_offline_check.button_pressed = true
	_offline_check.toggled.connect(func(_on: bool) -> void:
		if _world_map != null:
			_world_map.queue_redraw()
	)
	net_row.add_child(_offline_check)

	_online_tiles_check = CheckButton.new()
	_online_tiles_check.text = "OSM Online Tiles"
	_online_tiles_check.button_pressed = false
	_online_tiles_check.toggled.connect(func(on: bool) -> void:
		if _world_map != null:
			_world_map.tiles_enabled = on
			if on:
				_world_map.request_visible_tiles()
			else:
				_world_map.queue_redraw()
	)
	net_row.add_child(_online_tiles_check)

	_touch_check = CheckButton.new()
	_touch_check.text = "Touch"
	_touch_check.button_pressed = DisplayServer.is_touchscreen_available() or OS.has_feature("android")
	_touch_check.toggled.connect(func(on: bool) -> void: touch_mode_toggled.emit(on))
	net_row.add_child(_touch_check)

	# Quality row
	var qual_row: HBoxContainer = HBoxContainer.new()
	qual_row.add_theme_constant_override("separation", 8)
	right_vbox.add_child(qual_row)

	var preset_lbl: Label = Label.new()
	preset_lbl.text = "Quality:"
	qual_row.add_child(preset_lbl)

	_preset_option = OptionButton.new()
	_preset_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset_option.add_item("Low", 0)
	_preset_option.add_item("Medium", 1)
	_preset_option.add_item("High", 2)
	_preset_option.add_item("Auto", 3)
	_preset_option.selected = 0
	qual_row.add_child(_preset_option)

	# Honest Live OSM error banner with Retry / Offline Fallback
	_osm_error_panel = PanelContainer.new()
	_osm_error_panel.theme = _theme
	_osm_error_panel.visible = false
	_osm_error_panel.anchor_left = 0.5
	_osm_error_panel.anchor_right = 0.5
	_osm_error_panel.anchor_top = 0.0
	_osm_error_panel.anchor_bottom = 0.0
	_osm_error_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_osm_error_panel.offset_top = 58.0
	_osm_error_panel.add_theme_stylebox_override("panel", _make_glass_style(Color(0.18, 0.06, 0.06, 0.92), Color(0.95, 0.36, 0.32, 0.65), 8, 16, 10))
	add_child(_osm_error_panel)

	var err_vbox: VBoxContainer = VBoxContainer.new()
	err_vbox.add_theme_constant_override("separation", 6)
	_osm_error_panel.add_child(err_vbox)

	_osm_error_title = Label.new()
	_osm_error_title.text = "Live OSM Unavailable"
	_osm_error_title.add_theme_font_size_override("font_size", 14)
	_osm_error_title.modulate = Color(1.0, 0.62, 0.56, 1.0)
	err_vbox.add_child(_osm_error_title)

	_osm_error_detail = Label.new()
	_osm_error_detail.text = ""
	_osm_error_detail.add_theme_font_size_override("font_size", 11)
	err_vbox.add_child(_osm_error_detail)

	var err_btns: HBoxContainer = HBoxContainer.new()
	err_btns.add_theme_constant_override("separation", 8)
	err_vbox.add_child(err_btns)

	var retry_btn: Button = Button.new()
	retry_btn.text = "Retry Live OSM"
	retry_btn.pressed.connect(func() -> void: retry_live_osm_requested.emit())
	err_btns.add_child(retry_btn)

	var fallback_btn: Button = Button.new()
	fallback_btn.text = "Use Offline Fallback"
	fallback_btn.pressed.connect(func() -> void: fallback_offline_requested.emit())
	err_btns.add_child(fallback_btn)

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
