class_name FxTextures
extends RefCounted
## Procedural soft radial glow shared by the flash and impact effects (no imported asset, 64x64, built once).

static var _glow: GradientTexture2D


static func glow() -> GradientTexture2D:
	if _glow == null:
		var gradient := Gradient.new()
		gradient.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.35), Color(1, 1, 1, 0)])
		gradient.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
		_glow = GradientTexture2D.new()
		_glow.gradient = gradient
		_glow.fill = GradientTexture2D.FILL_RADIAL
		_glow.fill_from = Vector2(0.5, 0.5)
		_glow.fill_to = Vector2(0.5, 0.0)
		_glow.width = 64
		_glow.height = 64
	return _glow
