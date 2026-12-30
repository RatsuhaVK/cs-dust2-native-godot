extends CharacterBody3D
class_name PlayerController
## Exact 1:1 Source Engine / CS 1.6 Movement Physics & Combat Controller (120 Hz + Physics Interpolation):
## - Authentic SV_FRICTION, SV_STOPSPEED, SV_ACCELERATE, SV_AIRACCELERATE (air-strafing!), landing stamina penalty
## - Per-weapon maxSpeed & scopedSpeed, deterministic T-spray recoil, buckshot pellets, armor pen & range falloff
## - 1st-Person Viewmodel with tactical gloved hands, exact FP offsets per GLB weapon & feathered Muzzle Corona
## - Grenade throwing (HE / Flash / Smoke), Armor/Helmet/Defuser shop, and C4 Plant/Defuse (E key)

signal hit_confirmed(is_headshot: bool)
signal killed_enemy(victim_name: String, weapon_name: String, is_headshot: bool)
signal player_died(killer_name: String)
signal damaged_feedback(amount: int)
signal flashed_feedback(duration: float)
signal bomb_plant_requested()
signal bomb_defuse_requested()
signal shot_fired(weapon_id: String, origin: Vector3, muzzle_pos: Vector3, end_pos: Vector3, hit_peer_id: String, hit_zone: String, hit_dist: float)
signal grenade_thrown_net(kind: String, origin: Vector3, vel: Vector3)

var team: String = "CT"
var alive: bool = true
var hp: int = 100
var armor: int = 0
var has_helmet: bool = false
var has_defuser: bool = false
var has_c4: bool = false
var money: int = 800
var kills: int = 0
var deaths: int = 0

var inventory: Dictionary = {"primary": "", "secondary": "usps", "melee": "knife", "grenades": []}
var active_weapon: String = "usps"
var ammo: Dictionary = {}
var reserve: Dictionary = {}
var scope_level: int = 0
var is_crouching: bool = false
var round_frozen: bool = false

# External references injected by Main
var fx_manager: CombatFxManager = null
var world_ref: Dust2World = null

# Touch inputs populated by HUD on Android/touchscreens
var touch_move_vec: Vector2 = Vector2.ZERO
var touch_firing: bool = false
var touch_jump: bool = false
var touch_crouch: bool = false
var touch_use: bool = false

var _yaw: float = 0.0
var _pitch: float = 0.0
var _eye_y: float = 1.62
var _stamina_penalty: float = 0.0
var _was_on_floor: bool = true
var _spray_index: int = 0
var _since_last_shot: float = 1.0
var _recoil_pitch: float = 0.0
var _recoil_z: float = 0.0
var _fire_cooldown: float = 0.0
var _reload_timer: float = 0.0
var _step_accum: float = 0.0
var _flash_timer: float = 0.0
var _bob_phase: float = 0.0
var _sway_offset: Vector2 = Vector2.ZERO
var _knife_swing_timer: float = 0.0

var head: Node3D = null
var camera: Camera3D = null
var viewmodel_rig: Node3D = null
var viewmodel_inst: Node3D = null
var muzzle_corona: MeshInstance3D = null
var muzzle_light: OmniLight3D = null
var fp_hands_root: Node3D = null
var _col_shape: CollisionShape3D = null
var _capsule: CapsuleShape3D = null


func _ready() -> void:
	add_to_group("combatants")
	add_to_group("local_player")
	floor_max_angle = deg_to_rad(52.0)
	floor_snap_length = 0.28

	_capsule = CapsuleShape3D.new()
	_capsule.radius = 0.36
	_capsule.height = 1.78
	_col_shape = CollisionShape3D.new()
	_col_shape.shape = _capsule
	_col_shape.position = Vector3(0, 0.89, 0)
	add_child(_col_shape)

	head = Node3D.new()
	head.position = Vector3(0, 1.62, 0)
	add_child(head)

	camera = Camera3D.new()
	camera.fov = 75.0
	camera.near = 0.05
	camera.far = 280.0
	head.add_child(camera)

	viewmodel_rig = Node3D.new()
	camera.add_child(viewmodel_rig)

	_build_muzzle_flash()

	muzzle_light = OmniLight3D.new()
	muzzle_light.light_color = Color(1.0, 0.68, 0.30)
	muzzle_light.light_energy = 0.0
	muzzle_light.omni_range = 7.5
	muzzle_light.position = Vector3(0.22, -0.15, -0.85)
	muzzle_light.visible = not GameConfig.is_mobile
	camera.add_child(muzzle_light)

	reset_loadout(team, true)


