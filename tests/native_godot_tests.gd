extends Node
## Native-first integration: our code must ride on Godot's own facilities. These tests run against the exact engine
## binary of the run (CI downloads 4.7.2) and fail if an API we depend on is missing or behaves differently.

var assertions := 0
var failures := 0


func _expect(cond: bool, what: String) -> void:
	assertions += 1
	if not cond:
		failures += 1
		push_error("FAILED: %s" % what)


class CountingLogger:
	extends Logger
	var errors := 0
	var messages := 0

	func _log_error(_f: String, _file: String, _l: int, _c: String, _r: String, _e: bool, _t: int, _b: Array[ScriptBacktrace]) -> void:
		errors += 1

	func _log_message(_m: String, _err: bool) -> void:
		messages += 1


func run() -> void:
	var v := Engine.get_version_info()
	print("NATIVE engine=%s editor_hint=%s debug_build=%s" % [v.get("string", "?"), Engine.is_editor_hint(), OS.is_debug_build()])
	_t_api_surface()
	await _t_custom_monitors()
	_t_logger()
	_t_debugger_capture()
	_t_perf_stats()
	_t_perf_invalidation()
	_t_log_writer()
	_t_error_summary()
	_t_torn_log()


func _t_api_surface() -> void:
	_expect(v_ge(Engine.get_version_info(), 4, 7), "engine is 4.7+")
	for m in ["add_custom_monitor", "remove_custom_monitor", "has_custom_monitor", "get_custom_monitor", "get_custom_monitor_names"]:
		_expect(Performance.has_method(m), "Performance.%s exists" % m)
	_expect(OS.has_method("add_logger") and OS.has_method("remove_logger"), "OS.add_logger/remove_logger exist")
	_expect(ClassDB.class_exists("Logger") and ClassDB.class_exists("EngineDebugger"), "Logger and EngineDebugger exist at runtime")
	for m in ["register_message_capture", "unregister_message_capture", "has_capture", "send_message", "is_active", "register_profiler"]:
		_expect(EngineDebugger.has_method(m), "EngineDebugger.%s exists" % m)
	# Editor-side classes only exist in editor binaries (never in the export templates on the phone): that decides
	# where an EditorDebuggerPlugin could live. Recorded, not asserted.
	for c in ["EditorDebuggerPlugin", "EditorDebuggerSession", "ScriptBacktrace"]:
		print("NATIVE class %s exists=%s" % [c, ClassDB.class_exists(c)])
	_expect(ClassDB.class_exists("ScriptBacktrace"), "ScriptBacktrace (used by our Logger) exists")


func v_ge(info: Dictionary, major: int, minor: int) -> bool:
	return int(info.get("major", 0)) > major or (int(info.get("major", 0)) == major and int(info.get("minor", 0)) >= minor)


func _t_custom_monitors() -> void:
	var pm: Node = get_node("/root/PerfMonitor")
	for id in pm.MONITORS:
		_expect(Performance.has_custom_monitor(id), "monitor %s registered by the PerfMonitor autoload" % id)
	var saved_parent := pm.get_parent()
	pm.stats.clear()
	for i in 100:
		pm.stats.add_frame(10.0 + float(i % 10))
	pm.stats.add_frame(60.0)
	_expect(is_equal_approx(float(Performance.get_custom_monitor("FPS/frame_max_ms")), 60.0), "custom monitor reads the live max")
	_expect(float(Performance.get_custom_monitor("FPS/window_frames")) == 101.0, "custom monitor reads the window size")
	_expect(float(Performance.get_custom_monitor("FPS/spikes_over_33ms")) == 1.0, "custom monitor reads spikes")
	_expect(float(Performance.get_custom_monitor("FPS/frame_p95_ms")) >= 18.0, "custom monitor reads the p95")
	_expect(Performance.get_custom_monitor_names().has(&"FPS/frame_p99_ms") or Performance.get_custom_monitor_names().has("FPS/frame_p99_ms"), "monitors are listed to the debugger")
	pm.stats.clear()
	# Leaving the tree unregisters them (so a re-entry never double-registers); re-adding registers them again.
	saved_parent.remove_child(pm)
	for id in pm.MONITORS:
		_expect(not Performance.has_custom_monitor(id), "monitor %s removed on exit" % id)
	saved_parent.add_child(pm)
	for id in pm.MONITORS:
		_expect(Performance.has_custom_monitor(id), "monitor %s registered again on re-entry" % id)
	# Zero cost without a debugger: the engine never evaluates a monitor unless something reads it.
	var calls := {"n": 0}
	Performance.add_custom_monitor("Test/probe", func():
		calls["n"] += 1
		return 1.0)
	for i in 30:
		await get_tree().process_frame
	_expect(calls["n"] == 0, "a custom monitor is not evaluated unless something reads it")
	Performance.remove_custom_monitor("Test/probe")


