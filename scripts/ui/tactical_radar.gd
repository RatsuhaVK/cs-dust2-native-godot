extends Control
class_name TacticalRadar
## Native 2D rotating CS Dust 2 tactical radar (draws map walls, teammates, enemies & player heading).

var world_ref: Dust2World = null
var player_ref: PlayerController = null
var _redraw_timer: float = 0.0


func _process(delta: float) -> void:
	_redraw_timer += delta
	if _redraw_timer >= 0.05: # Crisp 20 Hz radar update
		_redraw_timer = 0.0
		queue_redraw()


func _draw() -> void:
	var r: float = minf(size.x, size.y) * 0.5
	var center := Vector2(r, r)
	draw_circle(center, r, Color(0.03, 0.17, 0.07, 0.84))
	draw_arc(center, r - 1.5, 0.0, TAU, 48, Color(0.28, 1.0, 0.46, 0.70), 2.0)

	if player_ref == null or world_ref == null:
		return

	var scale_px: float = r / 42.0
	var yaw: float = player_ref.rotation.y
	var cos_y: float = cos(-yaw)
	var sin_y: float = sin(-yaw)
	var px: float = player_ref.global_position.x
	var pz: float = player_ref.global_position.z

	# Draw Dust 2 tactical walls
	for w in world_ref.radar_walls:
		var wx: float = (float(w["min_x"]) + float(w["max_x"])) * 0.5 - px
		var wz: float = (float(w["min_z"]) + float(w["max_z"])) * 0.5 - pz
		var rx: float = (wx * cos_y - wz * sin_y) * scale_px
		var rz: float = (wx * sin_y + wz * cos_y) * scale_px
		if rx * rx + rz * rz < (r - 4.0) * (r - 4.0):
			var sw: float = maxf(2.0, (float(w["max_x"]) - float(w["min_x"])) * scale_px)
			var sh: float = maxf(2.0, (float(w["max_z"]) - float(w["min_z"])) * scale_px)
			draw_rect(Rect2(center + Vector2(rx - sw * 0.5, rz - sh * 0.5), Vector2(sw, sh)), Color(0.32, 0.86, 0.44, 0.40))

	# Draw combatants
	for node in get_tree().get_nodes_in_group("combatants"):
		if node == player_ref or not (node is Node3D) or not bool(node.get("alive")):
			continue
		var dx: float = node.global_position.x - px
		var dz: float = node.global_position.z - pz
		var rx: float = (dx * cos_y - dz * sin_y) * scale_px
		var rz: float = (dx * sin_y + dz * cos_y) * scale_px
		var v := Vector2(rx, rz)
		if v.length() > r - 6.0:
			v = v.normalized() * (r - 6.0)
		var dot_col := Color(0.38, 0.78, 1.0) if str(node.get("team")) == player_ref.team else Color(1.0, 0.34, 0.28)
		draw_circle(center + v, 3.6, dot_col)

	# Local player chevron
	var pts := PackedVector2Array([
		center + Vector2(0, -6),
		center + Vector2(-4.5, 4.5),
		center + Vector2(4.5, 4.5)
	])
	draw_colored_polygon(pts, Color(0.95, 1.0, 0.45))
