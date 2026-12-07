extends FsmState
## Requests another transition from inside enter() to exercise FSM reentrancy.

var chain_to: StringName = &""
var enter_count := 0


func enter(_previous_state: StringName, _payload: Dictionary = {}) -> void:
	enter_count += 1
	if chain_to != &"":
		machine.transition_to(chain_to)