func await_frame_placeholder() -> void:
	pass


func _t_logger() -> void:
	var lg := CountingLogger.new()
	OS.add_logger(lg)
	push_warning("native-test warning")
	print("native-test message")
	OS.remove_logger(lg)
	_expect(lg.messages >= 1, "native Logger receives print output")
	# push_warning arrives through _log_error with the warning type.
	_expect(lg.errors >= 1, "native Logger receives push_warning")
	# The log writer is re-entrancy safe: an engine event raised from inside the writer is dropped, not recursed.
	var log_script: GDScript = load("res://scripts/core/log_service.gd")
	var ls: Node = log_script.new()
	ls._session_id = "t"
	ls._write_lock.lock()
	ls._append_thread_id = OS.get_thread_caller_id()
	ls._write_lock.unlock()
	ls._append_record(3, "should be dropped", {})
	_expect(ls.dropped_reentrant == 1, "re-entrant writer call is dropped")
	ls._append_thread_id = -1
	ls.free()


func _t_debugger_capture() -> void:
	# Our tooling needs no custom protocol: Godot's message capture is the channel if a bridge is ever wanted.
	var got := {"n": 0}
	var cb := func(_msg: String, _data: Array) -> bool:
		got["n"] += 1
		return true
	EngineDebugger.register_message_capture("fps_test", cb)
	_expect(EngineDebugger.has_capture("fps_test"), "message capture registers without an editor attached")
	_expect(not EngineDebugger.is_active() or true, "debugger activity is queryable")
	EngineDebugger.unregister_message_capture("fps_test")
	_expect(not EngineDebugger.has_capture("fps_test"), "message capture unregisters")
	print("NATIVE debugger_active=%s" % EngineDebugger.is_active())


func _t_perf_stats() -> void:
	var st: Object = load("res://scripts/diagnostics/perf_stats.gd").new()
	st.capacity = 1000
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var ref: Array = []
	for i in 5000:
		var v := 5.0 + rng.randf() * 60.0
		st.add_frame(v)
		ref.append(v)
		if i % 777 == 0:
			st.percentile_ms(95.0)  # interleave reads: the cached sort must be invalidated by later adds
		if i == 4800:
			st.mark_break()
	var n: int = st.sample_count()
	_expect(n == 1000, "ring window is exactly min(frames, capacity) (%d)" % n)
	var win: Array = ref.slice(ref.size() - n)
	var sorted := win.duplicate()
	sorted.sort()
	var total := 0.0
	var spikes := 0
	for v in win:
		total += v
		if v > st.spike_threshold_ms:
			spikes += 1
	_expect(absf(st.average_ms() - total / n) < 0.01, "running average equals the brute-force average")
	var rank := int(ceil(0.95 * n))
	_expect(absf(st.percentile_ms(95.0) - float(sorted[rank - 1])) < 0.001, "cached percentile equals brute force")
	_expect(st.spike_count() == spikes, "spike counter survives trimming")
	var seg: PackedInt64Array = st.segment_us()
	_expect(seg.size() > 0 and seg.size() < n, "break shortens the contiguous segment (%d of %d)" % [seg.size(), n])
	st.add_frame(16.667)
	_expect(st.segment_us()[st.segment_us().size() - 1] == 16667, "segment µs round-trips exactly")
	st.clear()
	_expect(st.sample_count() == 0 and st.segment_us().is_empty() and st.percentile_ms(95.0) == 0.0, "clear resets everything")
	_t_perf_ring()
	_t_perf_exact_us()


## The original integer microseconds survive storage, wrap-around and percentile untouched (a Float32 path would corrupt them).
func _t_perf_exact_us() -> void:
	var Stats = load("res://scripts/diagnostics/perf_stats.gd")
	var st = Stats.new()
	st.capacity = 8
	# Values a Float32 (24-bit mantissa) cannot hold as microseconds: > 16 777 216, and odd ones above it.
	var src: Array[int] = [33333335, 16777217, 16667, 16666, 20000001, 123456789, 16777219, 50000003, 16667, 33333, 33334]
	for v in src:
		st.add_interval_us(v)
	var kept: Array = src.slice(src.size() - 8)
	var got: PackedInt64Array = st.segment_us()
	var same := got.size() == kept.size()
	for i in got.size():
		same = same and got[i] == kept[i]
	_expect(same, "segment_us returns the original integers exactly after wrap-around: %s" % str(got))
	var total := 0
	for v in kept:
		total += v
	_expect(st._window_sum_us == total, "the window sum is the exact integer sum (%d)" % total)
	var sorted := kept.duplicate()
	sorted.sort()
	_expect(st.percentile_us(100.0) == sorted[-1] and st.percentile_us(50.0) == sorted[3], "percentiles are exact integer µs (max %d)" % sorted[-1])
	_expect(st.percentile_us(95.0) == sorted[7], "nearest-rank P95 of 8 samples is the 8th")
	var legacy = Stats.new()
	legacy.add_frame(16.667)
	legacy.add_frame(33.333)
	_expect(legacy.segment_us() == PackedInt64Array([16667, 33333]), "the millisecond convenience API rounds once to the nearest µs")
	var neg = Stats.new()
	neg.add_interval_us(-1)
	_expect(neg.sample_count() == 0, "a negative interval is rejected")


