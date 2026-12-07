extends FsmState
## Standing still on the ground.

var _player: PlayerController


func enter(_previous_state: StringName, _payload: Dictionary = {}) -> void:
	_player = actor as PlayerController


func physics_update(delta: float) -> void:
	_player.physics_step(delta)
	if not _player.is_on_floor():
		transition_requested.emit(&"Airborne", {})
	elif _player.has_movement_intent():
		transition_requested.emit(&"Moving", {})
