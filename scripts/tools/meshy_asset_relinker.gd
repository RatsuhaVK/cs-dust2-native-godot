@tool
extends Node
class_name MeshyAssetRelinker
## Godot 4 @tool & Runtime/Editor Relinker for Meshy.ai (.glb / .fbx) Assets:
## - Reads res://assets/assets_manifest.json
## - Replaces/updates visual Meshy meshes inside scene nodes while STRICTLY preserving:
##     * Parent Transform3D (position, rotation, scale)
##     * Existing StaticBody3D / CharacterBody3D / Area3D / CollisionShape3D children
## - Applies unified Mobile-safe StandardMaterial3D or ORMMaterial3D (Albedo, Normal, Roughness/AO)
## - Enforces safe custom_aabb, extra_cull_margin, layer mask 1, and finite Transform3D checks.

@export_file("*.json") var manifest_path: String = "res://assets/assets_manifest.json"
@export var use_orm_material: bool = false
@export var relink_now: bool = false:
	set(v):
		if v and Engine.is_editor_hint():
			var root: Node = get_tree().edited_scene_root if get_tree() else get_parent()
			var rep := MeshyAssetRelinker.relink_scene(root, manifest_path, use_orm_material)
			print("[MeshyAssetRelinker] ", JSON.stringify(rep))
		relink_now = false


static func load_manifest(path: String = "res://assets/assets_manifest.json") -> Dictionary:
	var raw := FileAccess.get_file_as_string(path)
	if raw.is_empty():
		push_error("MeshyAssetRelinker: manifest missing at %s" % path)
		return {}
	var parsed = JSON.parse_string(raw)
	return parsed if parsed is Dictionary else {}


## Builds a unified Mobile-safe StandardMaterial3D or ORMMaterial3D from a manifest preset + optional original textures.
static func build_unified_material(preset: Dictionary, fallback_mat: Material = null, prefer_orm: bool = false) -> BaseMaterial3D:
	var tex_cfg: Dictionary = preset.get("textures", {})
	var use_embedded: bool = bool(preset.get("use_embedded_textures", false))
	var albedo_tex: Texture2D = _load_tex_opt(str(tex_cfg.get("albedo", "")))
	var normal_tex: Texture2D = _load_tex_opt(str(tex_cfg.get("normal", "")))
	var rough_tex: Texture2D = _load_tex_opt(str(tex_cfg.get("roughness", "")))
	var ao_tex: Texture2D = _load_tex_opt(str(tex_cfg.get("ao", "")))
	var orm_tex: Texture2D = _load_tex_opt(str(tex_cfg.get("orm", "")))

	if use_embedded and fallback_mat is StandardMaterial3D:
		var src := fallback_mat as StandardMaterial3D
		if albedo_tex == null: albedo_tex = src.albedo_texture
		if normal_tex == null: normal_tex = src.normal_texture
		if rough_tex == null: rough_tex = src.roughness_texture
		if ao_tex == null: ao_tex = src.ao_texture

	var mat: BaseMaterial3D
	if prefer_orm and bool(preset.get("orm_capable", true)) and orm_tex != null:
		var om := ORMMaterial3D.new()
		om.orm_texture = orm_tex
		mat = om
	else:
		var sm := StandardMaterial3D.new()
		sm.roughness = float(preset.get("roughness", 0.65))
		sm.metallic = float(preset.get("metallic", 0.15))
		if rough_tex != null:
			sm.roughness_texture = rough_tex
			sm.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		if ao_tex != null:
			sm.ao_enabled = true
			sm.ao_texture = ao_tex
			sm.ao_light_affect = float(preset.get("ao_light_affect", 0.6))
		if preset.has("clearcoat"):
			sm.clearcoat_enabled = true
			sm.clearcoat = float(preset["clearcoat"])
			sm.clearcoat_roughness = 0.14
		mat = sm

	if albedo_tex != null:
		mat.albedo_texture = albedo_tex
	if normal_tex != null:
		mat.normal_enabled = true
		mat.normal_texture = normal_tex
		mat.normal_scale = float(preset.get("normal_scale", 1.0))

	# Mobile Vulkan safe opaque invariants
	mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return mat


