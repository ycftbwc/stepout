class_name RadioStreamClient
extends Node

signal metadata_updated(station_id: String, now_playing: String, is_live_stream: bool)
signal stream_failed(station_id: String, reason: String)

const STATIONS: Array[Dictionary] = [
	{"name": "Radio Off", "url": "", "fallback_show": ""},
	{"name": "Barış Radyo 104.8 (Adana)", "url": "https://yayin2.canliyayin.org:9350/stream?/;stream.mp3", "fallback_show": "Adana Yerel Yayın · Haber & Müzik"},
	{"name": "JoyTurk FM", "url": "https://playerservices.streamtheworld.com/api/livestream-redirect/JOY_TURK_SC", "fallback_show": "Türkçe Pop & Akustik Seçkiler"},
	{"name": "Metro FM", "url": "https://playerservices.streamtheworld.com/api/livestream-redirect/METRO_FM_SC", "fallback_show": "Dünya Listeleri & Elektronik"},
	{"name": "Anadolu Türkü FM", "url": "https://live.radyositesihazir.com/8078/stream", "fallback_show": "Anadolu Ezgileri & Folklor"},
]

const MIN_FIRST_CHUNK_BYTES: int = 20480
const CHUNK_BYTES: int = 40960
const MAX_CHUNK_QUEUE: int = 4
const MAX_REDIRECTS: int = 4
const MAX_RETRIES: int = 2

var volume_db: float = -18.0:
	set(value):
		volume_db = value
		if is_instance_valid(_player_a):
			_player_a.volume_db = volume_db
		if is_instance_valid(_player_b):
			_player_b.volume_db = volume_db

var _player_a: AudioStreamPlayer = null
var _player_b: AudioStreamPlayer = null
var _active_player_is_a: bool = true
var _using_live_mp3: bool = false
var _chunk_queue: Array[AudioStreamMP3] = []
var _fallback_wav: AudioStreamWAV = null

var _thread: Thread = null
var _mutex: Mutex = Mutex.new()
var _stop_requested: bool = false
var _stream_gen: int = 0
var _active_station_id: String = ""


func _exit_tree() -> void:
	shutdown()


func _ensure_players() -> void:
	if not is_instance_valid(_player_a):
		_player_a = AudioStreamPlayer.new()
		_player_a.name = "RadioPlayerA"
		_player_a.volume_db = volume_db
		add_child(_player_a)
	if not is_instance_valid(_player_b):
		_player_b = AudioStreamPlayer.new()
		_player_b.name = "RadioPlayerB"
		_player_b.volume_db = volume_db
		add_child(_player_b)


func play_station(station_id: String, stream_url: String, fallback_wav: AudioStreamWAV, allow_live_http: bool = true) -> void:
	_stop_worker()
	_chunk_queue.clear()
	_using_live_mp3 = false
	_active_player_is_a = true
	_active_station_id = station_id
	_fallback_wav = fallback_wav

	_ensure_players()
	_player_a.stop()
	_player_b.stop()

	if fallback_wav != null:
		_player_a.stream = fallback_wav
		_player_a.play()

	if not allow_live_http or stream_url.is_empty():
		return
	if DisplayServer.get_name().to_lower().contains("headless"):
		return

	_mutex.lock()
	_stop_requested = false
	_stream_gen += 1
	var gen: int = _stream_gen
	_mutex.unlock()

	_thread = Thread.new()
	_thread.start(_stream_worker_loop.bind(station_id, stream_url, gen))


func stop_stream() -> void:
	_stop_worker()
	_chunk_queue.clear()
	_using_live_mp3 = false
	_active_station_id = ""
	_fallback_wav = null
	if is_instance_valid(_player_a):
		_player_a.stop()
		_player_a.stream = null
	if is_instance_valid(_player_b):
		_player_b.stop()
		_player_b.stream = null


func shutdown() -> void:
	stop_stream()
	if is_instance_valid(_player_a):
		if _player_a.get_parent() == self:
			remove_child(_player_a)
		_player_a.free()
		_player_a = null
	if is_instance_valid(_player_b):
		if _player_b.get_parent() == self:
			remove_child(_player_b)
		_player_b.free()
		_player_b = null


func _stop_worker() -> void:
	_mutex.lock()
	_stop_requested = true
	_stream_gen += 1
	_mutex.unlock()

	if _thread != null:
		if _thread.is_started():
			_thread.wait_to_finish()
		_thread = null


func _should_stop(gen: int) -> bool:
	_mutex.lock()
	var stop_now: bool = _stop_requested or (_stream_gen != gen)
	_mutex.unlock()
	return stop_now


func _process(_delta: float) -> void:
	if not _using_live_mp3:
		return
	if not is_instance_valid(_player_a) or not is_instance_valid(_player_b):
		return

	var active_player: AudioStreamPlayer = _player_a if _active_player_is_a else _player_b
	var inactive_player: AudioStreamPlayer = _player_b if _active_player_is_a else _player_a

	var should_advance: bool = false
	if not active_player.playing:
		should_advance = true
	elif active_player.stream != null:
		var length: float = active_player.stream.get_length()
		if length > 0.0 and active_player.get_playback_position() >= length - 0.045:
			should_advance = true

	if should_advance and not _chunk_queue.is_empty():
		var next_mp3: AudioStreamMP3 = _chunk_queue.pop_front()
		inactive_player.stream = next_mp3
		inactive_player.volume_db = volume_db
		inactive_player.play()
		_active_player_is_a = not _active_player_is_a


