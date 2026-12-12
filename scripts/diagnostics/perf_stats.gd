class_name PerfStats
extends RefCounted
## Frame-interval statistics over a bounded window (milliseconds).
## Cost model: add_frame is O(1) amortized (running sums, batch trim); every percentile of one summary shares a single
## cached sort that is only rebuilt after new samples arrive.

const TRIM_BATCH := 600

var _samples: PackedFloat32Array = PackedFloat32Array()
var capacity := 18000
var spike_threshold_ms := 33.3
var _total_frames := 0
var _spikes := 0
var _total_duration_ms := 0.0
var _window_sum_ms := 0.0
var _sorted: PackedFloat32Array = PackedFloat32Array()
var _sorted_valid := false
## Index of the first sample of the current contiguous segment (see mark_break / segment_us).
var _segment_start := 0


func add_frame(ms: float) -> void:
	if ms < 0.0:
		return
	_samples.append(ms)
	_sorted_valid = false
	_total_frames += 1
	_total_duration_ms += ms
	_window_sum_ms += ms
	if ms > spike_threshold_ms:
		_spikes += 1
	if _samples.size() > capacity:
		var trim_count := mini(TRIM_BATCH, _samples.size() - capacity)
		for i in trim_count:
			var v := _samples[i]
			_window_sum_ms -= v
			if v > spike_threshold_ms:
				_spikes -= 1
		_samples = _samples.slice(trim_count)
		_segment_start = maxi(_segment_start - trim_count, 0)


func clear() -> void:
	_samples = PackedFloat32Array()
	_sorted = PackedFloat32Array()
	_sorted_valid = false
	_total_frames = 0
	_spikes = 0
	_total_duration_ms = 0.0
	_window_sum_ms = 0.0
	_segment_start = 0


func sample_count() -> int:
	return _samples.size()


## The next frames are not contiguous with the previous ones (pause, resume, focus or profile change).
func mark_break() -> void:
	_segment_start = _samples.size()


## Integer-microsecond intervals of the current contiguous segment (input of PerformanceProfiler).
func segment_us() -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(_samples.size() - _segment_start)
	for i in out.size():
		out[i] = roundi(_samples[_segment_start + i] * 1000.0)
	return out


func segment_seconds() -> float:
	var total := 0.0
	for i in range(_segment_start, _samples.size()):
		total += _samples[i]
	return total / 1000.0


func average_ms() -> float:
	if _samples.is_empty():
		return 0.0
	return _window_sum_ms / float(_samples.size())


func average_fps() -> float:
	var avg := average_ms()
	return 1000.0 / avg if avg > 0.0 else 0.0


## Nearest-rank percentile (0..100) of the window.
func percentile_ms(p: float) -> float:
	if _samples.is_empty():
		return 0.0
	if not _sorted_valid:
		_sorted = _samples.duplicate()
		_sorted.sort()
		_sorted_valid = true
	var rank := int(ceil(clampf(p, 0.0, 100.0) / 100.0 * float(_sorted.size())))
	return _sorted[clampi(rank - 1, 0, _sorted.size() - 1)]


func max_ms() -> float:
	return percentile_ms(100.0)


func spike_count() -> int:
	return _spikes


func summary() -> Dictionary:
	return {
		"frames_total": _total_frames, "window": _samples.size(),
		"window_duration_sec": _window_sum_ms / 1000.0,
		"total_duration_sec": _total_duration_ms / 1000.0,
		"avg_fps": average_fps(), "avg_ms": average_ms(),
		"p50_ms": percentile_ms(50.0), "p95_ms": percentile_ms(95.0), "p99_ms": percentile_ms(99.0), "max_ms": max_ms(),
		"spikes_over_33_3ms": _spikes,
		"spikes_over_33_3ms_percent": 100.0 * float(_spikes) / float(_samples.size()) if not _samples.is_empty() else 0.0,
	}
