extends Node3D
## Root coordinator. Scene composition is data-driven; this node owns only runtime phase.
func _ready() -> void:
 if GameState.current_phase == GameState.Phase.BOOT:
  GameState.transition_to(GameState.Phase.LOADING)
  GameState.transition_to(GameState.Phase.PLAYING)
