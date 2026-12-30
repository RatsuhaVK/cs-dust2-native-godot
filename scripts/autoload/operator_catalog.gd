extends Node
## Loads all 7 rigged Meshy PBR operators (4 CT + 3 T) and retargets Mixamo skeletal
## animations from assets/characters/t_soldier_anim.glb onto each operator's Skeleton3D!

var operators: Dictionary = {}
var team_operators: Dictionary = {"CT": [], "T": []}
var _scene_cache: Dictionary = {}
var _source_anims: Dictionary = {} # anim_name -> Animation (from t_soldier_anim.glb)
var _anims_loaded: bool = false


func _ready() -> void:
	reload()
	if AssetPatchManager:
		AssetPatchManager.patches_mounted.connect(func(_packs): reload())


func reload() -> void:
	_scene_cache.clear()
	var raw := FileAccess.get_file_as_string("res://data/operators.json")
	if raw.is_empty():
		push_error("OperatorCatalog: missing res://data/operators.json")
		return
	var parsed = JSON.parse_string(raw)
	if parsed is Dictionary:
		operators = parsed.get("operators", {})
		team_operators = parsed.get("team_operators", {"CT": [], "T": []})


func _ensure_source_anims() -> void:
	if _anims_loaded:
		return
	_anims_loaded = true
	var anim_path := "res://assets/characters/t_soldier_anim.glb"
	if not ResourceLoader.exists(anim_path):
		return
	var packed := ResourceLoader.load(anim_path)
	if not (packed is PackedScene):
		return
	var packed_scene: PackedScene = packed as PackedScene
	var temp: Node = packed_scene.instantiate()
	var src_ap := _find_anim_player(temp)
	if src_ap != null:
		for anim_name in src_ap.get_animation_list():
			var anim := src_ap.get_animation(anim_name)
			if anim != null:
				_source_anims[str(anim_name)] = anim
	temp.free()


func resolve_operator_id(team: String, skin_id: String) -> String:
	var list: Array = team_operators.get(team, team_operators.get("CT", []))
	if skin_id in list:
		return skin_id
	return str(list[0]) if not list.is_empty() else "gign"


func get_bot_operator_id(team: String, idx: int) -> String:
	var list: Array = team_operators.get(team, team_operators.get("CT", []))
	if list.is_empty():
		return "gign" if team == "CT" else "karachenko"
	return str(list[idx % list.size()])


func get_operator(skin_id: String) -> Dictionary:
	return operators.get(skin_id, {})


