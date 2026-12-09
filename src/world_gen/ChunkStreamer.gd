# src/world_gen/ChunkStreamer.gd
class_name ChunkStreamer
extends Node3D

signal origin_rebased(new_offset: Vector2i)

enum ChunkState {
	UNLOADED,
	QUEUED,
	PARSING,
	BUILDING,
	COMMITTING,
	ACTIVE,
	IMPOSTOR,
	UNLOADING,
}

@export var use_threads: bool = true
@export var active_collider_radius_m: float = 80.0
@export var commit_budget_usec: int = 4000
@export var ring1_enabled: bool = true

var material_library: MaterialLibrary
var chunk_data_provider: Callable
var origin_chunk_offset: Vector2i = Vector2i.ZERO

# Main-thread-only chunk registry; worker threads never read or mutate _chunks.
var _chunks: Dictionary = {}
var _io_queue: Array[Vector2i] = []
var _build_queue: Array[Dictionary] = []
var _commit_queue: Array[Dictionary] = []

var _io_thread: Thread
var _build_thread: Thread
var _mutex: Mutex
var _io_sem: Semaphore
var _build_sem: Semaphore
var _shutting_down: bool = false
var _worker_provider: Callable

var _player_chunk: Vector2i = Vector2i(999999, 999999)
var _last_player_local_pos: Vector3 = Vector3.ZERO

var _tree_mesh: ArrayMesh
var _lamp_mesh: ArrayMesh
var _prop_mat: StandardMaterial3D


func _ready() -> void:
	if material_library == null:
		material_library = MaterialLibrary.new()
	_ensure_shared_prop_meshes()
	_worker_provider = chunk_data_provider
	if use_threads:
		_start_workers()


func _exit_tree() -> void:
	shutdown()


func _start_workers() -> void:
	if _mutex != null:
		return
	_mutex = Mutex.new()
	_io_sem = Semaphore.new()
	_build_sem = Semaphore.new()
	_shutting_down = false
	_io_thread = Thread.new()
	_build_thread = Thread.new()
	_io_thread.start(_io_worker_loop)
	_build_thread.start(_build_worker_loop)


func shutdown() -> void:
	_shutting_down = true
	if _io_sem != null:
		_io_sem.post()
	if _build_sem != null:
		_build_sem.post()
	if _io_thread != null and _io_thread.is_started():
		_io_thread.wait_to_finish()
	if _build_thread != null and _build_thread.is_started():
		_build_thread.wait_to_finish()
	_io_thread = null
	_build_thread = null

	var keys: Array = _chunks.keys()
	for k: Variant in keys:
		_unload_chunk(k as Vector2i)
	_chunks.clear()
	if _mutex != null:
		_mutex.lock()
		_io_queue.clear()
		_build_queue.clear()
		_commit_queue.clear()
		_mutex.unlock()
		_mutex = null
	else:
		_io_queue.clear()
		_build_queue.clear()
		_commit_queue.clear()
	_io_sem = null
	_build_sem = null


func reset_for_new_location(player_pos: Vector3) -> void:
	shutdown()
	origin_chunk_offset = Vector2i.ZERO
	_player_chunk = Vector2i(999999, 999999)
	_last_player_local_pos = player_pos
	_worker_provider = chunk_data_provider
	_ensure_shared_prop_meshes()
	if use_threads:
		_start_workers()
	update_player_position(player_pos)
	var spawn_chunk: Vector2i = GeoProjection.enu_to_chunk(player_pos, origin_chunk_offset)
	flush_chunk_sync(spawn_chunk)


func flush_chunk_sync(chunk: Vector2i) -> void:
	_ensure_shared_prop_meshes()
	_worker_provider = chunk_data_provider
	if _chunks.has(chunk) and int(_chunks[chunk]["state"]) == ChunkState.ACTIVE:
		_update_collider_bubble()
		return

	if use_threads and _mutex != null:
		_mutex.lock()
		_io_queue.erase(chunk)
		for i: int in range(_build_queue.size() - 1, -1, -1):
			if (_build_queue[i]["chunk"] as Vector2i) == chunk:
				_build_queue.remove_at(i)
		for i: int in range(_commit_queue.size() - 1, -1, -1):
			if (_commit_queue[i]["chunk"] as Vector2i) == chunk:
				_commit_queue.remove_at(i)
		_mutex.unlock()

	if not _chunks.has(chunk):
		_chunks[chunk] = _empty_chunk_entry(0)
	else:
		_chunks[chunk]["ring"] = 0

	var data: Dictionary = _load_chunk_data(chunk)
	var built: Dictionary = _build_chunk_geometry_payload(data)
	var d: Dictionary = _chunks[chunk] as Dictionary
	_apply_built_payload(d, built)
	_commit_chunk(chunk)
	_update_collider_bubble()


