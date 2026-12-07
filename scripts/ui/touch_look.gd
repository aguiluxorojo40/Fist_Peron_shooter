class_name TouchLook
extends RefCounted
## Pure touch-look maths: resolution independent, separate X/Y, optional smoothing. No acceleration.

## Radians of rotation for a drag of `relative` canvas units. Sensitivity is "degrees per full screen-height swipe",
## so the feel does not depend on the resolution or on the aspect ratio.
static func to_radians(relative: Vector2, viewport_height: float, degrees_x: float, degrees_y: float) -> Vector2:
	var h := maxf(viewport_height, 1.0)
	return Vector2(
		relative.x / h * deg_to_rad(degrees_x),
		relative.y / h * deg_to_rad(degrees_y))


## Exponential smoothing; `smoothing` 0 = off (returns the input), 0.9 = heavy. Frame-rate independent via `delta`.
static func smooth(previous: Vector2, target: Vector2, smoothing: float, delta: float) -> Vector2:
	var s := clampf(smoothing, 0.0, 0.95)
	if s <= 0.0:
		return target
	var keep := pow(s, delta * 60.0)
	return previous * keep + target * (1.0 - keep)
