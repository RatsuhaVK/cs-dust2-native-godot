extends CharacterBody3D
class_name BotController
## Full Tactical Dust 2 Bot AI (ported 1:1 from web bots.js + models.js):
## - 34-node Dijkstra navigation graph across Long A, Short A, Mid, B Tunnels, Bombsites A & B
## - Real Mixamo skeletal animations (semi-crouch idle/walk, upright standing run, death!)
## - 3D GLB weapon locked directly inside RightHand BoneAttachment3D + back C4 on Terrorist carrier
## - 5 configurable difficulty tiers (reaction, aim spread, burst size, combat strafing, headshot chance)

signal bot_killed(victim: BotController, killer_name: String)

const GRAVITY := 20.5

var bot_name: String = "Bot"
var team: String = "T"
var skin_id: String = "karachenko"
var active_weapon: String = "ak47"
var alive: bool = true
var hp: int = 100
var armor: int = 50
var has_helmet: bool = true
var has_c4: bool = false
var is_crouching: bool = false
var round_frozen: bool = false

var world_ref: Dust2World = null
var fx_manager: CombatFxManager = null
var attack_target_site: String = "A"

var _rig: Dictionary = {}
var _anim_player: AnimationPlayer = null
var _current_anim: String = ""
var _rh_attach: BoneAttachment3D = null
var _weapon_mount: Node3D = null
var _c4_pack: Node3D = null
var _col_shape: CollisionShape3D = null

var _path: Array[Vector3] = []
var _path_idx: int = 0
var _repath_timer: float = 0.0
var _fire_timer: float = 0.8
var _seen_timer: float = 0.0
var _strafe_timer: float = 0.0
var _strafe_dir: float = 1.0
var _step_accum: float = 0.0


func setup(p_name: String, p_team: String, p_skin_id: String, p_weapon: String, p_world: Dust2World, p_fx: CombatFxManager) -> void:
	bot_name = p_name
	team = p_team
	skin_id = OperatorCatalog.resolve_operator_id(team, p_skin_id)
	active_weapon = p_weapon
	world_ref = p_world
	fx_manager = p_fx
	name = "Bot_%s_%s" % [team, p_name]


func _ready() -> void:
	add_to_group("combatants")
	add_to_group("bots")
	floor_max_angle = deg_to_rad(52.0)

	var cap := CapsuleShape3D.new()
	cap.radius = 0.38
	cap.height = 1.78
	_col_shape = CollisionShape3D.new()
	_col_shape.shape = cap
	_col_shape.position = Vector3(0, 0.89, 0)
	add_child(_col_shape)

	# Instantiate rigged Meshy PBR operator with retargeted Mixamo AnimationPlayer + BoneAttachment3Ds!
	_rig = OperatorCatalog.instantiate_operator_rig(team, skin_id)
	add_child(_rig["root"])
	_anim_player = _rig.get("anim_player", null)
	_rh_attach = _rig.get("right_hand_attach", null)

	# Mount weapon in character aim space (barrel -Z ALWAYS aims horizontally forward toward enemy,
	# tracking RightHand bone position dynamically without inheriting twisted wrist pitch!)
	_weapon_mount = Node3D.new()
	_weapon_mount.name = "WeaponAimMount"
	add_child(_weapon_mount)
	_weapon_mount.position = Vector3(0.16, 1.28, -0.26)
	_weapon_mount.rotation = Vector3.ZERO

	var wep_model := WeaponCatalog.instantiate_weapon_model(active_weapon)
	var prof := WeaponCatalog.get_render_profile(active_weapon)
	var tp: Dictionary = prof.get("tp", {})
	wep_model.scale = Vector3.ONE * float(tp.get("scale", 0.92))
	_set_weapon_layer_recursive(wep_model, OperatorCatalog.OPERATOR_VISUAL_LAYER)
	_weapon_mount.add_child(wep_model)

	# Terrorist C4 backpack mounted on Spine2 bone
	var back_att: BoneAttachment3D = _rig.get("back_attach", null)
	_c4_pack = WeaponCatalog.instantiate_weapon_model("c4")
	_c4_pack.scale = Vector3.ONE * 0.95
	_c4_pack.visible = has_c4
	_set_weapon_layer_recursive(_c4_pack, OperatorCatalog.OPERATOR_VISUAL_LAYER)
	if back_att != null:
		back_att.add_child(_c4_pack)
		_c4_pack.position = Vector3(0.0, 0.06, -0.18)
	else:
		add_child(_c4_pack)
		_c4_pack.position = Vector3(0.0, 1.22, 0.18)

	_play_anim("tactical_idle")