func get_chunk_state(chunk: Vector2i) -> int:
	if not _chunks.has(chunk):
		return ChunkState.UNLOADED
	return int(_chunks[chunk]["state"])


func get_active_chunk_count() -> int:
	var count: int = 0
	for entry: Variant in _chunks.values():
		var d: Dictionary = entry as Dictionary
		if int(d["state"]) == ChunkState.ACTIVE:
			count += 1
	return count


func get_impostor_chunk_count() -> int:
	var count: int = 0
	for entry: Variant in _chunks.values():
		var d: Dictionary = entry as Dictionary
		if int(d["state"]) == ChunkState.IMPOSTOR:
			count += 1
	return count


func get_chunk_height_at(local_pos: Vector3) -> float:
	var c: Vector2i = GeoProjection.enu_to_chunk(local_pos, origin_chunk_offset)
	if not _chunks.has(c):
		return 0.0
	var d: Dictionary = _chunks[c] as Dictionary
	var heights: PackedFloat32Array = d.get("heights", PackedFloat32Array()) as PackedFloat32Array
	if heights.size() != 1089:
		return 0.0
	var origin_enu: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
	return TerrainMeshBuilder.sample_heightgrid_bilinear(heights, local_pos.x, local_pos.z, origin_enu)


func set_ring1_enabled(enabled: bool) -> void:
	if ring1_enabled == enabled:
		return
	ring1_enabled = enabled
	if not ring1_enabled:
		var keys: Array = _chunks.keys()
		for k: Variant in keys:
			var c: Vector2i = k as Vector2i
			var d: Dictionary = _chunks[c] as Dictionary
			if int(d.get("ring", 0)) == 1:
				_unload_chunk(c)


func update_player_position(local_pos: Vector3) -> void:
	if material_library == null:
		material_library = MaterialLibrary.new()
	_ensure_shared_prop_meshes()
	_worker_provider = chunk_data_provider

	var rebased_pos: Vector3 = local_pos
	var delta: Vector2i = GeoProjection.compute_rebase_delta(local_pos)
	if delta != Vector2i.ZERO:
		origin_chunk_offset += delta
		var shift: Vector3 = Vector3(
			-float(delta.x) * GeoProjection.CHUNK_SIZE_M,
			0.0,
			-float(delta.y) * GeoProjection.CHUNK_SIZE_M
		)
		rebased_pos += shift
		for entry: Variant in _chunks.values():
			var d: Dictionary = entry as Dictionary
			var root: Node3D = d.get("root_node", null) as Node3D
			if root != null:
				root.position += shift
		origin_rebased.emit(origin_chunk_offset)

	_last_player_local_pos = rebased_pos
	var new_chunk: Vector2i = GeoProjection.enu_to_chunk(_last_player_local_pos, origin_chunk_offset)
	_player_chunk = new_chunk

	var desired_ring0: Dictionary = {}
	var desired_ring1: Dictionary = {}
	for dz: int in range(-1, 2):
		for dx: int in range(-1, 2):
			desired_ring0[Vector2i(new_chunk.x + dx, new_chunk.y + dz)] = true

	if ring1_enabled:
		for dz: int in range(-2, 3):
			for dx: int in range(-2, 3):
				var c: Vector2i = Vector2i(new_chunk.x + dx, new_chunk.y + dz)
				if not desired_ring0.has(c):
					desired_ring1[c] = true

	var existing_keys: Array = _chunks.keys()
	for k: Variant in existing_keys:
		var c: Vector2i = k as Vector2i
		if not desired_ring0.has(c) and not desired_ring1.has(c):
			_unload_chunk(c)

	# Queue center chunk first, then inner Ring 0, then outer Ring 1
	_ensure_chunk_ring(new_chunk, 0)
	for c_var: Variant in desired_ring0.keys():
		var c: Vector2i = c_var as Vector2i
		if c != new_chunk:
			_ensure_chunk_ring(c, 0)

	for c_var: Variant in desired_ring1.keys():
		var c: Vector2i = c_var as Vector2i
		_ensure_chunk_ring(c, 1)

	if not use_threads:
		_process_sync_queues()
	else:
		step_commit_queue()

	_update_collider_bubble()


