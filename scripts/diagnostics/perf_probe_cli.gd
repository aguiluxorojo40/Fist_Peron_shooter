extends Node
## Desktop/CI gameplay performance probe, independent of the visual audit (ADR-0018).
## Loads the real main scene, plays a scripted loop (walk, turn, jump, shoot, reload) for N seconds and prints the
## PerfMonitor snapshot as JSON. Usage: godot --path . res://scenes/diagnostics/perf_probe_cli.tscn -- --seconds=10 --out=/abs/file.json

## Public so a caller (tools/audit/run_full_diag) can reuse this scripted loop as REAL gameplay before a diagnostic.
signal finished(data: Dictionary)
var quit_when_done := true
var _elapsed := 0.0
var seconds := 10.0
var _out := ""
var _player: PlayerController
var _without_rig := false
var _scale := 1.0
var _no_shadow := false
var _quality := ""


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seconds="):
			seconds = float(arg.trim_prefix("--seconds="))
		elif arg.begins_with("--scale3d="):
			_scale = float(arg.trim_prefix("--scale3d="))
		elif arg.begins_with("--quality="):
			_quality = arg.trim_prefix("--quality=")
		elif arg == "--no-shadow":
			_no_shadow = true
		elif arg == "--no-rig":
			_without_rig = true
		elif arg.begins_with("--out="):
			_out = arg.trim_prefix("--out=")
	var main := (load("res://scenes/boot/main.tscn") as PackedScene).instantiate()
	add_child(main)
	if _quality != "":
		GameSettings.quality = StringName(_quality)
	else:
		get_tree().root.scaling_3d_scale = _scale
	if _no_shadow:
		for l in get_tree().get_nodes_in_group("sun"):
			(l as Light3D).shadow_enabled = false
	await get_tree().create_timer(1.5).timeout  # warm-up: shaders, first frames
	PerfMonitor.stats.clear()
	_player = get_tree().get_first_node_in_group("player") as PlayerController
	if _without_rig and _player != null:
		var rig := _player.get_node_or_null("ViewModelRig")
		if rig != null:
			rig.queue_free()  # comparison only: weapon camera cost
		await get_tree().process_frame
		PerfMonitor.stats.clear()


func _process(delta: float) -> void:
	if _player == null:
		return
	_elapsed += delta
	Input.action_press("move_forward", 0.8)
	Input.action_press("fire") if int(_elapsed * 2.0) % 2 == 0 else Input.action_release("fire")
	if int(_elapsed) % 3 == 2:
		Input.action_press("jump")
	else:
		Input.action_release("jump")
	if int(_elapsed * 1.0) % 4 == 3:
		Input.action_press("reload")
	else:
		Input.action_release("reload")
	_player.apply_look_radians(Vector2(sin(_elapsed) * 0.02, 0.0))
	if _elapsed >= seconds:
		var data: Dictionary = PerfMonitor.snapshot()
		data["scripted_seconds"] = _elapsed
		data["window_px"] = str(get_tree().root.size)
		var text := JSON.stringify(data, "  ")
		print("PERF_PROBE=", JSON.stringify(data))
		if _out != "":
			var f := FileAccess.open(_out, FileAccess.WRITE)
			if f != null:
				f.store_string(text)
		for action in ["move_forward", "fire", "jump", "reload"]:
			Input.action_release(action)
		_player = null
		finished.emit(data)
		if quit_when_done:
			get_tree().quit(0)
