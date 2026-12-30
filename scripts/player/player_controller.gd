extends CharacterBody3D
class_name PlayerController
## Native 120 Hz CS2-Style First-Person Controller with Physics Interpolation,
## Raw Mouse Input (PC), Touch Look/Move (Android), Meshy PBR GLB Viewmodels & Shatter-Glass Ballistics.

signal hit_confirmed(is_headshot: bool)
signal killed_enemy(victim_name: String, weapon_name: String, is_headshot: bool)
signal player_died(killer_name: String)

const GRAVITY := 21.5
const JUMP_SPEED := 7.6
const STAND_EYE := 1.62
const CROUCH_EYE := 1.08

var team: String = "CT"
var alive: bool = true
var hp: int = 100
var armor: int = 0
var has_helmet: bool = false
var money: int = 800
var kills: int = 0
var deaths: int = 0

var inventory: Dictionary = {"primary": "", "secondary": "usps", "melee": "knife", "grenade": ""}
var active_weapon: String = "usps"
var ammo: Dictionary = {}
var reserve: Dictionary = {}
var scope_level: int = 0
var is_crouching: bool = false
var round_frozen: bool = false

# Touch inputs populated by HUD on Android/touchscreens
var touch_move_vec: Vector2 = Vector2.ZERO
var touch_firing: bool = false
var touch_jump: bool = false
var touch_crouch: bool = false

var _yaw: float = 0.0
var _pitch: float = 0.0
var _eye_y: float = STAND_EYE
var _recoil_pitch: float = 0.0
var _recoil_z: float = 0.0
var _fire_cooldown: float = 0.0
var _reload_timer: float = 0.0
var _step_accum: float = 0.0
var _flash_timer: float = 0.0
var _bob_phase: float = 0.0

var head: Node3D = null
var camera: Camera3D = null
var viewmodel_rig: Node3D = null
var viewmodel_inst: Node3D = null
var muzzle_light: OmniLight3D = null
var _col_shape: CollisionShape3D = null
var _capsule: CapsuleShape3D = null


func _ready() -> void:
	add_to_group("combatants")
	add_to_group("local_player")
	floor_max_angle = deg_to_rad(52.0)
	floor_snap_length = 0.25

	_capsule = CapsuleShape3D.new()
	_capsule.radius = 0.36
	_capsule.height = 1.76
	_col_shape = CollisionShape3D.new()
	_col_shape.shape = _capsule
	_col_shape.position = Vector3(0, 0.88, 0)
	add_child(_col_shape)

	head = Node3D.new()
	head.position = Vector3(0, STAND_EYE, 0)
	add_child(head)

	camera = Camera3D.new()
	camera.fov = 75.0
	camera.near = 0.06
	camera.far = 280.0
	head.add_child(camera)

	viewmodel_rig = Node3D.new()
	camera.add_child(viewmodel_rig)

	muzzle_light = OmniLight3D.new()
	muzzle_light.light_color = Color(1.0, 0.68, 0.30)
	muzzle_light.light_energy = 0.0
	muzzle_light.omni_range = 7.0
	muzzle_light.position = Vector3(0.22, -0.15, -0.85)
	camera.add_child(muzzle_light)

	reset_loadout(team, true)


func reset_loadout(p_team: String, full_reset: bool) -> void:
	team = p_team
	var def_pistol: String = "usps" if team == "CT" else "glock"
	if full_reset or not alive:
		armor = 0
		has_helmet = false
		inventory = {"primary": "", "secondary": def_pistol, "melee": "knife", "grenade": ""}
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
	_eye_y = STAND_EYE
	_reload_timer = 0.0
	set_scope_level(0)
	rotation.y = _yaw
	if head:
		head.rotation.x = 0.0
		head.position.y = STAND_EYE
	reset_physics_interpolation()


