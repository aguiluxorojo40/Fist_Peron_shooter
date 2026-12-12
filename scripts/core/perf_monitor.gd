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
var _last_tick_usec := 0
## Why the current contiguous segment started (spec: pause, resume, focus change, profile change and backgrounding
## invalidate a measurement window). `last_break` = {reason, at_usec}; `break_log` keeps the last events for the report.
var last_break := {"reason": "start", "at_usec": 0}
var break_log: Array[Dictionary] = []
const BREAK_LOG_MAX := 32
## Longest recent contiguous segment that reached the minimum measurement length before something interrupted it. The
## diagnostic is launched from the PAUSE menu, so the live segment is always freshly cut: without this the performance
## step could never have evidence.
const MIN_STASH_SECONDS := 115.0
var _stash := PackedInt64Array()
var _stash_info := {}


## Metrics Godot's own Performance singleton does not provide (windowed percentiles of the real frame interval and the
## measurement-window state). They appear in the editor's Debugger > Monitors tab (local and remote sessions). The
## engine evaluates these callables only while a debugger is polling: with no debugger attached they cost nothing.
const MONITORS := {
	"FPS/frame_p95_ms": "_mon_p95", "FPS/frame_p99_ms": "_mon_p99", "FPS/frame_max_ms": "_mon_max",
	"FPS/spikes_over_33ms": "_mon_spikes", "FPS/segment_seconds": "_mon_segment_s", "FPS/window_frames": "_mon_window",
}


func _enter_tree() -> void:
	for id in MONITORS:
		if not Performance.has_custom_monitor(id):
			Performance.add_custom_monitor(id, Callable(self, MONITORS[id]))


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	stats.capacity = WINDOW_CAPACITY
	_reset_phase_stats()
	EventBus.gameplay_pause_changed.connect(_on_pause_changed)
	EventBus.hit_confirmed.connect(_on_combat_activity)
	EventBus.player_damaged.connect(_on_combat_activity)


func _process(delta: float) -> void:
	# Primary series: wall-clock interval between consecutive _process runs (the engine `delta` is smoothed).
	var now := Time.get_ticks_usec()
	var interval_us := now - _last_tick_usec if _last_tick_usec > 0 else 0
	_last_tick_usec = now
	if get_tree().paused:
		_invalidate("PAUSE", false)
		return
	if _warmup_remaining > 0.0:
		_warmup_remaining = maxf(_warmup_remaining - delta, 0.0)
		_invalidate("WARMUP", false)
		return
	if interval_us <= 0:
		return
	stats.add_interval_us(interval_us)  # the original integer measurement, no float in between
	var phase := _classify_phase()
	(phase_stats[phase] as PerfStats).add_interval_us(interval_us)
	_since_report += delta
	if _since_report >= REPORT_INTERVAL_SEC:
		_since_report = 0.0
		log_summary("periodic")


## Starts a new contiguous segment. `_last_tick_usec` is zeroed so the first interval after the gap (which contains the
## gap itself) is discarded instead of polluting the series. Repeated calls with the same reason do not spam the log.
func _invalidate(reason: String, log_event := true) -> void:
	if last_break["reason"] == reason and not log_event:
		stats.mark_break()
		_last_tick_usec = 0
		return
	if stats.segment_seconds() >= MIN_STASH_SECONDS:
		_stash = stats.segment_us()
		_stash_info = {"seconds": stats.segment_seconds(), "ended_by": reason, "ended_at_usec": Time.get_ticks_usec()}
	stats.mark_break()
	_last_tick_usec = 0
	_log_break(reason)


func _log_break(reason: String) -> void:
	last_break = {"reason": reason, "at_usec": Time.get_ticks_usec()}
	break_log.append(last_break)
	if break_log.size() > BREAK_LOG_MAX:
		break_log.remove_at(0)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_invalidate("FOCUS_LOST")
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_invalidate("FOCUS_GAINED")
		NOTIFICATION_APPLICATION_PAUSED:
			_invalidate("APP_BACKGROUND")
		NOTIFICATION_APPLICATION_RESUMED:
			_invalidate("RESUME")


## State of the measurement window for reports: how long it has been contiguous and what interrupted the previous one.
func segment_info() -> Dictionary:
	return {"seconds": stats.segment_seconds(), "frames": stats.segment_us().size(), "last_break": last_break["reason"],
		"last_break_age_s": float(Time.get_ticks_usec() - int(last_break["at_usec"])) / 1e6 if int(last_break["at_usec"]) > 0 else -1.0,
		"events": break_log.duplicate()}


## The series a performance verdict may use: the live segment if long enough, else the stashed one that an interruption
## (typically the pause menu itself) cut off. Returns {dts, source, info}; `source` is "live", "before_interruption" or "none".
func best_segment() -> Dictionary:
	var live := stats.segment_us()
	var live_s := stats.segment_seconds()
	if live_s >= MIN_STASH_SECONDS or _stash.is_empty():
		return {"dts": live, "source": "live" if not live.is_empty() else "none", "info": segment_info(), "quality": str(GameSettings.quality)}
	var info := segment_info()
	info["stashed"] = _stash_info
	info["stashed_age_s"] = float(Time.get_ticks_usec() - int(_stash_info.get("ended_at_usec", 0))) / 1e6
	return {"dts": _stash, "source": "before_interruption", "info": info, "quality": str(_stash_info.get("quality_profile", GameSettings.quality))}


## Contiguous gameplay intervals (µs) since the last pause/warm-up/reset: the input of PerformanceProfiler.
func raw_segment() -> PackedInt64Array:
	return stats.segment_us()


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
	data["phase_summaries"] = _phase_snapshot()
	data["platform"] = OS.get_name()
	data["renderer"] = str(RenderingServer.get_current_rendering_method())
	return data


func reset_measurement(reason: String = "manual") -> void:
	stats.clear()
	_stash = PackedInt64Array()
	_stash_info = {}
	_last_tick_usec = 0
	_log_break(reason.to_upper())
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


func _exit_tree() -> void:
	for id in MONITORS:
		if Performance.has_custom_monitor(id):
			Performance.remove_custom_monitor(id)


func _mon_p95() -> float:
	return stats.percentile_ms(95.0)


func _mon_p99() -> float:
	return stats.percentile_ms(99.0)


func _mon_max() -> float:
	return stats.max_ms()


func _mon_spikes() -> float:
	return float(stats.spike_count())


func _mon_segment_s() -> float:
	return stats.segment_seconds()


func _mon_window() -> float:
	return float(stats.sample_count())
