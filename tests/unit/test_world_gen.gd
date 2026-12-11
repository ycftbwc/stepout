extends GdUnitTestSuite


func test_douglas_peucker_and_obb_2d() -> void:
	var circle: PackedVector2Array = PackedVector2Array()
	for i: int in range(40):
		var angle: float = (float(i) / 40.0) * TAU
		circle.append(Vector2(cos(angle) * 20.0, sin(angle) * 20.0))

	var simplified: PackedVector2Array = BuildingMeshBuilder.douglas_peucker(circle, 0.5)
	assert_int(simplified.size()).is_less_equal(24)
	assert_int(simplified.size()).is_greater_equal(4)

	var obb: Dictionary = BuildingMeshBuilder.compute_obb_2d(simplified)
	var half_ext: Vector2 = obb.get("half_extents", Vector2.ZERO) as Vector2
	assert_float(half_ext.x).is_greater(5.0)
	assert_float(half_ext.y).is_greater(5.0)


func test_building_and_terrain_mesh_buffers_from_fixture() -> void:
	var json_text: String = FileAccess.get_file_as_string("res://tests/fixtures/overpass_sample.json")
	assert_bool(json_text.is_empty()).is_false()
	var proj: GeoProjection = GeoProjection.new(48.8566, 2.3522, 0.0)
	var fixture: Dictionary = OverpassClient.parse_overpass_json(json_text, proj)

	var buildings: Array[Dictionary] = []
	for b_v: Variant in (fixture.get("buildings", []) as Array):
		buildings.append(b_v as Dictionary)
	var roads: Array[Dictionary] = []
	for r_v: Variant in (fixture.get("roads", []) as Array):
		roads.append(r_v as Dictionary)

	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(1089)
	heights.fill(0.0)

	var terrain_res: Dictionary = TerrainMeshBuilder.build_chunk_terrain_buffers(heights, roads, Vector3.ZERO, 200.0, buildings)
	var terrain_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(terrain_res.get("mesh_buffers", {}), false)
	assert_int(terrain_arrays.size()).is_equal(Mesh.ARRAY_MAX)
	var t_verts: PackedVector3Array = terrain_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	assert_int(t_verts.size()).is_greater(TerrainMeshBuilder.VISUAL_GRID_RES * TerrainMeshBuilder.VISUAL_GRID_RES)
	assert_int((terrain_res.get("road_slabs", []) as Array).size()).is_equal(0)
	var road_faces: PackedVector3Array = terrain_res.get("road_trimesh_faces", PackedVector3Array()) as PackedVector3Array
	assert_int(road_faces.size()).is_greater(0)
	assert_int(road_faces.size() % 3).is_equal(0)
	for fi: int in range(0, road_faces.size(), 3):
		var cross_up: Vector3 = (road_faces[fi + 2] - road_faces[fi]).cross(road_faces[fi + 1] - road_faces[fi])
		assert_float(cross_up.y).is_greater_equal(0.0)

	var bldg_res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers(buildings, heights, Vector3.ZERO)
	var bldg_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(bldg_res.get("mesh_buffers", {}), true)
	assert_int(bldg_arrays.size()).is_equal(Mesh.ARRAY_MAX)
	var b_verts: PackedVector3Array = bldg_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	assert_int(b_verts.size()).is_greater(0)

	var colliders: Array = bldg_res.get("colliders", []) as Array
	assert_int(colliders.size()).is_equal(6)