static func _empty_chunk_entry(ring: int) -> Dictionary:
	return {
		"state": ChunkState.QUEUED,
		"ring": ring,
		"terrain_arrays": [],
		"building_arrays": [],
		"impostor_arrays": [],
		"building_colliders": [],
		"road_slabs": [],
		"tree_transforms": [],
		"lamp_transforms": [],
		"heights": PackedFloat32Array(),
		"root_node": null,
		"collider_body": null,
		"colliders_active": false,
	}


static func _apply_built_payload(d: Dictionary, built: Dictionary) -> void:
	d["heights"] = built["heights"]
	d["terrain_arrays"] = built["terrain_arrays"]
	d["road_slabs"] = built["road_slabs"]
	d["building_arrays"] = built["building_arrays"]
	d["impostor_arrays"] = built["impostor_arrays"]
	d["building_colliders"] = built["building_colliders"]
	d["tree_transforms"] = built.get("tree_transforms", [])
	d["lamp_transforms"] = built.get("lamp_transforms", [])


func _ensure_chunk_ring(chunk: Vector2i, ring: int) -> void:
	if not _chunks.has(chunk):
		_chunks[chunk] = _empty_chunk_entry(ring)
		if use_threads:
			_mutex.lock()
			_io_queue.append(chunk)
			_mutex.unlock()
			_io_sem.post()
		else:
			_io_queue.append(chunk)
		return

	var d: Dictionary = _chunks[chunk]
	var prev_ring: int = int(d["ring"])
	d["ring"] = ring
	var st: int = int(d["state"])
	if prev_ring != ring and (st == ChunkState.ACTIVE or st == ChunkState.IMPOSTOR):
		_apply_ring_visibility(chunk, d)


func _process_sync_queues() -> void:
	while not _io_queue.is_empty():
		var c: Vector2i = _io_queue.pop_front()
		if _chunks.has(c):
			_chunks[c]["state"] = ChunkState.PARSING
			var data: Dictionary = _load_chunk_data(c)
			_build_queue.append({"chunk": c, "data": data})

	while not _build_queue.is_empty():
		var item: Dictionary = _build_queue.pop_front()
		var c: Vector2i = item["chunk"] as Vector2i
		if _chunks.has(c):
			_chunks[c]["state"] = ChunkState.BUILDING
			var built: Dictionary = _build_chunk_geometry_payload(item["data"] as Dictionary)
			_commit_queue.append({"chunk": c, "built": built})

	step_commit_queue()


func step_commit_queue() -> int:
	var start_usec: int = Time.get_ticks_usec()
	var committed: int = 0
	while true:
		var item: Dictionary = {}
		if use_threads:
			if _mutex == null:
				break
			_mutex.lock()
			if not _commit_queue.is_empty():
				item = _commit_queue.pop_front()
			_mutex.unlock()
		else:
			if not _commit_queue.is_empty():
				item = _commit_queue.pop_front()

		if item.is_empty():
			break

		var c: Vector2i = item["chunk"] as Vector2i
		if _chunks.has(c):
			var d: Dictionary = _chunks[c] as Dictionary
			# Avoid double-committing if already synchronously flushed
			if int(d["state"]) != ChunkState.ACTIVE and int(d["state"]) != ChunkState.IMPOSTOR:
				_apply_built_payload(d, item["built"] as Dictionary)
				_commit_chunk(c)
				committed += 1

		if (Time.get_ticks_usec() - start_usec) >= commit_budget_usec:
			break
	return committed


func _io_worker_loop() -> void:
	while not _shutting_down:
		_io_sem.wait()
		if _shutting_down:
			break
		while not _shutting_down:
			var c: Vector2i = Vector2i.ZERO
			var has_item: bool = false
			_mutex.lock()
			if not _io_queue.is_empty():
				c = _io_queue.pop_front()
				has_item = true
			_mutex.unlock()
			if not has_item:
				break
			var data: Dictionary = _load_chunk_data(c)
			_mutex.lock()
			_build_queue.append({"chunk": c, "data": data})
			_mutex.unlock()
			_build_sem.post()


