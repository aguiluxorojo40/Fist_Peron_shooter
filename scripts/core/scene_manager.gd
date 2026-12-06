extends Node
## Centralizes packed-scene changes and prevents overlapping transitions.

var _transition_in_progress := false


func change_scene(target_path: String) -> Error:
	if _transition_in_progress:
		return ERR_BUSY
	if not ResourceLoader.exists(target_path, "PackedScene"):
		return ERR_FILE_NOT_FOUND

	var packed_scene := ResourceLoader.load(target_path, "PackedScene") as PackedScene
	if packed_scene == null:
		return ERR_FILE_CORRUPT

	_transition_in_progress = true
	EventBus.scene_transition_started.emit(target_path)
	get_tree().scene_changed.connect(_on_scene_changed, CONNECT_ONE_SHOT)

	var error := get_tree().change_scene_to_packed(packed_scene)
	if error != OK:
		_transition_in_progress = false
		EventBus.scene_transition_failed.emit(target_path, error)
		var callback := Callable(self, "_on_scene_changed")
		if get_tree().scene_changed.is_connected(callback):
			get_tree().scene_changed.disconnect(callback)
	return error


func _on_scene_changed() -> void:
	_transition_in_progress = false
	var active_scene := get_tree().current_scene
	var active_path := active_scene.scene_file_path if active_scene != null else ""
	EventBus.scene_transition_completed.emit(active_path)