func _set_weapon_layer_recursive(node: Node, mask: int) -> void:
	if node is VisualInstance3D:
		var vi := node as VisualInstance3D
		vi.layers = mask
		if GameConfig.is_mobile and vi is GeometryInstance3D:
			(vi as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ch in node.get_children():
		_set_weapon_layer_recursive(ch, mask)


func spawn_at(pos: Vector3, yaw_rad: float, target_site: String = "A") -> void:
	top_level = false
	scale = Vector3.ONE
	global_position = pos if pos.is_finite() else Vector3(0.0, 0.2, 0.0)
	rotation = Vector3(0.0, yaw_rad if is_finite(yaw_rad) else 0.0, 0.0)
	velocity = Vector3.ZERO
	alive = true
	hp = 100
	armor = 50
	is_crouching = false
	visible = true
	attack_target_site = target_site
	_seen_timer = 0.0
	_path.clear()
	_repath_timer = 0.2
	if _col_shape: _col_shape.disabled = false
	if _c4_pack: _c4_pack.visible = has_c4
	if _weapon_mount:
		_weapon_mount.position = Vector3(0.16, 1.28, -0.26)
		_weapon_mount.rotation = Vector3.ZERO
	_play_anim("tactical_idle")
	reset_physics_interpolation()


func take_damage(amount: float, armor_dmg: int, attacker_name: String) -> bool:
	if not alive: return false
	armor = maxi(0, armor - armor_dmg)
	hp = maxi(0, hp - int(round(amount)))
	if hp <= 0:
		alive = false
		if _col_shape: _col_shape.disabled = true
		if _weapon_mount:
			_weapon_mount.position = Vector3(0.28, 0.08, -0.25)
			_weapon_mount.rotation_degrees = Vector3(0.0, 35.0, 90.0)
		_play_anim("death")
		bot_killed.emit(self, attacker_name)
		return true
	return false


func _play_anim(anim_name: String) -> void:
	if _anim_player == null or _current_anim == anim_name:
		return
	var pick := anim_name
	if not _anim_player.has_animation(pick):
		if pick == "tactical_idle" and _anim_player.has_animation("aim_idle"): pick = "aim_idle"
		elif pick == "tactical_walk" and _anim_player.has_animation("aim_walk"): pick = "aim_walk"
		elif pick == "tactical_run" and _anim_player.has_animation("aim_run"): pick = "aim_run"
		elif pick == "aim_run" and _anim_player.has_animation("ready_run"): pick = "ready_run"
		elif not _anim_player.has_animation(pick): return
	_current_anim = anim_name
	_anim_player.play(pick, 0.16)


func _update_weapon_aim_pose(target_node: Node3D) -> void:
	if _weapon_mount == null or not alive:
		return
	var base_y: float = 0.94 if is_crouching else 1.28
	var target_local := Vector3(0.16, base_y, -0.26)
	if _rh_attach != null and _rh_attach.is_inside_tree():
		var rh_local := to_local(_rh_attach.global_position)
		if rh_local.is_finite():
			target_local = Vector3(
				clampf(rh_local.x + 0.03, 0.06, 0.28),
				clampf(rh_local.y + 0.04, 0.78 if is_crouching else 1.12, 1.46),
				clampf(rh_local.z - 0.08, -0.44, -0.14)
			)
	_weapon_mount.position = _weapon_mount.position.lerp(target_local, 0.45)

	var aim_pitch: float = 0.0
	if target_node != null and is_instance_valid(target_node):
		var delta_v := (target_node.global_position + Vector3(0.0, 1.32, 0.0)) - _weapon_mount.global_position
		var horiz := maxf(0.5, Vector2(delta_v.x, delta_v.z).length())
		aim_pitch = clampf(atan2(delta_v.y, horiz), -0.42, 0.42)
	_weapon_mount.rotation = Vector3(aim_pitch, 0.0, 0.0)


func _physics_process(delta: float) -> void:
	if not alive or round_frozen:
		_update_weapon_aim_pose(null)
		return
	if not is_on_floor():
		velocity.y -= GRAVITY * delta

	var diff_idx: int = clampi(GameConfig.bot_difficulty, 0, 4)
	var diff: Dictionary = _get_diff_cfg(diff_idx)
	var target_node: Node3D = _find_visible_enemy()

	if target_node != null:
		# Dynamic upright Counter-Strike tactical strafe (matching web Photo 3 — NEVER kneeling on one knee!)
		is_crouching = false
		_seen_timer += delta
		var to_enemy := target_node.global_position - global_position
		var flat := Vector3(to_enemy.x, 0.0, to_enemy.z)
		if flat.length_squared() > 0.01:
			rotation.y = lerp_angle(rotation.y, atan2(-flat.x, -flat.z), minf(1.0, delta * float(diff.get("turnSpeed", 6.5))))

		if bool(diff.get("strafeCombat", true)):
			_strafe_timer -= delta
			if _strafe_timer <= 0.0:
				_strafe_timer = randf_range(0.55, 1.35)
				_strafe_dir = -1.0 if randf() < 0.5 else 1.0
			var sv: Vector3 = transform.basis.x * _strafe_dir * 2.5
			velocity.x = lerpf(velocity.x, sv.x, minf(1.0, delta * 7.0))
			velocity.z = lerpf(velocity.z, sv.z, minf(1.0, delta * 7.0))
		else:
			velocity.x = lerpf(velocity.x, 0.0, minf(1.0, delta * 10.0))
			velocity.z = lerpf(velocity.z, 0.0, minf(1.0, delta * 10.0))

		_fire_timer -= delta
		if bool(diff.get("canShoot", true)) and _seen_timer >= float(diff.get("reactionMs", 430.0)) * 0.001 and _fire_timer <= 0.0:
			var wep := WeaponCatalog.get_weapon(active_weapon)
			var rpm := maxf(80.0, float(wep.get("rpm", 600.0)))
			_fire_timer = maxf(0.11, 60.0 / rpm) + (4 - diff_idx) * 0.038
			_shoot_at(target_node, diff)
	else:
		_seen_timer = 0.0
		_repath_timer -= delta
		if _path.is_empty() or _path_idx >= _path.size() or _repath_timer <= 0.0:
			_repath_timer = randf_range(3.5, 6.0)
			_compute_tactical_path()

		if _path_idx < _path.size():
			var wp: Vector3 = _path[_path_idx]
			var to_wp := wp - global_position
			var flat_wp := Vector3(to_wp.x, 0.0, to_wp.z)
			if flat_wp.length() < 1.85:
				_path_idx += 1
			else:
				var dir := flat_wp.normalized()
				rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(1.0, delta * 6.5))
				is_crouching = false
				velocity.x = lerpf(velocity.x, dir.x * 5.05, minf(1.0, delta * 6.5))
				velocity.z = lerpf(velocity.z, dir.z * 5.05, minf(1.0, delta * 6.5))

	move_and_slide()

	# Authentic Counter-Strike upright combat locomotion (matching web Photo 3!):
	var hspd := Vector2(velocity.x, velocity.z).length()
	if not is_on_floor():
		_play_anim("jump_loop")
	elif is_crouching:
		_play_anim("aim_crouch_walk" if hspd > 0.35 else "aim_crouch_idle")
	elif hspd < 0.30:
		_play_anim("tactical_idle")
	elif hspd < 3.35:
		_play_anim("tactical_walk")
	else:
		_play_anim("tactical_run")

	_update_weapon_aim_pose(target_node)

	if is_on_floor() and hspd > 3.2 and not is_crouching:
		_step_accum += hspd * delta
		if _step_accum >= 2.45:
			_step_accum = 0.0
			AudioManager.play_sfx_3d("footstep", global_position, -12.0, 0.12)