func equip_weapon(weapon_id: String) -> void:
	if weapon_id.is_empty():
		return
	active_weapon = weapon_id
	_reload_timer = 0.0
	set_scope_level(0)
	if viewmodel_inst and is_instance_valid(viewmodel_inst):
		viewmodel_inst.queue_free()
	viewmodel_inst = WeaponCatalog.instantiate_weapon_model(weapon_id)
	viewmodel_inst.scale = Vector3.ONE * 0.85
	viewmodel_rig.add_child(viewmodel_inst)


func select_slot(slot_name: String) -> void:
	var wid: String = str(inventory.get(slot_name, ""))
	if not wid.is_empty() and wid != active_weapon:
		equip_weapon(wid)
		AudioManager.play_sfx("ui", -8.0, 0.05)


func buy_item(weapon_id: String) -> bool:
	var wep := WeaponCatalog.get_weapon(weapon_id)
	if wep.is_empty():
		return false
	var price: int = int(wep.get("price", 0))
	if money < price:
		return false
	money -= price
	var slot: String = str(wep.get("slot", "primary"))
	if slot == "primary" or slot == "secondary":
		inventory[slot] = weapon_id
		ammo[weapon_id] = int(wep.get("magSize", 30))
		reserve[weapon_id] = int(wep.get("reserveAmmo", 90))
		equip_weapon(weapon_id)
	AudioManager.play_sfx("ui", -5.0, 0.03)
	return true


func apply_look_delta(dx_rad: float, dy_rad: float) -> void:
	if not alive:
		return
	var zoom_mul: float = 0.25 if scope_level == 2 else (0.55 if scope_level == 1 else 1.0)
	_yaw -= dx_rad * zoom_mul
	_pitch = clampf(_pitch - dy_rad * zoom_mul, -1.46, 1.46)
	rotation.y = _yaw
	if head:
		head.rotation.x = _pitch


func _unhandled_input(event: InputEvent) -> void:
	if not alive or not visible:
		return
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		# Raw Mouse Input (Input.use_accumulated_input = false)
		var sens: float = GameConfig.mouse_sensitivity
		apply_look_delta(event.relative.x * sens, event.relative.y * sens)
	elif event is InputEventMouseButton and event.pressed:
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				_cycle_slot(-1)
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				_cycle_slot(1)
	if event.is_action_pressed("slot_1"):
		select_slot("primary")
	elif event.is_action_pressed("slot_2"):
		select_slot("secondary")
	elif event.is_action_pressed("slot_3"):
		select_slot("melee")
	elif event.is_action_pressed("reload"):
		start_reload()
	elif event.is_action_pressed("scope"):
		toggle_scope()


func _cycle_slot(dir: int) -> void:
	var order := ["primary", "secondary", "melee"]
	var valid: Array[String] = []
	for s in order:
		if not str(inventory.get(s, "")).is_empty():
			valid.append(s)
	if valid.size() < 2:
		return
	var cur_idx: int = 0
	for i in valid.size():
		if str(inventory[valid[i]]) == active_weapon:
			cur_idx = i
			break
	select_slot(valid[(cur_idx + dir + valid.size()) % valid.size()])


func toggle_scope() -> void:
	var wep := WeaponCatalog.get_weapon(active_weapon)
	if not bool(wep.get("hasScope", false)):
		return
	var max_lvl: int = 2 if bool(wep.get("singleZoom", false)) else 3
	set_scope_level((scope_level + 1) % max_lvl)
	AudioManager.play_sfx("ui", -7.0, 0.02)


func set_scope_level(lvl: int) -> void:
	scope_level = lvl
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var single_z: bool = bool(wep.get("singleZoom", false))
	if camera:
		if lvl == 0:
			camera.fov = 75.0
		elif single_z:
			camera.fov = 48.0
		else:
			camera.fov = 18.0 if lvl == 2 else 36.0
	if viewmodel_rig:
		viewmodel_rig.visible = not (lvl > 0 and not single_z)


