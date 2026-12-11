class_name RoadNavigator
extends RefCounted

const SNAP_GRID_M: float = 4.0
const INTERMEDIATE_STEP_M: float = 32.0
const BUCKET_SIZE_M: float = 100.0
const MAX_SNAP_RADIUS_M: float = 1200.0
const MAX_EXPANSIONS: int = 32000
const AVG_SPEED_MPS: float = 12.5 # ~45 km/h urban average

var _mutex: Mutex = Mutex.new()
var _ready: bool = false
var _nodes: PackedVector2Array = PackedVector2Array()
var _adj_to: Array[PackedInt32Array] = []
var _adj_cost: Array[PackedFloat32Array] = []
var _buckets: Dictionary = {} # Vector2i -> PackedInt32Array


func is_ready() -> bool:
	_mutex.lock()
	var r: bool = _ready
	_mutex.unlock()
	return r


func build_from_pack_reader(reader: RegionalPackReader) -> void:
	if reader == null or not reader.is_loaded():
		return
	if is_ready():
		return
	var segs: Array[Dictionary] = reader.extract_offline_routing_segments()
	build_from_segments(segs)


func build_from_segments(segs: Array[Dictionary]) -> void:
	var key_to_id: Dictionary = {} # Vector2i -> int
	var nodes_arr: Array[Vector2] = []
	var adj_to_arr: Array[Array] = []
	var adj_cost_arr: Array[Array] = []
	var buckets_tmp: Dictionary = {} # Vector2i -> Array[int]

	var get_or_add_node := func(pt: Vector2) -> int:
		var k: Vector2i = Vector2i(roundi(pt.x / SNAP_GRID_M), roundi(pt.y / SNAP_GRID_M))
		if key_to_id.has(k):
			return int(key_to_id[k])
		var nid: int = nodes_arr.size()
		key_to_id[k] = nid
		nodes_arr.append(pt)
		adj_to_arr.append([])
		adj_cost_arr.append([])
		var bk: Vector2i = Vector2i(floori(pt.x / BUCKET_SIZE_M), floori(pt.y / BUCKET_SIZE_M))
		if not buckets_tmp.has(bk):
			buckets_tmp[bk] = []
		(buckets_tmp[bk] as Array).append(nid)
		return nid

	for seg: Dictionary in segs:
		var pts_v: Variant = seg.get("pts_world", null)
		if not (pts_v is PackedVector2Array):
			continue
		var pts: PackedVector2Array = pts_v as PackedVector2Array
		var n: int = pts.size()
		if n < 2:
			continue
		var w: float = float(seg.get("weight", 1.0))
		if w <= 0.0:
			w = 1.0

		var prev_id: int = get_or_add_node.call(pts[0])
		var last_kept_pt: Vector2 = pts[0]
		for i: int in range(1, n):
			var pt: Vector2 = pts[i]
			var is_last: bool = (i == n - 1)
			if not is_last and last_kept_pt.distance_to(pt) < INTERMEDIATE_STEP_M:
				continue
			var cur_id: int = get_or_add_node.call(pt)
			if cur_id != prev_id:
				var dist: float = nodes_arr[prev_id].distance_to(nodes_arr[cur_id])
				if dist > 0.01:
					var cost: float = dist * w
					(adj_to_arr[prev_id] as Array).append(cur_id)
					(adj_cost_arr[prev_id] as Array).append(cost)
					(adj_to_arr[cur_id] as Array).append(prev_id)
					(adj_cost_arr[cur_id] as Array).append(cost)
				prev_id = cur_id
			last_kept_pt = pt

	var new_nodes: PackedVector2Array = PackedVector2Array()
	new_nodes.resize(nodes_arr.size())
	for i: int in range(nodes_arr.size()):
		new_nodes[i] = nodes_arr[i]

	var new_adj_to: Array[PackedInt32Array] = []
	new_adj_to.resize(nodes_arr.size())
	var new_adj_cost: Array[PackedFloat32Array] = []
	new_adj_cost.resize(nodes_arr.size())
	for i: int in range(nodes_arr.size()):
		var to_a: Array = adj_to_arr[i]
		var cost_a: Array = adj_cost_arr[i]
		var p_to: PackedInt32Array = PackedInt32Array()
		p_to.resize(to_a.size())
		var p_cost: PackedFloat32Array = PackedFloat32Array()
		p_cost.resize(cost_a.size())
		for j: int in range(to_a.size()):
			p_to[j] = int(to_a[j])
			p_cost[j] = float(cost_a[j])
		new_adj_to[i] = p_to
		new_adj_cost[i] = p_cost

	var new_buckets: Dictionary = {}
	for bk_v: Variant in buckets_tmp.keys():
		var arr_b: Array = buckets_tmp[bk_v] as Array
		var pb: PackedInt32Array = PackedInt32Array()
		pb.resize(arr_b.size())
		for j: int in range(arr_b.size()):
			pb[j] = int(arr_b[j])
		new_buckets[bk_v] = pb

	_mutex.lock()
	_nodes = new_nodes
	_adj_to = new_adj_to
	_adj_cost = new_adj_cost
	_buckets = new_buckets
	_ready = new_nodes.size() > 0
	_mutex.unlock()


