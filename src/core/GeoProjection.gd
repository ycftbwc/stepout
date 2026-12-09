class_name GeoProjection
extends RefCounted

const CHUNK_SIZE_M := 200.0
const ANCHOR_GRID_DEG := 0.25
const REBASE_THRESHOLD_M := 2000.0

var anchor_lat: float
var anchor_lon: float
var anchor_elev_m: float
var lat_m_per_deg: float
var lon_m_per_deg: float


func _init(p_lat: float = 0.0, p_lon: float = 0.0, p_elev_m: float = 0.0) -> void:
	anchor_lat = p_lat
	anchor_lon = p_lon
	anchor_elev_m = p_elev_m
	var phi: float = deg_to_rad(anchor_lat)
	lat_m_per_deg = 111132.92 - 559.82 * cos(2.0 * phi) + 1.175 * cos(4.0 * phi)
	lon_m_per_deg = 111412.84 * cos(phi) - 93.5 * cos(3.0 * phi)


static func snap_region_anchor(lat_deg: float, lon_deg: float) -> Vector2:
	var clamped_lat: float = clampf(lat_deg, -85.0, 85.0)
	var wrapped_lon: float = fposmod(lon_deg + 180.0, 360.0) - 180.0
	var snapped_lat: float = floor(clamped_lat / ANCHOR_GRID_DEG) * ANCHOR_GRID_DEG + (ANCHOR_GRID_DEG * 0.5)
	var snapped_lon: float = floor(wrapped_lon / ANCHOR_GRID_DEG) * ANCHOR_GRID_DEG + (ANCHOR_GRID_DEG * 0.5)
	return Vector2(snapped_lat, snapped_lon)


static func region_id(anchor: Vector2) -> String:
	var lat_code: int = roundi(anchor.x * 1000.0)
	var lon_code: int = roundi(anchor.y * 1000.0)
	return "r_%+06d_%+07d" % [lat_code, lon_code]


func wgs84_to_enu(
	lat_deg: float,
	lon_deg: float,
	elev_m: float = 0.0,
	origin_chunk_offset: Vector2i = Vector2i.ZERO
) -> Vector3:
	var x: float = (lon_deg - anchor_lon) * lon_m_per_deg - float(origin_chunk_offset.x) * CHUNK_SIZE_M
	var y: float = elev_m - anchor_elev_m
	var z: float = -(lat_deg - anchor_lat) * lat_m_per_deg - float(origin_chunk_offset.y) * CHUNK_SIZE_M
	return Vector3(x, y, z)


func enu_to_wgs84(
	pos: Vector3,
	origin_chunk_offset: Vector2i = Vector2i.ZERO
) -> Dictionary:
	var abs_x: float = pos.x + float(origin_chunk_offset.x) * CHUNK_SIZE_M
	var abs_z: float = pos.z + float(origin_chunk_offset.y) * CHUNK_SIZE_M
	var lat_deg: float = anchor_lat - abs_z / lat_m_per_deg
	var lon_deg: float = anchor_lon + abs_x / lon_m_per_deg
	var elev_m: float = anchor_elev_m + pos.y
	return {
		"lat": lat_deg,
		"lon": lon_deg,
		"elev_m": elev_m,
	}


static func enu_to_chunk(
	pos: Vector3,
	origin_chunk_offset: Vector2i = Vector2i.ZERO
) -> Vector2i:
	var cx: int = floori((pos.x + float(origin_chunk_offset.x) * CHUNK_SIZE_M) / CHUNK_SIZE_M)
	var cz: int = floori((pos.z + float(origin_chunk_offset.y) * CHUNK_SIZE_M) / CHUNK_SIZE_M)
	return Vector2i(cx, cz)


static func chunk_origin_enu(
	chunk: Vector2i,
	origin_chunk_offset: Vector2i = Vector2i.ZERO
) -> Vector3:
	return Vector3(
		float(chunk.x - origin_chunk_offset.x) * CHUNK_SIZE_M,
		0.0,
		float(chunk.y - origin_chunk_offset.y) * CHUNK_SIZE_M
	)


static func compute_rebase_delta(local_pos: Vector3) -> Vector2i:
	if absf(local_pos.x) >= REBASE_THRESHOLD_M or absf(local_pos.z) >= REBASE_THRESHOLD_M:
		return Vector2i(
			int(round(local_pos.x / CHUNK_SIZE_M)),
			int(round(local_pos.z / CHUNK_SIZE_M))
		)
	return Vector2i.ZERO


static func latlon_to_slippy_f64(lat_deg: float, lon_deg: float, zoom: int) -> PackedFloat64Array:
	var n: float = pow(2.0, float(zoom))
	var lat_rad: float = deg_to_rad(clampf(lat_deg, -85.05112878, 85.05112878))
	var tx: float = (lon_deg + 180.0) / 360.0 * n
	var ty: float = (1.0 - asinh(tan(lat_rad)) / PI) / 2.0 * n
	return PackedFloat64Array([tx, ty])


static func latlon_to_slippy(lat_deg: float, lon_deg: float, zoom: int) -> Vector2:
	var n: float = pow(2.0, float(zoom))
	var lat_rad: float = deg_to_rad(clampf(lat_deg, -85.05112878, 85.05112878))
	var tx: float = (lon_deg + 180.0) / 360.0 * n
	var ty: float = (1.0 - asinh(tan(lat_rad)) / PI) / 2.0 * n
	return Vector2(tx, ty)


static func slippy_to_bounds(tx: int, ty: int, zoom: int) -> Dictionary:
	var n: float = pow(2.0, float(zoom))
	var west: float = float(tx) / n * 360.0 - 180.0
	var east: float = float(tx + 1) / n * 360.0 - 180.0
	var north: float = rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * float(ty) / n))))
	var south: float = rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * float(ty + 1) / n))))
	return {
		"south": south,
		"west": west,
		"north": north,
		"east": east,
	}
