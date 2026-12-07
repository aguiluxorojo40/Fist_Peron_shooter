extends Node
## Low-overhead gameplay telemetry. Pause and audit frames are excluded from the gameplay sample window.

const REPORT_INTERVAL_SEC := 30.0
const WARMUP_SECONDS := 5.0
const WINDOW_CAPACITY := 18000 # Five minutes at 60 FPS; covers the complete 2–3 minute phone protocol.
const PHASES: Array[String] = ["idle", "movement", "jumping", "shooting", "combat", "other"]
const COMBAT_WINDOW_USEC := 30_000_000

var stats := PerfStats.new()
var phase_stats: Dictionary = {}
var _since_report := 0.0
var _warmup_remaining := WARMUP_SECONDS
var _combat_until_usec := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	stats.capacity = WINDOW_CAPACITY
	_reset_phase_stats()
	EventBus.gameplay_pause_changed.connect(_on_pause_changed)
	EventBus.hit_confirmed.connect(_on_combat_activity)
	EventBus.player_damaged.connect(_on_combat_activity)


func _process(delta: float) -> void:
	if get_tree().paused:
		return
	if _warmup_remaining > 0.0:
		_warmup_remaining = maxf(_warmup_remaining - delta, 0.0)
		return
	var frame_ms := delta * 1000.0
	stats.add_frame(frame_ms)
	var phase := _classify_phase()
	(phase_stats[phase] as PerfStats).add_frame(frame_ms)
	_since_report += delta
	if _since_report >= REPORT_INTERVAL_SEC:
		_since_report = 0.0
		log_summary("periodic")


func snapshot() -> Dictionary:
	var data := stats.summary()
	data["static_memory_mb"] = float(OS.get_static_memory_usage()) / 1048576.0
	data["object_count"] = Performance.get_monitor(Performance.OBJECT_COUNT)
	data["node_count"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	data["physics_process_ms"] = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	data["draw_calls"] = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var video_memory := int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))
	var texture_memory := int(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED))
	var buffer_memory := int(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED))
	data["video_memory_bytes"] = video_memory
	data["texture_memory_bytes"] = texture_memory
	data["render_buffer_memory_bytes"] = buffer_memory
	data["video_memory_available"] = video_memory > 0
	data["gpu_time_ms"] = null
	data["gpu_time_available"] = false
	data["gpu_time_note"] = "Godot Performance exposes render-memory and draw-call counters, but no GPU execution-time monitor."
	data["battery_temperature_c"] = null
	data["battery_temperature_available"] = false
	data["battery_temperature_note"] = "Not exposed by the built-in Godot Android API; a native Android thermal plugin is required."
	data["logcat_available"] = false
	data["logcat_note"] = "An app process cannot read the Android system logcat buffer through the built-in Godot API."
	data["phase_summaries"] = _phase_snapshot()
	data["platform"] = OS.get_name()
	data["renderer"] = str(RenderingServer.get_current_rendering_method())
	return data


func reset_measurement(reason: String = "manual") -> void:
	stats.clear()
	_reset_phase_stats()
	_since_report = 0.0
	_warmup_remaining = WARMUP_SECONDS
	_combat_until_usec = 0
	LogService.info("perf.measurement.reset", {"reason": reason, "warmup_seconds": WARMUP_SECONDS, "quality_profile": str(GameSettings.quality)})


func log_summary(reason: String) -> void:
	var data := snapshot()
	data["reason"] = reason
	LogService.info("perf.summary", data)


func _reset_phase_stats() -> void:
	phase_stats.clear()
	for phase in PHASES:
		var phase_stat := PerfStats.new()
		phase_stat.capacity = WINDOW_CAPACITY
		phase_stats[phase] = phase_stat


func _phase_snapshot() -> Dictionary:
	var result := {}
	for phase in PHASES:
		result[phase] = (phase_stats[phase] as PerfStats).summary()
	return result


func _classify_phase() -> String:
	if Time.get_ticks_usec() < _combat_until_usec:
		return "combat"
	var player := get_tree().get_first_node_in_group("player") as PlayerController
	if player == null:
		return "other"
	if Input.is_action_pressed("jump") or not player.is_on_floor():
		return "jumping"
	if Input.is_action_pressed("fire"):
		return "shooting"
	if player.has_movement_intent():
		return "movement"
	return "idle"


func _on_combat_activity(_event_value: Variant = null) -> void:
	_combat_until_usec = Time.get_ticks_usec() + COMBAT_WINDOW_USEC


func _on_pause_changed(is_paused: bool) -> void:
	if is_paused and stats.sample_count() > 30:
		log_summary("pause")
