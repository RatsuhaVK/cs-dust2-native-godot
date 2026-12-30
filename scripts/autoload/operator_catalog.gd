extends Node
## Loads all 7 rigged Meshy PBR operators (4 CT + 3 T) and performs mathematically exact
## World-Space Bind-Delta Retargeting from Mixamo t_soldier_anim.glb (cm, Z-up) onto each
## Meshy operator Skeleton3D (meters, Y-up, arbitrary bone roll axes).
## Also enforces Godot 4 Mobile-safe custom_aabb, cull_mode, depth_draw, layers & Transform3D validation.

var operators: Dictionary = {}
var team_operators: Dictionary = {"CT": [], "T": []}
var _scene_cache: Dictionary = {}
var _source_anims: Dictionary = {}      # anim_name -> Animation (from t_soldier_anim.glb)
var _src_bone_world_q: Dictionary = {}  # norm_key -> Quaternion (world rest orientation of bone)
var _src_parent_world_q: Dictionary = {} # norm_key -> Quaternion (world rest orientation of parent)
var _src_hips_parent_xf := Transform3D.IDENTITY
var _src_hips_bind_world := Vector3(0.0, 0.96, 0.0)
var _src_leg_len: float = 0.96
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


func _compute_node_chain_transform(root: Node, target: Node) -> Transform3D:
	var chain: Array[Node3D] = []
	var cur: Node = target
	while cur != null and cur != root:
		if cur is Node3D:
			chain.append(cur as Node3D)
		cur = cur.get_parent()
	chain.reverse()
	var xf := Transform3D.IDENTITY
	for n in chain:
		xf = xf * n.transform
	return xf


func _compute_skeleton_world_rests(root: Node, skel: Skeleton3D) -> Dictionary:
	var skel_world := _compute_node_chain_transform(root, skel)
	var bone_world: Array[Transform3D] = []
	var count := skel.get_bone_count()
	bone_world.resize(count)
	var computed: Array[bool] = []
	computed.resize(count)
	computed.fill(false)

	var resolve_bone := func(idx: int, self_fn: Callable) -> Transform3D:
		if computed[idx]:
			return bone_world[idx]
		var parent_idx := skel.get_bone_parent(idx)
		var local_rest := skel.get_bone_rest(idx)
		var parent_xf: Transform3D = skel_world if parent_idx < 0 else self_fn.call(parent_idx, self_fn)
		var world_xf := parent_xf * local_rest
		bone_world[idx] = world_xf
		computed[idx] = true
		return world_xf

	var by_key: Dictionary = {}
	for i in count:
		var wxf: Transform3D = resolve_bone.call(i, resolve_bone)
		var pidx := skel.get_bone_parent(i)
		var pxf: Transform3D = skel_world if pidx < 0 else bone_world[pidx]
		var key := _normalize_bone_key(skel.get_bone_name(i))
		if not by_key.has(key):
			by_key[key] = {
				"idx": i,
				"name": skel.get_bone_name(i),
				"world_xf": wxf,
				"parent_xf": pxf,
				"world_q": wxf.basis.orthonormalized().get_rotation_quaternion(),
				"parent_q": pxf.basis.orthonormalized().get_rotation_quaternion()
			}
	return {"skel_world": skel_world, "by_key": by_key}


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

	var src_skel := _find_skeleton(temp)
	if src_skel != null:
		var rests := _compute_skeleton_world_rests(temp, src_skel)
		var by_key: Dictionary = rests["by_key"]
		for k in by_key.keys():
			var rec: Dictionary = by_key[k]
			_src_bone_world_q[k] = rec["world_q"]
			_src_parent_world_q[k] = rec["parent_q"]
		if by_key.has("hips"):
			var hrec: Dictionary = by_key["hips"]
			_src_hips_parent_xf = hrec["parent_xf"]
			_src_hips_bind_world = (hrec["world_xf"] as Transform3D).origin
			if by_key.has("leftfoot"):
				var frec: Dictionary = by_key["leftfoot"]
				var foot_y: float = (frec["world_xf"] as Transform3D).origin.y
				_src_leg_len = maxf(0.25, _src_hips_bind_world.y - foot_y)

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