func _build_worker_loop() -> void:
	while not _shutting_down:
		_build_sem.wait()
		if _shutting_down:
			break
		while not _shutting_down:
			var item: Dictionary = {}
			_mutex.lock()
			if not _build_queue.is_empty():
				item = _build_queue.pop_front()
			_mutex.unlock()
			if item.is_empty():
				break
			var c: Vector2i = item["chunk"] as Vector2i
			var built: Dictionary = _build_chunk_geometry_payload(item["data"] as Dictionary)
			_mutex.lock()
			_commit_queue.append({"chunk": c, "built": built})
			_mutex.unlock()


func _load_chunk_data(chunk: Vector2i) -> Dictionary:
	var data: Dictionary = {}
	if _worker_provider.is_valid():
		data = _worker_provider.call(chunk) as Dictionary
	if data.is_empty():
		var flat: PackedFloat32Array = PackedFloat32Array()
		flat.resize(1089)
		flat.fill(0.0)
		data = {
			"heights": flat,
			"buildings": [],
			"roads": [],
		}
	return data


func _build_chunk_geometry_payload(data: Dictionary) -> Dictionary:
	var heights: PackedFloat32Array = data.get("heights", PackedFloat32Array()) as PackedFloat32Array
	if heights.size() != 1089:
		heights = PackedFloat32Array()
		heights.resize(1089)
		heights.fill(0.0)

	var roads: Array[Dictionary] = []
	for r_v: Variant in (data.get("roads", []) as Array):
		if r_v is Dictionary:
			roads.append(r_v as Dictionary)
	var buildings: Array[Dictionary] = []
	for b_v: Variant in (data.get("buildings", []) as Array):
		if b_v is Dictionary:
			buildings.append(b_v as Dictionary)

	var weekday: int = int(data.get("weekday", 0))
	var minute_of_day: int = int(data.get("minute_of_day", 720))
	var is_holiday: bool = bool(data.get("is_holiday", false))

	var terrain_res: Dictionary = TerrainMeshBuilder.build_chunk_terrain_buffers(heights, roads, Vector3.ZERO)
	var terrain_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(terrain_res.get("mesh_buffers", {}), false)
	var road_slabs: Array = terrain_res.get("road_slabs", [])

	var bldg_res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers(
		buildings, heights, Vector3.ZERO, GeoProjection.CHUNK_SIZE_M, weekday, minute_of_day, is_holiday
	)
	var building_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(bldg_res.get("mesh_buffers", {}), true)
	var impostor_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(bldg_res.get("impostor_buffers", {}), false)
	if impostor_arrays.is_empty():
		impostor_arrays = TerrainMeshBuilder.buffers_to_surface_arrays(terrain_res.get("impostor_buffers", {}), false)

	var bldg_cols: Array = bldg_res.get("colliders", [])
	var props: Dictionary = _sample_street_props(roads, bldg_cols, heights)

	return {
		"heights": heights,
		"terrain_arrays": terrain_arrays,
		"road_slabs": road_slabs,
		"building_arrays": building_arrays,
		"impostor_arrays": impostor_arrays,
		"building_colliders": bldg_cols,
		"tree_transforms": props["trees"],
		"lamp_transforms": props["lamps"],
	}


