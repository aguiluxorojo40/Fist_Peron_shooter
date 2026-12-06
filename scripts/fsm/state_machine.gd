class_name StateMachine
extends Node
## Reusable hierarchical building block for player, weapon and AI state graphs.

signal state_changed(previous_state: StringName, current_state: StringName)

@export var initial_state: StringName

var _states: Dictionary = {}
var _current_state: FsmState
var _transition_in_progress := false


func _ready() -> void:
	for child in get_children():
		if child is not FsmState:
			continue
		var state := child as FsmState
		var state_key := StringName(state.name)
		if _states.has(state_key):
			push_error("Duplicate FSM state name: %s" % state_key)
			continue
		_states[state_key] = state
		state.transition_requested.connect(_on_transition_requested)

	if initial_state != &"" and not transition_to(initial_state):
		push_error("FSM initial state is missing or could not be entered: %s" % initial_state)


func transition_to(target_state: StringName, payload: Dictionary = {}) -> bool:
	if _transition_in_progress or not _states.has(target_state):
		return false

	var next_state := _states[target_state] as FsmState
	if next_state == _current_state:
		return false

	_transition_in_progress = true
	var previous_name: StringName = _current_state.name if _current_state != null else &""
	if _current_state != null:
		_current_state.exit(target_state)

	_current_state = next_state
	_current_state.enter(previous_name, payload)
	_transition_in_progress = false
	state_changed.emit(previous_name, target_state)
	return true


func get_current_state_name() -> StringName:
	return StringName(_current_state.name) if _current_state != null else &""


func _process(delta: float) -> void:
	if _current_state != null:
		_current_state.update(delta)


func _physics_process(delta: float) -> void:
	if _current_state != null:
		_current_state.physics_update(delta)


func _unhandled_input(event: InputEvent) -> void:
	if _current_state != null:
		_current_state.handle_input(event)


func _on_transition_requested(target_state: StringName, payload: Dictionary) -> void:
	call_deferred("transition_to", target_state, payload)
