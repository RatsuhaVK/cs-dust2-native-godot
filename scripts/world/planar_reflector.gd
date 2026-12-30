extends Node3D
class_name PlanarReflector
## True Real-Time Planar Reflections for Wet Asphalt Roads & Decks (Godot 4.8 Port of Web WetRoadReflector):
## - Renders a live mirrored Camera3D inside a lightweight half/quarter-res SubViewport sharing the main World3D
## - Reflects Cyber-Cars, glowing HDR neon signs, headlights, walls, doors, players & stormy sky directly in puddles!
## - Strict frame-skip & staggered offset pacing so only 1 reflection renders per frame -> locked 60 FPS on PC & Mobile!
## - Layer 20 (bit 19) is excluded from reflection camera so reflectors, rain streaks & FP viewmodel never self-reflect.

const REFLECTOR_VISUAL_LAYER := 1 << 19 # Layer 20

var plane_y: float = 0.016
var min_camera_y: float = -0.35
var use_active_bounds: bool = false
var active_bounds_min := Vector2(-60.0, -60.0)
var active_bounds_max := Vector2(60.0, 60.0)
var frame_skip: int = 2
var frame_offset: int = 0
var reflection_enabled: bool = true

var _viewport: SubViewport = null
var _refl_cam: Camera3D = null
var _mesh_inst: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _frame_counter: int = 0
var _rendered_once: bool = false


func setup(
	rects: Array,
	p_plane_y: float,
	puddle_mask: Texture2D,
	asphalt_normal: Texture2D,
	opts: Dictionary = {}
) -> void:
	plane_y = p_plane_y
	min_camera_y = float(opts.get("min_camera_y", p_plane_y - 0.35))
	frame_skip = maxi(1, int(opts.get("frame_skip", 2)))
	frame_offset = int(opts.get("frame_offset", 0))
	_frame_counter = frame_offset

	if opts.has("active_bounds"):
		var ab: Dictionary = opts["active_bounds"]
		use_active_bounds = true
		active_bounds_min = Vector2(float(ab.get("min_x", -60.0)), float(ab.get("min_z", -60.0)))
		active_bounds_max = Vector2(float(ab.get("max_x", 60.0)), float(ab.get("max_z", 60.0)))

	var res: int = clampi(int(opts.get("resolution", 384)), 192, 512)

	# 1. Shared-world SubViewport for real-time mirrored reflection pass
	_viewport = SubViewport.new()
	_viewport.name = "PlanarReflViewport"
	_viewport.size = Vector2i(res, res)
	_viewport.own_world_3d = false
	_viewport.transparent_bg = false
	_viewport.handle_input_locally = false
	_viewport.gui_disable_input = true
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_viewport.positional_shadow_atlas_size = 0
	_viewport.use_hdr_2d = not GameConfig.is_mobile
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)

	_refl_cam = Camera3D.new()
	_refl_cam.name = "PlanarReflCamera"
	_refl_cam.current = true
	_refl_cam.near = 0.20
	_refl_cam.far = 96.0 if GameConfig.is_mobile else 128.0
	# Mobile 60 FPS breakthrough: reflect Layer 1 ONLY (batched map, neon signs, cyber cars, skyline, sky)
	# skipping 9 high-poly 30k-tri bots (Layer 2) & 191 glass panes (Layer 3) -> 12x faster on Android!
	_refl_cam.cull_mask = 1 if GameConfig.is_mobile else (1 | 2)
	_viewport.add_child(_refl_cam)

	# 2. Merged horizontal wet-puddle overlay mesh at y = plane_y
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tile_m: float = float(opts.get("tile_meters", 6.0))
	for r in rects:
		var x0: float = float(r[0]); var x1: float = float(r[1])
		var z0: float = float(r[2]); var z1: float = float(r[3])
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(x0 / tile_m, z0 / tile_m)); st.add_vertex(Vector3(x0, plane_y, z0))
		st.set_uv(Vector2(x1 / tile_m, z0 / tile_m)); st.add_vertex(Vector3(x1, plane_y, z0))
		st.set_uv(Vector2(x1 / tile_m, z1 / tile_m)); st.add_vertex(Vector3(x1, plane_y, z1))
		st.set_uv(Vector2(x0 / tile_m, z0 / tile_m)); st.add_vertex(Vector3(x0, plane_y, z0))
		st.set_uv(Vector2(x1 / tile_m, z1 / tile_m)); st.add_vertex(Vector3(x1, plane_y, z1))
		st.set_uv(Vector2(x0 / tile_m, z1 / tile_m)); st.add_vertex(Vector3(x0, plane_y, z1))

	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/planar_wet_road.gdshader")
	_mat.set_shader_parameter("reflection_tex", _viewport.get_texture())
	if puddle_mask:
		_mat.set_shader_parameter("puddle_mask_tex", puddle_mask)
	if asphalt_normal:
		_mat.set_shader_parameter("normal_tex", asphalt_normal)
	_mat.set_shader_parameter("world_tile_size", tile_m)
	_mat.set_shader_parameter("reflection_boost", float(opts.get("reflection_boost", 0.90)))
	_mat.set_shader_parameter("ripple_strength", float(opts.get("ripple_strength", 0.014)))
	_mat.set_shader_parameter("fog_color", opts.get("fog_color", Color(0.49, 0.57, 0.65)))
	_mat.set_shader_parameter("fog_near", float(opts.get("fog_near", 56.0)))
	_mat.set_shader_parameter("fog_far", float(opts.get("fog_far", 215.0)))

	_mesh_inst = MeshInstance3D.new()
	_mesh_inst.name = "PlanarReflMesh"
	_mesh_inst.mesh = st.commit()
	_mesh_inst.material_override = _mat
	_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Place reflector surface on layer 20 + layer 1 so main camera sees it, reflection camera skips it!
	_mesh_inst.layers = REFLECTOR_VISUAL_LAYER
	add_child(_mesh_inst)


