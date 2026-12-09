class_name WeaponViewModel
extends Node3D
## The visible weapon, living in the weapon camera's own world (ADR-0013). It holds no gameplay logic.
## Hierarchy: ViewModel (walk bob) > RecoilPivot (recoil/reload) > meshes + Muzzle (+ MuzzleFlash).

@export var recoil_pivot: Node3D
@export var muzzle: Marker3D
@export var muzzle_flash: MuzzleFlash
## Radius (model units) of the barrel opening the tracer must leave from; matches the MuzzleBrake mesh.
@export var muzzle_aperture_radius := 0.0185


## Merge the body parts into one mesh per material (6 draw calls instead of 24).
@export var bake_on_ready := true
var baked_surfaces := 0


func _ready() -> void:
	if bake_on_ready and recoil_pivot != null:
		var parts: Array[MeshInstance3D] = []
		for child in recoil_pivot.get_children():
			if child is MeshInstance3D:
				parts.append(child)
		baked_surfaces = MeshBaker.bake(parts, recoil_pivot, false).size()


func get_meshes() -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	for node in find_children("*", "MeshInstance3D", true, false):
		if node.get_parent() is MuzzleFlash or node.get_parent().get_parent() is MuzzleFlash:
			continue  # the flash is an effect, not part of the weapon body
		result.append(node as MeshInstance3D)
	return result


## Tooling: force one flat material on every body mesh (audit measurements).
func set_debug_material(material: Material) -> void:
	for mesh_instance in get_meshes():
		mesh_instance.material_override = material


func clear_debug_material() -> void:
	for mesh_instance in get_meshes():
		mesh_instance.material_override = null


func _corners() -> Array[Vector3]:
	var corners: Array[Vector3] = []
	for mesh_instance in get_meshes():
		var aabb := mesh_instance.mesh.get_aabb()
		for ix in 2:
			for iy in 2:
				for iz in 2:
					corners.append(mesh_instance.global_transform * (aabb.position + aabb.size * Vector3(ix, iy, iz)))
	return corners


## Nearest and farthest depth (metres along the view axis) of the weapon body from `camera`.
func get_depth_range(camera: Camera3D) -> Vector2:
	var inverse := camera.global_transform.affine_inverse()
	var near_depth := 1.0e9
	var far_depth := -1.0e9
	for corner in _corners():
		var depth := -(inverse * corner).z
		near_depth = minf(near_depth, depth)
		far_depth = maxf(far_depth, depth)
	return Vector2(near_depth, far_depth)


## Screen-space bounds of the weapon body for `camera` (continuous pixels in its viewport). Corners behind the
## camera make the result invalid (size zero), which a clipping test must report.
func get_screen_bounds(camera: Camera3D) -> Rect2:
	var low := Vector2(1.0e9, 1.0e9)
	var high := Vector2(-1.0e9, -1.0e9)
	for corner in _corners():
		if camera.is_position_behind(corner):
			return Rect2()
		var p := camera.unproject_position(corner)
		low = low.min(p)
		high = high.max(p)
	return Rect2(low, high - low)
