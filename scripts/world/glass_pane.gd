extends StaticBody3D
class_name ShatterGlassPane
## Single-sheet real-damage shatterable glass pane.
## Each pane owns an independent ShaderMaterial instance ONLY once damaged, keeping draw calls minimal until hit!

@export var max_hp: float = 130.0
var hp: float = 130.0
var span_u: float = 2.0
var span_v: float = 2.0
var axis: String = "z"
var is_broken: bool = false

var _mesh_inst: MeshInstance3D = null
var _col_shape: CollisionShape3D = null
var _shader_mat: ShaderMaterial = null
var _hits: Array[Vector4] = []


func setup(p_axis: String, p_span_u: float, p_span_v: float, p_max_hp: float, shared_base_mat: Material) -> void:
	axis = p_axis
	span_u = maxf(0.1, p_span_u)
	span_v = maxf(0.1, p_span_v)
	max_hp = maxf(40.0, p_max_hp)
	hp = max_hp

	_mesh_inst = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(span_u, span_v)
	_mesh_inst.mesh = quad
	_mesh_inst.material_override = shared_base_mat
	_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mesh_inst)

	_col_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(span_u, span_v, 0.08)
	_col_shape.shape = box
	add_child(_col_shape)
	add_to_group("shatter_glass")


func apply_bullet_damage(world_hit_pos: Vector3, damage: float) -> void:
	if is_broken:
		return
	hp -= damage
	if hp <= 0.0:
		_shatter_completely()
		return

	# Convert world impact position into exact local [0..1] UV on THIS single glass pane!
	var local_pos: Vector3 = to_local(world_hit_pos)
	var u: float = clampf((local_pos.x / span_u) + 0.5, 0.05, 0.95)
	var v: float = clampf(0.5 - (local_pos.y / span_v), 0.05, 0.95)

	var crack_r: float = clampf(0.18 + (damage / max_hp) * 0.65, 0.16, 0.85)
	var hole_r: float = clampf((damage - 38.0) * 0.008, 0.0, 0.32) if damage >= 42.0 else 0.0
	_hits.append(Vector4(u, v, crack_r, hole_r))
	if _hits.size() > 6:
		_hits.pop_front()

	_ensure_unique_damage_material()
	_shader_mat.set_shader_parameter("hit_count", _hits.size())
	for i in _hits.size():
		_shader_mat.set_shader_parameter("hit_%d" % i, _hits[i])
	AudioManager.play_sfx("glass_hit", -5.0, 0.12)


func _ensure_unique_damage_material() -> void:
	if _shader_mat != null:
		return
	_shader_mat = ShaderMaterial.new()
	_shader_mat.shader = load("res://shaders/shatter_glass.gdshader")
	var max_dim: float = maxf(span_u, span_v)
	_shader_mat.set_shader_parameter("pane_aspect", Vector2(span_u / max_dim, span_v / max_dim))
	_mesh_inst.material_override = _shader_mat


func _shatter_completely() -> void:
	is_broken = true
	_mesh_inst.visible = false
	_col_shape.disabled = true
	AudioManager.play_sfx("glass_break", -2.0, 0.10)


func reset_pane(shared_base_mat: Material) -> void:
	is_broken = false
	hp = max_hp
	_hits.clear()
	_shader_mat = null
	if _mesh_inst:
		_mesh_inst.visible = true
		_mesh_inst.material_override = shared_base_mat
	if _col_shape:
		_col_shape.disabled = false
