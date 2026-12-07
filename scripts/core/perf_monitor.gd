extends Node
## Always-on lightweight telemetry, independent of the visual audit. Samples frame time every frame; writes a
## summary (plus memory, object count, physics time, platform) to the log when gameplay pauses and every 30 s.

const REPORT_INTERVAL_SEC := 30.0

var stats := PerfStats.new()
var _since_report := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	EventBus.gameplay_pause_changed.connect(_on_pause_changed)


func _process(delta: float) -> void:
	if get_tree().paused:
		return  # pause-menu frames are not gameplay; they would hide real hitches
	stats.add_frame(delta * 1000.0)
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
	data["platform"] = OS.get_name()
	data["renderer"] = str(RenderingServer.get_current_rendering_method())
	return data


func log_summary(reason: String) -> void:
	var data := snapshot()
	data["reason"] = reason
	LogService.info("perf.summary", data)


func _on_pause_changed(is_paused: bool) -> void:
	if is_paused and stats.sample_count() > 30:
		log_summary("pause")
