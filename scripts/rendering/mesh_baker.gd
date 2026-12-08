class_name MeshBaker
extends RefCounted
## Merges static MeshInstance3D nodes that share a material into one MeshInstance3D per material. Fewer draw calls
## on mobile GPUs (ADR-0019). Only for geometry that never moves relative to `space` (the common ancestor).

## Returns the created MeshInstance3D nodes (one per distinct material). The source nodes are freed.
static func bake(sources: Array[MeshInstance3D], space: Node3D, cast_shadows: bool = true) -> Array[MeshInstance3D]:
	var groups := {}  # Material -> SurfaceTool
	var order: Array[Material] = []
	for source in sources:
		if not is_instance_valid(source) or source.mesh == null:
			continue
		var relative := space.global_transform.affine_inverse() * source.global_transform
		for surface in source.mesh.get_surface_count():
			var material: Material = source.get_surface_override_material(surface)
			if material == null:
				material = source.mesh.surface_get_material(surface)
			if material == null:
				material = source.material_override
			var tool: SurfaceTool = groups.get(material)
			if tool == null:
				tool = SurfaceTool.new()
				tool.begin(Mesh.PRIMITIVE_TRIANGLES)
				groups[material] = tool
				order.append(material)
			tool.append_from(source.mesh, surface, relative)
	var result: Array[MeshInstance3D] = []
	for material in order:
		var tool: SurfaceTool = groups[material]
		var mesh := tool.commit()
		mesh.surface_set_material(0, material)
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		space.add_child(instance)
		result.append(instance)
	for source in sources:
		if is_instance_valid(source):
			source.get_parent().remove_child(source)
			source.queue_free()
	return result