func test_chunk_streamer_rings_rebase_and_zero_orphans() -> void:
	var mat_lib: MaterialLibrary = MaterialLibrary.new()
	var streamer: ChunkStreamer = ChunkStreamer.new()
	streamer.use_threads = false
	streamer.material_library = mat_lib
	streamer.commit_budget_usec = 1000000

	var rebased_offsets: Array[Vector2i] = []
	streamer.origin_rebased.connect(func(new_off: Vector2i) -> void:
		rebased_offsets.append(new_off)
	)

	streamer.update_player_position(Vector3(10.0, 0.0, 10.0))
	var prop_counts: Dictionary = streamer.get_pooled_prop_counts()
	assert_int(int(prop_counts.get("trees", -1))).is_greater_equal(0)
	assert_int(streamer.get_active_chunk_count()).is_equal(9)
	assert_int(streamer.get_impostor_chunk_count()).is_equal(16)

	streamer.update_player_position(Vector3(2150.0, 0.0, -2050.0))
	assert_int(rebased_offsets.size()).is_equal(1)
	assert_bool(streamer.origin_chunk_offset != Vector2i.ZERO).is_true()
	assert_int(streamer.get_active_chunk_count()).is_equal(9)
	assert_int(streamer.get_impostor_chunk_count()).is_equal(16)
	assert_int(streamer.get_chunk_state(Vector2i(0, 0))).is_equal(ChunkStreamer.ChunkState.UNLOADED)

	streamer.shutdown()
	streamer.free()


func test_building_hillside_foundation_no_floating_gap() -> void:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(33 * 33)
	for gz: int in range(33):
		for gx: int in range(33):
			# Sloped terrain dropping 4.0m across X (from 10.0m at x=0 to 6.0m at x=200)
			var t: float = float(gx) / 32.0
			heights[gz * 33 + gx] = 10.0 - 4.0 * t

	var bldg: Dictionary = {
		"footprint_enu": PackedVector2Array([
			Vector2(90.0, 90.0),
			Vector2(110.0, 90.0),
			Vector2(110.0, 110.0),
			Vector2(90.0, 110.0),
		]),
		"height_m": 12.0,
		"levels": 4,
	}
	var bldg_res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers([bldg], heights, Vector3.ZERO)
	var bldg_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(bldg_res.get("mesh_buffers", {}), true)
	var verts: PackedVector3Array = bldg_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	assert_int(verts.size()).is_greater(0)

	var min_vert_y: float = INF
	for v: Vector3 in verts:
		min_vert_y = minf(min_vert_y, v.y)

	# Terrain at x=110 (t = 110/200 = 0.55) is 10.0 - 4.0*0.55 = 7.8m
	var min_corner_y: float = 10.0 - 4.0 * (110.0 / 200.0)
	assert_float(min_vert_y).is_less_equal(min_corner_y - 1.0)


func test_concave_l_building_triangulation_and_hollow_courtyard_colliders() -> void:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(1089)
	heights.fill(0.0)

	# Concave L-shaped footprint inside [40..80] x [40..80]
	var l_bldg: Dictionary = {
		"footprint_enu": PackedVector2Array([
			Vector2(40.0, 40.0),
			Vector2(80.0, 40.0),
			Vector2(80.0, 55.0),
			Vector2(55.0, 55.0),
			Vector2(55.0, 80.0),
			Vector2(40.0, 80.0),
		]),
		"height_m": 10.0,
		"levels": 3,
	}
	var l_res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers([l_bldg], heights, Vector3.ZERO)
	var l_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(l_res.get("mesh_buffers", {}), true)
	var l_verts: PackedVector3Array = l_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	assert_int(l_verts.size()).is_greater(0)
	for v: Vector3 in l_verts:
		assert_float(v.x).is_between(38.5, 81.5)
		assert_float(v.z).is_between(38.5, 81.5)

	# Concave 8-vertex U-shaped courtyard building -> perimeter wall colliders (>= 4)
	var cy_bldg: Dictionary = {
		"footprint_enu": PackedVector2Array([
			Vector2(100.0, 100.0),
			Vector2(140.0, 100.0),
			Vector2(140.0, 140.0),
			Vector2(130.0, 140.0),
			Vector2(130.0, 110.0),
			Vector2(110.0, 110.0),
			Vector2(110.0, 140.0),
			Vector2(100.0, 140.0),
		]),
		"height_m": 12.0,
		"levels": 4,
	}
	var cy_res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers([cy_bldg], heights, Vector3.ZERO)
	var cy_colliders: Array = cy_res.get("colliders", []) as Array
	assert_int(cy_colliders.size()).is_greater_equal(4)
	for col_v: Variant in cy_colliders:
		var col: Dictionary = col_v as Dictionary
		var center: Vector3 = col.get("center", Vector3.ZERO) as Vector3
		var sz: Vector3 = col.get("size", Vector3.ZERO) as Vector3
		var yaw: float = float(col.get("yaw", 0.0))
		assert_float(sz.x).is_greater_equal(2.0)
		assert_float(sz.y).is_greater(0.0)
		assert_float(sz.z).is_greater(0.0)
		assert_float(center.x).is_between(99.0, 141.0)
		assert_float(center.z).is_between(99.0, 141.0)
		assert_bool(is_finite(yaw)).is_true()