## Instantiates an operator .glb with bind-delta retargeted Mixamo AnimationPlayer,
## RightHand & Spine2 BoneAttachment3Ds, and Mobile Vulkan safe AABB/Material/Layer settings!
func instantiate_operator_rig(team: String, skin_id: String) -> Dictionary:
	_ensure_source_anims()
	var resolved := resolve_operator_id(team, skin_id)
	var op := get_operator(resolved)
	var glb_path: String = str(op.get("glb", "res://assets/characters/%s.glb" % resolved))
	var root := Node3D.new()
	root.name = "OperatorRig_%s" % resolved
	var info := {
		"root": root,
		"anim_player": null,
		"skeleton": null,
		"right_hand_attach": null,
		"back_attach": null
	}
	if not ResourceLoader.exists(glb_path):
		push_error("OperatorCatalog: missing GLB %s" % glb_path)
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
	var model_3d := model as Node3D
	model_3d.visible = true
	model_3d.top_level = false
	model_3d.position = Vector3.ZERO
	model_3d.scale = Vector3.ONE
	model_3d.rotation = Vector3(0.0, PI, 0.0) # Orient Mixamo +Z character to Godot -Z forward
	root.add_child(model_3d)

	# Enforce Mobile-safe visibility, AABB, layers, and opaque PBR materials on all meshes!
	_harden_operator_meshes(model_3d)

	var skel := _find_skeleton(model_3d)
	if skel == null:
		return info
	info["skeleton"] = skel
	skel.visible = true
	skel.motion_scale = 1.0

	# Compute destination world rest transforms BEFORE applying root yaw=PI (local to model_3d)
	var dst_rests := _compute_skeleton_world_rests(model_3d, skel)
	var dst_by_key: Dictionary = dst_rests["by_key"]

	# Attach weapon socket to RightHand bone & C4 socket to Spine2 bone!
	if dst_by_key.has("righthand"):
		var rh := BoneAttachment3D.new()
		rh.name = "RightHandSocket"
		rh.bone_name = str(dst_by_key["righthand"]["name"])
		skel.add_child(rh)
		info["right_hand_attach"] = rh
	if dst_by_key.has("spine2"):
		var sp := BoneAttachment3D.new()
		sp.name = "BackC4Socket"
		sp.bone_name = str(dst_by_key["spine2"]["name"])
		skel.add_child(sp)
		info["back_attach"] = sp

	# Precompute closed-form per-bone world bind-delta conjugation quaternions (L_B, R_B) & hip height scaling!
	var bone_maps: Dictionary = {}
	for key in dst_by_key.keys():
		if not _src_bone_world_q.has(key) or not _src_parent_world_q.has(key):
			continue
		var drec: Dictionary = dst_by_key[key]
		var q_sp: Quaternion = _src_parent_world_q[key]
		var q_sb: Quaternion = _src_bone_world_q[key]
		var q_dp: Quaternion = drec["parent_q"]
		var q_db: Quaternion = drec["world_q"]
		bone_maps[key] = {
			"name": str(drec["name"]),
			"L": (q_dp.inverse() * q_sp).normalized(),
			"R": (q_sb.inverse() * q_db).normalized()
		}

	var dst_hips_rest := Vector3(0.0, 0.95, 0.0)
	var dst_hips_parent_inv := Transform3D.IDENTITY
	var dst_hips_bind_world := Vector3(0.0, 0.95, 0.0)
	var hip_scale: float = 1.0
	if dst_by_key.has("hips"):
		var dh: Dictionary = dst_by_key["hips"]
		dst_hips_rest = skel.get_bone_rest(int(dh["idx"])).origin
		dst_hips_parent_inv = (dh["parent_xf"] as Transform3D).affine_inverse()
		dst_hips_bind_world = (dh["world_xf"] as Transform3D).origin
		if dst_by_key.has("leftfoot"):
			var df_y: float = (dst_by_key["leftfoot"]["world_xf"] as Transform3D).origin.y
			var dst_leg_len: float = maxf(0.25, dst_hips_bind_world.y - df_y)
			hip_scale = clampf(dst_leg_len / maxf(0.25, _src_leg_len), 0.5, 1.8)

	# Retarget core tactical Mixamo clips onto this operator's Skeleton3D!
	if not _source_anims.is_empty():
		var ap := AnimationPlayer.new()
		ap.name = "OperatorAnimPlayer"
		model_3d.add_child(ap)
		var skel_rel_path: String = str(model_3d.get_path_to(skel))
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
			var retargeted := _retarget_animation(
				_source_anims[clip_name],
				skel_rel_path,
				bone_maps,
				dst_hips_rest,
				dst_hips_bind_world,
				dst_hips_parent_inv,
				hip_scale,
				clip_name != "death" and clip_name != "hit"
			)
			if retargeted != null:
				lib.add_animation(clip_name, retargeted)

		ap.add_animation_library("", lib)
		info["anim_player"] = ap

	return info


