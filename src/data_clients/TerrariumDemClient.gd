class_name TerrariumDemClient
extends RefCounted

const TILE_URL_TEMPLATE := "https://elevation-tiles-prod.s3.amazonaws.com/terrarium/15/%d/%d.png"
const TILE_ZOOM := 15
const GRID_DIM := 33


static func decode_terrarium_rgb(r: int, g: int, b: int) -> float:
	return (float(r) * 256.0 + float(g) + float(b) / 256.0) - 32768.0


static func decode_png_buffer(png_bytes: PackedByteArray) -> Image:
	var img: Image = Image.new()
	var err: Error = img.load_png_from_buffer(png_bytes)
	if err != OK:
		return null
	if img.get_format() != Image.FORMAT_RGB8 and img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGB8)
	return img


static func sample_elevation_bilinear(tile_img: Image, frac_x: float, frac_y: float) -> float:
	if tile_img == null:
		return 0.0
	var w: int = tile_img.get_width()
	var h: int = tile_img.get_height()
	if w <= 0 or h <= 0:
		return 0.0

	var px: float = clampf(frac_x * float(w), 0.0, float(w - 1))
	var py: float = clampf(frac_y * float(h), 0.0, float(h - 1))

	var x0: int = clampi(int(floor(px)), 0, w - 1)
	var y0: int = clampi(int(floor(py)), 0, h - 1)
	var x1: int = clampi(x0 + 1, 0, w - 1)
	var y1: int = clampi(y0 + 1, 0, h - 1)

	var tx: float = px - float(x0)
	var ty: float = py - float(y0)

	var c00: Color = tile_img.get_pixel(x0, y0)
	var c10: Color = tile_img.get_pixel(x1, y0)
	var c01: Color = tile_img.get_pixel(x0, y1)
	var c11: Color = tile_img.get_pixel(x1, y1)

	var h00: float = decode_terrarium_rgb(c00.r8, c00.g8, c00.b8)
	var h10: float = decode_terrarium_rgb(c10.r8, c10.g8, c10.b8)
	var h01: float = decode_terrarium_rgb(c01.r8, c01.g8, c01.b8)
	var h11: float = decode_terrarium_rgb(c11.r8, c11.g8, c11.b8)

	var h0: float = lerpf(h00, h10, tx)
	var h1: float = lerpf(h01, h11, tx)
	return lerpf(h0, h1, ty)


static func sample_chunk_heightgrid(
	proj: GeoProjection,
	chunk: Vector2i,
	tile_lookup: Callable
) -> Dictionary:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(GRID_DIM * GRID_DIM)

	var origin: Vector3 = GeoProjection.chunk_origin_enu(chunk)
	var step_m: float = GeoProjection.CHUNK_SIZE_M / float(GRID_DIM - 1)

	var min_y: float = INF
	var max_y: float = -INF
	var has_dem: bool = false

	for gz: int in range(GRID_DIM):
		var local_z: float = origin.z + float(gz) * step_m
		for gx: int in range(GRID_DIM):
			var local_x: float = origin.x + float(gx) * step_m
			var wgs: Dictionary = proj.enu_to_wgs84(Vector3(local_x, 0.0, local_z))
			var slippy: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(float(wgs["lat"]), float(wgs["lon"]), TILE_ZOOM)
			var tx: int = int(floor(slippy[0]))
			var ty: int = int(floor(slippy[1]))
			var frac_x: float = slippy[0] - float(tx)
			var frac_y: float = slippy[1] - float(ty)

			var elev_m: float = 0.0
			var tile_img: Variant = tile_lookup.call(tx, ty)
			if tile_img is Image:
				has_dem = true
				elev_m = sample_elevation_bilinear(tile_img as Image, frac_x, frac_y) - proj.anchor_elev_m

			heights[gz * GRID_DIM + gx] = elev_m
			if elev_m < min_y:
				min_y = elev_m
			if elev_m > max_y:
				max_y = elev_m

	if min_y == INF:
		min_y = 0.0
		max_y = 0.0

	return {
		"heights": heights,
		"min_y": min_y,
		"max_y": max_y,
		"has_dem": has_dem,
	}
