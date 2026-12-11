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
@export var active_collider_radius_m: float = 45.0
@export var commit_budget_usec: int = 2200
@export var ring1_enabled: bool = true

var material_library: MaterialLibrary
var chunk_data_provider: Callable
var origin_chunk_offset: Vector2i = Vector2i.ZERO

# Main-thread-only chunk registry; worker threads never read or mutate _chunks.
var _chunks: Dictionary = {}
var _io_queue: Array[Dictionary] = []
var _build_queue: Array[Dictionary] = []
var _commit_queue: Array[Dictionary] = []
var _chunk_generation_counter: int = 0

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
var _bench_mesh: ArrayMesh
var _car_mesh: ArrayMesh
var _pool_mesh: ArrayMesh

var _prop_mat: StandardMaterial3D
var _car_mat: StandardMaterial3D
var _lamp_glow_mat: StandardMaterial3D
var _omni_pool: Array[OmniLight3D] = []
var _omni_lights_enabled: bool = false
var _night_factor: float = 0.0
var _last_lamp_xforms: Array[Transform3D] = []
var _cached_parked_positions: Array[Vector3] = []
var _parked_cache_dirty: bool = true
var _prop_shadows_enabled: bool = false

const MAX_LAMP_LIGHTS: int = 2

var _cached_surface_pos: Vector3 = Vector3(1e9, 0.0, 1e9)
var _cached_surface_type: int = 0

var _global_trees_mmi: MultiMeshInstance3D
var _global_palms_mmi: MultiMeshInstance3D
var _global_lamps_mmi: MultiMeshInstance3D
var _global_signals_mmi: MultiMeshInstance3D
var _global_benches_mmi: MultiMeshInstance3D
var _global_cars_mmi: MultiMeshInstance3D
var _global_pools_mmi: MultiMeshInstance3D
var _global_props_dirty: bool = false
var _palm_mesh: ArrayMesh
var _signal_mesh: ArrayMesh
var _hero_landmarks: Array[MeshInstance3D] = []
var _hero_landmark_anchors: Array[Vector2] = []
var _horizon_skirt: MeshInstance3D

const CC0_TREE_PATH: String = "res://assets/meshes/cc0/tree/tree_park.gltf"
const CC0_LAMP_PATH: String = "res://assets/meshes/cc0/lamp/streetlight.glb"
const CC0_BENCH_PATH: String = "res://assets/meshes/cc0/bench/bench.gltf"
const CC0_CAR_PATH: String = "res://assets/meshes/cc0/car/sedan.glb"

const MAX_GLOBAL_TREES: int = 8
const MAX_GLOBAL_PALMS: int = 12
const MAX_GLOBAL_LAMPS: int = 10
const MAX_GLOBAL_SIGNALS: int = 6
const MAX_GLOBAL_BENCHES: int = 6
const MAX_GLOBAL_CARS: int = 4
const MAX_GLOBAL_POOLS: int = 8

const CAR_PALETTE: Array[Color] = [
	Color(0.48, 0.55, 0.64, 1.0),
	Color(0.66, 0.34, 0.31, 1.0),
	Color(0.45, 0.54, 0.46, 1.0),
	Color(0.72, 0.74, 0.77, 1.0),
	Color(0.70, 0.63, 0.52, 1.0),
	Color(0.34, 0.37, 0.41, 1.0),
]

var _using_cc0_tree_mesh: bool = false
var _using_cc0_lamp_mesh: bool = false
var _using_cc0_bench_mesh: bool = false
var _last_prop_sort_cell: Vector2i = Vector2i(999999, 999999)
var _ring_dirty: bool = true
var _collider_bubble_dirty: bool = true
var _last_omni_night_factor: float = -1.0
var _last_pos_update_v: Vector3 = Vector3(1e9, 0.0, 1e9)
var _has_pending_commits: bool = false


func _ready() -> void:
	if material_library == null:
		material_library = MaterialLibrary.new()
	_ensure_shared_prop_meshes()
	_worker_provider = chunk_data_provider
	if use_threads:
		_start_workers()


func _exit_tree() -> void:
	shutdown()
	for mmi: MultiMeshInstance3D in [_global_trees_mmi, _global_palms_mmi, _global_lamps_mmi, _global_signals_mmi, _global_benches_mmi, _global_cars_mmi, _global_pools_mmi]:
		if mmi != null and is_instance_valid(mmi):
			if mmi.get_parent() != null:
				mmi.get_parent().remove_child(mmi)
			mmi.free()
	_global_trees_mmi = null
	_global_palms_mmi = null
	_global_lamps_mmi = null
	_global_signals_mmi = null
	_global_benches_mmi = null
	_global_cars_mmi = null
	_global_pools_mmi = null
	for lm: MeshInstance3D in _hero_landmarks:
		if lm != null and is_instance_valid(lm):
			if lm.get_parent() != null:
				lm.get_parent().remove_child(lm)
			lm.free()
	_hero_landmarks.clear()
	if _horizon_skirt != null and is_instance_valid(_horizon_skirt):
		if _horizon_skirt.get_parent() != null:
			_horizon_skirt.get_parent().remove_child(_horizon_skirt)
		_horizon_skirt.free()
	_horizon_skirt = null
	_hero_landmark_anchors.clear()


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
	if _mutex != null:
		_mutex.lock()
		_shutting_down = true
		_mutex.unlock()
	else:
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
	_clear_global_multimeshes()
	for l: OmniLight3D in _omni_pool:
		if is_instance_valid(l):
			l.free()
	_omni_pool.clear()
	if _horizon_skirt != null and is_instance_valid(_horizon_skirt):
		if _horizon_skirt.get_parent() == self:
			remove_child(_horizon_skirt)
		_horizon_skirt.free()
	_horizon_skirt = null
	_last_lamp_xforms.clear()
	_cached_parked_positions.clear()
	_parked_cache_dirty = true
	_global_props_dirty = false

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
	_ring_dirty = true
	_collider_bubble_dirty = true
	_last_pos_update_v = Vector3(1e9, 0.0, 1e9)
	_has_pending_commits = false
	_last_omni_night_factor = -1.0
	_cached_surface_pos = Vector3(1e9, 0.0, 1e9)
	_cached_surface_type = 0
	_cached_parked_positions.clear()
	_parked_cache_dirty = true
	if _mutex != null:
		_mutex.lock()
		_worker_provider = chunk_data_provider
		_mutex.unlock()
	else:
		_worker_provider = chunk_data_provider
	_ensure_shared_prop_meshes()
	if use_threads:
		_start_workers()
	update_player_position(player_pos)
	var spawn_chunk: Vector2i = GeoProjection.enu_to_chunk(player_pos, origin_chunk_offset)
	flush_chunk_sync(spawn_chunk)


func flush_chunk_sync(chunk: Vector2i) -> void:
	_ensure_shared_prop_meshes()
	if _mutex != null:
		_mutex.lock()
		_worker_provider = chunk_data_provider
		_mutex.unlock()
	else:
		_worker_provider = chunk_data_provider
	if _chunks.has(chunk) and int(_chunks[chunk]["state"]) == ChunkState.ACTIVE:
		_flush_global_multimeshes_if_dirty()
		_update_collider_bubble()
		return

	if use_threads and _mutex != null:
		_mutex.lock()
		for i: int in range(_io_queue.size() - 1, -1, -1):
			if (_io_queue[i]["chunk"] as Vector2i) == chunk:
				_io_queue.remove_at(i)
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
	_flush_global_multimeshes_if_dirty()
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


static func _mmi_active_count(mmi: MultiMeshInstance3D) -> int:
	if mmi == null or mmi.multimesh == null:
		return 0
	var mm: MultiMesh = mmi.multimesh
	return mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count


func get_pooled_prop_counts() -> Dictionary:
	return {
		"trees": _mmi_active_count(_global_trees_mmi),
		"palms": _mmi_active_count(_global_palms_mmi),
		"lamps": _mmi_active_count(_global_lamps_mmi),
		"signals": _mmi_active_count(_global_signals_mmi),
		"benches": _mmi_active_count(_global_benches_mmi),
		"cars": _mmi_active_count(_global_cars_mmi),
		"pools": _mmi_active_count(_global_pools_mmi),
		"landmarks": _hero_landmarks.size(),
	}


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
	_ring_dirty = true
	_last_pos_update_v = Vector3(1e9, 0.0, 1e9)
	if not ring1_enabled:
		var keys: Array = _chunks.keys()
		for k: Variant in keys:
			var c: Vector2i = k as Vector2i
			var d: Dictionary = _chunks[c] as Dictionary
			if int(d.get("ring", 0)) == 1:
				_unload_chunk(c)
	_flush_global_multimeshes_if_dirty()


func update_player_position(local_pos: Vector3) -> void:
	var delta: Vector2i = GeoProjection.compute_rebase_delta(local_pos)
	var new_chunk_fast: Vector2i = GeoProjection.enu_to_chunk(local_pos, origin_chunk_offset)
	if delta == Vector2i.ZERO and _chunks.has(new_chunk_fast) and not _ring_dirty and not _collider_bubble_dirty and not _global_props_dirty and not _has_pending_commits and local_pos.distance_squared_to(_last_pos_update_v) < 2.25:
		return

	if material_library == null:
		material_library = MaterialLibrary.new()
	_ensure_shared_prop_meshes()
	if _mutex != null:
		_mutex.lock()
		_worker_provider = chunk_data_provider
		_mutex.unlock()
	else:
		_worker_provider = chunk_data_provider

	var rebased_pos: Vector3 = local_pos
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
		_global_props_dirty = true
		_parked_cache_dirty = true
		_ring_dirty = true
		_collider_bubble_dirty = true
		origin_rebased.emit(origin_chunk_offset)

	_last_player_local_pos = rebased_pos
	_last_pos_update_v = _last_player_local_pos
	_update_horizon_skirt()
	var sort_cell: Vector2i = Vector2i(int(floor(_last_player_local_pos.x / 45.0)), int(floor(_last_player_local_pos.z / 45.0)))
	if sort_cell != _last_prop_sort_cell:
		_last_prop_sort_cell = sort_cell
		_global_props_dirty = true
		_collider_bubble_dirty = true
	var new_chunk: Vector2i = GeoProjection.enu_to_chunk(_last_player_local_pos, origin_chunk_offset)
	var chunk_changed: bool = new_chunk != _player_chunk
	if chunk_changed:
		_player_chunk = new_chunk
		_ring_dirty = true
		_collider_bubble_dirty = true

	if delta != Vector2i.ZERO or chunk_changed or _ring_dirty:
		_ring_dirty = false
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

	_flush_global_multimeshes_if_dirty()
	if _collider_bubble_dirty:
		_collider_bubble_dirty = false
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
		"road_trimesh_faces": PackedVector3Array(),
		"roads": [],
		"tree_transforms": [],
		"lamp_transforms": [],
		"bench_transforms": [],
		"car_transforms": [],
		"pool_transforms": [],
		"heights": PackedFloat32Array(),
		"root_node": null,
		"collider_body": null,
		"colliders_active": false,
		"generation": 0,
	}


