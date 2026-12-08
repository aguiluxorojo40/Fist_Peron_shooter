class_name FsmState
extends Node
## Base contract for a state owned by StateMachine.

signal transition_requested(target_state: StringName, payload: Dictionary)

## States this one may transition to. Enforced only by machines with validate_transitions enabled.
@export var allowed_targets: Array[StringName] = []

## Set by the owning StateMachine before the first enter(). Typed Node to avoid a class cycle.
var machine: Node
## The node this state controls (StateMachine.actor).
var actor: Node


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