static func _sample_street_props(roads: Array[Dictionary], bldg_cols: Array, heights: PackedFloat32Array) -> Dictionary:
	var tree_xforms: Array[Transform3D] = []
	var lamp_xforms: Array[Transform3D] = []
	if roads.is_empty():
		return {"trees": tree_xforms, "lamps": lamp_xforms}

	for r_v: Variant in roads:
		var r: Dictionary = r_v as Dictionary
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array())) as PackedVector2Array
		if pts.size() < 2:
			continue
		var width_m: float = maxf(float(r.get("width_m", 6.4)), 2.0)
		var half_w: float = width_m * 0.5
		for i: int in range(pts.size() - 1):
			var p0: Vector2 = pts[i]
			var p1: Vector2 = pts[i + 1]
			var seg: Vector2 = p1 - p0
			var seg_len: float = seg.length()
			if seg_len < 12.0:
				continue
			var dir: Vector2 = seg / seg_len
			var perp: Vector2 = Vector2(-dir.y, dir.x)
			var yaw: float = atan2(dir.x, dir.y)
			var d: float = 14.0
			var toggle: int = 0
			while d < seg_len - 10.0:
				var along: Vector2 = p0 + dir * d
				var side_sign: float = 1.0 if (toggle % 2 == 0) else -1.0
				if lamp_xforms.size() < 16:
					var lp: Vector2 = along + perp * side_sign * (half_w + 1.0)
					if lp.x > 4.0 and lp.x < 196.0 and lp.y > 4.0 and lp.y < 196.0 and not _near_building(lp, bldg_cols, 1.5) and not _near_any_road(lp, roads, half_w + 0.5):
						var ly: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, lp.x, lp.y, Vector3.ZERO) + TerrainMeshBuilder.SIDEWALK_Y_OFFSET_M
						var l_basis: Basis = Basis(Vector3.UP, yaw + (0.0 if side_sign > 0.0 else PI))
						lamp_xforms.append(Transform3D(l_basis, Vector3(lp.x, ly, lp.y)))
				if tree_xforms.size() < 16 and (toggle % 2 == 1 or seg_len > 40.0):
					var tp: Vector2 = along - perp * side_sign * (half_w + 2.6)
					if tp.x > 6.0 and tp.x < 194.0 and tp.y > 6.0 and tp.y < 194.0 and not _near_building(tp, bldg_cols, 2.5) and not _near_any_road(tp, roads, half_w + 1.4):
						var ty: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, tp.x, tp.y, Vector3.ZERO)
						var sc: float = 0.85 + float((int(tp.x * 7.0 + tp.y * 13.0) % 4)) * 0.12
						var t_basis: Basis = Basis(Vector3.UP, float(toggle) * 1.1).scaled(Vector3(sc, sc, sc))
						tree_xforms.append(Transform3D(t_basis, Vector3(tp.x, ty, tp.y)))
				toggle += 1
				d += 34.0

	return {"trees": tree_xforms, "lamps": lamp_xforms}


static func _near_building(pt: Vector2, bldg_cols: Array, margin: float) -> bool:
	for c_v: Variant in bldg_cols:
		var d: Dictionary = c_v as Dictionary
		var center: Vector3 = d.get("center", Vector3.ZERO) as Vector3
		var sz: Vector3 = d.get("size", Vector3.ZERO) as Vector3
		var rad: float = maxf(sz.x, sz.z) * 0.5 + margin
		if Vector2(center.x, center.z).distance_to(pt) < rad:
			return true
	return false


static func _near_any_road(pt: Vector2, roads: Array[Dictionary], min_clearance: float) -> bool:
	for r_v: Variant in roads:
		var r: Dictionary = r_v as Dictionary
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array())) as PackedVector2Array
		for i: int in range(pts.size() - 1):
			var p0: Vector2 = pts[i]
			var p1: Vector2 = pts[i + 1]
			var seg: Vector2 = p1 - p0
			var l2: float = seg.length_squared()
			if l2 < 1e-4:
				continue
			var t: float = clampf((pt - p0).dot(seg) / l2, 0.0, 1.0)
			var closest: Vector2 = p0 + seg * t
			if pt.distance_to(closest) < min_clearance:
				return true
	return false


