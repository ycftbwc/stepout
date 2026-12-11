class_name SandboxSystems
extends Node3D

signal wanted_changed(stars: int, flashing: bool)
signal radio_changed(station_name: String)
signal radio_metadata_changed(display_text: String)
signal gig_started(title: String, reward: int)
signal gig_completed(title: String, reward: int)
signal player_wasted(fine: int, hospital_pos: Vector3)
signal player_busted(fine: int, police_pos: Vector3)

const MAX_POLICE_UNITS: int = 2
const HEAT_PER_STAR: float = 100.0
const MAX_HEAT: float = 500.0
const HOSPITAL_ENU_POS: Vector3 = Vector3(185.0, 2.0, -140.0)
const POLICE_ENU_POS: Vector3 = Vector3(-160.0, 2.0, 115.0)
const SERVICE_LOCATIONS: Array[Dictionary] = [
	{"kind": "kebap", "name": "Kebapçı Mesut", "enu": Vector3(62.0, 0.0, -48.0), "cost": 25},
	{"kind": "kebap", "name": "Şalgamcı Ali", "enu": Vector3(-88.0, 0.0, 54.0), "cost": 25},
	{"kind": "kebap", "name": "Taşköprü Kebap", "enu": Vector3(145.0, 0.0, 72.0), "cost": 25},
	{"kind": "kebap", "name": "Seyhan Ocakbaşı", "enu": Vector3(-130.0, 0.0, -92.0), "cost": 25},
	{"kind": "kebap", "name": "Ziyapaşa Kebap", "enu": Vector3(38.0, 0.0, 136.0), "cost": 25},
	{"kind": "kebap", "name": "Baraj Yolu Şalgam", "enu": Vector3(210.0, 0.0, -12.0), "cost": 25},
	{"kind": "tamirhane", "name": "Sanayi Tamirhane", "enu": Vector3(-115.0, 0.0, -34.0), "cost": 100},
	{"kind": "tamirhane", "name": "Seyhan Pay 'n' Spray", "enu": Vector3(112.0, 0.0, 118.0), "cost": 100},
	{"kind": "tamirhane", "name": "Yüreğir Oto Tamir", "enu": Vector3(198.0, 0.0, -108.0), "cost": 100},
]
const RADIO_STATIONS: Array[String] = [
	"Radio Off",
	"Barış Radyo 104.8 (Adana)",
	"JoyTurk FM",
	"Metro FM",
	"Anadolu Türkü FM",
]

var wanted_stars: int = 0
var wanted_heat: float = 0.0
var evading_police: bool = false
var current_station_idx: int = 0
var is_wasted_or_busted: bool = false
var state_banner_timer: float = 0.0

var active_gig: Dictionary = {}

var _crime_cooldown_s: float = 0.0
var _police_spawn_cd_s: float = 0.0
var _police_recovery_cd_s: float = 0.0
var _police_idle_despawn_s: float = 0.0
var _bust_timer: float = 0.0
var _police_units: Array[VehicleController] = []

var _radio_player: AudioStreamPlayer
var _radio_client: RadioStreamClient = null
var _station_streams: Array[AudioStreamWAV] = []
var _in_vehicle: bool = false
var offline_radio_mode: bool = true
var radio_active_on_foot: bool = false
var _live_now_playing: String = ""
var _live_is_streaming: bool = false
var _weather_context_str: String = "Adana · Clear"
var _bulletin_timer_s: float = 0.0

var _gig_beacon: MeshInstance3D


func _ready() -> void:
	_ensure_audio_nodes()


func _exit_tree() -> void:
	shutdown()