static func _apply_built_payload(d: Dictionary, built: Dictionary) -> void:
	d["heights"] = built["heights"]
	d["terrain_arrays"] = built["terrain_arrays"]
	d["road_slabs"] = built["road_slabs"]
	d["road_trimesh_faces"] = built.get("road_trimesh_faces", PackedVector3Array())
	d["roads"] = built.get("roads", [])
	d["building_arrays"] = built["building_arrays"]
	d["impostor_arrays"] = built["impostor_arrays"]
	d["building_colliders"] = built["building_colliders"]
	d["water_entries"] = built.get("water_entries", [])
	d["tree_transforms"] = built.get("tree_transforms", [])
	d["lamp_transforms"] = built.get("lamp_transforms", [])
	d["bench_transforms"] = built.get("bench_transforms", [])
	d["car_transforms"] = built.get("car_transforms", [])
	d["pool_transforms"] = built.get("pool_transforms", [])


func _ensure_chunk_ring(chunk: Vector2i, ring: int) -> void:
	if not _chunks.has(chunk):
		_chunk_generation_counter += 1
		var gen: int = _chunk_generation_counter
		var entry: Dictionary = _empty_chunk_entry(ring)
		entry["generation"] = gen
		_chunks[chunk] = entry
		var item: Dictionary = {"chunk": chunk, "generation": gen}
		_has_pending_commits = true
		if use_threads:
			_mutex.lock()
			_io_queue.append(item)
			_mutex.unlock()
			_io_sem.post()
		else:
			_io_queue.append(item)
		return

	var d: Dictionary = _chunks[chunk]
	var prev_ring: int = int(d["ring"])
	d["ring"] = ring
	var st: int = int(d["state"])
	if prev_ring != ring and (st == ChunkState.ACTIVE or st == ChunkState.IMPOSTOR):
		_apply_ring_visibility(chunk, d)


func _process_sync_queues() -> void:
	while not _io_queue.is_empty():
		var item: Dictionary = _io_queue.pop_front()
		var c: Vector2i = item["chunk"] as Vector2i
		var gen: int = int(item.get("generation", 0))
		if _chunks.has(c) and int(_chunks[c].get("generation", 0)) == gen:
			_chunks[c]["state"] = ChunkState.PARSING
			var data: Dictionary = _load_chunk_data(c)
			_build_queue.append({"chunk": c, "generation": gen, "data": data})

	while not _build_queue.is_empty():
		var item: Dictionary = _build_queue.pop_front()
		var c: Vector2i = item["chunk"] as Vector2i
		var gen: int = int(item.get("generation", 0))
		if _chunks.has(c) and int(_chunks[c].get("generation", 0)) == gen:
			_chunks[c]["state"] = ChunkState.BUILDING
			var built: Dictionary = _build_chunk_geometry_payload(item["data"] as Dictionary)
			_commit_queue.append({"chunk": c, "generation": gen, "built": built})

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
			_has_pending_commits = false
			break

		var c: Vector2i = item["chunk"] as Vector2i
		var gen: int = int(item.get("generation", 0))
		if _chunks.has(c):
			var d: Dictionary = _chunks[c] as Dictionary
			if int(d.get("generation", 0)) == gen and int(d["state"]) != ChunkState.ACTIVE and int(d["state"]) != ChunkState.IMPOSTOR:
				_apply_built_payload(d, item["built"] as Dictionary)
				_commit_chunk(c)
				committed += 1

		if (Time.get_ticks_usec() - start_usec) >= commit_budget_usec:
			break

	if committed > 0:
		_collider_bubble_dirty = true
		_flush_global_multimeshes_if_dirty()
	return committed


func _io_worker_loop() -> void:
	while true:
		_io_sem.wait()
		while true:
			var item: Dictionary = {}
			var shutting_down: bool = false
			_mutex.lock()
			shutting_down = _shutting_down
			if not shutting_down and not _io_queue.is_empty():
				item = _io_queue.pop_front()
			_mutex.unlock()
			if shutting_down:
				return
			if item.is_empty():
				break
			var c: Vector2i = item["chunk"] as Vector2i
			var gen: int = int(item.get("generation", 0))
			var data: Dictionary = _load_chunk_data(c)
			_mutex.lock()
			if not _shutting_down:
				_build_queue.append({"chunk": c, "generation": gen, "data": data})
			_mutex.unlock()
			_build_sem.post()


func _build_worker_loop() -> void:
	while true:
		_build_sem.wait()
		while true:
			var item: Dictionary = {}
			var shutting_down: bool = false
			_mutex.lock()
			shutting_down = _shutting_down
			if not shutting_down and not _build_queue.is_empty():
				item = _build_queue.pop_front()
			_mutex.unlock()
			if shutting_down:
				return
			if item.is_empty():
				break
			var c: Vector2i = item["chunk"] as Vector2i
			var gen: int = int(item.get("generation", 0))
			var built: Dictionary = _build_chunk_geometry_payload(item["data"] as Dictionary)
			_mutex.lock()
			if not _shutting_down:
				_commit_queue.append({"chunk": c, "generation": gen, "built": built})
				_has_pending_commits = true
			_mutex.unlock()


func _load_chunk_data(chunk: Vector2i) -> Dictionary:
	var data: Dictionary = {}
	var provider: Callable = _worker_provider
	if _mutex != null:
		_mutex.lock()
		provider = _worker_provider
		_mutex.unlock()
	if provider.is_valid():
		data = provider.call(chunk) as Dictionary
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

	var parks: Array = data.get("parks", []) as Array
	var water_polys: Array = data.get("water_polys", []) as Array

	var terrain_res: Dictionary = TerrainMeshBuilder.build_chunk_terrain_buffers(
		heights, roads, Vector3.ZERO, GeoProjection.CHUNK_SIZE_M, buildings, parks, water_polys
	)
	var terrain_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(terrain_res.get("mesh_buffers", {}), false)
	var road_slabs: Array = terrain_res.get("road_slabs", [])
	var road_trimesh_faces: PackedVector3Array = terrain_res.get("road_trimesh_faces", PackedVector3Array()) as PackedVector3Array

	var bldg_res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers(
		buildings, heights, Vector3.ZERO, GeoProjection.CHUNK_SIZE_M, weekday, minute_of_day, is_holiday
	)
	var building_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(bldg_res.get("mesh_buffers", {}), true)
	var bldg_imp: Dictionary = bldg_res.get("impostor_buffers", {})
	var terr_imp: Dictionary = terrain_res.get("impostor_buffers", {})
	var merged_verts: PackedVector3Array = (bldg_imp.get("verts", PackedVector3Array()) as PackedVector3Array).duplicate()
	var merged_normals: PackedVector3Array = (bldg_imp.get("normals", PackedVector3Array()) as PackedVector3Array).duplicate()
	var merged_uvs: PackedVector2Array = (bldg_imp.get("uvs", PackedVector2Array()) as PackedVector2Array).duplicate()
	var merged_uv2s: PackedVector2Array = (bldg_imp.get("uv2s", PackedVector2Array()) as PackedVector2Array).duplicate()
	var merged_colors: PackedColorArray = (bldg_imp.get("colors", PackedColorArray()) as PackedColorArray).duplicate()
	var merged_indices: PackedInt32Array = (bldg_imp.get("indices", PackedInt32Array()) as PackedInt32Array).duplicate()
	if merged_uv2s.size() < merged_verts.size():
		var old_sz: int = merged_uv2s.size()
		merged_uv2s.resize(merged_verts.size())
		for i: int in range(old_sz, merged_verts.size()):
			merged_uv2s[i] = Vector2.ZERO

	var t_verts: PackedVector3Array = terr_imp.get("verts", PackedVector3Array()) as PackedVector3Array
	if not t_verts.is_empty():
		var v_offset: int = merged_verts.size()
		merged_verts.append_array(t_verts)
		merged_normals.append_array(terr_imp.get("normals", PackedVector3Array()) as PackedVector3Array)
		merged_uvs.append_array(terr_imp.get("uvs", PackedVector2Array()) as PackedVector2Array)
		merged_colors.append_array(terr_imp.get("colors", PackedColorArray()) as PackedColorArray)
		var t_uv2s: PackedVector2Array = PackedVector2Array()
		t_uv2s.resize(t_verts.size())
		t_uv2s.fill(Vector2(3.5, 0.0))
		merged_uv2s.append_array(t_uv2s)
		var t_indices: PackedInt32Array = terr_imp.get("indices", PackedInt32Array()) as PackedInt32Array
		var idx_start: int = merged_indices.size()
		merged_indices.resize(idx_start + t_indices.size())
		for i: int in range(t_indices.size()):
			merged_indices[idx_start + i] = t_indices[i] + v_offset

	var merged_imp: Dictionary = {
		"verts": merged_verts,
		"normals": merged_normals,
		"uvs": merged_uvs,
		"uv2s": merged_uv2s,
		"colors": merged_colors,
		"indices": merged_indices,
	}
	var impostor_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(merged_imp, true)

	var bldg_cols: Array = bldg_res.get("colliders", [])
	var water_entries: Array[Dictionary] = TerrainMeshBuilder._collect_poly_entries(water_polys)
	var props: Dictionary = _sample_street_props(roads, bldg_cols, heights, water_entries)

	return {
		"heights": heights,
		"terrain_arrays": terrain_arrays,
		"road_slabs": road_slabs,
		"road_trimesh_faces": road_trimesh_faces,
		"roads": roads,
		"water_entries": water_entries,
		"building_arrays": building_arrays,
		"impostor_arrays": impostor_arrays,
		"building_colliders": bldg_cols,
		"tree_transforms": props["trees"],
		"lamp_transforms": props["lamps"],
		"bench_transforms": props["benches"],
		"car_transforms": props["cars"],
		"pool_transforms": props["pools"],
	}


