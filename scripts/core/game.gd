extends Node3D
## Root coordinator. Gameplay systems are composed below this scene, not owned here.


func _ready() -> void:
	if GameState.current_phase == GameState.Phase.BOOT:
		GameState.transition_to(GameState.Phase.MENU)