func shutdown() -> void:
	if _radio_player != null and is_instance_valid(_radio_player):
		_radio_player.stop()
		if _radio_player.get_parent() == self:
			remove_child(_radio_player)
		_radio_player.free()
		_radio_player = null
	if _radio_client != null and is_instance_valid(_radio_client):
		_radio_client.shutdown()
		if _radio_client.get_parent() == self:
			remove_child(_radio_client)
		_radio_client.free()
		_radio_client = null
	for p: VehicleController in _police_units:
		if is_instance_valid(p):
			p.set_siren_active(false)
			p.shutdown_fx()
			if p.get_parent() == self:
				remove_child(p)
			p.free()
	_police_units.clear()
	_police_idle_despawn_s = 0.0
	_police_recovery_cd_s = 0.0
	if _gig_beacon != null and is_instance_valid(_gig_beacon):
		if _gig_beacon.get_parent() == self:
			remove_child(_gig_beacon)
		_gig_beacon.free()
		_gig_beacon = null


func rebase_origin(shift: Vector3) -> void:
	for p: VehicleController in _police_units:
		if is_instance_valid(p):
			p.global_position += shift
			p.rebase_fx(shift)
	if not active_gig.is_empty():
		var dest: Vector3 = (active_gig.get("dest_pos", Vector3.ZERO) as Vector3) + shift
		active_gig["dest_pos"] = dest
		if _gig_beacon != null and is_instance_valid(_gig_beacon):
			_gig_beacon.position = dest + Vector3(0.0, 2.5, 0.0)


func report_crime(severity: int, target_pos: Vector3, chunk_streamer: ChunkStreamer = null) -> void:
	var gain: float = clampf(float(severity) * HEAT_PER_STAR, 50.0, 250.0)
	wanted_heat = clampf(wanted_heat + gain, 0.0, MAX_HEAT)
	_crime_cooldown_s = 14.0
	var new_stars: int = _heat_to_stars(wanted_heat)
	if new_stars != wanted_stars:
		wanted_stars = new_stars
		wanted_changed.emit(wanted_stars, wanted_stars > 0)
	if wanted_stars > 0 and _police_units.is_empty() and chunk_streamer != null:
		_try_spawn_police_unit(target_pos, chunk_streamer)


func clear_wanted() -> void:
	wanted_heat = 0.0
	wanted_stars = 0
	evading_police = false
	_crime_cooldown_s = 0.0
	for p: VehicleController in _police_units:
		if is_instance_valid(p):
			p.set_siren_active(false)
			p.ai_active = false
	wanted_changed.emit(0, false)


func cycle_radio() -> String:
	_ensure_audio_nodes()
	current_station_idx = (current_station_idx + 1) % RADIO_STATIONS.size()
	radio_active_on_foot = (current_station_idx > 0)
	_apply_radio_state()
	var s_name: String = get_radio_station_name()
	radio_changed.emit(s_name)
	radio_metadata_changed.emit(get_radio_display_text())
	return s_name


func select_radio_station(idx: int, on_foot_toggle: bool = true) -> String:
	_ensure_audio_nodes()
	current_station_idx = clampi(idx, 0, RADIO_STATIONS.size() - 1)
	if on_foot_toggle:
		radio_active_on_foot = (current_station_idx > 0)
	_apply_radio_state()
	var s_name: String = get_radio_station_name()
	radio_changed.emit(s_name)
	radio_metadata_changed.emit(get_radio_display_text())
	return s_name


func set_radio_offline_mode(is_offline: bool) -> void:
	offline_radio_mode = is_offline
	_apply_radio_state()
	radio_metadata_changed.emit(get_radio_display_text())


func set_radio_context(context_str: String) -> void:
	var trimmed: String = context_str.strip_edges()
	if trimmed.is_empty():
		return
	_weather_context_str = trimmed
	if current_station_idx > 0 and not _live_is_streaming:
		radio_metadata_changed.emit(get_radio_display_text())


func get_radio_display_text() -> String:
	if current_station_idx <= 0:
		return ""
	var s_name: String = get_radio_station_name()
	if _live_is_streaming and not _live_now_playing.is_empty():
		return "%s · %s [LIVE]" % [s_name, _live_now_playing]
	var fallback_show: String = "Adana Sabah Yayını"
	match current_station_idx:
		1:
			fallback_show = "Seyhan Akşamları"
		2:
			fallback_show = "JoyTurk Akustik"
		3:
			fallback_show = "Metro Hit Mix"
		4:
			fallback_show = "Çukurova Türküleri"
	return "%s · %s · %s" % [s_name, fallback_show, _weather_context_str]