static func _sample_street_props(roads: Array[Dictionary], bldg_cols: Array, heights: PackedFloat32Array, water_entries: Array[Dictionary] = []) -> Dictionary:
	var tree_xforms: Array[Transform3D] = []
	var lamp_xforms: Array[Transform3D] = []
	var bench_xforms: Array[Transform3D] = []
	var car_xforms: Array[Transform3D] = []
	var pool_xforms: Array[Transform3D] = []
	if roads.is_empty():
		return {
			"trees": tree_xforms,
			"lamps": lamp_xforms,
			"benches": bench_xforms,
			"cars": car_xforms,
			"pools": pool_xforms,
		}

	for r_idx: int in range(roads.size()):
		var r: Dictionary = roads[r_idx]
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array())) as PackedVector2Array
		if pts.size() < 2:
			continue
		var width_m: float = maxf(float(r.get("width_m", 6.4)), 2.0)
		var half_w: float = width_m * 0.5
		var rclass: String = String(r.get("road_class", r.get("highway", "residential"))).to_lower()
		var can_park: bool = width_m >= 5.6 and rclass in ["residential", "tertiary", "secondary", "primary", "unclassified", "service"]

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
			var d: float = 18.0
			var toggle: int = 0
			while d < seg_len - 10.0:
				var along: Vector2 = p0 + dir * d
				var side_sign: float = 1.0 if (toggle % 2 == 0) else -1.0

				# Street lamp seated cleanly on outer sidewalk clear of junctions & buildings
				if lamp_xforms.size() < 12:
					var lp: Vector2 = along + perp * side_sign * (half_w + 0.95)
					if lp.x > 4.0 and lp.x < 196.0 and lp.y > 4.0 and lp.y < 196.0 and not _near_building(lp, bldg_cols, 1.4) and not _near_other_road(lp, roads, r_idx, half_w + 2.8) and not _near_any_road(lp, roads, half_w + 0.5) and not _prop_site_blocked(lp, heights, water_entries):
						var ly: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, lp.x, lp.y, Vector3.ZERO) + TerrainMeshBuilder.SIDEWALK_Y_OFFSET_M - 0.01
						var inward_yaw: float = yaw + (PI if side_sign > 0.0 else 0.0)
						var l_basis: Basis = Basis(Vector3.UP, inward_yaw)
						var l_xf: Transform3D = Transform3D(l_basis, Vector3(lp.x, ly, lp.y))
						lamp_xforms.append(l_xf)
						var pool_y: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, lp.x, lp.y, Vector3.ZERO) + TerrainMeshBuilder.SIDEWALK_Y_OFFSET_M + 0.02
						pool_xforms.append(Transform3D(Basis.IDENTITY, Vector3(lp.x, pool_y, lp.y)))

				# Boulevard tree set back past sidewalk
				if tree_xforms.size() < 12 and (toggle % 2 == 1 or seg_len > 36.0):
					var tp: Vector2 = along - perp * side_sign * (half_w + 2.65)
					if tp.x > 6.0 and tp.x < 194.0 and tp.y > 6.0 and tp.y < 194.0 and not _near_building(tp, bldg_cols, 2.2) and not _near_any_road(tp, roads, half_w + 1.45) and not _prop_site_blocked(tp, heights, water_entries):
						var ty: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, tp.x, tp.y, Vector3.ZERO) - 0.02
						var sc: float = 0.88 + float((int(tp.x * 7.0 + tp.y * 13.0) % 4)) * 0.10
						var t_basis: Basis = Basis(Vector3.UP, float(toggle) * 1.15).scaled(Vector3(sc, sc, sc))
						tree_xforms.append(Transform3D(t_basis, Vector3(tp.x, ty, tp.y)))

				# Street bench tucked neatly on sidewalk facing toward roadway (+Z forward -> -perp * side_sign)
				if bench_xforms.size() < 8 and (toggle % 2 == 0) and (d + 8.0) < (seg_len - 10.0):
					var bp: Vector2 = (p0 + dir * (d + 8.0)) + perp * side_sign * (half_w + 1.18)
					if bp.x > 5.0 and bp.x < 195.0 and bp.y > 5.0 and bp.y < 195.0 and not _near_building(bp, bldg_cols, 1.1) and not _near_other_road(bp, roads, r_idx, half_w + 3.0) and not _near_any_road(bp, roads, half_w + 0.55) and not _prop_site_blocked(bp, heights, water_entries):
						var by: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, bp.x, bp.y, Vector3.ZERO) + TerrainMeshBuilder.SIDEWALK_Y_OFFSET_M - 0.005
						var face_street: Vector2 = -perp * side_sign
						var b_yaw: float = atan2(face_street.x, face_street.y)
						bench_xforms.append(Transform3D(Basis(Vector3.UP, b_yaw), Vector3(bp.x, by, bp.y)))

				# Parked sedan along street curb shoulder clear of crosswalks & intersections
				if can_park and car_xforms.size() < 4 and seg_len >= 24.0:
					var car_d: float = clampf(d + 5.5, 11.0, seg_len - 11.0)
					var cp: Vector2 = (p0 + dir * car_d) + perp * side_sign * (half_w - 1.28)
					if cp.x > 6.0 and cp.x < 194.0 and cp.y > 6.0 and cp.y < 194.0 and not _near_building(cp, bldg_cols, 1.6) and not _near_other_road(cp, roads, r_idx, half_w + 4.8) and not _prop_site_blocked(cp, heights, water_entries):
						var cy: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, cp.x, cp.y, Vector3.ZERO) + TerrainMeshBuilder.ROAD_Y_OFFSET_M - 0.005
						var c_yaw: float = yaw + (0.0 if side_sign > 0.0 else PI)
						car_xforms.append(Transform3D(Basis(Vector3.UP, c_yaw), Vector3(cp.x, cy, cp.y)))

				toggle += 1
				d += 30.0

	return {
		"trees": tree_xforms,
		"lamps": lamp_xforms,
		"benches": bench_xforms,
		"cars": car_xforms,
		"pools": pool_xforms,
	}


static func _prop_site_blocked(pt: Vector2, heights: PackedFloat32Array, water_entries: Array[Dictionary]) -> bool:
	if not water_entries.is_empty() and TerrainMeshBuilder._point_in_poly_entries(pt, water_entries):
		return true
	var h_l: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, pt.x - 1.5, pt.y, Vector3.ZERO)
	var h_r: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, pt.x + 1.5, pt.y, Vector3.ZERO)
	var h_d: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, pt.x, pt.y - 1.5, Vector3.ZERO)
	var h_u: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, pt.x, pt.y + 1.5, Vector3.ZERO)
	return maxf(absf(h_r - h_l), absf(h_u - h_d)) > 1.1


static func _near_building(pt: Vector2, bldg_cols: Array, margin: float) -> bool:
	for c_v: Variant in bldg_cols:
		var d: Dictionary = c_v as Dictionary
		var center: Vector3 = d.get("center", Vector3.ZERO) as Vector3
		var sz: Vector3 = d.get("size", Vector3.ZERO) as Vector3
		var yaw: float = float(d.get("yaw", 0.0))
		var rel: Vector2 = (pt - Vector2(center.x, center.z)).rotated(-yaw)
		if absf(rel.x) < sz.x * 0.5 + margin and absf(rel.y) < sz.z * 0.5 + margin:
			return true
	return false


static func _near_any_road(pt: Vector2, roads: Array[Dictionary], min_clearance: float) -> bool:
	return _near_other_road(pt, roads, -1, min_clearance)


static func _near_other_road(pt: Vector2, roads: Array[Dictionary], skip_idx: int, min_clearance: float) -> bool:
	for r_idx: int in range(roads.size()):
		if r_idx == skip_idx:
			continue
		var r: Dictionary = roads[r_idx]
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
		t_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		t_inst.visibility_range_end = 265.0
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
		b_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _prop_shadows_enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		b_inst.visibility_range_end = 265.0
		if material_library != null and material_library.building_mat != null:
			b_inst.material_override = material_library.building_mat
		root.add_child(b_inst)
		d["building_mesh_inst"] = b_inst

	var imp_arrays: Array = d["impostor_arrays"] as Array
	if not imp_arrays.is_empty():
		var i_mesh: ArrayMesh = ArrayMesh.new()
		i_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, imp_arrays)
		var i_inst: MeshInstance3D = MeshInstance3D.new()
		i_inst.name = "Impostor"
		i_inst.mesh = i_mesh
		i_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		i_inst.visibility_range_end = 380.0
		if material_library != null and material_library.impostor_mat != null:
			i_inst.material_override = material_library.impostor_mat
		root.add_child(i_inst)
		d["impostor_mesh_inst"] = i_inst

	_apply_ring_visibility(chunk, d)
	d["terrain_arrays"] = []
	d["building_arrays"] = []
	d["impostor_arrays"] = []


func _apply_ring_visibility(_chunk: Vector2i, d: Dictionary) -> void:
	var ring: int = int(d["ring"])
	var t_inst: MeshInstance3D = d.get("terrain_mesh_inst", null) as MeshInstance3D
	var b_inst: MeshInstance3D = d.get("building_mesh_inst", null) as MeshInstance3D
	var i_inst: MeshInstance3D = d.get("impostor_mesh_inst", null) as MeshInstance3D

	if ring == 0:
		d["state"] = ChunkState.ACTIVE
		if t_inst != null:
			t_inst.visible = true
		if b_inst != null:
			b_inst.visible = true
		if i_inst != null:
			i_inst.visible = false
	else:
		d["state"] = ChunkState.IMPOSTOR
		if t_inst != null:
			t_inst.visible = false
		if b_inst != null:
			b_inst.visible = false
		if i_inst != null:
			i_inst.visible = true
		_set_chunk_colliders_active(d, false)

	_global_props_dirty = true
	_parked_cache_dirty = true


func _flush_global_multimeshes_if_dirty() -> void:
	if not _global_props_dirty:
		return
	_global_props_dirty = false
	_ensure_shared_prop_meshes()

	var all_trees: Array[Transform3D] = []
	var all_palms: Array[Transform3D] = []
	var all_lamps: Array[Transform3D] = []
	var all_signals: Array[Transform3D] = []
	var all_benches: Array[Transform3D] = []
	var all_cars: Array[Transform3D] = []
	var all_car_colors: Array[Color] = []
	var all_pools: Array[Transform3D] = []

	for k: Variant in _chunks.keys():
		var c: Vector2i = k as Vector2i
		var d: Dictionary = _chunks[c] as Dictionary
		if int(d["state"]) != ChunkState.ACTIVE:
			continue
		var c_origin: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
		for xf: Variant in (d.get("tree_transforms", []) as Array):
			var t: Transform3D = xf as Transform3D
			var world_t: Transform3D = Transform3D(t.basis, c_origin + t.origin)
			if (int(round(t.origin.x + t.origin.z)) & 1) == 0:
				all_palms.append(world_t)
			else:
				all_trees.append(world_t)
		for xf: Variant in (d.get("lamp_transforms", []) as Array):
			var t: Transform3D = xf as Transform3D
			all_lamps.append(Transform3D(t.basis, c_origin + t.origin))
		for xf: Variant in (d.get("signal_transforms", []) as Array):
			var t: Transform3D = xf as Transform3D
			all_signals.append(Transform3D(t.basis, c_origin + t.origin))
		for xf: Variant in (d.get("bench_transforms", []) as Array):
			var t: Transform3D = xf as Transform3D
			all_benches.append(Transform3D(t.basis, c_origin + t.origin))
		for xf: Variant in (d.get("car_transforms", []) as Array):
			var t: Transform3D = xf as Transform3D
			all_cars.append(Transform3D(t.basis, c_origin + t.origin))
			all_car_colors.append(get_car_color_for_world_pos(c, t.origin))
		for xf: Variant in (d.get("pool_transforms", []) as Array):
			var t: Transform3D = xf as Transform3D
			all_pools.append(Transform3D(t.basis, c_origin + t.origin))

	all_trees = _cap_nearest_transforms(all_trees, _last_player_local_pos, MAX_GLOBAL_TREES)
	all_palms = _cap_nearest_transforms(all_palms, _last_player_local_pos, MAX_GLOBAL_PALMS)
	all_lamps = _cap_nearest_transforms(all_lamps, _last_player_local_pos, MAX_GLOBAL_LAMPS)
	all_signals = _cap_nearest_transforms(all_signals, _last_player_local_pos, MAX_GLOBAL_SIGNALS)
	all_benches = _cap_nearest_transforms(all_benches, _last_player_local_pos, MAX_GLOBAL_BENCHES)
	_cached_parked_positions.clear()
	var car_positions: Array[Vector3] = []
	for car_xf: Transform3D in all_cars:
		car_positions.append(car_xf.origin)
	_cached_parked_positions = car_positions
	_parked_cache_dirty = false
	var capped_cars: Dictionary = _cap_nearest_cars(all_cars, all_car_colors, _last_player_local_pos, MAX_GLOBAL_CARS)
	all_pools = _cap_nearest_transforms(all_pools, _last_player_local_pos, MAX_GLOBAL_POOLS)

	_last_lamp_xforms = all_lamps
	_populate_mmi(_global_trees_mmi, _tree_mesh, all_trees)
	_populate_mmi(_global_palms_mmi, _palm_mesh, all_palms)
	_populate_mmi(_global_lamps_mmi, _lamp_mesh, all_lamps)
	_populate_mmi(_global_signals_mmi, _signal_mesh, all_signals)
	_populate_mmi(_global_benches_mmi, _bench_mesh, all_benches)
	_populate_cars_mmi(_global_cars_mmi, _car_mesh, capped_cars["xforms"] as Array[Transform3D], capped_cars["colors"] as Array[Color])
	_populate_mmi(_global_pools_mmi, _pool_mesh, all_pools)
	_update_omni_pool(all_lamps)
	_update_hero_landmarks()


