class_name FeatureRegistry
extends RefCounted

var _features: Dictionary = {}
var _order: Array[StringName] = []
var _crime_sandbox_enabled: bool = false


func register(desc: FeatureDescriptor) -> void:
	if desc == null or desc.id == &"":
		return
	if not _features.has(desc.id):
		_order.append(desc.id)
	_features[desc.id] = desc
	desc.shed_by_aqm = false
	if desc.enabled_default and (not desc.requires_crime_sandbox or _crime_sandbox_enabled):
		desc.enabled = _are_dependencies_enabled(desc)
	else:
		desc.enabled = false


func get_feature(id: StringName) -> FeatureDescriptor:
	if _features.has(id):
		return _features[id] as FeatureDescriptor
	return null


func has_feature(id: StringName) -> bool:
	return _features.has(id)


func is_enabled(id: StringName) -> bool:
	var desc: FeatureDescriptor = get_feature(id)
	if desc == null:
		return false
	return desc.enabled


func is_crime_sandbox_enabled() -> bool:
	return _crime_sandbox_enabled


func set_crime_sandbox_enabled(enabled: bool) -> void:
	_crime_sandbox_enabled = enabled
	if not enabled:
		for fid: StringName in _order:
			var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
			if desc.requires_crime_sandbox and desc.enabled:
				set_enabled(fid, false)


func set_enabled(id: StringName, enabled: bool) -> bool:
	var desc: FeatureDescriptor = get_feature(id)
	if desc == null:
		return false

	if enabled:
		if desc.requires_crime_sandbox and not _crime_sandbox_enabled:
			return false
		if not _are_dependencies_enabled(desc):
			return false
		desc.enabled = true
		desc.shed_by_aqm = false
		return true

	desc.enabled = false
	desc.shed_by_aqm = false
	_disable_dependents(id)
	return true


func total_estimated_ram_mb() -> float:
	var total: float = 0.0
	for fid: StringName in _order:
		var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
		if desc.enabled:
			total += desc.est_ram_mb
	return total


func total_estimated_vram_mb() -> float:
	var total: float = 0.0
	for fid: StringName in _order:
		var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
		if desc.enabled:
			total += desc.est_vram_mb
	return total


func total_estimated_cpu_ms() -> float:
	var total: float = 0.0
	for fid: StringName in _order:
		var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
		if desc.enabled:
			total += desc.est_cpu_ms
	return total


func shed_next_above(min_priority: int) -> StringName:
	var best_id: StringName = &""
	var best_priority: int = min_priority
	for fid: StringName in _order:
		var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
		if desc.enabled and desc.shed_priority > best_priority:
			best_priority = desc.shed_priority
			best_id = fid

	if best_id == &"":
		return &""

	var target: FeatureDescriptor = _features[best_id] as FeatureDescriptor
	target.enabled = false
	target.shed_by_aqm = true
	_disable_dependents_as_shed(best_id)
	return best_id


func restore_lowest_shed(max_tier: int, crime_enabled: bool) -> StringName:
	var best_id: StringName = &""
	var best_priority: int = 2147483647
	for fid: StringName in _order:
		var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
		if not desc.enabled and desc.shed_by_aqm:
			if desc.tier > max_tier:
				continue
			if desc.requires_crime_sandbox and not crime_enabled:
				continue
			if not _are_dependencies_enabled(desc):
				continue
			if desc.shed_priority < best_priority:
				best_priority = desc.shed_priority
				best_id = fid

	if best_id == &"":
		return &""

	var target: FeatureDescriptor = _features[best_id] as FeatureDescriptor
	target.enabled = true
	target.shed_by_aqm = false
	return best_id