func find_route_latlon(start_lat: float, start_lon: float, goal_lat: float, goal_lon: float, reader: RegionalPackReader = null) -> Dictionary:
	if reader == null or not reader.is_loaded():
		var empty_ll: PackedVector2Array = PackedVector2Array([
			Vector2(start_lat, start_lon),
			Vector2(goal_lat, goal_lon),
		])
		return {
			"found": false,
			"pack_world_pts": PackedVector2Array(),
			"latlon_pts": empty_ll,
			"distance_m": 0.0,
			"eta_s": 0,
		}
	var start_xz: Vector2 = reader.wgs84_to_adana_world(start_lat, start_lon)
	var goal_xz: Vector2 = reader.wgs84_to_adana_world(goal_lat, goal_lon)
	return find_route_pack_world(start_xz, goal_xz, reader)


func find_route_pack_world(start_xz: Vector2, goal_xz: Vector2, reader: RegionalPackReader = null) -> Dictionary:
	_mutex.lock()
	var ready: bool = _ready
	var nodes: PackedVector2Array = _nodes
	var adj_to: Array[PackedInt32Array] = _adj_to
	var adj_cost: Array[PackedFloat32Array] = _adj_cost
	var buckets: Dictionary = _buckets
	_mutex.unlock()

	if not ready or nodes.is_empty():
		return _fallback_route(start_xz, goal_xz, reader)

	var start_id: int = _find_nearest_node(start_xz, nodes, buckets, MAX_SNAP_RADIUS_M)
	var goal_id: int = _find_nearest_node(goal_xz, nodes, buckets, MAX_SNAP_RADIUS_M)
	if start_id < 0 or goal_id < 0:
		return _fallback_route(start_xz, goal_xz, reader)

	var path_ids: PackedInt32Array = _astar(start_id, goal_id, nodes, adj_to, adj_cost)
	if path_ids.is_empty():
		return _fallback_route(start_xz, goal_xz, reader)

	var world_pts: PackedVector2Array = PackedVector2Array()
	world_pts.append(start_xz)
	for i: int in range(path_ids.size()):
		var pt: Vector2 = nodes[path_ids[i]]
		if world_pts[world_pts.size() - 1].distance_squared_to(pt) > 0.25:
			world_pts.append(pt)
	if world_pts[world_pts.size() - 1].distance_squared_to(goal_xz) > 0.25:
		world_pts.append(goal_xz)

	var total_dist: float = 0.0
	for i: int in range(1, world_pts.size()):
		total_dist += world_pts[i - 1].distance_to(world_pts[i])

	var ll_pts: PackedVector2Array = _convert_world_to_latlon(world_pts, reader)
	var eta_s: int = maxi(1, int(round(total_dist / AVG_SPEED_MPS)))
	return {
		"found": true,
		"pack_world_pts": world_pts,
		"latlon_pts": ll_pts,
		"distance_m": total_dist,
		"eta_s": eta_s,
	}


func _fallback_route(start_xz: Vector2, goal_xz: Vector2, reader: RegionalPackReader) -> Dictionary:
	var pts: PackedVector2Array = PackedVector2Array([start_xz, goal_xz])
	var dist: float = start_xz.distance_to(goal_xz)
	var ll_pts: PackedVector2Array = _convert_world_to_latlon(pts, reader)
	var eta_s: int = maxi(1, int(round(dist / AVG_SPEED_MPS))) if dist > 0.0 else 0
	return {
		"found": false,
		"pack_world_pts": pts,
		"latlon_pts": ll_pts,
		"distance_m": dist,
		"eta_s": eta_s,
	}


static func _convert_world_to_latlon(world_pts: PackedVector2Array, reader: RegionalPackReader) -> PackedVector2Array:
	var ll_pts: PackedVector2Array = PackedVector2Array()
	if reader == null or not reader.is_loaded():
		return ll_pts
	ll_pts.resize(world_pts.size())
	for i: int in range(world_pts.size()):
		var p: Vector2 = world_pts[i]
		var ll: Dictionary = reader.adana_world_to_wgs84(p.x, p.y)
		ll_pts[i] = Vector2(float(ll["lat"]), float(ll["lon"]))
	return ll_pts