func _enqueue_mp3_bytes(gen: int, station_id: String, mp3_bytes: PackedByteArray) -> void:
	if mp3_bytes.is_empty():
		return
	_mutex.lock()
	var valid_gen: bool = (gen == _stream_gen) and not _stop_requested
	_mutex.unlock()
	if not valid_gen or station_id != _active_station_id:
		return

	var mp3 := AudioStreamMP3.new()
	mp3.data = mp3_bytes
	mp3.loop = false

	while _chunk_queue.size() >= MAX_CHUNK_QUEUE:
		_chunk_queue.pop_front()
	_chunk_queue.append(mp3)

	if not _using_live_mp3:
		_using_live_mp3 = true
		_ensure_players()
		_player_a.stop()
		_player_b.stop()
		var first_mp3: AudioStreamMP3 = _chunk_queue.pop_front()
		_player_a.stream = first_mp3
		_player_a.volume_db = volume_db
		_player_a.play()
		_active_player_is_a = true


func _emit_metadata(gen: int, station_id: String, now_playing: String, is_live_stream: bool) -> void:
	_mutex.lock()
	var valid_gen: bool = (gen == _stream_gen) and not _stop_requested
	_mutex.unlock()
	if not valid_gen or station_id != _active_station_id:
		return
	metadata_updated.emit(station_id, now_playing, is_live_stream)


func _emit_failed(gen: int, station_id: String, reason: String) -> void:
	_mutex.lock()
	var valid_gen: bool = (gen == _stream_gen) and not _stop_requested
	_mutex.unlock()
	if not valid_gen or station_id != _active_station_id:
		return
	if _using_live_mp3:
		_using_live_mp3 = false
		_chunk_queue.clear()
		if is_instance_valid(_player_a):
			_player_a.stop()
		if is_instance_valid(_player_b):
			_player_b.stop()
		if _fallback_wav != null and is_instance_valid(_player_a):
			_player_a.stream = _fallback_wav
			_player_a.volume_db = volume_db
			_player_a.play()
			_active_player_is_a = true
	stream_failed.emit(station_id, reason)


func _stream_worker_loop(station_id: String, initial_url: String, gen: int) -> void:
	var last_reason: String = "Stream disconnected"
	for attempt in range(MAX_RETRIES + 1):
		if _should_stop(gen):
			return
		if attempt > 0:
			OS.delay_msec(600)
			if _should_stop(gen):
				return

		last_reason = _connect_and_stream(station_id, initial_url, gen)
		if _should_stop(gen):
			return

	call_deferred("_emit_failed", gen, station_id, last_reason)


