class_name TouchControlsHud
extends Control

signal move_changed(vec: Vector2)
signal look_dragged(delta_px: Vector2)
signal sprint_toggled(active: bool)
signal jump_pressed()
signal crouch_toggled(active: bool)
signal interact_pressed()
signal vehicle_pressed()
signal flashlight_pressed()
signal location_pressed()
signal attack_pressed()

const STICK_RADIUS: float = 62.0
const KNOB_RADIUS: float = 24.0

var force_visible: bool = false:
	set(val):
		force_visible = val
		_update_visibility()

var _move_finger: int = -1
var _look_finger: int = -1
var _stick_origin: Vector2 = Vector2.ZERO
var _stick_knob: Vector2 = Vector2.ZERO
var _move_vec: Vector2 = Vector2.ZERO

var _sprint_active: bool = false
var _crouch_active: bool = false

var _btn_container: Control
var _jump_btn: Button
var _sprint_btn: Button
var _crouch_btn: Button
var _light_btn: Button
var _interact_btn: Button
var _vehicle_btn: Button
var _attack_btn: Button


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_buttons()
	_update_visibility()


func _update_visibility() -> void:
	visible = force_visible or DisplayServer.is_touchscreen_available() or OS.has_feature("android")


func set_interact_visible(show_btn: bool, label: String = "Use") -> void:
	if _interact_btn != null:
		_interact_btn.visible = show_btn
		_interact_btn.text = "%s [E]" % label


func set_vehicle_button(show_btn: bool, in_vehicle: bool) -> void:
	if _vehicle_btn != null:
		_vehicle_btn.visible = show_btn or in_vehicle
		_vehicle_btn.text = "Exit [F]" if in_vehicle else "Car [F]"
	if _jump_btn != null:
		_jump_btn.text = "Brake" if in_vehicle else "Jump"
	if _sprint_btn != null:
		_sprint_btn.text = "Nitro" if in_vehicle else "Sprint"


func _get_safe_margin_bottom_right() -> Vector2:
	var safe: Rect2i = DisplayServer.get_display_safe_area()
	var win_size: Vector2i = DisplayServer.window_get_size()
	if win_size.x <= 0 or win_size.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Vector2(20.0, 20.0)
	var right_margin: float = maxf(20.0, float(win_size.x - (safe.position.x + safe.size.x)) + 16.0)
	var bottom_margin: float = maxf(20.0, float(win_size.y - (safe.position.y + safe.size.y)) + 16.0)
	return Vector2(right_margin, bottom_margin)


func _make_btn(text_str: String, min_sz: Vector2) -> Button:
	var b: Button = Button.new()
	b.text = text_str
	b.custom_minimum_size = min_sz
	b.focus_mode = Control.FOCUS_NONE
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.10, 0.13, 0.72)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.22)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(26)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98, 0.95))
	b.add_theme_font_size_override("font_size", 12)
	return b


