extends RefCounted
## T2 unit tests (headless, deterministic, injected clock). Class: UNIT. No Android, no rendering, no scene.
## Covers: clock monotonicity, simulated clock and boundary cases, regime changes and exclusion of WARMUP/COLD,
## invalid intervals, event ordering/coherence, buffers, decisive gates (G1-G6) through the capture core.
## Requirements: R01, R02 (buffers), R04, R05, R32 (model side). Physical behaviour of the Android clock: NOT covered.

const Clock := preload("res://scripts/measurement/core/clock.gd")
const FakeClock := preload("res://tests/measurement/fixtures/fake_clock.gd")
const MarkBuffer := preload("res://scripts/measurement/core/mark_buffer.gd")
const EventLog := preload("res://scripts/measurement/core/event_log.gd")
const Regime := preload("res://scripts/measurement/core/regime.gd")
const Core := preload("res://scripts/measurement/core/frame_capture_core.gd")

const WARMUP := 2000000
const COLD := 3000000
const STEADY := 10000000

var _expect: Callable


func run(expect: Callable) -> void:
	_expect = expect
	_clock_tests()
	_buffer_tests()
	_event_tests()
	_regime_tests()
	_capture_flow_tests()
	_boundary_tests()
	_invalid_interval_tests()
	_event_effect_tests()


func _make(capacity: int = 3000, start_us: int = 1000000) -> Core:
	var clock := FakeClock.new()
	clock.t = start_us
	var core := Core.new(clock, MarkBuffer.new(capacity), EventLog.new(64))
	return core


## Runs frames of dt_us until the clock passes end_us. Optional hitch: {at_us: dt}.
func _drive(core: Core, dt_us: int, until_us: int, hitches: Dictionary = {}) -> void:
	var clock: FakeClock = core.clock
	while clock.t < until_us:
		var dt := dt_us
		for at in hitches:
			if clock.t >= at and not hitches[at].has("done"):
				dt = hitches[at]["dt"]
				hitches[at]["done"] = true
		clock.advance(dt)
		core.on_frame()


# --- 1. clock -------------------------------------------------------------------------------------------------
func _clock_tests() -> void:
	var real := Clock.new()
	var prev := real.now_us()
	var monotonic := true
	for i in 20000:
		var cur := real.now_us()
		if cur < prev:
			monotonic = false
		prev = cur
	_expect.call(monotonic, "[unit] system clock never goes backwards over 20000 reads (host only; Android clock is [F])")
	_expect.call(typeof(prev) == TYPE_INT, "[unit] clock returns an integer (microseconds)")
	var fake := FakeClock.new()
	fake.t = 5
	_expect.call(fake.now_us() == 5 and fake.advance(7) == 12 and fake.now_us() == 12, "[unit] injected clock only moves when advanced")


# --- 2. buffers -----------------------------------------------------------------------------------------------
func _buffer_tests() -> void:
	var b := MarkBuffer.new(4)
	_expect.call(b.capacity() == 4 and b.size() == 0, "[unit] buffer is preallocated at its capacity")
	for t in [10, 20, 30, 40]:
		b.push(t)
	_expect.call(b.size() == 4 and b.last() == 40, "[unit] buffer stores marks in order")
	var accepted := b.push(50)
	_expect.call(not accepted and b.size() == 4 and b.capacity() == 4 and b.overflow_count() == 1, "[unit] full buffer drops the mark, counts the overflow and never grows")
	_expect.call(b.snapshot() == PackedInt64Array([10, 20, 30, 40]), "[unit] snapshot returns exactly the recorded marks")
	_expect.call(MarkBuffer.capacity_for(600000000, 144) == 86400 + MarkBuffer.MARGIN, "[unit] capacity_for sizes a 600 s capture at 144 Hz")
	b.reset()
	_expect.call(b.size() == 0 and b.overflow_count() == 0, "[unit] reset empties the buffer")


