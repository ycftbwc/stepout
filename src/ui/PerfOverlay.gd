class_name PerfOverlay
extends CanvasLayer

@export var adaptive_quality: AdaptiveQuality

var _panel: PanelContainer
var _label: Label
var _copy_button: Button
var _copied_label: Label
var _copied_timer_s: float = 0.0
var _active_chunks: int = 0
var _refresh_accum: float = 0.25
var _cpu_name: String = "unknown"
var _gpu_name: String = "unknown"


func _ready() -> void:
	layer = 100
	visible = false
	_cpu_name = OS.get_processor_name()
	_gpu_name = RenderingServer.get_video_adapter_name()
	_build_ui()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_F3:
			visible = not visible
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _copied_timer_s > 0.0:
		_copied_timer_s = maxf(0.0, _copied_timer_s - delta)
		if _copied_timer_s <= 0.0 and _copied_label != null:
			_copied_label.visible = false
	if not visible or _label == null:
		return
	_refresh_accum += delta
	if _refresh_accum < 0.25:
		return
	_refresh_accum = 0.0
	var stats: Dictionary = collect_stats()
	_label.text = (
		"FPS: %.1f | p50/p95: %.1f / %.1f ms\n"
		+ "DrawCalls: %d | Tris: %d\n"
		+ "RSS: %.1f MB | VRAM: %.1f MB\n"
		+ "Preset: %s (%.2fx) | Chunks: %d"
	) % [
		float(stats.get("fps", 0.0)),
		float(stats.get("p50_ms", 0.0)),
		float(stats.get("p95_ms", 0.0)),
		int(stats.get("draw_calls", 0)),
		int(stats.get("triangles", 0)),
		float(stats.get("rss_mb", 0.0)),
		float(stats.get("vram_mb", 0.0)),
		str(stats.get("preset_name", "Low")),
		float(stats.get("render_scale", 1.0)),
		int(stats.get("active_chunks", 0)),
	]


func set_active_chunks(count: int) -> void:
	_active_chunks = count


func collect_stats() -> Dictionary:
	var fps: float = Engine.get_frames_per_second()
	var p50_ms: float = adaptive_quality.ema_frame_ms if adaptive_quality != null else (1000.0 / maxf(1.0, fps))
	var p95_ms: float = adaptive_quality.p95_frame_ms if adaptive_quality != null else p50_ms
	var preset_idx: int = adaptive_quality.effective_preset if adaptive_quality != null else 0
	var scale: float = adaptive_quality.render_scale if adaptive_quality != null else 1.0
	var preset_names: Array[String] = ["Low", "Medium", "High"]
	var preset_name: String = preset_names[clampi(preset_idx, 0, preset_names.size() - 1)]

	var draw_calls: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	var triangles: int = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	var rss_mb: float = read_process_rss_mb()
	var vram_mb: float = float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / (1024.0 * 1024.0)

	return {
		"fps": fps,
		"p50_ms": p50_ms,
		"p95_ms": p95_ms,
		"draw_calls": draw_calls,
		"triangles": triangles,
		"rss_mb": rss_mb,
		"vram_mb": vram_mb,
		"preset_name": preset_name,
		"render_scale": scale,
		"active_chunks": _active_chunks,
		"cpu_name": _cpu_name,
		"gpu_name": _gpu_name,
	}


func _on_copy_pressed() -> void:
	var report: String = build_report_text(collect_stats())
	DisplayServer.clipboard_set(report)
	if _copied_label != null:
		_copied_label.visible = true
		_copied_timer_s = 2.0


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.position = Vector2(12, 12)
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.11, 0.82)
	style.set_content_margin_all(8)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var vbox: VBoxContainer = VBoxContainer.new()
	_panel.add_child(vbox)

	_label = Label.new()
	vbox.add_child(_label)

	var hbox: HBoxContainer = HBoxContainer.new()
	vbox.add_child(hbox)

	_copy_button = Button.new()
	_copy_button.text = "Copy Report"
	_copy_button.pressed.connect(_on_copy_pressed)
	hbox.add_child(_copy_button)

	_copied_label = Label.new()
	_copied_label.text = "Copied!"
	_copied_label.visible = false
	hbox.add_child(_copied_label)


static func read_process_rss_mb() -> float:
	return AdaptiveQuality.read_process_rss_mb()


static func build_report_text(stats: Dictionary) -> String:
	return (
		"=== STEPOUT PERF REPORT ===\n"
		+ "CPU: %s\n" % str(stats.get("cpu_name", "unknown"))
		+ "GPU: %s\n" % str(stats.get("gpu_name", "unknown"))
		+ "Preset: %s | Scale: %.2f\n" % [str(stats.get("preset_name", "Low")), float(stats.get("render_scale", 1.0))]
		+ "FPS: %.1f | p50: %.1f ms | p95: %.1f ms\n" % [float(stats.get("fps", 0.0)), float(stats.get("p50_ms", 0.0)), float(stats.get("p95_ms", 0.0))]
		+ "DrawCalls: %d | Tris: %d\n" % [int(stats.get("draw_calls", 0)), int(stats.get("triangles", 0))]
		+ "RSS: %.1f MB | VRAM: %.1f MB\n" % [float(stats.get("rss_mb", 0.0)), float(stats.get("vram_mb", 0.0))]
		+ "ActiveChunks: %d\n" % int(stats.get("active_chunks", 0))
		+ "==========================="
	)
