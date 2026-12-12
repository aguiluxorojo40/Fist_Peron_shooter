extends Node
## Cost of the telemetry primitives (headless, wall clock). Usage:
##   godot --headless --path . res://tools/bench/telemetry_bench.tscn
## Uses preload paths only (no class cache) so the same file can be run against an older checkout for comparison.

const LogScript = preload("res://scripts/core/log_service.gd")
const StatsScript = preload("res://scripts/diagnostics/perf_stats.gd")


func _ready() -> void:
	var out := {}
	# 1) Log append cost with a log that is already large (the old implementation re-read the whole file each write).
	var log: Node = LogScript.new()
	log._session_id = "bench"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(LogScript.LOG_FILE))
	for i in 3000:  # pre-fill to ~ the rotation limit so size checks have something to measure
		log._append_record(1, "prefill", {"i": i, "pad": "x".repeat(250)})
	var n := 2000
	var t0 := Time.get_ticks_usec()
	for i in n:
		log._append_record(1, "bench.record", {"i": i, "pad": "x".repeat(120)})
	out["log_append_us_per_record"] = float(Time.get_ticks_usec() - t0) / n
	if log.has_method("flush_now"):
		log.flush_now()
	# 2) PerfStats: add a frame every iteration, request a full summary once per 60 frames (what the HUD/report do).
	var st = StatsScript.new()
	st.capacity = 18000
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var frames := 60000
	t0 = Time.get_ticks_usec()
	for i in frames:
		st.add_frame(14.0 + rng.randf() * 6.0)
		if i % 60 == 0:
			st.summary()
	out["perfstats_us_per_frame_with_summary_each_60"] = float(Time.get_ticks_usec() - t0) / frames
	t0 = Time.get_ticks_usec()
	for i in 200:
		st.summary()
	out["perfstats_us_per_summary"] = float(Time.get_ticks_usec() - t0) / 200.0
	print("BENCH ", JSON.stringify(out))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(LogScript.LOG_FILE))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(LogScript.BACKUP_LOG_FILE))
	log.free()
	get_tree().quit()