# --- 3. events ------------------------------------------------------------------------------------------------
func _event_tests() -> void:
	var ev := EventLog.new(4)
	ev.record(300, EventLog.Type.RESUME)
	ev.record(100, EventLog.Type.PAUSE)
	ev.record(100, EventLog.Type.NOTE)
	_expect.call(ev.out_of_order_count() == 1, "[unit] an event older than the previous one is counted as out of order")
	_expect.call(ev.ordered_pairs() == [[100, "PAUSE"], [100, "NOTE"], [300, "RESUME"]], "[unit] events are sorted by time and equal times keep arrival order")
	_expect.call(ev.coherence_codes().has("EVENT_OUT_OF_ORDER"), "[unit] coherence reports the ordering problem")
	var c := EventLog.new(8)
	c.record(1, EventLog.Type.RESUME)
	c.record(2, EventLog.Type.PAUSE)
	c.record(3, EventLog.Type.FOCUS_GAINED)
	c.record(4, EventLog.Type.FOCUS_LOST)
	var codes := c.coherence_codes()
	_expect.call(codes.has("RESUME_WITHOUT_PAUSE") and codes.has("FOCUS_GAINED_WITHOUT_LOSS"), "[unit] unmatched RESUME / FOCUS_GAINED are reported")
	_expect.call(codes.has("PAUSE_NOT_RESUMED") and codes.has("FOCUS_NOT_REGAINED"), "[unit] unresolved PAUSE / FOCUS_LOST are reported")
	var ok := EventLog.new(8)
	ok.record(1, EventLog.Type.PAUSE)
	ok.record(2, EventLog.Type.RESUME)
	ok.record(3, EventLog.Type.FOCUS_LOST)
	ok.record(4, EventLog.Type.FOCUS_GAINED)
	_expect.call(ok.coherence_codes().is_empty(), "[unit] a coherent event sequence has no findings")
	var small := EventLog.new(1)
	small.record(1, EventLog.Type.NOTE)
	_expect.call(not small.record(2, EventLog.Type.NOTE) and small.overflow_count() == 1 and small.size() == 1, "[unit] full event log drops and counts, never grows")
	_expect.call(EventLog.NAMES.size() == 7 and EventLog.NAMES[EventLog.Type.APP_BACKGROUND] == "APP_BACKGROUND", "[unit] event names match the frozen schema enum")


# --- 4. regimes -----------------------------------------------------------------------------------------------
func _regime_tests() -> void:
	var r := Regime.new()
	r.configure(1000, 200, 300, 1000)   # WARMUP [1000,1200) COLD [1200,1500) STEADY [1500,2500)
	_expect.call(r.s0_us == 1500 and r.e_us == 2500, "[unit] S0 = start + warmup + cold, E = S0 + steady")
	var expected := {999: Regime.Kind.IDLE, 1000: Regime.Kind.WARMUP, 1199: Regime.Kind.WARMUP, 1200: Regime.Kind.COLD,
		1499: Regime.Kind.COLD, 1500: Regime.Kind.STEADY, 2499: Regime.Kind.STEADY, 2500: Regime.Kind.DONE, 99999: Regime.Kind.DONE}
	var exact := true
	for t in expected:
		exact = exact and r.classify(t) == expected[t]
	_expect.call(exact, "[unit] regime boundaries are exact (start/S0 inclusive, E exclusive)")
	r.observe(1000)
	r.observe(1100)
	r.observe(1250)
	r.observe(1600)
	r.observe(2600)
	_expect.call(r.transitions == 4 and r.current == Regime.Kind.DONE, "[unit] four regime changes are tracked (WARMUP, COLD, STEADY, DONE)")
	_expect.call(r.entered_at(Regime.Kind.STEADY) == 1600 and r.entered_at(Regime.Kind.COLD) == 1250, "[unit] first timestamp seen in each regime is kept")
	var s := Regime.new()
	s.configure(0, 100, 100, 100)
	s.observe(50)
	s.observe(250)      # a stall skips COLD entirely
	_expect.call(s.transitions == 2 and s.current == Regime.Kind.STEADY and s.entered_at(Regime.Kind.COLD) == -1, "[unit] a stall that skips a regime counts as one change and leaves it unvisited")