func _build_buttons() -> void:
	_btn_container = Control.new()
	_btn_container.anchor_left = 1.0
	_btn_container.anchor_right = 1.0
	_btn_container.anchor_top = 1.0
	_btn_container.anchor_bottom = 1.0
	_btn_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_btn_container)

	var margin: Vector2 = _get_safe_margin_bottom_right()
	var base_x: float = -margin.x - 190.0
	var base_y: float = -margin.y - 190.0

	_jump_btn = _make_btn("Jump", Vector2(64.0, 64.0))
	_jump_btn.position = Vector2(base_x + 116.0, base_y + 110.0)
	_jump_btn.pressed.connect(func() -> void: jump_pressed.emit())
	_btn_container.add_child(_jump_btn)

	_sprint_btn = _make_btn("Sprint", Vector2(58.0, 52.0))
	_sprint_btn.toggle_mode = true
	_sprint_btn.position = Vector2(base_x + 46.0, base_y + 122.0)
	_sprint_btn.toggled.connect(func(on: bool) -> void:
		_sprint_active = on
		sprint_toggled.emit(on)
	)
	_btn_container.add_child(_sprint_btn)

	_crouch_btn = _make_btn("Crouch", Vector2(58.0, 52.0))
	_crouch_btn.toggle_mode = true
	_crouch_btn.position = Vector2(base_x + 46.0, base_y + 60.0)
	_crouch_btn.toggled.connect(func(on: bool) -> void:
		_crouch_active = on
		crouch_toggled.emit(on)
	)
	_btn_container.add_child(_crouch_btn)

	_light_btn = _make_btn("Light", Vector2(56.0, 48.0))
	_light_btn.position = Vector2(base_x + 120.0, base_y + 52.0)
	_light_btn.pressed.connect(func() -> void: flashlight_pressed.emit())
	_btn_container.add_child(_light_btn)

	_interact_btn = _make_btn("Use [E]", Vector2(96.0, 46.0))
	_interact_btn.visible = false
	_interact_btn.position = Vector2(base_x + 64.0, base_y - 6.0)
	_interact_btn.pressed.connect(func() -> void: interact_pressed.emit())
	_btn_container.add_child(_interact_btn)

	_vehicle_btn = _make_btn("Car [F]", Vector2(76.0, 44.0))
	_vehicle_btn.visible = false
	_vehicle_btn.position = Vector2(base_x - 18.0, base_y - 6.0)
	_vehicle_btn.pressed.connect(func() -> void: vehicle_pressed.emit())
	_btn_container.add_child(_vehicle_btn)

	_attack_btn = _make_btn("Atk", Vector2(56.0, 48.0))
	_attack_btn.position = Vector2(base_x - 18.0, base_y + 52.0)
	_attack_btn.pressed.connect(func() -> void: attack_pressed.emit())
	_btn_container.add_child(_attack_btn)


func _is_over_button(pos: Vector2) -> bool:
	for b: Button in [_jump_btn, _sprint_btn, _crouch_btn, _light_btn, _interact_btn, _vehicle_btn, _attack_btn]:
		if b != null and b.visible and b.get_global_rect().has_point(pos):
			return true
	return false


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return

	var vp_size: Vector2 = get_viewport_rect().size
	if event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event as InputEventScreenTouch
		if st.pressed:
			if _move_finger == -1 and st.position.x < vp_size.x * 0.45 and st.position.y > vp_size.y * 0.35:
				_move_finger = st.index
				_stick_origin = st.position
				_stick_knob = st.position
				_move_vec = Vector2.ZERO
				queue_redraw()
			elif _look_finger == -1 and st.position.x >= vp_size.x * 0.45 and not _is_over_button(st.position):
				_look_finger = st.index
		else:
			if st.index == _move_finger:
				_move_finger = -1
				_move_vec = Vector2.ZERO
				move_changed.emit(Vector2.ZERO)
				queue_redraw()
			elif st.index == _look_finger:
				_look_finger = -1
	elif event is InputEventScreenDrag:
		var sd: InputEventScreenDrag = event as InputEventScreenDrag
		if sd.index == _move_finger:
			var delta: Vector2 = sd.position - _stick_origin
			if delta.length() > STICK_RADIUS:
				delta = delta.normalized() * STICK_RADIUS
			_stick_knob = _stick_origin + delta
			_move_vec = delta / STICK_RADIUS
			move_changed.emit(_move_vec)
			queue_redraw()
		elif sd.index == _look_finger:
			look_dragged.emit(sd.relative)


func _draw() -> void:
	if _move_finger == -1:
		return
	draw_circle(_stick_origin, STICK_RADIUS, Color(0.08, 0.10, 0.14, 0.42))
	draw_arc(_stick_origin, STICK_RADIUS, 0.0, TAU, 36, Color(1.0, 1.0, 1.0, 0.25), 2.0, true)
	draw_circle(_stick_knob, KNOB_RADIUS, Color(0.92, 0.72, 0.42, 0.78))
