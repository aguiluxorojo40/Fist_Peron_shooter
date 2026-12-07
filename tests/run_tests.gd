extends Node
## Lightweight deterministic tests executed by the headless CI runner.
## Run as a scene (res://tests/test_runner.tscn), never with `--script`: in script mode the
## autoloads (LogService, ...) are not resolvable, so scripts that reference them fail to
## compile and their tests are silently skipped.

const HUDScript = preload("res://scripts/ui/hud.gd")
const GameStateScript = preload("res://scripts/core/game_state.gd")
const SaveManagerScript = preload("res://scripts/core/save_manager.gd")
const AppLifecycleScript = preload("res://scripts/core/app_lifecycle.gd")
const FakeMouseLifecycleScript = preload("res://tests/fixtures/fake_mouse_lifecycle.gd")
const StateMachineScript = preload("res://scripts/fsm/state_machine.gd")
const ChainStateScript = preload("res://tests/fixtures/chain_state.gd")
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
	_test_save_recovery()
	_test_dead_player_cannot_shoot()
	_test_pause_and_app_lifecycle()
	_test_pause_overlay()
	_test_hud_is_decoupled_via_eventbus()
	_test_fsm_declared_transitions()
	_test_fsm_reentrancy()
	_test_player_fsm_graph_and_death()
	_test_analog_move_direction()
	_test_touch_controls()
	_test_engine_errors_are_logged()
	_test_integrated_main_scene()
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


func _make_lifecycle(start_playing: bool, script: GDScript = AppLifecycleScript) -> Array:
	var state := GameStateScript.new()
	if start_playing:
		state.transition_to(GameStateScript.Phase.LOADING)
		state.transition_to(GameStateScript.Phase.PLAYING)
	var lifecycle: Node = script.new()
	lifecycle.game_state = state
	get_tree().root.add_child(state)
	get_tree().root.add_child(lifecycle)
	return [state, lifecycle]


func _free_lifecycle(pair: Array) -> void:
	get_tree().paused = false
	pair[1].free()
	pair[0].free()


func _test_pause_and_app_lifecycle() -> void:
	var pair := _make_lifecycle(true)
	var state: Node = pair[0]
	var lifecycle: Node = pair[1]
	var paused_events: Array[bool] = []
	EventBus.gameplay_pause_changed.connect(func(is_paused: bool) -> void: paused_events.append(is_paused))

	_expect(lifecycle.request_pause(), "PLAYING can be paused")
	_expect(state.current_phase == GameStateScript.Phase.PAUSED and get_tree().paused, "pause sets PAUSED and pauses the tree")
	_expect(not lifecycle.request_pause(), "pausing twice is rejected")
	_expect(lifecycle.request_resume() and not get_tree().paused, "resume leaves PAUSED and unpauses the tree")
	_expect(not lifecycle.request_resume(), "resuming while playing is rejected")
	_expect(paused_events == [true, false], "EventBus.gameplay_pause_changed reports pause then resume")

	# Android: backgrounding pauses and releases stuck input; returning does not auto-resume.
	Input.action_press("fire")
	Input.action_press("move_forward")
	lifecycle.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_expect(state.current_phase == GameStateScript.Phase.PAUSED, "backgrounding the app pauses the game")
	_expect(not Input.is_action_pressed("fire") and not Input.is_action_pressed("move_forward"), "backgrounding releases held input actions")
	Input.action_press("fire")
	lifecycle.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_expect(state.current_phase == GameStateScript.Phase.PAUSED, "returning to the app keeps the game paused")
	_expect(not Input.is_action_pressed("fire"), "returning to the app drops input from the interruption")

	# Back button toggles pause instead of quitting.
	lifecycle.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_expect(state.current_phase == GameStateScript.Phase.PLAYING, "back request resumes from PAUSED")
	lifecycle.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_expect(state.current_phase == GameStateScript.Phase.PAUSED, "back request pauses while PLAYING")
	lifecycle.request_resume()

	lifecycle.pause_on_focus_loss = false
	lifecycle.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_expect(state.current_phase == GameStateScript.Phase.PLAYING, "focus loss is ignored when pause_on_focus_loss is false")
	lifecycle.pause_on_focus_loss = true
	lifecycle.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_expect(state.current_phase == GameStateScript.Phase.PAUSED, "focus loss pauses by default")
	_free_lifecycle(pair)

	var mouse_pair := _make_lifecycle(true, FakeMouseLifecycleScript)
	var mouse_lifecycle: Node = mouse_pair[1]
	mouse_lifecycle.fake_mouse_mode = Input.MOUSE_MODE_CAPTURED
	mouse_lifecycle.request_pause()
	_expect(mouse_lifecycle.fake_mouse_mode == Input.MOUSE_MODE_VISIBLE, "pause shows the mouse")
	mouse_lifecycle.request_resume()
	_expect(mouse_lifecycle.fake_mouse_mode == Input.MOUSE_MODE_CAPTURED, "resume restores the previous mouse mode")
	_free_lifecycle(mouse_pair)

	var menu_pair := _make_lifecycle(false)
	_expect(not menu_pair[1].request_pause(), "pause is rejected outside PLAYING")
	menu_pair[1].notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_expect(not get_tree().paused, "backgrounding outside PLAYING does not pause the tree")
	_free_lifecycle(menu_pair)

	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	_expect(player.can_process() and weapon.can_process(), "player and weapon process while running")
	get_tree().paused = true
	_expect(not player.can_process() and not weapon.can_process(), "player and weapon stop processing while the tree is paused")
	get_tree().paused = false
	player.free()