func start_reload() -> void:
	if _reload_timer > 0.0:
		return
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var mag_size: int = int(wep.get("magSize", 0))
	if mag_size <= 0:
		return
	if int(ammo.get(active_weapon, 0)) >= mag_size or int(reserve.get(active_weapon, 0)) <= 0:
		return
	set_scope_level(0)
	_reload_timer = float(wep.get("reloadTime", 2.2))
	AudioManager.play_sfx("ui", -6.0, 0.08)


func _physics_process(delta: float) -> void:
	if not alive or not visible:
		return

	if _fire_cooldown > 0.0:
		_fire_cooldown = maxf(0.0, _fire_cooldown - delta)

	if _reload_timer > 0.0:
		_reload_timer -= delta
		if _reload_timer <= 0.0:
			_finish_reload()

	# Gather keyboard + touch movement input
	var fwd: float = (1.0 if Input.is_action_pressed("move_forward") else 0.0) - (1.0 if Input.is_action_pressed("move_back") else 0.0)
	var strafe: float = (1.0 if Input.is_action_pressed("move_right") else 0.0) - (1.0 if Input.is_action_pressed("move_left") else 0.0)
	if touch_move_vec.length_squared() > 0.001:
		fwd = clampf(fwd + touch_move_vec.y, -1.0, 1.0)
		strafe = clampf(strafe + touch_move_vec.x, -1.0, 1.0)
	if round_frozen:
		fwd = 0.0
		strafe = 0.0

	is_crouching = Input.is_action_pressed("crouch") or touch_crouch
	var walking: bool = Input.is_action_pressed("walk")
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var base_speed: float = float(wep.get("moveSpeed", 6.2))
	var target_speed: float = base_speed * (0.45 if is_crouching else (0.52 if walking else 1.0))

	var wish_dir: Vector3 = (-transform.basis.z * fwd + transform.basis.x * strafe)
	if wish_dir.length_squared() > 1.0:
		wish_dir = wish_dir.normalized()

	var horiz_vel := Vector3(velocity.x, 0.0, velocity.z)
	if is_on_floor():
		var accel: float = 14.0 if wish_dir.length_squared() > 0.001 else 10.5
		horiz_vel = horiz_vel.lerp(wish_dir * target_speed, minf(1.0, delta * accel))
		if not round_frozen and (Input.is_action_just_pressed("jump") or touch_jump):
			velocity.y = JUMP_SPEED
			touch_jump = false
	else:
		velocity.y -= GRAVITY * delta
		horiz_vel = horiz_vel.lerp(wish_dir * target_speed, minf(1.0, delta * 2.4))

	velocity.x = horiz_vel.x
	velocity.z = horiz_vel.z
	move_and_slide()

	# Smooth eye-height crouch transition & footsteps
	var target_eye: float = CROUCH_EYE if is_crouching else STAND_EYE
	_eye_y = lerpf(_eye_y, target_eye, minf(1.0, delta * 14.0))
	head.position.y = _eye_y

	var speed: float = horiz_vel.length()
	if is_on_floor() and speed > 3.1 and not is_crouching and not walking:
		_step_accum += speed * delta
		if _step_accum >= 2.35:
			_step_accum = 0.0
			AudioManager.play_sfx("step", -11.0, 0.12)

	# Firing (automatic or semi-auto)
	var wants_fire: bool = (Input.is_action_pressed("fire") and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED) or touch_firing
	if wants_fire and _fire_cooldown <= 0.0 and _reload_timer <= 0.0:
		fire_weapon()


