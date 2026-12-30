extends Node3D
class_name AutoSlidingDoor
## Exact 1:1 Native Godot 4 Port of Web Futuristic Dual-Sensor Sliding Doors (map-dust2.js):
## - Fixed Neo-Brutalist Titanium Portal Frame (side jambs w/ colliders, 6 clamps, 45° gussets, header, threshold)
## - Dual-Sided Overhead Sensor Pods + Floor Proximity Sensor Bars + Expanding Scan Pulse Planes
## - Interlocking Chevron Armored Titanium Leaves (door_albedo.png) w/ Hex Lock Housing & 4 Vertical Amber->Cyan LED Bars
## - Twin Laser Unlock Scan Beams, Scrolling Holographic Energy Curtain (holo_curtain.png) & Inner Jamb Holograms
## - Exact web proximity cone (7.6m open / 8.6m close, 0.85s hold, vertical height filter, 0.58s/0.76s cubic easing)

const DOOR_OPEN_RADIUS: float = 7.6
const DOOR_CLOSE_RADIUS: float = 8.6
const DOOR_HOLD_SEC: float = 0.85
const COLOR_STANDBY_AMBER := Color(1.0, 0.612, 0.165) # #ff9c2a
const COLOR_ACTIVE_CYAN := Color(0.0, 0.941, 1.0)     # #00f0ff

var door_id: String = "door"
var opening_width: float = 6.0
var opening_height: float = 3.45
var wall_depth: float = 1.4
var clear_width: float = 5.04
var clear_height: float = 3.11
var leaf_w: float = 2.56
var leaf_h: float = 3.15
var leaf_t: float = 0.30
var max_slide: float = 2.48
var floor_y: float = 0.0

var open_progress: float = 0.0
var target_open: float = 0.0
var hold_timer: float = 0.0
var light_mix: float = 0.0
var scan_timer: float = 0.0
var is_triggered: bool = false
var _was_moving_open: bool = false
var _was_moving_close: bool = false
var _time_sec: float = 0.0

var _left_leaf: StaticBody3D = null
var _right_leaf: StaticBody3D = null
var _left_base_x: float = -1.26
var _right_base_x: float = 1.26

var _led_mat: StandardMaterial3D = null
var _led_glow_mat: StandardMaterial3D = null
var _holo_curtain_mat: StandardMaterial3D = null
var _jamb_holo_mat: StandardMaterial3D = null
var _scan_beam_mat: StandardMaterial3D = null
var _floor_pulse_mat: StandardMaterial3D = null

var _holo_curtain: MeshInstance3D = null
var _scan_beam_up: MeshInstance3D = null
var _scan_beam_down: MeshInstance3D = null
var _jamb_holos: Array[MeshInstance3D] = []
var _floor_pulses: Array[Dictionary] = []


