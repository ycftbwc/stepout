class_name OpenMeteoClient
extends RefCounted

enum WeatherState {
	CLEAR,
	OVERCAST,
	FOG,
	DRIZZLE,
	RAIN,
	SNOW,
	THUNDERSTORM,
}

const FORECAST_URL := "https://api.open-meteo.com/v1/forecast"
const ARCHIVE_URL := "https://archive-api.open-meteo.com/v1/archive"
const HOURLY_FIELDS := "temperature_2m,precipitation,rain,snowfall,weather_code,cloud_cover,visibility,wind_speed_10m,wind_direction_10m"


static func build_url(
	lat: float,
	lon: float,
	start_date: String,
	end_date: String,
	is_historical: bool
) -> String:
	var base: String = ARCHIVE_URL if is_historical else FORECAST_URL
	return "%s?latitude=%.4f&longitude=%.4f&start_date=%s&end_date=%s&hourly=%s&timezone=UTC" % [
		base, lat, lon, start_date, end_date, HOURLY_FIELDS
	]


static func map_wmo_code(wmo: int) -> int:
	if wmo == 0 or wmo == 1:
		return WeatherState.CLEAR
	if wmo == 2 or wmo == 3:
		return WeatherState.OVERCAST
	if wmo == 45 or wmo == 48:
		return WeatherState.FOG
	if wmo >= 51 and wmo <= 57:
		return WeatherState.DRIZZLE
	if (wmo >= 61 and wmo <= 67) or (wmo >= 80 and wmo <= 82):
		return WeatherState.RAIN
	if (wmo >= 71 and wmo <= 77) or wmo == 85 or wmo == 86:
		return WeatherState.SNOW
	if wmo >= 95 and wmo <= 99:
		return WeatherState.THUNDERSTORM
	return WeatherState.CLEAR


static func parse_hourly_json(json_text: String, target_hour_idx: int) -> Dictionary:
	var trimmed: String = json_text.strip_edges()
	if not trimmed.begins_with("{"):
		return offline_default(0.0)
	var parsed: Variant = JSON.parse_string(trimmed)
	if typeof(parsed) != TYPE_DICTIONARY:
		return offline_default(0.0)
	var root: Dictionary = parsed as Dictionary
	var hourly_v: Variant = root.get("hourly", null)
	if typeof(hourly_v) != TYPE_DICTIONARY:
		return offline_default(0.0)
	var hourly: Dictionary = hourly_v as Dictionary

	var temps: Array = hourly.get("temperature_2m", []) as Array
	if temps.is_empty():
		return offline_default(0.0)

	var idx: int = clampi(target_hour_idx, 0, temps.size() - 1)
	var wmo: int = int(_arr_val(hourly, "weather_code", idx, _arr_val(hourly, "weathercode", idx, 0.0)))
	var state: int = map_wmo_code(wmo)
	var temp_c: float = _arr_val(hourly, "temperature_2m", idx, 18.0)
	var precip_mm: float = _arr_val(hourly, "precipitation", idx, 0.0)
	var rain_mm: float = _arr_val(hourly, "rain", idx, 0.0)
	var snow_cm: float = _arr_val(hourly, "snowfall", idx, 0.0)
	var cloud_pct: float = _arr_val(hourly, "cloud_cover", idx, _arr_val(hourly, "cloudcover", idx, 10.0))
	var vis_m: float = _arr_val(hourly, "visibility", idx, 24000.0)
	var wind_kmh: float = _arr_val(hourly, "wind_speed_10m", idx, _arr_val(hourly, "windspeed_10m", idx, 8.0))
	var wind_deg: float = _arr_val(hourly, "wind_direction_10m", idx, 180.0)

	var rain_intensity: float = clampf(rain_mm / 5.0, 0.0, 1.0)
	if state == WeatherState.DRIZZLE and rain_intensity < 0.15:
		rain_intensity = 0.2
	elif (state == WeatherState.RAIN or state == WeatherState.THUNDERSTORM) and rain_intensity < 0.3:
		rain_intensity = 0.4

	var snow_intensity: float = clampf(snow_cm / 2.0, 0.0, 1.0)
	if state == WeatherState.SNOW and snow_intensity < 0.25:
		snow_intensity = 0.35

	var wetness: float = clampf(rain_intensity + precip_mm * 0.15, 0.0, 1.0)
	for lookback: int in [1, 2]:
		var prev_idx: int = idx - lookback
		if prev_idx >= 0:
			var prev_rain: float = _arr_val(hourly, "rain", prev_idx, 0.0)
			var prev_precip: float = _arr_val(hourly, "precipitation", prev_idx, 0.0)
			var decay: float = 0.65 if lookback == 1 else 0.35
			var prev_wet: float = clampf((prev_rain / 5.0 + prev_precip * 0.15) * decay, 0.0, 1.0)
			wetness = maxf(wetness, prev_wet)

	return {
		"weather_state": state,
		"weather_label": _state_label(state),
		"temperature_c": temp_c,
		"precip_mm": precip_mm,
		"rain_intensity": rain_intensity,
		"snow_intensity": snow_intensity,
		"wetness": wetness,
		"cloud_cover": clampf(cloud_pct / 100.0, 0.0, 1.0),
		"visibility_m": vis_m,
		"wind_speed_kmh": wind_kmh,
		"wind_dir_deg": wind_deg,
		"is_fallback": false,
	}


static func offline_default(lat_deg: float) -> Dictionary:
	var base_temp: float = 22.0 - absf(lat_deg) * 0.25
	return {
		"weather_state": WeatherState.CLEAR,
		"weather_label": "Clear",
		"temperature_c": base_temp,
		"precip_mm": 0.0,
		"rain_intensity": 0.0,
		"snow_intensity": 0.0,
		"wetness": 0.0,
		"cloud_cover": 0.15,
		"visibility_m": 24000.0,
		"wind_speed_kmh": 8.0,
		"wind_dir_deg": 180.0,
		"is_fallback": true,
	}


static func _arr_val(dict: Dictionary, key: String, idx: int, fallback: float) -> float:
	var arr_v: Variant = dict.get(key, null)
	if typeof(arr_v) != TYPE_ARRAY:
		return fallback
	var arr: Array = arr_v as Array
	if idx < 0 or idx >= arr.size() or arr[idx] == null:
		return fallback
	return float(arr[idx])


static func _state_label(state: int) -> String:
	match state:
		WeatherState.CLEAR:
			return "Clear"
		WeatherState.OVERCAST:
			return "Overcast"
		WeatherState.FOG:
			return "Fog"
		WeatherState.DRIZZLE:
			return "Drizzle"
		WeatherState.RAIN:
			return "Rain"
		WeatherState.SNOW:
			return "Snow"
		WeatherState.THUNDERSTORM:
			return "Thunderstorm"
		_:
			return "Clear"
