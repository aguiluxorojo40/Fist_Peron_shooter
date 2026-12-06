extends FsmState
## Instrumented state used by headless runtime tests.

var enter_count := 0
var exit_count := 0
var last_payload: Dictionary = {}


func enter(_previous_state: StringName, payload: Dictionary = {}) -> void:
	enter_count += 1
	last_payload = payload.duplicate(true)


func exit(_next_state: StringName) -> void:
	exit_count += 1