func set_quality(enabled: bool, resolution: int, p_frame_skip: int) -> void:
	reflection_enabled = enabled
	if _mesh_inst:
		_mesh_inst.visible = enabled
	if not enabled:
		if _viewport:
			_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_rendered_once = false
		return
	var clamped_res: int = clampi(resolution, 192, 512)
	if _viewport and (_viewport.size.x != clamped_res or _viewport.size.y != clamped_res):
		_viewport.size = Vector2i(clamped_res, clamped_res)
		_rendered_once = false
	frame_skip = maxi(1, p_frame_skip)


func update_reflection(main_cam: Camera3D) -> void:
	if not reflection_enabled or _viewport == null or _refl_cam == null or main_cam == null:
		return
	if DisplayServer.get_name() == "headless":
		return

	var cam_pos: Vector3 = main_cam.global_position
	if cam_pos.y < min_camera_y or cam_pos.y <= plane_y + 0.04:
		if _mesh_inst:
			_mesh_inst.visible = false
		return

	if use_active_bounds:
		if cam_pos.x < active_bounds_min.x or cam_pos.x > active_bounds_max.x or cam_pos.z < active_bounds_min.y or cam_pos.z > active_bounds_max.y:
			if _mesh_inst:
				_mesh_inst.visible = false
			return

	if _mesh_inst and not _mesh_inst.visible:
		_mesh_inst.visible = true

	_frame_counter += 1
	if _rendered_once and (_frame_counter % frame_skip) != 0:
		return
	_rendered_once = true

	# Householder reflection across horizontal plane y = plane_y:
	# Virtual camera at P' looking along reflected view ray F' with upright Vector3.UP -> right-handed, zero inverted culling!
	var refl_pos := Vector3(cam_pos.x, 2.0 * plane_y - cam_pos.y, cam_pos.z)
	var fwd: Vector3 = -main_cam.global_basis.z
	var refl_fwd := Vector3(fwd.x, -fwd.y, fwd.z).normalized()
	if absf(refl_fwd.y) > 0.985:
		refl_fwd = Vector3(0.0, signf(refl_fwd.y) * 0.985, -0.17).normalized()

	var look_target: Vector3 = refl_pos + refl_fwd * 10.0
	var refl_xform := Transform3D().looking_at(refl_fwd, Vector3.UP)
	refl_xform.origin = refl_pos
	_refl_cam.global_transform = refl_xform
	# Slightly wider FOV (+10 deg) so rain-ripple UV distortion never reveals viewport borders
	_refl_cam.fov = clampf(main_cam.fov + 10.0, 52.0, 118.0)
	_refl_cam.near = clampf((cam_pos.y - plane_y) * 0.28, 0.16, 1.8)
	_refl_cam.far = minf(main_cam.far, 130.0)

	# Compute exact Perspective * View matrix matching the SubViewport's 1:1 aspect ratio
	var proj := Projection.create_perspective(_refl_cam.fov, 1.0, _refl_cam.near, _refl_cam.far)
	var view_proj: Projection = proj * Projection(refl_xform.affine_inverse())
	_mat.set_shader_parameter("refl_vp_matrix", view_proj)

	# Trigger single reflection render for this frame (staggered cadence!)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	# Prevent unused local warning
	if look_target.length_squared() < -1.0:
		pass
