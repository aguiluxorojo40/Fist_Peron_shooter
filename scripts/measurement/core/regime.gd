extends RefCounted
## Capture regimes on the monotonic clock. Plan anchored at start_us:
##   WARMUP [start, start+warmup)   COLD [start+warmup, S0)   STEADY [S0, E)   DONE [E, ...)
## with S0 = start + warmup + cold and E = S0 + steady. Only the STEADY set (policy A, session_eval.gd) feeds the
## gates; WARMUP and COLD intervals are recorded and reported apart so that cold-phase hitches never contaminate G5 (R32).
## observe() is integer-only and allocation-free.

enum Kind { IDLE, WARMUP, COLD, STEADY, DONE }

const NAMES: Array[String] = ["IDLE", "WARMUP", "COLD", "STEADY", "DONE"]

var start_us := 0
var warmup_end_us := 0
var s0_us := 0
var e_us := 0
var current := Kind.IDLE
var transitions := 0
var _entered := PackedInt64Array([-1, -1, -1, -1, -1])


func configure(start: int, warmup_us: int, cold_us: int, steady_us: int) -> void:
	start_us = start
	warmup_end_us = start + warmup_us
	s0_us = warmup_end_us + cold_us
	e_us = s0_us + steady_us
	current = Kind.IDLE
	transitions = 0
	_entered.fill(-1)


## Pure classification of a timestamp against the plan.
func classify(t_us: int) -> int:
	if t_us < start_us:
		return Kind.IDLE
	if t_us < warmup_end_us:
		return Kind.WARMUP
	if t_us < s0_us:
		return Kind.COLD
	if t_us < e_us:
		return Kind.STEADY
	return Kind.DONE


## Classifies t and tracks regime changes (a regime may be skipped by a long stall; that still counts one transition).
func observe(t_us: int) -> int:
	var k := classify(t_us)
	if k != current:
		current = k as Kind
		transitions += 1
		if _entered[k] < 0:
			_entered[k] = t_us
	return k


## First timestamp observed in regime k, or -1.
func entered_at(k: int) -> int:
	return _entered[k]