func get_radio_station_name() -> String:
	return RADIO_STATIONS[clampi(current_station_idx, 0, RADIO_STATIONS.size() - 1)]


func set_in_vehicle(in_car: bool) -> void:
	_in_vehicle = in_car
	if not in_car and not radio_active_on_foot:
		if _radio_player != null and _radio_player.playing:
			_radio_player.stop()
		if _radio_client != null and is_instance_valid(_radio_client):
			_radio_client.stop_stream()
		return
	_apply_radio_state()


func start_adana_gig(
	player_pos: Vector3,
	chunk_streamer: ChunkStreamer,
	origin_chunk_offset: Vector2i,
	districts: Array,
	geo_proj: GeoProjection = null
) -> Dictionary:
	var dest_pos: Vector3 = player_pos + Vector3(165.0, 0.0, -95.0)
	var target_title: String = "Adana Express Delivery"
	var chosen_dist: float = 180.0

	var best_cand: Dictionary = {}
	var best_score: float = 1e9
	if chunk_streamer != null:
		var segs: Array[Dictionary] = chunk_streamer.get_active_road_segments_near(player_pos, 320.0)
		for seg: Dictionary in segs:
			var mid: Vector3 = ((seg["p0"] as Vector3) + (seg["p1"] as Vector3)) * 0.5
			var d: float = Vector2(mid.x - player_pos.x, mid.z - player_pos.z).length()
			if d >= 130.0 and d <= 340.0:
				var score: float = absf(d - 220.0)
				if score < best_score:
					best_score = score
					best_cand = {"pos": mid, "dist": d}

	if not best_cand.is_empty():
		dest_pos = best_cand["pos"] as Vector3
		chosen_dist = float(best_cand["dist"])
		var nearest_d_name: String = _closest_district_name(dest_pos, origin_chunk_offset, districts, geo_proj)
		if not nearest_d_name.is_empty():
			target_title = "Courier: %s" % nearest_d_name
	elif chunk_streamer != null:
		dest_pos.y = chunk_streamer.get_terrain_height_at(dest_pos.x, dest_pos.z)

	var reward: int = clampi(int(roundf(chosen_dist * 1.45 / 10.0)) * 10, 160, 450)
	active_gig = {
		"title": target_title,
		"dest_pos": dest_pos,
		"reward": reward,
	}
	_update_gig_beacon(true, dest_pos)
	gig_started.emit(target_title, reward)
	return active_gig


func get_objective_blip_relative(player_pos: Vector3) -> Variant:
	if active_gig.is_empty():
		return null
	var d: Vector3 = active_gig.get("dest_pos", Vector3.ZERO) as Vector3
	return Vector2(d.x - player_pos.x, d.z - player_pos.z)


func get_police_blips_relative(player_pos: Vector3, max_radius_m: float = 200.0) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var max_sq: float = max_radius_m * max_radius_m
	for p: VehicleController in _police_units:
		if not is_instance_valid(p) or not p.is_inside_tree():
			continue
		var rel: Vector2 = Vector2(p.global_position.x - player_pos.x, p.global_position.z - player_pos.z)
		if rel.length_squared() <= max_sq:
			out.append(rel)
	return out


func take_nearest_police_for_hijack(player_pos: Vector3, max_dist_m: float = 5.5) -> VehicleController:
	var best_idx: int = -1
	var best_d: float = max_dist_m
	for i: int in range(_police_units.size()):
		var p: VehicleController = _police_units[i]
		if not is_instance_valid(p):
			continue
		var d: float = Vector2(p.global_position.x - player_pos.x, p.global_position.z - player_pos.z).length()
		if d < best_d:
			best_d = d
			best_idx = i
	if best_idx == -1:
		return null
	var picked: VehicleController = _police_units[best_idx]
	_police_units.remove_at(best_idx)
	picked.ai_active = false
	picked.ai_throttle = 0.0
	picked.ai_steer = 0.0
	picked.ai_handbrake = false
	picked.set_siren_active(true)
	return picked


