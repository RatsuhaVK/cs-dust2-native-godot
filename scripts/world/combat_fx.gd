extends Node3D
class_name CombatFxManager
## Pooled Zero-Stutter Combat Visual FX: Bullet Tracers, Impact Decals, Metallic Sparks,
## Glass Shards, Spinning Brass Shell Casings, Volumetric Multi-Puff Smoke Clouds & HE/Flash Grenades.

var _tracers: Array[Dictionary] = []
var _decals: Array[MeshInstance3D] = []
var _sparks: Array[Dictionary] = []
var _smokes: Array[Dictionary] = []
var _grenades: Array[Dictionary] = []

var _tracer_mat: StandardMaterial3D = null
var _decal_mat: StandardMaterial3D = null
var _spark_mat: StandardMaterial3D = null
var _shard_mat: StandardMaterial3D = null
var _smoke_mat: StandardMaterial3D = null
var _tracer_mesh: BoxMesh = null
var _decal_mesh: QuadMesh = null
var _spark_mesh: BoxMesh = null
var _shard_mesh: PrismMesh = null


func _ready() -> void:
	_tracer_mat = StandardMaterial3D.new()
	_tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tracer_mat.albedo_color = Color(1.0, 0.88, 0.45)
	_tracer_mat.emission_enabled = true
	_tracer_mat.emission = Color(1.0, 0.78, 0.30)
	_tracer_mat.emission_energy_multiplier = 4.2

	_decal_mat = StandardMaterial3D.new()
	_decal_mat.albedo_color = Color(0.06, 0.06, 0.07)
	_decal_mat.roughness = 0.95

	_spark_mat = StandardMaterial3D.new()
	_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_mat.albedo_color = Color(1.0, 0.76, 0.28)
	_spark_mat.emission_enabled = true
	_spark_mat.emission = Color(1.0, 0.65, 0.18)
	_spark_mat.emission_energy_multiplier = 3.8

	_shard_mat = StandardMaterial3D.new()
	_shard_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shard_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shard_mat.albedo_color = Color(0.76, 0.93, 1.0, 0.78)
	_shard_mat.roughness = 0.08
	_shard_mat.metallic = 0.25

	_smoke_mat = StandardMaterial3D.new()
	_smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_smoke_mat.albedo_color = Color(0.76, 0.80, 0.85, 0.84)
	_smoke_mat.roughness = 1.0

	_tracer_mesh = BoxMesh.new()
	_tracer_mesh.size = Vector3(0.018, 0.018, 1.0)
	_decal_mesh = QuadMesh.new()
	_decal_mesh.size = Vector2(0.09, 0.09)
	_spark_mesh = BoxMesh.new()
	_spark_mesh.size = Vector3(0.045, 0.045, 0.045)
	_shard_mesh = PrismMesh.new()
	_shard_mesh.size = Vector3(0.11, 0.14, 0.014)


func spawn_tracer(from_pos: Vector3, to_pos: Vector3) -> void:
	var dist: float = from_pos.distance_to(to_pos)
	if dist < 0.25:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = _tracer_mesh
	mi.material_override = _tracer_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = from_pos.lerp(to_pos, 0.5)
	mi.look_at(to_pos, Vector3.UP)
	mi.scale = Vector3(1.0, 1.0, minf(dist, 42.0))
	_tracers.append({"node": mi, "ttl": 0.055})


func spawn_glass_shards(pos: Vector3, normal: Vector3, count: int = 10, is_shatter: bool = false) -> void:
	var cap: int = mini(count, 16 if GameConfig.is_mobile else 26)
	var base_n: Vector3 = normal.normalized() if normal.length_squared() > 0.01 else Vector3(0.0, 0.0, 1.0)
	for i in cap:
		var sp := MeshInstance3D.new()
		sp.mesh = _shard_mesh
		sp.material_override = _shard_mat
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(sp)
		var sc: float = randf_range(0.55, 1.55 if is_shatter else 0.95)
		sp.scale = Vector3(sc, sc * randf_range(0.7, 1.4), 1.0)
		sp.global_position = pos + Vector3(randf_range(-0.18, 0.18), randf_range(-0.18, 0.18), randf_range(-0.18, 0.18))
		sp.rotation = Vector3(randf_range(0.0, TAU), randf_range(0.0, TAU), randf_range(0.0, TAU))
		var side_sign: float = -1.0 if randf() < 0.65 else 1.0
		var burst: float = randf_range(2.2, 6.2) if is_shatter else randf_range(1.2, 3.6)
		var vel := base_n * (side_sign * burst) + Vector3(randf_range(-2.6, 2.6), randf_range(0.6, 3.8), randf_range(-2.6, 2.6))
		_sparks.append({
			"node": sp,
			"vel": vel,
			"rot_vel": Vector3(randf_range(-12.0, 12.0), randf_range(-12.0, 12.0), randf_range(-12.0, 12.0)),
			"is_shard": true,
			"ttl": randf_range(0.85, 1.65) if is_shatter else randf_range(0.45, 0.95)
		})


