class_name MobileControls
extends CanvasLayer
## Multi-touch overlay. It feeds the same InputMap actions used by desktop controls.

const JOYSTICK_RADIUS := 76.0
const BUTTON_RADIUS := 43.0
const ACTION_BUTTONS := {
	"fire": {"label": "FIRE", "position": Vector2(0.86, 0.76)},
	"jump": {"label": "JUMP", "position": Vector2(0.78, 0.50)},
	"sprint": {"label": "RUN", "position": Vector2(0.33, 0.87)},
	"reload": {"label": "RELOAD", "position": Vector2(0.90, 0.33)}
}
const MOVEMENT_ACTIONS := ["move_left", "move_right", "move_forward", "move_back"]

## Show the overlay even without touch hardware (desktop layout debugging, tests).
@export var always_visible := false

var _surface: Control
var _touches: Dictionary = {}
var _joystick_finger := -1
var _joystick_vector := Vector2.ZERO
var _player: PlayerController
## True while the pause menu hides the combat controls; `_visible_before_pause` restores the previous state on resume.
var _hidden_by_pause := false
var _visible_before_pause := false


func _ready() -> void:
	_surface = Control.new()
	_surface.name = "TouchSurface"
	_surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_surface.draw.connect(_draw_controls)
	add_child(_surface)
	visible = always_visible or OS.has_feature("android") or OS.has_feature("ios") or DisplayServer.is_touchscreen_available()
	set_process_input(visible)
	set_process_unhandled_input(visible)
	EventBus.gameplay_pause_changed.connect(_on_gameplay_pause_changed)


func _exit_tree() -> void:
	_release_all_actions()


## Number of fingers currently owned by the overlay.
func get_active_touch_count() -> int:
	return _touches.size()


## Drags and releases of fingers this overlay already owns.
func _input(event: InputEvent) -> void:
	if not visible:
		return

	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		# `canceled` (system gesture, palm rejection) arrives with pressed=false: release like a normal lift.
		if (not touch.pressed or touch.canceled) and _touches.has(touch.index):
			_end_touch(touch.index)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if _touches.has(drag.index):
			_update_touch(drag.index, drag.position, drag.relative)
			get_viewport().set_input_as_handled()


## New presses only reach here if no Control (menu, pause button) consumed them.
func _unhandled_input(event: InputEvent) -> void:
	if not visible or event is not InputEventScreenTouch:
		return
	var touch := event as InputEventScreenTouch
	if touch.pressed:
		_begin_touch(touch.index, touch.position)
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_release_all_actions()


## While the pause menu is open the combat controls are hidden (they used to stay drawn under the menu) and inert:
## `_input` / `_unhandled_input` return early when invisible. Resuming restores exactly the previous visibility.
func _on_gameplay_pause_changed(is_paused: bool) -> void:
	if is_paused:
		_release_all_actions()
		if not _hidden_by_pause:
			_hidden_by_pause = true
			_visible_before_pause = visible
			visible = false
	elif _hidden_by_pause:
		_hidden_by_pause = false
		visible = _visible_before_pause


func _get_player() -> PlayerController:
	if not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as PlayerController
	return _player


func _begin_touch(index: int, position: Vector2) -> void:
	if _touches.has(index):
		return

	var layout := SafeArea.get_rect(get_viewport())
	var viewport_size := layout.size
	for action in ACTION_BUTTONS:
		var center: Vector2 = _button_center(action, layout)
		if position.distance_to(center) <= BUTTON_RADIUS * 1.35:
			_touches[index] = {"kind": "button", "action": action}
			Input.action_press(action)
			_surface.queue_redraw()
			return

	if position.x <= layout.position.x + viewport_size.x * 0.40 and position.y >= layout.position.y + viewport_size.y * 0.48 and _joystick_finger == -1:
		_joystick_finger = index
		_touches[index] = {"kind": "joystick"}
		_update_joystick(position, layout)
	else:
		_touches[index] = {"kind": "look"}
	_surface.queue_redraw()


func _update_touch(index: int, position: Vector2, relative: Vector2) -> void:
	if not _touches.has(index):
		return

	var touch: Dictionary = _touches[index]
	match touch["kind"]:
		"joystick":
			_update_joystick(position, SafeArea.get_rect(get_viewport()))
		"look":
			var player := _get_player()
			if player != null:
				var radians := TouchLook.to_radians(relative, get_viewport().get_visible_rect().size.y, GameSettings.touch_degrees_x, GameSettings.touch_degrees_y)
				if GameSettings.touch_smoothing > 0.0:
					var previous: Vector2 = _touches[index].get("smoothed", Vector2.ZERO)
					radians = TouchLook.smooth(previous, radians, GameSettings.touch_smoothing, maxf(get_process_delta_time(), 0.001))
					_touches[index]["smoothed"] = radians
				player.apply_look_radians(radians)


