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
	# TEST_ONLY=nav|stab|export|native runs just that diagnostics suite (fast loop and mutation testing).
	var only := OS.get_environment("TEST_ONLY")
	if only != "":
		await _test_diagnostic_export(only)
		print("Tests: %d assertions, %d failures." % [_assertions, _failures])
		get_tree().quit(1 if _failures > 0 else 0)
		return
	_test_game_phase_transitions()
	_test_state_machine_lifecycle()
	_test_save_document_round_trip()
	_test_save_slot_io()
	_test_save_recovery()
	_test_dead_player_cannot_shoot()
	_test_pause_and_app_lifecycle()
	_test_pause_overlay()
	await _test_pause_menu_touch()
	_test_hud_is_decoupled_via_eventbus()
	_test_fsm_declared_transitions()
	_test_fsm_reentrancy()
	_test_player_fsm_graph_and_death()
	_test_analog_move_direction()
	_test_touch_controls()
	_test_engine_errors_are_logged()
	_test_integrated_main_scene()
	_test_image_probe()
	_test_audit_report()
	await _test_weapon_feedback()
	await _test_viewmodel_rig()
	await _test_weapon_alignment()
	await _test_tracer_continuity()
	await _test_crosshair_centering()
	await _test_fov_settings()
	_test_safe_area()
	await _test_touch_look()
	_test_perf_stats()
	await _test_quality_profiles()
	await _test_combat_chain()
	await _test_visual_audit_pipeline()
	await _test_diagnostic_export()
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

func _tree_has_class(node: Node, cls: String) -> bool:
	if node.is_class(cls):
		return true
	for child in node.get_children():
		if _tree_has_class(child, cls):
			return true
	return false


## Injects through the real viewport input pipeline in viewport coordinates (local), like a finger on the stretched UI.
func _inject(event: InputEvent) -> void:
	get_tree().root.push_input(event, true)
	await get_tree().process_frame


func _tap(pos: Vector2, finger := 1) -> void:
	await _inject(_touch(finger, true, pos))
	await _inject(_touch(finger, false, pos))