# --- 5. capture flow, exclusion of WARMUP/COLD, decisive gates ----------------------------------------------
func _capture_flow_tests() -> void:
	var core := _make()
	core.begin(WARMUP, COLD, STEADY)
	_drive(core, 16667, core.regime.e_us + 100000)
	var res := core.evaluate()
	_expect.call(res["validity"] == "VALID" and res["verdict_decisive"] == "PASS", "[unit] nominal 60 fps capture is VALID and PASS (decisive)")
	_expect.call(core.regime.transitions == 4, "[unit] nominal capture passes through all regimes")
	var diag := core.diagnostics()
	_expect.call(diag["regimes"]["WARMUP"]["intervals"] > 0 and diag["regimes"]["COLD"]["intervals"] > 0 and diag["regimes"]["STEADY"]["intervals"] > 0, "[unit] every regime received intervals")
	_expect.call(res["metrics"]["T"] >= STEADY and res["metrics"]["T"] < STEADY + 2 * 16667, "[unit] T covers D and at most one boundary interval (policy A)")
	# slow warm-up must not count: 10 fps in WARMUP, 60 fps afterwards
	var slow := _make()
	slow.begin(WARMUP, COLD, STEADY)
	_drive(slow, 100000, slow.regime.warmup_end_us)
	_drive(slow, 16667, slow.regime.e_us + 100000)
	var rs := slow.evaluate()
	_expect.call(rs["verdict_decisive"] == "PASS" and rs["decisive"]["G1"] == "PASS", "[unit] a slow WARMUP is excluded from STEADY")
	_expect.call(rs["metrics"]["n"] >= 599 and rs["metrics"]["n"] <= 602, "[unit] STEADY interval count is about D / dt (%d)" % rs["metrics"]["n"])
	# hitch in COLD: reported apart, never reaches G5
	var cold := _make()
	cold.begin(WARMUP, COLD, STEADY)
	var at_cold: int = cold.regime.warmup_end_us + 1000000
	_drive(cold, 16667, cold.regime.e_us + 100000, {at_cold: {"dt": 150000}})
	var rc := cold.evaluate()
	_expect.call(cold.diagnostics()["regimes"]["COLD"]["hitches_gt_100ms"] == 1, "[unit] the cold-phase hitch is reported in the COLD summary")
	_expect.call(rc["metrics"]["c100"] == 0 and rc["decisive"]["G5"] == "PASS" and rc["verdict_decisive"] == "PASS", "[unit] a COLD hitch does not contaminate G5")
	# the same hitch in STEADY is decisive
	var hot := _make()
	hot.begin(WARMUP, COLD, STEADY)
	var at_hot: int = hot.regime.s0_us + 3000000
	_drive(hot, 16667, hot.regime.e_us + 100000, {at_hot: {"dt": 150000}})
	var rh := hot.evaluate()
	_expect.call(rh["metrics"]["c100"] == 1 and rh["decisive"]["G5"] == "FAIL" and rh["verdict_decisive"] == "FAIL", "[unit] the same hitch in STEADY fails G5 and the decisive verdict")
	# decisive vs informative through the whole chain: 30 fps-ish with G1 failing
	var low := _make()
	low.begin(WARMUP, COLD, STEADY)
	_drive(low, 40000, low.regime.e_us + 100000)
	var rl := low.evaluate()
	_expect.call(rl["decisive"]["G1"] == "FAIL" and rl["decisive"]["G2"] == "FAIL" and rl["verdict_decisive"] == "FAIL", "[unit] 25 fps fails G1 and G2 and the verdict")
	_expect.call(rl["informative"].has("G7a") and not rl["decisive"].has("G7a"), "[unit] G7a stays in the informative group")