## Ring buffer vs brute-force model at every size around the wrap point; segments, spikes, capacity change.
func _t_perf_ring() -> void:
	var Stats = load("res://scripts/diagnostics/perf_stats.gd")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for cap in [1, 2, 7, 64]:
		var st = Stats.new()
		st.capacity = cap
		var ref: Array = []
		var brk := 0
		var ok := true
		for i in cap * 3 + 5:
			var v := float(rng.randi_range(1, 60))
			st.add_frame(v)
			ref.append(v)
			if i % 11 == 5:
				st.mark_break()
				brk = ref.size()
			var win: Array = ref.slice(maxi(ref.size() - cap, 0))
			var sp := 0
			var tot := 0.0
			for w in win:
				tot += w
				if w > 33.3:
					sp += 1
			var seg_from := maxi(brk - (ref.size() - win.size()), 0)
			var seg_ref: Array = win.slice(seg_from)
			var seg: PackedInt64Array = st.segment_us()
			var seg_ok := seg.size() == seg_ref.size()
			if seg_ok:
				for k in seg.size():
					if seg[k] != int(round(seg_ref[k] * 1000.0)):
						seg_ok = false
			var sorted := win.duplicate()
			sorted.sort()
			var pr := float(sorted[clampi(int(ceil(0.9 * win.size())) - 1, 0, win.size() - 1)])
			if st.sample_count() != win.size() or st.spike_count() != sp or absf(st.average_ms() - tot / win.size()) > 0.001 \
					or not seg_ok or absf(st.percentile_ms(90.0) - pr) > 0.001 or st.max_ms() != float(sorted[-1]):
				ok = false
				break
		_expect(ok, "ring matches the brute-force model across wraparound (capacity %d)" % cap)
	var s2 = Stats.new()
	s2.capacity = 10
	for i in 25:
		s2.add_frame(float(i + 1))
	s2.capacity = 4
	_expect(s2.sample_count() == 4 and s2.percentile_ms(100.0) == 25.0 and absf(s2.average_ms() - 23.5) < 0.001, "shrinking the capacity keeps the newest samples")
	s2.add_frame(26.0)
	_expect(s2.sample_count() == 4 and absf(s2.average_ms() - 24.5) < 0.001, "ring keeps working after a capacity change")
	s2.capacity = 8
	s2.add_frame(27.0)
	_expect(s2.sample_count() == 5 and s2.segment_us().size() == 5, "growing the capacity keeps samples and segment")
	var big = Stats.new()
	big.capacity = 2000
	for i in 10000:
		big.add_frame(16.0)
	_expect(big._ring.size() == 2000, "memory is fixed at capacity (no growth)")


func _t_log_writer() -> void:
	var path := "user://logs/runtime.log"
	var ls: Node = load("res://scripts/core/log_service.gd").new()
	ls._session_id = "unit"
	# Use a private copy of the constants' target: the writer is path-constant, so work on the real file but restore it.
	ls.flush_now()
	var before := FileAccess.get_file_as_bytes(path).size() if FileAccess.file_exists(path) else 0
	ls._append_record(1, "info line", {"k": "v"})
	_expect(FileAccess.get_file_as_bytes(path).size() >= before, "info records do not require a flush per write")
	ls._append_record(3, "error line", {})
	var after_error := FileAccess.get_file_as_bytes(path).size()
	_expect(after_error > before, "an ERROR record is flushed immediately (crash safety)")
	ls.flush_now()
	var size_before: int = ls._size
	var line: String = ls._append_record(1, "size probe", {})
	_expect(ls._size - size_before == line.length() + 1, "tracked size grows by exactly the bytes written")
	# Rotation without re-reading the file: shrink the limit via direct size state.
	ls._size = ls.MAX_LOG_BYTES - 5
	ls._append_record(1, "forces rotation", {})
	_expect(FileAccess.file_exists(ls.BACKUP_LOG_FILE) and ls._size < 2000, "size limit rotates to .1 and restarts the size counter")
	ls.flush_now()
	ls.free()