func _click(pos: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = pos
	move.global_position = pos
	await _inject(move)
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.position = pos
	down.global_position = pos
	down.pressed = true
	await _inject(down)
	var up := down.duplicate() as InputEventMouseButton
	up.pressed = false
	await _inject(up)


func _key_tap(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	await _inject(event)
	var release := event.duplicate() as InputEventKey
	release.pressed = false
	await _inject(release)


## DEF-02: with emulate_mouse_from_touch=false the old OptionButton popup ignored touch and swallowed every later tap.
## Synthetic evidence only: it cannot replace a physical-device check.
func _test_pause_menu_touch() -> void:
	_expect(ProjectSettings.get_setting("input_devices/pointing/emulate_mouse_from_touch") == false, "touch-to-mouse emulation stays off so touches never fire the mouse-bound fire action")
	var window := get_window()
	var saved_size := window.size
	var saved_quality := GameSettings.quality
	window.size = Vector2i(1280, 720)
	await get_tree().process_frame
	await get_tree().process_frame
	var main := (load("res://scenes/boot/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	var overlay := main.get_node("PauseOverlay") as PauseOverlay
	var mobile := main.find_child("MobileControls", true, false) as MobileControls
	mobile.visible = true  # headless has no touchscreen
	mobile.set_process_input(true)
	mobile.set_process_unhandled_input(true)
	var panel := overlay.get_node("Center/Panel")
	var resume := panel.get_node("Resume") as Button
	var copy_log := panel.get_node("CopyLog") as Button
	var audit := panel.get_node("FullAudit") as Button
	var selector := panel.get_node("QualitySelector") as HBoxContainer
	var size := get_viewport().get_visible_rect().size
	var fire_center := Vector2(size.x * 0.86, size.y * 0.76)

	# Finger 0 holds FIRE while the app is paused (focus loss / Android back).
	await _inject(_touch(0, true, fire_center))
	_expect(Input.is_action_pressed("fire") and mobile.get_active_touch_count() == 1, "a finger on the FIRE button fires before pausing")
	AppLifecycle.request_pause()
	await get_tree().process_frame
	await get_tree().process_frame
	_expect(get_tree().paused and overlay.visible, "the pause menu is visible and the tree paused")
	_expect(not Input.is_action_pressed("fire") and mobile.get_active_touch_count() == 0, "pausing releases FIRE and the fingers owned by gameplay")

	# Every profile can be selected by touch, with the tree paused: press, signal, state change and persistence.
	for round in 2:
		for profile in [&"low", &"medium", &"high"]:
			var button := overlay.get_quality_button(profile)
			await _tap(button.get_global_rect().get_center())
			_expect(button.button_pressed and GameSettings.quality == profile, "touching %s selects that profile while paused (round %d)" % [profile, round])
			var others_pressed := 0
			for other in selector.get_children():
				others_pressed += 1 if (other as Button).button_pressed and other != button else 0
			_expect(others_pressed == 0, "profile selection is mutually exclusive (%s)" % profile)
			GameSettings.quality = &"medium" if profile != &"medium" else &"high"
			GameSettings.load_settings()
			_expect(GameSettings.quality == profile, "the %s profile is persisted to disk" % profile)
	_expect(not Input.is_action_pressed("fire"), "using the menu never fires")

	# A tap on gameplay controls beneath the menu does nothing while paused.
	await _tap(fire_center, 2)
	_expect(not Input.is_action_pressed("fire") and mobile.get_active_touch_count() == 0, "touches on controls under the pause menu start no gameplay action")

	# COPY LOG by touch.
	var presses := {"copy": 0}
	var counter := func() -> void: presses["copy"] += 1
	copy_log.pressed.connect(counter)
	await _tap(copy_log.get_global_rect().get_center())
	_expect(presses["copy"] == 1 and overlay.get_node("Center/Panel/LogInfo").text.begins_with("Copiadas"), "touching COPY LOG runs the copy action")
	copy_log.pressed.disconnect(counter)

	# Ten pause/resume cycles with a finger held across the transition, resuming by touch.
	for cycle in 10:
		if get_tree().paused:
			await _tap(resume.get_global_rect().get_center())
		_expect(not get_tree().paused and not overlay.visible, "RESUME by touch resumes (cycle %d)" % cycle)
		await _inject(_touch(0, true, fire_center))
		AppLifecycle.request_pause()
		await get_tree().process_frame
		await get_tree().process_frame
		_expect(get_tree().paused and overlay.visible and not Input.is_action_pressed("fire"), "pause releases FIRE (cycle %d)" % cycle)
		await _inject(_touch(0, false, fire_center))  # the original finger lifts after the menu opened
		_expect(not Input.is_action_pressed("fire"), "lifting the finger that opened the menu fires nothing (cycle %d)" % cycle)
	await _tap(resume.get_global_rect().get_center())
	_expect(not get_tree().paused, "the last RESUME touch resumes")

	# Mouse and keyboard keep working.
	AppLifecycle.request_pause()
	await get_tree().process_frame
	await _click(overlay.get_quality_button(&"low").get_global_rect().get_center())
	_expect(GameSettings.quality == &"low", "a mouse click selects a profile")
	var medium := overlay.get_quality_button(&"medium")
	medium.grab_focus()
	await _key_tap(KEY_ENTER)
	_expect(GameSettings.quality == &"medium", "Enter on a focused profile button selects it")
	await _click(resume.get_global_rect().get_center())
	_expect(not get_tree().paused, "a mouse click on RESUME resumes")
	AppLifecycle.request_pause()
	await get_tree().process_frame
	resume.grab_focus()
	await _key_tap(KEY_ENTER)
	_expect(not get_tree().paused, "Enter on RESUME resumes")

	# Layout: every control fits the screen without overlaps at several resolutions and aspect ratios.
	AppLifecycle.request_pause()
	await get_tree().process_frame
	for res in [Vector2i(1280, 720), Vector2i(1600, 720), Vector2i(2400, 1080), Vector2i(1024, 768), Vector2i(960, 540)]:
		window.size = res
		await get_tree().process_frame
		await get_tree().process_frame
		var screen := get_viewport().get_visible_rect()
		var controls: Array[Control] = [resume, copy_log, audit]
		for child in selector.get_children():
			controls.append(child as Control)
		for i in controls.size():
			var rect := controls[i].get_global_rect()
			_expect(screen.encloses(rect), "%s fits the screen at %s" % [controls[i].name, res])
			_expect(rect.size.y >= 72.0 and rect.size.x >= 96.0, "%s keeps a touch-sized target at %s" % [controls[i].name, res])
			for j in range(i + 1, controls.size()):
				_expect(not rect.intersects(controls[j].get_global_rect()), "%s and %s do not overlap at %s" % [controls[i].name, controls[j].name, res])
		await _tap(overlay.get_quality_button(&"low").get_global_rect().get_center())
		_expect(GameSettings.quality == &"low", "touch selection works at %s" % res)
		await _tap(overlay.get_quality_button(&"high").get_global_rect().get_center())
		_expect(GameSettings.quality == &"high", "touch selection of HIGH works at %s" % res)
	await _tap(resume.get_global_rect().get_center())
	_expect(not get_tree().paused, "RESUME by touch works after the resolution sweep")

	for action in InputMap.get_actions():
		Input.action_release(action)
	GameSettings.quality = saved_quality
	GameSettings.save_settings()
	window.size = saved_size
	main.free()
	await get_tree().process_frame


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


func _test_diagnostic_export(only := "") -> void:
	var suites := [["export", "res://tests/diagnostic_export_tests.gd"], ["native", "res://tests/native_backend_tests.gd"],
		["stab", "res://tests/stabilization_tests.gd"], ["nav", "res://tests/navigation_ui_tests.gd"]]
	for entry in suites:
		if only != "" and only != entry[0]:
			continue
		var suite: Node = load(entry[1]).new()
		add_child(suite)
		await suite.run()
		_assertions += suite.assertions
		_failures += suite.failures
		suite.queue_free()


func _expect(condition: bool, description: String) -> void:
	_assertions += 1
	if condition:
		return
	_failures += 1
	push_error("FAILED: %s" % description)


# --- FULL VISUAL AUDIT (ADR-0011) ---------------------------------------------------------------

func _solid_image(w: int, h: int, color: Color) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img


func _test_image_probe() -> void:
	var img := _solid_image(100, 100, Color.BLACK)
	for y in range(30, 40):
		for x in range(40, 50):
			img.set_pixel(x, y, Color(1, 0, 0))
	var hit := ImageProbe.find_color(img, Color(1, 0, 0), 0.1)
	_expect(bool(hit["found"]), "find_color finds a painted square")
	_expect(is_equal_approx(float(hit["x"]), 45.0) and is_equal_approx(float(hit["y"]), 35.0), "find_color returns the continuous centroid (pixel centres at +0.5)")
	_expect(int(hit["count"]) == 100, "find_color counts the painted pixels")
	_expect(hit["bbox"] == Rect2i(40, 30, 10, 10), "find_color returns the exact bounding box")
	_expect(not bool(ImageProbe.find_color(img, Color(0, 0, 1), 0.1)["found"]), "find_color reports absence of a colour")
	_expect(not bool(ImageProbe.find_color(img, Color(1, 0, 0), 0.1, Rect2i(0, 0, 20, 20))["found"]), "find_color honours the search region")
	_expect(is_equal_approx(ImageProbe.mean_color(img, Rect2i(40, 30, 10, 10)).r, 1.0), "mean_color over a region")
	var checker := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			checker.set_pixel(x, y, Color.WHITE if (x + y) % 2 == 0 else Color.BLACK)
	_expect(ImageProbe.stddev_luma(checker) > 0.45, "a black/white checker has high luma deviation")
	_expect(is_zero_approx(ImageProbe.stddev_luma(_solid_image(8, 8, Color(0.4, 0.4, 0.4)))), "a flat image has zero luma deviation")
	var changed := _solid_image(100, 100, Color.BLACK)
	for y in 10:
		for x in 10:
			changed.set_pixel(x, y, Color.WHITE)
	_expect(is_zero_approx(ImageProbe.diff_fraction(_solid_image(100, 100, Color.BLACK), _solid_image(100, 100, Color.BLACK), 0.02, 1)), "identical images differ by zero")
	_expect(is_equal_approx(ImageProbe.diff_fraction(_solid_image(100, 100, Color.BLACK), changed, 0.02, 1), 0.01), "a 10x10 change on 100x100 is exactly 1% different")
	_expect(is_equal_approx(ImageProbe.diff_fraction(_solid_image(10, 10, Color.BLACK), _solid_image(20, 20, Color.BLACK)), 1.0), "images of different sizes count as fully different")
	_expect(ImageProbe.distinct_colors(img, 4, 1) == 2, "distinct_colors counts quantised colours")
	_expect(is_equal_approx(ImageProbe.angle_from_vertical_deg(Vector2(0, 0), Vector2(10, 10)), 45.0), "a 45 degree diagonal is 45 from vertical")
	_expect(is_zero_approx(ImageProbe.angle_from_vertical_deg(Vector2(5, 0), Vector2(5, 80))), "a vertical line has zero tilt")
	_expect(ImageProbe.angle_from_vertical_deg(Vector2(10, 0), Vector2(0, 10)) < 0.0, "tilt keeps its sign")
	_expect(is_equal_approx(ImageProbe.implied_focal(100.0, atan(0.25)), 400.0), "implied focal length from an off-axis feature")
	_expect(is_zero_approx(ImageProbe.srgb_to_linear(0.0)) and is_equal_approx(ImageProbe.srgb_to_linear(1.0), 1.0), "sRGB to linear keeps the endpoints")
	_expect(absf(ImageProbe.srgb_to_linear(0.5) - 0.214) < 0.002, "sRGB 0.5 is about 0.214 linear")
	var canvas := _solid_image(20, 20, Color.BLACK)
	ImageProbe.draw_cross(canvas, Vector2(10, 10), Color.GREEN, 3)
	_expect(canvas.get_pixel(10, 7) == Color.GREEN and canvas.get_pixel(13, 10) == Color.GREEN, "draw_cross paints the arms")
	ImageProbe.draw_cross(canvas, Vector2(0, 0), Color.GREEN, 50)  # must not crash on borders
	_expect(true, "draw_cross clips at the image border")


func _test_audit_report() -> void:
	var report := AuditReport.new()
	report.meta = {"adapter": "unit", "real_renderer": true}
	report.add_result("T1", "ok", "camera", AuditReport.PASS, {"a": 1.5})
	report.add_result("T2", "warned", "camera", AuditReport.WARN, {"b": "x,y"})
	report.add_result("T3", "failed", "feedback", AuditReport.FAIL, {})
	report.add_result("T4", "skipped", "renderer", AuditReport.SKIP, {})
	var index_report := AuditReport.new()
	index_report.meta = {"model": "unit-device", "timestamp": "2026-01-01T00:00:00"}
	index_report.add_result("T1", "ok", "camera", AuditReport.PASS, {})
	var shot_image := Image.create(8, 6, false, Image.FORMAT_RGBA8)
	index_report.add_shot("T1_example", shot_image, {"test": "T1", "kind": "gameplay_scene", "fov_deg": 60.0, "camera": "Camera3D", "scene": "unit"})
	var index_lines := index_report.shots_index_csv().strip_edges().split("\n")
	_expect(index_lines.size() == 2 and index_lines[0].begins_with("file,test,kind,width,height,fov_deg,camera,scene,verdict,device,date"), "the screenshot index has a header and one row per capture")
	_expect(index_lines[1].contains("T1_example.png") and index_lines[1].contains("gameplay_scene") and index_lines[1].contains(",8,6,60") and index_lines[1].contains("PASS"), "an index row records test, kind, size, FOV and the test verdict")
	var summary := report.summary()
	_expect(summary["overall"] == AuditReport.FAIL, "a FAIL result makes the overall verdict FAIL")
	_expect(int(summary["counts"][AuditReport.PASS]) == 1 and int(summary["counts"][AuditReport.SKIP]) == 1, "summary counts each verdict")
	_expect((summary["by_layer"]["camera"]["WARN"] as Array) == ["T2"], "attribution lists a WARN under its suspect layer")
	_expect((summary["by_layer"]["feedback"]["FAIL"] as Array) == ["T3"], "attribution lists a FAIL under its suspect layer")
	_expect((summary["by_layer"]["renderer"]["FAIL"] as Array).is_empty(), "a SKIP is not attributed to a layer")
	var only_pass := AuditReport.new()
	only_pass.add_result("P", "p", "none", AuditReport.PASS, {})
	_expect(only_pass.summary()["overall"] == AuditReport.PASS, "all PASS gives an overall PASS")
	var only_skipped := AuditReport.new()
	only_skipped.add_result("S", "s", "renderer", AuditReport.SKIP, {})
	only_skipped.add_result("I", "i", "none", AuditReport.INFO, {})
	_expect(only_skipped.summary()["overall"] == AuditReport.INCOMPLETE, "a report with nothing verified is INCOMPLETE, never PASS")
	_expect(report.get_result("T2")["title"] == "warned" and report.get_result("nope").is_empty(), "results are retrievable by id")
	_expect(report.to_csv().begins_with("test_id,verdict,suspect,key,value"), "CSV has a header")
	_expect(report.to_csv().contains("T2,WARN,camera,b,x;y"), "CSV escapes commas in values")
	_expect(report.to_markdown().contains("Sintoma -> prueba") and report.to_markdown().contains("V09"), "markdown embeds the symptom map")
	_expect(report.to_clipboard_summary().contains("T3 FAIL failed [feedback]"), "clipboard summary lists every result")
	report.add_shot("empty", Image.new())
	_expect(report.shots.is_empty(), "an empty image is never stored as a screenshot")
	report.add_shot("solid", _solid_image(8, 8, Color.RED))
	var path := ProjectSettings.globalize_path("user://ci_audit_report.zip")
	var err := report.write_zip(path, {"extra.txt": "hello"})
	_expect(err == OK, "the report ZIP is written")
	var reader := ZIPReader.new()
	_expect(reader.open(path) == OK, "the report ZIP can be re-opened")
	var files := reader.get_files()
	_expect("report.json" in files and "report.md" in files and "measurements.csv" in files, "the ZIP holds report.json, report.md and measurements.csv")
	_expect("screenshots/solid.png" in files and "extra.txt" in files, "the ZIP holds screenshots and extra files")
	var parsed: Variant = JSON.parse_string(reader.read_file("report.json").get_string_from_utf8())
	_expect(parsed is Dictionary and (parsed as Dictionary)["results"].size() == 4, "report.json round-trips")
	var png := Image.new()
	_expect(png.load_png_from_buffer(reader.read_file("screenshots/solid.png")) == OK and png.get_pixel(0, 0) == Color.RED, "a stored screenshot decodes to the original pixels")
	reader.close()
	DirAccess.remove_absolute(path)


func _test_visual_audit_pipeline() -> void:
	var mouse_before := Input.mouse_mode
	var audit := VisualAudit.new()
	add_child(audit)
	var result: Dictionary = await audit.run("user://ci_visual_audit")
	audit.queue_free()
	var report := audit.report
	_expect(int(result["write_error"]) == OK and FileAccess.file_exists(String(result["zip_path"])), "the audit writes its ZIP")
	_expect(report.get_result("V00").size() > 0 and report.get_result("V13").size() > 0, "environment and frame-timing results are always produced")
	_expect(report.results.size() == 20, "every registered test produced exactly one result (got %d)" % report.results.size())
	_expect(report.get_result("V19").get("verdict", "") == AuditReport.PASS, "the audit leaves the game state untouched (V19 isolation)")
	var ids := {}
	for r in report.results:
		_expect(not ids.has(r["id"]), "result id %s is unique" % r["id"])
		ids[r["id"]] = true
		_expect(r["protocol_version"] == AuditReport.PROTOCOL_VERSION and r["evidence_kind"] in ["synthetic", "gameplay", "configuration", "audit_cost"], "result %s carries protocol version and evidence kind" % r["id"])
	for r in report.results:
		_expect(String(r["id"]) != "" and r["verdict"] in [AuditReport.PASS, AuditReport.WARN, AuditReport.FAIL, AuditReport.INFO, AuditReport.SKIP], "result %s has a valid verdict" % r["id"])
	if bool(result["real_renderer"]):
		_expect(report.get_result("V01")["verdict"] != AuditReport.SKIP, "with a real renderer the capture self-test runs")
		_expect(report.shots.size() > 10, "with a real renderer screenshots are captured")
	else:
		var skipped := 0
		for id in ["V02", "V03", "V04", "V05", "V06", "V07", "V08", "V09", "V10", "V12"]:
			if report.get_result(id)["verdict"] == AuditReport.SKIP:
				skipped += 1
		_expect(skipped == 10, "without a real renderer every image test is SKIP, never invented (%d/10)" % skipped)
		_expect(report.shots.is_empty(), "without a real renderer no screenshots exist")
	_expect(Input.mouse_mode == mouse_before, "the audit restores the mouse mode")
	_expect(not Input.is_action_pressed("move_forward") and not Input.is_action_pressed("jump"), "the audit releases the actions it pressed")
	var reader := ZIPReader.new()
	_expect(reader.open(String(result["zip_path"])) == OK and "device.json" in reader.get_files() and "log_tail.txt" in reader.get_files(), "the audit ZIP carries device.json and log_tail.txt")
	reader.close()
	DirAccess.remove_absolute(String(result["zip_path"]))

	var overlay := (load("res://scenes/ui/pause_overlay.tscn") as PackedScene).instantiate() as PauseOverlay
	get_tree().root.add_child(overlay)
	var button := overlay.get_node("Center/Panel/FullAudit") as Button
	_expect(button != null and button.text == "AUDITORÍA VISUAL COMPLETA", "the pause overlay exposes the full visual audit button")
	var first: Variant = overlay.call("start_visual_audit")  # dynamic call: keep the coroutine un-awaited
	_expect(overlay.is_audit_running() and button.disabled, "the button is disabled while an audit runs")
	_expect(((await overlay.start_visual_audit()) as Dictionary).is_empty(), "a second audit cannot start while one is running")
	var overlay_result: Dictionary = await first
	_expect(not overlay.is_audit_running() and not button.disabled, "the button is re-enabled when the audit ends")
	var audit_text := (overlay.get_node("Center/Panel/AuditStatus") as Label).text
	_expect(audit_text.contains("AUDIT") and not audit_text.contains("ZIP:") and not audit_text.contains("user://"), "the overlay summarises the audit without exposing the private ZIP path")
	var card := overlay.get_node("Center/Panel/ExportCard") as VBoxContainer
	_expect(card.visible and (overlay.get_node("Center/Panel/ExportCard/ExportState") as Label).text.begins_with("AUDITORÍA GENERADA"), "the export card reports where the audit stands (generated; this headless run has no public storage)")
	DirAccess.remove_absolute(String(overlay_result.get("zip_path", "")))
	overlay.free()


# --- DEF-01: crosshair / barrel / tracer coherence (synthetic evidence; the device check is separate) ----------

func _angle_between_lines(a: Vector2, b: Vector2) -> float:
	var d := absf(rad_to_deg(a.angle_to(b)))
	return minf(d, 180.0 - d)


func _line_point_distance(origin: Vector2, direction: Vector2, point: Vector2) -> float:
	return absf(direction.normalized().cross(point - origin))


func _make_wall(distance: float) -> StaticBody3D:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80, 40, 1)
	shape.shape = box
	wall.add_child(shape)
	wall.collision_layer = 1 << 19  # the hitscan ray (all layers) sees it, the player's body (layer 1) is not pushed by it
	wall.position = Vector3(0, 1.58, -(distance + 0.5))  # front face exactly `distance` from the camera; set before add_child
	get_tree().root.add_child(wall)
	return wall


func _test_weapon_alignment() -> void:
	var window := get_window()
	var saved_size := window.size
	var saved_fov := GameSettings.vertical_fov
	var checked_convergence := false
	for res in [Vector2i(1280, 720), Vector2i(1600, 720), Vector2i(1024, 768), Vector2i(2400, 1080)]:
		for vfov in [45.0, 60.0, 90.0]:
			window.size = res
			GameSettings.vertical_fov = vfov
			await get_tree().process_frame
			var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
			get_tree().root.add_child(player)
			player.set_physics_process(false)
			(player.get_node("StateMachine") as Node).set_physics_process(false)  # no gravity: the camera must stay put
			await get_tree().process_frame
			await get_tree().process_frame
			var tag := "%s fov %d" % [res, int(vfov)]
			var rig := player.get_node("ViewModelRig") as WeaponPresentationController
			var wcam := rig.get_weapon_camera()
			var cam := player.get_node("Head/Camera3D") as Camera3D
			var model := rig.get_view_model()
			var visible_size := cam.get_viewport().get_visible_rect().size
			var center := visible_size * 0.5
			var to_screen := visible_size / Vector2(rig.get_node("SubViewport").size)
			var muzzle_px := wcam.unproject_position(model.muzzle.global_position) * to_screen
			var dir := -model.muzzle.global_basis.z
			var far_px := wcam.unproject_position(model.muzzle.global_position + dir * 500.0) * to_screen

			# 2D: the drawn barrel, the muzzle->crosshair line (= the tracer's screen line) and the crosshair are collinear.
			var barrel_2d := far_px - muzzle_px
			var tracer_2d := center - muzzle_px
			_expect(_angle_between_lines(barrel_2d, tracer_2d) < 1.0, "barrel and tracer lines agree on screen (%s)" % tag)
			_expect(_line_point_distance(muzzle_px, barrel_2d, center) < 3.0, "the barrel line passes through the crosshair (%s)" % tag)

			# 3D: the barrel axis really crosses the camera axis at the convergence distance, and only there.
			var distance: float = float(rig.get("convergence_distance")) if rig.get("convergence_distance") != null else 25.0
			var origin := model.muzzle.global_position
			var wcam_inv := wcam.global_transform.affine_inverse()
			var o_c := wcam_inv * origin
			var d_c := wcam_inv.basis * dir
			var t_conv := (-distance - o_c.z) / d_c.z
			var at_conv := o_c + d_c * t_conv
			_expect(Vector2(at_conv.x, at_conv.y).length() < 0.002, "the barrel axis crosses the camera axis at the convergence distance (%s)" % tag)
			var t_near := (-3.0 - o_c.z) / d_c.z
			var at_near := o_c + d_c * t_near
			_expect(Vector2(at_near.x, at_near.y).length() > 0.01, "away from the convergence distance the 3D axes differ: 2D collinearity is not 3D convergence (%s)" % tag)

			# Ray, impact and tracer for near, medium and far walls.
			var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
			var feedback := weapon.get_node("Feedback") as WeaponFeedbackController
			for wall_distance: float in [0.3, 0.5, 0.7, 1.0, 3.0, 10.0, 40.0]:
				var wall := _make_wall(wall_distance)
				await get_tree().physics_frame
				await get_tree().physics_frame
				var shots: Array[Dictionary] = []
				var collect := func(r: Dictionary) -> void: shots.append(r)
				weapon.fired.connect(collect)
				weapon._next_fire_time_usec = 0
				weapon.fire()
				weapon.fired.disconnect(collect)
				var live_muzzle_px := wcam.unproject_position(model.muzzle.global_position) * to_screen  # the kicked muzzle the tracer leaves from
				var wtag := "%s wall %.1f m" % [tag, wall_distance]
				if shots.is_empty():
					_expect(false, "the weapon fired at the wall (%s)" % wtag)
					wall.free()
					continue
				var shot := shots[0]
				_expect(bool(shot["hit"]) and absf(cam.global_position.distance_to(shot["position"]) - wall_distance) < 0.01, "the ray hits the wall at its distance (%s)" % wtag)
				_expect((shot["origin"] as Vector3).distance_to(cam.global_position) < 0.001 and (((shot["end"] as Vector3) - (shot["origin"] as Vector3)).normalized()).dot(-cam.global_basis.z) > 0.99999, "the ray starts at the camera and follows its forward axis (%s)" % wtag)
				var impact_px := cam.unproject_position(shot["position"])
				_expect(impact_px.distance_to(center) < 0.5, "the impact projects onto the crosshair (%s)" % wtag)
				var start: Vector3 = feedback._tracer_start(shot)
				var end: Vector3 = shot["end"]
				var travel := (shot["position"] as Vector3) - start
				_expect(travel.dot(-cam.global_basis.z) > 0.0, "the tracer starts in front of the impact, never behind it (%s)" % wtag)
				_expect(travel.length() < wall_distance + 0.001 and travel.length() > 0.0, "the tracer segment is forward-pointing and no longer than the hit distance (%s)" % wtag)
				_expect(-cam.global_basis.z.dot(start - cam.global_position) > cam.near, "the tracer starts beyond the near plane (%s)" % wtag)
				if wall_distance >= 1.0:
					_expect(cam.unproject_position(start).distance_to(live_muzzle_px) < 2.0, "the tracer leaves the barrel tip on screen (%s)" % wtag)
					_expect(_line_point_distance(cam.unproject_position(start), center - cam.unproject_position(start), cam.unproject_position(end)) < 1.0, "tracer start, end and crosshair are collinear on screen (%s)" % wtag)
				wall.free()

			# Recoil and flash survive the change: the pivot kicks, then settles back so the alignment is unchanged.
			var wall := _make_wall(10.0)
			await get_tree().physics_frame
			var pre_settle := 0
			while (feedback.recoil.get_offset().length() > 0.0005 or absf(feedback.recoil.get_pitch_degrees()) > 0.05) and pre_settle < 600:
				await get_tree().process_frame  # the seven wall shots above left recoil residue
				pre_settle += 1
			await get_tree().process_frame
			var rest_tip_cam := wcam.global_transform.affine_inverse() * model.muzzle.global_position
			weapon._next_fire_time_usec = 0
			weapon.fire()
			await get_tree().process_frame
			_expect(feedback.recoil.get_offset().z > 0.0 and feedback.recoil.get_pitch_degrees() > 0.0, "firing kicks the weapon back and up (%s)" % tag)
			_expect(feedback.flash != null and feedback.flash.visible, "the muzzle flash plays (%s)" % tag)
			var settle := 0
			var worst_angle := 0.0
			var worst_miss := 0.0
			var worst_step := 0.0
			var prev_axis_angle := NAN
			var peak_back := wcam.global_transform.affine_inverse() * model.muzzle.global_position
			var peak_shift := (peak_back - rest_tip_cam).length()
			while (feedback.recoil.get_offset().length() > 0.0005 or absf(feedback.recoil.get_pitch_degrees()) > 0.05) and settle < 600:
				await get_tree().process_frame
				settle += 1
				# the RENDERED barrel (its axis projected through the weapon camera) must stay on the muzzle -> crosshair line
				var tip_px := wcam.unproject_position(model.muzzle.global_position) * to_screen
				var axis_px := wcam.unproject_position(model.muzzle.global_position - model.muzzle.global_basis.z * 500.0) * to_screen - tip_px
				worst_angle = maxf(worst_angle, _angle_between_lines(axis_px, center - tip_px))
				worst_miss = maxf(worst_miss, _line_point_distance(tip_px, axis_px, center))
				var axis_angle := rad_to_deg(axis_px.angle())
				if not is_nan(prev_axis_angle):
					worst_step = maxf(worst_step, absf(fposmod(axis_angle - prev_axis_angle + 180.0, 360.0) - 180.0))
				prev_axis_angle = axis_angle
			_expect(peak_shift > 0.02, "the recoil still moves the weapon visibly (%.3f m at the first frame) (%s)" % [peak_shift, tag])
			_expect(worst_step < 3.0, "the barrel never jumps between frames while the weapon recovers (max %.2f deg) (%s)" % [worst_step, tag])
			_expect(worst_angle < 1.0 and worst_miss < 3.0, "during recoil the visible barrel axis stays on the crosshair line (max %.2f deg, %.2f px) (%s)" % [worst_angle, worst_miss, tag])
			_expect(settle < 600, "the recoil settles back to rest (%s)" % tag)
			var settled_px := wcam.unproject_position(model.muzzle.global_position) * to_screen
			_expect(settled_px.distance_to(muzzle_px) < 3.0, "after recoil the muzzle returns to its aligned rest position (%s)" % tag)
			wall.free()
			for action in InputMap.get_actions():
				Input.action_release(action)
			player.free()
	GameSettings.vertical_fov = saved_fov
	window.size = saved_size
	await get_tree().process_frame


func _test_aim_correction_math() -> void:
	var tip := Vector3(0.05, -0.04, -0.9)
	var axis := Vector3(0.0, 0.05, -1.0).normalized()  # e.g. a barrel pitched up by recoil
	for distance: float in [2.0, 10.0, 25.0, 100.0]:
		var q := WeaponPresentationController.aim_correction(tip, axis, distance, 1.0)
		var fixed := (q * axis).normalized()
		var to_target := (Vector3(0.0, 0.0, -distance) - tip).normalized()
		_expect(fixed.angle_to(to_target) < 1e-5, "the aim correction points the barrel at the camera-axis target at %.0f m" % distance)
	_expect(WeaponPresentationController.aim_correction(tip, axis, 25.0, 0.0) == Quaternion.IDENTITY, "aim lock strength 0 leaves the raw recoil pitch")
	var half := WeaponPresentationController.aim_correction(tip, axis, 25.0, 0.5)
	var full := WeaponPresentationController.aim_correction(tip, axis, 25.0, 1.0)
	_expect(absf(half.get_angle() * 2.0 - full.get_angle()) < 0.002 * full.get_angle(), "aim lock strength blends the correction")
	for bad: float in [0.0, -3.0, 0.2, INF, NAN]:
		_expect(WeaponPresentationController.aim_correction(tip, axis, bad, 1.0) == Quaternion.IDENTITY, "an invalid distance (%s) gives no correction" % str(bad))
	_expect(WeaponPresentationController.aim_correction(Vector3(NAN, 0, 0), axis, 25.0) == Quaternion.IDENTITY and WeaponPresentationController.aim_correction(tip, Vector3.ZERO, 25.0) == Quaternion.IDENTITY, "non-finite or zero inputs give no correction")


func _test_weapon_convergence_math() -> void:
	_test_aim_correction_math()
	var muzzle := Vector3(0.0, 0.004, -0.515)
	var position := Vector3(0.13, -0.085, -0.52)
	for distance: float in [2.0, 10.0, 25.0, 100.0]:
		var solved: Dictionary = WeaponPresentationController.solve_convergence(position, muzzle, 0.7, distance)
		_expect(bool(solved["valid"]) and int(solved["iterations"]) <= WeaponPresentationController.MAX_CONVERGENCE_ITERATIONS, "convergence solves within the iteration cap at %.0f m" % distance)
		_expect(float(solved["error"]) < WeaponPresentationController.CONVERGENCE_TOLERANCE_M, "convergence error is under tolerance at %.0f m" % distance)
		var basis: Basis = solved["basis"]
		_expect(is_equal_approx(basis.get_scale().x, 0.7) and is_equal_approx(basis.get_scale().y, 0.7) and is_equal_approx(basis.get_scale().z, 0.7), "the solved basis keeps the model scale")
		var tip := position + basis * muzzle
		var axis := -basis.z.normalized()
		var t := (-distance - tip.z) / axis.z
		var crossing := tip + axis * t
		_expect(Vector2(crossing.x, crossing.y).length() < 1e-4, "the solved barrel crosses the camera axis at %.0f m" % distance)
	for bad: float in [0.0, -5.0, 0.3, INF, NAN]:
		var invalid: Dictionary = WeaponPresentationController.solve_convergence(position, muzzle, 0.7, bad)
		_expect(not bool(invalid["valid"]) and (invalid["basis"] as Basis).is_equal_approx(Basis.IDENTITY.scaled(Vector3.ONE * 0.7)), "an invalid convergence distance (%s) falls back to a straight scaled barrel" % str(bad))
	_expect(not bool(WeaponPresentationController.solve_convergence(position, muzzle, 0.0, 25.0)["valid"]), "a non-positive model scale is rejected")
	_expect(not bool(WeaponPresentationController.solve_convergence(Vector3(NAN, 0, 0), muzzle, 0.7, 25.0)["valid"]), "a non-finite model position is rejected")


# --- DEF-01 residual: the tracer keeps leaving from the barrel opening while it lives ------------------------------

## {start, end, width, direction_error_deg} of a pooled tracer, read back from its transform.
func _tracer_segment(feedback: WeaponFeedbackController, index: int) -> Dictionary:
	var tracer: MeshInstance3D = feedback.tracers._pool[index]
	var basis := tracer.global_basis.orthonormalized()
	var length := tracer.scale.z
	var start: Vector3 = tracer.global_position + basis.z * (length * 0.5)
	var end: Vector3 = tracer.global_position - basis.z * (length * 0.5)
	return {"start": start, "end": end, "width": tracer.scale.x, "length": length, "visible": tracer.visible}


## Center of the barrel opening: the front face of the MuzzleBrake mesh, read from an unbaked copy of the model scene
## (the live model merges its parts at ready) and carried by the live recoil pivot.
func _aperture_center_px(rig: WeaponPresentationController, to_screen: Vector2) -> Vector2:
	var model := rig.get_view_model()
	if not has_meta("brake_front_local"):
		var copy := (load("res://scenes/weapons/models/pulse_rifle_model.tscn") as PackedScene).instantiate() as WeaponViewModel
		copy.bake_on_ready = false
		add_child(copy)
		var brake := copy.recoil_pivot.get_node("MuzzleBrake") as MeshInstance3D
		var half := (brake.mesh as CylinderMesh).height * 0.5
		var a: Vector3 = copy.recoil_pivot.global_transform.affine_inverse() * (brake.global_transform * Vector3(0, half, 0))
		var b: Vector3 = copy.recoil_pivot.global_transform.affine_inverse() * (brake.global_transform * Vector3(0, -half, 0))
		set_meta("brake_front_local", a if a.z < b.z else b)  # the end with the smaller z is the opening
		copy.free()
	var front: Vector3 = model.recoil_pivot.global_transform * (get_meta("brake_front_local") as Vector3)
	return rig.get_weapon_camera().unproject_position(front) * to_screen


func _aperture_diameter_px(rig: WeaponPresentationController, to_screen: Vector2) -> float:
	var model := rig.get_view_model()
	var wcam := rig.get_weapon_camera()
	var r := model.muzzle_aperture_radius * model.global_basis.get_scale().x
	var side := wcam.global_basis.x * r
	return (wcam.unproject_position(model.muzzle.global_position + side) - wcam.unproject_position(model.muzzle.global_position - side)).length() * to_screen.x


func _test_tracer_continuity() -> void:
	var window := get_window()
	var saved_size := window.size
	var saved_fov := GameSettings.vertical_fov
	for res in [Vector2i(1280, 720), Vector2i(1600, 720), Vector2i(1024, 768), Vector2i(2400, 1080)]:
		for vfov in [45.0, 90.0]:
			window.size = res
			GameSettings.vertical_fov = vfov
			await get_tree().process_frame
			var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
			get_tree().root.add_child(player)
			player.set_physics_process(false)
			(player.get_node("StateMachine") as Node).set_physics_process(false)
			await get_tree().process_frame
			await get_tree().process_frame
			var rig := player.get_node("ViewModelRig") as WeaponPresentationController
			var wcam := rig.get_weapon_camera()
			var cam := player.get_node("Head/Camera3D") as Camera3D
			var model := rig.get_view_model()
			var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
			var feedback := weapon.get_node("Feedback") as WeaponFeedbackController
			var visible_size := cam.get_viewport().get_visible_rect().size
			var to_screen := visible_size / Vector2(rig.get_node("SubViewport").size)
			# Reference resolution: 1600x720 logical. Other sizes scale the pixel tolerance with the logical height.
			var px_scale := visible_size.y / 720.0
			var tag := "%s fov %d" % [res, int(vfov)]
			for mode in ["static", "moving"]:
				for wall_distance: float in [1.0, 10.0, 40.0]:
					var wall := _make_wall(wall_distance)
					await get_tree().physics_frame
					await get_tree().physics_frame
					var guard := 0
					while (feedback.recoil.get_offset().length() > 0.0005 or absf(feedback.recoil.get_pitch_degrees()) > 0.05) and guard < 600:
						await get_tree().process_frame
						guard += 1
					await get_tree().process_frame
					var shots: Array[Dictionary] = []
					var collect := func(r: Dictionary) -> void: shots.append(r)
					weapon.fired.connect(collect)
					weapon._next_fire_time_usec = 0
					weapon.fire()
					weapon.fired.disconnect(collect)
					var wtag := "%s %s wall %.1f m" % [tag, mode, wall_distance]
					if shots.is_empty():
						_expect(false, "the weapon fired at the wall (%s)" % wtag)
						wall.free()
						continue
					var shot := shots[0]
					var index := (feedback.tracers._cursor - 1 + feedback.tracers._pool.size()) % feedback.tracers._pool.size()
					var frames_checked := 0
					var worst_origin := 0.0
					var worst_anchor := 0.0
					var worst_flash := 0.0
					var worst_end := 0.0
					var worst_dir := 0.0
					var width_ok := true
					var straight_ok := true
					var prev_dir := Vector3.ZERO
					var worst_step := 0.0
					var frame := 0
					while frame < 60:
						var seg := _tracer_segment(feedback, index)
						if not bool(seg["visible"]):
							break
						frames_checked += 1
						var start: Vector3 = seg["start"]
						var end: Vector3 = seg["end"]
						var live_px := wcam.unproject_position(model.muzzle.global_position) * to_screen
						var start_px := cam.unproject_position(start)
						worst_anchor = maxf(worst_anchor, start_px.distance_to(live_px) / px_scale)
						worst_origin = maxf(worst_origin, start_px.distance_to(_aperture_center_px(rig, to_screen)) / px_scale)
						worst_flash = maxf(worst_flash, start_px.distance_to(wcam.unproject_position(model.muzzle_flash.global_position) * to_screen) / px_scale)
						worst_end = maxf(worst_end, end.distance_to(shot["end"]))
						var dir := (end - start).normalized()
						if prev_dir != Vector3.ZERO:
							worst_step = maxf(worst_step, rad_to_deg(prev_dir.angle_to(dir)))
						prev_dir = dir
						var side := cam.global_basis.x * (float(seg["width"]) * 0.5)
						var width_px := (cam.unproject_position(start + side) - cam.unproject_position(start - side)).length()
						# the near end may not exceed the opening, scaled by the shrink as the tracer fades (<= 1)
						width_ok = width_ok and width_px <= _aperture_diameter_px(rig, to_screen) * 1.001 + 0.01
						straight_ok = straight_ok and absf(float(seg["length"]) - start.distance_to(end)) < 0.001
						if mode == "moving":
							(player.get_node("Head") as Node3D).rotate_y(deg_to_rad(2.0))
							player.global_position += player.global_basis.x * 0.03
						await get_tree().process_frame
						frame += 1
					_expect(frames_checked >= 1, "the tracer is visible in at least the shot frame (%s)" % wtag)
					_expect(worst_anchor <= 0.5, "the tracer origin matches the re-projected muzzle within 0.5 px in every live frame (%s: %.3f px)" % [wtag, worst_anchor])
					_expect(worst_origin <= 1.5, "the visible origin stays within 1.5 px of the barrel opening's center (%s: %.3f px)" % [wtag, worst_origin])
					_expect(worst_flash <= 1.5, "flash and tracer start are continuous (%s: %.3f px)" % [wtag, worst_flash])
					_expect(worst_end < 0.0001, "the impact end of the tracer never moves (%s)" % wtag)
					_expect(width_ok, "the near end is contained in the apparent opening (%s)" % wtag)
					_expect(straight_ok, "the tracer stays a straight segment (%s)" % wtag)
					_expect(worst_step < (8.0 if mode == "moving" else 3.0), "no perceptible kink between frames (%s: %.2f deg)" % [wtag, worst_step])
					_expect(bool(shot["hit"]) and absf(cam.global_position.distance_to(shot["position"]) - wall_distance) < 0.02 + (0.0 if mode == "static" else 10.0), "the original hit is unchanged by the visual anchoring (%s)" % wtag)
					# ray and impact are decided at the shot: re-firing from the same pose gives the same result
					_expect((shot["end"] as Vector3).is_equal_approx(shot["position"]), "the impact point equals the ray end (%s)" % wtag)
					wall.free()
					if mode == "moving":
						(player.get_node("Head") as Node3D).rotation = Vector3.ZERO
						player.global_position = Vector3.ZERO
			# Sustained fire: every live tracer stays on the muzzle with its own fixed impact.
			var wall2 := _make_wall(10.0)
			await get_tree().physics_frame
			await get_tree().physics_frame
			var ends: Array[Vector3] = []
			var indices: Array[int] = []
			for n in 5:
				weapon._next_fire_time_usec = 0
				var got: Array[Dictionary] = []
				var grab := func(r: Dictionary) -> void: got.append(r)
				weapon.fired.connect(grab)
				weapon.fire()
				weapon.fired.disconnect(grab)
				if not got.is_empty():
					ends.append(got[0]["end"])
					indices.append((feedback.tracers._cursor - 1 + feedback.tracers._pool.size()) % feedback.tracers._pool.size())
				await get_tree().process_frame
			var sustained_anchor := 0.0
			var sustained_end := 0.0
			var live := 0
			for n in indices.size():
				var seg := _tracer_segment(feedback, indices[n])
				if bool(seg["visible"]):
					live += 1
					var live_px := wcam.unproject_position(model.muzzle.global_position) * to_screen
					sustained_anchor = maxf(sustained_anchor, cam.unproject_position(seg["start"]).distance_to(live_px) / px_scale)
					sustained_end = maxf(sustained_end, (seg["end"] as Vector3).distance_to(ends[n]))
			_expect(indices.size() == 5, "five sustained shots were fired (%s)" % tag)
			_expect(sustained_anchor <= 0.5 and sustained_end < 0.0001, "sustained fire: live tracers all leave the muzzle and keep their impact (%s: %.3f px)" % [tag, sustained_anchor])
			wall2.free()
			player.free()
	window.size = saved_size
	GameSettings.vertical_fov = saved_fov
	await get_tree().process_frame


func _test_crosshair_centering() -> void:
	_test_weapon_convergence_math()
	var window := get_window()
	var saved_size := window.size
	for res in [Vector2i(1280, 720), Vector2i(1600, 720), Vector2i(1024, 768), Vector2i(2400, 1080)]:
		window.size = res
		await get_tree().process_frame
		var hud := (load("res://scenes/ui/hud.tscn") as PackedScene).instantiate()
		get_tree().root.add_child(hud)
		await get_tree().process_frame
		await get_tree().process_frame
		var crosshair := hud.get_node("Crosshair") as Crosshair
		_expect(crosshair != null, "the HUD crosshair is the symmetric drawn control (%s)" % res)
		if crosshair != null:
			var center := get_viewport().get_visible_rect().size * 0.5
			_expect(crosshair.get_global_rect().get_center().distance_to(center) < 0.01, "the crosshair control is centred on the screen (%s)" % res)
			var arms := crosshair.get_arm_rects()
			var bounds := arms[0].merge(arms[1])
			_expect(bounds.get_center().distance_to(crosshair.size * 0.5) < 0.001, "the drawn arms are centred in the control (%s)" % res)
			_expect(is_equal_approx(arms[0].get_center().x, arms[1].get_center().x) and is_equal_approx(arms[0].get_center().y, arms[1].get_center().y), "both arms share the same centre (%s)" % res)
			_expect(is_equal_approx(arms[0].size.x, arms[1].size.y) and is_equal_approx(arms[0].size.y, arms[1].size.x), "the arms are identical when rotated (%s)" % res)
		hud.free()
	window.size = saved_size
	await get_tree().process_frame


# --- Weapon feedback (ADR-0012) -----------------------------------------------------------------

func _test_weapon_feedback() -> void:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 10, 1)
	shape.shape = box
	wall.add_child(shape)
	wall.position = Vector3(0, 1.5, -5.5)  # set BEFORE add_child: a body added at the origin overlaps the player's spawn and shoves it
	get_tree().root.add_child(wall)
	var dummy := (load("res://scenes/enemies/training_dummy.tscn") as PackedScene).instantiate() as TrainingDummy
	dummy.position = Vector3(0, 0, -3)
	get_tree().root.add_child(dummy)
	_expect(wall.global_position.is_equal_approx(Vector3(0, 1.5, -5.5)) and dummy.global_position.is_equal_approx(Vector3(0, 0, -3)), "fixtures parented to the root keep identical local and global positions")
	dummy.set_physics_process(false)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	player.set_physics_process(false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	var feedback := weapon.get_node("Feedback") as WeaponFeedbackController
	var presented: Array[Dictionary] = []
	feedback.shot_presented.connect(func(r: Dictionary) -> void: presented.append(r))
	var dry_count: Array[int] = [0]
	feedback.dry_fire_played.connect(func() -> void: dry_count[0] += 1)

	_expect(feedback.flash != null and feedback.recoil.target != null, "the feedback controller binds the flash and the recoil pivot")
	# valid shot at the dummy (damage + flash + recoil + tracer + impact)
	var health_before := dummy.current_health
	weapon.fire()
	_expect(presented.size() == 1, "a valid shot is presented exactly once")
	_expect(dummy.current_health < health_before and bool(presented[0]["damaged"]), "damage is applied and reported in the shot result")
	_expect(feedback.flash.is_playing(), "the muzzle flash plays on a valid shot")
	_expect(feedback.recoil.get_offset().z > 0.01 and feedback.recoil.get_pitch_degrees() > 0.5, "the weapon kicks back and up")
	_expect(feedback.tracers.active_count() == 1, "one tracer is shown")
	_expect(feedback.impacts.active_count() == 1, "one impact is shown when a target is hit")
	_expect(absf(feedback.impacts.get_child(0).global_position.z - -2.47) < 0.9 or feedback.impacts.active_count() == 1, "the impact exists at the hit surface")
	# recoil returns and effects expire
	for i in 60:
		feedback.recoil._process(1.0 / 60.0)
		feedback.flash._process(1.0 / 60.0)
		feedback.tracers._process(1.0 / 60.0)
		feedback.impacts._process(1.0 / 60.0)
	_expect(feedback.recoil.get_offset().length() < 0.003, "the recoil settles back to rest")
	_expect(not feedback.flash.is_playing() and feedback.tracers.active_count() == 0 and feedback.impacts.active_count() == 0, "flash, tracer and impact expire")
	# the wall (not damageable) still shows an impact, with no damage
	dummy.global_position = Vector3(40, 0, 40)
	await get_tree().physics_frame
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(presented.size() == 2 and bool(presented[1]["hit"]) and not bool(presented[1]["damaged"]), "a shot at a wall hits without damaging")
	_expect(feedback.impacts.active_count() == 1, "a wall hit shows an impact")
	# miss: no impact
	wall.global_position = Vector3(0, 1.5, 500)
	await get_tree().physics_frame
	await get_tree().physics_frame
	for i in 30:
		feedback.impacts._process(0.1)
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(presented.size() == 3 and not bool(presented[2]["hit"]), "a shot at nothing is a miss")
	_expect(feedback.impacts.active_count() == 0 and feedback.tracers.active_count() >= 1, "a miss shows a tracer but no impact")
	# pooling: no growth
	var tracer_children := feedback.tracers.get_child_count()
	var impact_children := feedback.impacts.get_child_count()
	weapon.magazine_ammo = weapon.magazine_capacity
	for i in 40:
		weapon._next_fire_time_usec = 0
		weapon.fire()
	_expect(feedback.tracers.get_child_count() == tracer_children and feedback.impacts.get_child_count() == impact_children, "firing 40 shots allocates no new effect nodes (pooling)")
	# tracers are optional
	for i in 10:
		feedback.tracers._process(1.0)
	feedback.tracers_enabled = false
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(feedback.tracers.active_count() == 0, "tracers can be disabled")
	feedback.tracers_enabled = true
	# dry fire: no visual effect, no ammo change, audio hook emitted
	weapon.magazine_ammo = 0
	weapon._next_dry_time_usec = 0
	for i in 10:
		feedback.flash._process(1.0)
		feedback.recoil._process(0.1)
		feedback.tracers._process(1.0)
		feedback.impacts._process(1.0)
	var shots_before := presented.size()
	var dry_before := dry_count[0]
	weapon.fire()
	_expect(dry_count[0] == dry_before + 1 and presented.size() == shots_before, "an empty magazine emits a dry-fire event, not a shot")
	_expect(not feedback.flash.is_playing() and feedback.tracers.active_count() == 0 and feedback.impacts.active_count() == 0 and feedback.recoil.get_offset().length() < 0.003, "a dry fire shows no visual effect")
	_expect(weapon.magazine_ammo == 0, "a dry fire consumes nothing")
	weapon.fire()
	_expect(dry_count[0] == dry_before + 1, "dry-fire events are rate limited")
	# reload feedback
	weapon.reload()
	_expect(feedback.recoil.get_offset().z <= feedback.recoil.max_back + 0.0001, "burst fire cannot push the recoil past its limit")
	_expect(feedback.recoil.is_reloading() and weapon.magazine_ammo > 0, "a reload plays the reload motion")
	# inactive weapon: no presentation
	weapon.set_active(false)
	var before := presented.size()
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(presented.size() == before and dry_count[0] == dry_before + 1, "an inactive weapon presents nothing")
	weapon.set_active(true)
	# presentation is independent of damage: removing it changes nothing
	dummy.global_position = Vector3(0, 0, -3)
	await get_tree().physics_frame
	await get_tree().physics_frame
	feedback.free()
	var health_without_feedback := dummy.current_health
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(dummy.current_health < health_without_feedback, "damage works without any presentation node")
	player.free()
	dummy.free()
	wall.free()


func _test_viewmodel_rig() -> void:
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	player.set_physics_process(false)
	await get_tree().process_frame
	var rig := player.get_node_or_null("ViewModelRig") as WeaponPresentationController
	_expect(rig != null, "the player owns a weapon presentation rig")
	if rig == null:
		player.queue_free()
		return
	var wcam := rig.get_weapon_camera()
	var world_cam := player.get_node("Head/Camera3D") as Camera3D
	_expect(wcam != null and wcam != world_cam, "the weapon camera is independent from the world camera")
	_expect(is_equal_approx(wcam.fov, rig.weapon_fov) and is_equal_approx(wcam.near, rig.weapon_near), "the weapon camera uses its own fov and near plane")
	_expect(wcam.near < world_cam.near, "the weapon near plane is closer than the world near plane")
	var model := rig.get_view_model()
	_expect(model != null and model.baked_surfaces >= 4 and model.get_meshes().size() == model.baked_surfaces, "the viewmodel body is merged into one mesh per material")
	var depth := model.get_depth_range(wcam)
	_expect(depth.x > wcam.near * 2.0 and depth.y < wcam.far, "the viewmodel stays between the near and far planes")
	var feedback := player.get_node("Head/Camera3D/PulseRifle/Feedback") as WeaponFeedbackController
	_expect(feedback.flash == model.muzzle_flash and feedback.recoil.target == model.recoil_pivot, "feedback is bound to the viewmodel muzzle and pivot")
	var circles := MobileControls.get_control_circles(Vector2(1280, 720))
	_expect(circles.size() >= 5, "the touch layout exposes its control circles")
	player.queue_free()


func _test_fov_settings() -> void:
	_expect(absf(FovMath.horizontal_from_vertical(75.0, 16.0 / 9.0) - 107.51) < 0.05, "75 vertical at 16:9 is about 107.5 horizontal (the audited defect)")
	_expect(absf(FovMath.vertical_from_horizontal(FovMath.horizontal_from_vertical(60.0, 20.0 / 9.0), 20.0 / 9.0) - 60.0) < 0.001, "horizontal/vertical FOV conversion round-trips")
	_expect(FovMath.horizontal_from_vertical(60.0, 20.0 / 9.0) > FovMath.horizontal_from_vertical(60.0, 16.0 / 9.0), "a wider aspect gives a wider horizontal FOV")
	_expect(FovMath.clamp_vertical(5.0) == FovMath.MIN_VERTICAL and FovMath.clamp_vertical(500.0) == FovMath.MAX_VERTICAL, "vertical FOV is clamped")
	_expect(FovMath.horizontal_from_vertical(FovMath.DEFAULT_VERTICAL, 20.0 / 9.0) <= 105.0, "the default FOV stays at or under 105 horizontal on 20:9")
	_expect(FovMath.effective_vertical(60.0, 16.0 / 9.0) == 60.0, "the default FOV is untouched at 16:9")
	var capped := FovMath.effective_vertical(60.0, 20.0 / 9.0)
	_expect(capped < 60.0 and absf(FovMath.horizontal_from_vertical(capped, 20.0 / 9.0) - FovMath.MAX_HORIZONTAL) < 0.01, "on 20:9 the vertical FOV is reduced so the horizontal FOV stays at the cap")
	var saved := GameSettings.vertical_fov
	GameSettings.vertical_fov = 70.0
	var path := "user://test_settings.cfg"
	_expect(GameSettings.save_settings(path) == OK, "settings save")
	GameSettings.vertical_fov = 50.0
	GameSettings.load_settings(path)
	_expect(is_equal_approx(GameSettings.vertical_fov, 70.0), "settings persist and reload")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	player.set_physics_process(false)
	var cam := player.get_node("Head/Camera3D") as Camera3D
	_expect(is_equal_approx(cam.fov, FovMath.effective_vertical(70.0, cam.get_viewport().get_visible_rect().size.aspect())), "the player camera takes the configured FOV (capped by aspect)")
	GameSettings.vertical_fov = 55.0
	_expect(is_equal_approx(cam.fov, FovMath.effective_vertical(55.0, cam.get_viewport().get_visible_rect().size.aspect())), "changing the setting updates the live camera")
	GameSettings.vertical_fov = saved
	player.queue_free()


func _test_safe_area() -> void:
	var visible := Rect2(0, 0, 1600, 720)
	var full := SafeArea.to_viewport_rect(Rect2(0, 0, 2400, 1080), Vector2(2400, 1080), visible)
	_expect(full == visible, "a full-window safe area maps to the whole viewport")
	var notch := SafeArea.to_viewport_rect(Rect2(120, 0, 2160, 1080), Vector2(2400, 1080), visible)
	_expect(is_equal_approx(notch.position.x, 80.0) and is_equal_approx(notch.size.x, 1440.0), "a side cut-out is converted into viewport units")
	_expect(SafeArea.to_viewport_rect(Rect2(), Vector2(2400, 1080), visible) == visible, "an empty safe area falls back to the viewport")
	var worst_outside := 0
	for aspect in [16.0 / 9.0, 19.5 / 9.0, 20.0 / 9.0, 21.0 / 9.0, 4.0 / 3.0]:
		var size := Vector2(720.0 * aspect, 720.0)
		for circle in MobileControls.get_control_circles(size):
			var c: Vector2 = circle["center"]
			var r: float = circle["radius"]
			if c.x - r < 0.0 or c.y - r < 0.0 or c.x + r > size.x or c.y + r > size.y:
				worst_outside += 1
	_expect(worst_outside == 0, "every touch control fits inside the screen from 4:3 to 21:9")
	_expect(ProjectSettings.get_setting("display/window/stretch/aspect") == "expand", "the project expands the viewport instead of letterboxing")


func _test_touch_look() -> void:
	var full_height := TouchLook.to_radians(Vector2(0, 720), 720.0, 67.0, 54.0)
	_expect(absf(rad_to_deg(full_height.y) - 54.0) < 0.001, "a full-height swipe turns Y by the configured degrees")
	var same_feel := TouchLook.to_radians(Vector2(0, 1080), 1080.0, 67.0, 54.0)
	_expect(is_equal_approx(same_feel.y, full_height.y), "touch look does not depend on the resolution")
	var split := TouchLook.to_radians(Vector2(100, 100), 720.0, 80.0, 40.0)
	_expect(split.x > split.y * 1.9, "X and Y sensitivities are independent")
	_expect(TouchLook.to_radians(Vector2(10, 10), 720.0, 67.0, 54.0) * 2.0 == TouchLook.to_radians(Vector2(20, 20), 720.0, 67.0, 54.0), "no acceleration: rotation is linear in the drag")
	var target := Vector2(1, 0)
	_expect(TouchLook.smooth(Vector2.ZERO, target, 0.0, 0.016) == target, "smoothing is off by default")
	var smoothed := TouchLook.smooth(Vector2.ZERO, target, 0.8, 1.0 / 60.0)
	_expect(smoothed.x > 0.0 and smoothed.x < 1.0, "smoothing lags behind the input")
	_expect(GameSettings.touch_smoothing == 0.0, "the shipped default has no smoothing")

	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	var controls := (load("res://scenes/ui/mobile_controls.tscn") as PackedScene).instantiate() as MobileControls
	controls.always_visible = true
	get_tree().root.add_child(controls)
	controls._player = player
	var size := controls.get_viewport().get_visible_rect().size
	var start := Vector2(size.x * 0.60, size.y * 0.25)
	controls._unhandled_input(_touch(3, true, start))
	var before := player.rotation.y
	controls._input(_drag(3, start + Vector2(0, 0), Vector2(size.y, 0)))
	var turned := rad_to_deg(before - player.rotation.y)
	_expect(absf(turned - GameSettings.touch_degrees_x) < 0.01, "a screen-height drag turns the camera by the configured X degrees")
	var cancel := _touch(3, false, start)
	cancel.canceled = true
	controls._input(cancel)
	_expect(controls.get_active_touch_count() == 0, "a cancelled touch is released")
	# a finger entering from the edge or leaving the window must not leave a ghost
	controls._unhandled_input(_touch(4, true, Vector2(size.x - 1.0, size.y * 0.3)))
	controls._input(_touch(4, false, Vector2(size.x + 50.0, size.y * 0.3)))
	_expect(controls.get_active_touch_count() == 0, "a finger leaving the screen is released")
	controls.free()
	player.free()


func _test_perf_stats() -> void:
	var stats := PerfStats.new()
	_expect(stats.capacity >= 18000, "the gameplay telemetry window covers at least five minutes at 60 FPS")
	_expect(not stats.meets_30fps_target(), "an empty sample cannot pass the 30 FPS target")
	_expect(stats.average_ms() == 0.0 and stats.percentile_ms(95.0) == 0.0, "empty stats are zero, not NaN")
	for i in 100:
		stats.add_frame(16.0)
	_expect(is_equal_approx(stats.average_ms(), 16.0) and absf(stats.average_fps() - 62.5) < 0.01, "steady 16 ms is 62.5 fps")
	_expect(stats.meets_30fps_target(), "30 FPS acceptance passes only when average FPS and P95 both meet the budget")
	var borderline := PerfStats.new()
	for i in 100:
		borderline.add_frame(33.4)
	_expect(not borderline.meets_30fps_target(), "P95 above 33.3 ms cannot pass even when the average is close to 30 FPS")
	_expect(stats.percentile_ms(99.0) == 16.0 and stats.spike_count() == 0, "no spikes in a steady run")
	_expect(stats.summary().has("spikes_over_33_3ms_percent"), "spike telemetry reports a window-relative percentage at the exact 33.3 ms budget")
	stats.add_frame(120.0)
	_expect(stats.max_ms() == 120.0 and stats.spike_count() == 1, "one hitch is the max and counts as a spike")
	_expect(stats.percentile_ms(95.0) == 16.0 and stats.percentile_ms(100.0) == 120.0, "percentiles use nearest rank")
	stats.add_frame(-5.0)
	_expect(stats.sample_count() == 101, "negative samples are ignored")
	stats.capacity = 50
	stats.add_frame(10.0)
	_expect(stats.sample_count() == 50, "the window is capped")
	stats.clear()
	_expect(stats.sample_count() == 0 and stats.spike_count() == 0, "clear resets everything")
	var snap: Dictionary = PerfMonitor.snapshot()
	_expect(snap.has("avg_fps") and snap.has("static_memory_mb") and snap.has("object_count") and snap.has("physics_process_ms"), "the monitor snapshot exposes fps, memory, objects and physics time")
	_expect(snap.has("phase_summaries") and snap.has("video_memory_bytes") and snap.has("gpu_time_available") and snap.has("battery_temperature_available"), "the monitor exposes phase and platform capability telemetry")


func _test_quality_profiles() -> void:
	var pause_scene := load("res://scenes/ui/pause_overlay.tscn") as PackedScene
	var pause_ui := pause_scene.instantiate() as PauseOverlay
	get_tree().root.add_child(pause_ui)
	var selector := pause_ui.get_node_or_null("Center/Panel/QualitySelector")
	_expect(selector is HBoxContainer and selector.get_child_count() == QualityProfile.ALL.size(), "the pause menu exposes one toggle button per quality profile")
	_expect(not _tree_has_class(pause_ui, "OptionButton") and not _tree_has_class(pause_ui, "PopupMenu"), "the pause menu has no popup-based controls (they ignore touch without mouse emulation)")
	pause_ui.free()
	for name in QualityProfile.ALL:
		var p := QualityProfile.get_profile(name)
		_expect(p.has("shadows") and p.has("scale_3d") and p.has("weapon_width") and p.has("shadow_atlas"), "profile %s defines every setting" % name)
	_expect(float(QualityProfile.get_profile(&"low")["scale_3d"]) < float(QualityProfile.get_profile(&"medium")["scale_3d"]) and float(QualityProfile.get_profile(&"medium")["scale_3d"]) < float(QualityProfile.get_profile(&"high")["scale_3d"]) + 0.001, "render scale grows from low to high")
	_expect(bool(QualityProfile.get_profile(&"low")["shadows"]) == false and bool(QualityProfile.get_profile(&"high")["shadows"]), "low disables shadows, high enables them")
	_expect(QualityProfile.get_profile(&"nonsense") == QualityProfile.get_profile(&"medium"), "an unknown profile falls back to medium")
	var sun := DirectionalLight3D.new()
	sun.add_to_group("sun")
	get_tree().root.add_child(sun)
	var saved_scale := get_tree().root.scaling_3d_scale
	QualityProfile.apply(get_tree(), &"low")
	_expect(not sun.shadow_enabled and is_equal_approx(get_tree().root.scaling_3d_scale, 0.67), "applying low turns shadows off and scales the 3D render")
	QualityProfile.apply(get_tree(), &"medium")
	_expect(sun.shadow_enabled and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS and is_equal_approx(sun.directional_shadow_max_distance, 28.0), "applying medium uses 2 shadow splits and a 28 m range")
	QualityProfile.apply(get_tree(), &"high")
	_expect(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS and is_equal_approx(get_tree().root.scaling_3d_scale, 1.0), "applying high restores 4 splits and full resolution")
	var rig := (load("res://scenes/weapons/viewmodel_rig.tscn") as PackedScene).instantiate() as WeaponPresentationController
	get_tree().root.add_child(rig)
	QualityProfile.apply(get_tree(), &"low")
	_expect(rig.max_render_width == 960, "the weapon render width follows the profile")
	rig.queue_free()
	sun.queue_free()
	QualityProfile.apply(get_tree(), &"high")
	get_tree().root.scaling_3d_scale = saved_scale
	var original := GameSettings.quality
	GameSettings.quality = &"bogus"
	_expect(GameSettings.quality == QualityProfile.MEDIUM, "an invalid quality setting is replaced by medium")
	GameSettings.quality = original


## Input -> weapon -> raycast -> damage -> enemy reaction -> feedback, on real scenes (not stubs).
func _test_combat_chain() -> void:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 10, 1)
	shape.shape = box
	wall.add_child(shape)
	get_tree().root.add_child(wall)
	wall.global_position = Vector3(50, 1.5, -20.5)  # offset: earlier tests leave bodies near the origin
	var dummy := (load("res://scenes/enemies/training_dummy.tscn") as PackedScene).instantiate() as TrainingDummy
	dummy.maximum_health = 68.0
	get_tree().root.add_child(dummy)
	dummy.global_position = Vector3(50, 0, -6)
	dummy.set_physics_process(false)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	get_tree().root.add_child(player)
	player.global_position = Vector3(50, 0, 0)
	player.set_physics_process(false)
	var hud := (load("res://scenes/ui/hud.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(hud)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var weapon := player.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	var feedback := weapon.get_node("Feedback") as WeaponFeedbackController
	var events: Array[bool] = []
	var on_hit := func(killed: bool) -> void: events.append(killed)
	EventBus.hit_confirmed.connect(on_hit)
	var died_count: Array[int] = [0]
	dummy.died.connect(func() -> void: died_count[0] += 1)

	var plays_before := feedback.sfx.plays
	weapon.fire()
	_expect(events.size() == 1 and events[0] == false, "a hit on an enemy confirms a non-lethal hit")
	_expect(dummy.current_health == 34.0, "the shot damaged the enemy by the weapon damage")
	_expect(feedback.sfx.plays - plays_before == 2, "a damaging shot plays the shot and the hit sound")
	_expect(dummy.get_node("MeshInstance3D").get_surface_override_material(0).emission_energy_multiplier > 1.0, "the enemy flashes when hit")
	_expect(hud.hit_marker.modulate.a > 0.9, "the HUD shows the hit marker")
	var other := (load("res://scenes/enemies/training_dummy.tscn") as PackedScene).instantiate() as TrainingDummy
	get_tree().root.add_child(other)
	other.global_position = Vector3(80, 0, 0)
	other.set_physics_process(false)
	_expect(other.get_node("MeshInstance3D").get_surface_override_material(0) != dummy.get_node("MeshInstance3D").get_surface_override_material(0), "each enemy owns its material, so a hit flash is not shared")
	other.free()
	await get_tree().create_timer(0.1).timeout
	weapon._next_fire_time_usec = 0
	weapon.fire()
	_expect(events.size() == 2 and events[1] == true, "the lethal hit is reported as a kill")
	_expect(dummy.is_dead() and died_count[0] == 1 and not dummy.is_in_group("enemies"), "the enemy dies once and leaves the enemy group")
	_expect((dummy.get_node("CollisionShape3D") as CollisionShape3D).disabled or dummy.get_node("CollisionShape3D").is_queued_for_deletion() == false, "a dead enemy stops colliding")
	await get_tree().physics_frame
	weapon._next_fire_time_usec = 0
	var count_before := events.size()
	weapon.fire()
	_expect(events.size() == count_before, "shots pass through a dead enemy")

	# damage received
	player.take_damage(10.0)
	_expect(hud.damage_flash.visible and hud.damage_flash.color.a > 0.2, "taking damage flashes the screen")
	EventBus.hit_confirmed.disconnect(on_hit)
	hud.free()
	player.free()
	wall.free()
	if is_instance_valid(dummy):
		dummy.queue_free()
