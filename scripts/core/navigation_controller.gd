class_name NavigationController
extends Node
## Single source of truth for "which screen is the player in". Every back gesture (Android Back, Escape, the on-screen
## Back button) goes through back()/handle_back(); a submenu always returns to ITS parent, never straight to gameplay.
## Exactly one registered screen is visible at a time. Focus is remembered per screen and restored on return.
## The controller owns no I/O and no timers; it only reacts to explicit calls and to the pause signal.

enum Screen { PLAYING, PAUSE, DIAGNOSTICS_HOME, AUDIT, HISTORY, SYSTEM_STATUS, ADVANCED, FILE_DETAILS }

const PARENT := {
	Screen.PAUSE: Screen.PLAYING,
	Screen.DIAGNOSTICS_HOME: Screen.PAUSE,
	Screen.AUDIT: Screen.DIAGNOSTICS_HOME,
	Screen.HISTORY: Screen.DIAGNOSTICS_HOME,
	Screen.SYSTEM_STATUS: Screen.DIAGNOSTICS_HOME,
	Screen.ADVANCED: Screen.DIAGNOSTICS_HOME,
	Screen.FILE_DETAILS: Screen.HISTORY,
}

signal screen_changed(previous: int, current: int)
## An open()/back() that was refused (invalid transition); never silent.
signal transition_rejected(from_screen: int, to_screen: int, reason: String)

var current: int = Screen.PLAYING
var _screens := {}        # Screen -> CanvasItem (visible/hidden by the controller)
var _focus := {}          # Screen -> Control remembered
var _args := {}           # arguments of the current screen (e.g. {"sha": ...})
var _external_pending := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var bus := get_node_or_null("/root/EventBus")
	if bus != null and bus.has_signal("gameplay_pause_changed") and not bus.gameplay_pause_changed.is_connected(on_pause_changed):
		bus.gameplay_pause_changed.connect(on_pause_changed)


static func screen_name(s: int) -> String:
	return Screen.keys()[s]


func register(screen: int, node: CanvasItem) -> void:
	_screens[screen] = node
	_apply_visibility()


func unregister(screen: int) -> void:
	_screens.erase(screen)
	_focus.erase(screen)


func args() -> Dictionary:
	return _args


## Combat/gameplay input must be ignored whenever any menu is up.
func input_blocked() -> bool:
	return current != Screen.PLAYING


func is_active(screen: int) -> bool:
	return current == screen


## Pause state is owned by AppLifecycle/GameState; this only mirrors it so the stack can never disagree with gameplay.
func on_pause_changed(is_paused: bool) -> void:
	if is_paused and current == Screen.PLAYING:
		_go(Screen.PAUSE, {})
	elif not is_paused and current != Screen.PLAYING:
		_go(Screen.PLAYING, {})  # resumed (or the app force-resumed): every menu below is closed


## Opens a screen that is a direct child of the current one. Anything else is refused and reported.
func open(screen: int, args := {}) -> bool:
	if screen == current:
		_args = args  # re-opening the active screen only refreshes its arguments
		screen_changed.emit(current, current)
		return true
	if int(PARENT.get(screen, -1)) != current:
		transition_rejected.emit(current, screen, "not_a_child")
		return false
	_remember_focus()
	_go(screen, args)
	return true


## One level up. From PAUSE there is no screen above (resuming is AppLifecycle's job): returns false.
func back() -> bool:
	if current == Screen.PLAYING or current == Screen.PAUSE:
		return false
	_go(int(PARENT[current]), {})
	return true


## Android Back / Escape. true = consumed by a menu; false = the caller should treat it as a gameplay pause toggle.
func handle_back() -> bool:
	return back()


## The app is going to an external activity (share sheet, file manager, SAF picker). Nothing is closed.
func external_started() -> void:
	_external_pending = true
	_remember_focus()


## The app came back (focus recovered). The current screen is kept; focus is restored; returns true if it was external.
func app_resumed() -> bool:
	var was := _external_pending
	_external_pending = false
	restore_focus.call_deferred()
	return was


func remember_focus(control: Control) -> void:
	_focus[current] = control


func _remember_focus() -> void:
	var node: CanvasItem = _screens.get(current)
	if node != null and is_instance_valid(node) and node.is_inside_tree():
		var f := node.get_viewport().gui_get_focus_owner()
		if f != null and node.is_ancestor_of(f):
			_focus[current] = f


func restore_focus() -> void:
	var want: Control = _focus.get(current)
	if want != null and is_instance_valid(want) and want.is_visible_in_tree() and want.focus_mode != Control.FOCUS_NONE:
		want.grab_focus()
		return
	var node: CanvasItem = _screens.get(current)
	if node != null and is_instance_valid(node):
		var first := _first_focusable(node)
		if first != null:
			first.grab_focus()


func _first_focusable(n: Node) -> Control:
	if n is Control and (n as Control).focus_mode == Control.FOCUS_ALL and (n as Control).is_visible_in_tree() and not (n is BaseButton and (n as BaseButton).disabled):
		return n as Control
	for c in n.get_children():
		var r := _first_focusable(c)
		if r != null:
			return r
	return null


func _go(screen: int, args: Dictionary) -> void:
	var prev := current
	current = screen
	_args = args
	_apply_visibility()
	screen_changed.emit(prev, current)
	restore_focus.call_deferred()


func _apply_visibility() -> void:
	for s in _screens:
		var node: CanvasItem = _screens[s]
		if node != null and is_instance_valid(node):
			node.visible = int(s) == current
