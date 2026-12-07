extends FsmState
## Terminal state: no input, but the body keeps obeying gravity and friction.

var _player: PlayerController


func enter(_previous_state: StringName, _payload: Dictionary = {}) -> void:
	_player = actor as PlayerController


func physics_update(delta: float) -> void:
	_player.dead_step(delta)