func trigger_wasted(player: Node, _active_veh: Node) -> void:
	if is_wasted_or_busted:
		return
	is_wasted_or_busted = true
	state_banner_timer = 2.8
	_bust_timer = 0.0
	clear_wanted()
	if player != null and is_instance_valid(player):
		if player is Node3D:
			var pn: Node3D = player as Node3D
			if pn.is_inside_tree():
				pn.global_position = HOSPITAL_ENU_POS
			else:
				pn.position = HOSPITAL_ENU_POS
		if player.has_method("respawn_clean"):
			player.call("respawn_clean", HOSPITAL_ENU_POS)
		elif player.has_method("heal"):
			player.call("heal", 100.0)
	player_wasted.emit(100, HOSPITAL_ENU_POS)


func trigger_busted(player: Node, _active_veh: Node) -> void:
	if is_wasted_or_busted:
		return
	is_wasted_or_busted = true
	state_banner_timer = 2.8
	_bust_timer = 0.0
	clear_wanted()
	if player != null and is_instance_valid(player):
		if player is Node3D:
			var pn: Node3D = player as Node3D
			if pn.is_inside_tree():
				pn.global_position = POLICE_ENU_POS
			else:
				pn.position = POLICE_ENU_POS
	player_busted.emit(120, POLICE_ENU_POS)


func get_nearest_service_prompt(
	player_pos: Vector3,
	in_car: bool,
	origin_chunk_offset: Vector2i,
	_geo_proj: GeoProjection
) -> Dictionary:
	var origin_shift: Vector3 = Vector3(float(origin_chunk_offset.x), 0.0, float(origin_chunk_offset.y)) * GeoProjection.CHUNK_SIZE_M
	var best_dict: Dictionary = {}
	var best_dist: float = 1e9
	for loc: Dictionary in SERVICE_LOCATIONS:
		var kind: String = str(loc.get("kind", ""))
		if kind == "tamirhane" and not in_car:
			continue
		var max_r: float = 12.0 if kind == "tamirhane" else 9.0
		var world_pos: Vector3 = (loc.get("enu", Vector3.ZERO) as Vector3) - origin_shift
		var d: float = Vector2(world_pos.x - player_pos.x, world_pos.z - player_pos.z).length()
		if d <= max_r and d < best_dist:
			best_dist = d
			best_dict = {
				"kind": kind,
				"name": str(loc.get("name", "")),
				"cost": int(loc.get("cost", 0)),
				"pos": world_pos,
				"dist": d,
			}
	return best_dict


func activate_service(service_dict: Dictionary, player: Node, active_veh: Node) -> String:
	if service_dict.is_empty():
		return ""
	var kind: String = str(service_dict.get("kind", ""))
	if kind == "kebap":
		if player != null and is_instance_valid(player) and player.has_method("heal"):
			player.call("heal", 55.0)
		return "Adana Kebap & Şalgam: +55 HP (-₺25)"
	if kind == "tamirhane":
		if active_veh != null and is_instance_valid(active_veh) and active_veh.has_method("repair_and_repaint"):
			active_veh.call("repair_and_repaint", Color(0.92, 0.24, 0.18))
		clear_wanted()
		return "Tamirhane: Repaired & Repainted (-₺100)"
	return ""


func get_service_blips(
	player_pos: Vector3,
	origin_chunk_offset: Vector2i,
	_geo_proj: GeoProjection
) -> Array[Dictionary]:
	var origin_shift: Vector3 = Vector3(float(origin_chunk_offset.x), 0.0, float(origin_chunk_offset.y)) * GeoProjection.CHUNK_SIZE_M
	var out: Array[Dictionary] = []
	for loc: Dictionary in SERVICE_LOCATIONS:
		var world_pos: Vector3 = (loc.get("enu", Vector3.ZERO) as Vector3) - origin_shift
		out.append({
			"rel": Vector2(world_pos.x - player_pos.x, world_pos.z - player_pos.z),
			"kind": str(loc.get("kind", "")),
		})
	return out