func register_defaults() -> void:
	register(_make_desc(&"core_movement", "Core Movement", 0, true, PackedStringArray(), 0, 0, false, 12.0, 4.0, 0.8))
	register(_make_desc(&"chunk_streaming", "Chunk Streaming", 0, true, PackedStringArray(), 0, 0, false, 140.0, 60.0, 3.5))
	register(_make_desc(&"go_outside_sim", "Go Outside Simulation", 0, true, PackedStringArray(["chunk_streaming"]), 10, 0, false, 18.0, 0.0, 1.2))
	register(_make_desc(&"vehicle_driving", "Vehicle Driving", 1, true, PackedStringArray(["core_movement", "chunk_streaming"]), 0, 0, false, 35.0, 18.0, 2.0))
	register(_make_desc(&"props_interaction", "Props & Interaction", 1, true, PackedStringArray(["chunk_streaming"]), 70, 0, false, 16.0, 8.0, 0.6))
	register(_make_desc(&"traffic_ped_ai", "Traffic & Pedestrian AI", 1, true, PackedStringArray(["chunk_streaming"]), 50, 0, false, 28.0, 16.0, 1.8))
	register(_make_desc(&"gtfs_transit", "GTFS Transit", 2, true, PackedStringArray(["go_outside_sim"]), 10, 0, false, 22.0, 6.0, 0.6))
	register(_make_desc(&"interior_streaming", "Interior Streaming", 2, true, PackedStringArray(["chunk_streaming"]), 30, 0, false, 28.0, 10.0, 0.5))
	register(_make_desc(&"jobs_economy", "Jobs & Economy", 3, true, PackedStringArray(["props_interaction"]), 60, 0, false, 14.0, 2.0, 0.4))
	register(_make_desc(&"wanted_police_combat", "Wanted & Police Combat", 4, false, PackedStringArray(["traffic_ped_ai"]), 40, 0, true, 24.0, 8.0, 1.5))
	register(_make_desc(&"living_world_audio", "Living World & Audio", 5, true, PackedStringArray(["chunk_streaming"]), 90, 0, false, 26.0, 4.0, 0.9))
	register(_make_desc(&"meta_replay_mods", "Meta, Replay & Mods", 6, true, PackedStringArray(["go_outside_sim"]), 80, 0, false, 10.0, 0.0, 0.2))


func _are_dependencies_enabled(desc: FeatureDescriptor) -> bool:
	for dep_name: String in desc.dependencies:
		var dep_id: StringName = StringName(dep_name)
		if not is_enabled(dep_id):
			return false
	return true


func _disable_dependents(disabled_id: StringName) -> void:
	var disabled_str: String = String(disabled_id)
	for fid: StringName in _order:
		var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
		if desc.enabled and desc.dependencies.has(disabled_str):
			desc.enabled = false
			desc.shed_by_aqm = false
			_disable_dependents(fid)


func _disable_dependents_as_shed(shed_id: StringName) -> void:
	var shed_str: String = String(shed_id)
	for fid: StringName in _order:
		var desc: FeatureDescriptor = _features[fid] as FeatureDescriptor
		if desc.enabled and desc.dependencies.has(shed_str):
			desc.enabled = false
			desc.shed_by_aqm = true
			_disable_dependents_as_shed(fid)


static func _make_desc(
	id: StringName,
	display_name: String,
	tier: int,
	enabled_default: bool,
	dependencies: PackedStringArray,
	shed_priority: int,
	min_preset: int,
	requires_crime_sandbox: bool,
	est_ram_mb: float,
	est_vram_mb: float,
	est_cpu_ms: float
) -> FeatureDescriptor:
	var d: FeatureDescriptor = FeatureDescriptor.new()
	d.id = id
	d.display_name = display_name
	d.tier = tier
	d.enabled_default = enabled_default
	d.dependencies = dependencies
	d.shed_priority = shed_priority
	d.min_preset = min_preset
	d.requires_crime_sandbox = requires_crime_sandbox
	d.est_ram_mb = est_ram_mb
	d.est_vram_mb = est_vram_mb
	d.est_cpu_ms = est_cpu_ms
	return d
