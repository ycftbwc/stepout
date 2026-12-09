extends GdUnitTestSuite


func test_world_tags_bitmasks() -> void:
	var mask: int = WorldTags.from_names(PackedStringArray(["flammable", " BREAKABLE ", "unknown_tag"]))
	assert_bool(WorldTags.has_all(mask, WorldTags.FLAMMABLE | WorldTags.BREAKABLE)).is_true()
	assert_bool(WorldTags.has_all(mask, WorldTags.FLAMMABLE | WorldTags.DRIVABLE)).is_false()
	assert_bool(WorldTags.has_any(mask, WorldTags.DRIVABLE | WorldTags.BREAKABLE)).is_true()
	assert_bool(WorldTags.has_any(mask, WorldTags.DRIVABLE | WorldTags.EDIBLE)).is_false()

	var names: PackedStringArray = WorldTags.to_names(mask)
	assert_int(names.size()).is_equal(2)
	assert_bool(names.has("FLAMMABLE")).is_true()
	assert_bool(names.has("BREAKABLE")).is_true()


func test_world_verbs_mapping() -> void:
	assert_int(WorldVerbs.verb_from_name("drive")).is_equal(WorldVerbs.Verb.DRIVE)
	assert_int(WorldVerbs.verb_from_name(" BURN ")).is_equal(WorldVerbs.Verb.BURN)
	assert_int(WorldVerbs.verb_from_name("nonexistent")).is_equal(-1)

	assert_str(WorldVerbs.verb_name(WorldVerbs.Verb.TRADE)).is_equal("TRADE")
	assert_str(WorldVerbs.verb_name(999)).is_equal("")

	assert_int(WorldVerbs.required_tag_for_verb(WorldVerbs.Verb.DRIVE)).is_equal(WorldTags.DRIVABLE)
	assert_int(WorldVerbs.required_tag_for_verb(WorldVerbs.Verb.BURN)).is_equal(WorldTags.FLAMMABLE)
	assert_int(WorldVerbs.required_tag_for_verb(WorldVerbs.Verb.ENTER)).is_equal(WorldTags.ENTERABLE)
	assert_int(WorldVerbs.required_tag_for_verb(WorldVerbs.Verb.USE)).is_equal(WorldTags.NONE)


func test_feature_registry_gating_and_shedding() -> void:
	var reg: FeatureRegistry = FeatureRegistry.new()
	reg.register_defaults()

	assert_bool(reg.is_enabled(&"core_movement")).is_true()
	assert_bool(reg.is_enabled(&"chunk_streaming")).is_true()
	assert_bool(reg.is_enabled(&"wanted_police_combat")).is_false()

	# Crime sandbox gating
	assert_bool(reg.set_enabled(&"wanted_police_combat", true)).is_false()
	reg.set_crime_sandbox_enabled(true)
	assert_bool(reg.set_enabled(&"wanted_police_combat", true)).is_true()

	# Disabling crime sandbox automatically disables crime-only features
	reg.set_crime_sandbox_enabled(false)
	assert_bool(reg.is_enabled(&"wanted_police_combat")).is_false()

	# Dependency gating: disabling chunk_streaming cascades to traffic_ped_ai
	var ram_before: float = reg.total_estimated_ram_mb()
	assert_bool(reg.set_enabled(&"chunk_streaming", false)).is_true()
	assert_bool(reg.is_enabled(&"traffic_ped_ai")).is_false()
	assert_bool(reg.set_enabled(&"traffic_ped_ai", true)).is_false()
	assert_float(reg.total_estimated_ram_mb()).is_less(ram_before)

	# Re-enable fresh registry to test AQM shedding order
	var shed_reg: FeatureRegistry = FeatureRegistry.new()
	shed_reg.register_defaults()
	var first_shed: StringName = shed_reg.shed_next_above(0)
	assert_str(String(first_shed)).is_equal("living_world_audio")
	var second_shed: StringName = shed_reg.shed_next_above(0)
	assert_str(String(second_shed)).is_equal("meta_replay_mods")

	# Restore lowest shed priority first
	var restored: StringName = shed_reg.restore_lowest_shed(6, false)
	assert_str(String(restored)).is_equal("meta_replay_mods")
	assert_bool(shed_reg.is_enabled(&"meta_replay_mods")).is_true()

	# Priority 0 features are never shed
	while shed_reg.shed_next_above(0) != &"":
		pass
	assert_bool(shed_reg.is_enabled(&"core_movement")).is_true()
	assert_bool(shed_reg.is_enabled(&"chunk_streaming")).is_true()


func test_astro_solver_solstice_and_midnight() -> void:
	# 2025-06-21 12:00:00 UTC (Summer solstice solar noon near prime meridian)
	var noon_utc: int = 1750507200
	var noon_eq: Dictionary = AstroSolver.solve(0.0, 0.0, noon_utc)
	assert_float(float(noon_eq["sun_elevation_deg"])).is_greater(60.0)
	assert_float(float(noon_eq["night_factor"])).is_equal_approx(0.0, 0.001)
	assert_bool(bool(noon_eq["is_daylight"])).is_true()
	var noon_dir: Vector3 = noon_eq["sun_dir_enu"]
	assert_float(noon_dir.length()).is_equal_approx(1.0, 0.001)
	assert_float(noon_dir.y).is_greater(0.85)

	# 2025-06-21 00:00:00 UTC (Midnight at prime meridian)
	var midnight_utc: int = 1750464000
	var mid_eq: Dictionary = AstroSolver.solve(0.0, 0.0, midnight_utc)
	assert_float(float(mid_eq["sun_elevation_deg"])).is_less(-60.0)
	assert_float(float(mid_eq["night_factor"])).is_equal_approx(1.0, 0.001)
	assert_bool(bool(mid_eq["is_daylight"])).is_false()
	var mid_dir: Vector3 = mid_eq["sun_dir_enu"]
	assert_float(mid_dir.length()).is_equal_approx(1.0, 0.001)
	assert_float(mid_dir.y).is_less(-0.85)

	# Mid-latitude northern hemisphere noon: sun is in the South (+Z in Godot ENU)
	var london_noon: Dictionary = AstroSolver.solve(51.5, 0.0, noon_utc)
	assert_float(float(london_noon["sun_elevation_deg"])).is_between(55.0, 68.0)
	assert_float(float(london_noon["sun_azimuth_deg"])).is_between(170.0, 190.0)
	var london_dir: Vector3 = london_noon["sun_dir_enu"]
	assert_float(london_dir.z).is_greater(0.0)

	# Determinism & moon bounds
	var repeat: Dictionary = AstroSolver.solve(51.5, 0.0, noon_utc)
	assert_float(float(repeat["moon_phase"])).is_between(0.0, 1.0)
	assert_float(float(repeat["sun_elevation_deg"])).is_equal_approx(float(london_noon["sun_elevation_deg"]), 0.0001)
	var moon_dir: Vector3 = repeat["moon_dir_enu"]
	assert_float(moon_dir.length()).is_equal_approx(1.0, 0.001)
