class_name PerfStats
extends RefCounted
## Pure frame-time statistics over a fixed window of samples (milliseconds).

var _samples: PackedFloat32Array = PackedFloat32Array()
var capacity := 600
var spike_threshold_ms := 33.4
var _total_frames := 0
var _spikes := 0


func add_frame(ms: float) -> void:
	if ms < 0.0:
		return
	_samples.append(ms)
	if _samples.size() > capacity:
		_samples = _samples.slice(_samples.size() - capacity)
	_total_frames += 1
	if ms > spike_threshold_ms:
		_spikes += 1


func clear() -> void:
	_samples = PackedFloat32Array()
	_total_frames = 0
	_spikes = 0


func sample_count() -> int:
	return _samples.size()


func average_ms() -> float:
	if _samples.is_empty():
		return 0.0
	var total := 0.0
	for v in _samples:
		total += v
	return total / float(_samples.size())


func average_fps() -> float:
	var avg := average_ms()
	return 1000.0 / avg if avg > 0.0 else 0.0


## Nearest-rank percentile (0..100) of the window.
func percentile_ms(p: float) -> float:
	if _samples.is_empty():
		return 0.0
	var sorted := _samples.duplicate()
	sorted.sort()
	var rank := int(ceil(clampf(p, 0.0, 100.0) / 100.0 * float(sorted.size())))
	return sorted[clampi(rank - 1, 0, sorted.size() - 1)]


func max_ms() -> float:
	return percentile_ms(100.0)


func spike_count() -> int:
	return _spikes


func summary() -> Dictionary:
	return {
		"frames_total": _total_frames, "window": _samples.size(),
		"avg_fps": average_fps(), "avg_ms": average_ms(),
		"p50_ms": percentile_ms(50.0), "p95_ms": percentile_ms(95.0), "p99_ms": percentile_ms(99.0), "max_ms": max_ms(),
		"spikes_over_%dms" % int(spike_threshold_ms): _spikes,
	}
