extends StaticBody3D
class_name RemotePlayer
## Networked 3D Remote Player / Host-Synced Bot for Cross-Play (Web Browser <-> Windows <-> Android).
## Uses the exact same Meshy PBR Operator GLB + Mixamo skeletal animations + RightHand weapon socket.

var peer_id: String = ""
var player_name: String = "Игрок"
var team: String = "CT"
var skin_id: String = "gign"
var is_bot_proxy: bool = false
var alive: bool = true
var hp: int = 100
var armor: int = 0
var has_helmet: bool = false
var has_c4: bool = false
var is_crouching: bool = false
var active_weapon: String = "usps"

var target_pos: Vector3 = Vector3.ZERO
var target_yaw: float = 0.0
var target_vel: Vector3 = Vector3.ZERO
var on_ground: bool = true

var _col_shape: CollisionShape3D = null
var _model_root: Node3D = null
var _anim_player: AnimationPlayer = null
var _weapon_socket: Node3D = null
var _weapon_mesh: Node3D = null
var _c4_socket: Node3D = null
var _c4_mesh: Node3D = null
var _name_label: Label3D = null
var _current_anim: String = ""


func setup(p_id: String, p_name: String, p_team: String, p_skin: String, p_is_bot: bool = false) -> void:
	peer_id = p_id
	player_name = p_name
	team = p_team
	skin_id = OperatorCatalog.resolve_operator_id(p_team, p_skin)
	is_bot_proxy = p_is_bot
	add_to_group("combatants")
	add_to_group("remote_players")

	_col_shape = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.78
	_col_shape.shape = cap
	_col_shape.position = Vector3(0.0, 0.89, 0.0)
	add_child(_col_shape)

	_rebuild_visual()

	_name_label = Label3D.new()
	_name_label.text = "[%s] %s" % [team, player_name]
	_name_label.position = Vector3(0.0, 2.08, 0.0)
	_name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_name_label.font_size = 34
	_name_label.pixel_size = 0.0055
	_name_label.modulate = Color(0.45, 0.82, 1.0) if team == "CT" else Color(1.0, 0.65, 0.35)
	_name_label.outline_size = 6
	add_child(_name_label)


func _rebuild_visual() -> void:
	if _model_root and is_instance_valid(_model_root):
		_model_root.queue_free()
	var rig: Dictionary = OperatorCatalog.instantiate_operator_rig(team, skin_id)
	_model_root = rig.get("root", null) as Node3D
	_anim_player = rig.get("anim_player", null) as AnimationPlayer
	_weapon_socket = rig.get("right_hand_attach", null) as Node3D
	_c4_socket = rig.get("back_attach", null) as Node3D
	if _model_root:
		add_child(_model_root)

	if _c4_socket:
		_c4_mesh = WeaponCatalog.instantiate_weapon_model("c4")
		_c4_mesh.position = Vector3(0.0, 0.05, -0.18)
		_c4_mesh.scale = Vector3.ONE * 0.9
		_c4_mesh.visible = has_c4
		_c4_socket.add_child(_c4_mesh)

	set_weapon(active_weapon)


func set_weapon(weapon_id: String) -> void:
	if weapon_id.is_empty():
		return
	active_weapon = weapon_id
	if _weapon_mesh and is_instance_valid(_weapon_mesh):
		_weapon_mesh.queue_free()
	if _weapon_socket == null:
		return
	_weapon_mesh = WeaponCatalog.instantiate_weapon_model(weapon_id)
	var prof := WeaponCatalog.get_render_profile(weapon_id)
	var tp: Dictionary = prof.get("tp", {})
	var sc: float = float(tp.get("scale", 0.88))
	_weapon_mesh.scale = Vector3.ONE * sc
	_weapon_mesh.position = Vector3(0.16, 1.28, -0.26)
	_weapon_mesh.rotation = Vector3.ZERO
	add_child(_weapon_mesh)


func apply_network_state(st: Dictionary) -> void:
	top_level = false
	scale = Vector3.ONE
	var nx: float = float(st.get("x", target_pos.x))
	var ny: float = float(st.get("y", target_pos.y))
	var nz: float = float(st.get("z", target_pos.z))
	var next_p := Vector3(nx, ny, nz)
	if not next_p.is_finite():
		return
	if target_pos == Vector3.ZERO or global_position.distance_to(next_p) > 8.0:
		global_position = next_p
	target_pos = next_p
	var nyaw: float = float(st.get("yaw", target_yaw))
	if is_finite(nyaw):
		target_yaw = nyaw
	var nvel := Vector3(float(st.get("vx", 0.0)), float(st.get("vy", 0.0)), float(st.get("vz", 0.0)))
	target_vel = nvel if nvel.is_finite() else Vector3.ZERO
	if st.has("ground"):
		on_ground = bool(st["ground"])
	if st.has("crouch"):
		is_crouching = bool(st["crouch"])
	if st.has("alive"):
		var was_alive := alive
		alive = bool(st["alive"])
		if _col_shape:
			_col_shape.disabled = not alive
		if _name_label:
			_name_label.visible = alive
		if was_alive and not alive:
			_play_anim("death", 0.1)
	if st.has("hp"):
		hp = int(st["hp"])
	if st.has("armor"):
		armor = int(st["armor"])
	if st.has("hasC4"):
		has_c4 = bool(st["hasC4"])
		if _c4_mesh:
			_c4_mesh.visible = has_c4 and alive
	var wep: String = str(st.get("wep", ""))
	if not wep.is_empty() and wep != active_weapon:
		set_weapon(wep)
	var sk: String = str(st.get("skin", ""))
	if not sk.is_empty():
		var resolved := OperatorCatalog.resolve_operator_id(team, sk)
		if resolved != skin_id:
			skin_id = resolved
			_rebuild_visual()


func _play_anim(anim_name: String, blend: float = 0.16) -> void:
	if _anim_player == null or _current_anim == anim_name:
		return
	if _anim_player.has_animation(anim_name):
		_anim_player.play(anim_name, blend)
		_current_anim = anim_name


func _physics_process(delta: float) -> void:
	global_position = global_position.lerp(target_pos, minf(1.0, delta * 16.0))
	rotation.y = lerp_angle(rotation.y, target_yaw + PI, minf(1.0, delta * 16.0))

	if _weapon_mesh and is_instance_valid(_weapon_mesh):
		if alive and _weapon_socket != null and _weapon_socket.is_inside_tree():
			var rh_local := to_local(_weapon_socket.global_position)
			if rh_local.is_finite():
				_weapon_mesh.position = _weapon_mesh.position.lerp(Vector3(
					clampf(rh_local.x + 0.03, 0.06, 0.28),
					clampf(rh_local.y + 0.04, 0.78 if is_crouching else 1.12, 1.46),
					clampf(rh_local.z - 0.08, -0.44, -0.14)
				), 0.45)
				_weapon_mesh.rotation = Vector3.ZERO
		elif not alive:
			_weapon_mesh.position = Vector3(0.28, 0.08, -0.25)
			_weapon_mesh.rotation_degrees = Vector3(0.0, 35.0, 90.0)

	if not alive:
		_play_anim("death", 0.12)
		return
	var hspd: float = Vector2(target_vel.x, target_vel.z).length()
	if not on_ground:
		_play_anim("jump_loop", 0.1)
	elif is_crouching:
		_play_anim("aim_crouch_walk" if hspd > 0.35 else "aim_crouch_idle", 0.14)
	elif hspd > 3.5:
		_play_anim("tactical_run", 0.14)
	elif hspd > 0.35:
		_play_anim("tactical_walk", 0.14)
	else:
		_play_anim("tactical_idle", 0.18)
