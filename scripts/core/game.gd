extends Node3D
## Root coordinator. Scene composition is data-driven; this node owns only runtime phase.

func _ready() -> void:
	QualityProfile.apply(get_tree(), GameSettings.quality)
	GameSettings.changed.connect(func() -> void: QualityProfile.apply(get_tree(), GameSettings.quality))
	LogService.info("Game root ready", {"scene": scene_file_path})
	if GameState.current_phase == GameState.Phase.BOOT:
		GameState.transition_to(GameState.Phase.LOADING)
		GameState.transition_to(GameState.Phase.PLAYING)
		LogService.info("Gameplay initialization completed")