func setup(p_id: String, p_opening_w: float, p_opening_h: float, p_wall_d: float, p_floor_y: float, door_mat: Material, frame_mat: Material, dark_trim_mat: Material, holo_tex: Texture2D) -> void:
	door_id = p_id
	opening_width = p_opening_w
	opening_height = p_opening_h
	wall_depth = p_wall_d
	floor_y = p_floor_y

	var jamb_w: float = 0.48
	var header_h: float = 0.34
	var frame_depth: float = wall_depth + 0.16
	clear_width = opening_width - jamb_w * 2.0
	clear_height = opening_height - header_h
	leaf_w = clear_width * 0.5 + 0.04
	leaf_h = clear_height + 0.04
	leaf_t = 0.30
	max_slide = clear_width * 0.5 - 0.04

	# Per-door dynamic LED, scan beam & hologram materials (Amber standby -> Neon Cyan active)
	_led_mat = StandardMaterial3D.new()
	_led_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_led_mat.albedo_color = COLOR_STANDBY_AMBER * 1.9

	_led_glow_mat = StandardMaterial3D.new()
	_led_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_led_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_led_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_led_glow_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_led_glow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_led_glow_mat.albedo_color = Color(COLOR_STANDBY_AMBER.r, COLOR_STANDBY_AMBER.g, COLOR_STANDBY_AMBER.b, 0.28)

	_holo_curtain_mat = StandardMaterial3D.new()
	_holo_curtain_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_holo_curtain_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_holo_curtain_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_holo_curtain_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_holo_curtain_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_holo_curtain_mat.albedo_color = Color(0.0, 0.94, 1.0, 0.0)
	if holo_tex:
		_holo_curtain_mat.albedo_texture = holo_tex

	_jamb_holo_mat = _holo_curtain_mat.duplicate()

	_scan_beam_mat = StandardMaterial3D.new()
	_scan_beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_scan_beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_scan_beam_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_scan_beam_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_scan_beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_scan_beam_mat.albedo_color = Color(0.643, 0.984, 1.0, 0.0)

	_floor_pulse_mat = StandardMaterial3D.new()
	_floor_pulse_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_floor_pulse_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_floor_pulse_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_floor_pulse_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_floor_pulse_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_floor_pulse_mat.albedo_color = Color(0.0, 0.94, 1.0, 0.0)

	# 1. Fixed Neo-Brutalist Titanium Portal Frame (Jambs w/ colliders, Clamps, Corner Gussets, Header, Threshold)
	var frame_body := StaticBody3D.new()
	frame_body.name = "PortalFrame"
	add_child(frame_body)

	for side in [-1.0, 1.0]:
		var jx: float = side * (opening_width * 0.5 - jamb_w * 0.5)
		_add_box_mesh(frame_body, Vector3(jamb_w, opening_height, frame_depth), Vector3(jx, opening_height * 0.5, 0.0), frame_mat, true)
		var jcol := CollisionShape3D.new()
		var jshape := BoxShape3D.new()
		jshape.size = Vector3(jamb_w, opening_height, frame_depth)
		jcol.shape = jshape
		jcol.position = Vector3(jx, opening_height * 0.5, 0.0)
		frame_body.add_child(jcol)

		# Industrial wall-anchor clamps wrapping the archway
		for cy in [0.58, opening_height * 0.5, opening_height - 0.56]:
			_add_box_mesh(frame_body, Vector3(0.32, 0.24, frame_depth + 0.08), Vector3(side * (opening_width * 0.5 + 0.04), cy, 0.0), dark_trim_mat, false)

		# Upper 45-degree armored corner gussets
		var gusset := _add_box_mesh(frame_body, Vector3(0.42, 0.42, frame_depth - 0.04), Vector3(side * (clear_width * 0.5 - 0.08), clear_height - 0.08, 0.0), dark_trim_mat, false)
		gusset.rotation.z = PI * 0.25

	# Top Titanium Header Beam + Floor Threshold Track Plate
	_add_box_mesh(frame_body, Vector3(opening_width + 0.24, header_h, frame_depth + 0.06), Vector3(0.0, opening_height - header_h * 0.5, 0.0), frame_mat, true)
	_add_box_mesh(frame_body, Vector3(clear_width + 0.2, 0.026, 0.48), Vector3(0.0, 0.013, 0.0), dark_trim_mat, false)

	# 2. Dual-Sided Overhead & Floor Proximity Sensors (BOTH +Z and -Z faces!)
	var sensor_dist: float = wall_depth * 0.5 + 0.68
	var sensor_span: float = clear_width * 0.74
	for face_dir in [-1.0, 1.0]:
		var pod_z: float = face_dir * (frame_depth * 0.5 + 0.055)
		_add_box_mesh(self, Vector3(2.2, 0.22, 0.10), Vector3(0.0, opening_height - header_h * 0.5, pod_z), dark_trim_mat, false)
		_add_box_mesh(self, Vector3(1.82, 0.078, 0.03), Vector3(0.0, opening_height - header_h * 0.5, pod_z + face_dir * 0.048), _led_mat, false)

		var top_halo := _add_quad_mesh(self, Vector2(2.25, 0.32), Vector3(0.0, opening_height - header_h * 0.5, pod_z + face_dir * 0.068), _led_glow_mat)
		if face_dir < 0.0:
			top_halo.rotation.y = PI

		# Floor proximity sensor bar (bezel + glowing LED strip)
		var strip_z: float = face_dir * sensor_dist
		_add_box_mesh(self, Vector3(sensor_span + 0.02, 0.022, 0.18), Vector3(0.0, 0.011, strip_z), dark_trim_mat, false)
		_add_box_mesh(self, Vector3(sensor_span, 0.028, 0.072), Vector3(0.0, 0.015, strip_z), _led_mat, false)

		# Expanding floor proximity scan pulse plane
		var pulse_plane := _add_quad_mesh(self, Vector2(sensor_span * 1.05, 0.40), Vector3(0.0, 0.032, strip_z), _floor_pulse_mat)
		pulse_plane.rotation.x = -PI * 0.5
		pulse_plane.visible = false
		_floor_pulses.append({"mesh": pulse_plane, "base_z": strip_z, "face_dir": face_dir})

	# 3. Sliding Interlocking Chevron Armored Leaves (Left & Right)
	_left_base_x = -(clear_width * 0.25)
	_right_base_x = clear_width * 0.25
	_left_leaf = _create_leaf(-1.0, door_mat, frame_mat, dark_trim_mat)
	_left_leaf.position = Vector3(_left_base_x, 0.0, 0.0)
	add_child(_left_leaf)

	_right_leaf = _create_leaf(1.0, door_mat, frame_mat, dark_trim_mat)
	_right_leaf.position = Vector3(_right_base_x, 0.0, 0.0)
	add_child(_right_leaf)

	# 4. Futuristic Holographic Energy Curtain, Twin Laser Unlock Scan Beams & Inner Jamb Holograms
	_holo_curtain = _add_quad_mesh(self, Vector2(clear_width, clear_height), Vector3(0.0, clear_height * 0.5, 0.0), _holo_curtain_mat)
	_holo_curtain.visible = false

	_scan_beam_up = _add_box_mesh(self, Vector3(1.4, 0.058, leaf_t + 0.20), Vector3(0.0, clear_height * 0.5, 0.0), _scan_beam_mat, false)
	_scan_beam_up.visible = false
	_scan_beam_down = _add_box_mesh(self, Vector3(1.4, 0.058, leaf_t + 0.20), Vector3(0.0, clear_height * 0.5, 0.0), _scan_beam_mat, false)
	_scan_beam_down.visible = false

	for side in [-1.0, 1.0]:
		var jh := _add_quad_mesh(self, Vector2(0.40, clear_height * 0.86), Vector3(side * (clear_width * 0.5 - 0.20), clear_height * 0.5, 0.0), _jamb_holo_mat)
		jh.visible = false
		_jamb_holos.append(jh)