func _process(delta: float) -> void:
	if not alive or not visible:
		return
	_recoil_pitch = lerpf(_recoil_pitch, 0.0, minf(1.0, delta * 14.0))
	_recoil_z = lerpf(_recoil_z, 0.0, minf(1.0, delta * 16.0))
	if _flash_timer > 0.0:
		_flash_timer = maxf(0.0, _flash_timer - delta)
		muzzle_light.light_energy = (_flash_timer / 0.055) * 2.8
	else:
		muzzle_light.light_energy = 0.0

	if viewmodel_rig:
		var spd: float = Vector2(velocity.x, velocity.z).length()
		_bob_phase += delta * (10.5 if spd > 0.6 else 1.8)
		var bob: float = sin(_bob_phase) * minf(0.012, spd * 0.0020) if is_on_floor() else 0.006
		var reload_dip: float = -0.14 if _reload_timer > 0.0 else 0.0
		viewmodel_rig.position = Vector3(0.24 + bob * 0.6, -0.22 + absf(bob) + reload_dip, -0.36 + _recoil_z)
		viewmodel_rig.rotation.x = _recoil_pitch + (-0.35 if _reload_timer > 0.0 else 0.0)


func _finish_reload() -> void:
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var mag_size: int = int(wep.get("magSize", 0))
	if mag_size <= 0:
		return
	var cur: int = int(ammo.get(active_weapon, 0))
	var res: int = int(reserve.get(active_weapon, 0))
	var take: int = mini(mag_size - cur, res)
	ammo[active_weapon] = cur + take
	reserve[active_weapon] = res - take


func fire_weapon() -> void:
	var wep := WeaponCatalog.get_weapon(active_weapon)
	var mag_size: int = int(wep.get("magSize", 0))
	if mag_size > 0:
		var cur: int = int(ammo.get(active_weapon, 0))
		if cur <= 0:
			start_reload()
			return
		ammo[active_weapon] = cur - 1

	var rpm: float = maxf(60.0, float(wep.get("rpm", 600.0)))
	_fire_cooldown = 60.0 / rpm
	_recoil_pitch = minf(0.18, _recoil_pitch + float(wep.get("recoil", 0.024)))
	_recoil_z = 0.055
	_flash_timer = 0.055

	var cat: String = str(wep.get("category", "rifles"))
	var sfx_key: String = "sniper" if cat == "snipers" else ("pistol" if cat == "pistols" else "rifle")
	AudioManager.play_sfx(sfx_key, -4.0, 0.07)

	# Raycast shot against Dust 2 geometry, shatterable glass & enemy bots
	var space := get_world_3d().direct_space_state
	var origin: Vector3 = camera.global_position
	var fwd: Vector3 = -camera.global_transform.basis.z
	var spread: float = float(wep.get("spread", 0.012)) * (0.45 if is_crouching else 1.0)
	var dir: Vector3 = (fwd + camera.global_transform.basis.x * randf_range(-spread, spread) + camera.global_transform.basis.y * randf_range(-spread, spread)).normalized()
	var max_range: float = 2.6 if str(wep.get("slot", "")) == "melee" else 160.0

	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * max_range)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return

	var collider = hit["collider"]
	var hit_pos: Vector3 = hit["position"]
	var base_dmg: float = float(wep.get("damage", 32.0))

	if collider is ShatterGlassPane:
		collider.apply_bullet_damage(hit_pos, base_dmg * 1.15)
	elif collider is BotController:
		var is_hs: bool = hit_pos.y >= collider.global_position.y + (1.02 if collider.is_crouching else 1.42)
		var dmg: float = base_dmg * (3.2 if is_hs else 1.0)
		if collider.team != team:
			hit_confirmed.emit(is_hs)
			AudioManager.play_sfx("hit", -5.0, 0.05)
			var killed: bool = collider.take_damage(dmg, GameConfig.player_name)
			if killed:
				kills += 1
				money = mini(16000, money + int(wep.get("killReward", 300)))
				killed_enemy.emit(collider.bot_name, str(wep.get("name", active_weapon)), is_hs)


func take_damage(amount: float, attacker_name: String) -> void:
	if not alive:
		return
	var eff: float = amount * (0.58 if armor > 0 else 1.0)
	if armor > 0:
		armor = maxi(0, armor - int(amount * 0.35))
	hp = maxi(0, hp - int(round(eff)))
	if hp <= 0:
		alive = false
		deaths += 1
		set_scope_level(0)
		player_died.emit(attacker_name)