func _build_muzzle_flash() -> void:
	muzzle_corona = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.28, 0.28)
	muzzle_corona.mesh = qm
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_color = Color(1.0, 0.90, 0.65, 0.95)
	var tex_path := "res://assets/textures/muzzle_corona.png"
	if ResourceLoader.exists(tex_path):
		mat.albedo_texture = ResourceLoader.load(tex_path)
	muzzle_corona.material_override = mat
	muzzle_corona.visible = false
	viewmodel_rig.add_child(muzzle_corona)


func reset_loadout(p_team: String, full_reset: bool) -> void:
	team = p_team
	var def_pistol: String = "usps" if team == "CT" else "glock"
	if full_reset or not alive:
		armor = 0
		has_helmet = false
		has_defuser = false
		inventory = {"primary": "", "secondary": def_pistol, "melee": "knife", "grenades": []}
	elif str(inventory.get("secondary", "")).is_empty():
		inventory["secondary"] = def_pistol

	for slot in ["primary", "secondary"]:
		var wid: String = str(inventory.get(slot, ""))
		if not wid.is_empty():
			var wep := WeaponCatalog.get_weapon(wid)
			ammo[wid] = int(wep.get("magSize", 12))
			reserve[wid] = int(wep.get("reserveAmmo", 48))

	var best: String = str(inventory["primary"]) if not str(inventory["primary"]).is_empty() else str(inventory["secondary"])
	equip_weapon(best)


func spawn_at(pos: Vector3, yaw_rad: float) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_yaw = yaw_rad
	_pitch = 0.0
	alive = true
	hp = 100
	is_crouching = false
	_eye_y = 1.62
	_stamina_penalty = 0.0
	_spray_index = 0
	_reload_timer = 0.0
	set_scope_level(0)
	rotation.y = _yaw
	if head:
		head.rotation.x = 0.0
		head.position.y = 1.62
	reset_physics_interpolation()


func equip_weapon(weapon_id: String) -> void:
	if weapon_id.is_empty():
		return
	active_weapon = weapon_id
	_reload_timer = 0.0
	_spray_index = 0
	set_scope_level(0)
	if viewmodel_inst and is_instance_valid(viewmodel_inst):
		viewmodel_inst.queue_free()

	viewmodel_inst = WeaponCatalog.instantiate_weapon_model(weapon_id)
	var prof := WeaponCatalog.get_render_profile(weapon_id)
	var fp: Dictionary = prof.get("fp", {})
	var pos_arr: Array = fp.get("pos", [-0.01, 0.02, 0.02])
	var rot_arr: Array = fp.get("rot", [0.01, 0.045, 0.0])
	var sc: float = float(fp.get("scale", 0.95))
	viewmodel_inst.position = Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
	viewmodel_inst.rotation = Vector3(float(rot_arr[0]), float(rot_arr[1]), float(rot_arr[2]))
	viewmodel_inst.scale = Vector3.ONE * sc
	_set_layer_recursive(viewmodel_inst, PlanarReflector.REFLECTOR_VISUAL_LAYER)
	viewmodel_rig.add_child(viewmodel_inst)

	if muzzle_corona:
		var m_arr: Array = prof.get("defaultMuzzle", [0.0, 0.025, -0.58])
		muzzle_corona.position = Vector3(float(m_arr[0]), float(m_arr[1]), float(m_arr[2])) + viewmodel_inst.position
		var fsc: float = float(prof.get("flashScale", 1.0))
		muzzle_corona.scale = Vector3.ONE * maxf(0.35, fsc)
		muzzle_corona.layers = PlanarReflector.REFLECTOR_VISUAL_LAYER


