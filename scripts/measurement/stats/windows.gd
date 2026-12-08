extends RefCounted
## Exact 1 s / 5 s window statistics over a monotonic mark series (integer microseconds).
## Port of reference_model/model/gates.py (F_at, sliding_min, tumbling) without Fractions.
##
## F(t) is the cumulative frame count, linear between marks. It is kept as [i, r, d]: F = i + r/d with
## 0 <= r < d (d = length of the interval containing t, or 1 on a mark). Every comparison is an
## integer comparison; no float is used. Overflow bound: every interval d must be <= 2^31 us, so
## that products r*d stay below 2^62 (session_eval.gd rejects larger intervals).
## Pure static functions: no Node, no Engine, no allocation outside the call.

const MAX_INTERVAL_US := 2147483648


## Cumulative frame count at time t (marks[0] <= t). Equivalent to gates.F_at.
static func f_at(marks: PackedInt64Array, t: int) -> Array:
	var n := marks.size() - 1
	if t >= marks[n]:
		return [n, 0, 1]
	var j := marks.bsearch(t, false)  # bisect_right: marks[j-1] <= t < marks[j]
	return [j - 1, t - marks[j - 1], marks[j] - marks[j - 1]]


## phi = F(b) - F(a) as [I, r, d] with 0 <= r < d, valid when a or b is a mark (r == 0 on one side).
static func _phi_single(fb: Array, fa: Array) -> Array:
	if fa[1] == 0:
		return [fb[0] - fa[0], fb[1], fb[2]]
	# fb must be exact here: phi = (fb.i - fa.i - 1) + (fa.d - fa.r) / fa.d
	return [fb[0] - fa[0] - 1, fa[2] - fa[1], fa[2]]


static func _less(x: Array, y: Array) -> bool:
	if x[0] != y[0]:
		return x[0] < y[0]
	return x[1] * y[2] < y[1] * x[2]


## True when F(b) - F(a) >= k, exact for any pair of denominators (the fractional parts differ by < 1).
static func diff_at_least(fb: Array, fa: Array, k: int) -> bool:
	var whole: int = fb[0] - fa[0] - k
	if whole >= 1:
		return true
	if whole <= -1:
		return false
	return fb[1] * fa[2] - fa[1] * fb[2] >= 0


## Exact minimum of F(a+L) - F(a) for a in [m0, mn-L]. Returns [] when the series is shorter than L.
## Candidates are the marks, the marks minus L and both ends, so one of F(a), F(a+L) is always exact.
static func sliding_min(marks: PackedInt64Array, window_us: int) -> Array:
	var m0 := marks[0]
	var mn := marks[marks.size() - 1]
	if mn - m0 < window_us:
		return []
	var hi := mn - window_us
	var best: Array = []
	var cands := PackedInt64Array([m0, hi])
	for m in marks:
		if m >= m0 and m <= hi:
			cands.append(m)
		var s := m - window_us
		if s >= m0 and s <= hi:
			cands.append(s)
	for a in cands:
		var v := _phi_single(f_at(marks, a + window_us), f_at(marks, a))
		if best.is_empty() or _less(v, best):
			best = v
	return best


## Fixed windows a_k = m0 + k*L, k = 0..floor(T/L)-1 (partial tail dropped).
## Returns {"W": windows, "ok": windows with >= min_frames frames, "tail_us": dropped tail}.
static func tumbling(marks: PackedInt64Array, window_us: int, min_frames: int) -> Dictionary:
	var m0 := marks[0]
	var total := marks[marks.size() - 1] - m0
	@warning_ignore("integer_division")
	var w := total / window_us
	var ok := 0
	var prev := f_at(marks, m0)
	for k in w:
		var nxt := f_at(marks, m0 + (k + 1) * window_us)
		if diff_at_least(nxt, prev, min_frames):
			ok += 1
		prev = nxt
	return {"W": w, "ok": ok, "tail_us": total - w * window_us}


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var t := a % b
		a = b
		b = t
	return a


## Canonical text of [I, r, d]: "p" or "p/q" in lowest terms (same encoding as golden vectors); "" -> null.
static func to_text(v: Array) -> Variant:
	if v.is_empty():
		return null
	var num: int = v[0] * v[2] + v[1]
	var den: int = v[2]
	var g := _gcd(num, den)
	@warning_ignore("integer_division")
	num = num / g
	@warning_ignore("integer_division")
	den = den / g
	return str(num) if den == 1 else "%d/%d" % [num, den]


## True when the exact value [I, r, d] is >= k (an integer).
static func at_least(v: Array, k: int) -> bool:
	return v[0] >= k
