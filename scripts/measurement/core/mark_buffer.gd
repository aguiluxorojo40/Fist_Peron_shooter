extends RefCounted
## Preallocated, append-only buffer of frame marks (int64 microseconds). Capacity is fixed at construction;
## push() never grows it: a full buffer counts the overflow and drops the mark (the session is then flagged,
## never silently truncated). push() performs no allocation (R02).

const MARGIN := 64

var _data := PackedInt64Array()
var _count := 0
var _overflow := 0


## Capacity that holds total_us of capture at up to max_hz frames per second, plus a safety margin.
static func capacity_for(total_us: int, max_hz: int) -> int:
	@warning_ignore("integer_division")
	return total_us * max_hz / 1000000 + MARGIN


func _init(capacity: int = 1024) -> void:
	_data.resize(maxi(capacity, 2))


func push(t_us: int) -> bool:
	if _count >= _data.size():
		_overflow += 1
		return false
	_data[_count] = t_us
	_count += 1
	return true


func size() -> int:
	return _count


func capacity() -> int:
	return _data.size()


func overflow_count() -> int:
	return _overflow


func at(i: int) -> int:
	return _data[i]


func last() -> int:
	return _data[_count - 1] if _count > 0 else -1


func reset() -> void:
	_count = 0
	_overflow = 0


## Copy of the recorded marks (allocates; call after the capture, never from the frame path).
func snapshot() -> PackedInt64Array:
	return _data.slice(0, _count)
