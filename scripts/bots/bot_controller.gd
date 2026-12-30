extends CharacterBody3D
class_name BotController
## Tactical CT/T AI Bot loading our rigged Meshy PBR GLB operators + Meshy GLB weapons.
## Walks in tactical semi-crouch, sprints upright, patrols Dust 2 lanes, and engages enemies.

signal bot_killed(victim: BotController, killer_name: String)

const GRAVITY := 21.5

var bot_name: String = "Bot"
var team: String = "T"
var skin_id: String = "karachenko"
var active_weapon: String = "ak47"
var alive: bool = true
var hp: int = 100
var is_crouching: bool = false

var _model_holder: Node3D = null
var _weapon_holder: Node3D = null
var _col_shape: CollisionShape3D = null
var _waypoints: Array[Vector3] = [
	Vector3(0.0, 0.0, 4.0),       # Mid
	Vector3(34.0, 0.0, -4.0),     # Long A
	Vector3(30.0, 2.7, -34.0),    # Bombsite A
	Vector3(-33.0, 0.0, -34.0),   # Bombsite B
	Vector3(-12.0, 0.0, -24.0),   # CT Mid
	Vector3(12.0, -1.5, -20.0),   # CT Spawn
	Vector3(8.0, 2.6, -6.0)       # Short A
]
var _wp_idx: int = 0
var _fire_timer: float = 1.0
var _strafe_timer: float = 0.0
var _strafe_dir: float = 1.0


func setup(p_name: String, p_team: String, p_skin_id: String, p_weapon: String) -> void:
	bot_name = p_name
	team = p_team
	skin_id = OperatorCatalog.resolve_operator_id(team, p_skin_id)
	active_weapon = p_weapon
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

	_model_holder = Node3D.new()
	add_child(_model_holder)
	var op_model := OperatorCatalog.instantiate_operator_model(team, skin_id)
	op_model.rotation.y = PI # Face -Z forward
	_model_holder.add_child(op_model)

	_weapon_holder = Node3D.new()
	_weapon_holder.position = Vector3(0.18, 1.24, -0.30)
	add_child(_weapon_holder)
	var wep_model := WeaponCatalog.instantiate_weapon_model(active_weapon)
	wep_model.scale = Vector3.ONE * 0.9
	_weapon_holder.add_child(wep_model)

	_wp_idx = randi() % _waypoints.size()


func spawn_at(pos: Vector3, yaw_rad: float) -> void:
	global_position = pos
	rotation.y = yaw_rad
	velocity = Vector3.ZERO
	alive = true
	hp = 100
	visible = true
	if _col_shape:
		_col_shape.disabled = false
	_wp_idx = randi() % _waypoints.size()
	reset_physics_interpolation()


func take_damage(amount: float, attacker_name: String) -> bool:
	if not alive:
		return false
	hp = maxi(0, hp - int(round(amount)))
	if hp <= 0:
		alive = false
		visible = false
		if _col_shape:
			_col_shape.disabled = true
		bot_killed.emit(self, attacker_name)
		return true
	return false


func _physics_process(delta: float) -> void:
	if not alive:
		return
	if not is_on_floor():
		velocity.y -= GRAVITY * delta

	var target_node: Node3D = _find_visible_enemy()
	if target_node != null:
		# Tactical combat semi-crouch stance + strafe
		is_crouching = true
		var to_enemy := target_node.global_position - global_position
		var flat := Vector3(to_enemy.x, 0.0, to_enemy.z)
		if flat.length_squared() > 0.01:
			rotation.y = atan2(-flat.x, -flat.z)

		_strafe_timer -= delta
		if _strafe_timer <= 0.0:
			_strafe_timer = randf_range(0.6, 1.5)
			_strafe_dir = -1.0 if randf() < 0.5 else 1.0
		var strafe_vec: Vector3 = transform.basis.x * _strafe_dir * 2.1
		velocity.x = lerpf(velocity.x, strafe_vec.x, minf(1.0, delta * 6.0))
		velocity.z = lerpf(velocity.z, strafe_vec.z, minf(1.0, delta * 6.0))

		_fire_timer -= delta
		if _fire_timer <= 0.0 and GameConfig.bot_difficulty > 0:
			var cadence: float = clampf(0.85 - float(GameConfig.bot_difficulty) * 0.14, 0.18, 0.85)
			_fire_timer = cadence + randf_range(0.05, 0.25)
			_shoot_at(target_node)
	else:
		# Upright patrol sprint along Dust 2 lanes
		is_crouching = false
		var wp: Vector3 = _waypoints[_wp_idx]
		var to_wp := wp - global_position
		var flat_wp := Vector3(to_wp.x, 0.0, to_wp.z)
		if flat_wp.length() < 2.2:
			_wp_idx = (_wp_idx + 1) % _waypoints.size()
		else:
			var dir := flat_wp.normalized()
			rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), minf(1.0, delta * 6.0))
			velocity.x = lerpf(velocity.x, dir.x * 4.8, minf(1.0, delta * 6.0))
			velocity.z = lerpf(velocity.z, dir.z * 4.8, minf(1.0, delta * 6.0))

	# Visual posture scaling (semi-crouch in engagement, upright while sprinting)
	if _model_holder:
		var target_sy: float = 0.88 if is_crouching else 1.0
		_model_holder.scale.y = lerpf(_model_holder.scale.y, target_sy, minf(1.0, delta * 10.0))

	move_and_slide()


func _find_visible_enemy() -> Node3D:
	var best: Node3D = null
	var best_d2: float = 42.0 * 42.0
	var space := get_world_3d().direct_space_state
	var eye := global_position + Vector3(0, 1.45, 0)

	for node in get_tree().get_nodes_in_group("combatants"):
		if node == self or not (node is Node3D):
			continue
		if not bool(node.get("alive")):
			continue
		if str(node.get("team")) == team:
			continue
		var d2: float = eye.distance_squared_to(node.global_position + Vector3(0, 1.3, 0))
		if d2 < best_d2:
			var query := PhysicsRayQueryParameters3D.create(eye, node.global_position + Vector3(0, 1.3, 0))
			query.exclude = [get_rid()]
			var hit := space.intersect_ray(query)
			if not hit.is_empty() and hit["collider"] == node:
				best_d2 = d2
				best = node
	return best


func _shoot_at(target: Node3D) -> void:
	var acc: float = clampf(0.18 + float(GameConfig.bot_difficulty) * 0.14, 0.15, 0.72)
	if randf() > acc:
		return
	var dmg: float = randf_range(12.0, 22.0)
	if target.has_method("take_damage"):
		target.take_damage(dmg, bot_name)