func _set_layer_recursive(node: Node, layer_mask: int) -> void:
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = layer_mask
	for ch in node.get_children():
		_set_layer_recursive(ch, layer_mask)


func select_slot(slot_name: String) -> void:
	var wid: String = ""
	if slot_name == "grenade":
		var gr: Array = inventory.get("grenades", [])
		if not gr.is_empty():
			wid = str(gr[0])
	elif slot_name == "c4":
		if has_c4:
			wid = "c4"
	else:
		wid = str(inventory.get(slot_name, ""))
	if not wid.is_empty() and wid != active_weapon:
		equip_weapon(wid)
		AudioManager.play_sfx("ui_tick", -5.0, 0.04)


func buy_catalog_item(item_id: String) -> bool:
	# Handle Armor / Helmet / Defuser / Grenades / Weapons cleanly
	if item_id == "kevlar":
		if money < 650 or armor >= 100: return false
		money -= 650; armor = 100
		AudioManager.play_sfx("ui_tick", -4.0); return true
	if item_id == "kevlar_helmet":
		var cost: int = 350 if armor >= 100 else 1000
		if money < cost or (armor >= 100 and has_helmet): return false
		money -= cost; armor = 100; has_helmet = true
		AudioManager.play_sfx("ui_tick", -4.0); return true
	if item_id == "defuser":
		if team != "CT" or money < 200 or has_defuser: return false
		money -= 200; has_defuser = true
		AudioManager.play_sfx("ui_tick", -4.0); return true
	if item_id in ["he", "flash", "smoke"]:
		var g_cost: int = 300 if item_id != "flash" else 200
		var gr: Array = inventory.get("grenades", [])
		if money < g_cost or gr.size() >= 3: return false
		money -= g_cost
		gr.append(item_id)
		inventory["grenades"] = gr
		AudioManager.play_sfx("ui_tick", -4.0); return true

	var wep := WeaponCatalog.get_weapon(item_id)
	if wep.is_empty(): return false
	var price: int = int(wep.get("price", 0))
	if money < price: return false
	money -= price
	var slot: String = str(wep.get("slot", "primary"))
	if slot == "primary" or slot == "secondary":
		inventory[slot] = item_id
		ammo[item_id] = int(wep.get("magSize", 30))
		reserve[item_id] = int(wep.get("reserveAmmo", 90))
		equip_weapon(item_id)
	AudioManager.play_sfx("mag_in", -6.0)
	return true


func apply_look_delta(dx_rad: float, dy_rad: float) -> void:
	if not alive:
		return
	var zoom_mul: float = 0.25 if scope_level == 2 else (0.56 if scope_level == 1 else 1.0)
	_yaw -= dx_rad * zoom_mul
	_pitch = clampf(_pitch - dy_rad * zoom_mul, -1.46, 1.46)
	_sway_offset.x = clampf(_sway_offset.x - dx_rad * 0.22, -0.025, 0.025)
	_sway_offset.y = clampf(_sway_offset.y + dy_rad * 0.18, -0.018, 0.018)
	rotation.y = _yaw
	if head:
		head.rotation.x = _pitch


