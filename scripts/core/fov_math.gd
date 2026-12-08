class_name FovMath
extends RefCounted
## Pure FOV conversions. Godot's Camera3D fov is vertical (keep_height); horizontal FOV depends on aspect.

const MIN_VERTICAL := 40.0
const MAX_VERTICAL := 100.0
const DEFAULT_VERTICAL := 60.0


static func horizontal_from_vertical(vertical_deg: float, aspect: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(vertical_deg) * 0.5) * maxf(aspect, 0.01)))


static func vertical_from_horizontal(horizontal_deg: float, aspect: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(horizontal_deg) * 0.5) / maxf(aspect, 0.01)))


static func clamp_vertical(vertical_deg: float) -> float:
	return clampf(vertical_deg, MIN_VERTICAL, MAX_VERTICAL)


const MAX_HORIZONTAL := 100.0


## The configured vertical FOV, reduced when it would exceed `max_horizontal` at this aspect (very wide phones).
static func effective_vertical(vertical_deg: float, aspect: float, max_horizontal: float = MAX_HORIZONTAL) -> float:
	var v := clamp_vertical(vertical_deg)
	if horizontal_from_vertical(v, aspect) > max_horizontal:
		v = maxf(vertical_from_horizontal(max_horizontal, aspect), MIN_VERTICAL)
	return v