func _clear_global_multimeshes() -> void:
	_cached_parked_positions.clear()
	_parked_cache_dirty = true
	for mmi: MultiMeshInstance3D in [_global_trees_mmi, _global_palms_mmi, _global_lamps_mmi, _global_signals_mmi, _global_benches_mmi, _global_cars_mmi, _global_pools_mmi]:
		if mmi != null and mmi.multimesh != null:
			mmi.multimesh.visible_instance_count = 0
			mmi.visible = false


static func _populate_mmi(mmi: MultiMeshInstance3D, mesh_ref: ArrayMesh, xforms: Array[Transform3D]) -> void:
	if mmi == null or mesh_ref == null:
		return
	var mm: MultiMesh = mmi.multimesh
	if mm == null:
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = false
		mm.mesh = mesh_ref
		mmi.multimesh = mm
	if xforms.is_empty():
		mm.visible_instance_count = 0
		mmi.visible = false
		return
	mmi.visible = true
	if mm.instance_count < xforms.size():
		mm.instance_count = xforms.size()
	mm.visible_instance_count = xforms.size()
	for idx: int in range(xforms.size()):
		mm.set_instance_transform(idx, xforms[idx])


static func get_car_color_for_world_pos(world_chunk: Vector2i, local_pos: Vector3) -> Color:
	var hx: int = world_chunk.x * 73856093
	var hy: int = world_chunk.y * 19349663
	var lx: int = int(roundf(local_pos.x * 2.0)) * 83492791
	var lz: int = int(roundf(local_pos.z * 2.0)) * 2971215073
	var h: int = absi(hx ^ hy ^ lx ^ lz)
	return CAR_PALETTE[h % CAR_PALETTE.size()]


static func _cap_nearest_cars(xforms: Array[Transform3D], colors: Array[Color], origin_pos: Vector3, max_count: int) -> Dictionary:
	if xforms.size() <= max_count:
		return {"xforms": xforms, "colors": colors}
	var paired: Array[Dictionary] = []
	paired.resize(xforms.size())
	for i: int in range(xforms.size()):
		var d_sq: float = xforms[i].origin.distance_squared_to(origin_pos)
		paired[i] = {"d": d_sq, "xf": xforms[i], "col": colors[i]}
	paired.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["d"]) < float(b["d"])
	)
	var out_xf: Array[Transform3D] = []
	var out_col: Array[Color] = []
	out_xf.resize(max_count)
	out_col.resize(max_count)
	for i: int in range(max_count):
		out_xf[i] = paired[i]["xf"] as Transform3D
		out_col[i] = paired[i]["col"] as Color
	return {"xforms": out_xf, "colors": out_col}


static func _populate_cars_mmi(mmi: MultiMeshInstance3D, mesh_ref: ArrayMesh, xforms: Array[Transform3D], colors: Array[Color]) -> void:
	if mmi == null or mesh_ref == null:
		return
	var mm: MultiMesh = mmi.multimesh
	if mm == null:
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh_ref
		mmi.multimesh = mm
	if xforms.is_empty():
		mm.visible_instance_count = 0
		mmi.visible = false
		return
	mmi.visible = true
	if mm.instance_count < xforms.size():
		mm.instance_count = xforms.size()
	mm.visible_instance_count = xforms.size()
	for idx: int in range(xforms.size()):
		mm.set_instance_transform(idx, xforms[idx])
		mm.set_instance_color(idx, colors[idx])


func set_night_factor(nf: float) -> void:
	var clamped_nf: float = clampf(nf, 0.0, 1.0)
	var was_active: bool = _night_factor > 0.05
	var now_active: bool = clamped_nf > 0.05
	if absf(clamped_nf - _night_factor) < 0.005 and was_active == now_active and _last_omni_night_factor >= 0.0:
		return
	_night_factor = clamped_nf
	if _lamp_glow_mat != null:
		_lamp_glow_mat.emission_energy_multiplier = lerpf(0.0, 2.8, clampf(_night_factor * 2.2, 0.0, 1.0))
	if _last_omni_night_factor < 0.0 or (_last_omni_night_factor <= 0.05) != (_night_factor <= 0.05):
		_update_omni_pool(_last_lamp_xforms)
	else:
		_last_omni_night_factor = _night_factor
		if _night_factor > 0.05:
			var energy: float = lerpf(1.2, 3.0, clampf(_night_factor * 1.6, 0.0, 1.0))
			for l: OmniLight3D in _omni_pool:
				if is_instance_valid(l) and l.visible:
					l.light_energy = energy


func set_omni_lights_enabled(enabled: bool) -> void:
	if _omni_lights_enabled == enabled:
		return
	_omni_lights_enabled = enabled
	_update_omni_pool(_last_lamp_xforms)


func _update_omni_pool(lamp_xforms: Array[Transform3D]) -> void:
	_last_omni_night_factor = _night_factor
	if not _omni_lights_enabled or _night_factor <= 0.05:
		for l: OmniLight3D in _omni_pool:
			if is_instance_valid(l):
				l.visible = false
		return
	var nearest: Array[Transform3D] = _cap_nearest_transforms(lamp_xforms, _last_player_local_pos, MAX_LAMP_LIGHTS)
	var needed: int = nearest.size()
	while _omni_pool.size() < needed:
		var light: OmniLight3D = OmniLight3D.new()
		light.name = "LampOmni_%d" % _omni_pool.size()
		light.shadow_enabled = false
		light.omni_range = 15.0
		light.omni_attenuation = 1.4
		light.light_color = Color(1.0, 0.81, 0.52)
		add_child(light)
		_omni_pool.append(light)
	for i: int in range(_omni_pool.size()):
		var l: OmniLight3D = _omni_pool[i]
		if not is_instance_valid(l):
			continue
		if i < needed:
			l.position = nearest[i].origin + Vector3(0.0, 4.1, 0.0)
			l.light_energy = lerpf(1.2, 3.0, clampf(_night_factor * 1.6, 0.0, 1.0))
			l.visible = true
		else:
			l.visible = false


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
		var dist_sq: float = center_xz.distance_squared_to(player_xz)
		var should_enable: bool = dist_sq <= max_dist_sq
		var allow_road_trimesh: bool = dist_sq <= (92.0 * 92.0)
		_set_chunk_colliders_active(d, should_enable, allow_road_trimesh)


func _set_chunk_colliders_active(d: Dictionary, enable: bool, allow_road_trimesh: bool = true) -> void:
	var currently_active: bool = bool(d.get("colliders_active", false))
	if currently_active == enable and (not enable or bool(d.get("has_road_trimesh", false)) == allow_road_trimesh):
		return
	var root: Node3D = d.get("root_node", null) as Node3D
	if root == null:
		return

	if not enable or currently_active:
		var old_body: StaticBody3D = d.get("collider_body", null) as StaticBody3D
		if old_body != null:
			root.remove_child(old_body)
			old_body.free()
		d["collider_body"] = null
		d["colliders_active"] = false
		d["has_road_trimesh"] = false
		if not enable:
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

	if allow_road_trimesh:
		var road_tris: PackedVector3Array = d.get("road_trimesh_faces", PackedVector3Array()) as PackedVector3Array
		var r_slabs: Array = d.get("road_slabs", []) as Array
		if not road_tris.is_empty() and road_tris.size() >= 3 and road_tris.size() % 3 == 0:
			var road_shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
			road_shape.backface_collision = false
			road_shape.set_faces(road_tris)
			var road_cs: CollisionShape3D = CollisionShape3D.new()
			road_cs.shape = road_shape
			body.add_child(road_cs)
		elif not r_slabs.is_empty():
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
	d["has_road_trimesh"] = allow_road_trimesh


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
	_ring_dirty = true
	_global_props_dirty = true
	_parked_cache_dirty = true


