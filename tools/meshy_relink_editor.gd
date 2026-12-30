@tool
extends EditorScript
## One-Click Godot 4 EditorScript (File -> Run) for Meshy.ai Asset Relinking:
## Relinks all Meshy.ai .glb/.fbx models in the currently open scene according to
## res://assets/assets_manifest.json while preserving Transform3D, StaticBody3D & CollisionShape3D,
## and applying unified Mobile-safe StandardMaterial3D / ORMMaterial3D PBR materials.

const MANIFEST_PATH := "res://assets/assets_manifest.json"
const PREFER_ORM_MATERIAL := false


func _run() -> void:
	var root := get_editor_interface().get_edited_scene_root()
	if root == null:
		push_warning("MeshyRelinkEditor: Open a scene in the Godot Editor first.")
		return
	var report := MeshyAssetRelinker.relink_scene(root, MANIFEST_PATH, PREFER_ORM_MATERIAL)
	print("=== Meshy.ai Relink Report ===")
	print(JSON.stringify(report, "  "))
