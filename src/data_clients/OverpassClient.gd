class_name OverpassClient
extends RefCounted

const ENDPOINT := "https://overpass-api.de/api/interpreter"
const MIN_INTERVAL_MS := 2000


static func build_tile_query(tx: int, ty: int, zoom: int = 14) -> String:
	var b: Dictionary = GeoProjection.slippy_to_bounds(tx, ty, zoom)
	var bbox: String = "%.6f,%.6f,%.6f,%.6f" % [
		float(b["south"]),
		float(b["west"]),
		float(b["north"]),
		float(b["east"]),
	]
	return "[out:json][timeout:12];(way[\"building\"](%s);way[\"highway\"](%s);way[\"landuse\"](%s);node[\"amenity\"](%s);node[\"shop\"](%s);node[\"public_transport\"](%s););out body;>;out skel qt;" % [
		bbox, bbox, bbox, bbox, bbox, bbox
	]


static func build_bbox_query(south: float, west: float, north: float, east: float) -> String:
	var bbox: String = "%.6f,%.6f,%.6f,%.6f" % [south, west, north, east]
	return "[out:json][timeout:14];(way[\"building\"](%s);way[\"highway\"](%s);way[\"leisure\"](%s);way[\"landuse\"](%s);way[\"natural\"=\"water\"](%s);way[\"waterway\"](%s);node[\"amenity\"](%s);node[\"shop\"](%s);node[\"tourism\"](%s););out body;>;out skel qt;" % [
		bbox, bbox, bbox, bbox, bbox, bbox, bbox, bbox, bbox
	]


static func get_tile_cache_path(cache_dir: String, tx: int, ty: int, zoom: int = 14) -> String:
	return cache_dir.path_join("raw_osm").path_join("%d_%d_%d.json" % [zoom, tx, ty])


