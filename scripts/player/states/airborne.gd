extends FsmState
## Jumping or falling.

var _player: PlayerController


func enter(_previous_state: StringName, _payload: Dictionary = {}) -> void:
	_player = actor as PlayerController


func physics_update(delta: float) -> void:
	_player.physics_step(delta)
	if _player.is_on_floor():
		var next_state: StringName = &"Moving" if _player.has_movement_intent() else &"Idle"
		transition_requested.emit(next_state, {})