func test_terrain_exact_polygon_water_not_sunken_at_aabb_corners() -> void:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(1089)
	heights.fill(0.0)

	# Triangle water polygon: (150, 150) is inside AABB [50..150]^2 but outside the triangle
	var water_polys: Array = [{
		"footprint_enu": PackedVector2Array([
			Vector2(50.0, 50.0),
			Vector2(150.0, 50.0),
			Vector2(50.0, 150.0),
		])
	}]
	var terrain_res: Dictionary = TerrainMeshBuilder.build_chunk_terrain_buffers(heights, [], Vector3.ZERO, 200.0, [], [], water_polys)
	var terrain_arrays: Array = TerrainMeshBuilder.buffers_to_surface_arrays(terrain_res.get("mesh_buffers", {}), false)
	var t_verts: PackedVector3Array = terrain_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	assert_int(t_verts.size()).is_greater_equal(TerrainMeshBuilder.VISUAL_GRID_RES * TerrainMeshBuilder.VISUAL_GRID_RES)

	for v: Vector3 in t_verts:
		if v.x > 140.0 and v.z > 140.0:
			assert_float(v.y).is_greater_equal(-0.05)


func test_vehicle_mesh_factory_all_5_types_and_wheel() -> void:
	var wheel: ArrayMesh = VehicleMeshFactory.build_wheel_mesh()
	assert_int(wheel.get_surface_count()).is_greater(0)

	var types: Array[int] = [
		VehicleMeshFactory.VehicleType.SEDAN,
		VehicleMeshFactory.VehicleType.HATCHBACK,
		VehicleMeshFactory.VehicleType.DOLMUS_VAN,
		VehicleMeshFactory.VehicleType.PICKUP,
		VehicleMeshFactory.VehicleType.POLICE,
	]
	for vt: int in types:
		var chassis: ArrayMesh = VehicleMeshFactory.build_chassis_mesh(vt)
		assert_int(chassis.get_surface_count()).is_greater(0)
		var merged: ArrayMesh = VehicleMeshFactory.build_static_merged_vehicle(vt)
		assert_int(merged.get_surface_count()).is_greater(0)


func test_chunk_streamer_palms_signals_landmarks_and_car_mesh_zero_orphans() -> void:
	var mat_lib: MaterialLibrary = MaterialLibrary.new()
	var streamer: ChunkStreamer = ChunkStreamer.new()
	streamer.use_threads = false
	streamer.material_library = mat_lib
	streamer.commit_budget_usec = 1000000

	streamer.update_player_position(Vector3(10.0, 0.0, 10.0))
	var counts: Dictionary = streamer.get_pooled_prop_counts()
	assert_bool(counts.has("palms")).is_true()
	assert_bool(counts.has("signals")).is_true()
	assert_bool(counts.has("landmarks")).is_true()
	assert_int(int(counts.get("palms", -1))).is_greater_equal(0)
	assert_int(int(counts.get("signals", -1))).is_greater_equal(0)
	assert_int(int(counts.get("landmarks", -1))).is_greater_equal(0)

	var car_res: Dictionary = streamer.get_car_mesh_and_mat()
	assert_object(car_res.get("mesh", null)).is_not_null()
	assert_object(car_res.get("mat", null)).is_not_null()

	streamer.shutdown()
	streamer.free()


