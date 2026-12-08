class_name QualityProfile
extends RefCounted
## Real, verifiable render settings per quality level (ADR-0019). Presentation only: physics and gameplay untouched.

const LOW := &"low"
const MEDIUM := &"medium"
const HIGH := &"high"
const ALL: Array[StringName] = [LOW, MEDIUM, HIGH]

const PROFILES := {
	&"low": {"shadows": false, "shadow_splits": 1, "shadow_max_distance": 0.0, "shadow_atlas": 1024, "scale_3d": 0.67, "weapon_width": 960},
	&"medium": {"shadows": true, "shadow_splits": 2, "shadow_max_distance": 28.0, "shadow_atlas": 2048, "scale_3d": 0.85, "weapon_width": 1280},
	&"high": {"shadows": true, "shadow_splits": 4, "shadow_max_distance": 60.0, "shadow_atlas": 4096, "scale_3d": 1.0, "weapon_width": 1280},
}


static func default_for_platform() -> StringName:
	return MEDIUM if OS.has_feature("mobile") else HIGH


static func get_profile(profile_name: StringName) -> Dictionary:
	return PROFILES.get(profile_name, PROFILES[MEDIUM])


static func shadow_mode_for_splits(splits: int) -> int:
	match splits:
		1: return DirectionalLight3D.SHADOW_ORTHOGONAL
		2: return DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_: return DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS


## Applies the profile to the running scene: sun lights (group "sun"), 3D resolution scale and weapon render width.
static func apply(tree: SceneTree, profile_name: StringName) -> Dictionary:
	var p := get_profile(profile_name)
	for node in tree.get_nodes_in_group("sun"):
		var light := node as DirectionalLight3D
		if light == null:
			continue
		light.shadow_enabled = bool(p["shadows"])
		light.directional_shadow_mode = shadow_mode_for_splits(int(p["shadow_splits"])) as DirectionalLight3D.ShadowMode
		if float(p["shadow_max_distance"]) > 0.0:
			light.directional_shadow_max_distance = float(p["shadow_max_distance"])
	RenderingServer.directional_shadow_atlas_set_size(int(p["shadow_atlas"]), true)
	tree.root.scaling_3d_scale = float(p["scale_3d"])
	for node in tree.get_nodes_in_group("weapon_presentation"):
		if node.has_method("set_max_render_width"):
			node.call("set_max_render_width", int(p["weapon_width"]))
	return p