func _end_touch(index: int) -> void:
	if not _touches.has(index):
		return

	var touch: Dictionary = _touches[index]
	if touch["kind"] == "button":
		Input.action_release(StringName(touch["action"]))
	elif touch["kind"] == "joystick":
		_joystick_finger = -1
		_joystick_vector = Vector2.ZERO
		_apply_movement_actions()
	_touches.erase(index)
	_surface.queue_redraw()


func _update_joystick(position: Vector2, layout: Rect2) -> void:
	var center := layout.position + Vector2(layout.size.x * 0.17, layout.size.y * 0.79)
	var offset := (position - center) / JOYSTICK_RADIUS
	_joystick_vector = offset.limit_length(1.0)
	_apply_movement_actions()
	_surface.queue_redraw()


func _apply_movement_actions() -> void:
	for action in MOVEMENT_ACTIONS:
		Input.action_release(action)
	if _joystick_vector.x < -0.12:
		Input.action_press("move_left", absf(_joystick_vector.x))
	elif _joystick_vector.x > 0.12:
		Input.action_press("move_right", _joystick_vector.x)
	if _joystick_vector.y < -0.12:
		Input.action_press("move_forward", absf(_joystick_vector.y))
	elif _joystick_vector.y > 0.12:
		Input.action_press("move_back", _joystick_vector.y)


## Circles (centre, radius) occupied by the joystick and the buttons for a viewport of `size`. Pure geometry, used by
## the draw code and by layout/overlap tests (the ViewModel must not sit under a control).
static func get_control_circles(size: Vector2, origin: Vector2 = Vector2.ZERO) -> Array[Dictionary]:
	var circles: Array[Dictionary] = [{"name": "joystick", "center": origin + Vector2(size.x * 0.17, size.y * 0.79), "radius": JOYSTICK_RADIUS}]
	for action in ACTION_BUTTONS:
		var normalized: Vector2 = ACTION_BUTTONS[action]["position"]
		circles.append({"name": action, "center": origin + Vector2(size.x * normalized.x, size.y * normalized.y), "radius": BUTTON_RADIUS})
	return circles


func _button_center(action: String, layout: Rect2) -> Vector2:
	var normalized: Vector2 = ACTION_BUTTONS[action]["position"]
	return layout.position + Vector2(layout.size.x * normalized.x, layout.size.y * normalized.y)


func _draw_controls() -> void:
	if not visible:
		return
	var layout := SafeArea.get_rect(get_viewport())
	var joystick_center := layout.position + Vector2(layout.size.x * 0.17, layout.size.y * 0.79)
	_surface.draw_circle(joystick_center, JOYSTICK_RADIUS, Color(0.08, 0.12, 0.18, 0.34))
	_surface.draw_arc(joystick_center, JOYSTICK_RADIUS, 0.0, TAU, 48, Color(0.72, 0.82, 0.94, 0.62), 2.0)
	var knob_center := joystick_center + _joystick_vector * JOYSTICK_RADIUS * 0.62
	_surface.draw_circle(knob_center, 31.0, Color(0.45, 0.62, 0.82, 0.58))
	for action in ACTION_BUTTONS:
		var center := _button_center(action, layout)
		var pressed := _is_action_touched(action)
		var fill := Color(0.12, 0.22, 0.34, 0.72) if not pressed else Color(0.28, 0.58, 0.82, 0.88)
		_surface.draw_circle(center, BUTTON_RADIUS, fill)
		_surface.draw_arc(center, BUTTON_RADIUS, 0.0, TAU, 40, Color(0.82, 0.9, 1.0, 0.78), 2.0)
		var label: String = ACTION_BUTTONS[action]["label"]
		var font := ThemeDB.fallback_font
		var font_size := 15
		var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
		_surface.draw_string(font, center - Vector2(text_size.x * 0.5, -font_size * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)


func _is_action_touched(action: String) -> bool:
	for touch in _touches.values():
		if touch["kind"] == "button" and touch["action"] == action:
			return true
	return false


func _release_all_actions() -> void:
	for action in ACTION_BUTTONS:
		Input.action_release(action)
	for action in MOVEMENT_ACTIONS:
		Input.action_release(action)
	_touches.clear()
	_joystick_finger = -1
	_joystick_vector = Vector2.ZERO
	if is_instance_valid(_surface):
		_surface.queue_redraw()