func _ensure_shared_prop_meshes() -> void:
	if _prop_mat == null:
		_prop_mat = StandardMaterial3D.new()
		_prop_mat.vertex_color_use_as_albedo = true
		_prop_mat.roughness = 0.74
		_prop_mat.metallic = 0.08

	if _car_mat == null:
		_car_mat = StandardMaterial3D.new()
		_car_mat.vertex_color_use_as_albedo = true
		_car_mat.roughness = 0.28
		_car_mat.metallic = 0.32

	if _lamp_glow_mat == null:
		_lamp_glow_mat = StandardMaterial3D.new()
		_lamp_glow_mat.vertex_color_use_as_albedo = true
		_lamp_glow_mat.roughness = 0.24
		_lamp_glow_mat.emission_enabled = true
		_lamp_glow_mat.emission = Color(1.0, 0.84, 0.56)
		_lamp_glow_mat.emission_energy_multiplier = lerpf(0.0, 2.5, _night_factor)

	if _tree_mesh == null:
		_tree_mesh = _bake_cc0_scene_to_mesh(CC0_TREE_PATH, 6.2, PackedStringArray(["collider"]), true, PackedStringArray(), null)
		_using_cc0_tree_mesh = (_tree_mesh != null)
		if _tree_mesh == null:
			var st_t: SurfaceTool = SurfaceTool.new()
			st_t.begin(Mesh.PRIMITIVE_TRIANGLES)
			var bark: Color = Color(0.36, 0.26, 0.19, 1.0)
			var leaf_lo: Color = Color(0.22, 0.36, 0.20, 1.0)
			var leaf_mid: Color = Color(0.27, 0.44, 0.24, 1.0)
			var leaf_hi: Color = Color(0.34, 0.51, 0.29, 1.0)
			_st_append_box(st_t, Vector3(0.0, 1.25, 0.0), Vector3(0.30, 2.5, 0.30), bark)
			_st_append_octa(st_t, Vector3(-0.22, 2.65, 0.15), Vector3(1.45, 1.15, 1.40), leaf_lo)
			_st_append_octa(st_t, Vector3(0.35, 3.15, -0.25), Vector3(1.30, 1.15, 1.30), leaf_mid)
			_st_append_octa(st_t, Vector3(0.0, 4.05, 0.05), Vector3(1.10, 1.05, 1.10), leaf_hi)
			_tree_mesh = st_t.commit()

	if _lamp_mesh == null:
		_using_cc0_lamp_mesh = false
		var st_l: SurfaceTool = SurfaceTool.new()
		st_l.begin(Mesh.PRIMITIVE_TRIANGLES)
		st_l.set_material(_prop_mat)
		var pole_col: Color = Color(0.18, 0.20, 0.23, 1.0)
		_st_append_box(st_l, Vector3(0.0, 0.22, 0.0), Vector3(0.24, 0.44, 0.24), pole_col)
		_st_append_box(st_l, Vector3(0.0, 2.25, 0.0), Vector3(0.10, 4.10, 0.10), pole_col)
		_st_append_box(st_l, Vector3(0.22, 4.35, 0.0), Vector3(0.52, 0.08, 0.09), pole_col)
		_st_append_box(st_l, Vector3(0.56, 4.44, 0.0), Vector3(0.32, 0.07, 0.22), pole_col)
		_st_append_box(st_l, Vector3(0.58, 4.52, 0.0), Vector3(0.36, 0.06, 0.26), Color(0.12, 0.14, 0.17, 1.0))
		_lamp_mesh = st_l.commit()

		var st_b_lamp: SurfaceTool = SurfaceTool.new()
		st_b_lamp.begin(Mesh.PRIMITIVE_TRIANGLES)
		st_b_lamp.set_material(_lamp_glow_mat)
		_st_append_box(st_b_lamp, Vector3(0.58, 4.36, 0.0), Vector3(0.26, 0.10, 0.18), Color(1.0, 0.90, 0.65, 1.0))
		_lamp_mesh = st_b_lamp.commit(_lamp_mesh)

	if _bench_mesh == null:
		_bench_mesh = _bake_cc0_scene_to_mesh(CC0_BENCH_PATH, 0.88, PackedStringArray(["collider"]), true, PackedStringArray(), null)
		_using_cc0_bench_mesh = (_bench_mesh != null)
		if _bench_mesh == null:
			var st_b: SurfaceTool = SurfaceTool.new()
			st_b.begin(Mesh.PRIMITIVE_TRIANGLES)
			st_b.set_material(_prop_mat)
			var iron_col: Color = Color(0.18, 0.20, 0.22, 1.0)
			var wood_col: Color = Color(0.54, 0.36, 0.23, 1.0)
			_st_append_box(st_b, Vector3(-0.66, 0.22, 0.0), Vector3(0.08, 0.44, 0.46), iron_col)
			_st_append_box(st_b, Vector3(0.66, 0.22, 0.0), Vector3(0.08, 0.44, 0.46), iron_col)
			_st_append_box(st_b, Vector3(0.0, 0.46, 0.0), Vector3(1.56, 0.07, 0.50), wood_col)
			_st_append_box(st_b, Vector3(0.0, 0.72, -0.21), Vector3(1.56, 0.42, 0.08), wood_col)
			_bench_mesh = st_b.commit()

	if _car_mesh == null:
		_car_mesh = VehicleMeshFactory.build_static_merged_vehicle(VehicleMeshFactory.VehicleType.SEDAN, Color.WHITE)
		if _car_mesh == null:
			var st_c: SurfaceTool = SurfaceTool.new()
			st_c.begin(Mesh.PRIMITIVE_TRIANGLES)
			st_c.set_material(_car_mat)
			var body_col: Color = Color(0.95, 0.95, 0.95, 1.0)
			var glass_col: Color = Color(0.16, 0.20, 0.26, 1.0)
			var tire_col: Color = Color(0.12, 0.13, 0.14, 1.0)
			_st_append_box(st_c, Vector3(0.0, 0.48, 0.0), Vector3(1.76, 0.56, 4.15), body_col)
			_st_append_box(st_c, Vector3(0.0, 0.98, -0.15), Vector3(1.52, 0.48, 2.15), body_col)
			_st_append_box(st_c, Vector3(0.0, 0.97, -0.15), Vector3(1.54, 0.36, 1.95), glass_col)
			for wx: float in [-0.82, 0.82]:
				for wz: float in [-1.25, 1.25]:
					_st_append_box(st_c, Vector3(wx, 0.28, wz), Vector3(0.22, 0.56, 0.56), tire_col)
			_car_mesh = st_c.commit()

	if _palm_mesh == null:
		var st_palm: SurfaceTool = SurfaceTool.new()
		st_palm.begin(Mesh.PRIMITIVE_TRIANGLES)
		st_palm.set_material(_prop_mat)
		var palm_bark: Color = Color(0.42, 0.31, 0.21, 1.0)
		var palm_leaf: Color = Color(0.18, 0.38, 0.16, 1.0)
		_st_append_box(st_palm, Vector3(0.0, 1.15, 0.0), Vector3(0.26, 2.30, 0.26), palm_bark)
		_st_append_box(st_palm, Vector3(0.0, 3.30, 0.0), Vector3(0.18, 2.10, 0.18), palm_bark)
		for i: int in range(6):
			var ang: float = float(i) * (TAU / 6.0)
			var dir: Vector3 = Vector3(cos(ang), 0.0, sin(ang))
			var side: Vector3 = Vector3(-dir.z, 0.0, dir.x) * 0.26
			var p0: Vector3 = Vector3(0.0, 4.35, 0.0)
			var p1: Vector3 = dir * 1.05 + Vector3(0.0, 4.72, 0.0)
			var p2: Vector3 = dir * 2.05 + Vector3(0.0, 4.18, 0.0)
			var n0: Vector3 = (dir * 0.2 + Vector3.UP).normalized()
			st_palm.set_color(palm_leaf)
			st_palm.set_normal(n0)
			st_palm.add_vertex(p0 - side * 0.5)
			st_palm.add_vertex(p1 - side)
			st_palm.add_vertex(p1 + side)
			st_palm.add_vertex(p0 - side * 0.5)
			st_palm.add_vertex(p1 + side)
			st_palm.add_vertex(p0 + side * 0.5)
			st_palm.add_vertex(p1 - side)
			st_palm.add_vertex(p2)
			st_palm.add_vertex(p1 + side)
			st_palm.set_normal(-n0)
			st_palm.add_vertex(p0 - side * 0.5)
			st_palm.add_vertex(p1 + side)
			st_palm.add_vertex(p1 - side)
			st_palm.add_vertex(p1 - side)
			st_palm.add_vertex(p1 + side)
			st_palm.add_vertex(p2)
		_palm_mesh = st_palm.commit()

	if _signal_mesh == null:
		var st_sig: SurfaceTool = SurfaceTool.new()
		st_sig.begin(Mesh.PRIMITIVE_TRIANGLES)
		st_sig.set_material(_prop_mat)
		var pole_c: Color = Color(0.20, 0.22, 0.25, 1.0)
		_st_append_box(st_sig, Vector3(0.0, 1.9, 0.0), Vector3(0.14, 3.8, 0.14), pole_c)
		_st_append_box(st_sig, Vector3(0.55, 3.6, 0.0), Vector3(1.1, 0.12, 0.12), pole_c)
		_st_append_box(st_sig, Vector3(0.95, 3.3, 0.0), Vector3(0.28, 0.68, 0.22), Color(0.12, 0.12, 0.14, 1.0))
		_st_append_box(st_sig, Vector3(0.95, 3.50, 0.12), Vector3(0.14, 0.14, 0.04), Color(0.95, 0.22, 0.18, 1.0))
		_st_append_box(st_sig, Vector3(0.95, 3.30, 0.12), Vector3(0.14, 0.14, 0.04), Color(0.95, 0.78, 0.18, 1.0))
		_st_append_box(st_sig, Vector3(0.95, 3.10, 0.12), Vector3(0.14, 0.14, 0.04), Color(0.20, 0.88, 0.36, 1.0))
		_signal_mesh = st_sig.commit()

	if _pool_mesh == null:
		var st_p: SurfaceTool = SurfaceTool.new()
		st_p.begin(Mesh.PRIMITIVE_TRIANGLES)
		var hs: float = 2.8
		var p0: Vector3 = Vector3(-hs, 0.0, -hs)
		var p1: Vector3 = Vector3(hs, 0.0, -hs)
		var p2: Vector3 = Vector3(hs, 0.0, hs)
		var p3: Vector3 = Vector3(-hs, 0.0, hs)
		st_p.set_normal(Vector3.UP)
		st_p.set_uv(Vector2(0.0, 0.0)); st_p.add_vertex(p0)
		st_p.set_uv(Vector2(1.0, 0.0)); st_p.add_vertex(p1)
		st_p.set_uv(Vector2(1.0, 1.0)); st_p.add_vertex(p2)
		st_p.set_uv(Vector2(0.0, 0.0)); st_p.add_vertex(p0)
		st_p.set_uv(Vector2(1.0, 1.0)); st_p.add_vertex(p2)
		st_p.set_uv(Vector2(0.0, 1.0)); st_p.add_vertex(p3)
		_pool_mesh = st_p.commit()

	var fallback_tree_mat: Material = null if _using_cc0_tree_mesh else (material_library.tree_sway_mat if material_library != null else null)
	var fallback_bench_mat: Material = null if _using_cc0_bench_mesh else _prop_mat

	if _global_trees_mmi == null:
		_global_trees_mmi = _create_global_mmi("GlobalTrees", _tree_mesh, fallback_tree_mat, false, _prop_shadows_enabled, MAX_GLOBAL_TREES)
		_global_trees_mmi.visibility_range_end = 175.0
	if _global_palms_mmi == null:
		_global_palms_mmi = _create_global_mmi("GlobalPalmTrees", _palm_mesh, _prop_mat, false, _prop_shadows_enabled, MAX_GLOBAL_PALMS)
		_global_palms_mmi.visibility_range_end = 175.0
	if _global_lamps_mmi == null:
		_global_lamps_mmi = _create_global_mmi("GlobalStreetLamps", _lamp_mesh, null, false, _prop_shadows_enabled, MAX_GLOBAL_LAMPS)
		_global_lamps_mmi.visibility_range_end = 175.0
	if _global_signals_mmi == null:
		_global_signals_mmi = _create_global_mmi("GlobalStreetSignals", _signal_mesh, _prop_mat, false, _prop_shadows_enabled, MAX_GLOBAL_SIGNALS)
		_global_signals_mmi.visibility_range_end = 175.0
	if _global_benches_mmi == null:
		_global_benches_mmi = _create_global_mmi("GlobalStreetFurniture", _bench_mesh, fallback_bench_mat, false, _prop_shadows_enabled, MAX_GLOBAL_BENCHES)
		_global_benches_mmi.visibility_range_end = 175.0
	if _global_cars_mmi == null:
		_global_cars_mmi = _create_global_mmi("GlobalParkedCars", _car_mesh, _car_mat, true, _prop_shadows_enabled, MAX_GLOBAL_CARS)
	if _global_pools_mmi == null:
		_global_pools_mmi = _create_global_mmi("GlobalLampPools", _pool_mesh, material_library.lamp_pool_mat if material_library != null else null, false, false, MAX_GLOBAL_POOLS)
	_ensure_hero_landmarks()


func set_prop_shadows_enabled(enabled: bool) -> void:
	_prop_shadows_enabled = enabled
	var mode: GeometryInstance3D.ShadowCastingSetting = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for mmi: MultiMeshInstance3D in [_global_trees_mmi, _global_palms_mmi, _global_lamps_mmi, _global_signals_mmi, _global_benches_mmi, _global_cars_mmi]:
		if mmi != null:
			mmi.cast_shadow = mode
	for d: Dictionary in _chunks.values():
		var b_inst: MeshInstance3D = d.get("building_mesh_inst", null) as MeshInstance3D
		if b_inst != null:
			b_inst.cast_shadow = mode


