class_name Crosshair
extends Control
## Centre-screen crosshair drawn from two identical rectangles that are symmetric about the control's centre.
## A text glyph ("+") sat ~1 px below and left of the true centre; the hitscan ray, the impact and the tracer's end
## all land on the exact screen centre, so the mark must too.

@export var arm_length := 12.0   # full length of each arm; even so the arms sit on whole pixels
@export var thickness := 2.0
@export var color := Color(1, 1, 1, 0.9)
@export var outline_color := Color(0, 0, 0, 0.55)
@export var outline_width := 1.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


## The horizontal and vertical arms in local coordinates.
func get_arm_rects() -> Array[Rect2]:
	var c := size * 0.5
	return [
		Rect2(c - Vector2(arm_length * 0.5, thickness * 0.5), Vector2(arm_length, thickness)),
		Rect2(c - Vector2(thickness * 0.5, arm_length * 0.5), Vector2(thickness, arm_length)),
	]


func _draw() -> void:
	for arm in get_arm_rects():
		draw_rect(arm.grow(outline_width), outline_color)
	for arm in get_arm_rects():
		draw_rect(arm, color)