func _create_leaf(side: float, door_mat: Material, frame_mat: Material, dark_trim_mat: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "LeftLeaf" if side < 0.0 else "RightLeaf"

	# Main armored titanium WAD slab (door_albedo.png)
	_add_box_mesh(body, Vector3(leaf_w, leaf_h, leaf_t), Vector3(side * 0.02, leaf_h * 0.5, 0.0), door_mat, true)

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(leaf_w, leaf_h, leaf_t)
	col.shape = shape
	col.position = Vector3(side * 0.02, leaf_h * 0.5, 0.0)
	body.add_child(col)

	# Inner vertical leading-edge dark titanium seal bar + glowing seam edge LED strip
	var seam_x: float = -side * (clear_width * 0.25)
	_add_box_mesh(body, Vector3(0.11, leaf_h - 0.04, leaf_t + 0.03), Vector3(seam_x + side * 0.055, leaf_h * 0.5, 0.0), dark_trim_mat, false)
	_add_box_mesh(body, Vector3(0.028, leaf_h * 0.84, 0.15), Vector3(seam_x + side * 0.005, leaf_h * 0.5, 0.0), _led_mat, false)

	# Sculpted Interlocking Chevron / Hexagon Lock Housing & 4 Vertical Glowing LED Lock Bars on BOTH faces
	var lock_y: float = leaf_h * 0.5
	for face_dir in [-1.0, 1.0]:
		var fz: float = face_dir * (leaf_t * 0.5 + 0.028)
		_add_box_mesh(body, Vector3(0.42, 0.78, 0.055), Vector3(seam_x + side * 0.22, lock_y, fz), dark_trim_mat, false)

		if side > 0.0:
			var tongue := _add_box_mesh(body, Vector3(0.24, 0.44, 0.07), Vector3(seam_x + 0.02, lock_y, fz + face_dir * 0.008), frame_mat, false)
			tongue.rotation.z = PI * 0.25
		else:
			for dy in [-0.34, 0.34]:
				_add_box_mesh(body, Vector3(0.28, 0.14, 0.068), Vector3(seam_x - 0.14, lock_y + dy, fz + face_dir * 0.006), frame_mat, false)

		for bar_y in [lock_y + 0.78, lock_y - 0.78]:
			_add_box_mesh(body, Vector3(0.055, 0.54, 0.026), Vector3(seam_x + side * 0.13, bar_y, fz + face_dir * 0.022), _led_mat, false)
			var v_halo := _add_quad_mesh(body, Vector2(0.24, 0.70), Vector3(seam_x + side * 0.13, bar_y, fz + face_dir * 0.036), _led_glow_mat)
			if face_dir < 0.0:
				v_halo.rotation.y = PI

	return body


func _add_box_mesh(parent: Node3D, sz: Vector3, pos: Vector3, mat: Material, cast_sh: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	if not cast_sh:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _add_quad_mesh(parent: Node3D, sz: Vector2, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = sz
	mi.mesh = qm
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func reset_door() -> void:
	open_progress = 0.0
	target_open = 0.0
	hold_timer = 0.0
	light_mix = 0.0
	scan_timer = 0.0
	is_triggered = false
	_was_moving_open = false
	_was_moving_close = false
	if _led_mat:
		_led_mat.albedo_color = COLOR_STANDBY_AMBER * 1.9
	if _led_glow_mat:
		_led_glow_mat.albedo_color = Color(COLOR_STANDBY_AMBER.r, COLOR_STANDBY_AMBER.g, COLOR_STANDBY_AMBER.b, 0.28)
	if _holo_curtain: _holo_curtain.visible = false
	if _scan_beam_up: _scan_beam_up.visible = false
	if _scan_beam_down: _scan_beam_down.visible = false
	for jh in _jamb_holos: jh.visible = false
	for fp in _floor_pulses: (fp["mesh"] as Node3D).visible = false
	_apply_leaf_slide(0.0)


func _ease_out_cubic(t: float) -> float:
	var c := clampf(t, 0.0, 1.0)
	return 1.0 - pow(1.0 - c, 3.0)


func _ease_in_out_cubic(t: float) -> float:
	var c := clampf(t, 0.0, 1.0)
	return (4.0 * c * c * c) if c < 0.5 else (1.0 - pow(-2.0 * c + 2.0, 3.0) * 0.5)


func _apply_leaf_slide(eased: float) -> void:
	var slide: float = eased * max_slide
	if _left_leaf:
		_left_leaf.position.x = _left_base_x - slide
	if _right_leaf:
		_right_leaf.position.x = _right_base_x + slide


func _physics_process(delta: float) -> void:
	_time_sec += delta
	var radius_threshold: float = DOOR_CLOSE_RADIUS if is_triggered else DOOR_OPEN_RADIUS
	var max_lateral: float = opening_width * 0.5 + 2.4
	var detected: bool = false

	for node in get_tree().get_nodes_in_group("combatants"):
		if not (node is Node3D) or not bool(node.get("alive")):
			continue
		var n3d: Node3D = node as Node3D
		# Exact vertical floor check so elevated Catwalk / Skybridge players don't trigger ground-level doors
		var rel_y: float = n3d.global_position.y - floor_y
		if rel_y > 2.15 or rel_y < -1.85:
			continue
		# Transform into exact door-local coordinates (handles rot_y = 0 and rot_y = PI/2 identically!)
		var loc: Vector3 = to_local(n3d.global_position)
		var local_along: float = loc.x
		var local_perp: float = loc.z

		# Anti-pinch safety directly inside threshold
		if absf(local_perp) < 1.45 and absf(local_along) < clear_width * 0.5 + 0.5:
			detected = true
			break
		# Symmetric dual-sided proximity sensor cone from EITHER side of the doorway
		var dist_2d: float = Vector2(local_along, local_perp).length()
		if dist_2d <= radius_threshold and absf(local_along) <= max_lateral:
			detected = true
			break

	if detected:
		if not is_triggered:
			is_triggered = true
			if open_progress < 0.85:
				scan_timer = 0.34
		hold_timer = DOOR_HOLD_SEC
		target_open = 1.0
	else:
		if hold_timer > 0.0:
			hold_timer = maxf(0.0, hold_timer - delta)
			target_open = 1.0
		else:
			is_triggered = false
			target_open = 0.0

	# Spatial 3D sci-fi door sound once per opening / closing transition
	if target_open > 0.5 and open_progress < 0.96 and not _was_moving_open:
		_was_moving_open = true
		_was_moving_close = false
		AudioManager.play_door(true, global_position + Vector3(0.0, 1.6, 0.0))
	elif target_open < 0.5 and open_progress > 0.04 and not _was_moving_close:
		_was_moving_close = true
		_was_moving_open = false
		AudioManager.play_door(false, global_position + Vector3(0.0, 1.6, 0.0))

	if open_progress >= 0.999: _was_moving_open = false
	if open_progress <= 0.001: _was_moving_close = false

	# Exact web sliding kinematics (~0.58s brisk open, ~0.76s smooth seal close)
	var prev_prog: float = open_progress
	if open_progress < target_open:
		open_progress = minf(1.0, open_progress + delta / 0.58)
	elif open_progress > target_open:
		open_progress = maxf(0.0, open_progress - delta / 0.76)

	var eased: float = _ease_out_cubic(open_progress) if target_open > 0.5 else _ease_in_out_cubic(open_progress)
	if absf(open_progress - prev_prog) > 1e-5:
		_apply_leaf_slide(eased)

	# Smooth Standby Amber -> Active Neon Cyan LED color & glow transition
	var desired_light: float = 1.0 if (target_open > 0.5 or open_progress > 0.12) else 0.0
	light_mix += (desired_light - light_mix) * minf(1.0, delta * 9.5)
	var cur_col: Color = COLOR_STANDBY_AMBER.lerp(COLOR_ACTIVE_CYAN, light_mix)
	if _led_mat:
		_led_mat.albedo_color = cur_col * 1.9
	if _led_glow_mat:
		var idle_pulse: float = 0.24 + 0.07 * sin(_time_sec * 3.4 + global_position.x)
		_led_glow_mat.albedo_color = Color(cur_col.r, cur_col.g, cur_col.b, idle_pulse + light_mix * 0.24)

	# Effect 1: Twin Laser Unlock Scan Beams & Dual-Sided Floor Sensor Ripple
	if scan_timer > 0.0:
		scan_timer = maxf(0.0, scan_timer - delta)
		var scan_norm: float = 1.0 - scan_timer / 0.34
		var fade: float = sin(scan_norm * PI)
		var mid_y: float = clear_height * 0.5
		var spread_y: float = scan_norm * (clear_height * 0.48)
		_scan_beam_up.visible = true
		_scan_beam_down.visible = true
		_scan_beam_up.position.y = mid_y + spread_y
		_scan_beam_down.position.y = mid_y - spread_y
		_scan_beam_mat.albedo_color.a = 0.88 * fade
		_floor_pulse_mat.albedo_color.a = 0.68 * (1.0 - scan_norm)
		for fp in _floor_pulses:
			var m: MeshInstance3D = fp["mesh"]
			m.visible = true
			m.position.z = float(fp["base_z"]) + float(fp["face_dir"]) * scan_norm * 0.95
			m.scale = Vector3(1.0 + scan_norm * 0.18, 1.0 + scan_norm * 2.4, 1.0)
	else:
		if _scan_beam_up and _scan_beam_up.visible:
			_scan_beam_up.visible = false
			_scan_beam_down.visible = false
			for fp in _floor_pulses:
				(fp["mesh"] as MeshInstance3D).visible = false

	# Effect 2: Scrolling Holographic Energy Curtain dissolving as leaves part
	if eased > 0.008 and eased < 0.97:
		_holo_curtain.visible = true
		_holo_curtain_mat.uv1_offset.y = fmod(_time_sec * 0.85, 1.0)
		var curtain_alpha: float = sin(eased * PI) * (1.0 - eased * 0.42) * 0.58
		_holo_curtain_mat.albedo_color.a = maxf(0.0, curtain_alpha)
	elif _holo_curtain and _holo_curtain.visible:
		_holo_curtain.visible = false

	# Effect 3: Translucent Neon Cyan Inner Jamb Holograms while passage is open
	if eased > 0.25:
		var holo_alpha: float = ((eased - 0.25) / 0.75) * (0.36 + 0.08 * sin(_time_sec * 5.2))
		_jamb_holo_mat.albedo_color.a = holo_alpha
		_jamb_holo_mat.uv1_offset.y = fmod(_time_sec * 0.45, 1.0)
		for jh in _jamb_holos: jh.visible = true
	else:
		for jh in _jamb_holos:
			if jh.visible: jh.visible = false
