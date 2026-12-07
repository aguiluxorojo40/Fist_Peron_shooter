class_name StateMachine
extends Node
## Reusable building block for player, weapon and AI state graphs. See ADR-0009.

signal state_changed(previous_state: StringName, current_state: StringName)
signal transition_rejected(from_state: StringName, to_state: StringName, reason: String)

const MAX_CHAINED_TRANSITIONS := 8

@export var initial_state: StringName
## The node the states control. Defaults to this machine's parent.
@export var actor: Node
## When true, only transitions listed in the current state's allowed_targets are accepted.
@export var validate_transitions := false

var _states: Dictionary = {}
var _current_state: FsmState
var _transition_in_progress := false
var _queue: Array[Dictionary] = []


func _ready() -> void:
	if actor == null:
		actor = get_parent()
	for child in get_children():
		if child is not FsmState:
			continue
		var state := child as FsmState
		var state_key := StringName(state.name)
		if _states.has(state_key):
			push_error("Duplicate FSM state name: %s" % state_key)
			continue
		_states[state_key] = state
		state.machine = self
		state.actor = actor
		state.transition_requested.connect(_on_transition_requested)

	if validate_transitions:
		for problem in validate_graph():
			LogService.error("FSM graph problem", {"machine": str(get_path()), "problem": problem})

	if initial_state != &"" and not transition_to(initial_state):
		push_error("FSM initial state is missing or could not be entered: %s" % initial_state)


## Whether a transition to target would be accepted right now.
func can_transition_to(target_state: StringName) -> bool:
	if not _states.has(target_state) or _states[target_state] == _current_state:
		return false
	if validate_transitions and _current_state != null:
		return target_state in _current_state.allowed_targets
	return true


## Requests a transition. Returns true if it was performed, or accepted for later when another
## transition is in progress (it is then validated when dequeued).
func transition_to(target_state: StringName, payload: Dictionary = {}) -> bool:
	if _transition_in_progress:
		_queue.append({"target": target_state, "payload": payload})
		return true

	var performed := _perform(target_state, payload)
	_drain_queue()
	return performed


func get_current_state_name() -> StringName:
	return StringName(_current_state.name) if _current_state != null else &""


## Returns human-readable problems: missing initial state, unknown targets, states unreachable from the initial state.
func validate_graph() -> PackedStringArray:
	var problems := PackedStringArray()
	if initial_state == &"" or not _states.has(initial_state):
		problems.append("initial state '%s' does not exist" % initial_state)
	for state_name: StringName in _states:
		for target: StringName in (_states[state_name] as FsmState).allowed_targets:
			if not _states.has(target):
				problems.append("%s declares unknown target '%s'" % [state_name, target])

	if _states.has(initial_state):
		var reachable := {initial_state: true}
		var frontier: Array[StringName] = [initial_state]
		while not frontier.is_empty():
			var current: StringName = frontier.pop_back()
			for target: StringName in (_states[current] as FsmState).allowed_targets:
				if _states.has(target) and not reachable.has(target):
					reachable[target] = true
					frontier.append(target)
		for state_name: StringName in _states:
			if not reachable.has(state_name):
				problems.append("%s is unreachable from '%s'" % [state_name, initial_state])
	return problems


func _perform(target_state: StringName, payload: Dictionary) -> bool:
	if not _states.has(target_state):
		_reject(target_state, "unknown state")
		return false

	var next_state := _states[target_state] as FsmState
	if next_state == _current_state:
		return false
	if validate_transitions and _current_state != null and target_state not in _current_state.allowed_targets:
		_reject(target_state, "transition not declared in allowed_targets")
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


func _drain_queue() -> void:
	var chained := 0
	while not _queue.is_empty() and not _transition_in_progress:
		if chained >= MAX_CHAINED_TRANSITIONS:
			LogService.error("FSM transition chain limit exceeded", {"machine": str(get_path()), "limit": MAX_CHAINED_TRANSITIONS})
			var dropped: StringName = _queue[0]["target"]
			_queue.clear()
			_reject(dropped, "chain limit exceeded")
			return
		var request: Dictionary = _queue.pop_front()
		_perform(request["target"], request["payload"])
		chained += 1


func _reject(target_state: StringName, reason: String) -> void:
	var from_state := get_current_state_name()
	LogService.warning("FSM transition rejected", {"machine": str(get_path()), "from": String(from_state), "to": String(target_state), "reason": reason})
	transition_rejected.emit(from_state, target_state, reason)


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
