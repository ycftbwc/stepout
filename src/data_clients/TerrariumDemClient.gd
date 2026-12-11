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
		return NAN
	var w: int = tile_img.get_width()
	var h: int = tile_img.get_height()
	if w <= 0 or h <= 0:
		return NAN

	var px: float = clampf(frac_x * float(w) - 0.5, 0.0, float(w - 1))
	var py: float = clampf(frac_y * float(h) - 0.5, 0.0, float(h - 1))

	var x0: int = clampi(int(floor(px)), 0, w - 1)
	var y0: int = clampi(int(floor(py)), 0, h - 1)
	var x1: int = clampi(x0 + 1, 0, w - 1)
	var y1: int = clampi(y0 + 1, 0, h - 1)

	var tx: float = px - float(x0)
	var ty: float = py - float(y0)

	var h00: float
	var h10: float
	var h01: float
	var h11: float

	var fmt: Image.Format = tile_img.get_format()
	if fmt == Image.FORMAT_RGB8 or fmt == Image.FORMAT_RGBA8:
		var bpp: int = 3 if fmt == Image.FORMAT_RGB8 else 4
		var data: PackedByteArray = tile_img.get_data()
		var stride: int = w * bpp
		var i00: int = y0 * stride + x0 * bpp
		var i10: int = y0 * stride + x1 * bpp
		var i01: int = y1 * stride + x0 * bpp
		var i11: int = y1 * stride + x1 * bpp
		h00 = decode_terrarium_rgb(data[i00], data[i00 + 1], data[i00 + 2])
		h10 = decode_terrarium_rgb(data[i10], data[i10 + 1], data[i10 + 2])
		h01 = decode_terrarium_rgb(data[i01], data[i01 + 1], data[i01 + 2])
		h11 = decode_terrarium_rgb(data[i11], data[i11 + 1], data[i11 + 2])
	else:
		var c00: Color = tile_img.get_pixel(x0, y0)
		var c10: Color = tile_img.get_pixel(x1, y0)
		var c01: Color = tile_img.get_pixel(x0, y1)
		var c11: Color = tile_img.get_pixel(x1, y1)
		h00 = decode_terrarium_rgb(c00.r8, c00.g8, c00.b8)
		h10 = decode_terrarium_rgb(c10.r8, c10.g8, c10.b8)
		h01 = decode_terrarium_rgb(c01.r8, c01.g8, c01.b8)
		h11 = decode_terrarium_rgb(c11.r8, c11.g8, c11.b8)

	var w00: float = (1.0 - tx) * (1.0 - ty)
	var w10: float = tx * (1.0 - ty)
	var w01: float = (1.0 - tx) * ty
	var w11: float = tx * ty

	var sum_val: float = 0.0
	var sum_w: float = 0.0
	var valid_sum: float = 0.0
	var valid_count: int = 0

	if h00 >= -500.0 and h00 <= 9000.0:
		sum_val += h00 * w00
		sum_w += w00
		valid_sum += h00
		valid_count += 1
	if h10 >= -500.0 and h10 <= 9000.0:
		sum_val += h10 * w10
		sum_w += w10
		valid_sum += h10
		valid_count += 1
	if h01 >= -500.0 and h01 <= 9000.0:
		sum_val += h01 * w01
		sum_w += w01
		valid_sum += h01
		valid_count += 1
	if h11 >= -500.0 and h11 <= 9000.0:
		sum_val += h11 * w11
		sum_w += w11
		valid_sum += h11
		valid_count += 1

	if valid_count == 0:
		return NAN
	if sum_w > 0.0:
		return sum_val / sum_w
	return valid_sum / float(valid_count)


