extends Node
## Lightweight deterministic tests executed by the headless CI runner.
## Run as a scene (res://tests/test_runner.tscn), never with `--script`: in script mode the
## autoloads (LogService, ...) are not resolvable, so scripts that reference them fail to
## compile and their tests are silently skipped.

const GameStateScript = preload("res://scripts/core/game_state.gd")
const SaveManagerScript = preload("res://scripts/core/save_manager.gd")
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
	_test_dead_player_cannot_shoot()
	_test_fsm_declared_transitions()
	_test_fsm_reentrancy()
	_test_player_fsm_graph_and_death()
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


func _expect(condition: bool, description: String) -> void:
	_assertions += 1
	if condition:
		return
	_failures += 1
	push_error("FAILED: %s" % description)
