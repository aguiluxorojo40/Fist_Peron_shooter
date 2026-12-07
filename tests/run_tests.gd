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
	_test_save_recovery()
	_test_dead_player_cannot_shoot()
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


func _expect(condition: bool, description: String) -> void:
	_assertions += 1
	if condition:
		return
	_failures += 1
	push_error("FAILED: %s" % description)