func test_chunk_streamer_ring1_impostors_keep_terrain_buffers_with_buildings() -> void:
	var mat_lib: MaterialLibrary = MaterialLibrary.new()
	var streamer: ChunkStreamer = ChunkStreamer.new()
	streamer.use_threads = false
	streamer.material_library = mat_lib
	streamer.commit_budget_usec = 1000000

	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(1089)
	heights.fill(0.0)
	var sample_data: Dictionary = {
		"heights": heights,
		"buildings": [{
			"id": 101,
			"height_m": 12.0,
			"footprint_enu": PackedVector2Array([
				Vector2(20.0, 20.0), Vector2(36.0, 20.0), Vector2(36.0, 36.0), Vector2(20.0, 36.0)
			]),
		}],
		"roads": [],
		"parks": [],
		"water_polys": [],
	}
	var built: Dictionary = streamer._build_chunk_geometry_payload(sample_data)
	var imp_arrays: Array = built.get("impostor_arrays", []) as Array
	assert_int(imp_arrays.size()).is_equal(Mesh.ARRAY_MAX)
	var imp_verts: PackedVector3Array = imp_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	# Both building impostor (16 verts) and IMPOSTOR_RES x IMPOSTOR_RES terrain impostor (9 verts) must be preserved
	var expected_min_verts: int = TerrainMeshBuilder.IMPOSTOR_RES * TerrainMeshBuilder.IMPOSTOR_RES + 16
	assert_int(imp_verts.size()).is_greater_equal(expected_min_verts)

	streamer.shutdown()
	streamer.free()


func test_traffic_and_pedestrian_sim_pools_and_zero_orphans() -> void:
	var sim: TrafficAndPedestrianSim = TrafficAndPedestrianSim.new()
	var segs: Array[Dictionary] = [{
		"p0": Vector3(0.0, 0.0, 0.0),
		"p1": Vector3(80.0, 0.0, 0.0),
		"half_w": 3.5,
	}]
	sim.rebuild_paths(segs, Callable())
	sim.step(0.05, Vector3(10.0, 0.0, 10.0))

	assert_int(sim.get_child_count()).is_greater(0)
	sim.shutdown()
	assert_int(sim.get_child_count()).is_equal(0)

	sim.free()


func test_chunk_streamer_prop_shadows_and_cached_parked_positions() -> void:
	var mat_lib: MaterialLibrary = MaterialLibrary.new()
	var streamer: ChunkStreamer = ChunkStreamer.new()
	streamer.use_threads = false
	streamer.material_library = mat_lib
	streamer._ensure_shared_prop_meshes()

	streamer.set_prop_shadows_enabled(false)
	assert_int(streamer._global_trees_mmi.cast_shadow).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	streamer.set_prop_shadows_enabled(true)
	assert_int(streamer._global_trees_mmi.cast_shadow).is_equal(GeometryInstance3D.SHADOW_CASTING_SETTING_ON)

	streamer._chunks[Vector2i.ZERO] = {
		"state": ChunkStreamer.ChunkState.ACTIVE,
		"car_transforms": [Transform3D(Basis.IDENTITY, Vector3(12.0, 0.0, 18.0))],
	}
	var parked: Array[Vector3] = streamer.get_parked_car_positions()
	assert_int(parked.size()).is_equal(1)

	streamer.shutdown()
	streamer.free()


func test_traffic_sim_12_segments_collider_cap_and_zero_orphans() -> void:
	var sim: TrafficAndPedestrianSim = TrafficAndPedestrianSim.new()
	var segs: Array[Dictionary] = []
	for i: int in range(12):
		segs.append({
			"p0": Vector3(float(i) * 25.0, 0.0, 0.0),
			"p1": Vector3(float(i) * 25.0 + 22.0, 0.0, 0.0),
			"half_w": 3.5,
		})
	sim.rebuild_paths(segs, Callable())
	sim.step(0.05, Vector3.ZERO)
	var active_cols: int = 0
	for cs: CollisionShape3D in sim._car_col_shapes:
		if not cs.disabled:
			active_cols += 1
	assert_int(active_cols).is_less_equal(TrafficAndPedestrianSim.MAX_NEAR_CAR_COLLIDERS)
	sim.shutdown()
	assert_int(sim.get_child_count()).is_equal(0)
	sim.free()