func _test_pause_overlay() -> void:
	var overlay := (load("res://scenes/ui/pause_overlay.tscn") as PackedScene).instantiate() as PauseOverlay
	get_tree().root.add_child(overlay)
	_expect(not overlay.visible, "pause overlay starts hidden")
	_expect(overlay.process_mode == Node.PROCESS_MODE_ALWAYS, "pause overlay keeps processing while paused")
	EventBus.gameplay_pause_changed.emit(true)
	_expect(overlay.visible, "pause overlay appears on pause")
	EventBus.gameplay_pause_changed.emit(false)
	_expect(not overlay.visible, "pause overlay hides on resume")
	overlay.free()

func _write_raw(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _test_save_recovery() -> void:
	var manager := SaveManagerScript.new()
	var slot: StringName = &"ci_recovery_slot"
	var path := manager.get_save_file_path(slot)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	manager.delete_save(slot)
	var good_old := SaveManagerScript.encode_document({"gen": "old"})
	var good_new := SaveManagerScript.encode_document({"gen": "new"})

	_expect(SaveManagerScript.is_valid_document(good_new), "a complete document is valid")
	_expect(SaveManagerScript.is_valid_document(SaveManagerScript.encode_document({})), "a document with an empty payload is valid")
	_expect(not SaveManagerScript.is_valid_document(good_new.substr(0, good_new.length() / 2)), "a truncated document is invalid")
	_expect(not SaveManagerScript.is_valid_document(""), "an empty file is invalid")

	# Process killed between rename(save -> .bak) and rename(.tmp -> save): no main file.
	_write_raw(path + ".bak", good_old)
	_expect(manager.has_save(slot), "a backup alone counts as a save")
	_expect(manager.load_game(slot).get("gen", "") == "old", "load recovers from the backup when the main file is missing")
	_expect(FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".bak"), "recovery restores the main file")
	manager.delete_save(slot)

	# Corrupt main file with a valid backup.
	_write_raw(path, "{\"schema_version\": 1, \"payload\": {\"gen\"")
	_write_raw(path + ".bak", good_old)
	_expect(manager.load_game(slot).get("gen", "") == "old", "load recovers from the backup when the main file is corrupt")
	_expect(FileAccess.file_exists(path + ".corrupt"), "the corrupt main file is kept for diagnostics")
	manager.delete_save(slot)

	# Complete temporary file with no main file (killed right before the final rename).
	_write_raw(path + ".tmp", good_new)
	_expect(manager.load_game(slot).get("gen", "") == "new", "a complete temporary file is recovered")
	manager.delete_save(slot)

	# A truncated temporary file is never trusted.
	_write_raw(path + ".tmp", good_new.substr(0, 20))
	_expect(manager.load_game(slot).is_empty(), "a truncated temporary file is not recovered")
	manager.delete_save(slot)

	# Nothing valid anywhere.
	_write_raw(path, "garbage")
	_expect(manager.load_game(slot).is_empty(), "an unreadable save without backup loads as empty")
	manager.delete_save(slot)

	# Saving over a corrupt file must not destroy the only good backup.
	_write_raw(path, "garbage")
	_write_raw(path + ".bak", good_old)
	_expect(manager.save_game({"gen": "newest"}, slot) == OK, "saving over a corrupt file succeeds")
	_expect(manager.load_game(slot).get("gen", "") == "newest", "the new save is readable")
	_expect(FileAccess.file_exists(path + ".bak") and SaveManagerScript.is_valid_document(_read_file(path + ".bak")), "a corrupt save does not overwrite a good backup")
	manager.delete_save(slot)

	# Normal overwrite leaves no stray files; delete removes every variant.
	manager.save_game({"gen": 1}, slot)
	manager.save_game({"gen": 2}, slot)
	_expect(manager.load_game(slot).get("gen", 0) == 2, "the latest save wins")
	_expect(not FileAccess.file_exists(path + ".tmp") and not FileAccess.file_exists(path + ".bak"), "a normal save leaves no .tmp or .bak")
	_write_raw(path + ".bak", good_old)
	_write_raw(path + ".tmp", good_new)
	_write_raw(path + ".corrupt", "x")
	_expect(manager.delete_save(slot) == OK, "delete succeeds with leftovers present")
	_expect(not manager.has_save(slot) and manager.load_game(slot).is_empty(), "a deleted slot cannot be resurrected")
	_expect(not FileAccess.file_exists(path + ".tmp") and not FileAccess.file_exists(path + ".corrupt"), "delete removes every variant")
	_expect(manager.get_save_file_path(&"bad slot").is_empty(), "invalid slot names have no path")
	manager.free()