static func parse_overpass_json(
	json_text: String,
	proj: GeoProjection,
	origin_chunk_offset: Vector2i = Vector2i.ZERO
) -> Dictionary:
	var empty_result: Dictionary = {
		"buildings": [] as Array[Dictionary],
		"roads": [] as Array[Dictionary],
		"landuses": [] as Array[Dictionary],
		"pois": [] as Array[Dictionary],
		"parks": [] as Array[Dictionary],
		"water_polys": [] as Array[Dictionary],
	}
	var trimmed: String = json_text.strip_edges()
	if not trimmed.begins_with("{"):
		return empty_result
	var parsed: Variant = JSON.parse_string(trimmed)
	if typeof(parsed) != TYPE_DICTIONARY:
		return empty_result

	var root: Dictionary = parsed as Dictionary
	var elements: Variant = root.get("elements", [])
	if typeof(elements) != TYPE_ARRAY:
		return empty_result

	var nodes_by_id: Dictionary = {}
	var ways: Array[Dictionary] = []
	var poi_nodes: Array[Dictionary] = []

	for el_v: Variant in (elements as Array):
		if typeof(el_v) != TYPE_DICTIONARY:
			continue
		var el: Dictionary = el_v as Dictionary
		var el_type: String = str(el.get("type", ""))
		if el_type == "node":
			var nid: int = int(el.get("id", 0))
			var lat: float = float(el.get("lat", 0.0))
			var lon: float = float(el.get("lon", 0.0))
			nodes_by_id[nid] = Vector2(lat, lon)
			var tags: Variant = el.get("tags", null)
			if typeof(tags) == TYPE_DICTIONARY and not (tags as Dictionary).is_empty():
				poi_nodes.append(el)
		elif el_type == "way":
			ways.append(el)

	var buildings: Array[Dictionary] = []
	var roads: Array[Dictionary] = []
	var landuses: Array[Dictionary] = []
	var pois: Array[Dictionary] = []
	var parks: Array[Dictionary] = []
	var water_polys: Array[Dictionary] = []

	for w: Dictionary in ways:
		var tags_v: Variant = w.get("tags", {})
		if typeof(tags_v) != TYPE_DICTIONARY:
			continue
		var tags: Dictionary = tags_v as Dictionary
		var nd_refs_v: Variant = w.get("nodes", [])
		if typeof(nd_refs_v) != TYPE_ARRAY:
			continue

		var pts_enu: PackedVector2Array = PackedVector2Array()
		for ref_v: Variant in (nd_refs_v as Array):
			var ref_id: int = int(ref_v)
			if nodes_by_id.has(ref_id):
				var ll: Vector2 = nodes_by_id[ref_id]
				var enu: Vector3 = proj.wgs84_to_enu(ll.x, ll.y, 0.0, origin_chunk_offset)
				pts_enu.append(Vector2(enu.x, enu.z))

		if pts_enu.size() < 2:
			continue

		var wid: int = int(w.get("id", 0))
		if tags.has("building") and pts_enu.size() >= 3:
			var levels: int = maxi(1, int(str(tags.get("building:levels", "2"))))
			var height_m: float = float(levels) * 3.2
			if tags.has("height"):
				var h_str: String = str(tags["height"]).replace("m", "").strip_edges()
				if h_str.is_valid_float():
					height_m = maxf(2.5, float(h_str))
			buildings.append({
				"id": wid,
				"name": str(tags.get("name", "")),
				"addr_street": str(tags.get("addr:street", "")),
				"addr_city": str(tags.get("addr:city", "")),
				"footprint_enu": pts_enu,
				"levels": levels,
				"height_m": height_m,
				"roof_shape": str(tags.get("roof:shape", "flat")),
				"colour": str(tags.get("building:colour", "")),
				"material": str(tags.get("building:material", "")),
				"opening_hours": str(tags.get("opening_hours", "")),
				"tags": tags,
			})
		elif tags.has("highway"):
			var hw: String = str(tags["highway"])
			var lanes: int = maxi(1, int(str(tags.get("lanes", "2"))))
			var oneway_str: String = str(tags.get("oneway", "no")).to_lower()
			var oneway: bool = oneway_str == "yes" or oneway_str == "true" or oneway_str == "1"
			var width_m: float = _default_road_width(hw, lanes)
			if tags.has("width"):
				var w_str: String = str(tags["width"]).replace("m", "").strip_edges()
				if w_str.is_valid_float():
					width_m = maxf(2.0, float(w_str))
			roads.append({
				"id": wid,
				"name": str(tags.get("name", "")),
				"points_enu": pts_enu,
				"highway": hw,
				"lanes": lanes,
				"oneway": oneway,
				"width_m": width_m,
			})
		elif tags.has("landuse") and pts_enu.size() >= 3:
			var lu_kind: String = str(tags["landuse"])
			landuses.append({
				"id": wid,
				"footprint_enu": pts_enu,
				"landuse": lu_kind,
				"tags": tags,
			})
			if lu_kind in ["grass", "meadow", "recreation_ground", "forest", "park"]:
				parks.append({
					"id": wid,
					"footprint_enu": pts_enu,
					"kind": lu_kind,
					"name": str(tags.get("name", "")),
					"tags": tags,
				})
		elif tags.has("leisure") and pts_enu.size() >= 3:
			var leis_kind: String = str(tags["leisure"])
			if leis_kind in ["park", "garden", "pitch", "playground"]:
				parks.append({
					"id": wid,
					"footprint_enu": pts_enu,
					"kind": leis_kind,
					"name": str(tags.get("name", "")),
					"tags": tags,
				})
		elif str(tags.get("natural", "")) == "water" and pts_enu.size() >= 3:
			water_polys.append({
				"id": wid,
				"footprint_enu": pts_enu,
				"kind": "water",
				"name": str(tags.get("name", "")),
				"tags": tags,
			})
		elif tags.has("waterway"):
			var ww_kind: String = str(tags["waterway"])
			if ww_kind in ["riverbank", "dock"] and pts_enu.size() >= 3:
				water_polys.append({
					"id": wid,
					"footprint_enu": pts_enu,
					"kind": ww_kind,
					"name": str(tags.get("name", "")),
					"tags": tags,
				})
			elif ww_kind in ["river", "canal", "stream"] and pts_enu.size() >= 2:
				var ww_width: float = 14.0 if ww_kind == "river" else (8.0 if ww_kind == "canal" else 3.5)
				var ribbon: PackedVector2Array = _widen_polyline_to_ribbon(pts_enu, ww_width * 0.5)
				if ribbon.size() >= 3:
					water_polys.append({
						"id": wid,
						"footprint_enu": ribbon,
						"kind": ww_kind,
						"name": str(tags.get("name", "")),
						"tags": tags,
					})

	for p: Dictionary in poi_nodes:
		var tags: Dictionary = p["tags"] as Dictionary
		var poi_type: String = ""
		if tags.has("amenity"):
			poi_type = str(tags["amenity"])
		elif tags.has("shop"):
			poi_type = str(tags["shop"])
		elif tags.has("public_transport"):
			poi_type = str(tags["public_transport"])
		elif tags.has("name"):
			poi_type = "poi"
		if poi_type.is_empty():
			continue

		var pos_enu: Vector3 = proj.wgs84_to_enu(
			float(p.get("lat", 0.0)),
			float(p.get("lon", 0.0)),
			0.0,
			origin_chunk_offset
		)
		pois.append({
			"id": int(p.get("id", 0)),
			"pos_enu": pos_enu,
			"name": str(tags.get("name", "")),
			"poi_type": poi_type,
			"amenity": str(tags.get("amenity", "")),
			"shop": str(tags.get("shop", "")),
			"opening_hours": str(tags.get("opening_hours", "")),
		})

	return {
		"buildings": buildings,
		"roads": roads,
		"landuses": landuses,
		"pois": pois,
		"parks": parks,
		"water_polys": water_polys,
	}


static func _widen_polyline_to_ribbon(pts: PackedVector2Array, half_w: float) -> PackedVector2Array:
	if pts.size() < 2:
		return PackedVector2Array()
	var left_side: PackedVector2Array = PackedVector2Array()
	var right_side: PackedVector2Array = PackedVector2Array()
	for i: int in range(pts.size()):
		var dir: Vector2
		if i == 0:
			dir = (pts[1] - pts[0]).normalized()
		elif i == pts.size() - 1:
			dir = (pts[i] - pts[i - 1]).normalized()
		else:
			var d1: Vector2 = (pts[i] - pts[i - 1]).normalized()
			var d2: Vector2 = (pts[i + 1] - pts[i]).normalized()
			dir = (d1 + d2)
			if dir.length_squared() < 1e-6:
				dir = d1
			else:
				dir = dir.normalized()
		var nrm: Vector2 = Vector2(-dir.y, dir.x) * half_w
		left_side.append(pts[i] + nrm)
		right_side.append(pts[i] - nrm)
	var poly: PackedVector2Array = PackedVector2Array()
	for lp: Vector2 in left_side:
		poly.append(lp)
	for j: int in range(right_side.size() - 1, -1, -1):
		poly.append(right_side[j])
	return poly


static func _default_road_width(highway: String, lanes: int) -> float:
	match highway:
		"footway", "path", "cycleway", "pedestrian":
			return 2.5
		"service", "residential", "living_street":
			return maxf(5.0, float(lanes) * 3.0)
		"motorway", "trunk", "primary":
			return maxf(7.5, float(lanes) * 3.5)
		_:
			return maxf(6.0, float(lanes) * 3.25)