func update_sandbox(delta: float, target_pos: Vector3, chunk_streamer: ChunkStreamer, player: Node = null, active_veh: Node = null) -> void:
	if delta <= 0.0:
		return

	if state_banner_timer > 0.0:
		state_banner_timer = maxf(0.0, state_banner_timer - delta)
		if state_banner_timer <= 0.0:
			is_wasted_or_busted = false

	# 1. Active Gig completion check
	if not active_gig.is_empty():
		var dest: Vector3 = active_gig.get("dest_pos", Vector3.ZERO) as Vector3
		var d_xz: float = Vector2(dest.x - target_pos.x, dest.z - target_pos.z).length()
		if d_xz < 13.5:
			var done_title: String = str(active_gig.get("title", "Delivery"))
			var reward: int = int(active_gig.get("reward", 200))
			active_gig.clear()
			_update_gig_beacon(false, Vector3.ZERO)
			gig_completed.emit(done_title, reward)

	# 2. Police Pursuit & Wanted Heat Decay
	_crime_cooldown_s = maxf(0.0, _crime_cooldown_s - delta)
	_police_spawn_cd_s = maxf(0.0, _police_spawn_cd_s - delta)
	_police_recovery_cd_s = maxf(0.0, _police_recovery_cd_s - delta)
	if wanted_stars > 0:
		_police_idle_despawn_s = 0.0
	else:
		_police_idle_despawn_s += delta

	var desired_police: int = clampi(wanted_stars, 0, MAX_POLICE_UNITS)
	if desired_police > _police_units.size() and _police_spawn_cd_s <= 0.0 and chunk_streamer != null:
		if _try_spawn_police_unit(target_pos, chunk_streamer):
			_police_spawn_cd_s = 5.5

	var any_close_cop: bool = false
	var any_bust_cop: bool = false
	var kept_police: Array[VehicleController] = []
	var needs_compact: bool = false
	for p: VehicleController in _police_units:
		if not is_instance_valid(p):
			needs_compact = true
			continue
		if not p.is_inside_tree():
			if wanted_stars <= 0 and _police_idle_despawn_s >= 6.0:
				p.set_siren_active(false)
				p.shutdown_fx()
				if p.get_parent() == self:
					remove_child(p)
				p.free()
				needs_compact = true
			else:
				kept_police.append(p)
			continue
		var rel: Vector3 = target_pos - p.global_position
		var dist: float = Vector2(rel.x, rel.z).length()
		if dist < 95.0:
			any_close_cop = true
		if dist <= 7.5:
			any_bust_cop = true
		if wanted_stars <= 0:
			if _police_idle_despawn_s >= 6.0 or dist > 140.0:
				p.set_siren_active(false)
				p.shutdown_fx()
				if p.get_parent() == self:
					remove_child(p)
				p.free()
				needs_compact = true
				continue
			p.ai_active = false
			p.ai_throttle = 0.0
			p.ai_handbrake = true
			p.set_siren_active(false)
			kept_police.append(p)
			continue

		kept_police.append(p)
		if dist > 230.0 and chunk_streamer != null:
			_relocate_police_near(p, target_pos, chunk_streamer)
			continue

		# Upright recovery if flipped
		if p.global_transform.basis.y.y < 0.35 and _police_recovery_cd_s <= 0.0:
			p.global_position.y += 1.2
			p.rotation.z = 0.0
			p.rotation.x = 0.0
			_police_recovery_cd_s = 1.5

		var fwd: Vector3 = -p.global_transform.basis.z
		fwd.y = 0.0
		var flat_dir: Vector3 = Vector3(rel.x, 0.0, rel.z)
		if flat_dir.length_squared() > 1.0:
			flat_dir = flat_dir.normalized()
			var signed_ang: float = fwd.signed_angle_to(flat_dir, Vector3.UP)
			p.ai_active = true
			p.ai_steer = clampf(signed_ang * 1.45, -1.0, 1.0)
			if dist < 11.0:
				p.ai_throttle = 0.0
				p.ai_handbrake = true
			elif absf(signed_ang) > 1.35 and p.speed_kmh > 28.0:
				p.ai_throttle = 0.35
				p.ai_handbrake = true
			else:
				p.ai_throttle = 0.85 if dist > 35.0 else 0.58
				p.ai_handbrake = false
			p.set_siren_active(true)

	if needs_compact:
		_police_units = kept_police

	var stopped_or_on_foot: bool = (active_veh == null) or (not is_instance_valid(active_veh)) or (float(active_veh.get("speed_kmh")) < 4.0)
	if wanted_stars >= 1 and any_bust_cop and stopped_or_on_foot and not is_wasted_or_busted:
		_bust_timer += delta
		if _bust_timer >= 2.8:
			trigger_busted(player, active_veh)
	else:
		_bust_timer = 0.0

	evading_police = (wanted_stars > 0) and not any_close_cop
	if wanted_stars > 0 and _crime_cooldown_s <= 0.0 and not any_close_cop:
		wanted_heat = maxf(0.0, wanted_heat - 11.0 * delta)
		var updated_stars: int = _heat_to_stars(wanted_heat)
		if updated_stars != wanted_stars:
			wanted_stars = updated_stars
			wanted_changed.emit(wanted_stars, wanted_stars > 0 and not evading_police)
			if wanted_stars == 0:
				clear_wanted()


