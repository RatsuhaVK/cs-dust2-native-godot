extends Node3D
class_name AutoSlidingDoor
## Automatic dual-sided Dust 2 sliding tactical doors with proximity sensors and neon status trim.

var trigger_radius: float = 4.6
var open_slide: float = 1.4
var open_progress: float = 0.0
var _left_leaf: StaticBody3D = null
var _right_leaf: StaticBody3D = null
var _base_offset: float = 0.85


func setup(p_span: float, p_height: float, door_mat: Material, trim_mat: Material) -> void:
	var leaf_w: float = maxf(0.8, p_span * 0.5)
	_base_offset = leaf_w * 0.5
	open_slide = leaf_w * 0.92

	_left_leaf = _create_leaf(leaf_w, p_height, door_mat, trim_mat)
	_left_leaf.position = Vector3(-_base_offset, p_height * 0.5, 0.0)
	add_child(_left_leaf)

	_right_leaf = _create_leaf(leaf_w, p_height, door_mat, trim_mat)
	_right_leaf.position = Vector3(_base_offset, p_height * 0.5, 0.0)
	add_child(_right_leaf)


func _create_leaf(w: float, h: float, door_mat: Material, trim_mat: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(w, h, 0.24)
	mi.mesh = bm
	mi.material_override = door_mat
	body.add_child(mi)

	var strip := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3(w * 0.82, 0.09, 0.28)
	strip.mesh = sm
	strip.material_override = trim_mat
	strip.position = Vector3(0, 0.2, 0)
	body.add_child(strip)

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(w, h, 0.24)
	col.shape = shape
	body.add_child(col)
	return body


var _was_open_target: bool = false


func _physics_process(delta: float) -> void:
	var someone_near: bool = false
	for node in get_tree().get_nodes_in_group("combatants"):
		if node is Node3D and bool(node.get("alive")) and node.global_position.distance_squared_to(global_position) < trigger_radius * trigger_radius:
			someone_near = true
			break
	if someone_near != _was_open_target:
		_was_open_target = someone_near
		AudioManager.play_door(someone_near, global_position + Vector3(0, 1.6, 0))
	var target: float = 1.0 if someone_near else 0.0
	var speed: float = 2.6 if target > open_progress else 1.7
	open_progress = move_toward(open_progress, target, delta * speed)
	var eased: float = smoothstep(0.0, 1.0, open_progress)
	if _left_leaf:
		_left_leaf.position.x = -(_base_offset + open_slide * eased)
	if _right_leaf:
		_right_leaf.position.x = _base_offset + open_slide * eased
