extends RefCounted
## Preallocated log of session events (pause, focus, profile change, ...). Events are stored in arrival order;
## ordered_pairs() returns them sorted by time (stable) in the [t_us, type_name] shape used by the evaluator.
## record() performs no allocation. Types match session.schema.json (events.type).

enum Type { PAUSE, RESUME, FOCUS_LOST, FOCUS_GAINED, PROFILE_CHANGE, APP_BACKGROUND, NOTE }

const NAMES: Array[String] = ["PAUSE", "RESUME", "FOCUS_LOST", "FOCUS_GAINED", "PROFILE_CHANGE", "APP_BACKGROUND", "NOTE"]

var _t := PackedInt64Array()
var _type := PackedByteArray()
var _count := 0
var _overflow := 0
var _out_of_order := 0


func _init(capacity: int = 256) -> void:
	_t.resize(capacity)
	_type.resize(capacity)


func record(t_us: int, type: int) -> bool:
	if _count >= _t.size():
		_overflow += 1
		return false
	if _count > 0 and t_us < _t[_count - 1]:
		_out_of_order += 1
	_t[_count] = t_us
	_type[_count] = type
	_count += 1
	return true


func size() -> int:
	return _count


func overflow_count() -> int:
	return _overflow


func out_of_order_count() -> int:
	return _out_of_order


func reset() -> void:
	_count = 0
	_overflow = 0
	_out_of_order = 0


## [[t_us, "NAME"], ...] sorted by time; events with equal time keep their arrival order.
func ordered_pairs() -> Array:
	var idx: Array = []
	for i in _count:
		idx.append(i)
	for i in range(1, idx.size()):  # stable insertion sort on (t, arrival index)
		var cur: int = idx[i]
		var j := i - 1
		while j >= 0 and _t[idx[j]] > _t[cur]:
			idx[j + 1] = idx[j]
			j -= 1
		idx[j + 1] = cur
	var out: Array = []
	for i in idx:
		out.append([_t[i], NAMES[_type[i]]])
	return out


## Coherence findings over the time-ordered events (informative codes; the evaluator decides validity).
func coherence_codes() -> Array[String]:
	var codes: Array[String] = []
	if _out_of_order > 0:
		codes.append("EVENT_OUT_OF_ORDER")
	if _overflow > 0:
		codes.append("EVENT_LOG_OVERFLOW")
	var paused := false
	var unfocused := false
	for pair in ordered_pairs():
		match pair[1]:
			"PAUSE":
				if paused:
					codes.append("PAUSE_WHILE_PAUSED")
				paused = true
			"RESUME":
				if not paused:
					codes.append("RESUME_WITHOUT_PAUSE")
				paused = false
			"FOCUS_LOST":
				if unfocused:
					codes.append("FOCUS_LOST_WHILE_UNFOCUSED")
				unfocused = true
			"FOCUS_GAINED":
				if not unfocused:
					codes.append("FOCUS_GAINED_WITHOUT_LOSS")
				unfocused = false
	if paused:
		codes.append("PAUSE_NOT_RESUMED")
	if unfocused:
		codes.append("FOCUS_NOT_REGAINED")
	return codes