func test_building_mosque_mesh_buffers_equal_lengths_and_omits_727030139() -> void:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(1089)
	heights.fill(2.0)

	var mosque_fp: PackedVector2Array = PackedVector2Array([
		Vector2(40.0, 40.0),
		Vector2(64.0, 40.0),
		Vector2(64.0, 64.0),
		Vector2(40.0, 64.0),
	])
	var mosque_bldg: Dictionary = {
		"id": 990001,
		"building": "mosque",
		"name": "Merkez Camii",
		"height_m": 12.0,
		"footprint_enu": mosque_fp,
	}
	var skipped_bldg: Dictionary = {
		"id": 727030139,
		"building": "yes",
		"height_m": 10.0,
		"footprint_enu": PackedVector2Array([
			Vector2(10.0, 10.0),
			Vector2(25.0, 10.0),
			Vector2(25.0, 25.0),
			Vector2(10.0, 25.0),
		]),
	}

	var res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers(
		[mosque_bldg, skipped_bldg], heights, Vector3.ZERO, 200.0
	)
	var mb: Dictionary = res.get("mesh_buffers", {}) as Dictionary
	var verts: PackedVector3Array = mb.get("verts", PackedVector3Array()) as PackedVector3Array
	var normals: PackedVector3Array = mb.get("normals", PackedVector3Array()) as PackedVector3Array
	var uvs: PackedVector2Array = mb.get("uvs", PackedVector2Array()) as PackedVector2Array
	var uv2s: PackedVector2Array = mb.get("uv2s", PackedVector2Array()) as PackedVector2Array
	var colors: PackedColorArray = mb.get("colors", PackedColorArray()) as PackedColorArray
	var indices: PackedInt32Array = mb.get("indices", PackedInt32Array()) as PackedInt32Array

	assert_int(verts.size()).is_greater(0)
	assert_int(normals.size()).is_equal(verts.size())
	assert_int(uvs.size()).is_equal(verts.size())
	assert_int(uv2s.size()).is_equal(verts.size())
	assert_int(colors.size()).is_equal(verts.size())
	assert_int(indices.size()).is_greater(0)
	assert_int(indices.size() % 3).is_equal(0)
	for idx: int in indices:
		assert_int(idx).is_between(0, verts.size() - 1)

	var skip_only_res: Dictionary = BuildingMeshBuilder.build_chunk_buildings_buffers(
		[skipped_bldg], heights, Vector3.ZERO, 200.0
	)
	var skip_mb: Dictionary = skip_only_res.get("mesh_buffers", {}) as Dictionary
	var skip_verts: PackedVector3Array = skip_mb.get("verts", PackedVector3Array()) as PackedVector3Array
	var skip_cols: Array = skip_only_res.get("colliders", []) as Array
	assert_int(skip_verts.size()).is_equal(0)
	assert_int(skip_cols.size()).is_equal(0)


func test_terrain_steep_hillside_excludes_water_and_valid_indices() -> void:
	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(1089)
	for iz: int in range(33):
		for ix: int in range(33):
			# 20m steep hillside ramp across ix = 14..18 (5m per cell -> h_r - h_l = 10m >= 2.8m)
			var h: float = 0.0
			if ix >= 18:
				h = 20.0
			elif ix > 14:
				h = float(ix - 14) * 5.0
			heights[iz * 33 + ix] = h

	var water_polys: Array = [{
		"footprint_enu": PackedVector2Array([
			Vector2(10.0, 10.0),
			Vector2(190.0, 10.0),
			Vector2(190.0, 190.0),
			Vector2(10.0, 190.0),
		])
	}]
	var terrain_res: Dictionary = TerrainMeshBuilder.build_chunk_terrain_buffers(
		heights, [], Vector3.ZERO, 200.0, [], [], water_polys
	)
	var mb: Dictionary = terrain_res.get("mesh_buffers", {}) as Dictionary
	var verts: PackedVector3Array = mb.get("verts", PackedVector3Array()) as PackedVector3Array
	var normals: PackedVector3Array = mb.get("normals", PackedVector3Array()) as PackedVector3Array
	var indices: PackedInt32Array = mb.get("indices", PackedInt32Array()) as PackedInt32Array

	var vis_res: int = TerrainMeshBuilder.VISUAL_GRID_RES
	assert_int(verts.size()).is_greater_equal(vis_res * vis_res)
	assert_int(normals.size()).is_equal(verts.size())
	assert_int(indices.size() % 3).is_equal(0)
	for idx: int in indices:
		assert_int(idx).is_between(0, verts.size() - 1)
	for v: Vector3 in verts:
		assert_bool(is_finite(v.x) and is_finite(v.y) and is_finite(v.z)).is_true()
	for n: Vector3 in normals:
		assert_bool(is_finite(n.x) and is_finite(n.y) and is_finite(n.z)).is_true()

	# Verify steep hillside cells (around x = 87.5..112.5, z = 100.0) are NOT depressed by -0.45m water
	var mid_z: int = vis_res / 2
	for ix_vis: int in [7, 8, 9]:
		var v: Vector3 = verts[mid_z * vis_res + ix_vis]
		var expected_h: float = TerrainMeshBuilder.sample_heightgrid_bilinear(heights, v.x, v.z, Vector3.ZERO, 200.0)
		assert_float(v.y).is_equal_approx(expected_h, 0.05)


