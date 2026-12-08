class_name ArenaBatcher
extends Node3D
## Level root helper: merges the arena's static visuals per material at load. Collision is untouched.

@export var enabled := true
var baked_count := 0


func _ready() -> void:
	if not enabled:
		return
	var sources: Array[MeshInstance3D] = []
	for body in get_children():
		if body is StaticBody3D:
			for child in body.get_children():
				if child is MeshInstance3D:
					sources.append(child)
	for child in get_children():
		if child is MeshInstance3D:
			sources.append(child)
	baked_count = MeshBaker.bake(sources, self).size()
