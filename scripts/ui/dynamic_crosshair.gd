extends Control
class_name DynamicCrosshair
## Crisp 4-line CS 1.2/CS2 green crosshair + diagonal hitmarker + realistic sniper dual-zoom scope reticle!

var gap: float = 6.0
var hitmarker_alpha: float = 0.0
var hitmarker_hs: bool = false
var sniper_scoped: bool = false


func _process(delta: float) -> void:
	if hitmarker_alpha > 0.0:
		hitmarker_alpha = maxf(0.0, hitmarker_alpha - delta * 6.5)
	queue_redraw()


func _draw() -> void:
	var c := size * 0.5
	if sniper_scoped:
		var rad := minf(size.x, size.y) * 0.44
		# Dark vignette border outside scope lens
		var dark := Color(0.0, 0.0, 0.0, 0.95)
		draw_rect(Rect2(0, 0, c.x - rad, size.y), dark)
		draw_rect(Rect2(c.x + rad, 0, size.x - (c.x + rad), size.y), dark)
		draw_rect(Rect2(c.x - rad, 0, rad * 2.0, c.y - rad), dark)
		draw_rect(Rect2(c.x - rad, c.y + rad, rad * 2.0, size.y - (c.y + rad)), dark)
		draw_arc(c, rad, 0.0, TAU, 72, Color(0.0, 0.0, 0.0, 0.98), 4.0)
		draw_line(Vector2(c.x - rad, c.y), Vector2(c.x + rad, c.y), Color(0.05, 0.05, 0.05, 0.92), 1.5)
		draw_line(Vector2(c.x, c.y - rad), Vector2(c.x, c.y + rad), Color(0.05, 0.05, 0.05, 0.92), 1.5)
		draw_circle(c, 2.5, Color(1.0, 0.22, 0.18))
	else:
		var g: float = gap
		var l: float = 9.0
		var col := Color(0.22, 1.0, 0.12, 0.94)
		var out_c := Color(0.0, 0.0, 0.0, 0.72)
		# Dark subtle outline + neon green 4-line CS crosshair
		for off in [Vector2(1, 1)]:
			draw_line(c + Vector2(0, -g) + off, c + Vector2(0, -(g + l)) + off, out_c, 3.0)
			draw_line(c + Vector2(0, g) + off, c + Vector2(0, g + l) + off, out_c, 3.0)
			draw_line(c + Vector2(-g, 0) + off, c + Vector2(-(g + l), 0) + off, out_c, 3.0)
			draw_line(c + Vector2(g, 0) + off, c + Vector2(g + l, 0) + off, out_c, 3.0)
		draw_line(c + Vector2(0, -g), c + Vector2(0, -(g + l)), col, 2.0)
		draw_line(c + Vector2(0, g), c + Vector2(0, g + l), col, 2.0)
		draw_line(c + Vector2(-g, 0), c + Vector2(-(g + l), 0), col, 2.0)
		draw_line(c + Vector2(g, 0), c + Vector2(g + l, 0), col, 2.0)

	if hitmarker_alpha > 0.01:
		var hc := Color(1.0, 0.22, 0.18, hitmarker_alpha) if hitmarker_hs else Color(1.0, 0.72, 0.16, hitmarker_alpha)
		for dir in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(c + dir * 5.0, c + dir * 13.0, hc, 2.4)