# --- 6. boundary cases (policy A) ------------------------------------------------------------------------------
func _boundary_tests() -> void:
	# marks exactly on S0 and E
	var core := _make(3000, 0)
	core.begin(WARMUP, COLD, STEADY)
	_drive(core, 20000, core.regime.e_us + 20000)
	var r := core.evaluate()
	_expect.call(r["boundary"]["entry_overhang"] == 0 and r["boundary"]["exit_overhang"] == 0, "[unit] marks exactly on S0 and E give zero overhang")
	_expect.call(r["metrics"]["T"] == STEADY and r["metrics"]["n"] == 500, "[unit] exact boundaries select exactly 500 intervals")
	# capture stops before E
	var early := _make()
	early.begin(WARMUP, COLD, STEADY)
	_drive(early, 16667, early.regime.e_us - 500000)
	_expect.call(early.evaluate()["codes"] == ["INVALID_DURATION:NO_EXIT_MARK"], "[unit] no mark at or after E is INVALID (NO_EXIT_MARK)")
	# first mark already after S0
	var late := _make()
	late.begin(WARMUP, COLD, STEADY)
	(late.clock as FakeClock).advance(6000000)
	late.on_frame()
	_drive(late, 16667, late.regime.e_us + 100000)
	_expect.call(late.evaluate()["codes"] == ["INVALID_DURATION:NO_ENTRY_MARK"], "[unit] no mark at or before S0 is INVALID (NO_ENTRY_MARK)")
	# window of zero length
	var degenerate := _make()
	degenerate.begin(WARMUP, COLD, 0)
	_drive(degenerate, 16667, degenerate.regime.e_us + 100000)
	_expect.call(degenerate.evaluate()["codes"] == ["INVALID_WINDOW"], "[unit] D = 0 is INVALID_WINDOW")
	# buffer too small -> marks lost -> never silently accepted
	var tiny := _make(50)
	tiny.begin(WARMUP, COLD, STEADY)
	_drive(tiny, 16667, tiny.regime.e_us + 100000)
	_expect.call(tiny.diagnostics()["mark_overflow"] > 0 and tiny.evaluate()["validity"] == "INVALID", "[unit] buffer overflow is reported and the session is INVALID")


# --- 7. invalid intervals ---------------------------------------------------------------------------------------
func _invalid_interval_tests() -> void:
	var back := _make()
	back.begin(WARMUP, COLD, STEADY)
	var clock: FakeClock = back.clock
	_drive(back, 16667, back.regime.s0_us + 1000000)
	clock.t -= 5000                     # the clock goes backwards
	back.on_frame()
	_drive(back, 16667, back.regime.e_us + 100000)
	_expect.call(back.diagnostics()["nonpositive_intervals"] == 1, "[unit] a backwards clock reading is counted live")
	_expect.call(back.evaluate()["codes"] == ["INVALID_NONPOS"] and back.evaluate()["verdict_decisive"] == "INVALID", "[unit] a non-positive interval makes the session INVALID")
	var dup := _make()
	dup.begin(WARMUP, COLD, STEADY)
	_drive(dup, 16667, dup.regime.s0_us + 1000000)
	dup.on_frame()                      # same timestamp twice
	_drive(dup, 16667, dup.regime.e_us + 100000)
	_expect.call(dup.diagnostics()["nonpositive_intervals"] == 1 and dup.evaluate()["validity"] == "INVALID", "[unit] a repeated timestamp is invalid")
	var big := _make()
	big.begin(WARMUP, COLD, 20000000)
	_drive(big, 16667, big.regime.s0_us + 3000000)
	(big.clock as FakeClock).advance(6000000)
	big.on_frame()
	_drive(big, 16667, big.regime.e_us + 100000)
	var rb := big.evaluate()
	_expect.call(big.diagnostics()["suspect_long_intervals"] == 1 and rb["codes"].has("SUSPECT_LONG") and rb["validity"] == "REVIEW", "[unit] an interval >= 5 s makes the session REVIEW (SUSPECT_LONG)")
	_expect.call(rb["verdict_decisive"] != "PASS", "[unit] a REVIEW session never reads as PASS")
	var huge := _make(3000, 0)
	huge.begin(WARMUP, COLD, 20000000)
	_drive(huge, 16667, huge.regime.s0_us + 1000000)
	(huge.clock as FakeClock).advance(3000000000)
	huge.on_frame()
	_drive(huge, 16667, huge.regime.e_us + 100000)
	_expect.call(huge.evaluate()["codes"] == ["INVALID_INTERVAL_TOO_LARGE"], "[unit] an interval above 2^31 us is rejected by the overflow guard")


