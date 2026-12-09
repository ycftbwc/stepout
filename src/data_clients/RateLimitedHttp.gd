class_name RateLimitedHttp
extends RefCounted

const USER_AGENT := "StepOut/0.1 (Linux; +https://github.com/ycftbwc/stepout)"
const DEFAULT_MAX_RETRIES := 2
const DEFAULT_BASE_BACKOFF_MS := 1000

var offline_mode: bool = false
var max_retries: int = DEFAULT_MAX_RETRIES

var _last_request_ms: Dictionary = {}
var _host_intervals_ms: Dictionary = {}
var _rate_mutex: Mutex = Mutex.new()


func configure_host_interval(host: String, min_interval_ms: int) -> void:
	_rate_mutex.lock()
	_host_intervals_ms[host.to_lower()] = maxi(0, min_interval_ms)
	_rate_mutex.unlock()


func can_request_now(host: String) -> bool:
	var key: String = host.to_lower()
	_rate_mutex.lock()
	var min_interval: int = int(_host_intervals_ms.get(key, 0))
	if min_interval <= 0:
		_rate_mutex.unlock()
		return true
	var last_ms: int = int(_last_request_ms.get(key, -min_interval))
	_rate_mutex.unlock()
	return (Time.get_ticks_msec() - last_ms) >= min_interval


func compute_backoff_ms(attempt: int, retry_after_s: int = -1, status_code: int = 0) -> int:
	if retry_after_s >= 0:
		return retry_after_s * 1000
	if status_code == 429 or status_code == 504:
		var exp_ms: int = 30000 * int(pow(2.0, float(maxi(0, attempt))))
		return mini(exp_ms, 120000)
	var base_ms: int = DEFAULT_BASE_BACKOFF_MS * int(pow(2.0, float(maxi(0, attempt))))
	return mini(base_ms, 60000)


func fetch_sync(
	url: String,
	method: int = HTTPClient.METHOD_GET,
	body: String = "",
	extra_headers: PackedStringArray = PackedStringArray(),
	timeout_ms: int = 15000
) -> Dictionary:
	if offline_mode:
		return {
			"ok": false,
			"offline": true,
			"status": 0,
			"body": PackedByteArray(),
			"error": "offline_mode",
		}

	var parsed: Dictionary = _parse_url(url)
	if not bool(parsed.get("valid", false)):
		return {
			"ok": false,
			"offline": false,
			"status": 0,
			"body": PackedByteArray(),
			"error": "invalid_url",
		}

	var host: String = str(parsed["host"])
	var port: int = int(parsed["port"])
	var use_tls: bool = bool(parsed["use_tls"])
	var path_query: String = str(parsed["path_query"])

	var attempt: int = 0
	var last_result: Dictionary = {
		"ok": false,
		"offline": false,
		"status": 0,
		"body": PackedByteArray(),
		"error": "unknown",
	}

	while attempt <= max_retries:
		_wait_for_rate_limit(host)
		_rate_mutex.lock()
		_last_request_ms[host.to_lower()] = Time.get_ticks_msec()
		_rate_mutex.unlock()

		last_result = _execute_once(host, port, use_tls, path_query, method, body, extra_headers, timeout_ms)
		if bool(last_result.get("ok", false)):
			return last_result

		var status: int = int(last_result.get("status", 0))
		if status != 429 and status != 503 and status != 504:
			return last_result

		if attempt >= max_retries:
			return last_result

		var retry_after_s: int = int(last_result.get("retry_after_s", -1))
		var wait_ms: int = compute_backoff_ms(attempt, retry_after_s, status)
		OS.delay_msec(wait_ms)
		attempt += 1

	return last_result


func _wait_for_rate_limit(host: String) -> void:
	var key: String = host.to_lower()
	_rate_mutex.lock()
	var min_interval: int = int(_host_intervals_ms.get(key, 0))
	if min_interval <= 0:
		_rate_mutex.unlock()
		return
	var last_ms: int = int(_last_request_ms.get(key, -min_interval))
	var elapsed: int = Time.get_ticks_msec() - last_ms
	_rate_mutex.unlock()
	if elapsed < min_interval:
		OS.delay_msec(min_interval - elapsed)