## Guarantees every character MeshInstance3D is visible on Godot 4 Mobile Vulkan:
## - Generous custom_aabb + extra_cull_margin prevents skinned-mesh frustum culling
## - Explicit layer 1 matches Camera3D.cull_mask (and appears in wet road reflections!)
## - Explicit opaque StandardMaterial3D (cull_back, depth_draw_opaque, blend_mix) avoids Mobile alpha bugs
func _harden_operator_meshes(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.visible = true
		mi.top_level = false
		mi.layers = 1
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.custom_aabb = AABB(Vector3(-1.25, -0.25, -1.25), Vector3(2.50, 2.40, 2.50))
		mi.extra_cull_margin = 1.5
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var orig := mi.get_active_material(s)
				if orig is StandardMaterial3D:
					var sm := (orig as StandardMaterial3D).duplicate() as StandardMaterial3D
					sm.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
					sm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
					sm.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
					sm.cull_mode = BaseMaterial3D.CULL_BACK
					sm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
					mi.set_surface_override_material(s, sm)
	for c in node.get_children():
		_harden_operator_meshes(c)


func _retarget_animation(
	src: Animation,
	skel_rel_path: String,
	bone_maps: Dictionary,
	dst_hips_rest: Vector3,
	dst_hips_bind_world: Vector3,
	dst_hips_parent_inv: Transform3D,
	hip_scale: float,
	should_loop: bool
) -> Animation:
	var out := Animation.new()
	out.length = src.length
	out.loop_mode = Animation.LOOP_LINEAR if should_loop else Animation.LOOP_NONE

	for t in src.get_track_count():
		var ttype := src.track_get_type(t)
		# Copy bind-delta bone rotations + properly converted meter-space Hips vertical height; skip raw scales!
		if ttype != Animation.TYPE_ROTATION_3D and ttype != Animation.TYPE_POSITION_3D:
			continue
		var raw_path: String = str(src.track_get_path(t))
		var colon_pos := raw_path.find(":")
		if colon_pos == -1:
			continue
		var src_bone: String = raw_path.substr(colon_pos + 1)
		var key := _normalize_bone_key(src_bone)
		if not bone_maps.has(key):
			continue
		if ttype == Animation.TYPE_POSITION_3D and key != "hips":
			continue

		var entry: Dictionary = bone_maps[key]
		var dst_bone: String = str(entry["name"])
		var new_t := out.add_track(ttype)
		out.track_set_path(new_t, NodePath("%s:%s" % [skel_rel_path, dst_bone]))
		out.track_set_interpolation_type(new_t, src.track_get_interpolation_type(t))

		if ttype == Animation.TYPE_ROTATION_3D:
			var L: Quaternion = entry["L"]
			var R: Quaternion = entry["R"]
			for k in src.track_get_key_count(t):
				var kt := src.track_get_key_time(t, k)
				var q_src: Quaternion = src.track_get_key_value(t, k)
				var q_dst: Quaternion = (L * q_src * R).normalized()
				if q_dst.is_finite():
					out.rotation_track_insert_key(new_t, kt, q_dst)
		elif ttype == Animation.TYPE_POSITION_3D:
			for k in src.track_get_key_count(t):
				var kt := src.track_get_key_time(t, k)
				var p_src: Vector3 = src.track_get_key_value(t, k)
				# Transform source cm/Z-up Hips position into true world meters via _src_hips_parent_xf!
				var src_world: Vector3 = _src_hips_parent_xf * p_src
				var dy_world: float = clampf((src_world.y - _src_hips_bind_world.y) * hip_scale, -0.82, 0.35)
				# Keep horizontal X/Z anchored to rest origin (zero root-motion drift!) while preserving crouch/death height
				var dst_world := Vector3(dst_hips_bind_world.x, maxf(0.14, dst_hips_bind_world.y + dy_world), dst_hips_bind_world.z)
				var dst_local: Vector3 = dst_hips_parent_inv * dst_world
				if not dst_local.is_finite():
					dst_local = dst_hips_rest
				out.position_track_insert_key(new_t, kt, dst_local)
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
