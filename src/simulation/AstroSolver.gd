class_name AstroSolver
extends RefCounted

const _UNIX_EPOCH_JD: float = 2440587.5
const _J2000_JD: float = 2451545.0


static func solve(lat_deg: float, lon_deg: float, unix_utc: int) -> Dictionary:
	var jd: float = float(unix_utc) / 86400.0 + _UNIX_EPOCH_JD
	var d: float = jd - _J2000_JD

	# Solar coordinates (NOAA / USNO low-precision)
	var g_deg: float = fposmod(357.529 + 0.98560028 * d, 360.0)
	var q_deg: float = fposmod(280.459 + 0.98564736 * d, 360.0)
	var g_rad: float = deg_to_rad(g_deg)
	var sun_l_deg: float = fposmod(q_deg + 1.915 * sin(g_rad) + 0.020 * sin(2.0 * g_rad), 360.0)
	var sun_l_rad: float = deg_to_rad(sun_l_deg)

	var eps_deg: float = 23.439 - 0.00000036 * d
	var eps_rad: float = deg_to_rad(eps_deg)

	var sun_ra_rad: float = atan2(cos(eps_rad) * sin(sun_l_rad), cos(sun_l_rad))
	var sun_dec_rad: float = asin(clampf(sin(eps_rad) * sin(sun_l_rad), -1.0, 1.0))

	# Sidereal time
	var gmst_h: float = fposmod(18.697374558 + 24.06570982441908 * d, 24.0)
	var lst_rad: float = deg_to_rad(fposmod(gmst_h * 15.0 + lon_deg, 360.0))
	var lat_rad: float = deg_to_rad(clampf(lat_deg, -89.999, 89.999))

	var sun_horiz: Vector2 = _equatorial_to_horizontal(sun_ra_rad, sun_dec_rad, lst_rad, lat_rad)
	var sun_el_deg: float = sun_horiz.x
	var sun_az_deg: float = sun_horiz.y
	var sun_dir_enu: Vector3 = _horizontal_to_enu(sun_el_deg, sun_az_deg)

	# Lunar coordinates (Meeus low-precision)
	var moon_l0_deg: float = fposmod(218.316 + 13.176396 * d, 360.0)
	var moon_m_deg: float = fposmod(134.963 + 13.064993 * d, 360.0)
	var moon_f_deg: float = fposmod(93.272 + 13.229350 * d, 360.0)

	var moon_lam_deg: float = fposmod(moon_l0_deg + 6.289 * sin(deg_to_rad(moon_m_deg)), 360.0)
	var moon_bet_deg: float = 5.128 * sin(deg_to_rad(moon_f_deg))
	var moon_lam_rad: float = deg_to_rad(moon_lam_deg)
	var moon_bet_rad: float = deg_to_rad(moon_bet_deg)

	var moon_sin_dec: float = sin(moon_bet_rad) * cos(eps_rad) + cos(moon_bet_rad) * sin(eps_rad) * sin(moon_lam_rad)
	var moon_dec_rad: float = asin(clampf(moon_sin_dec, -1.0, 1.0))
	var moon_ra_y: float = sin(moon_lam_rad) * cos(eps_rad) * cos(moon_bet_rad) - sin(moon_bet_rad) * sin(eps_rad)
	var moon_ra_x: float = cos(moon_lam_rad) * cos(moon_bet_rad)
	var moon_ra_rad: float = atan2(moon_ra_y, moon_ra_x)

	var moon_horiz: Vector2 = _equatorial_to_horizontal(moon_ra_rad, moon_dec_rad, lst_rad, lat_rad)
	var moon_el_deg: float = moon_horiz.x
	var moon_az_deg: float = moon_horiz.y
	var moon_dir_enu: Vector3 = _horizontal_to_enu(moon_el_deg, moon_az_deg)

	var moon_phase: float = fposmod(moon_lam_deg - sun_l_deg, 360.0) / 360.0
	var night_factor: float = 1.0 - smoothstep(-6.0, 6.0, sun_el_deg)
	var is_daylight: bool = sun_el_deg > -0.833

	return {
		"sun_elevation_deg": sun_el_deg,
		"sun_azimuth_deg": sun_az_deg,
		"sun_dir_enu": sun_dir_enu,
		"moon_elevation_deg": moon_el_deg,
		"moon_azimuth_deg": moon_az_deg,
		"moon_dir_enu": moon_dir_enu,
		"moon_phase": moon_phase,
		"night_factor": night_factor,
		"is_daylight": is_daylight,
	}


static func _equatorial_to_horizontal(ra_rad: float, dec_rad: float, lst_rad: float, lat_rad: float) -> Vector2:
	var ha_rad: float = lst_rad - ra_rad
	var sin_el: float = sin(lat_rad) * sin(dec_rad) + cos(lat_rad) * cos(dec_rad) * cos(ha_rad)
	var el_deg: float = rad_to_deg(asin(clampf(sin_el, -1.0, 1.0)))

	var az_y: float = -cos(dec_rad) * sin(ha_rad)
	var az_x: float = sin(dec_rad) * cos(lat_rad) - cos(dec_rad) * sin(lat_rad) * cos(ha_rad)
	var az_deg: float = fposmod(rad_to_deg(atan2(az_y, az_x)), 360.0)
	return Vector2(el_deg, az_deg)


static func _horizontal_to_enu(el_deg: float, az_deg: float) -> Vector3:
	var el_rad: float = deg_to_rad(el_deg)
	var az_rad: float = deg_to_rad(az_deg)
	var horiz: float = cos(el_rad)
	# Godot ENU: +X = East, +Y = Up, -Z = North
	return Vector3(
		horiz * sin(az_rad),
		sin(el_rad),
		-horiz * cos(az_rad)
	).normalized()
