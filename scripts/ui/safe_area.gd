class_name SafeArea
extends RefCounted
## Converts the OS display safe area (notch, rounded corners, gesture bars) into the game viewport's coordinates.

## Pure: `safe_px` and `window_px` are in window pixels, `visible` is the viewport's visible rect (canvas units).
static func to_viewport_rect(safe_px: Rect2, window_px: Vector2, visible: Rect2) -> Rect2:
	if window_px.x <= 0.0 or window_px.y <= 0.0 or safe_px.size.x <= 0.0 or safe_px.size.y <= 0.0:
		return visible
	var scale := Vector2(visible.size.x / window_px.x, visible.size.y / window_px.y)
	var rect := Rect2(visible.position + safe_px.position * scale, safe_px.size * scale)
	return rect.intersection(visible) if rect.intersects(visible) else visible


static func get_rect(viewport: Viewport) -> Rect2:
	var visible := viewport.get_visible_rect()
	var window := viewport.get_window()
	if window == null:
		return visible
	var safe := Rect2(DisplayServer.get_display_safe_area())
	return to_viewport_rect(safe, Vector2(window.size), visible)