func _read_file(path: String) -> String:
	return FileAccess.get_file_as_string(path)

func _test_hud_is_decoupled_via_eventbus() -> void:
	var hud_scene := load("res://scenes/ui/hud.tscn") as PackedScene
	var player_scene := load("res://scenes/player/player.tscn") as PackedScene
	var root := get_tree().root

	# Player first, HUD later (the arena order): the HUD still gets current values via the refresh request.
	var player := player_scene.instantiate() as PlayerController
	root.add_child(player)
	player.take_damage(30.0)
	var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	weapon.fire()
	var hud := hud_scene.instantiate()
	root.add_child(hud)
	_expect(hud.health_label.text == HUDScript.format_health(70.0, 100.0), "HUD added after the player shows current health")
	_expect(hud.ammo_label.text == HUDScript.format_ammo(weapon.magazine_ammo, weapon.reserve_ammo), "HUD added after the player shows current ammo")

	# Live updates travel through EventBus.
	player.take_damage(20.0)
	_expect(hud.health_label.text == HUDScript.format_health(50.0, 100.0), "HUD follows health changes")
	weapon.reload()
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(hud.ammo_label.text == HUDScript.format_ammo(weapon.magazine_ammo, weapon.reserve_ammo), "HUD follows ammo changes")

	# The weapon can live anywhere under the player: no node path is involved.
	var moved := weapon.get_parent().get_parent()
	weapon.reparent(player.get_node("Head"), false)
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(hud.ammo_label.text == HUDScript.format_ammo(weapon.magazine_ammo, weapon.reserve_ammo), "HUD keeps working when the weapon is moved in the scene tree")
	_expect(moved != null, "weapon was re-parented for the layout-independence check")

	# An enemy's weapon must not drive the player's HUD.
	var enemy := CharacterBody3D.new()
	var camera := Camera3D.new()
	enemy.add_child(camera)
	var enemy_weapon := (load("res://scenes/weapons/pulse_rifle.tscn") as PackedScene).instantiate() as HitscanWeapon
	camera.add_child(enemy_weapon)
	root.add_child(enemy)
	var ammo_text_before: String = hud.ammo_label.text
	enemy_weapon.fire()
	_expect(hud.ammo_label.text == ammo_text_before, "a non-player weapon does not change the HUD")

	# A second HUD instance can be built without any player present.
	hud.free()
	enemy.free()
	player.free()
	var lone := hud_scene.instantiate()
	root.add_child(lone)
	_expect(lone.health_label.text != "", "HUD tolerates the absence of a player")
	lone.free()


func _make_machine(script: GDScript, names: Array[StringName], validate: bool, initial: StringName) -> StateMachine:
	var machine := StateMachineScript.new() as StateMachine
	machine.initial_state = initial
	machine.validate_transitions = validate
	for state_name in names:
		var state := script.new() as FsmState
		state.name = state_name
		machine.add_child(state)
	return machine