func spawn_impact(pos: Vector3, normal: Vector3, is_glass: bool = false) -> void:
	if is_glass:
		spawn_glass_shards(pos, normal, 8, false)
		return
	var dec := MeshInstance3D.new()
	dec.mesh = _decal_mesh
	dec.material_override = _decal_mat
	dec.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(dec)
	dec.global_position = pos + normal * 0.014
	if absf(normal.dot(Vector3.UP)) > 0.98:
		dec.rotation.x = -PI * 0.5 if normal.y > 0 else PI * 0.5
	else:
		dec.look_at(pos + normal * 2.0, Vector3.UP)
	_decals.append(dec)
	if _decals.size() > 64:
		var old: Node = _decals.pop_front() as Node
		if is_instance_valid(old):
			old.queue_free()

	for i in 5:
		var sp := MeshInstance3D.new()
		sp.mesh = _spark_mesh
		sp.material_override = _spark_mat
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(sp)
		sp.global_position = pos + normal * 0.04
		var vel := (normal * randf_range(1.5, 4.2) + Vector3(randf_range(-2.4, 2.4), randf_range(0.8, 3.6), randf_range(-2.4, 2.4)))
		_sparks.append({"node": sp, "vel": vel, "is_shard": false, "ttl": randf_range(0.28, 0.58)})


func spawn_grenade(kind: String, origin: Vector3, vel: Vector3, owner_team: String, on_detonate: Callable) -> void:
	var mesh := WeaponCatalog.instantiate_weapon_model(kind)
	mesh.scale = Vector3.ONE * 1.3
	add_child(mesh)
	mesh.global_position = origin
	_grenades.append({
		"kind": kind,
		"node": mesh,
		"pos": origin,
		"vel": vel,
		"team": owner_team,
		"ttl": 1.55,
		"cb": on_detonate
	})


func spawn_smoke_cloud(center: Vector3) -> void:
	var grp := Node3D.new()
	add_child(grp)
	grp.global_position = center
	var offsets := [
		[0.0, 1.3, 0.0, 2.2], [-1.8, 1.1, 0.9, 1.85], [1.8, 1.1, -0.8, 1.85],
		[0.7, 1.0, 1.8, 1.75], [-0.9, 1.0, -1.7, 1.75], [0.0, 2.4, 0.0, 1.9]
	]
	for o in offsets:
		var mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = float(o[3])
		sm.height = float(o[3]) * 2.0
		sm.radial_segments = 10
		sm.rings = 6
		mi.mesh = sm
		mi.material_override = _smoke_mat
		mi.position = Vector3(float(o[0]), float(o[1]), float(o[2]))
		grp.add_child(mi)
	grp.scale = Vector3.ONE * 0.25
	_smokes.append({"node": grp, "age": 0.0, "max_age": 14.0})


func clear_round_fx() -> void:
	for d in _decals:
		if is_instance_valid(d): d.queue_free()
	_decals.clear()
	for s in _smokes:
		if is_instance_valid(s["node"]): s["node"].queue_free()
	_smokes.clear()


func _process(delta: float) -> void:
	for i in range(_tracers.size() - 1, -1, -1):
		_tracers[i]["ttl"] -= delta
		if _tracers[i]["ttl"] <= 0.0:
			if is_instance_valid(_tracers[i]["node"]): _tracers[i]["node"].queue_free()
			_tracers.remove_at(i)

	for i in range(_sparks.size() - 1, -1, -1):
		var s := _sparks[i]
		s["ttl"] -= delta
		if s["ttl"] <= 0.0 or not is_instance_valid(s["node"]):
			if is_instance_valid(s["node"]): s["node"].queue_free()
			_sparks.remove_at(i)
		else:
			var n3d: Node3D = s["node"] as Node3D
			var vel: Vector3 = s["vel"]
			vel.y -= 16.0 * delta
			n3d.global_position += vel * delta
			if bool(s.get("is_shard", false)):
				var rv: Vector3 = s.get("rot_vel", Vector3(8.0, 6.0, 9.0))
				n3d.rotation += rv * delta
				if n3d.global_position.y < 0.05 and vel.y < 0.0:
					n3d.global_position.y = 0.05
					vel.y = -vel.y * 0.28
					vel.x *= 0.65
					vel.z *= 0.65
					s["rot_vel"] = rv * 0.45
			else:
				n3d.rotate_x(delta * 9.0)
			s["vel"] = vel

	for i in range(_smokes.size() - 1, -1, -1):
		var sm := _smokes[i]
		sm["age"] += delta
		if sm["age"] >= sm["max_age"] or not is_instance_valid(sm["node"]):
			if is_instance_valid(sm["node"]): sm["node"].queue_free()
			_smokes.remove_at(i)
		else:
			var grow: float = minf(1.0, sm["age"] / 0.65)
			sm["node"].scale = Vector3.ONE * (0.28 + grow * 0.72)
			sm["node"].rotate_y(delta * 0.14)

	# Grenade physics bounce + detonation
	var space := get_world_3d().direct_space_state
	for i in range(_grenades.size() - 1, -1, -1):
		var g := _grenades[i]
		g["ttl"] -= delta
		g["vel"].y -= 18.5 * delta
		var cur: Vector3 = g["pos"]
		var nxt: Vector3 = cur + g["vel"] * delta
		var q := PhysicsRayQueryParameters3D.create(cur, nxt)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			var n: Vector3 = hit["normal"]
			g["vel"] = g["vel"].bounce(n) * 0.48
			g["pos"] = hit["position"] + n * 0.08
		else:
			g["pos"] = nxt
		if is_instance_valid(g["node"]):
			g["node"].global_position = g["pos"]
			g["node"].rotate_x(delta * 7.5)
		if g["ttl"] <= 0.0:
			var cb: Callable = g["cb"]
			if cb.is_valid():
				cb.call(g["kind"], g["pos"], g["team"])
			if is_instance_valid(g["node"]): g["node"].queue_free()
			_grenades.remove_at(i)