func _commit_chunk(chunk: Vector2i) -> void:
	if not _chunks.has(chunk):
		return
	var d: Dictionary = _chunks[chunk]
	d["state"] = ChunkState.COMMITTING

	var root: Node3D = Node3D.new()
	root.name = "Chunk_%d_%d" % [chunk.x, chunk.y]
	root.position = GeoProjection.chunk_origin_enu(chunk, origin_chunk_offset)
	add_child(root)
	d["root_node"] = root

	var terrain_arrays: Array = d["terrain_arrays"] as Array
	if not terrain_arrays.is_empty():
		var t_mesh: ArrayMesh = ArrayMesh.new()
		t_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, terrain_arrays)
		var t_inst: MeshInstance3D = MeshInstance3D.new()
		t_inst.name = "Terrain"
		t_inst.mesh = t_mesh
		if material_library != null and material_library.road_terrain_mat != null:
			t_inst.material_override = material_library.road_terrain_mat
		root.add_child(t_inst)
		d["terrain_mesh_inst"] = t_inst

	var bldg_arrays: Array = d["building_arrays"] as Array
	if not bldg_arrays.is_empty():
		var b_mesh: ArrayMesh = ArrayMesh.new()
		b_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bldg_arrays)
		var b_inst: MeshInstance3D = MeshInstance3D.new()
		b_inst.name = "Buildings"
		b_inst.mesh = b_mesh
		if material_library != null and material_library.building_mat != null:
			b_inst.material_override = material_library.building_mat
		root.add_child(b_inst)
		d["building_mesh_inst"] = b_inst

	var tree_xforms: Array = d.get("tree_transforms", []) as Array
	if not tree_xforms.is_empty() and _tree_mesh != null:
		var mm_t: MultiMesh = MultiMesh.new()
		mm_t.transform_format = MultiMesh.TRANSFORM_3D
		mm_t.mesh = _tree_mesh
		mm_t.instance_count = tree_xforms.size()
		for idx: int in range(tree_xforms.size()):
			mm_t.set_instance_transform(idx, tree_xforms[idx] as Transform3D)
		var mmi_t: MultiMeshInstance3D = MultiMeshInstance3D.new()
		mmi_t.name = "Trees"
		mmi_t.multimesh = mm_t
		root.add_child(mmi_t)
		d["trees_inst"] = mmi_t

	var lamp_xforms: Array = d.get("lamp_transforms", []) as Array
	if not lamp_xforms.is_empty() and _lamp_mesh != null:
		var mm_l: MultiMesh = MultiMesh.new()
		mm_l.transform_format = MultiMesh.TRANSFORM_3D
		mm_l.mesh = _lamp_mesh
		mm_l.instance_count = lamp_xforms.size()
		for idx: int in range(lamp_xforms.size()):
			mm_l.set_instance_transform(idx, lamp_xforms[idx] as Transform3D)
		var mmi_l: MultiMeshInstance3D = MultiMeshInstance3D.new()
		mmi_l.name = "StreetLamps"
		mmi_l.multimesh = mm_l
		root.add_child(mmi_l)
		d["lamps_inst"] = mmi_l

	var imp_arrays: Array = d["impostor_arrays"] as Array
	if not imp_arrays.is_empty():
		var i_mesh: ArrayMesh = ArrayMesh.new()
		i_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, imp_arrays)
		var i_inst: MeshInstance3D = MeshInstance3D.new()
		i_inst.name = "Impostor"
		i_inst.mesh = i_mesh
		if material_library != null and material_library.impostor_mat != null:
			i_inst.material_override = material_library.impostor_mat
		root.add_child(i_inst)
		d["impostor_mesh_inst"] = i_inst

	_apply_ring_visibility(chunk, d)


func _apply_ring_visibility(_chunk: Vector2i, d: Dictionary) -> void:
	var ring: int = int(d["ring"])
	var t_inst: MeshInstance3D = d.get("terrain_mesh_inst", null) as MeshInstance3D
	var b_inst: MeshInstance3D = d.get("building_mesh_inst", null) as MeshInstance3D
	var i_inst: MeshInstance3D = d.get("impostor_mesh_inst", null) as MeshInstance3D
	var trees_inst: MultiMeshInstance3D = d.get("trees_inst", null) as MultiMeshInstance3D
	var lamps_inst: MultiMeshInstance3D = d.get("lamps_inst", null) as MultiMeshInstance3D

	if ring == 0:
		d["state"] = ChunkState.ACTIVE
		if t_inst != null:
			t_inst.visible = true
		if b_inst != null:
			b_inst.visible = true
		if trees_inst != null:
			trees_inst.visible = true
		if lamps_inst != null:
			lamps_inst.visible = true
		if i_inst != null:
			i_inst.visible = false
	else:
		d["state"] = ChunkState.IMPOSTOR
		if t_inst != null:
			t_inst.visible = false
		if b_inst != null:
			b_inst.visible = false
		if trees_inst != null:
			trees_inst.visible = false
		if lamps_inst != null:
			lamps_inst.visible = false
		if i_inst != null:
			i_inst.visible = true
		_set_chunk_colliders_active(d, false)


