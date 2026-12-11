class_name PerformanceProfiler
extends RefCounted
## Gates G1-G8 of the FPS measurement spec (v4.1) over a raw frame-interval series, with integer µs arithmetic and no
## hidden tolerances. Independent re-implementation of the published gate definitions: nothing is imported from the
## measurement branch. The thresholds marked "provisional" in the spec stay provisional here: the best possible
## outcome is APPROVED_PROVISIONAL, never CERTIFIED.

const P95_LIMIT_US := 34330       # G2 [P], also the G6 streak threshold
const P99_PASS_US := 41700        # G3
const P99_REVIEW_US := 50000      # G3
const HITCH_US := 50000           # G4
const SEVERE_US := 100000         # G5
const MIN_DURATION_US := 115_000_000
const INVALIDATING := ["PAUSE", "RESUME", "FOCUS_LOST", "FOCUS_GAINED", "PROFILE_CHANGE", "APP_BACKGROUND"]
const LIMITATIONS := [
	"Serie primaria: intervalo entre ejecuciones de _process (Time.get_ticks_usec). No es tiempo de presentación.",
	"Tiempo de GPU: NOT_MEASURED (el backend GLES de Android no emite consultas de marca de tiempo).",
	"Presentación real en pantalla: NOT_MEASURED (ninguna API de Godot la expone).",
	"Temperatura y batería: NOT_MEASURED (sin API).",
	"Umbrales G2 y racha G6 provisionales: el máximo resultado posible es APPROVED_PROVISIONAL.",
]


static func percentile_us(sorted: PackedInt64Array, p: int) -> int:
	var n := sorted.size()
	if n == 0:
		return 0
	var rank := (p * n + 99) / 100  # nearest-rank, integers only
	return sorted[clampi(rank, 1, n) - 1]


## dts: frame intervals in µs. events: [{"name": String, "t_us": int}] measured from the start of the series.
static func evaluate(dts: PackedInt64Array, events := [], min_duration_us := MIN_DURATION_US) -> Dictionary:
	var n := dts.size()
	var out := {"spec": "FPS measurement spec v4.1 (G1-G8)", "n": n, "limitations": LIMITATIONS, "gates": {}, "validity": "VALID",
		"verdict_decisive": "NOT_MEASURED", "certification": "NONE"}
	var total := 0
	for d in dts:
		total += d
	out["T_us"] = total
	if n == 0:
		out["validity"] = "INVALID_DURATION"
		return out
	for d in dts:
		if d <= 0:
			out["validity"] = "INVALID_NONPOS"
			return out
	if total < min_duration_us:
		out["validity"] = "INVALID_DURATION"
		out["needed_us"] = min_duration_us - total
		return out
	for e in events:
		if INVALIDATING.has(String(e.get("name", ""))) and int(e.get("t_us", -1)) > 0 and int(e["t_us"]) <= total:
			out["validity"] = "INVALID_EVENT"
			out["event"] = e
			return out
	var sorted := dts.duplicate()
	sorted.sort()
	var p95 := percentile_us(sorted, 95)
	var p99 := percentile_us(sorted, 99)
	var over_hitch := 0
	var over_severe := 0
	var run := 0
	var longest := 0
	for d in dts:
		if d > HITCH_US:
			over_hitch += 1
		if d > SEVERE_US:
			over_severe += 1
		if d > P95_LIMIT_US:
			run += 1
			longest = maxi(longest, run)
		else:
			run = 0
	var g := {}
	g["G1"] = {"verdict": "PASS" if n * 1_000_000 >= 30 * total else "FAIL", "n": n, "T_us": total, "rule": "n*1e6 >= 30*T", "decisive": true}
	g["G2"] = {"verdict": "PASS" if p95 <= P95_LIMIT_US else "FAIL", "p95_us": p95, "limit_us": P95_LIMIT_US, "decisive": true, "provisional": true}
	g["G3"] = {"verdict": "PASS" if p99 <= P99_PASS_US else ("REVIEW" if p99 <= P99_REVIEW_US else "FAIL"), "p99_us": p99, "decisive": true}
	g["G4"] = {"verdict": "PASS" if over_hitch * 1000 <= 5 * n else "FAIL", "over_50ms": over_hitch, "decisive": true}
	g["G5"] = {"verdict": "PASS" if over_severe == 0 else "FAIL", "over_100ms": over_severe, "decisive": true}
	g["G6"] = {"verdict": "PASS" if longest <= 3 else ("REVIEW" if longest <= 5 else "FAIL"), "longest_streak": longest, "decisive": true, "provisional": true, "calibrated": false}
	var marks := PackedInt64Array([0])
	for d in dts:
		marks.append(marks[marks.size() - 1] + d)
	g["G7a"] = _window_gate(marks, 1_000_000, 24, false)
	g["G7b"] = _fixed_windows_gate(marks)
	g["G7c"] = _window_gate(marks, 5_000_000, 140, false)
	g["G8"] = {"verdict": "NOT_MEASURED", "reason": "E (tiempo de errores/hitches del motor) no se mide en esta build", "decisive": false}
	out["gates"] = g
	var verdict := "PASS"
	for id in ["G1", "G2", "G3", "G4", "G5", "G6"]:
		var v := String(g[id]["verdict"])
		if v == "FAIL":
			verdict = "FAIL"
			break
		if v == "REVIEW":
			verdict = "REVIEW"
	out["verdict_decisive"] = verdict
	out["certification"] = "APPROVED_PROVISIONAL" if verdict == "PASS" else "NONE"
	return out


## Frames inside the shortest sliding window of `span_us`: min over windows of (frames) must be >= min_frames scaled to the span.
static func _window_gate(marks: PackedInt64Array, span_us: int, min_frames: int, _unused: bool) -> Dictionary:
	if marks[marks.size() - 1] < span_us:
		return {"verdict": "NOT_MEASURED", "reason": "ventana más corta que %d s" % (span_us / 1_000_000), "decisive": false, "provisional": true}
	var worst := 1 << 60
	var j := 0
	for i in marks.size():
		while j < marks.size() and marks[j] - marks[i] < span_us:
			j += 1
		if j >= marks.size():
			break
		worst = mini(worst, j - i)  # frames fully inside [marks[i], marks[j]) with marks[j]-marks[i] >= span
	return {"verdict": "PASS" if worst >= min_frames else "FAIL", "min_frames": worst, "required": min_frames, "decisive": false, "provisional": true}


static func _fixed_windows_gate(marks: PackedInt64Array) -> Dictionary:
	var total := marks[marks.size() - 1]
	var windows := total / 1_000_000
	if windows < 1:
		return {"verdict": "NOT_MEASURED", "reason": "menos de 1 s", "decisive": false, "provisional": true}
	var ok := 0
	var idx := 0
	for w in windows:
		var lo := w * 1_000_000
		var hi := lo + 1_000_000
		var frames := 0
		while idx < marks.size() - 1 and marks[idx + 1] <= hi:
			if marks[idx] >= lo:
				frames += 1
			idx += 1
		if frames >= 28:
			ok += 1
	return {"verdict": "PASS" if ok * 100 >= 95 * windows else "FAIL", "windows": windows, "ok": ok, "decisive": false, "provisional": true}
