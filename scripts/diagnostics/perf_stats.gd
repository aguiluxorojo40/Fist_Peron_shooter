class_name PerfStats
extends RefCounted
## Frame-interval statistics over a fixed-capacity ring buffer. The ORIGINAL measurement is an integer number of
## microseconds (monotonic clock): it is stored, summed and returned as int64 and never passes through a float.
## Millisecond accessors are derived views.
## add_frame is O(1) and allocation-free once the ring is full (the oldest sample is overwritten and subtracted from the
## running sum/spike count). All percentiles of one summary share a single cached sort, rebuilt only after new samples.

var capacity := 18000:
	set(v):
		v = maxi(v, 1)
		if v == capacity:
			return
		var keep := _chronological()
		var seq := _seq
		capacity = v
		_ring = PackedInt64Array()
		_head = 0
		_count = 0
		_window_sum_us = 0
		_spikes = 0
		_sorted_valid = false
		for i in range(maxi(keep.size() - v, 0), keep.size()):
			_push(keep[i])
		_seq = seq  # absolute sequence numbers (segment start) must not move
var spike_threshold_ms := 33.3
var _ring: PackedInt64Array = PackedInt64Array()
var _head := 0            # next write slot
var _count := 0           # valid samples in the ring
var _seq := 0             # samples ever stored (absolute sequence number of the next sample)
var _total_frames := 0
var _spikes := 0
var _total_duration_us := 0
var _window_sum_us := 0
var _sorted: PackedInt64Array = PackedInt64Array()
var _sorted_valid := false
## Absolute sequence number of the first sample of the current contiguous segment (see mark_break / segment_us).
var _segment_seq := 0


func _spike_us() -> int:
	return roundi(spike_threshold_ms * 1000.0)


func _push(us: int) -> void:
	if _ring.size() != capacity:
		_ring.resize(capacity)
	if _count == capacity:
		var old := _ring[_head]
		_window_sum_us -= old
		if old > _spike_us():
			_spikes -= 1
	else:
		_count += 1
	_ring[_head] = us
	_head = (_head + 1) % capacity
	_window_sum_us += us
	if us > _spike_us():
		_spikes += 1
	_seq += 1


## Primary entry: one frame interval in integer microseconds.
func add_interval_us(us: int) -> void:
	if us < 0:
		return
	_push(us)
	_sorted_valid = false
	_total_frames += 1
	_total_duration_us += us


## Convenience for callers that only have milliseconds (rounded once to the nearest microsecond).
func add_frame(ms: float) -> void:
	if ms < 0.0:
		return
	add_interval_us(roundi(ms * 1000.0))


func clear() -> void:
	_ring = PackedInt64Array()
	_head = 0
	_count = 0
	_seq = 0
	_segment_seq = 0
	_sorted = PackedInt64Array()
	_sorted_valid = false
	_total_frames = 0
	_spikes = 0
	_total_duration_us = 0
	_window_sum_us = 0


func sample_count() -> int:
	return _count


## Window samples oldest -> newest.
func _chronological(from_offset: int = 0) -> PackedInt64Array:
	var out := PackedInt64Array()
	var n := _count - from_offset
	if n <= 0:
		return out
	out.resize(n)
	var start := (_head - _count + from_offset + capacity) % capacity
	for i in n:
		out[i] = _ring[(start + i) % capacity]
	return out


## Offset (inside the window) of the current segment; a segment older than the window is clipped to the window.
func _segment_offset() -> int:
	return clampi(_segment_seq - (_seq - _count), 0, _count)


## The next frames are not contiguous with the previous ones (pause, resume, focus or profile change).
func mark_break() -> void:
	_segment_seq = _seq


## The ORIGINAL integer-microsecond intervals of the current contiguous segment (input of PerformanceProfiler).
func segment_us() -> PackedInt64Array:
	return _chronological(_segment_offset())


func segment_seconds() -> float:
	var total := 0
	for v in _chronological(_segment_offset()):
		total += v
	return float(total) / 1e6


func average_ms() -> float:
	if _count == 0:
		return 0.0
	return float(_window_sum_us) / float(_count) / 1000.0


func average_fps() -> float:
	var avg := average_ms()
	return 1000.0 / avg if avg > 0.0 else 0.0


## Nearest-rank percentile (0..100) of the window, integer microseconds.
func percentile_us(p: float) -> int:
	if _count == 0:
		return 0
	if not _sorted_valid:
		_sorted = _chronological()
		_sorted.sort()
		_sorted_valid = true
	var rank := int(ceil(clampf(p, 0.0, 100.0) / 100.0 * float(_sorted.size())))
	return _sorted[clampi(rank - 1, 0, _sorted.size() - 1)]


func percentile_ms(p: float) -> float:
	return float(percentile_us(p)) / 1000.0


func max_ms() -> float:
	return percentile_ms(100.0)


func spike_count() -> int:
	return _spikes


func summary() -> Dictionary:
	return {
		"frames_total": _total_frames, "window": _count,
		"window_duration_sec": float(_window_sum_us) / 1e6,
		"total_duration_sec": float(_total_duration_us) / 1e6,
		"avg_fps": average_fps(), "avg_ms": average_ms(),
		"p50_ms": percentile_ms(50.0), "p95_ms": percentile_ms(95.0), "p99_ms": percentile_ms(99.0), "max_ms": max_ms(),
		"spikes_over_33_3ms": _spikes,
		"spikes_over_33_3ms_percent": 100.0 * float(_spikes) / float(_count) if _count > 0 else 0.0,
	}