func test_traffic_sim_spawns_zero_police_cars_and_zero_orphans() -> void:
	var sim: TrafficAndPedestrianSim = TrafficAndPedestrianSim.new()
	var segs: Array[Dictionary] = []
	for i: int in range(12):
		var z_off: float = float(i) * 15.0
		segs.append({
			"p0": Vector3(0.0, 0.0, z_off),
			"p1": Vector3(40.0, 0.0, z_off),
			"half_w": 3.5,
		})
	sim.rebuild_paths(segs, func(_x: float, _z: float, fallback: float) -> float: return fallback)
	assert_int(sim._car_agents.size()).is_equal(TrafficAndPedestrianSim.MAX_TRAFFIC_CARS)
	assert_bool(sim._type_mms.has(VehicleMeshFactory.VehicleType.POLICE)).is_false()
	for a: Dictionary in sim._car_agents:
		assert_int(int(a.get("vtype", -1))).is_not_equal(VehicleMeshFactory.VehicleType.POLICE)
	sim.shutdown()
	sim.free()


func test_road_navigator_astar_and_fallback_zero_orphans() -> void:
	var nav: RoadNavigator = RoadNavigator.new()
	var segs: Array[Dictionary] = [
		{"pts_world": PackedVector2Array([Vector2(0.0, 0.0), Vector2(50.0, 0.0), Vector2(100.0, 0.0)])},
		{"pts_world": PackedVector2Array([Vector2(100.0, 0.0), Vector2(100.0, 50.0), Vector2(100.0, 100.0)])},
		{"pts_world": PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.0, 100.0), Vector2(100.0, 100.0)])},
		{"pts_world": PackedVector2Array([Vector2(5000.0, 5000.0), Vector2(5050.0, 5000.0)])},
	]
	nav.build_from_segments(segs)
	assert_bool(nav.is_ready()).is_true()

	var route: Dictionary = nav.find_route_pack_world(Vector2(2.0, 2.0), Vector2(98.0, 98.0))
	assert_bool(bool(route.get("found", false))).is_true()
	assert_float(float(route.get("distance_m", 0.0))).is_greater(0.0)
	var pts: PackedVector2Array = route.get("pack_world_pts", PackedVector2Array())
	assert_int(pts.size()).is_greater_equal(3)

	var fallback: Dictionary = nav.find_route_pack_world(Vector2(2.0, 2.0), Vector2(5025.0, 5000.0))
	assert_bool(bool(fallback.get("found", true))).is_false()
	var fb_pts: PackedVector2Array = fallback.get("pack_world_pts", PackedVector2Array())
	assert_int(fb_pts.size()).is_equal(2)


func test_chunk_streamer_omni_toggle_and_parked_cache_zero_orphans() -> void:
	var cs: ChunkStreamer = ChunkStreamer.new()
	cs.set_omni_lights_enabled(false)
	assert_bool(cs._omni_lights_enabled).is_false()
	cs.set_omni_lights_enabled(true)
	assert_bool(cs._omni_lights_enabled).is_true()

	var p1: Array[Vector3] = cs.get_parked_car_positions()
	var p2: Array[Vector3] = cs.get_parked_car_positions()
	assert_int(p1.size()).is_equal(p2.size())

	cs.shutdown()
	cs.free()
