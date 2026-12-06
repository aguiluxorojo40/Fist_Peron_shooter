extends Node
## Owns the high-level runtime phase and validates legal transitions.

enum Phase {
	BOOT,
	MENU,
	LOADING,
	PLAYING,
	PAUSED,
}

signal phase_changed(previous_phase: Phase, current_phase: Phase)

var current_phase: Phase = Phase.BOOT:
	set(value):
		if value == current_phase:
			return
		if not _is_transition_allowed(current_phase, value):
			LogService.warning("Rejected game phase transition", {"from": Phase.keys()[current_phase], "to": Phase.keys()[value]})
			push_warning("Rejected game phase transition: %s -> %s" % [
				Phase.keys()[current_phase],
				Phase.keys()[value],
			])
			return
		var previous_phase := current_phase
		current_phase = value
		phase_changed.emit(previous_phase, current_phase)


func transition_to(next_phase: Phase) -> bool:
	LogService.debug("Game phase transition requested", {"from": Phase.keys()[current_phase], "to": Phase.keys()[next_phase]})
	if next_phase == current_phase or not _is_transition_allowed(current_phase, next_phase):
		return false
	current_phase = next_phase
	return current_phase == next_phase


func _is_transition_allowed(from_phase: Phase, to_phase: Phase) -> bool:
	match from_phase:
		Phase.BOOT:
			return to_phase in [Phase.MENU, Phase.LOADING]
		Phase.MENU:
			return to_phase == Phase.LOADING
		Phase.LOADING:
			return to_phase in [Phase.MENU, Phase.PLAYING]
		Phase.PLAYING:
			return to_phase in [Phase.PAUSED, Phase.LOADING, Phase.MENU]
		Phase.PAUSED:
			return to_phase in [Phase.PLAYING, Phase.MENU]
	return false