static func _heat_to_stars(heat: float) -> int:
	if heat <= 1.0:
		return 0
	return clampi(int(ceil(heat / HEAT_PER_STAR)), 1, 5)


func _try_spawn_police_unit(target_pos: Vector3, chunk_streamer: ChunkStreamer) -> bool:
	var segs: Array[Dictionary] = chunk_streamer.get_active_road_segments_near(target_pos, 115.0)
	var chosen: Dictionary = {}
	var best_score: float = 1e9
	for seg: Dictionary in segs:
		var p0: Vector3 = seg["p0"] as Vector3
		var p1: Vector3 = seg["p1"] as Vector3
		var mid: Vector3 = (p0 + p1) * 0.5
		var d: float = Vector2(mid.x - target_pos.x, mid.z - target_pos.z).length()
		if d >= 52.0 and d <= 105.0:
			var sc: float = absf(d - 75.0)
			if sc < best_score:
				best_score = sc
				chosen = seg
	if chosen.is_empty():
		return false
	var p0_c: Vector3 = chosen["p0"] as Vector3
	var p1_c: Vector3 = chosen["p1"] as Vector3
	var mid_c: Vector3 = (p0_c + p1_c) * 0.5
	var dir_xz: Vector3 = Vector3(p1_c.x - p0_c.x, 0.0, p1_c.z - p0_c.z)
	if (target_pos - mid_c).dot(dir_xz) < 0.0:
		dir_xz = -dir_xz
	var yaw: float = atan2(-dir_xz.x, -dir_xz.z) if dir_xz.length_squared() > 0.01 else 0.0
	var cop: VehicleController = VehicleController.new()
	cop.name = "PoliceUnit_%d" % _police_units.size()
	cop.configure_vehicle(VehicleMeshFactory.VehicleType.POLICE, Color(0.95, 0.96, 0.98))
	add_child(cop)
	cop.global_position = Vector3(mid_c.x, chunk_streamer.get_terrain_height_at(mid_c.x, mid_c.z) + 0.65, mid_c.z)
	cop.rotation = Vector3(0.0, yaw, 0.0)
	cop.ai_active = true
	cop.set_siren_active(true)
	_police_units.append(cop)
	return true


func _relocate_police_near(cop: VehicleController, target_pos: Vector3, chunk_streamer: ChunkStreamer) -> void:
	var segs: Array[Dictionary] = chunk_streamer.get_active_road_segments_near(target_pos, 105.0)
	for seg: Dictionary in segs:
		var mid: Vector3 = ((seg["p0"] as Vector3) + (seg["p1"] as Vector3)) * 0.5
		var d: float = Vector2(mid.x - target_pos.x, mid.z - target_pos.z).length()
		if d >= 55.0 and d <= 98.0:
			cop.linear_velocity = Vector3.ZERO
			cop.angular_velocity = Vector3.ZERO
			cop.global_position = Vector3(mid.x, chunk_streamer.get_terrain_height_at(mid.x, mid.z) + 0.65, mid.z)
			return


