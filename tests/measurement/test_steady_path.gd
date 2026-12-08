extends RefCounted
## T2 critical-path checks for STEADY capture. Class: UNIT (host) + STATIC GUARD. Android timing: NOT covered ([F]).
##  1. Behaviour: 40 000 STEADY frames neither allocate objects nor grow buffers.
##  2. Static guard: the frame-path functions contain none of the constructs that allocate in GDScript.
##  3. Cost: measured per-call time on THIS host, printed for the report, bounded only by a loose sanity limit.
## Requirements: R02 (model side), R33 (partial: capture-path cost only; serialization cost is T6).

const Clock := preload("res://scripts/measurement/core/clock.gd")
const FakeClock := preload("res://tests/measurement/fixtures/fake_clock.gd")
const MarkBuffer := preload("res://scripts/measurement/core/mark_buffer.gd")
const EventLog := preload("res://scripts/measurement/core/event_log.gd")
const Regime := preload("res://scripts/measurement/core/regime.gd")
const Core := preload("res://scripts/measurement/core/frame_capture_core.gd")

const FRAMES := 40000
const FORBIDDEN := [".append(", ".push_back(", ".resize(", ".duplicate(", ".slice(", ".sort", "str(", " % [", "Dictionary", "Array(", " = [", "([", " = {", "preload(", "load(", "await", "print("]

var _expect: Callable


func run(expect: Callable) -> void:
	_expect = expect
	_behaviour()
	_static_guard()
	_cost()


func _steady_core(frames: int) -> Core:
	var clock := FakeClock.new()
	var core := Core.new(clock, MarkBuffer.new(frames + 1000), EventLog.new(16))
	core.begin(0, 0, 1000000000)       # S0 = start: every frame below is a STEADY frame
	return core


func _behaviour() -> void:
	var core := _steady_core(FRAMES)
	var clock: FakeClock = core.clock
	# warm the call path once so lazy engine caches do not count
	clock.advance(16667)
	core.on_frame()
	var objects_before := Performance.get_monitor(Performance.OBJECT_COUNT)
	var nodes_before := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources_before := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	var capacity_before := core.marks.capacity()
	var static_before := OS.get_static_memory_usage()
	for i in FRAMES - 1:
		clock.advance(16667)
		core.on_frame()
	var static_delta := OS.get_static_memory_usage() - static_before
	_expect.call(Performance.get_monitor(Performance.OBJECT_COUNT) == objects_before, "[unit] STEADY frames create no objects (OBJECT_COUNT unchanged over %d frames)" % FRAMES)
	_expect.call(Performance.get_monitor(Performance.OBJECT_NODE_COUNT) == nodes_before and Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT) == resources_before, "[unit] STEADY frames create no nodes or resources")
	_expect.call(core.marks.capacity() == capacity_before and core.marks.size() == FRAMES, "[unit] the mark buffer is neither reallocated nor grown (%d marks)" % core.marks.size())
	_expect.call(core.regime.current == Regime.Kind.STEADY and core.diagnostics()["regimes"]["STEADY"]["intervals"] == FRAMES - 1, "[unit] all frames were classified as STEADY")
	_expect.call(absi(static_delta) <= 4096, "[unit] static memory over %d STEADY frames moves by at most one allocator page (delta %d bytes)" % [FRAMES, static_delta])
	print("[T2] static memory delta over %d STEADY frames: %d bytes" % [FRAMES, static_delta])
	# events during STEADY are preallocated too
	var objects_events := Performance.get_monitor(Performance.OBJECT_COUNT)
	for i in 8:
		core.record_event(EventLog.Type.NOTE)
	_expect.call(Performance.get_monitor(Performance.OBJECT_COUNT) == objects_events and core.events.size() == 8, "[unit] recording events in STEADY creates no objects")


## Extracts the body of `func name(` up to the next top-level func.
func _body(path: String, name: String) -> String:
	var text := FileAccess.get_file_as_string(path)
	var start := text.find("func %s(" % name)
	if start < 0:
		return ""
	var end := text.find("\nfunc ", start + 5)
	return text.substr(start, (end if end > 0 else text.length()) - start)


func _static_guard() -> void:
	var targets := {
		"res://scripts/measurement/core/frame_capture_core.gd": ["on_frame", "record_event"],
		"res://scripts/measurement/core/mark_buffer.gd": ["push"],
		"res://scripts/measurement/core/event_log.gd": ["record"],
		"res://scripts/measurement/core/regime.gd": ["observe", "classify"],
		"res://scripts/measurement/core/clock.gd": ["now_us"],
	}
	for path in targets:
		for fn in targets[path]:
			var body := _body(path, fn)
			var clean := not body.is_empty()
			var offender := ""
			for token in FORBIDDEN:
				if body.contains(token):
					clean = false
					offender = token
			_expect.call(clean, "[static] frame-path %s.%s has no allocating construct %s" % [path.get_file(), fn, offender])


func _cost() -> void:
	# Real clock, real buffer: the cost of one capture call on this host. [F] on a device.
	var clock := Clock.new()
	var core := Core.new(clock, MarkBuffer.new(200000), EventLog.new(16))
	core.begin(0, 0, 1000000000)
	var t0 := Time.get_ticks_usec()
	for i in 100000:
		core.on_frame()
	var elapsed_us := Time.get_ticks_usec() - t0
	var per_call_ns := float(elapsed_us) * 1000.0 / 100000.0
	print("[T2] host cost of on_frame() with the system clock: ~%d ns/call (100000 calls; Android cost is [F])" % int(per_call_ns))
	_expect.call(per_call_ns < 200000.0, "[unit] on_frame() cost is far below a frame budget on the host (%d ns)" % int(per_call_ns))
	_expect.call(core.marks.size() == 100000, "[unit] every frame was recorded")