func _compute_tactical_path() -> void:
	if world_ref == null or world_ref.waypoints.is_empty():
		return
	# Pick tactical Dust 2 goal: A-Site (12), B-Site (29), Mid (15), Long A (10), Short A (18)
	var goal_id: int = 12 if attack_target_site == "A" else 29
	if team == "CT":
		var ct_goals := [12, 29, 15, 18, 20, 10]
		goal_id = ct_goals[randi() % ct_goals.size()]
	elif randf() < 0.32:
		var alt_goals := [10, 15, 18, 25]
		goal_id = alt_goals[randi() % alt_goals.size()]

	var wps: Array = world_ref.waypoints
	var by_id: Dictionary = {}
	var start_id: int = 0
	var best_s: float = INF
	for w in wps:
		var wid: int = int(w["id"])
		by_id[wid] = w
		var d: float = Vector2(float(w["x"]) - global_position.x, float(w["z"]) - global_position.z).length() + absf(float(w["y"]) - global_position.y) * 3.2
		if d < best_s:
			best_s = d
			start_id = wid

	# Dijkstra shortest path along canonical Dust 2 edges
	var dist: Dictionary = {}
	var prev: Dictionary = {}
	var visited: Dictionary = {}
	for k in by_id.keys(): dist[k] = INF
	dist[start_id] = 0.0

	for _iter in by_id.size():
		var u: int = -1
		var best_d: float = INF
		for k in dist.keys():
			if not visited.has(k) and float(dist[k]) < best_d:
				best_d = float(dist[k]); u = int(k)
		if u == -1 or u == goal_id: break
		visited[u] = true
		var node: Dictionary = by_id[u]
		for nb in node.get("edges", []):
			var nb_id: int = int(nb)
			if visited.has(nb_id) or not by_id.has(nb_id): continue
			var nb_n: Dictionary = by_id[nb_id]
			var step_c: float = Vector3(float(nb_n["x"]) - float(node["x"]), float(nb_n["y"]) - float(node["y"]), float(nb_n["z"]) - float(node["z"])).length()
			if best_d + step_c < float(dist[nb_id]):
				dist[nb_id] = best_d + step_c
				prev[nb_id] = u

	_path.clear()
	var cur: int = goal_id
	var guard: int = 0
	while by_id.has(cur) and guard < 40:
		guard += 1
		var n: Dictionary = by_id[cur]
		_path.push_front(Vector3(float(n["x"]), float(n["y"]), float(n["z"])))
		if cur == start_id: break
		if not prev.has(cur): break
		cur = int(prev[cur])
	_path_idx = 0