static func _find_nearest_node(pos: Vector2, nodes: PackedVector2Array, buckets: Dictionary, max_radius_m: float) -> int:
	var bx: int = floori(pos.x / BUCKET_SIZE_M)
	var bz: int = floori(pos.y / BUCKET_SIZE_M)
	var max_ring: int = ceili(max_radius_m / BUCKET_SIZE_M)
	var best_id: int = -1
	var best_d2: float = max_radius_m * max_radius_m

	for ring: int in range(0, max_ring + 1):
		var found_in_ring: bool = false
		for dx: int in range(-ring, ring + 1):
			for dz: int in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var bk: Vector2i = Vector2i(bx + dx, bz + dz)
				if not buckets.has(bk):
					continue
				var ids: PackedInt32Array = buckets[bk] as PackedInt32Array
				for i: int in range(ids.size()):
					var nid: int = ids[i]
					var d2: float = pos.distance_squared_to(nodes[nid])
					if d2 < best_d2:
						best_d2 = d2
						best_id = nid
						found_in_ring = true
		if best_id >= 0 and found_in_ring and float(ring) * BUCKET_SIZE_M > sqrt(best_d2) + BUCKET_SIZE_M:
			break
	return best_id


static func _astar(
	start_id: int,
	goal_id: int,
	nodes: PackedVector2Array,
	adj_to: Array[PackedInt32Array],
	adj_cost: Array[PackedFloat32Array]
) -> PackedInt32Array:
	if start_id == goal_id:
		return PackedInt32Array([start_id])

	var goal_pos: Vector2 = nodes[goal_id]
	var g_score: Dictionary = {start_id: 0.0}
	var came_from: Dictionary = {}
	var closed: Dictionary = {}

	# Binary min-heap storing [f_score, node_id]
	var heap: Array = [[nodes[start_id].distance_to(goal_pos) * 0.5, start_id]]
	var expansions: int = 0

	while not heap.is_empty():
		var top: Array = heap[0] as Array
		var last: Array = heap.pop_back() as Array
		if not heap.is_empty():
			heap[0] = last
			_heap_sift_down(heap, 0)

		var cur: int = int(top[1])
		if cur == goal_id:
			return _reconstruct_path(came_from, cur)
		if closed.has(cur):
			continue
		closed[cur] = true
		expansions += 1
		if expansions >= MAX_EXPANSIONS:
			break

		var cur_g: float = float(g_score[cur])
		var neighbors: PackedInt32Array = adj_to[cur]
		var costs: PackedFloat32Array = adj_cost[cur]
		for i: int in range(neighbors.size()):
			var nb: int = neighbors[i]
			if closed.has(nb):
				continue
			var tentative_g: float = cur_g + costs[i]
			if not g_score.has(nb) or tentative_g < float(g_score[nb]):
				came_from[nb] = cur
				g_score[nb] = tentative_g
				var f: float = tentative_g + nodes[nb].distance_to(goal_pos) * 0.5
				heap.append([f, nb])
				_heap_sift_up(heap, heap.size() - 1)

	return PackedInt32Array()


static func _reconstruct_path(came_from: Dictionary, cur: int) -> PackedInt32Array:
	var rev: Array[int] = [cur]
	var node: int = cur
	while came_from.has(node):
		node = int(came_from[node])
		rev.append(node)
	var out: PackedInt32Array = PackedInt32Array()
	out.resize(rev.size())
	var n: int = rev.size()
	for i: int in range(n):
		out[i] = rev[n - 1 - i]
	return out


static func _heap_sift_up(heap: Array, idx: int) -> void:
	var i: int = idx
	while i > 0:
		var p: int = (i - 1) >> 1
		if float((heap[i] as Array)[0]) < float((heap[p] as Array)[0]):
			var tmp: Variant = heap[i]
			heap[i] = heap[p]
			heap[p] = tmp
			i = p
		else:
			break


static func _heap_sift_down(heap: Array, idx: int) -> void:
	var n: int = heap.size()
	var i: int = idx
	while true:
		var left: int = (i << 1) + 1
		if left >= n:
			break
		var smallest: int = left
		var right: int = left + 1
		if right < n and float((heap[right] as Array)[0]) < float((heap[left] as Array)[0]):
			smallest = right
		if float((heap[smallest] as Array)[0]) < float((heap[i] as Array)[0]):
			var tmp: Variant = heap[i]
			heap[i] = heap[smallest]
			heap[smallest] = tmp
			i = smallest
		else:
			break