func _unhandled_input(event: InputEvent) -> void:
	if not alive or not visible:
		return
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var sens: float = GameConfig.mouse_sensitivity
		apply_look_delta(event.relative.x * sens, event.relative.y * sens)
	elif event is InputEventMouseButton and event.pressed and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cycle_slot(-1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cycle_slot(1)
	if event.is_action_pressed("slot_1"): select_slot("primary")
	elif event.is_action_pressed("slot_2"): select_slot("secondary")
	elif event.is_action_pressed("slot_3"): select_slot("melee")
	elif event.is_action_pressed("slot_4"): select_slot("grenade")
	elif event.is_action_pressed("slot_5"): select_slot("c4")
	elif event.is_action_pressed("reload"): start_reload()
	elif event.is_action_pressed("scope"): toggle_scope()


func _cycle_slot(dir: int) -> void:
	var valid: Array[String] = []
	for s in ["primary", "secondary", "melee"]:
		if not str(inventory.get(s, "")).is_empty(): valid.append(s)
	if not (inventory.get("grenades", []) as Array).is_empty(): valid.append("grenade")
	if has_c4: valid.append("c4")
	if valid.size() < 2: return
	var cur_idx: int = 0
	for i in valid.size():
		var s := valid[i]
		if (s == "grenade" and active_weapon in ["he", "flash", "smoke"]) or (s == "c4" and active_weapon == "c4") or str(inventory.get(s, "")) == active_weapon:
			cur_idx = i; break
	select_slot(valid[(cur_idx + dir + valid.size()) % valid.size()])


func toggle_scope() -> void:
	var wep := WeaponCatalog.get_weapon(active_weapon)
	if not bool(wep.get("hasScope", false)): return
	var max_lvl: int = 2 if bool(wep.get("singleZoom", false)) else 3
	set_scope_level((scope_level + 1) % max_lvl)
	AudioManager.play_sfx("scope_click", -5.0, 0.03)


func set_scope_level(lvl: int) -> void:
	scope_level = lvl
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var single_z: bool = bool(wep.get("singleZoom", false))
	if camera:
		camera.fov = 75.0 if lvl == 0 else (48.0 if single_z else (18.0 if lvl == 2 else 36.0))
	if viewmodel_rig:
		viewmodel_rig.visible = not (lvl > 0 and not single_z)


func start_reload() -> void:
	if _reload_timer > 0.0: return
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var mag_size: int = int(wep.get("magSize", 0))
	if mag_size <= 0: return
	if int(ammo.get(active_weapon, 0)) >= mag_size or int(reserve.get(active_weapon, 0)) <= 0: return
	set_scope_level(0)
	_reload_timer = float(wep.get("reloadTime", 2.2))
	AudioManager.play_reload_sequence(_reload_timer)


func get_crosshair_gap() -> float:
	var spd := Vector2(velocity.x, velocity.z).length()
	return clampf(5.0 + spd * 1.45 + _recoil_pitch * 68.0 + (0.0 if is_on_floor() else 9.0), 4.0, 28.0)


func _physics_process(delta: float) -> void:
	if not alive or not visible:
		return

	var C := WeaponCatalog.player_constants
	var sv_friction: float = float(C.get("SV_FRICTION", 5.2))
	var sv_stopspeed: float = float(C.get("SV_STOPSPEED", 2.2))
	var sv_accel: float = float(C.get("SV_ACCELERATE", 5.5))
	var sv_airaccel: float = float(C.get("SV_AIRACCELERATE", 12.0))
	var air_wish_cap: float = float(C.get("AIR_WISH_CAP", 0.30))
	var gravity: float = float(C.get("GRAVITY", 20.5))
	var jump_speed: float = float(C.get("JUMP_SPEED", 7.45))
	var stand_eye: float = float(C.get("STAND_EYE", 1.62))
	var crouch_eye: float = float(C.get("CROUCH_EYE", 1.12))

	if _fire_cooldown > 0.0: _fire_cooldown = maxf(0.0, _fire_cooldown - delta)
	_since_last_shot += delta
	if _since_last_shot > 0.38: _spray_index = 0

	if _reload_timer > 0.0:
		_reload_timer -= delta
		if _reload_timer <= 0.0: _finish_reload()

	var fwd: float = (1.0 if Input.is_action_pressed("move_forward") else 0.0) - (1.0 if Input.is_action_pressed("move_back") else 0.0)
	var strafe: float = (1.0 if Input.is_action_pressed("move_right") else 0.0) - (1.0 if Input.is_action_pressed("move_left") else 0.0)
	if touch_move_vec.length_squared() > 0.001:
		fwd = clampf(fwd + touch_move_vec.y, -1.0, 1.0)
		strafe = clampf(strafe + touch_move_vec.x, -1.0, 1.0)
	var walk_scale: float = 0.48 if Input.is_action_pressed("walk") else 1.0
	if round_frozen:
		fwd = 0.0; strafe = 0.0

	is_crouching = Input.is_action_pressed("crouch") or touch_crouch
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var max_speed: float = float(wep.get("scopedSpeed", wep.get("maxSpeed", 6.2))) if (scope_level > 0 and wep.has("scopedSpeed")) else float(wep.get("maxSpeed", 6.2))
	if is_crouching: max_speed *= 0.36
	if _stamina_penalty > 0.0:
		max_speed *= (1.0 - minf(0.28, _stamina_penalty))
		_stamina_penalty = maxf(0.0, _stamina_penalty - delta * 0.9)

	var wish_vec: Vector3 = (-transform.basis.z * (fwd * walk_scale) + transform.basis.x * (strafe * walk_scale))
	var wish_len: float = wish_vec.length()
	var wish_speed: float = minf(1.0, wish_len) * max_speed
	var wish_dir: Vector3 = (wish_vec / wish_len) if wish_len > 0.0001 else Vector3.ZERO

	# Classic Source/CS Jump BEFORE ground friction (responsive bhop feel!)
	var on_ground := is_on_floor()
	if not round_frozen and on_ground and (Input.is_action_just_pressed("jump") or touch_jump):
		velocity.y = jump_speed
		on_ground = false
		touch_jump = false

	var vx := velocity.x
	var vz := velocity.z
	if on_ground:
		# Exact Source Engine Ground Friction
		var spd := sqrt(vx * vx + vz * vz)
		if spd > 0.001:
			var control: float = sv_stopspeed if spd < sv_stopspeed else spd
			var drop: float = control * sv_friction * delta
			var new_spd: float = maxf(0.0, spd - drop) / spd
			vx *= new_spd; vz *= new_spd
		else:
			vx = 0.0; vz = 0.0

		# Exact Source Engine Ground Accelerate
		var cur_spd: float = vx * wish_dir.x + vz * wish_dir.z
		var add_spd: float = wish_speed - cur_spd
		if add_spd > 0.0:
			var acc_spd: float = minf(add_spd, sv_accel * delta * wish_speed)
			vx += acc_spd * wish_dir.x
			vz += acc_spd * wish_dir.z
	else:
		# Exact Source Engine Air Accelerate (real CS air-strafing!)
		var capped_wish: float = minf(wish_speed, air_wish_cap * max_speed)
		var cur_spd: float = vx * wish_dir.x + vz * wish_dir.z
		var add_spd: float = capped_wish - cur_spd
		if add_spd > 0.0:
			var acc_spd: float = minf(add_spd, sv_airaccel * delta * wish_speed)
			vx += acc_spd * wish_dir.x
			vz += acc_spd * wish_dir.z
		velocity.y -= gravity * delta

	velocity.x = vx
	velocity.z = vz
	var pre_vy := velocity.y
	move_and_slide()

	if is_on_floor() and not _was_on_floor and pre_vy < -6.5:
		_stamina_penalty = 0.22
		AudioManager.play_sfx("footstep", -7.0, 0.08)
	_was_on_floor = is_on_floor()

	# Smooth eye height crouch transition & footsteps (silent when Shift-walking or crouched!)
	_eye_y = lerpf(_eye_y, crouch_eye if is_crouching else stand_eye, minf(1.0, delta * 14.0))
	head.position.y = _eye_y

	var hspd := Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and hspd > 3.1 and not is_crouching and walk_scale > 0.8:
		_step_accum += hspd * delta
		if _step_accum >= 2.35:
			_step_accum = 0.0
			AudioManager.play_sfx("footstep", -9.0, 0.12)

	# C4 Plant / Defuse action on E key
	if Input.is_action_pressed("use_action") or touch_use:
		if team == "T" and has_c4:
			bomb_plant_requested.emit()
		elif team == "CT":
			bomb_defuse_requested.emit()

	# Weapon Firing / Grenade Throwing
	var wants_fire: bool = (Input.is_action_pressed("fire") and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED) or touch_firing
	var is_auto: bool = bool(wep.get("automatic", false))
	var just_clicked: bool = (Input.is_action_just_pressed("fire") and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED) or touch_firing
	if _fire_cooldown <= 0.0 and _reload_timer <= 0.0:
		if (is_auto and wants_fire) or (not is_auto and just_clicked):
			fire_weapon()


func _process(delta: float) -> void:
	if not alive or not visible: return
	_recoil_pitch = lerpf(_recoil_pitch, 0.0, minf(1.0, delta * 14.0))
	_recoil_z = lerpf(_recoil_z, 0.0, minf(1.0, delta * 16.0))
	_sway_offset = _sway_offset.lerp(Vector2.ZERO, minf(1.0, delta * 10.0))
	if _knife_swing_timer > 0.0:
		_knife_swing_timer = maxf(0.0, _knife_swing_timer - delta)

	if _flash_timer > 0.0:
		_flash_timer = maxf(0.0, _flash_timer - delta)
		muzzle_light.light_energy = (_flash_timer / 0.055) * 3.0
		if muzzle_corona:
			muzzle_corona.visible = true
			muzzle_corona.rotation.z = randf_range(0.0, TAU)
	else:
		muzzle_light.light_energy = 0.0
		if muzzle_corona:
			muzzle_corona.visible = false

	if viewmodel_rig:
		var spd: float = Vector2(velocity.x, velocity.z).length()
		_bob_phase += delta * (10.5 if spd > 0.6 else 1.8)
		var bob: float = sin(_bob_phase) * minf(0.012, spd * 0.0022) if is_on_floor() else 0.007
		var reload_dip: float = -0.13 if _reload_timer > 0.0 else 0.0
		var swing_z: float = -sin((_knife_swing_timer / 0.22) * PI) * 0.16 if _knife_swing_timer > 0.0 else 0.0
		viewmodel_rig.position = Vector3(0.24 + bob * 0.6 + _sway_offset.x, -0.22 + absf(bob) + reload_dip + _sway_offset.y, -0.35 + _recoil_z + swing_z)
		viewmodel_rig.rotation.x = _recoil_pitch + (-0.35 if _reload_timer > 0.0 else 0.0)


func _finish_reload() -> void:
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var mag_size: int = int(wep.get("magSize", 0))
	if mag_size <= 0: return
	var cur: int = int(ammo.get(active_weapon, 0))
	var res: int = int(reserve.get(active_weapon, 0))
	var take: int = mini(mag_size - cur, res)
	ammo[active_weapon] = cur + take
	reserve[active_weapon] = res - take


func fire_weapon() -> void:
	# Handle Grenade Throw (HE / Flash / Smoke)
	if active_weapon in ["he", "flash", "smoke"]:
		_throw_active_grenade()
		return
	if active_weapon == "c4":
		bomb_plant_requested.emit()
		_fire_cooldown = 0.25
		return

	var wep := WeaponCatalog.get_weapon(active_weapon)
	var mag_size: int = int(wep.get("magSize", 0))
	if mag_size > 0:
		var cur: int = int(ammo.get(active_weapon, 0))
		if cur <= 0:
			AudioManager.play_sfx("dry_click", -5.0)
			start_reload()
			return
		ammo[active_weapon] = cur - 1

	var rpm: float = maxf(55.0, float(wep.get("rpm", 600.0)))
	_fire_cooldown = 60.0 / rpm
	_since_last_shot = 0.0

	var spray := WeaponCatalog.compute_spray_offset(wep, _spray_index, is_crouching)
	_spray_index += 1
	_recoil_pitch = minf(0.18, _recoil_pitch + float(wep.get("recoilPitch", 0.022)) * 1.45)
	_recoil_z = 0.055

	var prof := WeaponCatalog.get_render_profile(active_weapon)
	if float(prof.get("flashScale", 1.0)) > 0.0:
		_flash_timer = 0.040 if bool(prof.get("isSilenced", false)) else 0.058
	if active_weapon == "knife":
		_knife_swing_timer = 0.22

	AudioManager.play_weapon_fire(active_weapon, true)

	# Multi-pellet support (M3 / XM1014 shotguns) + movement/jump accuracy penalty + spray!
	var pellets: int = maxi(1, int(wep.get("pellets", 1)))
	var hspd := Vector2(velocity.x, velocity.z).length()
	var base_spread: float = float(wep.get("spread", 0.008)) * (0.55 if is_crouching else 1.0)
	var move_penalty: float = (hspd * 0.0042) + (0.045 if not is_on_floor() else 0.0)
	var total_spread: float = base_spread + move_penalty
	var max_range: float = 2.6 if str(wep.get("slot", "")) == "melee" else 165.0

	var space := get_world_3d().direct_space_state
	var origin: Vector3 = camera.global_position
	var muzzle_world: Vector3 = muzzle_corona.global_position if muzzle_corona else origin + (-camera.global_transform.basis.z * 0.5)

	for p in pellets:
		var fwd: Vector3 = -camera.global_transform.basis.z
		var rx: float = spray.x + randf_range(-total_spread, total_spread)
		var ry: float = spray.y + randf_range(-total_spread, total_spread)
		var dir: Vector3 = (fwd + camera.global_transform.basis.x * rx + camera.global_transform.basis.y * ry).normalized()

		var exclude_rids: Array[RID] = [get_rid()]
		var dmg_mul: float = 1.0
		var final_end: Vector3 = origin + dir * 75.0
		var ray_from: Vector3 = origin

		var hit_peer_id: String = ""
		var hit_zone: String = "chest"
		var hit_dist: float = 0.0

		for step in 5:
			var query := PhysicsRayQueryParameters3D.create(ray_from, origin + dir * max_range)
			query.exclude = exclude_rids
			var hit := space.intersect_ray(query)
			if hit.is_empty():
				break

			var hit_pos: Vector3 = hit["position"]
			var hit_norm: Vector3 = hit["normal"]
			var collider = hit["collider"]
			final_end = hit_pos

			if collider is ShatterGlassPane:
				var pane: ShatterGlassPane = collider as ShatterGlassPane
				exclude_rids.append(pane.get_rid())
				# Bullet passes STRAIGHT THROUGH already-punched jagged holes with 0 damage loss!
				if pane.is_point_in_hole(hit_pos):
					ray_from = hit_pos + dir * 0.04
					continue
				# Exact web kinetic glass damage formula (computeBulletGlassDamage)
				var dist_g: float = origin.distance_to(hit_pos)
				var base_d: float = float(wep.get("damage", 30.0))
				var pen_g: float = float(wep.get("armorPen", 0.72))
				var range_mod: float = float(wep.get("falloffRate", 0.98))
				var gdmg: float = maxf(8.0, base_d * (0.58 + 0.48 * pen_g) * pow(range_mod, dist_g / 14.0))
				var gres: Dictionary = pane.apply_bullet_damage(hit_pos, gdmg, false)
				if fx_manager:
					fx_manager.spawn_glass_shards(hit_pos, hit_norm, int(gres.get("shard_count", 6)), bool(gres.get("shattered", false)) or bool(gres.get("fully_destroyed", false)))
				# If bullet punched a fresh hole or broke glass, penetrate through with 0.85x remaining kinetic energy!
				if bool(gres.get("shattered", false)) or bool(gres.get("fully_destroyed", false)) or gdmg >= 34.0:
					dmg_mul *= 0.85
					ray_from = hit_pos + dir * 0.04
					continue
				break
			elif collider is BotController:
				if collider.team != team and collider.alive:
					var rel_y: float = hit_pos.y - collider.global_position.y
					var zone: String = "head" if rel_y >= (1.02 if collider.is_crouching else 1.42) else ("legs" if rel_y < 0.72 else ("stomach" if rel_y < 1.10 else "chest"))
					var dist: float = origin.distance_to(hit_pos)
					var res := WeaponCatalog.compute_damage(wep, zone, collider.armor, collider.has_helmet, dist)
					var is_hs: bool = (zone == "head")
					hit_confirmed.emit(is_hs)
					AudioManager.play_hit_marker(is_hs)
					var killed: bool = collider.take_damage(float(res["health_damage"]) * dmg_mul, int(res["armor_damage"]), GameConfig.player_name)
					if killed:
						kills += 1
						money = mini(16000, money + int(wep.get("killReward", 300)))
						killed_enemy.emit(collider.bot_name, str(wep.get("name", active_weapon)), is_hs)
				break
			elif collider is RemotePlayer:
				var rp: RemotePlayer = collider as RemotePlayer
				if rp.team != team and rp.alive:
					var rel_y: float = hit_pos.y - rp.global_position.y
					hit_zone = "head" if rel_y >= (1.02 if rp.is_crouching else 1.42) else ("legs" if rel_y < 0.72 else ("stomach" if rel_y < 1.10 else "chest"))
					hit_dist = origin.distance_to(hit_pos)
					hit_peer_id = rp.peer_id
					var is_hs: bool = (hit_zone == "head")
					hit_confirmed.emit(is_hs)
					AudioManager.play_hit_marker(is_hs)
				break
			else:
				if fx_manager and active_weapon != "knife":
					fx_manager.spawn_impact(hit_pos, hit_norm, false)
				break

		if fx_manager and active_weapon != "knife":
			fx_manager.spawn_tracer(muzzle_world, final_end)
		if p == 0 or not hit_peer_id.is_empty():
			shot_fired.emit(active_weapon, origin, muzzle_world, final_end, hit_peer_id, hit_zone, hit_dist)


func _throw_active_grenade() -> void:
	var gtype: String = active_weapon
	var gr: Array = inventory.get("grenades", [])
	var idx := gr.find(gtype)
	if idx >= 0:
		gr.remove_at(idx)
	inventory["grenades"] = gr
	_fire_cooldown = 0.55

	var g_origin := camera.global_position + (-camera.global_transform.basis.z * 0.6)
	var g_vel := (-camera.global_transform.basis.z * 16.5) + Vector3(0, 4.2, 0) + velocity * 0.35
	if fx_manager:
		fx_manager.spawn_grenade(gtype, g_origin, g_vel, team, Callable(self, "_on_grenade_detonate"))
	grenade_thrown_net.emit(gtype, g_origin, g_vel)
	AudioManager.play_sfx("knife_slash", -5.0, 0.08)

	var fallback: String = str(inventory["primary"]) if not str(inventory["primary"]).is_empty() else str(inventory["secondary"])
	equip_weapon(fallback)


func _on_grenade_detonate(kind: String, pos: Vector3, _owner_team: String) -> void:
	AudioManager.play_explosion(kind, pos)
	if kind == "smoke" and fx_manager:
		fx_manager.spawn_smoke_cloud(pos)
		return
	if kind == "flash":
		if global_position.distance_to(pos) < 26.0:
			flashed_feedback.emit(2.2)
		return
	# HE Grenade blast damage to combatants & shatterable glass (exact web overpressure model!)
	if world_ref:
		world_ref.apply_explosion_to_glass(pos, "he", fx_manager)
	for node in get_tree().get_nodes_in_group("combatants"):
		if not (node is Node3D) or not bool(node.get("alive")): continue
		var d: float = node.global_position.distance_to(pos)
		if d < 9.5:
			var dmg: float = 96.0 * (1.0 - d / 9.5)
			if node == self:
				take_damage(dmg * 0.6, "HE Граната")
			elif node is BotController:
				var killed: bool = node.take_damage(dmg, 18, GameConfig.player_name)
				if killed and node.team != team:
					kills += 1
					money = mini(16000, money + 300)
					killed_enemy.emit(node.bot_name, "HE Граната", false)


func take_damage(amount: float, attacker_name: String) -> void:
	if not alive: return
	var eff: float = amount * (0.58 if armor > 0 else 1.0)
	if armor > 0:
		armor = maxi(0, armor - int(amount * 0.35))
	var dmg_int: int = maxi(1, int(round(eff)))
	hp = maxi(0, hp - dmg_int)
	damaged_feedback.emit(dmg_int)
	if hp <= 0:
		alive = false
		deaths += 1
		set_scope_level(0)
		player_died.emit(attacker_name)
