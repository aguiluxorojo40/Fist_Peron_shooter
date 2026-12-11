class_name TouchItemList
extends ItemList
## ItemList that works with a finger. The project keeps `emulate_mouse_from_touch` OFF (a touch must not fire the
## mouse-bound `fire` action), and a stock ItemList only reacts to mouse buttons, so on a phone its rows could not be
## selected at all. Taps select the row under the finger, drags scroll the list; mouse input keeps working unchanged.

const TAP_SLOP := 14.0

var _press_pos := Vector2.INF
var _moved := 0.0


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_press_pos = t.position
			_moved = 0.0
		else:
			if _press_pos != Vector2.INF and _moved < TAP_SLOP:
				var i := get_item_at_position(t.position, true)
				if i >= 0 and is_item_selectable(i) and not is_item_disabled(i):
					select(i)
					item_selected.emit(i)
			_press_pos = Vector2.INF
		accept_event()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		_moved += d.relative.length()
		if _moved >= TAP_SLOP:
			var bar := get_v_scroll_bar()
			bar.value = clampf(bar.value - d.relative.y, bar.min_value, maxf(bar.min_value, bar.max_value - bar.page))
		accept_event()
