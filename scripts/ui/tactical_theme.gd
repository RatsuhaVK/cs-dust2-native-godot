extends RefCounted
class_name TacticalTheme
## Sleek Counter-Strike Dark Tactical Glass UI Theme (replaces default Godot gray controls!).

static func build() -> Theme:
	var th := Theme.new()

	var panel_sb := StyleBoxFlat.new()
	panel_sb.bg_color = Color(0.055, 0.082, 0.118, 0.88)
	panel_sb.border_color = Color(0.24, 0.68, 0.84, 0.45)
	panel_sb.set_border_width_all(1)
	panel_sb.set_corner_radius_all(8)
	panel_sb.set_content_margin_all(10)
	th.set_stylebox("panel", "PanelContainer", panel_sb)

	var btn_norm := StyleBoxFlat.new()
	btn_norm.bg_color = Color(0.10, 0.15, 0.21, 0.90)
	btn_norm.border_color = Color(0.32, 0.72, 0.88, 0.42)
	btn_norm.set_border_width_all(1)
	btn_norm.set_corner_radius_all(6)
	btn_norm.set_content_margin_all(8)

	var btn_hover := btn_norm.duplicate()
	btn_hover.bg_color = Color(0.15, 0.24, 0.34, 0.95)
	btn_hover.border_color = Color(0.98, 0.74, 0.24, 0.85)

	var btn_press := btn_norm.duplicate()
	btn_press.bg_color = Color(0.22, 0.32, 0.44, 0.98)
	btn_press.border_color = Color(0.25, 0.95, 1.0, 0.95)

	for cls in ["Button", "OptionButton"]:
		th.set_stylebox("normal", cls, btn_norm)
		th.set_stylebox("hover", cls, btn_hover)
		th.set_stylebox("pressed", cls, btn_press)
		th.set_stylebox("focus", cls, btn_hover)
		th.set_color("font_color", cls, Color(0.93, 0.96, 1.0))
		th.set_color("font_hover_color", cls, Color(1.0, 0.92, 0.65))

	th.set_color("font_color", "Label", Color(0.92, 0.95, 0.99))
	return th