## Relinks all Meshy.ai assets found in `scene_root` using `manifest_path`, preserving Transform3D & colliders!
static func relink_scene(scene_root: Node, path: String = "res://assets/assets_manifest.json", prefer_orm: bool = false) -> Dictionary:
	var report := {
		"relinked": 0,
		"materials_applied": 0,
		"skipped_optional": 0,
		"errors": []
	}
	if scene_root == null:
		report["errors"].append("scene_root is null")
		return report

	var manifest := load_manifest(path)
	if manifest.is_empty():
		report["errors"].append("Failed to load manifest: " + path)
		return report

	var presets: Dictionary = manifest.get("material_presets", {})
	var by_id: Dictionary = {}
	var by_node_name: Dictionary = {}
	for entry in manifest.get("assets", []):
		if entry is Dictionary:
			by_id[str(entry.get("id", ""))] = entry
			var sname: String = str(entry.get("scene_node_name", ""))
			if not sname.is_empty():
				by_node_name[sname] = entry

	var targets: Array[Node] = []
	_collect_targets(scene_root, by_id, by_node_name, targets)

	for target in targets:
		var asset_id: String = str(target.get_meta("meshy_asset_id", ""))
		var entry: Dictionary = by_id.get(asset_id, by_node_name.get(target.name, {}))
		if entry.is_empty():
			continue

		var model_path: String = str(entry.get("source_model", ""))
		if not ResourceLoader.exists(model_path):
			if bool(entry.get("optional", false)):
				report["skipped_optional"] = int(report["skipped_optional"]) + 1
			else:
				report["errors"].append("Missing model %s for node %s" % [model_path, target.name])
			continue

		var packed := ResourceLoader.load(model_path)
		if not (packed is PackedScene):
			report["errors"].append("Resource is not PackedScene: " + model_path)
			continue

		# 1. Snapshot exact Transform3D before relinking (never altered!)
		var saved_xf := Transform3D.IDENTITY
		var is_3d := target is Node3D
		if is_3d:
			saved_xf = (target as Node3D).transform

		# 2. Remove ONLY previous visual wrapper (strictly keep StaticBody3D / CollisionShape3D / BoneAttachment3D!)
		var prev_vis := target.get_node_or_null("MeshyVisual")
		if prev_vis != null:
			target.remove_child(prev_vis)
			prev_vis.queue_free()

		var fresh := (packed as PackedScene).instantiate()
		fresh.name = "MeshyVisual"
		target.add_child(fresh)
		if Engine.is_editor_hint() and scene_root.owner != null:
			_set_owner_recursive(fresh, scene_root)

		# 3. Restore exact Transform3D & validate finiteness
		if is_3d:
			var t3 := target as Node3D
			t3.transform = saved_xf if saved_xf.is_finite() else Transform3D.IDENTITY
			if t3.scale.length_squared() < 1e-6:
				t3.scale = Vector3.ONE
			t3.visible = true

		# 4. Apply unified StandardMaterial3D / ORMMaterial3D + Mobile AABB/layer hardening
		var preset_name: String = str(entry.get("material_preset", "character_pbr"))
		var preset: Dictionary = presets.get(preset_name, {})
		var custom_aabb := AABB()
		if entry.has("custom_aabb"):
			var ca: Dictionary = entry["custom_aabb"]
			var p: Array = ca.get("pos", [0, 0, 0])
			var s: Array = ca.get("size", [0, 0, 0])
			custom_aabb = AABB(Vector3(p[0], p[1], p[2]), Vector3(s[0], s[1], s[2]))
		var extra_margin: float = float(entry.get("extra_cull_margin", 0.5))

		var mat_count: int = _apply_materials_and_bounds(fresh, preset, prefer_orm, custom_aabb, extra_margin)
		report["relinked"] = int(report["relinked"]) + 1
		report["materials_applied"] = int(report["materials_applied"]) + mat_count

	return report


static func _collect_targets(node: Node, by_id: Dictionary, by_name: Dictionary, out: Array[Node]) -> void:
	var meta_id: String = str(node.get_meta("meshy_asset_id", ""))
	if (not meta_id.is_empty() and by_id.has(meta_id)) or by_name.has(node.name):
		out.append(node)
	for c in node.get_children():
		if c.name == "MeshyVisual":
			continue
		_collect_targets(c, by_id, by_name, out)


static func _apply_materials_and_bounds(node: Node, preset: Dictionary, prefer_orm: bool, custom_aabb: AABB, extra_margin: float) -> int:
	var applied: int = 0
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.visible = true
		mi.layers = 1
		mi.extra_cull_margin = extra_margin
		if custom_aabb.size.length_squared() > 0.01:
			mi.custom_aabb = custom_aabb
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var orig := mi.get_active_material(s)
				var unified := build_unified_material(preset, orig, prefer_orm)
				mi.set_surface_override_material(s, unified)
				applied += 1
	for c in node.get_children():
		applied += _apply_materials_and_bounds(c, preset, prefer_orm, custom_aabb, extra_margin)
	return applied


static func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	node.owner = owner_node
	for c in node.get_children():
		_set_owner_recursive(c, owner_node)


static func _load_tex_opt(path: String) -> Texture2D:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var res := ResourceLoader.load(path)
	return res as Texture2D if res is Texture2D else null