func _execute_once(
	host: String,
	port: int,
	use_tls: bool,
	path_query: String,
	method: int,
	body: String,
	extra_headers: PackedStringArray,
	timeout_ms: int
) -> Dictionary:
	var client: HTTPClient = HTTPClient.new()
	var tls_opts: TLSOptions = TLSOptions.client() if use_tls else null
	var err: Error = client.connect_to_host(host, port, tls_opts)
	if err != OK:
		return {
			"ok": false,
			"offline": false,
			"status": 0,
			"body": PackedByteArray(),
			"error": "connect_failed_%d" % err,
		}

	var deadline_ms: int = Time.get_ticks_msec() + timeout_ms
	while client.get_status() == HTTPClient.STATUS_CONNECTING or client.get_status() == HTTPClient.STATUS_RESOLVING:
		client.poll()
		if Time.get_ticks_msec() > deadline_ms:
			client.close()
			return {
				"ok": false,
				"offline": false,
				"status": 0,
				"body": PackedByteArray(),
				"error": "connect_timeout",
			}
		OS.delay_msec(10)

	if client.get_status() != HTTPClient.STATUS_CONNECTED:
		var st: int = client.get_status()
		client.close()
		return {
			"ok": false,
			"offline": false,
			"status": 0,
			"body": PackedByteArray(),
			"error": "not_connected_%d" % st,
		}

	var headers: PackedStringArray = PackedStringArray([
		"User-Agent: " + USER_AGENT,
		"Accept-Encoding: identity",
	])
	for h: String in extra_headers:
		headers.append(h)

	err = client.request(method, path_query, headers, body)
	if err != OK:
		client.close()
		return {
			"ok": false,
			"offline": false,
			"status": 0,
			"body": PackedByteArray(),
			"error": "request_failed_%d" % err,
		}

	while client.get_status() == HTTPClient.STATUS_REQUESTING:
		client.poll()
		if Time.get_ticks_msec() > deadline_ms:
			client.close()
			return {
				"ok": false,
				"offline": false,
				"status": 0,
				"body": PackedByteArray(),
				"error": "request_timeout",
			}
		OS.delay_msec(10)

	if not client.has_response():
		client.close()
		return {
			"ok": false,
			"offline": false,
			"status": 0,
			"body": PackedByteArray(),
			"error": "no_response",
		}

	var status_code: int = client.get_response_code()
	var resp_headers: Dictionary = client.get_response_headers_as_dictionary()
	var retry_after_s: int = -1
	for k: Variant in resp_headers.keys():
		if str(k).to_lower() == "retry-after":
			var val_str: String = str(resp_headers[k]).strip_edges()
			if val_str.is_valid_int():
				retry_after_s = int(val_str)

	var resp_body: PackedByteArray = PackedByteArray()
	while client.get_status() == HTTPClient.STATUS_BODY:
		client.poll()
		var chunk: PackedByteArray = client.read_response_body_chunk()
		if chunk.size() > 0:
			resp_body.append_array(chunk)
		else:
			if Time.get_ticks_msec() > deadline_ms:
				client.close()
				return {
					"ok": false,
					"offline": false,
					"status": status_code,
					"body": resp_body,
					"retry_after_s": retry_after_s,
					"error": "body_timeout",
				}
			OS.delay_msec(5)

	client.close()
	var ok: bool = status_code >= 200 and status_code < 300
	return {
		"ok": ok,
		"offline": false,
		"status": status_code,
		"body": resp_body,
		"retry_after_s": retry_after_s,
		"error": "" if ok else "http_%d" % status_code,
	}


static func _parse_url(url: String) -> Dictionary:
	var trimmed: String = url.strip_edges()
	var use_tls: bool = false
	var rest: String = ""
	if trimmed.begins_with("https://"):
		use_tls = true
		rest = trimmed.substr(8)
	elif trimmed.begins_with("http://"):
		use_tls = false
		rest = trimmed.substr(7)
	else:
		return {"valid": false}

	var slash_idx: int = rest.find("/")
	var host_port: String = rest if slash_idx == -1 else rest.substr(0, slash_idx)
	var path_query: String = "/" if slash_idx == -1 else rest.substr(slash_idx)

	var host: String = host_port
	var port: int = 443 if use_tls else 80
	var colon_idx: int = host_port.rfind(":")
	if colon_idx != -1:
		var port_str: String = host_port.substr(colon_idx + 1)
		if port_str.is_valid_int():
			host = host_port.substr(0, colon_idx)
			port = int(port_str)

	if host.is_empty():
		return {"valid": false}

	return {
		"valid": true,
		"use_tls": use_tls,
		"host": host,
		"port": port,
		"path_query": path_query,
	}