func _create_global_mmi(node_name: String, mesh_ref: ArrayMesh, mat_ref: Material, use_colors: bool, casts_shadow: bool, max_instances: int = 0) -> MultiMeshInstance3D:
	var existing: MultiMeshInstance3D = get_node_or_null(node_name) as MultiMeshInstance3D
	if existing != null:
		return existing
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = use_colors
	mm.mesh = mesh_ref
	if max_instances > 0:
		mm.instance_count = max_instances
		mm.visible_instance_count = 0
	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	if mat_ref != null:
		mmi.material_override = mat_ref
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visible = false
	add_child(mmi)
	return mmi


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
	var bot: Vector3 = center + Vector3(0.0, -rad.y * 0.78, 0.0)
	var hi_ring: Array[Vector3] = []
	var lo_ring: Array[Vector3] = []
	var segs: int = 8
	for i: int in range(segs):
		var ang: float = (float(i) / float(segs)) * TAU
		var ca: float = cos(ang)
		var sa: float = sin(ang)
		hi_ring.append(center + Vector3(ca * rad.x * 0.72, rad.y * 0.36, sa * rad.z * 0.72))
		lo_ring.append(center + Vector3(ca * rad.x, -rad.y * 0.18, sa * rad.z))
	for i: int in range(segs):
		var j: int = (i + 1) % segs
		_st_tri(st, hi_ring[i], hi_ring[j], top, col)
		_st_quad(st, lo_ring[i], lo_ring[j], hi_ring[j], hi_ring[i], Vector3(hi_ring[i].x - center.x, 0.0, hi_ring[i].z - center.z).normalized(), col)
		_st_tri(st, lo_ring[j], lo_ring[i], bot, col)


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


static func _cap_nearest_transforms(xforms: Array[Transform3D], origin_pos: Vector3, max_count: int) -> Array[Transform3D]:
	if xforms.size() <= max_count:
		return xforms
	var scored: Array[Dictionary] = []
	scored.resize(xforms.size())
	for i: int in range(xforms.size()):
		var xf: Transform3D = xforms[i]
		var dx: float = xf.origin.x - origin_pos.x
		var dz: float = xf.origin.z - origin_pos.z
		scored[i] = {"d2": dx * dx + dz * dz, "xf": xf}
	scored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d2"]) < float(b["d2"]))
	var out: Array[Transform3D] = []
	out.resize(max_count)
	for i: int in range(max_count):
		out[i] = scored[i]["xf"] as Transform3D
	return out


static func _bake_cc0_scene_to_mesh(
	path: String,
	target_height_m: float,
	skip_tokens: PackedStringArray,
	keep_textures: bool,
	tintable_tokens: PackedStringArray,
	base_mat_fallback: Material
) -> ArrayMesh:
	if not ResourceLoader.exists(path):
		return null
	var packed: PackedScene = load(path) as PackedScene
	if packed == null:
		return null
	var root_inst: Node = packed.instantiate()
	if root_inst == null:
		return null

	var entries: Array[Dictionary] = []
	_collect_scene_meshes(root_inst, Transform3D.IDENTITY, skip_tokens, entries)
	if entries.is_empty():
		root_inst.free()
		return null

	var min_v: Vector3 = Vector3(1e9, 1e9, 1e9)
	var max_v: Vector3 = Vector3(-1e9, -1e9, -1e9)
	var has_verts: bool = false
	for e: Dictionary in entries:
		var m: Mesh = e["mesh"] as Mesh
		var xf: Transform3D = e["xf"] as Transform3D
		for s_i: int in range(m.get_surface_count()):
			var arrs: Array = m.surface_get_arrays(s_i)
			var verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array
			for v: Vector3 in verts:
				var tv: Vector3 = xf * v
				min_v.x = minf(min_v.x, tv.x); min_v.y = minf(min_v.y, tv.y); min_v.z = minf(min_v.z, tv.z)
				max_v.x = maxf(max_v.x, tv.x); max_v.y = maxf(max_v.y, tv.y); max_v.z = maxf(max_v.z, tv.z)
				has_verts = true

	if not has_verts:
		root_inst.free()
		return null

	var cur_h: float = maxf(0.05, max_v.y - min_v.y)
	var sc: float = target_height_m / cur_h
	var cx: float = (min_v.x + max_v.x) * 0.5
	var cz: float = (min_v.z + max_v.z) * 0.5
	var norm_xf: Transform3D = Transform3D(Basis.IDENTITY.scaled(Vector3(sc, sc, sc)), Vector3(-cx * sc, -min_v.y * sc, -cz * sc))

	var out_mesh: ArrayMesh = ArrayMesh.new()
	if keep_textures:
		var by_mat: Dictionary = {}
		var mat_order: Array[String] = []
		for e: Dictionary in entries:
			var m: Mesh = e["mesh"] as Mesh
			var total_xf: Transform3D = norm_xf * (e["xf"] as Transform3D)
			var n_basis: Basis = total_xf.basis.inverse().transposed()
			for s_i: int in range(m.get_surface_count()):
				var mat: Material = m.surface_get_material(s_i)
				var mat_key: String = mat.resource_name if mat != null and not mat.resource_name.is_empty() else "mat_%d" % s_i
				if not by_mat.has(mat_key):
					var st: SurfaceTool = SurfaceTool.new()
					st.begin(Mesh.PRIMITIVE_TRIANGLES)
					var cloned_mat: Material = _sanitize_prop_material(mat, mat_key)
					if cloned_mat != null:
						st.set_material(cloned_mat)
					by_mat[mat_key] = st
					mat_order.append(mat_key)
				_append_surface_to_st(by_mat[mat_key] as SurfaceTool, m, s_i, total_xf, n_basis, Color.WHITE, false)
		for k: String in mat_order:
			(by_mat[k] as SurfaceTool).commit(out_mesh)
	else:
		var st_all: SurfaceTool = SurfaceTool.new()
		st_all.begin(Mesh.PRIMITIVE_TRIANGLES)
		if base_mat_fallback != null:
			st_all.set_material(base_mat_fallback)
		for e: Dictionary in entries:
			var m: Mesh = e["mesh"] as Mesh
			var total_xf: Transform3D = norm_xf * (e["xf"] as Transform3D)
			var n_basis: Basis = total_xf.basis.inverse().transposed()
			for s_i: int in range(m.get_surface_count()):
				var mat: Material = m.surface_get_material(s_i)
				var col: Color = _resolve_baked_prop_color(mat, tintable_tokens)
				_append_surface_to_st(st_all, m, s_i, total_xf, n_basis, col, true)
		st_all.commit(out_mesh)

	root_inst.free()
	if out_mesh.get_surface_count() == 0:
		return null
	return out_mesh


static func _collect_scene_meshes(node: Node, cur_xf: Transform3D, skip_tokens: PackedStringArray, out: Array[Dictionary]) -> void:
	var low_name: String = node.name.to_lower()
	for tok: String in skip_tokens:
		if low_name.contains(tok):
			return
	var next_xf: Transform3D = cur_xf
	if node is Node3D:
		next_xf = cur_xf * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null:
			out.append({"mesh": mi.mesh, "xf": next_xf})
	for ch: Node in node.get_children():
		_collect_scene_meshes(ch, next_xf, skip_tokens, out)