func _get_diff_cfg(idx: int) -> Dictionary:
	if world_ref and idx < world_ref.bot_difficulties.size():
		return world_ref.bot_difficulties[idx]
	return {"canShoot": idx > 0, "reactionMs": 430, "aimSpread": 0.048, "turnSpeed": 6.5, "strafeCombat": true, "headshotChance": 0.22}


func _find_visible_enemy() -> Node3D:
	var best: Node3D = null
	var best_d2: float = 46.0 * 46.0
	var space := get_world_3d().direct_space_state
	var eye := global_position + Vector3(0, 1.45, 0)

	for node in get_tree().get_nodes_in_group("combatants"):
		if node == self or not (node is Node3D) or not bool(node.get("alive")): continue
		if str(node.get("team")) == team: continue
		var n3d: Node3D = node as Node3D
		var target_pt: Vector3 = n3d.global_position + Vector3(0, 1.32, 0)
		var d2: float = eye.distance_squared_to(target_pt)
		if d2 < best_d2:
			var excl: Array[RID] = [get_rid()]
			var visible_ok: bool = false
			var ray_start: Vector3 = eye
			for _s in 3:
				var query := PhysicsRayQueryParameters3D.create(ray_start, target_pt)
				query.exclude = excl
				var hit := space.intersect_ray(query)
				if hit.is_empty():
					break
				if hit["collider"] == n3d:
					visible_ok = true
					break
				if hit["collider"] is ShatterGlassPane:
					excl.append((hit["collider"] as ShatterGlassPane).get_rid())
					ray_start = hit["position"] + (target_pt - eye).normalized() * 0.04
					continue
				break
			if visible_ok:
				best_d2 = d2
				best = n3d
	return best


func _shoot_at(target: Node3D, diff: Dictionary) -> void:
	var muzzle := global_position + Vector3(0, 1.35, 0) + (-transform.basis.z * 0.55)
	AudioManager.play_weapon_fire(active_weapon, false, muzzle)
	var spread: float = float(diff.get("aimSpread", 0.05))
	var aim_pt := target.global_position + Vector3(randf_range(-spread, spread) * 6.0, 1.25 + randf_range(-spread, spread) * 4.0, randf_range(-spread, spread) * 6.0)
	# If a glass pane sits between bot and target, crack/shatter it with 3D shards!
	var space := get_world_3d().direct_space_state
	var qg := PhysicsRayQueryParameters3D.create(muzzle, aim_pt)
	qg.exclude = [get_rid()]
	var gh := space.intersect_ray(qg)
	if not gh.is_empty() and gh["collider"] is ShatterGlassPane:
		var pane: ShatterGlassPane = gh["collider"] as ShatterGlassPane
		if not pane.is_point_in_hole(gh["position"]):
			var gres := pane.apply_bullet_damage(gh["position"], 28.0, false)
			if fx_manager:
				fx_manager.spawn_glass_shards(gh["position"], gh["normal"], int(gres.get("shard_count", 5)), bool(gres.get("shattered", false)))
	if fx_manager:
		fx_manager.spawn_tracer(muzzle, aim_pt)

	var hit_prob: float = clampf(0.22 + float(GameConfig.bot_difficulty) * 0.14, 0.18, 0.72)
	if randf() > hit_prob:
		return
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var is_hs: bool = randf() < float(diff.get("headshotChance", 0.2))
	var dmg: float = float(wep.get("damage", 28.0)) * (1.8 if is_hs else 0.72)
	if target is PlayerController:
		target.take_damage(dmg, bot_name)
	elif target is BotController:
		target.take_damage(dmg, 10, bot_name)
