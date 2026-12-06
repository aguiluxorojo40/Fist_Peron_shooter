extends Node
## Lightweight deterministic tests executed by the headless CI runner.
## Run as a scene (res://tests/test_runner.tscn), never with `--script`: in script mode the
## autoloads (LogService, ...) are not resolvable, so scripts that reference them fail to
## compile and their tests are silently skipped.

const GameStateScript = preload("res://scripts/core/game_state.gd")
const SaveManagerScript = preload("res://scripts/core/save_manager.gd")
const StateMachineScript = preload("res://scripts/fsm/state_machine.gd")
const ProbeStateScript = preload("res://tests/fixtures/probe_state.gd")

var _failures := 0
var _assertions := 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_game_phase_transitions()
	_test_state_machine_lifecycle()
	_test_save_document_round_trip()
	_test_save_slot_io()
	_test_dead_player_cannot_shoot()
	_test_analog_move_direction()
	_test_touch_controls()
	print("Tests: %d assertions, %d failures." % [_assertions, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _test_game_phase_transitions() -> void:
	var game_state := GameStateScript.new()
	_expect(game_state.current_phase == GameStateScript.Phase.BOOT, "runtime starts in BOOT")
	_expect(game_state.transition_to(GameStateScript.Phase.MENU), "BOOT can transition to MENU")
	_expect(not game_state.transition_to(GameStateScript.Phase.PAUSED), "MENU cannot transition directly to PAUSED")
	_expect(game_state.transition_to(GameStateScript.Phase.LOADING), "MENU can transition to LOADING")
	_expect(game_state.transition_to(GameStateScript.Phase.PLAYING), "LOADING can transition to PLAYING")
	_expect(game_state.transition_to(GameStateScript.Phase.PAUSED), "PLAYING can transition to PAUSED")
	_expect(game_state.transition_to(GameStateScript.Phase.PLAYING), "PAUSED can resume PLAYING")
	game_state.free()


func _test_state_machine_lifecycle() -> void:
	var machine := StateMachineScript.new()
	machine.initial_state = &"Idle"
	var idle_state := ProbeStateScript.new()
	idle_state.name = "Idle"
	var moving_state := ProbeStateScript.new()
	moving_state.name = "Moving"
	machine.add_child(idle_state)
	machine.add_child(moving_state)
	get_tree().root.add_child(machine)

	_expect(machine.get_current_state_name() == &"Idle", "FSM enters its configured initial state")
	_expect(idle_state.enter_count == 1, "initial state receives enter exactly once")
	_expect(machine.transition_to(&"Moving", {"speed": 5.0}), "FSM accepts a registered state transition")
	_expect(idle_state.exit_count == 1, "previous state receives exit exactly once")
	_expect(moving_state.enter_count == 1, "next state receives enter exactly once")
	_expect(moving_state.last_payload.get("speed", 0.0) == 5.0, "transition payload reaches the next state")
	_expect(not machine.transition_to(&"Missing"), "FSM rejects unknown states")
	machine.free()


func _test_save_document_round_trip() -> void:
	var payload := {
		"player": {"health": 87.5, "position": [1.0, 2.0, 3.0]},
		"inventory": ["pulse_rifle", "keycard"],
		"progress": {"level": 2, "checkpoint": "maintenance"},
	}
	var decoded := SaveManagerScript.decode_document(SaveManagerScript.encode_document(payload))
	var player: Dictionary = decoded.get("player", {})
	var position: Array = player.get("position", [])
	var progress: Dictionary = decoded.get("progress", {})
	_expect(player.get("health", 0.0) == 87.5, "save document preserves player health")
	_expect(position.size() == 3, "save document preserves vector length")
	_expect(position.size() == 3 and position[0] == 1.0 and position[1] == 2.0 and position[2] == 3.0, "save document preserves vector coordinates")
	_expect(decoded.get("inventory", []) == payload["inventory"], "save document preserves inventory")
	_expect(progress.get("level", 0) == 2, "save document preserves progression")
	_expect(progress.get("checkpoint", "") == "maintenance", "save document preserves checkpoint")
	_expect(SaveManagerScript.decode_document("{\"schema_version\":999,\"payload\":{}}").is_empty(), "unsupported save schema is rejected")
	_expect(SaveManagerScript.decode_document("not-json").is_empty(), "malformed save data is rejected")


func _test_save_slot_io() -> void:
	var manager := SaveManagerScript.new()
	var slot: StringName = &"ci_test_slot"
	var payload := {"health": 63, "weapon": "pulse_rifle"}
	_expect(manager.save_game(payload, slot) == OK, "save slot writes successfully")
	_expect(manager.has_save(slot), "save slot exists after write")
	var loaded := manager.load_game(slot)
	_expect(loaded.get("health", 0) == 63, "save slot restores player data")
	_expect(loaded.get("weapon", "") == "pulse_rifle", "save slot restores equipped weapon")
	_expect(manager.delete_save(slot) == OK, "save slot can be deleted")
	_expect(not manager.has_save(slot), "deleted save slot no longer exists")
	manager.free()


func _test_dead_player_cannot_shoot() -> void:
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	var deaths: Array[int] = [0]
	player.died.connect(func() -> void: deaths[0] += 1)

	_expect(player.is_alive() and weapon.is_active(), "living player has an active weapon")
	var full_magazine := weapon.magazine_ammo
	weapon.fire()
	_expect(weapon.magazine_ammo == full_magazine - 1, "living player's weapon consumes ammunition when fired")

	player.take_damage(player.maximum_health)
	player.take_damage(10.0)
	_expect(not player.is_alive(), "lethal damage kills the player")
	_expect(deaths[0] == 1, "died is emitted exactly once")
	_expect(not weapon.is_active(), "player death deactivates the weapon")

	var magazine_after_death := weapon.magazine_ammo
	var reserve_after_death := weapon.reserve_ammo
	weapon._next_fire_time_usec = 0
	weapon.fire()
	weapon.reload()
	Input.action_press("fire")
	Input.action_press("reload")
	weapon._process(0.0)
	Input.action_release("fire")
	Input.action_release("reload")
	_expect(weapon.magazine_ammo == magazine_after_death, "dead player cannot fire")
	_expect(weapon.reserve_ammo == reserve_after_death and weapon.magazine_ammo < full_magazine, "dead player cannot reload")
	player.free()


func _touch(index: int, pressed: bool, position: Vector2) -> InputEventScreenTouch:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.pressed = pressed
	event.position = position
	return event


func _drag(index: int, position: Vector2, relative: Vector2) -> InputEventScreenDrag:
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = position
	event.relative = relative
	return event


func _test_analog_move_direction() -> void:
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	_expect(player.get_move_direction(Vector2.ZERO).is_zero_approx(), "no input gives no direction")
	_expect(is_equal_approx(player.get_move_direction(Vector2(0.0, -0.5)).length(), 0.5), "half joystick deflection keeps half magnitude")
	_expect(is_equal_approx(player.get_move_direction(Vector2(0.0, -1.0)).length(), 1.0), "full deflection has unit magnitude")
	_expect(player.get_move_direction(Vector2(1.0, 1.0)).length() <= 1.0 + 0.0001, "oversized input is clamped to unit magnitude")
	_expect(player.get_move_direction(Vector2(0.0, -0.5)).z < 0.0, "forward input points along -Z")
	player.free()


func _test_touch_controls() -> void:
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)

	var inert := (load("res://scenes/ui/mobile_controls.tscn") as PackedScene).instantiate() as MobileControls
	get_tree().root.add_child(inert)
	inert._unhandled_input(_touch(0, true, Vector2(100, 600)))
	_expect(inert.get_active_touch_count() == 0, "overlay ignores touches when hidden on non-touch devices")
	inert.free()

	var controls := (load("res://scenes/ui/mobile_controls.tscn") as PackedScene).instantiate() as MobileControls
	controls.always_visible = true
	get_tree().root.add_child(controls)
	var size := controls.get_viewport().get_visible_rect().size
	var joystick_center := Vector2(size.x * 0.17, size.y * 0.79)
	var fire_center := Vector2(size.x * 0.86, size.y * 0.76)
	var look_start := Vector2(size.x * 0.60, size.y * 0.25)

	# Presses are taken from unhandled input only, so a Control that consumes a touch wins.
	controls._input(_touch(0, true, joystick_center))
	_expect(controls.get_active_touch_count() == 0, "a press seen in _input is left to the GUI")
	controls._unhandled_input(_touch(0, true, joystick_center))
	controls._input(_drag(0, joystick_center + Vector2(0.0, -MobileControls.JOYSTICK_RADIUS * 0.5), Vector2.ZERO))
	var half_forward := Input.get_action_strength("move_forward")
	_expect(half_forward > 0.4 and half_forward < 0.6, "half joystick deflection yields analog strength (~0.5)")

	# Simultaneous fingers: joystick + fire + look.
	controls._unhandled_input(_touch(1, true, fire_center))
	_expect(Input.is_action_pressed("fire") and Input.is_action_pressed("move_forward"), "fire and movement are held by two fingers at once")
	controls._unhandled_input(_touch(2, true, look_start))
	var yaw_before := player.rotation.y
	controls._input(_drag(2, look_start + Vector2(40, 0), Vector2(40, 0)))
	_expect(not is_equal_approx(player.rotation.y, yaw_before), "a third finger turns the camera")
	_expect(controls.get_active_touch_count() == 3, "three fingers are tracked")

	controls._input(_touch(1, false, fire_center))
	_expect(not Input.is_action_pressed("fire") and Input.is_action_pressed("move_forward"), "releasing fire keeps the joystick held")
	controls._input(_touch(0, false, joystick_center))
	_expect(not Input.is_action_pressed("move_forward"), "releasing the joystick stops movement")

	# Backgrounding / pausing with fingers down must not leave stuck input.
	controls._unhandled_input(_touch(0, true, joystick_center))
	controls._input(_drag(0, joystick_center + Vector2(MobileControls.JOYSTICK_RADIUS, 0.0), Vector2.ZERO))
	controls._unhandled_input(_touch(1, true, fire_center))
	controls.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_expect(controls.get_active_touch_count() == 0, "backgrounding clears tracked fingers")
	_expect(not Input.is_action_pressed("fire") and not Input.is_action_pressed("move_right"), "backgrounding releases touch actions")

	controls._unhandled_input(_touch(1, true, fire_center))
	EventBus.gameplay_pause_changed.emit(true)
	_expect(controls.get_active_touch_count() == 0 and not Input.is_action_pressed("fire"), "pausing the game releases touch actions")
	controls._unhandled_input(_touch(1, true, fire_center))
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_expect(not Input.is_action_pressed("fire"), "focus loss releases touch actions")

	controls.free()
	player.free()
	for action in InputMap.get_actions():
		Input.action_release(action)


func _expect(condition: bool, description: String) -> void:
	_assertions += 1
	if condition:
		return
	_failures += 1
	push_error("FAILED: %s" % description)
