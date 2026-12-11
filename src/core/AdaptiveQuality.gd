class_name AdaptiveQuality
extends Node

enum Preset { LOW = 0, MEDIUM = 1, HIGH = 2, AUTO = 3 }

signal shed_changed(shed_level: int)
signal preset_applied(effective_preset: int, render_scale: float)

const EMA_ALPHA: float = 0.1
const SAMPLE_INTERVAL_S: float = 0.5
const STEP_DOWN_EMA_MS: float = 31.0
const STEP_DOWN_P95_MS: float = 36.0
const STEP_DOWN_UMA_MB: float = 1180.0
const STEP_DOWN_SUSTAIN_S: float = 2.0
const STEP_DOWN_COOLDOWN_S: float = 4.0

const STEP_UP_EMA_MS: float = 22.0
const STEP_UP_UMA_MB: float = 1000.0
const STEP_UP_SUSTAIN_S: float = 10.0
const STEP_UP_COOLDOWN_S: float = 15.0

const SCALE_STEPS: Array[float] = [1.0, 0.85, 0.75]

@export var preset: int = Preset.AUTO
var feature_registry: FeatureRegistry

var effective_preset: int = Preset.LOW
var render_scale: float = 0.85
var shed_level: int = 0
var ring1_enabled: bool = true

var ema_frame_ms: float = 16.6
var p95_frame_ms: float = 16.6
var last_uma_mb: float = 0.0

var _sample_accum_s: float = 0.0
var _rss_sample_accum_s: float = 3.0
var _frame_samples: PackedFloat32Array = PackedFloat32Array()
var _down_sustain_s: float = 0.0
var _up_sustain_s: float = 0.0
var _cooldown_s: float = 0.0
var _scale_idx: int = 1
var _base_scale_idx: int = 1


func _ready() -> void:
	apply_preset(preset)


func _process(delta: float) -> void:
	if preset != Preset.AUTO:
		return
	_sample_accum_s += delta
	if _sample_accum_s < SAMPLE_INTERVAL_S:
		return
	var dt: float = _sample_accum_s
	_sample_accum_s = 0.0
	var frame_ms: float = delta * 1000.0
	_rss_sample_accum_s += dt
	var uma_mb: float = last_uma_mb
	if _rss_sample_accum_s >= 3.0:
		_rss_sample_accum_s = 0.0
		var rss_mb: float = AdaptiveQuality.read_process_rss_mb()
		var vram_mb: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / (1024.0 * 1024.0)
		uma_mb = rss_mb + vram_mb
	evaluate_sample(dt, frame_ms, uma_mb)


func apply_preset(new_preset: int) -> void:
	preset = new_preset
	if preset == Preset.AUTO:
		effective_preset = Preset.LOW
	else:
		effective_preset = clampi(preset, Preset.LOW, Preset.HIGH)
	_base_scale_idx = 1 if effective_preset == Preset.LOW else 0
	_scale_idx = _base_scale_idx
	render_scale = SCALE_STEPS[_scale_idx]
	shed_level = 0
	ring1_enabled = true
	_apply_viewport_scale()
	preset_applied.emit(effective_preset, render_scale)


func evaluate_sample(dt_s: float, frame_ms: float, uma_mb: float) -> void:
	last_uma_mb = uma_mb
	ema_frame_ms = lerpf(ema_frame_ms, frame_ms, EMA_ALPHA)
	_frame_samples.append(frame_ms)
	if _frame_samples.size() > 20:
		_frame_samples.remove_at(0)
	p95_frame_ms = _compute_p95(_frame_samples)

	if _cooldown_s > 0.0:
		_cooldown_s = maxf(0.0, _cooldown_s - dt_s)

	var need_down: bool = (ema_frame_ms > STEP_DOWN_EMA_MS) or (p95_frame_ms > STEP_DOWN_P95_MS) or (uma_mb > STEP_DOWN_UMA_MB)
	var can_up: bool = (ema_frame_ms < STEP_UP_EMA_MS) and (uma_mb < STEP_UP_UMA_MB)

	if need_down:
		_up_sustain_s = 0.0
		_down_sustain_s += dt_s
		if _down_sustain_s >= STEP_DOWN_SUSTAIN_S and _cooldown_s <= 0.0:
			_step_down()
			_down_sustain_s = 0.0
			_cooldown_s = STEP_DOWN_COOLDOWN_S
	elif can_up and (shed_level > 0 or _scale_idx > _base_scale_idx):
		_down_sustain_s = 0.0
		_up_sustain_s += dt_s
		if _up_sustain_s >= STEP_UP_SUSTAIN_S and _cooldown_s <= 0.0:
			_step_up()
			_up_sustain_s = 0.0
			_cooldown_s = STEP_UP_COOLDOWN_S
	else:
		_down_sustain_s = maxf(0.0, _down_sustain_s - dt_s * 0.5)
		_up_sustain_s = maxf(0.0, _up_sustain_s - dt_s * 0.5)


func _step_down() -> void:
	var changed: bool = false
	if feature_registry != null:
		var shed_id: StringName = feature_registry.shed_next_above(0)
		if shed_id != &"":
			changed = true
	if not changed and _scale_idx < SCALE_STEPS.size() - 1:
		_scale_idx += 1
		render_scale = SCALE_STEPS[_scale_idx]
		_apply_viewport_scale()
		changed = true
	if not changed and shed_level >= 1 and ring1_enabled:
		ring1_enabled = false
		changed = true
	if changed:
		shed_level += 1
		shed_changed.emit(shed_level)
		preset_applied.emit(effective_preset, render_scale)


func _step_up() -> void:
	var changed: bool = false
	if _scale_idx > _base_scale_idx:
		_scale_idx -= 1
		render_scale = SCALE_STEPS[_scale_idx]
		_apply_viewport_scale()
		changed = true
	elif feature_registry != null:
		var crime_on: bool = feature_registry.is_crime_sandbox_enabled()
		var restored_id: StringName = feature_registry.restore_lowest_shed(99, crime_on)
		if restored_id != &"":
			changed = true
	if shed_level > 0:
		shed_level -= 1
		if shed_level < 2:
			ring1_enabled = true
		shed_changed.emit(shed_level)
		preset_applied.emit(effective_preset, render_scale)
	elif changed:
		preset_applied.emit(effective_preset, render_scale)


func _apply_viewport_scale() -> void:
	if is_inside_tree() and get_viewport() != null:
		get_viewport().scaling_3d_scale = render_scale


static func _compute_p95(samples: PackedFloat32Array) -> float:
	if samples.is_empty():
		return 16.6
	var sorted: Array[float] = []
	sorted.resize(samples.size())
	for i: int in range(samples.size()):
		sorted[i] = samples[i]
	sorted.sort()
	var idx: int = mini(sorted.size() - 1, int(ceil(float(sorted.size()) * 0.95)) - 1)
	return sorted[maxi(0, idx)]


static func read_process_rss_mb() -> float:
	var f: FileAccess = FileAccess.open("/proc/self/status", FileAccess.READ)
	if f != null:
		while not f.eof_reached():
			var line: String = f.get_line()
			if line.begins_with("VmRSS:"):
				var parts: PackedStringArray = line.substr(6).strip_edges().split(" ", false)
				if not parts.is_empty():
					return float(parts[0].to_int()) / 1024.0
	return float(OS.get_static_memory_usage()) / (1024.0 * 1024.0)