func _closest_district_name(world_pos: Vector3, origin_chunk_offset: Vector2i, districts: Array, geo_proj: GeoProjection) -> String:
	if geo_proj == null or districts.is_empty():
		return ""
	var best_name: String = ""
	var best_d: float = 1e9
	var origin_shift: Vector3 = Vector3(float(origin_chunk_offset.x), 0.0, float(origin_chunk_offset.y)) * GeoProjection.CHUNK_SIZE_M
	for item: Variant in districts:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item as Dictionary
		var d_enu: Vector3 = geo_proj.lat_lon_to_enu(float(d.get("lat", 0.0)), float(d.get("lon", 0.0)), 0.0) - origin_shift
		var dist: float = Vector2(d_enu.x - world_pos.x, d_enu.z - world_pos.z).length()
		if dist < best_d:
			best_d = dist
			best_name = str(d.get("name", ""))
	return best_name


func _update_gig_beacon(show_b: bool, dest_pos: Vector3) -> void:
	if not show_b:
		if _gig_beacon != null and is_instance_valid(_gig_beacon):
			_gig_beacon.visible = false
		return
	if _gig_beacon == null:
		_gig_beacon = MeshInstance3D.new()
		_gig_beacon.name = "GigBeacon"
		var cyl: CylinderMesh = CylinderMesh.new()
		cyl.top_radius = 1.6
		cyl.bottom_radius = 2.2
		cyl.height = 18.0
		cyl.radial_segments = 10
		cyl.rings = 1
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.albedo_color = Color(0.98, 0.78, 0.24, 0.28)
		mat.emission_enabled = true
		mat.emission = Color(0.98, 0.78, 0.24)
		mat.emission_energy_multiplier = 1.4
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		cyl.material = mat
		_gig_beacon.mesh = cyl
		_gig_beacon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_gig_beacon)
	_gig_beacon.position = dest_pos + Vector3(0.0, 9.0, 0.0)
	_gig_beacon.visible = true


func _ensure_audio_nodes() -> void:
	if _radio_player == null:
		_radio_player = AudioStreamPlayer.new()
		_radio_player.name = "CarRadioPlayer"
		_radio_player.volume_db = -21.0
		add_child(_radio_player)
	if _radio_client == null:
		_radio_client = RadioStreamClient.new()
		_radio_client.name = "RadioStreamClient"
		add_child(_radio_client)
		if not _radio_client.metadata_updated.is_connected(_on_radio_metadata_updated):
			_radio_client.metadata_updated.connect(_on_radio_metadata_updated)


func _on_radio_metadata_updated(_station_id: String, now_playing: String, is_live: bool) -> void:
	_live_now_playing = now_playing
	_live_is_streaming = is_live
	radio_metadata_changed.emit(get_radio_display_text())


func _apply_radio_state() -> void:
	if _radio_player == null:
		return
	var should_play: bool = (_in_vehicle or radio_active_on_foot) and current_station_idx > 0
	if not should_play:
		if _radio_player.playing:
			_radio_player.stop()
		if _radio_client != null and is_instance_valid(_radio_client):
			_radio_client.stop_stream()
		_live_is_streaming = false
		_live_now_playing = ""
		return
	if _station_streams.is_empty():
		_station_streams = [
			AudioStreamWAV.new(),
			create_station_wav(1),
			create_station_wav(2),
			create_station_wav(3),
			create_station_wav(4),
		]
	var wav: AudioStreamWAV = _station_streams[clampi(current_station_idx, 0, _station_streams.size() - 1)]
	if not offline_radio_mode and _radio_client != null and is_instance_valid(_radio_client):
		if _radio_player.playing:
			_radio_player.stop()
		var st_idx: int = clampi(current_station_idx, 0, RadioStreamClient.STATIONS.size() - 1)
		var st: Dictionary = RadioStreamClient.STATIONS[st_idx]
		_radio_client.play_station(String(st.get("name", "")), String(st.get("url", "")), wav, true)
		return
	if _radio_client != null and is_instance_valid(_radio_client):
		_radio_client.stop_stream()
		_live_is_streaming = false
		_live_now_playing = ""
	if _radio_player.stream != wav:
		_radio_player.stream = wav
	if not _radio_player.playing:
		_radio_player.play()


