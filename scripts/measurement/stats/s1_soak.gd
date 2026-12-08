extends RefCounted
## Soak drift criterion S1 (informative, tier [P], A5): 100*F(last window) >= 95*F(first window).
## Port of gates.soak_s1. Never part of a verdict.

const Windows := preload("res://scripts/measurement/stats/windows.gd")
const GUARD := 4000000000000000000.0  # 4e18: stay far from int64 overflow in the cross products


## Returns {} when the series is shorter than two windows, else {f_first, f_last (text), ok (bool|null)}.
## ok is null (NOT_MEASURED) if the exact comparison could overflow int64.
static func evaluate(marks: PackedInt64Array, window_us: int = 120000000) -> Dictionary:
	var m0 := marks[0]
	var mn := marks[marks.size() - 1]
	if mn - m0 < 2 * window_us:
		return {}
	var first := Windows.f_at(marks, m0 + window_us)  # F(m0) = 0
	var tail := Windows.f_at(marks, mn - window_us)
	var n := marks.size() - 1
	# last = n - F(mn - window) = (n - i) - r/d
	var last: Array
	if tail[1] == 0:
		last = [n - tail[0], 0, tail[2]]
	else:
		last = [n - tail[0] - 1, tail[2] - tail[1], tail[2]]
	var num1: int = first[0] * first[2] + first[1]
	var num2: int = last[0] * last[2] + last[1]
	var ok: Variant = null
	if float(num2) * float(first[2]) * 100.0 < GUARD and float(num1) * float(last[2]) * 95.0 < GUARD:
		ok = 100 * num2 * first[2] >= 95 * num1 * last[2]
	return {"f_first": Windows.to_text(first), "f_last": Windows.to_text(last), "ok": ok}
