extends Node
## Minimal stand-in for the GameState autoload: only what DiagnosticExportService reads.
enum Phase { BOOT, MENU, PLAYING }
signal phase_changed(previous_phase: Phase, current_phase: Phase)
var current_phase: Phase = Phase.MENU


func set_phase(next: Phase) -> void:
	var prev := current_phase
	current_phase = next
	phase_changed.emit(prev, next)