static func _sanitize_prop_material(mat: Material, mat_key: String) -> Material:
	if not (mat is BaseMaterial3D):
		return mat
	var bmat: BaseMaterial3D = (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
	var low: String = mat_key.to_lower()
	bmat.vertex_color_use_as_albedo = true
	if low.contains("iron"):
		bmat.metallic = 0.42
		bmat.roughness = 0.56
	else:
		bmat.metallic = 0.0
		bmat.roughness = maxf(bmat.roughness, 0.78)
	bmat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	bmat.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	if low.contains("leaf") or low.contains("leaves"):
		bmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		bmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		bmat.alpha_scissor_threshold = 0.36
		bmat.roughness = 0.84
	return bmat


static func _resolve_baked_prop_color(mat: Material, tintable_tokens: PackedStringArray) -> Color:
	var low: String = mat.resource_name.to_lower() if mat != null else ""
	for tok: String in tintable_tokens:
		if low.contains(tok):
			return Color(0.95, 0.95, 0.95, 1.0)
	if low.contains("light") or low.contains("farol") or low == "luz":
		return Color(0.98, 0.91, 0.66, 1.0)
	if low.contains("lanterna"):
		return Color(0.82, 0.14, 0.12, 1.0)
	if low.contains("glass") or low.contains("vidro"):
		return Color(0.16, 0.21, 0.27, 1.0)
	if low.contains("cromo"):
		return Color(0.74, 0.76, 0.80, 1.0)
	if low.contains("preto") or low.contains("caixa") or low.contains("secundaria") or low.contains("roda"):
		return Color(0.15, 0.16, 0.18, 1.0)
	if low.contains("green"):
		return Color(0.17, 0.23, 0.19, 1.0)
	if mat is BaseMaterial3D:
		var ac: Color = (mat as BaseMaterial3D).albedo_color
		return Color(ac.r, ac.g, ac.b, 1.0)
	return Color(0.75, 0.75, 0.75, 1.0)


static func _append_surface_to_st(
	st: SurfaceTool,
	mesh: Mesh,
	surf_idx: int,
	xf: Transform3D,
	n_basis: Basis,
	override_col: Color,
	force_col: bool
) -> void:
	var arrs: Array = mesh.surface_get_arrays(surf_idx)
	var verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array
	if verts.is_empty():
		return
	var norms: PackedVector3Array = arrs[Mesh.ARRAY_NORMAL] if arrs[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
	var uvs: PackedVector2Array = arrs[Mesh.ARRAY_TEX_UV] if arrs[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var cols: PackedColorArray = arrs[Mesh.ARRAY_COLOR] if arrs[Mesh.ARRAY_COLOR] != null else PackedColorArray()
	var idxs: PackedInt32Array = arrs[Mesh.ARRAY_INDEX] if arrs[Mesh.ARRAY_INDEX] != null else PackedInt32Array()

	if not idxs.is_empty():
		for idx_i: int in idxs:
			_emit_transformed_vertex(st, verts, norms, uvs, cols, idx_i, xf, n_basis, override_col, force_col)
	else:
		for idx_i: int in range(verts.size()):
			_emit_transformed_vertex(st, verts, norms, uvs, cols, idx_i, xf, n_basis, override_col, force_col)


static func _emit_transformed_vertex(
	st: SurfaceTool,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	uvs: PackedVector2Array,
	cols: PackedColorArray,
	i: int,
	xf: Transform3D,
	n_basis: Basis,
	override_col: Color,
	force_col: bool
) -> void:
	if i < norms.size():
		st.set_normal((n_basis * norms[i]).normalized())
	else:
		st.set_normal(Vector3.UP)
	if not force_col and i < uvs.size():
		st.set_uv(uvs[i])
	if force_col:
		st.set_color(override_col)
	elif i < cols.size():
		st.set_color(cols[i])
	else:
		st.set_color(Color.WHITE)
	st.add_vertex(xf * verts[i])


static func _bake_cc0_lamp_mesh(path: String, target_height_m: float, pole_mat: Material, glow_mat: Material) -> ArrayMesh:
	if not ResourceLoader.exists(path):
		return null
	var packed: PackedScene = load(path) as PackedScene
	if packed == null:
		return null
	var root_inst: Node = packed.instantiate()
	if root_inst == null:
		return null

	var entries: Array[Dictionary] = []
	_collect_scene_meshes(root_inst, Transform3D.IDENTITY, PackedStringArray(["collider"]), entries)
	if entries.is_empty():
		root_inst.free()
		return null

	var min_v: Vector3 = Vector3(1e9, 1e9, 1e9)
	var max_v: Vector3 = Vector3(-1e9, -1e9, -1e9)
	var has_verts: bool = false
	for e: Dictionary in entries:
		var m: Mesh = e["mesh"] as Mesh
		var xf: Transform3D = e["xf"] as Transform3D
		for s_i: int in range(m.get_surface_count()):
			var arrs: Array = m.surface_get_arrays(s_i)
			var verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX] as PackedVector3Array
			for v: Vector3 in verts:
				var tv: Vector3 = xf * v
				min_v.x = minf(min_v.x, tv.x); min_v.y = minf(min_v.y, tv.y); min_v.z = minf(min_v.z, tv.z)
				max_v.x = maxf(max_v.x, tv.x); max_v.y = maxf(max_v.y, tv.y); max_v.z = maxf(max_v.z, tv.z)
				has_verts = true
	if not has_verts:
		root_inst.free()
		return null

	var cur_h: float = maxf(0.05, max_v.y - min_v.y)
	var sc: float = target_height_m / cur_h
	var cx: float = (min_v.x + max_v.x) * 0.5
	var cz: float = (min_v.z + max_v.z) * 0.5
	var norm_xf: Transform3D = Transform3D(Basis.IDENTITY.scaled(Vector3(sc, sc, sc)), Vector3(-cx * sc, -min_v.y * sc, -cz * sc))

	var st_pole: SurfaceTool = SurfaceTool.new()
	st_pole.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_pole.set_material(pole_mat)

	var st_glow: SurfaceTool = SurfaceTool.new()
	st_glow.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_glow.set_material(glow_mat)
	var has_glow: bool = false

	for e: Dictionary in entries:
		var m: Mesh = e["mesh"] as Mesh
		var total_xf: Transform3D = norm_xf * (e["xf"] as Transform3D)
		var n_basis: Basis = total_xf.basis.inverse().transposed()
		for s_i: int in range(m.get_surface_count()):
			var mat: Material = m.surface_get_material(s_i)
			var low: String = mat.resource_name.to_lower() if mat != null else ""
			var col: Color = _resolve_baked_prop_color(mat, PackedStringArray())
			if low.contains("light") or low.contains("glass"):
				has_glow = true
				_append_surface_to_st(st_glow, m, s_i, total_xf, n_basis, col, true)
			else:
				_append_surface_to_st(st_pole, m, s_i, total_xf, n_basis, col, true)

	root_inst.free()
	var out_mesh: ArrayMesh = st_pole.commit()
	if has_glow:
		st_glow.commit(out_mesh)
	return out_mesh


func invalidate_chunks(chunks: Array) -> void:
	for c_v: Variant in chunks:
		var c: Vector2i = c_v as Vector2i
		if _chunks.has(c):
			var ring: int = int(_chunks[c].get("ring", 0))
			_unload_chunk(c)
			_ensure_chunk_ring(c, ring)
			_ring_dirty = true
			_global_props_dirty = true
			_collider_bubble_dirty = true


func get_player_chunk() -> Vector2i:
	return _player_chunk


func _ensure_hero_landmarks() -> void:
	if not _hero_landmarks.is_empty():
		return
	var specs: Array[Dictionary] = [
		{"name": "HeroLandmark_Taskopru", "lat": 36.9862, "lon": 35.3350, "kind": 0},
		{"name": "HeroLandmark_SabanciCamii", "lat": 36.9914, "lon": 35.3340, "kind": 1},
		{"name": "HeroLandmark_BuyukSaat", "lat": 36.9852, "lon": 35.3249, "kind": 2},
	]
	for spec: Dictionary in specs:
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_material(_prop_mat)
		var kind: int = int(spec["kind"])
		if kind == 0:
			var stone: Color = Color(0.76, 0.69, 0.56, 1.0)
			_st_append_box(st, Vector3(0.0, 2.8, 0.0), Vector3(110.0, 1.8, 9.0), stone)
			for px: float in [-44.0, -22.0, 0.0, 22.0, 44.0]:
				_st_append_box(st, Vector3(px, 1.0, 0.0), Vector3(5.0, 4.0, 9.4), stone)
				_st_append_box(st, Vector3(px, -1.75, 0.0), Vector3(5.0, 3.5, 9.4), stone)
		elif kind == 1:
			var marble: Color = Color(0.88, 0.86, 0.82, 1.0)
			var dome: Color = Color(0.62, 0.66, 0.70, 1.0)
			var radial_segments: int = 10
			_st_append_box(st, Vector3(0.0, 7.0, 0.0), Vector3(44.0, 14.0, 44.0), marble)
			_st_append_box(st, Vector3(0.0, -1.75, 0.0), Vector3(44.0, 3.5, 44.0), marble)
			var dome_base_y: float = 14.0
			var dome_r: float = 12.5
			var dome_h: float = 11.0
			var dome_top: Vector3 = Vector3(0.0, dome_base_y + dome_h, 0.0)
			for s: int in range(radial_segments):
				var a0: float = float(s) * TAU / float(radial_segments)
				var a1: float = float(s + 1) * TAU / float(radial_segments)
				var v0: Vector3 = Vector3(cos(a0) * dome_r, dome_base_y, sin(a0) * dome_r)
				var v1: Vector3 = Vector3(cos(a1) * dome_r, dome_base_y, sin(a1) * dome_r)
				var n_d: Vector3 = ((v0 + v1) * 0.5 - Vector3(0.0, dome_base_y, 0.0) + Vector3(0.0, dome_r * 0.6, 0.0)).normalized()
				st.set_color(dome)
				st.set_normal(n_d)
				st.add_vertex(v0)
				st.add_vertex(v1)
				st.add_vertex(dome_top)
			for mx: float in [-23.0, 23.0]:
				for mz: float in [-23.0, 23.0]:
					_st_append_box(st, Vector3(mx, 22.0, mz), Vector3(2.8, 44.0, 2.8), marble)
					var spire_base_y: float = 44.0
					var spire_r: float = 1.65
					var spire_top: Vector3 = Vector3(mx, 49.0, mz)
					for s: int in range(radial_segments):
						var a0: float = float(s) * TAU / float(radial_segments)
						var a1: float = float(s + 1) * TAU / float(radial_segments)
						var v0: Vector3 = Vector3(mx + cos(a0) * spire_r, spire_base_y, mz + sin(a0) * spire_r)
						var v1: Vector3 = Vector3(mx + cos(a1) * spire_r, spire_base_y, mz + sin(a1) * spire_r)
						var n_s: Vector3 = Vector3(cos((a0 + a1) * 0.5), 0.45, sin((a0 + a1) * 0.5)).normalized()
						st.set_color(dome)
						st.set_normal(n_s)
						st.add_vertex(v0)
						st.add_vertex(v1)
						st.add_vertex(spire_top)
		else:
			var brick: Color = Color(0.66, 0.45, 0.34, 1.0)
			var clock_c: Color = Color(0.92, 0.90, 0.82, 1.0)
			_st_append_box(st, Vector3(0.0, 16.0, 0.0), Vector3(4.8, 32.0, 4.8), brick)
			_st_append_box(st, Vector3(0.0, -1.75, 0.0), Vector3(4.8, 3.5, 4.8), brick)
			_st_append_box(st, Vector3(0.0, 28.0, 2.45), Vector3(2.4, 2.4, 0.2), clock_c)
			_st_append_box(st, Vector3(0.0, 28.0, -2.45), Vector3(2.4, 2.4, 0.2), clock_c)
			_st_append_octa(st, Vector3(0.0, 34.5, 0.0), Vector3(3.0, 4.0, 3.0), Color(0.28, 0.30, 0.34, 1.0))
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.name = str(spec["name"])
		mi.mesh = st.commit()
		mi.visible = false
		add_child(mi)
		_hero_landmarks.append(mi)
		_hero_landmark_anchors.append(Vector2(float(spec["lat"]), float(spec["lon"])))


func _update_hero_landmarks() -> void:
	if _hero_landmarks.is_empty():
		return
	var anchor_lat: float = 36.9914
	var anchor_lon: float = 35.3308
	var m_per_lat: float = 111132.92
	var m_per_lon: float = 111319.49 * cos(deg_to_rad(anchor_lat))
	var off_x: float = float(origin_chunk_offset.x) * GeoProjection.CHUNK_SIZE_M
	var off_z: float = float(origin_chunk_offset.y) * GeoProjection.CHUNK_SIZE_M
	var max_dist_sq: float = 750.0 * 750.0
	for i: int in range(_hero_landmarks.size()):
		var mi: MeshInstance3D = _hero_landmarks[i]
		if mi == null or not is_instance_valid(mi):
			continue
		var ll: Vector2 = _hero_landmark_anchors[i]
		var wx: float = (ll.y - anchor_lon) * m_per_lon + 100.0 - off_x
		var wz: float = -(ll.x - anchor_lat) * m_per_lat + 100.0 - off_z
		var pos_xz: Vector3 = Vector3(wx, 0.0, wz)
		var lm_chunk: Vector2i = GeoProjection.enu_to_chunk(pos_xz, origin_chunk_offset)
		if not _chunks.has(lm_chunk):
			mi.visible = false
			continue
		var wy: float = get_chunk_height_at(pos_xz)
		mi.position = Vector3(wx, wy, wz)
		var dx: float = wx - _last_player_local_pos.x
		var dz: float = wz - _last_player_local_pos.z
		mi.visible = (dx * dx + dz * dz) <= max_dist_sq


func get_car_mesh_and_mat() -> Dictionary:
	_ensure_shared_prop_meshes()
	return {"mesh": _car_mesh, "mat": _car_mat}


func get_active_road_segments_near(local_pos: Vector3, max_dist_m: float = 240.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var max_dist_sq: float = max_dist_m * max_dist_m
	for c_v: Variant in _chunks.keys():
		var c: Vector2i = c_v as Vector2i
		var d: Dictionary = _chunks[c]
		if int(d.get("state", ChunkState.UNLOADED)) != ChunkState.ACTIVE:
			continue
		if int(d.get("ring", 1)) != 0:
			continue
		var roads: Array = d.get("roads", []) as Array
		if roads.is_empty():
			continue
		var heights: PackedFloat32Array = d.get("heights", PackedFloat32Array()) as PackedFloat32Array
		var c_origin: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
		for r_v: Variant in roads:
			if not (r_v is Dictionary):
				continue
			var r: Dictionary = r_v as Dictionary
			var r_class: String = str(r.get("road_class", r.get("highway", ""))).to_lower()
			if r_class == "footway" or r_class == "path" or r_class == "steps" or r_class == "cycleway":
				continue
			var pts: PackedVector2Array = r.get("points_enu", PackedVector2Array()) as PackedVector2Array
			if pts.size() < 2:
				continue
			var half_w: float = maxf(1.5, float(r.get("width_m", 6.0)) * 0.5)
			for i: int in range(pts.size() - 1):
				var a2: Vector2 = pts[i]
				var b2: Vector2 = pts[i + 1]
				var ay: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, a2.x, a2.y, Vector3.ZERO) + TerrainMeshBuilder.ROAD_Y_OFFSET_M
				var by: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, b2.x, b2.y, Vector3.ZERO) + TerrainMeshBuilder.ROAD_Y_OFFSET_M
				var p0: Vector3 = c_origin + Vector3(a2.x, ay, a2.y)
				var p1: Vector3 = c_origin + Vector3(b2.x, by, b2.y)
				var dx0: float = p0.x - local_pos.x
				var dz0: float = p0.z - local_pos.z
				var dx1: float = p1.x - local_pos.x
				var dz1: float = p1.z - local_pos.z
				if (dx0 * dx0 + dz0 * dz0) <= max_dist_sq or (dx1 * dx1 + dz1 * dz1) <= max_dist_sq:
					out.append({"p0": p0, "p1": p1, "half_w": half_w})
	return out


func get_nearest_bench_transform(local_pos: Vector3, max_dist_m: float = 3.2) -> Dictionary:
	var best_dist: float = max_dist_m
	var best_xf: Transform3D = Transform3D.IDENTITY
	var found: bool = false
	for c_v: Variant in _chunks.keys():
		var c: Vector2i = c_v as Vector2i
		var d: Dictionary = _chunks[c]
		if int(d.get("state", ChunkState.UNLOADED)) != ChunkState.ACTIVE:
			continue
		var benches: Array = d.get("bench_transforms", []) as Array
		if benches.is_empty():
			continue
		var c_origin: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
		for xf_v: Variant in benches:
			if not (xf_v is Transform3D):
				continue
			var xf: Transform3D = xf_v as Transform3D
			xf.origin += c_origin
			var dist: float = Vector2(xf.origin.x - local_pos.x, xf.origin.z - local_pos.z).length()
			if dist < best_dist:
				best_dist = dist
				best_xf = xf
				found = true
	return {"found": found, "xform": best_xf, "dist_m": best_dist}


func get_nearest_parked_car(local_pos: Vector3, max_dist_m: float = 5.5) -> Dictionary:
	var best_dist: float = max_dist_m
	var best_xf: Transform3D = Transform3D.IDENTITY
	var best_chunk: Vector2i = Vector2i.ZERO
	var best_idx: int = -1
	var best_color: Color = Color.WHITE
	var found: bool = false
	for c_v: Variant in _chunks.keys():
		var c: Vector2i = c_v as Vector2i
		var d: Dictionary = _chunks[c]
		if int(d.get("state", ChunkState.UNLOADED)) != ChunkState.ACTIVE:
			continue
		var cars: Array = d.get("car_transforms", []) as Array
		if cars.is_empty():
			continue
		var c_origin: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
		for i: int in range(cars.size()):
			var xf_v: Variant = cars[i]
			if not (xf_v is Transform3D):
				continue
			var rel_xf: Transform3D = xf_v as Transform3D
			var world_pos: Vector3 = c_origin + rel_xf.origin
			var dist: float = Vector2(world_pos.x - local_pos.x, world_pos.z - local_pos.z).length()
			if dist < best_dist:
				best_dist = dist
				best_xf = Transform3D(rel_xf.basis, world_pos)
				best_chunk = c
				best_idx = i
				best_color = get_car_color_for_world_pos(c, rel_xf.origin)
				found = true
	return {
		"found": found,
		"xform": best_xf,
		"chunk": best_chunk,
		"idx": best_idx,
		"color": best_color,
		"dist_m": best_dist,
	}


func remove_parked_car(chunk: Vector2i, idx: int) -> void:
	if not _chunks.has(chunk):
		return
	var d: Dictionary = _chunks[chunk] as Dictionary
	var cars: Array = d.get("car_transforms", []) as Array
	if idx < 0 or idx >= cars.size():
		return
	cars.remove_at(idx)
	d["car_transforms"] = cars
	_global_props_dirty = true
	_parked_cache_dirty = true
	_flush_global_multimeshes_if_dirty()


func get_parked_car_blips_relative(local_pos: Vector3, max_radius_m: float = 105.0) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var max_sq: float = max_radius_m * max_radius_m
	for c_v: Variant in _chunks.keys():
		var c: Vector2i = c_v as Vector2i
		var d: Dictionary = _chunks[c]
		if int(d.get("state", ChunkState.UNLOADED)) != ChunkState.ACTIVE:
			continue
		var cars: Array = d.get("car_transforms", []) as Array
		if cars.is_empty():
			continue
		var c_origin: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
		for xf_v: Variant in cars:
			if not (xf_v is Transform3D):
				continue
			var wp: Vector3 = c_origin + (xf_v as Transform3D).origin
			var rel: Vector2 = Vector2(wp.x - local_pos.x, wp.z - local_pos.z)
			if rel.length_squared() <= max_sq:
				out.append(rel)
	return out


func get_parked_car_positions() -> Array[Vector3]:
	if not _parked_cache_dirty:
		return _cached_parked_positions
	var out: Array[Vector3] = []
	for c_v: Variant in _chunks.keys():
		var c: Vector2i = c_v as Vector2i
		var d: Dictionary = _chunks[c]
		if int(d.get("state", ChunkState.UNLOADED)) != ChunkState.ACTIVE:
			continue
		var cars: Array = d.get("car_transforms", []) as Array
		if cars.is_empty():
			continue
		var c_origin: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
		for xf_v: Variant in cars:
			if xf_v is Transform3D:
				out.append(c_origin + (xf_v as Transform3D).origin)
	_cached_parked_positions = out
	_parked_cache_dirty = false
	return _cached_parked_positions


func _update_horizon_skirt() -> void:
	if _horizon_skirt == null or not is_instance_valid(_horizon_skirt):
		_horizon_skirt = MeshInstance3D.new()
		_horizon_skirt.name = "DistantHorizonSkirt"
		_horizon_skirt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		const SEGMENTS: int = 12
		const R_INNER: float = 420.0
		const R_OUTER: float = 1150.0
		const Y_LEVEL: float = -0.85
		const PLAIN_COLOR: Color = Color(0.76, 0.86, 0.72, 1.0)

		var verts: PackedVector3Array = PackedVector3Array()
		var normals: PackedVector3Array = PackedVector3Array()
		var colors: PackedColorArray = PackedColorArray()
		var uvs: PackedVector2Array = PackedVector2Array()
		var indices: PackedInt32Array = PackedInt32Array()

		verts.resize(SEGMENTS * 2)
		normals.resize(SEGMENTS * 2)
		colors.resize(SEGMENTS * 2)
		uvs.resize(SEGMENTS * 2)
		indices.resize(SEGMENTS * 6)

		for i: int in range(SEGMENTS):
			var a: float = (float(i) / float(SEGMENTS)) * TAU
			var ca: float = cos(a)
			var sa: float = sin(a)
			var base_v: int = i * 2
			verts[base_v] = Vector3(ca * R_INNER, Y_LEVEL, sa * R_INNER)
			verts[base_v + 1] = Vector3(ca * R_OUTER, Y_LEVEL, sa * R_OUTER)
			normals[base_v] = Vector3.UP
			normals[base_v + 1] = Vector3.UP
			colors[base_v] = PLAIN_COLOR
			colors[base_v + 1] = PLAIN_COLOR
			uvs[base_v] = Vector2(0.24, 0.76)
			uvs[base_v + 1] = Vector2(0.24, 0.76)

			var next_v: int = ((i + 1) % SEGMENTS) * 2
			var base_idx: int = i * 6
			indices[base_idx] = base_v
			indices[base_idx + 1] = next_v
			indices[base_idx + 2] = next_v + 1
			indices[base_idx + 3] = base_v
			indices[base_idx + 4] = next_v + 1
			indices[base_idx + 5] = base_v + 1

		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_INDEX] = indices

		var mesh: ArrayMesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_horizon_skirt.mesh = mesh

		if material_library != null and material_library.road_terrain_mat != null:
			_horizon_skirt.material_override = material_library.road_terrain_mat
		else:
			var mat: StandardMaterial3D = StandardMaterial3D.new()
			mat.vertex_color_use_as_albedo = true
			mat.roughness = 0.95
			_horizon_skirt.material_override = mat

		add_child(_horizon_skirt)

	var snap_x: float = roundf(_last_player_local_pos.x / 100.0) * 100.0
	var snap_z: float = roundf(_last_player_local_pos.z / 100.0) * 100.0
	_horizon_skirt.position = Vector3(snap_x, 0.0, snap_z)


