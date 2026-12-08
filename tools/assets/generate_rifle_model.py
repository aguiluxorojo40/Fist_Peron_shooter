#!/usr/bin/env python3
"""Generates scenes/weapons/models/pulse_rifle_model.tscn (primitive-built viewmodel, original design).
Re-run after editing PARTS. Part: (name, kind, material, centre(x,y,z), size, tilt_degrees_about_x)."""
import math

MAT = {
    "gunmetal": ("Color(0.46, 0.50, 0.57, 1)", 0.3, 0.42, None),
    "dark": ("Color(0.13, 0.145, 0.17, 1)", 0.25, 0.55, None),
    "polymer": ("Color(0.18, 0.19, 0.22, 1)", 0.0, 0.85, None),
    "rail": ("Color(0.25, 0.27, 0.31, 1)", 0.3, 0.5, None),
    "cyan": ("Color(0.1, 0.55, 0.65, 1)", 0.0, 0.4, ("Color(0.1, 0.9, 1.0, 1)", 1.8)),
    "orange": ("Color(0.9, 0.42, 0.08, 1)", 0.0, 0.6, None),
}

# kind: box (size = x,y,z) or cyl (size = radius, length) along Z
PARTS = [
    ("ReceiverLower", "box", "gunmetal", (0, -0.012, 0.0), (0.064, 0.052, 0.31), 0),
    ("ReceiverUpper", "box", "rail", (0, 0.026, -0.01), (0.058, 0.032, 0.31), 0),
    ("TopRail", "box", "dark", (0, 0.046, -0.01), (0.022, 0.008, 0.29), 0),
    ("Handguard", "box", "polymer", (0, -0.006, -0.225), (0.06, 0.058, 0.16), 0),
    ("HandguardCap", "box", "dark", (0, -0.006, -0.31), (0.052, 0.05, 0.016), 0),
    ("StripL", "box", "cyan", (-0.0312, -0.004, -0.225), (0.003, 0.014, 0.115), 0),
    ("StripR", "box", "cyan", (0.0312, -0.004, -0.225), (0.003, 0.014, 0.115), 0),
    ("CellL", "box", "cyan", (-0.0332, 0.006, 0.04), (0.003, 0.02, 0.07), 0),
    ("CellR", "box", "cyan", (0.0332, 0.006, 0.04), (0.003, 0.02, 0.07), 0),
    ("Barrel", "cyl", "dark", (0, 0.004, -0.40), (0.011, 0.19), 0),
    ("GasBlock", "cyl", "gunmetal", (0, 0.004, -0.335), (0.017, 0.05), 0),
    ("Coil1", "cyl", "cyan", (0, 0.004, -0.375), (0.0145, 0.007), 0),
    ("Coil2", "cyl", "cyan", (0, 0.004, -0.40), (0.0145, 0.007), 0),
    ("Coil3", "cyl", "cyan", (0, 0.004, -0.425), (0.0145, 0.007), 0),
    ("MuzzleBrake", "cyl", "gunmetal", (0, 0.004, -0.488), (0.0185, 0.045), 0),
    ("FrontSight", "box", "dark", (0, 0.04, -0.30), (0.004, 0.026, 0.008), 0),
    ("RearSight", "box", "dark", (0, 0.058, 0.115), (0.024, 0.022, 0.012), 0),
    ("Grip", "box", "polymer", (0, -0.082, 0.1), (0.038, 0.105, 0.05), 15),
    ("GripCap", "box", "dark", (0, -0.136, 0.115), (0.04, 0.008, 0.052), 15),
    ("TriggerGuard", "box", "dark", (0, -0.044, 0.045), (0.008, 0.008, 0.08), 0),
    ("Trigger", "box", "orange", (0, -0.034, 0.05), (0.006, 0.02, 0.008), 10),
    ("Magazine", "box", "polymer", (0, -0.088, -0.045), (0.036, 0.092, 0.058), -8),
    ("MagBase", "box", "gunmetal", (0, -0.14, -0.06), (0.04, 0.008, 0.064), -8),
    ("BoltHandle", "box", "orange", (0.036, 0.024, 0.0), (0.018, 0.01, 0.014), 0),
]


def f(v):
    return ("%.5f" % v).rstrip("0").rstrip(".") if v else "0"


def basis(kind, tilt):
    a = math.radians(tilt)
    c, s = math.cos(a), math.sin(a)
    if kind == "cyl":
        return "1, 0, 0, 0, 0, -1, 0, 1, 0"
    return "1, 0, 0, 0, %s, %s, 0, %s, %s" % (f(c), f(s), f(-s), f(c))


def main():
    out = ['[gd_scene load_steps=%d format=3]' % (3 + len(MAT) + len(PARTS))]
    out.append('[ext_resource type="Script" path="res://scripts/weapons/viewmodel/weapon_view_model.gd" id="1_model"]')
    out.append('[ext_resource type="Script" path="res://scripts/weapons/feedback/muzzle_flash.gd" id="2_flash"]')
    for name, (albedo, metallic, rough, emit) in MAT.items():
        out.append('[sub_resource type="StandardMaterial3D" id="M_%s"]' % name)
        out.append("albedo_color = %s" % albedo)
        if metallic:
            out.append("metallic = %s" % f(metallic))
        out.append("roughness = %s" % f(rough))
        if emit:
            out.append("emission_enabled = true")
            out.append("emission = %s" % emit[0])
            out.append("emission_energy_multiplier = %s" % f(emit[1]))
    for name, kind, mat, pos, size, tilt in PARTS:
        if kind == "box":
            out.append('[sub_resource type="BoxMesh" id="S_%s"]' % name)
            out.append("size = Vector3(%s, %s, %s)" % tuple(f(x) for x in size))
        else:
            out.append('[sub_resource type="CylinderMesh" id="S_%s"]' % name)
            out.append("top_radius = %s\nbottom_radius = %s\nheight = %s\nradial_segments = 14\nrings = 1" % (f(size[0]), f(size[0]), f(size[1])))
    out.append('[node name="ViewModel" type="Node3D" node_paths=PackedStringArray("recoil_pivot", "muzzle", "muzzle_flash")]')
    out.append('script = ExtResource("1_model")\nrecoil_pivot = NodePath("RecoilPivot")\nmuzzle = NodePath("RecoilPivot/Muzzle")\nmuzzle_flash = NodePath("RecoilPivot/Muzzle/MuzzleFlash")')
    out.append('[node name="RecoilPivot" type="Node3D" parent="."]')
    for name, kind, mat, pos, size, tilt in PARTS:
        out.append('[node name="%s" type="MeshInstance3D" parent="RecoilPivot"]' % name)
        out.append("transform = Transform3D(%s, %s, %s, %s)" % (basis(kind, tilt), f(pos[0]), f(pos[1]), f(pos[2])))
        out.append('mesh = SubResource("S_%s")' % name)
        out.append('surface_material_override/0 = SubResource("M_%s")' % mat)
    out.append('[node name="Muzzle" type="Marker3D" parent="RecoilPivot"]')
    out.append("transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0.004, -0.515)")
    out.append('[node name="MuzzleFlash" type="Node3D" parent="RecoilPivot/Muzzle"]')
    out.append('script = ExtResource("2_flash")')
    open("scenes/weapons/models/pulse_rifle_model.tscn", "w").write("\n".join(out) + "\n")
    print("wrote", len(PARTS), "parts")


main()