static func sample_chunk_heightgrid(
	proj: GeoProjection,
	chunk: Vector2i,
	tile_lookup: Callable,
	world_shift_m: Vector2 = Vector2.ZERO
) -> Dictionary:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(GRID_DIM * GRID_DIM)

	var origin: Vector3 = GeoProjection.chunk_origin_enu(chunk)
	var step_m: float = GeoProjection.CHUNK_SIZE_M / float(GRID_DIM - 1)

	var has_dem: bool = false

	for gz: int in range(GRID_DIM):
		var local_z: float = origin.z + float(gz) * step_m - world_shift_m.y
		var wgs_row: Dictionary = proj.enu_to_wgs84(Vector3(0.0, 0.0, local_z))
		var lat: float = float(wgs_row["lat"])
		var slippy_row: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(lat, 0.0, TILE_ZOOM)
		var slippy_y: float = slippy_row[1]
		var ty: int = int(floor(slippy_y))
		var frac_y: float = slippy_y - float(ty)

		for gx: int in range(GRID_DIM):
			var local_x: float = origin.x + float(gx) * step_m - world_shift_m.x
			var wgs: Dictionary = proj.enu_to_wgs84(Vector3(local_x, 0.0, local_z))
			var slippy: PackedFloat64Array = GeoProjection.latlon_to_slippy_f64(lat, float(wgs["lon"]), TILE_ZOOM)
			var tx: int = int(floor(slippy[0]))
			var frac_x: float = slippy[0] - float(tx)

			var elev_m: float = NAN
			var tile_img: Variant = tile_lookup.call(tx, ty)
			if tile_img is Image:
				var raw_elev: float = sample_elevation_bilinear(tile_img as Image, frac_x, frac_y)
				if not is_nan(raw_elev):
					has_dem = true
					elev_m = raw_elev - proj.anchor_elev_m

			heights[gz * GRID_DIM + gx] = elev_m

	var min_y: float = 0.0
	var max_y: float = 0.0

	if has_dem:
		# Iterative 4-neighbor expansion for any NAN cells (e.g. missing tile boundaries)
		var next_heights: PackedFloat32Array = heights.duplicate()
		for _iter: int in range(GRID_DIM * 2):
			var changed: bool = false
			var any_nan: bool = false
			for gz: int in range(GRID_DIM):
				for gx: int in range(GRID_DIM):
					var idx: int = gz * GRID_DIM + gx
					if not is_nan(heights[idx]):
						continue
					any_nan = true
					var sum_n: float = 0.0
					var cnt_n: int = 0
					if gx > 0 and not is_nan(heights[idx - 1]):
						sum_n += heights[idx - 1]
						cnt_n += 1
					if gx < GRID_DIM - 1 and not is_nan(heights[idx + 1]):
						sum_n += heights[idx + 1]
						cnt_n += 1
					if gz > 0 and not is_nan(heights[idx - GRID_DIM]):
						sum_n += heights[idx - GRID_DIM]
						cnt_n += 1
					if gz < GRID_DIM - 1 and not is_nan(heights[idx + GRID_DIM]):
						sum_n += heights[idx + GRID_DIM]
						cnt_n += 1
					if cnt_n > 0:
						next_heights[idx] = sum_n / float(cnt_n)
						changed = true
			heights = next_heights.duplicate()
			if not any_nan or not changed:
				break

		for i: int in range(heights.size()):
			if is_nan(heights[i]):
				heights[i] = 0.0

		# Clamp extreme single-step unphysical spikes (> 45.0m jump from all 4 cardinal neighbors)
		for gz: int in range(GRID_DIM):
			for gx: int in range(GRID_DIM):
				var idx: int = gz * GRID_DIM + gx
				var val: float = heights[idx]
				var n_sum: float = 0.0
				var n_cnt: int = 0
				var all_far: bool = true
				if gx > 0:
					var nv: float = heights[idx - 1]
					n_sum += nv
					n_cnt += 1
					if absf(val - nv) <= 45.0:
						all_far = false
				if gx < GRID_DIM - 1:
					var nv: float = heights[idx + 1]
					n_sum += nv
					n_cnt += 1
					if absf(val - nv) <= 45.0:
						all_far = false
				if gz > 0:
					var nv: float = heights[idx - GRID_DIM]
					n_sum += nv
					n_cnt += 1
					if absf(val - nv) <= 45.0:
						all_far = false
				if gz < GRID_DIM - 1:
					var nv: float = heights[idx + GRID_DIM]
					n_sum += nv
					n_cnt += 1
					if absf(val - nv) <= 45.0:
						all_far = false
				if n_cnt >= 2 and all_far:
					heights[idx] = n_sum / float(n_cnt)

		min_y = INF
		max_y = -INF
		for i: int in range(heights.size()):
			var v: float = heights[i]
			if v < min_y:
				min_y = v
			if v > max_y:
				max_y = v
	else:
		for i: int in range(heights.size()):
			heights[i] = 0.0

	return {
		"heights": heights,
		"min_y": min_y,
		"max_y": max_y,
		"has_dem": has_dem,
	}
