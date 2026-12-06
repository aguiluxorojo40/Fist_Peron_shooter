class_name FsmState
extends Node
## Base contract for a state owned by StateMachine.

signal transition_requested(target_state: StringName, payload: Dictionary)


func enter(_previous_state: StringName, _payload: Dictionary = {}) -> void:
	pass


func exit(_next_state: StringName) -> void:
	pass


func update(_delta: float) -> void:
	pass


func physics_update(_delta: float) -> void:
	pass


func handle_input(_event: InputEvent) -> void:
	pass