func _test_fsm_declared_transitions() -> void:
	var machine := _make_machine(ProbeStateScript, [&"Idle", &"Moving", &"Locked"], true, &"Idle")
	machine.get_node("Idle").allowed_targets.assign([&"Moving"])
	machine.get_node("Moving").allowed_targets.assign([&"Idle"])
	var rejections: Array[String] = []
	machine.transition_rejected.connect(func(from_state: StringName, to_state: StringName, reason: String) -> void: rejections.append("%s>%s:%s" % [from_state, to_state, reason]))
	get_tree().root.add_child(machine)

	_expect(machine.get_node("Moving").actor == machine.get_parent() and machine.get_node("Moving").machine == machine, "states receive their machine and actor")
	_expect(machine.can_transition_to(&"Moving") and not machine.can_transition_to(&"Locked"), "can_transition_to reflects declared targets")
	_expect(not machine.transition_to(&"Locked"), "an undeclared transition is rejected")
	_expect(machine.get_current_state_name() == &"Idle" and machine.get_node("Idle").exit_count == 0, "a rejected transition does not change or exit the state")
	_expect(rejections.size() == 1 and rejections[0].begins_with("Idle>Locked"), "a rejection is reported with its states")
	_expect(machine.transition_to(&"Moving") and machine.transition_to(&"Idle"), "declared transitions are accepted")
	_expect(not machine.transition_to(&"Missing") and rejections.size() == 2, "an unknown state is rejected and reported")
	var problems := machine.validate_graph()
	_expect(problems.size() == 1 and "Locked is unreachable" in problems[0], "validate_graph reports unreachable states")
	machine.get_node("Idle").allowed_targets.assign([&"Moving", &"Typo"])
	_expect("Idle declares unknown target 'Typo'" in machine.validate_graph(), "validate_graph reports unknown targets")
	machine.free()

	var open_machine := _make_machine(ProbeStateScript, [&"A", &"B"], false, &"A")
	get_tree().root.add_child(open_machine)
	_expect(open_machine.transition_to(&"B"), "machines without validation accept any known state (backward compatible)")
	open_machine.free()


func _test_fsm_reentrancy() -> void:
	var machine := _make_machine(ChainStateScript, [&"A", &"B", &"C"], false, &"A")
	machine.get_node("A").chain_to = &"B"
	machine.get_node("B").chain_to = &"C"
	var changes: Array[String] = []
	machine.state_changed.connect(func(previous_state: StringName, current_state: StringName) -> void: changes.append("%s>%s" % [previous_state, current_state]))
	get_tree().root.add_child(machine)
	_expect(machine.get_current_state_name() == &"C", "transitions requested from enter() are queued, not dropped")
	_expect(changes == [">A", "A>B", "B>C"], "chained transitions run in order")
	machine.free()

	var loop := _make_machine(ChainStateScript, [&"Ping", &"Pong"], false, &"Ping")
	loop.get_node("Ping").chain_to = &"Pong"
	loop.get_node("Pong").chain_to = &"Ping"
	var limit_hits: Array[int] = [0]
	loop.transition_rejected.connect(func(_f: StringName, _t: StringName, reason: String) -> void: limit_hits[0] += 1 if reason == "chain limit exceeded" else 0)
	get_tree().root.add_child(loop)
	_expect(limit_hits[0] == 1, "an endless transition chain is cut off and reported")
	_expect(loop.get_current_state_name() in [&"Ping", &"Pong"], "the machine stays usable after a chain limit")
	loop.free()


func _test_player_fsm_graph_and_death() -> void:
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	var machine := player.get_node("StateMachine") as StateMachine
	_expect(machine.validate_transitions and machine.validate_graph().is_empty(), "the player's FSM graph has no unknown or unreachable states")
	_expect(machine.get_current_state_name() == &"Idle", "the player starts Idle")
	_expect(machine.get_node("Idle").actor == player, "player states control the player without walking the tree")

	player.take_damage(player.maximum_health)
	_expect(machine.get_current_state_name() == &"Dead", "lethal damage moves the player FSM to Dead")
	_expect(not machine.transition_to(&"Moving") and not machine.transition_to(&"Idle"), "Dead has no exits")
	var vertical_before := player.velocity.y
	player.dead_step(0.1)
	_expect(player.velocity.y < vertical_before, "a dead player in the air keeps falling")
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