static func create_station_wav(station_idx: int) -> AudioStreamWAV:
	var sr: int = 16000
	var n: int = sr * 6 # 6-second seamless evolving musical loop
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)

	var bass_freqs: PackedFloat32Array
	var lead_freqs: PackedFloat32Array
	var pad_freqs: PackedFloat32Array
	match station_idx:
		1: # Barış Radyo 104.8 (Adana) - Warm Hijaz groove
			bass_freqs = PackedFloat32Array([110.0, 110.0, 116.54, 110.0, 146.83, 138.59, 116.54, 110.0])
			lead_freqs = PackedFloat32Array([440.0, 466.16, 554.37, 466.16, 587.33, 554.37, 466.16, 440.0])
			pad_freqs = PackedFloat32Array([220.0, 277.18, 329.63, 277.18, 293.66, 349.23, 277.18, 220.0])
		2: # JoyTurk FM - Warm acoustic pop progression
			bass_freqs = PackedFloat32Array([98.0, 98.0, 123.47, 123.47, 110.0, 110.0, 87.31, 87.31])
			lead_freqs = PackedFloat32Array([293.66, 369.99, 440.0, 392.0, 329.63, 440.0, 392.0, 349.23])
			pad_freqs = PackedFloat32Array([196.0, 246.94, 293.66, 246.94, 220.0, 261.63, 220.0, 174.61])
		3: # Metro FM - Driving synth pop
			bass_freqs = PackedFloat32Array([82.41, 82.41, 98.0, 98.0, 110.0, 110.0, 98.0, 82.41])
			lead_freqs = PackedFloat32Array([329.63, 392.0, 493.88, 659.25, 440.0, 523.25, 659.25, 523.25])
			pad_freqs = PackedFloat32Array([164.81, 196.0, 246.94, 196.0, 220.0, 261.63, 246.94, 196.0])
		_: # Anadolu Türkü FM - Baglama-inspired modal groove
			bass_freqs = PackedFloat32Array([110.0, 110.0, 130.81, 110.0, 146.83, 130.81, 123.47, 110.0])
			lead_freqs = PackedFloat32Array([329.63, 392.0, 440.0, 392.0, 523.25, 440.0, 392.0, 329.63])
			pad_freqs = PackedFloat32Array([220.0, 261.63, 293.66, 261.63, 220.0, 293.66, 246.94, 220.0])

	var mean_sum: float = 0.0
	for i: int in range(n):
		var t: float = float(i) / float(sr)
		var bar_phase: float = float(i) / float(n) * 24.0
		var step_i: int = int(floor(bar_phase)) % 8
		var step_frac: float = fmod(bar_phase, 1.0)
		var env_kick: float = exp(-fmod(bar_phase * 0.5, 1.0) * 14.0)
		var env_note: float = exp(-step_frac * 3.6)
		var swell: float = 0.7 + 0.3 * sin(TAU * (t / 6.0))
		var bf: float = bass_freqs[step_i]
		var lf: float = lead_freqs[step_i]
		var pf: float = pad_freqs[step_i]
		var kick: float = sin(TAU * (58.0 + 36.0 * env_kick) * t) * env_kick * 0.10
		var bass: float = (sin(TAU * bf * t) + 0.35 * sin(TAU * bf * 2.0 * t)) * 0.075
		var pad: float = (sin(TAU * pf * t) + 0.25 * sin(TAU * pf * 1.5 * t)) * 0.045 * swell
		var lead: float = sin(TAU * lf * t) * env_note * 0.065
		var s: float = kick + bass + pad + lead
		samples[i] = s
		mean_sum += s

	var dc: float = mean_sum / float(n)
	for i: int in range(n):
		var val: float = clampf(samples[i] - dc, -0.22, 0.22)
		data.encode_s16(i * 2, int(roundf(val * 32767.0)))

	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = n
	w.data = data
	return w