func get_surface_type_at(local_pos: Vector3) -> int:
	# Returns PlayerController.SurfaceType enum values (0 = CONCRETE, 1 = GRASS, 2 = WATER).
	var dx: float = local_pos.x - _cached_surface_pos.x
	var dz: float = local_pos.z - _cached_surface_pos.z
	if dx * dx + dz * dz <= 1.44:
		return _cached_surface_type

	var c: Vector2i = GeoProjection.enu_to_chunk(local_pos, origin_chunk_offset)
	if not _chunks.has(c):
		return 0
	var d: Dictionary = _chunks[c]
	if int(d.get("state", ChunkState.UNLOADED)) != ChunkState.ACTIVE:
		return 0

	var c_origin: Vector3 = GeoProjection.chunk_origin_enu(c, origin_chunk_offset)
	var rel: Vector2 = Vector2(local_pos.x - c_origin.x, local_pos.z - c_origin.z)
	var result: int = 1
	var found_road: bool = false

	var roads: Array = d.get("roads", []) as Array
	for r_v: Variant in roads:
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v as Dictionary
		var half_w: float = maxf(1.4, float(r.get("width_m", 6.0)) * 0.5) + 1.5
		var half_w_sq: float = half_w * half_w
		var pts: PackedVector2Array = r.get("points_enu", r.get("points", PackedVector2Array())) as PackedVector2Array
		for i: int in range(pts.size() - 1):
			var p0: Vector2 = pts[i]
			var p1: Vector2 = pts[i + 1]
			var seg: Vector2 = p1 - p0
			var l2: float = seg.length_squared()
			if l2 < 1e-4:
				continue
			var t: float = clampf((rel - p0).dot(seg) / l2, 0.0, 1.0)
			if rel.distance_squared_to(p0 + seg * t) <= half_w_sq:
				result = 0
				found_road = true
				break
		if found_road:
			break

	if not found_road:
		var water_entries: Array = d.get("water_entries", []) as Array
		for w_v: Variant in water_entries:
			if w_v is Dictionary:
				var w_dict: Dictionary = w_v as Dictionary
				var rect: Rect2 = w_dict["rect"] as Rect2
				if rect.has_point(rel):
					var poly: PackedVector2Array = w_dict["poly"] as PackedVector2Array
					if Geometry2D.is_point_in_polygon(rel, poly):
						result = 2
						break

	_cached_surface_pos = local_pos
	_cached_surface_type = result
	return result