func _update_collider_bubble() -> void:
	var max_dist: float = active_collider_radius_m + GeoProjection.CHUNK_SIZE_M * 0.5
	var max_dist_sq: float = max_dist * max_dist
	for entry: Variant in _chunks.values():
		var d: Dictionary = entry as Dictionary
		if int(d["state"]) != ChunkState.ACTIVE:
			continue
		var root: Node3D = d.get("root_node", null) as Node3D
		if root == null:
			continue
		var center_xz: Vector2 = Vector2(
			root.position.x + GeoProjection.CHUNK_SIZE_M * 0.5,
			root.position.z + GeoProjection.CHUNK_SIZE_M * 0.5
		)
		var player_xz: Vector2 = Vector2(_last_player_local_pos.x, _last_player_local_pos.z)
		var should_enable: bool = center_xz.distance_squared_to(player_xz) <= max_dist_sq
		_set_chunk_colliders_active(d, should_enable)


func _set_chunk_colliders_active(d: Dictionary, enable: bool) -> void:
	var currently_active: bool = bool(d.get("colliders_active", false))
	if currently_active == enable:
		return
	var root: Node3D = d.get("root_node", null) as Node3D
	if root == null:
		return

	if not enable:
		var body: StaticBody3D = d.get("collider_body", null) as StaticBody3D
		if body != null:
			root.remove_child(body)
			body.free()
		d["collider_body"] = null
		d["colliders_active"] = false
		return

	var body: StaticBody3D = StaticBody3D.new()
	body.name = "Colliders"
	root.add_child(body)

	var heights: PackedFloat32Array = d.get("heights", PackedFloat32Array()) as PackedFloat32Array
	if heights.size() == 1089:
		var hm_shape: HeightMapShape3D = HeightMapShape3D.new()
		hm_shape.map_width = 33
		hm_shape.map_depth = 33
		hm_shape.map_data = heights
		var hm_col: CollisionShape3D = CollisionShape3D.new()
		hm_col.shape = hm_shape
		hm_col.position = Vector3(GeoProjection.CHUNK_SIZE_M * 0.5, 0.0, GeoProjection.CHUNK_SIZE_M * 0.5)
		hm_col.scale = Vector3(GeoProjection.CHUNK_SIZE_M / 32.0, 1.0, GeoProjection.CHUNK_SIZE_M / 32.0)
		body.add_child(hm_col)

	var bldg_cols: Array = d.get("building_colliders", []) as Array
	for col_var: Variant in bldg_cols:
		var col_dict: Dictionary = col_var as Dictionary
		var box: BoxShape3D = BoxShape3D.new()
		box.size = col_dict.get("size", Vector3(4.0, 4.0, 4.0)) as Vector3
		var cs: CollisionShape3D = CollisionShape3D.new()
		cs.shape = box
		cs.position = col_dict.get("center", Vector3.ZERO) as Vector3
		cs.rotation.y = -float(col_dict.get("yaw", 0.0))
		body.add_child(cs)

	var r_slabs: Array = d.get("road_slabs", []) as Array
	for slab_var: Variant in r_slabs:
		var slab: Dictionary = slab_var as Dictionary
		var rbox: BoxShape3D = BoxShape3D.new()
		rbox.size = slab.get("size", Vector3(6.0, 0.2, 10.0)) as Vector3
		var rcs: CollisionShape3D = CollisionShape3D.new()
		rcs.shape = rbox
		rcs.position = slab.get("center", Vector3.ZERO) as Vector3
		rcs.rotation.y = float(slab.get("yaw", 0.0))
		body.add_child(rcs)

	d["collider_body"] = body
	d["colliders_active"] = true


func _unload_chunk(chunk: Vector2i) -> void:
	if not _chunks.has(chunk):
		return
	var d: Dictionary = _chunks[chunk]
	d["state"] = ChunkState.UNLOADING
	_set_chunk_colliders_active(d, false)
	var root: Node3D = d.get("root_node", null) as Node3D
	if root != null:
		if root.get_parent() == self:
			remove_child(root)
		root.free()
	_chunks.erase(chunk)