## Instantiates an operator .glb with retargeted Mixamo AnimationPlayer + RightHand & Spine2 BoneAttachment3Ds!
func instantiate_operator_rig(team: String, skin_id: String) -> Dictionary:
	_ensure_source_anims()
	var resolved := resolve_operator_id(team, skin_id)
	var op := get_operator(resolved)
	var glb_path: String = str(op.get("glb", "res://assets/characters/%s.glb" % resolved))
	var root := Node3D.new()
	var info := {
		"root": root,
		"anim_player": null,
		"skeleton": null,
		"right_hand_attach": null,
		"back_attach": null
	}
	if not ResourceLoader.exists(glb_path):
		return info

	var packed: PackedScene = _scene_cache.get(glb_path, null)
	if packed == null:
		var res := ResourceLoader.load(glb_path)
		if res is PackedScene:
			packed = res
			_scene_cache[glb_path] = packed
	if packed == null:
		return info

	var model := packed.instantiate()
	if not (model is Node3D):
		return info
	model.rotation.y = PI # Orient Mixamo +Z character to Godot -Z forward
	root.add_child(model)

	var skel := _find_skeleton(model)
	if skel == null:
		return info
	info["skeleton"] = skel

	# Build bone lookup (strip mixamorig: / mixamorig_ prefix so every variant maps 1:1!)
	var bone_by_key: Dictionary = {}
	for b_idx in skel.get_bone_count():
		var bname: String = skel.get_bone_name(b_idx)
		bone_by_key[_normalize_bone_key(bname)] = bname

	# Attach weapon socket to RightHand bone & C4 socket to Spine2 bone!
	if bone_by_key.has("righthand"):
		var rh := BoneAttachment3D.new()
		rh.bone_name = str(bone_by_key["righthand"])
		skel.add_child(rh)
		info["right_hand_attach"] = rh
	if bone_by_key.has("spine2"):
		var sp := BoneAttachment3D.new()
		sp.bone_name = str(bone_by_key["spine2"])
		skel.add_child(sp)
		info["back_attach"] = sp

	# Retarget core tactical Mixamo clips onto this operator's Skeleton3D!
	if not _source_anims.is_empty():
		var ap := AnimationPlayer.new()
		ap.name = "OperatorAnimPlayer"
		model.add_child(ap)
		var skel_rel_path: String = str(model.get_path_to(skel))
		var lib := AnimationLibrary.new()

		var wanted := [
			"aim_crouch_idle", "aim_crouch_walk", "aim_idle", "aim_walk",
			"aim_run", "aim_sprint", "crouch_idle", "crouch_walk",
			"ready_crouch_idle", "ready_crouch_walk", "ready_idle", "ready_run",
			"jump_loop", "jump_land", "death", "hit"
		]
		for clip_name in wanted:
			if not _source_anims.has(clip_name):
				continue
			var retargeted := _retarget_animation(_source_anims[clip_name], skel_rel_path, bone_by_key, clip_name != "death" and clip_name != "hit")
			if retargeted != null:
				lib.add_animation(clip_name, retargeted)

		ap.add_animation_library("", lib)
		info["anim_player"] = ap

	return info


func _retarget_animation(src: Animation, skel_rel_path: String, bone_by_key: Dictionary, should_loop: bool) -> Animation:
	var out := Animation.new()
	out.length = src.length
	out.loop_mode = Animation.LOOP_LINEAR if should_loop else Animation.LOOP_NONE

	for t in src.get_track_count():
		var ttype := src.track_get_type(t)
		# Copy bone rotation tracks (and Hips position only for crouch/death vertical posture; skip scale)
		if ttype != Animation.TYPE_ROTATION_3D and ttype != Animation.TYPE_POSITION_3D:
			continue
		var raw_path: String = str(src.track_get_path(t))
		var colon_pos := raw_path.find(":")
		if colon_pos == -1:
			continue
		var src_bone: String = raw_path.substr(colon_pos + 1)
		var key := _normalize_bone_key(src_bone)
		if not bone_by_key.has(key):
			continue
		if ttype == Animation.TYPE_POSITION_3D and key != "hips":
			continue

		var dst_bone: String = str(bone_by_key[key])
		var new_t := out.add_track(ttype)
		out.track_set_path(new_t, NodePath("%s:%s" % [skel_rel_path, dst_bone]))
		out.track_set_interpolation_type(new_t, src.track_get_interpolation_type(t))
		for k in src.track_get_key_count(t):
			var kt := src.track_get_key_time(t, k)
			if ttype == Animation.TYPE_ROTATION_3D:
				out.rotation_track_insert_key(new_t, kt, src.track_get_key_value(t, k))
			elif ttype == Animation.TYPE_POSITION_3D:
				var p: Vector3 = src.track_get_key_value(t, k)
				# Keep hips centered horizontally (no root-motion drift!) while preserving crouch/jump height
				out.position_track_insert_key(new_t, kt, Vector3(0.0, p.y, 0.0))
	return out


func _normalize_bone_key(bname: String) -> String:
	var s := bname.to_lower()
	s = s.replace("mixamorig:", "").replace("mixamorig_", "").replace("mixamorig", "")
	return s.strip_edges()


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for c in node.get_children():
		var res := _find_skeleton(c)
		if res != null:
			return res
	return null


func _find_anim_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for c in node.get_children():
		var res := _find_anim_player(c)
		if res != null:
			return res
	return null