# --- 8. events and session validity --------------------------------------------------------------------------------
func _event_effect_tests() -> void:
	var paused := _make()
	paused.begin(WARMUP, COLD, STEADY)
	_drive(paused, 16667, paused.regime.s0_us + 4000000)
	paused.record_event(EventLog.Type.PAUSE)
	_drive(paused, 16667, paused.regime.e_us + 100000)
	var rp := paused.evaluate()
	_expect.call(rp["validity"] == "INVALID" and str(rp["codes"][0]).begins_with("INVALID_EVENT:PAUSE@"), "[unit] a PAUSE inside STEADY invalidates the session")
	var near := _make()
	near.begin(WARMUP, COLD, STEADY)
	_drive(near, 16667, near.regime.s0_us - 1000000)
	near.record_event(EventLog.Type.FOCUS_LOST)
	_drive(near, 16667, near.regime.e_us + 100000)
	var rn := near.evaluate()
	_expect.call(rn["validity"] == "REVIEW" and str(rn["codes"][0]).begins_with("EVENT_NEAR_ENTRY:FOCUS_LOST@"), "[unit] an invalidating event within 2 s before STEADY makes it REVIEW")
	_expect.call(rn["verdict_decisive"] == "REVIEW", "[unit] REVIEW validity gives a REVIEW decisive verdict even when G1-G6 pass")
	var early := _make()
	early.begin(WARMUP, COLD, STEADY)
	_drive(early, 16667, early.regime.start_us + 100000)
	early.record_event(EventLog.Type.PAUSE)     # in WARMUP, far from STEADY
	_drive(early, 16667, early.regime.e_us + 100000)
	_expect.call(early.evaluate()["validity"] == "VALID", "[unit] an event in WARMUP does not affect STEADY")
	var note := _make()
	note.begin(WARMUP, COLD, STEADY)
	_drive(note, 16667, note.regime.s0_us + 4000000)
	note.record_event(EventLog.Type.NOTE)
	_drive(note, 16667, note.regime.e_us + 100000)
	_expect.call(note.evaluate()["validity"] == "VALID", "[unit] a NOTE event never invalidates")
	var unordered := _make()
	unordered.begin(WARMUP, COLD, STEADY)
	_drive(unordered, 16667, unordered.regime.s0_us + 4000000)
	var later: int = (unordered.clock as FakeClock).t
	unordered.events.record(later, EventLog.Type.NOTE)
	unordered.events.record(later - 100, EventLog.Type.PAUSE)   # recorded late, happened earlier
	_drive(unordered, 16667, unordered.regime.e_us + 100000)
	var ru := unordered.evaluate()
	_expect.call(unordered.diagnostics()["event_codes"].has("EVENT_OUT_OF_ORDER"), "[unit] out-of-order events are reported by the capture diagnostics")
	_expect.call(ru["validity"] == "INVALID", "[unit] a late-recorded PAUSE is still placed in time and invalidates the session")
