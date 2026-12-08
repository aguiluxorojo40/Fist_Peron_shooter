extends RefCounted
## Temporal capture core: clock -> marks -> regime, plus events. No Node, no SceneTree, no rendering, no Android API:
## the (T8) capturer Node will only call on_frame() once per frame. All dependencies are injected.
##
## Critical path on_frame(): one clock read, integer comparisons, one preallocated write. No allocation (R02).
## Heavy work (snapshot, sorting, statistics) happens only in evaluate(), after the capture.

const Clock := preload("res://scripts/measurement/core/clock.gd")
const MarkBuffer := preload("res://scripts/measurement/core/mark_buffer.gd")
const EventLog := preload("res://scripts/measurement/core/event_log.gd")
const Regime := preload("res://scripts/measurement/core/regime.gd")
const SessionEval := preload("res://scripts/measurement/stats/session_eval.gd")

const SUSPECT_LONG_US := 5000000
const HITCH_US := 100000
const KINDS := 5

var clock: Clock
var marks: MarkBuffer
var events: EventLog
var regime: Regime

var _started := false
var _last_us := -1
var _nonpositive := 0
var _long := 0
var _n := PackedInt64Array()        # intervals ending in each regime
var _max_dt := PackedInt64Array()   # longest interval ending in each regime
var _hitches := PackedInt64Array()  # intervals > 100 ms ending in each regime


func _init(p_clock: Clock, p_marks: MarkBuffer, p_events: EventLog) -> void:
	clock = p_clock
	marks = p_marks
	events = p_events
	regime = Regime.new()
	_n.resize(KINDS)
	_max_dt.resize(KINDS)
	_hitches.resize(KINDS)


## Anchors the regime plan at the current clock reading.
func begin(warmup_us: int, cold_us: int, steady_us: int) -> void:
	regime.configure(clock.now_us(), warmup_us, cold_us, steady_us)
	_started = true


func is_started() -> bool:
	return _started


## Frame-path entry point. Returns the regime of this frame's mark.
func on_frame() -> int:
	var t := clock.now_us()
	var k := regime.observe(t)
	if _last_us >= 0:
		var dt := t - _last_us
		if dt <= 0:
			_nonpositive += 1
		elif dt >= SUSPECT_LONG_US:
			_long += 1
		_n[k] += 1
		if dt > _max_dt[k]:
			_max_dt[k] = dt
		if dt > HITCH_US:
			_hitches[k] += 1
	marks.push(t)
	_last_us = t
	return k


## Records an event at the current clock reading (preallocated; also safe during STEADY).
func record_event(type: int) -> bool:
	return events.record(clock.now_us(), type)


## Capture-level findings: invalid and suspect intervals seen live, overflow, per-regime interval summary.
func diagnostics() -> Dictionary:
	var per := {}
	for k in KINDS:
		per[Regime.NAMES[k]] = {"intervals": _n[k], "max_dt_us": _max_dt[k], "hitches_gt_100ms": _hitches[k]}
	return {
		"nonpositive_intervals": _nonpositive,
		"suspect_long_intervals": _long,
		"mark_overflow": marks.overflow_count(),
		"event_codes": events.coherence_codes(),
		"regimes": per,
		"regime_transitions": regime.transitions,
	}


## Post-capture evaluation of the STEADY window with the corrected (decisive/informative) logic.
func evaluate() -> Dictionary:
	return SessionEval.evaluate(marks.snapshot(), regime.s0_us, regime.e_us, events.ordered_pairs())