func _ensure_shared_prop_meshes() -> void:
	if _prop_mat == null:
		_prop_mat = StandardMaterial3D.new()
		_prop_mat.vertex_color_use_as_albedo = true
		_prop_mat.roughness = 0.85

	if _tree_mesh == null:
		var st_t: SurfaceTool = SurfaceTool.new()
		st_t.begin(Mesh.PRIMITIVE_TRIANGLES)
		st_t.set_material(_prop_mat)
		var bark: Color = Color(0.35, 0.25, 0.19, 1.0)
		var leaf_lo: Color = Color(0.24, 0.39, 0.22, 1.0)
		var leaf_hi: Color = Color(0.32, 0.49, 0.28, 1.0)
		_st_append_box(st_t, Vector3(0.0, 1.15, 0.0), Vector3(0.32, 2.3, 0.32), bark)
		_st_append_octa(st_t, Vector3(0.0, 2.8, 0.0), Vector3(1.55, 1.35, 1.55), leaf_lo)
		_st_append_octa(st_t, Vector3(0.15, 3.85, -0.1), Vector3(1.15, 1.05, 1.15), leaf_hi)
		_tree_mesh = st_t.commit()

	if _lamp_mesh == null:
		var st_l: SurfaceTool = SurfaceTool.new()
		st_l.begin(Mesh.PRIMITIVE_TRIANGLES)
		st_l.set_material(_prop_mat)
		var pole_col: Color = Color(0.20, 0.22, 0.25, 1.0)
		var bulb_col: Color = Color(0.96, 0.89, 0.66, 1.0)
		_st_append_box(st_l, Vector3(0.0, 2.2, 0.0), Vector3(0.12, 4.4, 0.12), pole_col)
		_st_append_box(st_l, Vector3(-0.45, 4.35, 0.0), Vector3(0.95, 0.10, 0.12), pole_col)
		_st_append_box(st_l, Vector3(-0.85, 4.22, 0.0), Vector3(0.28, 0.16, 0.22), bulb_col)
		_lamp_mesh = st_l.commit()


static func _st_append_box(st: SurfaceTool, center: Vector3, sz: Vector3, col: Color) -> void:
	var hx: float = sz.x * 0.5
	var hy: float = sz.y * 0.5
	var hz: float = sz.z * 0.5
	var p000: Vector3 = center + Vector3(-hx, -hy, -hz)
	var p100: Vector3 = center + Vector3(hx, -hy, -hz)
	var p101: Vector3 = center + Vector3(hx, -hy, hz)
	var p001: Vector3 = center + Vector3(-hx, -hy, hz)
	var p010: Vector3 = center + Vector3(-hx, hy, -hz)
	var p110: Vector3 = center + Vector3(hx, hy, -hz)
	var p111: Vector3 = center + Vector3(hx, hy, hz)
	var p011: Vector3 = center + Vector3(-hx, hy, hz)
	_st_quad(st, p001, p101, p111, p011, Vector3(0, 0, 1), col)
	_st_quad(st, p100, p000, p010, p110, Vector3(0, 0, -1), col)
	_st_quad(st, p101, p100, p110, p111, Vector3(1, 0, 0), col)
	_st_quad(st, p000, p001, p011, p010, Vector3(-1, 0, 0), col)
	_st_quad(st, p011, p111, p110, p010, Vector3.UP, col)
	_st_quad(st, p000, p100, p101, p001, Vector3.DOWN, col)


static func _st_append_octa(st: SurfaceTool, center: Vector3, rad: Vector3, col: Color) -> void:
	var top: Vector3 = center + Vector3(0.0, rad.y, 0.0)
	var bot: Vector3 = center + Vector3(0.0, -rad.y, 0.0)
	var ring: Array[Vector3] = [
		center + Vector3(rad.x, 0.0, 0.0),
		center + Vector3(0.0, 0.0, rad.z),
		center + Vector3(-rad.x, 0.0, 0.0),
		center + Vector3(0.0, 0.0, -rad.z),
	]
	for i: int in range(4):
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % 4]
		_st_tri(st, a, b, top, col)
		_st_tri(st, b, a, bot, col)


static func _st_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	st.set_color(col)
	st.set_normal(n)
	if (c - a).cross(b - a).dot(n) >= 0.0:
		st.add_vertex(a); st.add_vertex(b); st.add_vertex(c)
		st.add_vertex(a); st.add_vertex(c); st.add_vertex(d)
	else:
		st.add_vertex(a); st.add_vertex(c); st.add_vertex(b)
		st.add_vertex(a); st.add_vertex(d); st.add_vertex(c)


static func _st_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	var n: Vector3 = (c - a).cross(b - a).normalized()
	if n.length_squared() < 0.1:
		n = Vector3.UP
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(a); st.add_vertex(b); st.add_vertex(c)