func _connect_and_stream(station_id: String, initial_url: String, gen: int) -> String:
	var current_url: String = initial_url
	var http: HTTPClient = null
	var connected: bool = false

	for _redirect_idx in range(MAX_REDIRECTS + 1):
		if _should_stop(gen):
			return ""

		var parsed: Dictionary = _parse_url(current_url)
		if parsed.is_empty():
			return "Invalid stream URL"

		var use_tls: bool = parsed["scheme"] == "https"
		var host: String = parsed["host"]
		var port: int = parsed["port"]
		var path: String = parsed["path"]

		http = HTTPClient.new()
		var tls_opts: TLSOptions = TLSOptions.client() if use_tls else null
		var err: Error = http.connect_to_host(host, port, tls_opts)
		if err != OK:
			return "Connect error: %d" % err

		while http.get_status() == HTTPClient.STATUS_CONNECTING or http.get_status() == HTTPClient.STATUS_RESOLVING:
			if _should_stop(gen):
				http.close()
				return ""
			http.poll()
			OS.delay_msec(10)

		if http.get_status() != HTTPClient.STATUS_CONNECTED:
			var status_code: int = http.get_status()
			http.close()
			return "Connection failed (%d)" % status_code

		var headers := PackedStringArray([
			"User-Agent: StepOut/0.1",
			"Icy-MetaData: 1",
			"Accept: */*",
			"Connection: close",
		])
		err = http.request(HTTPClient.METHOD_GET, path, headers)
		if err != OK:
			http.close()
			return "Request error: %d" % err

		while http.get_status() == HTTPClient.STATUS_REQUESTING:
			if _should_stop(gen):
				http.close()
				return ""
			http.poll()
			OS.delay_msec(10)

		if not http.has_response():
			http.close()
			return "No HTTP response"

		var code: int = http.get_response_code()
		if code in [301, 302, 303, 307, 308]:
			var resp_headers: Dictionary = http.get_response_headers_as_dictionary()
			var location: String = ""
			for k in resp_headers.keys():
				if String(k).to_lower() == "location":
					location = String(resp_headers[k]).strip_edges()
					break
			http.close()
			if location.is_empty():
				return "Redirect missing Location"
			if location.begins_with("/"):
				var default_port: int = 443 if use_tls else 80
				var port_suffix: String = "" if port == default_port else (":%d" % port)
				current_url = "%s://%s%s%s" % [parsed["scheme"], host, port_suffix, location]
			else:
				current_url = location
			continue

		if code < 200 or code >= 300:
			http.close()
			return "HTTP %d" % code

		connected = true
		break

	if not connected or http == null:
		return "Too many redirects"

	var icy_metaint: int = 0
	var headers_dict: Dictionary = http.get_response_headers_as_dictionary()
	for k in headers_dict.keys():
		if String(k).to_lower() == "icy-metaint":
			icy_metaint = int(String(headers_dict[k]).strip_edges())
			break

	call_deferred("_emit_metadata", gen, station_id, "", true)

	var audio_buf := PackedByteArray()
	var meta_buf := PackedByteArray()
	var audio_bytes_until_meta: int = icy_metaint
	var reading_meta_len: bool = false
	var meta_bytes_remaining: int = 0
	var first_chunk_sent: bool = false

	while not _should_stop(gen):
		var status: int = http.get_status()
		if status != HTTPClient.STATUS_BODY and status != HTTPClient.STATUS_CONNECTED:
			break

		http.poll()
		var chunk: PackedByteArray = http.read_response_body_chunk()
		if chunk.is_empty():
			OS.delay_msec(10)
			continue

		if icy_metaint <= 0:
			audio_buf.append_array(chunk)
		else:
			var idx: int = 0
			var total: int = chunk.size()
			while idx < total:
				if reading_meta_len:
					meta_bytes_remaining = int(chunk[idx]) * 16
					reading_meta_len = false
					idx += 1
					if meta_bytes_remaining == 0:
						audio_bytes_until_meta = icy_metaint
				elif meta_bytes_remaining > 0:
					var take: int = mini(meta_bytes_remaining, total - idx)
					meta_buf.append_array(chunk.slice(idx, idx + take))
					idx += take
					meta_bytes_remaining -= take
					if meta_bytes_remaining == 0:
						var title: String = _extract_stream_title(meta_buf)
						meta_buf.clear()
						if not title.is_empty():
							call_deferred("_emit_metadata", gen, station_id, title, true)
						audio_bytes_until_meta = icy_metaint
				else:
					var take_audio: int = mini(audio_bytes_until_meta, total - idx)
					audio_buf.append_array(chunk.slice(idx, idx + take_audio))
					idx += take_audio
					audio_bytes_until_meta -= take_audio
					if audio_bytes_until_meta == 0:
						reading_meta_len = true

		var target_bytes: int = CHUNK_BYTES if first_chunk_sent else MIN_FIRST_CHUNK_BYTES
		if audio_buf.size() >= target_bytes:
			var split_pos: int = _find_last_mpeg_sync(audio_buf)
			if split_pos > 0:
				var packet: PackedByteArray = audio_buf.slice(0, split_pos)
				audio_buf = audio_buf.slice(split_pos, audio_buf.size())
				first_chunk_sent = true
				call_deferred("_enqueue_mp3_bytes", gen, station_id, packet)

	http.close()
	return "Stream disconnected"


func _find_last_mpeg_sync(buf: PackedByteArray) -> int:
	var n: int = buf.size()
	if n < 4:
		return -1
	var i: int = n - 4
	while i >= 0:
		if buf[i] == 0xFF and (buf[i + 1] & 0xE0) == 0xE0 and ((buf[i + 1] >> 1) & 0x03) != 0 and (buf[i + 2] >> 4) != 15 and ((buf[i + 2] >> 2) & 0x03) != 3:
			return i
		i -= 1
	return -1


func _extract_stream_title(meta_bytes: PackedByteArray) -> String:
	var raw: String = meta_bytes.get_string_from_utf8()
	var marker: String = "StreamTitle='"
	var start_idx: int = raw.find(marker)
	if start_idx == -1:
		return ""
	start_idx += marker.length()
	var end_idx: int = raw.find("';", start_idx)
	if end_idx == -1:
		end_idx = raw.find("'", start_idx)
	if end_idx == -1:
		return ""
	return raw.substr(start_idx, end_idx - start_idx).strip_edges()


func _parse_url(url: String) -> Dictionary:
	var scheme: String = ""
	var rest: String = ""
	if url.begins_with("https://"):
		scheme = "https"
		rest = url.substr(8)
	elif url.begins_with("http://"):
		scheme = "http"
		rest = url.substr(7)
	else:
		return {}

	var slash_idx: int = rest.find("/")
	var host_port: String = rest if slash_idx == -1 else rest.substr(0, slash_idx)
	var path: String = "/" if slash_idx == -1 else rest.substr(slash_idx)

	var colon_idx: int = host_port.find(":")
	var host: String = host_port if colon_idx == -1 else host_port.substr(0, colon_idx)
	var port: int = 443 if scheme == "https" else 80
	if colon_idx != -1:
		port = int(host_port.substr(colon_idx + 1))

	if host.is_empty():
		return {}
	return {
		"scheme": scheme,
		"host": host,
		"port": port,
		"path": path,
	}
