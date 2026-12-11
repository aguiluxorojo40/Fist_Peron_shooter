extends Node
## Owns gameplay pause/resume and reacts to the platform lifecycle (Android background,
## focus loss, back button). GameState.PAUSED is the source of truth; this node applies it
## to the SceneTree. See ADR-0005.

## Pause automatically when the window/app loses focus (alt-tab, notification shade, split screen).
var pause_on_focus_loss := true
## GameState to drive. Defaults to the autoload; tests inject an isolated instance before _ready.
var game_state: Node
## Navigation controller (autoload "Navigator"; tests inject one or leave null). Back is offered to it first.
var navigator: Node

var _resume_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if game_state == null:
		game_state = GameState
	game_state.phase_changed.connect(_on_phase_changed)
	if navigator == null:
		navigator = get_node_or_null("/root/Navigator")


func is_paused() -> bool:
	return game_state.current_phase == GameState.Phase.PAUSED


## Returns true if the game entered PAUSED. Only legal from PLAYING.
func request_pause() -> bool:
	if game_state.current_phase != GameState.Phase.PLAYING:
		return false
	return game_state.transition_to(GameState.Phase.PAUSED)


## Returns true if the game left PAUSED for PLAYING.
func request_resume() -> bool:
	if not is_paused():
		return false
	return game_state.transition_to(GameState.Phase.PLAYING)


func toggle_pause() -> bool:
	return request_resume() if is_paused() else request_pause()


## Releases every InputMap action. Android does not deliver the touch-up of a finger that was
## down when the app was backgrounded, which would leave fire/movement stuck.
func release_all_input() -> void:
	for action in InputMap.get_actions():
		Input.action_release(action)
	Input.flush_buffered_events()


## Escape and Android Back share this path: an open submenu consumes it (goes to its parent); only otherwise does it
## toggle the gameplay pause.
func handle_back() -> bool:
	if navigator != null and navigator.handle_back():
		return true
	return toggle_pause()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		handle_back()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_on_backgrounded("Application backgrounded")
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			if pause_on_focus_loss:
				_on_backgrounded("Application lost focus")
		NOTIFICATION_APPLICATION_RESUMED:
			# Stay paused: the player confirms the resume. Drop any input from the interruption.
			release_all_input()
			if navigator != null:
				navigator.app_resumed()  # keep the open screen, restore its focus
		NOTIFICATION_WM_GO_BACK_REQUEST:
			handle_back()


func _on_backgrounded(reason: String) -> void:
	release_all_input()
	var paused := request_pause()
	LogService.info(reason, {"paused": paused, "diagnostics": LogService.get_diagnostics()})


func _on_phase_changed(previous_phase: int, current_phase: int) -> void:
	if current_phase == GameState.Phase.PAUSED:
		_resume_mouse_mode = _get_mouse_mode()
		_set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		release_all_input()
		get_tree().paused = true
		EventBus.gameplay_pause_changed.emit(true)
	elif previous_phase == GameState.Phase.PAUSED:
		get_tree().paused = false
		_set_mouse_mode(_resume_mouse_mode)
		EventBus.gameplay_pause_changed.emit(false)


# Seams so tests can verify mouse restoration; the headless DisplayServer ignores mouse modes.
func _get_mouse_mode() -> Input.MouseMode:
	return Input.mouse_mode


func _set_mouse_mode(mode: Input.MouseMode) -> void:
	Input.mouse_mode = mode