## Cross-subsystem check on the real main scene (lifecycle + HUD + FSM + weapon + touch overlay).
func _test_integrated_main_scene() -> void:
	var main := (load("res://scenes/boot/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	var player := get_tree().get_first_node_in_group("player") as PlayerController
	var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	var machine := player.get_node("StateMachine") as StateMachine
	var hud := main.find_child("HUD", true, false)
	var overlay := main.get_node("PauseOverlay") as PauseOverlay
	var mobile := main.find_child("MobileControls", true, false) as MobileControls
	_expect(GameState.current_phase == GameState.Phase.PLAYING, "main scene boots into PLAYING")
	_expect(hud != null and mobile != null and overlay != null, "main scene contains HUD, touch overlay and pause overlay")
	_expect(hud.health_label.text == HUDScript.format_health(100.0, 100.0) and hud.ammo_label.text == HUDScript.format_ammo(24, 120), "HUD shows initial health and ammo in the real scene")
	_expect(machine.validate_graph().is_empty() and machine.get_current_state_name() == &"Idle", "player FSM is valid and Idle in the real scene")

	# Backgrounding with fire held: paused, input released, overlay shown, gameplay stopped.
	Input.action_press("fire")
	Input.action_press("move_forward", 0.5)
	AppLifecycle.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_expect(get_tree().paused and AppLifecycle.is_paused(), "backgrounding pauses the real scene")
	_expect(not Input.is_action_pressed("fire") and not Input.is_action_pressed("move_forward"), "backgrounding releases input in the real scene")
	_expect(overlay.visible and not player.can_process() and not weapon.can_process() and not machine.can_process(), "overlay shows while player, weapon and FSM stop")
	overlay.get_node("Center/Panel/Resume").pressed.emit()
	_expect(not get_tree().paused and player.can_process(), "the RESUME button resumes the real scene")

	# Death: FSM Dead, weapon locked, HUD updated.
	var magazine := weapon.magazine_ammo
	player.take_damage(1000.0)
	_expect(machine.get_current_state_name() == &"Dead" and not weapon.is_active(), "death sets the Dead state and locks the weapon")
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(weapon.magazine_ammo == magazine, "a dead player cannot fire in the real scene")
	_expect(hud.health_label.text == HUDScript.format_health(0.0, 100.0), "HUD shows zero health after death")

	for action in InputMap.get_actions():
		Input.action_release(action)
	main.free()


func _test_engine_errors_are_logged() -> void:
	var marker := "engine-capture-probe-%d" % Time.get_ticks_usec()
	push_error(marker)
	var occurrences := 0
	var entry: Dictionary = {}
	for line in LogService.get_recent_lines(50):
		if marker in line:
			occurrences += 1
			entry = JSON.parse_string(line)
	_expect(occurrences == 1, "an engine push_error is recorded once in runtime.log")
	_expect(entry.get("context", {}).get("source", "") == "engine" and entry.get("level", "") == "ERROR", "engine errors are tagged source=engine, level ERROR")

	var warning_marker := "engine-warning-probe-%d" % Time.get_ticks_usec()
	push_warning(warning_marker)
	var warning_entry: Dictionary = {}
	for line in LogService.get_recent_lines(50):
		if warning_marker in line:
			warning_entry = JSON.parse_string(line)
	_expect(warning_entry.get("level", "") == "WARNING", "engine warnings are recorded as WARNING")

	var own_marker := "logservice-own-probe-%d" % Time.get_ticks_usec()
	LogService.error(own_marker)
	var own_count := 0
	for line in LogService.get_recent_lines(50):
		if own_marker in line:
			own_count += 1
	_expect(own_count == 1, "a LogService error is not duplicated by the engine capture")

	_expect(LogService.get_recent_lines(3).size() <= 3, "get_recent_lines honours the requested count")
	_expect(not LogService.get_session_id().is_empty(), "the session id is available for diagnostics")

	var overlay := (load("res://scenes/ui/pause_overlay.tscn") as PackedScene).instantiate() as PauseOverlay
	get_tree().root.add_child(overlay)
	EventBus.gameplay_pause_changed.emit(true)
	_expect(overlay.get_node("Center/Panel/LogInfo").text.contains(LogService.get_session_id()), "the pause overlay shows the session id and log path")
	_expect(overlay.copy_log_to_clipboard() > 0, "COPY LOG copies the recent log lines")
	EventBus.gameplay_pause_changed.emit(false)
	overlay.free()


func _expect(condition: bool, description: String) -> void:
	_assertions += 1
	if condition:
		return
	_failures += 1
	push_error("FAILED: %s" % description)