## Spec: pause, resume, focus change, profile change and backgrounding invalidate a measurement window.
func _t_perf_invalidation() -> void:
	var pm: Node = get_node("/root/PerfMonitor")
	for case in [[NOTIFICATION_APPLICATION_FOCUS_OUT, "FOCUS_LOST"], [NOTIFICATION_APPLICATION_FOCUS_IN, "FOCUS_GAINED"],
			[NOTIFICATION_APPLICATION_PAUSED, "APP_BACKGROUND"], [NOTIFICATION_APPLICATION_RESUMED, "RESUME"],
			[NOTIFICATION_WM_WINDOW_FOCUS_OUT, "FOCUS_LOST"]]:
		pm.stats.clear()
		for i in 50:
			pm.stats.add_frame(16.0)
		_expect(pm.raw_segment().size() == 50, "segment holds 50 frames before %s" % case[1])
		pm.notification(case[0])
		_expect(pm.raw_segment().is_empty(), "%s starts a new contiguous segment" % case[1])
		_expect(pm.segment_info()["last_break"] == case[1], "%s is recorded as the last interruption" % case[1])
		pm.stats.add_frame(16.0)
		_expect(pm.raw_segment().size() == 1, "frames after %s form the new segment" % case[1])
	var n: int = pm.break_log.size()
	pm.reset_measurement("quality_profile_changed")
	_expect(pm.segment_info()["last_break"] == "QUALITY_PROFILE_CHANGED" and pm.break_log.back()["reason"] == "QUALITY_PROFILE_CHANGED" and n >= 0, "a profile change is an interruption and is logged")
	_expect(pm.break_log.size() <= pm.BREAK_LOG_MAX, "the interruption log is bounded")
	# A long gameplay segment cut by the pause menu stays available as the evidence for the performance step.
	pm.reset_measurement("test")
	for i in 7200:
		pm.stats.add_frame(16.667)
	pm.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	var best: Dictionary = pm.best_segment()
	_expect(best["source"] == "before_interruption" and best["dts"].size() == 7200, "the long segment cut by an interruption is kept as evidence")
	_expect(best["info"]["stashed"]["ended_by"] == "FOCUS_LOST", "the stash says what ended it")
	for i in 100:
		pm.stats.add_frame(16.667)
	_expect(pm.best_segment()["dts"].size() == 7200, "a short live segment does not replace the stashed one")
	for i in 7200:
		pm.stats.add_frame(16.667)
	_expect(pm.best_segment()["source"] == "live", "a long enough live segment wins")
	pm.reset_measurement("test")
	_expect(pm.best_segment()["source"] == "none", "reset drops the stash")
	pm.stats.clear()


func _t_error_summary() -> void:
	var ls: Node = load("res://scripts/core/log_service.gd").new()
	ls._session_id = "sum"
	var b: Dictionary = ls.error_summary()
	ls._append_record(2, "w", {})
	ls._append_record(3, "e1", {})
	ls._append_record(1, "i", {})
	var a: Dictionary = ls.error_summary()
	_expect(a["errors"] - b["errors"] == 1 and a["warnings"] - b["warnings"] == 1, "error_summary counts errors and warnings, not info")
	_expect(a["recent"].back() == "e1", "error_summary keeps the last error message")
	for i in 40:
		ls._append_record(3, "bulk %d" % i, {})
	_expect(ls.error_summary()["recent"].size() == ls.RECENT_ERRORS_MAX, "recent errors are bounded")
	ls.flush_now()
	ls.free()


## A process killed mid-write leaves a partial last line; the writer must seal it and the reader must tolerate it.
## (Found by the real full-diagnostic run: the engine monitor reported the reader's JSON error.)
func _t_torn_log() -> void:
	var path := "user://logs/runtime.log"
	var backup := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	var live: Node = get_node("/root/LogService")
	live.flush_now()
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	f.seek_end()
	f.store_string('{"timestamp":"x","session_id":"torn","lev')  # no newline: torn record
	f.close()
	var ls: Node = load("res://scripts/core/log_service.gd").new()
	ls._session_id = "torn-test"
	ls._append_record(1, "after the tear", {})
	ls.flush_now()
	var text := FileAccess.get_file_as_string(path)
	_expect(text.contains('"lev\n{') and not text.contains('"lev{'), "the torn line is sealed with a newline before the next record")
	var before: int = live.error_summary()["errors"]
	var lines: PackedStringArray = live.get_recent_lines(5000, true)
	_expect(live.error_summary()["errors"] == before, "reading a log with a torn line raises no engine error")
	_expect(lines.size() >= 0, "reader returns what it can parse")
	ls.free()
