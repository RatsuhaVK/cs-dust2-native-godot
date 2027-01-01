extends Node3D
class_name Dust2World
## Exact 1:1 Native Godot 4 Port of Rainy Overcast Daylight de_dust2 (matching web map-dust2.js & map-fx.js):
## - 39 pixel-identical PBR textures extracted directly from the web Canvas2D engine (Albedo + Normal + Roughness)
## - Exact Storm Sky Dome Shader (brooding slate clouds, silver ridges, warm sun break, lightning backlighting)
## - Static Geometry Batching (merges 425+ solids, 14 ramps, 18 skyscrapers & lamp poles into ~18 GPU draw calls!)
## - 191 independent single-sheet rain-streaked shatterable glass panes + 3 automatic titanium blast doors
## - 20 exact street graffiti murals, 2 Bombsite A/B decals, 9 crisp HDR neon sign canvases, 2 Cyber-Cars
## - 14 volumetric rain-lit streetlamps, forked 3D sky lightning, razor-thin vertical rain streaks & locked Mobile 60 FPS!

var map_data: Dictionary = {}
var spawns: Dictionary = {"CT": [], "T": []}
var bombsites: Dictionary = {}
var radar_walls: Array = []
var waypoints: Array = []
var bot_difficulties: Array = []
var glass_panes: Array[ShatterGlassPane] = []
var doors: Array[AutoSlidingDoor] = []
var reflectors: Array[PlanarReflector] = []
var holograms: Array[Node3D] = []
var placement_warnings: Array[String] = []

var world_env: WorldEnvironment = null
var sun_light: DirectionalLight3D = null
var rain_particles: GPUParticles3D = null
var color_lut_3d: ImageTexture3D = null
var _sky_mat: ShaderMaterial = null
var _lightning_bolt: MeshInstance3D = null
var _shared_glass_mat: StandardMaterial3D = null
var _lightning_timer: float = 4.2
var _lightning_flash: float = 0.0
var _base_sun_energy: float = 1.55


func build_from_json(json_path: String = "res://data/dust2_map.json") -> void:
	var raw := FileAccess.get_file_as_string(json_path)
	if raw.is_empty():
		push_error("Dust2World: missing %s" % json_path)
		return
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return
	map_data = parsed
	spawns = parsed.get("spawns", {"CT": [], "T": []})
	bombsites = parsed.get("bombsites", {})
	radar_walls = parsed.get("radar_walls", [])
	waypoints = parsed.get("waypoints", [])
	bot_difficulties = parsed.get("bot_difficulties", [])

	_setup_environment_and_sky()
	var mats := _create_pbr_materials()
	_build_solids_batched(parsed.get("solids", []), mats)
	_build_ramps(parsed.get("ramps", []), mats)
	_build_glass_panes(parsed.get("glass_panes", []), mats["glass"])
	_build_doors(parsed.get("doors", []), mats)
	_build_cyber_cars(parsed.get("cyber_cars", []), mats)
	_build_murals(parsed.get("murals", []))
	_build_floor_decals(parsed.get("floor_decals", []))
	_build_neon_signs(parsed.get("neon_signs", []), mats["doorDarkTrim"])
	_build_holograms(parsed.get("holograms", []))
	_build_street_lamps(parsed.get("street_lamps", []), mats["trim"], mats["doorDarkTrim"])
	_build_planar_reflectors()
	_build_skyline(mats["tower"], mats["neonCyan"], mats["neonMagenta"])
	_build_lightning_bolt()
	_build_rain_system()
	validate_obstacle_placement(parsed.get("solids", []), parsed.get("ramps", []))

	GameConfig.bind_scene_rendering(world_env, sun_light, reflectors)


func _load_tex(tex_name: String) -> Texture2D:
	var p := "res://assets/textures/%s" % tex_name
	if ResourceLoader.exists(p):
		var res := ResourceLoader.load(p)
		if res is Texture2D:
			return res
	return null


func _make_pbr(albedo_file: String, normal_file: String = "", rough_file: String = "", rough: float = 0.80, metal: float = 0.14, normal_scale: float = 1.0, triplanar_scale: Vector3 = Vector3.ZERO) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.roughness = rough
	m.metallic = metal
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var a_tex := _load_tex(albedo_file)
	if a_tex != null:
		m.albedo_texture = a_tex
	if not normal_file.is_empty():
		var n_tex := _load_tex(normal_file)
		if n_tex != null:
			m.normal_enabled = true
			m.normal_texture = n_tex
			m.normal_scale = normal_scale
	if not rough_file.is_empty():
		var r_tex := _load_tex(rough_file)
		if r_tex != null:
			m.roughness_texture = r_tex
			m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	if triplanar_scale != Vector3.ZERO:
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = triplanar_scale
	return m


func _make_neon(col: Color, energy: float = 2.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col * energy
	return m


func _make_glow_halo(col: Color, size: float, energy: float = 1.65) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(size, size)
	mi.mesh = qm
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.no_depth_test = false
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.albedo_color = Color(col.r * energy, col.g * energy, col.b * energy, col.a)
	var htex := _load_tex("glow_halo.png")
	if htex:
		mat.albedo_texture = htex
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Builds a genuine 16x16x16 Cinema Split-Toning 3D Color Grading LUT matching web game.js:
## - Filmic S-curve contrast
## - Dark cold cyan-slate shadows (keeps corners legible without black crush)
## - Warm golden-amber cinema highlights on headlights, lamps & sky breaks
## - Crisp film vibrance (zero runtime shader cost on PC Forward+ & Android Vulkan Mobile!)
func _create_cinematic_color_lut() -> ImageTexture3D:
	const N := 16
	var slices: Array[Image] = []
	slices.resize(N)
	var inv_n: float = 1.0 / float(N - 1)
	for b_idx in N:
		var img := Image.create(N, N, false, Image.FORMAT_RGB8)
		var b_in: float = float(b_idx) * inv_n
		for g_idx in N:
			var g_in: float = float(g_idx) * inv_n
			for r_idx in N:
				var r_in: float = float(r_idx) * inv_n
				# 1. Filmic S-curve contrast
				var sr: float = r_in * r_in * (3.0 - 2.0 * r_in)
				var sg: float = g_in * g_in * (3.0 - 2.0 * g_in)
				var sb: float = b_in * b_in * (3.0 - 2.0 * b_in)
				var r: float = lerpf(r_in, sr, 0.24)
				var g: float = lerpf(g_in, sg, 0.24)
				var b: float = lerpf(b_in, sb, 0.24)

				# 2. Luminance-weighted Split-Toning (dark cold slate-blue shadows + warm amber highlights)
				var luma: float = r * 0.2126 + g * 0.7152 + b * 0.0722
				var shadow_w: float = clampf((0.48 - luma) / 0.44, 0.0, 1.0)
				shadow_w = shadow_w * shadow_w * (3.0 - 2.0 * shadow_w)
				var high_w: float = clampf((luma - 0.50) / 0.48, 0.0, 1.0)
				high_w = high_w * high_w * (3.0 - 2.0 * high_w)

				# Cold slate-blue shadows
				r = lerpf(r, r * 0.87, shadow_w * 0.56) + 0.002 * shadow_w
				g = lerpf(g, g * 0.95, shadow_w * 0.56) + 0.006 * shadow_w
				b = lerpf(b, b * 1.11, shadow_w * 0.56) + 0.016 * shadow_w

				# Warm golden cinema highlights
				r = lerpf(r, r * 1.09, high_w * 0.48)
				g = lerpf(g, g * 1.02, high_w * 0.48)
				b = lerpf(b, b * 0.91, high_w * 0.48)

				# 3. Controlled cinema vibrance
				var l2: float = r * 0.2126 + g * 0.7152 + b * 0.0722
				r = clampf(lerpf(l2, r, 1.10), 0.0, 1.0)
				g = clampf(lerpf(l2, g, 1.10), 0.0, 1.0)
				b = clampf(lerpf(l2, b, 1.10), 0.0, 1.0)
				img.set_pixel(r_idx, g_idx, Color(r, g, b))
		slices[b_idx] = img

	var lut := ImageTexture3D.new()
	lut.create(Image.FORMAT_RGB8, N, N, N, false, slices)
	return lut


func _setup_environment_and_sky() -> void:
	world_env = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY

	var sky := Sky.new()
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	_sky_mat = ShaderMaterial.new()
	_sky_mat.shader = load("res://shaders/storm_sky.gdshader")
	_sky_mat.set_shader_parameter("lightning_flash", 0.0)
	_sky_mat.set_shader_parameter("lightning_dir", Vector3(0.4, 0.5, -0.75).normalized())
	sky.sky_material = _sky_mat
	env.sky = sky

	# Moody overcast rainy daylight ACES Filmic tonemapping, Cinema 3D LUT & crisp controlled Bloom (matching web Photo 3!)
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.00
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.80

	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = Color(0.18, 0.24, 0.31)
	env.fog_depth_begin = 60.0
	env.fog_depth_end = 225.0
	env.fog_depth_curve = 1.0

	env.volumetric_fog_enabled = not GameConfig.is_mobile
	env.volumetric_fog_density = 0.007
	env.volumetric_fog_albedo = Color(0.32, 0.42, 0.54)

	# Controlled crisp optical Bloom ONLY on HDR neon signs, car headlights & streetlamp bulbs (never washes out walls/cones!)
	env.glow_enabled = true
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.glow_bloom = 0.12
	env.glow_intensity = 0.44
	env.glow_hdr_threshold = 1.22
	env.glow_hdr_scale = 1.45
	env.set_glow_level(0, 0.0)
	env.set_glow_level(1, 0.15)
	env.set_glow_level(2, 0.72)
	env.set_glow_level(3, 0.85)
	env.set_glow_level(4, 0.45)
	env.set_glow_level(5, 0.18)
	env.set_glow_level(6, 0.0)

	env.ssr_enabled = not GameConfig.is_mobile
	env.ssr_max_steps = 40
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 1.6

	# Cinema Color Grading: dark cold slate shadows + warm golden highlights + film contrast via 3D LUT!
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 1.04
	color_lut_3d = _create_cinematic_color_lut()
	env.adjustment_color_correction = color_lut_3d

	world_env.environment = env
	add_child(world_env)

	sun_light = DirectionalLight3D.new()
	sun_light.light_color = Color(1.0, 0.94, 0.85)
	_base_sun_energy = 1.05
	sun_light.light_energy = _base_sun_energy
	sun_light.shadow_enabled = true
	if GameConfig.is_mobile:
		sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun_light.directional_shadow_max_distance = 46.0
	else:
		sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun_light.directional_shadow_max_distance = 110.0
	sun_light.directional_shadow_blend_splits = true
	sun_light.directional_shadow_pancake_size = 22.0
	sun_light.shadow_bias = 0.06
	sun_light.shadow_normal_bias = 1.8
	sun_light.shadow_blur = 1.0
	sun_light.rotation_degrees = Vector3(-56.0, 39.0, 0.0)
	add_child(sun_light)

	var probe := ReflectionProbe.new()
	probe.size = Vector3(145.0, 48.0, 145.0)
	probe.position = Vector3(0.0, 14.0, 0.0)
	probe.interior = false
	probe.box_projection = false
	probe.enable_shadows = false
	probe.blend_distance = 8.0
	probe.intensity = 0.45
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	add_child(probe)


func _create_pbr_materials() -> Dictionary:
	# 0. Exact 1:1 Web PBR Cracked Wet Asphalt (512x512 albedo + normal + roughness + puddle/crack mask at 6.0m scale)
	var asphalt := ShaderMaterial.new()
	asphalt.shader = load("res://shaders/wet_cracked_asphalt.gdshader")
	var a_alb := _load_tex("asphalt_albedo.png")
	var a_nrm := _load_tex("asphalt_normal.png")
	var a_rgh := _load_tex("asphalt_roughness.png")
	var a_msk := _load_tex("asphalt_mask.png")
	if a_alb: asphalt.set_shader_parameter("albedo_tex", a_alb)
	if a_nrm: asphalt.set_shader_parameter("normal_tex", a_nrm)
	if a_rgh: asphalt.set_shader_parameter("roughness_tex", a_rgh)
	if a_msk: asphalt.set_shader_parameter("mask_tex", a_msk)
	asphalt.set_shader_parameter("world_tile_size", 6.0)
	asphalt.set_shader_parameter("rain_ripple_strength", 0.018 if GameConfig.is_mobile else 0.032)

	# 1. Exact 1:1 Web Neo-Brutalist Rain-Dampened Concrete Walls & Decks
	var wall := _make_pbr("wall_albedo.png", "wall_normal.png", "wall_roughness.png", 0.82, 0.14, 0.85, Vector3(0.25, 0.25, 0.25))
	var wall_graphic := _make_pbr("wall_graphic_albedo.png", "wall_normal.png", "wall_roughness.png", 0.72, 0.18, 0.65, Vector3(1.0 / 7.5, 1.0 / 4.2, 1.0 / 7.5))
	var tunnel := _make_pbr("tunnel_albedo.png", "tunnel_normal.png", "", 0.76, 0.16, 0.90, Vector3(1.0 / 4.5, 0.25, 1.0 / 4.5))
	var tile := _make_pbr("deck_albedo.png", "deck_normal.png", "deck_roughness.png", 0.85, 0.22, 0.95, Vector3(1.0 / 4.5, 1.0 / 4.5, 1.0 / 4.5))

	# 2. Exact 1:1 Web Crates, ISO Containers, Blast Doors & Skyscrapers
	var crate := _make_pbr("crate_wood_albedo.png", "crate_wood_normal.png", "", 0.72, 0.08, 0.85)
	var metal_crate := _make_pbr("crate_metal_albedo.png", "crate_metal_normal.png", "titanium_scratched_roughness.png", 0.50, 0.54, 1.05)
	var container := _make_pbr("container_albedo.png", "container_normal.png", "titanium_scratched_roughness.png", 0.46, 0.58, 1.15)
	var door := _make_pbr("door_albedo.png", "titanium_scratched_normal.png", "titanium_scratched_roughness.png", 0.40, 0.66, 0.55)
	var door_frame := _make_pbr("door_frame_albedo.png", "titanium_scratched_normal.png", "titanium_scratched_roughness.png", 0.42, 0.70, 0.65)

	var tower := _make_pbr("skyscraper_facade.png", "", "", 0.55, 0.25)
	tower.uv1_scale = Vector3(1.0, 2.0, 1.0)

	# 3. High-Detail PBR 2x2 Twill Carbon Fiber Weave + Micro-Scratches (Cyber-Car hood/roof/spoiler/chassis & tactical trim!)
	var carbon := _make_pbr("carbon_albedo.png", "carbon_normal.png", "carbon_roughness.png", 0.30, 0.42, 1.15, Vector3(0.85, 0.85, 0.85))
	carbon.clearcoat_enabled = true
	carbon.clearcoat = 0.68
	carbon.clearcoat_roughness = 0.14

	# 4. Scratched Brushed Gunmetal Titanium Trim (door housings, lamp poles, neon bezels)
	var trim := _make_pbr("titanium_scratched_albedo.png", "titanium_scratched_normal.png", "titanium_scratched_roughness.png", 0.44, 0.70, 0.95, Vector3(0.6, 0.6, 0.6))
	var door_dark := _make_pbr("titanium_scratched_albedo.png", "titanium_scratched_normal.png", "titanium_scratched_roughness.png", 0.40, 0.74, 1.0, Vector3(0.75, 0.75, 0.75))
	door_dark.albedo_color = Color(0.78, 0.84, 0.92)

	# 5. Scratched Metallic Rain-Slicked Cyber-Car Paint with Panel Seams & Clearcoat!
	var blue_car := _make_pbr("car_paint_albedo.png", "car_paint_normal.png", "car_paint_roughness.png", 0.28, 0.76, 0.95, Vector3(0.45, 0.45, 0.45))
	blue_car.clearcoat_enabled = true
	blue_car.clearcoat = 0.78
	blue_car.clearcoat_roughness = 0.10

	var car_tire := StandardMaterial3D.new()
	car_tire.albedo_color = Color(0.067, 0.078, 0.102) # 0x11141a
	car_tire.roughness = 0.86
	car_tire.metallic = 0.08

	# Exact 1:1 Web Rain-Streaked Single-Sheet Architectural Glass
	_shared_glass_mat = StandardMaterial3D.new()
	_shared_glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shared_glass_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_shared_glass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shared_glass_mat.albedo_color = Color(0.86, 0.97, 1.0, 0.44)
	_shared_glass_mat.roughness = 0.06
	_shared_glass_mat.metallic = 0.24
	var glass_tex := _load_tex("glass_albedo.png")
	if glass_tex:
		_shared_glass_mat.albedo_texture = glass_tex
		_shared_glass_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC

	return {
		"floor": asphalt,
		"wall": wall,
		"wallGraphic": wall_graphic,
		"tunnel": tunnel,
		"tile": tile,
		"crate": crate,
		"metalCrate": metal_crate,
		"container": container,
		"carbon": carbon,
		"door": door,
		"doorFrame": door_frame,
		"trim": trim,
		"doorDarkTrim": door_dark,
		"blueCar": blue_car,
		"carTire": car_tire,
		"headlightMat": _make_neon(Color(1.0, 0.945, 0.84), 3.4),
		"taillightMat": _make_neon(Color(1.0, 0.133, 0.22), 3.0),
		"neonCyan": _make_neon(Color(0.0, 0.94, 1.0), 2.35),
		"neonMagenta": _make_neon(Color(1.0, 0.125, 0.55), 2.35),
		"neonLime": _make_neon(Color(0.72, 1.0, 0.0), 2.20),
		"neonAmber": _make_neon(Color(1.0, 0.667, 0.22), 2.50),
		"tower": tower,
		"glass": _shared_glass_mat
	}


func _append_box_to_st(st: SurfaceTool, min_v: Vector3, max_v: Vector3) -> void:
	var x0 := min_v.x; var x1 := max_v.x
	var y0 := min_v.y; var y1 := max_v.y
	var z0 := min_v.z; var z1 := max_v.z
	# +Z front
	_add_uv_quad(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3(0, 0, 1))
	# -Z back
	_add_uv_quad(st, Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3(0, 0, -1))
	# +X right
	_add_uv_quad(st, Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3(1, 0, 0))
	# -X left
	_add_uv_quad(st, Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3(-1, 0, 0))
	# +Y top
	_add_uv_quad(st, Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1), Vector3(0, 1, 0))
	# -Y bottom
	_add_uv_quad(st, Vector3(x0, y0, z1), Vector3(x1, y0, z1), Vector3(x1, y0, z0), Vector3(x0, y0, z0), Vector3(0, -1, 0))


func _add_uv_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
	st.set_normal(n)
	st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(a)
	st.set_uv(Vector2(1.0, 0.0)); st.add_vertex(b)
	st.set_uv(Vector2(1.0, 1.0)); st.add_vertex(c)
	st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(a)
	st.set_uv(Vector2(1.0, 1.0)); st.add_vertex(c)
	st.set_uv(Vector2(0.0, 1.0)); st.add_vertex(d)


func _build_solids_batched(solids: Array, mats: Dictionary) -> void:
	var static_body := StaticBody3D.new()
	static_body.name = "Dust2StaticGeometry"
	add_child(static_body)

	# Batch all 425 static map boxes by (mat_key, cast_shadow) -> ~15 single GPU draw calls!
	var batches: Dictionary = {}
	for s in solids:
		var min_x: float = float(s["min_x"]); var max_x: float = float(s["max_x"])
		var min_y: float = float(s["min_y"]); var max_y: float = float(s["max_y"])
		var min_z: float = float(s["min_z"]); var max_z: float = float(s["max_z"])
		var sx: float = maxf(0.03, max_x - min_x)
		var sy: float = maxf(0.03, max_y - min_y)
		var sz: float = maxf(0.03, max_z - min_z)
		var mat_key: String = str(s.get("mat", "wall"))
		var tag: String = str(s.get("tag", "wall"))
		var cast_shadow: bool = (tag != "trim" and tag != "floor" and not mat_key.begins_with("neon"))
		var bkey: String = "%s|%d" % [mat_key, 1 if cast_shadow else 0]
		if not batches.has(bkey):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			batches[bkey] = {"st": st, "mat_key": mat_key, "cast_shadow": cast_shadow}
		_append_box_to_st(batches[bkey]["st"], Vector3(min_x, min_y, min_z), Vector3(max_x, max_y, max_z))

		if not bool(s.get("no_collide", false)) and not bool(s.get("visual_only", false)):
			var col := CollisionShape3D.new()
			var shape := BoxShape3D.new()
			shape.size = Vector3(sx, sy, sz)
			col.shape = shape
			col.position = Vector3((min_x + max_x) * 0.5, (min_y + max_y) * 0.5, (min_z + max_z) * 0.5)
			static_body.add_child(col)

	for bkey in batches.keys():
		var b: Dictionary = batches[bkey]
		var st: SurfaceTool = b["st"]
		st.generate_tangents()
		var mi := MeshInstance3D.new()
		mi.name = "Batch_" + bkey.replace("|", "_")
		mi.mesh = st.commit()
		mi.material_override = mats.get(str(b["mat_key"]), mats["wall"])
		if not bool(b["cast_shadow"]):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		static_body.add_child(mi)


func _build_ramps(ramps: Array, mats: Dictionary) -> void:
	var ramp_body := StaticBody3D.new()
	ramp_body.name = "Dust2Ramps"
	add_child(ramp_body)

	# Batch ramps by material ("tile" concrete deck vs "floor" cracked wet asphalt!)
	var ramp_batches: Dictionary = {}
	for r in ramps:
		var min_x: float = float(r["min_x"]); var max_x: float = float(r["max_x"])
		var min_z: float = float(r["min_z"]); var max_z: float = float(r["max_z"])
		var y0: float = float(r["y_at_min"]); var y1: float = float(r["y_at_max"])
		var axis: String = str(r.get("axis", "z"))
		var mat_key: String = str(r.get("mat", "tile"))
		var uv_scale: float = (1.0 / 6.0) if mat_key == "floor" else (1.0 / 4.5)
		var base_y: float = minf(y0, y1) - 0.5

		var y00: float = y0
		var y10: float = y1 if axis == "x" else y0
		var y11: float = y1
		var y01: float = y0 if axis == "x" else y1

		var t00 := Vector3(min_x, y00, min_z)
		var t10 := Vector3(max_x, y10, min_z)
		var t11 := Vector3(max_x, y11, max_z)
		var t01 := Vector3(min_x, y01, max_z)
		var b00 := Vector3(min_x, base_y, min_z)
		var b10 := Vector3(max_x, base_y, min_z)
		var b11 := Vector3(max_x, base_y, max_z)
		var b01 := Vector3(min_x, base_y, max_z)

		# Individual collision shape for accurate ramp physics
		var st_col := SurfaceTool.new()
		st_col.begin(Mesh.PRIMITIVE_TRIANGLES)
		_add_world_uv_quad(st_col, t00, t10, t11, t01, uv_scale)
		_add_world_uv_quad(st_col, b00, t00, t01, b01, uv_scale)
		_add_world_uv_quad(st_col, b10, b11, t11, t10, uv_scale)
		_add_world_uv_quad(st_col, b00, b10, t10, t00, uv_scale)
		_add_world_uv_quad(st_col, b01, t01, t11, b11, uv_scale)
		var col_mesh := st_col.commit()
		var col := CollisionShape3D.new()
		col.shape = col_mesh.create_trimesh_shape()
		ramp_body.add_child(col)

		if not ramp_batches.has(mat_key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			ramp_batches[mat_key] = st
		var bst: SurfaceTool = ramp_batches[mat_key]
		_add_world_uv_quad(bst, t00, t10, t11, t01, uv_scale)
		_add_world_uv_quad(bst, b00, t00, t01, b01, uv_scale)
		_add_world_uv_quad(bst, b10, b11, t11, t10, uv_scale)
		_add_world_uv_quad(bst, b00, b10, t10, t00, uv_scale)
		_add_world_uv_quad(bst, b01, t01, t11, b11, uv_scale)

	for mat_key in ramp_batches.keys():
		var st: SurfaceTool = ramp_batches[mat_key]
		st.generate_normals()
		st.generate_tangents()
		var mi := MeshInstance3D.new()
		mi.name = "Ramps_" + str(mat_key)
		mi.mesh = st.commit()
		mi.material_override = mats.get(str(mat_key), mats["tile"])
		ramp_body.add_child(mi)


func _add_world_uv_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, uv_scale: float) -> void:
	st.set_uv(Vector2(a.x * uv_scale, a.z * uv_scale)); st.add_vertex(a)
	st.set_uv(Vector2(b.x * uv_scale, b.z * uv_scale)); st.add_vertex(b)
	st.set_uv(Vector2(c.x * uv_scale, c.z * uv_scale)); st.add_vertex(c)
	st.set_uv(Vector2(a.x * uv_scale, a.z * uv_scale)); st.add_vertex(a)
	st.set_uv(Vector2(c.x * uv_scale, c.z * uv_scale)); st.add_vertex(c)
	st.set_uv(Vector2(d.x * uv_scale, d.z * uv_scale)); st.add_vertex(d)


func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	st.add_vertex(a); st.add_vertex(b); st.add_vertex(c)
	st.add_vertex(a); st.add_vertex(c); st.add_vertex(d)


func _build_glass_panes(panes: Array, shared_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "ShatterableGlass"
	add_child(holder)

	for g in panes:
		var axis: String = str(g.get("axis", "z"))
		var u_min: float = float(g["u_min"]); var u_max: float = float(g["u_max"])
		var v_min: float = float(g["v_min"]); var v_max: float = float(g["v_max"])
		var span_u: float = u_max - u_min
		var span_v: float = v_max - v_min
		if span_u <= 0.05 or span_v <= 0.05:
			continue
		var cu: float = (u_min + u_max) * 0.5
		var cv: float = (v_min + v_max) * 0.5
		var plane_c: float = float(g["plane_coord"])

		var pane := ShatterGlassPane.new()
		var gid: String = str(g.get("id", "glass"))
		var gtag: String = str(g.get("tag", "glass_wall"))
		var gfacing: int = int(g.get("facing", 1))
		pane.name = gid
		pane.setup(axis, span_u, span_v, float(g.get("max_hp", 130.0)), shared_mat, gid, gtag, gfacing)
		if axis == "z":
			pane.position = Vector3(cu, cv, plane_c)
		elif axis == "x":
			pane.position = Vector3(plane_c, cv, cu)
			pane.rotation.y = PI * 0.5
		else:
			pane.position = Vector3(cu, plane_c, cv)
			pane.rotation.x = -PI * 0.5
		holder.add_child(pane)
		glass_panes.append(pane)


func _build_doors(door_list: Array, mats: Dictionary) -> void:
	var holder := Node3D.new()
	holder.name = "AutomaticDoors"
	add_child(holder)
	var holo_tex := _load_tex("holo_curtain.png")

	for d in door_list:
		var door := AutoSlidingDoor.new()
		var did: String = str(d.get("id", "door"))
		var fy: float = float(d.get("floor_y", 0.0))
		door.name = did
		door.position = Vector3(float(d["cx"]), fy, float(d["cz"]))
		door.rotation.y = float(d.get("rot_y", 0.0))
		door.setup(
			did,
			float(d.get("opening_width", 6.0)),
			float(d.get("opening_height", 3.45)),
			float(d.get("wall_depth", 1.4)),
			fy,
			mats["door"],
			mats["doorFrame"],
			mats["doorDarkTrim"],
			holo_tex
		)
		holder.add_child(door)
		doors.append(door)


func _build_cyber_cars(cars: Array, mats: Dictionary) -> void:
	var holder := Node3D.new()
	holder.name = "CyberCars"
	add_child(holder)
	var cone_shader := load("res://shaders/volumetric_rain_cone.gdshader")
	var carbon_mat: Material = mats.get("carbon", mats["doorDarkTrim"])

	for c in cars:
		var min_x: float = float(c["min_x"]); var max_x: float = float(c["max_x"])
		var fy: float = float(c["floor_y"])
		var min_z: float = float(c["min_z"]); var max_z: float = float(c["max_z"])
		var dir_z: float = float(c.get("dir_z", 1.0))
		var cx: float = (min_x + max_x) * 0.5
		var cz: float = (min_z + max_z) * 0.5
		var w: float = max_x - min_x
		var l: float = max_z - min_z

		# 4 rubber tires flush on the wet asphalt (y = fy..fy+0.64)
		for wx in [min_x + 0.10, max_x - 0.10]:
			for wz in [min_z + 1.05, max_z - 1.05]:
				var tire := MeshInstance3D.new()
				var cm := CylinderMesh.new()
				cm.top_radius = 0.32; cm.bottom_radius = 0.32; cm.height = 0.28; cm.radial_segments = 14
				tire.mesh = cm
				tire.material_override = mats["carTire"]
				tire.position = Vector3(wx, fy + 0.32, wz)
				tire.rotation.z = PI * 0.5
				holder.add_child(tire)

		# PBR Carbon Fiber Aerodynamic Hood, Front Splitter, Side Skirts & Rear Wing Spoiler!
		var carbon_st := SurfaceTool.new()
		carbon_st.begin(Mesh.PRIMITIVE_TRIANGLES)
		# Carbon hood overlay facing forward direction
		var hood_z0: float = (cz + 0.35) if dir_z > 0.0 else (min_z + 0.12)
		var hood_z1: float = (max_z - 0.12) if dir_z > 0.0 else (cz - 0.35)
		_append_box_to_st(carbon_st, Vector3(min_x + 0.22, fy + 1.17, hood_z0), Vector3(max_x - 0.22, fy + 1.23, hood_z1))
		# Carbon aero roof cap over cabin
		_append_box_to_st(carbon_st, Vector3(min_x + 0.36, fy + 1.72, cz - l * 0.22), Vector3(max_x - 0.36, fy + 1.79, cz + l * 0.22))
		# Carbon side skirts & front splitter grounding chassis cleanly above asphalt
		var split_z0: float = (max_z - 0.18) if dir_z > 0.0 else (min_z - 0.16)
		var split_z1: float = (max_z + 0.16) if dir_z > 0.0 else (min_z + 0.18)
		_append_box_to_st(carbon_st, Vector3(min_x - 0.03, fy + 0.16, split_z0), Vector3(max_x + 0.03, fy + 0.28, split_z1))
		_append_box_to_st(carbon_st, Vector3(min_x - 0.04, fy + 0.18, min_z + 0.45), Vector3(min_x + 0.08, fy + 0.34, max_z - 0.45))
		_append_box_to_st(carbon_st, Vector3(max_x - 0.08, fy + 0.18, min_z + 0.45), Vector3(max_x + 0.04, fy + 0.34, max_z - 0.45))
		# Rear carbon spoiler blade + dual struts
		var wing_z: float = (min_z + 0.34) if dir_z > 0.0 else (max_z - 0.34)
		_append_box_to_st(carbon_st, Vector3(min_x + 0.12, fy + 1.44, wing_z - 0.16), Vector3(max_x - 0.12, fy + 1.52, wing_z + 0.16))
		_append_box_to_st(carbon_st, Vector3(min_x + 0.56, fy + 1.16, wing_z - 0.06), Vector3(min_x + 0.68, fy + 1.44, wing_z + 0.06))
		_append_box_to_st(carbon_st, Vector3(max_x - 0.68, fy + 1.16, wing_z - 0.06), Vector3(max_x - 0.56, fy + 1.44, wing_z + 0.06))
		carbon_st.generate_tangents()
		var carbon_mi := MeshInstance3D.new()
		carbon_mi.mesh = carbon_st.commit()
		carbon_mi.material_override = carbon_mat
		holder.add_child(carbon_mi)

		var front_z: float = (max_z + 0.03) if dir_z > 0.0 else (min_z - 0.03)
		var rear_z: float = (min_z - 0.03) if dir_z > 0.0 else (max_z + 0.03)
		var hl_y: float = fy + 0.78
		var beam_mat := ShaderMaterial.new()
		beam_mat.shader = cone_shader
		beam_mat.set_shader_parameter("cone_color", Color(1.0, 0.93, 0.80))
		beam_mat.set_shader_parameter("opacity", 0.11)

		for hx in [min_x + 0.58, max_x - 0.58]:
			var hl := MeshInstance3D.new()
			var hbm := BoxMesh.new(); hbm.size = Vector3(0.54, 0.18, 0.08)
			hl.mesh = hbm; hl.material_override = mats["headlightMat"]
			hl.position = Vector3(hx, hl_y, front_z)
			hl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(hl)

			# Crisp optical bloom halo around each cyber-car headlight
			var hl_halo := _make_glow_halo(Color(1.0, 0.93, 0.80, 0.34), 0.85, 1.45)
			hl_halo.position = Vector3(hx, hl_y, front_z + dir_z * 0.12)
			hl_halo.layers = 1 << 2
			holder.add_child(hl_halo)

			var tl := MeshInstance3D.new()
			var tbm := BoxMesh.new(); tbm.size = Vector3(0.62, 0.14, 0.08)
			tl.mesh = tbm; tl.material_override = mats["taillightMat"]
			tl.position = Vector3(hx, hl_y + 0.06, rear_z)
			tl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(tl)

			var tl_halo := _make_glow_halo(Color(1.0, 0.14, 0.24, 0.28), 0.65, 1.35)
			tl_halo.position = Vector3(hx, hl_y + 0.06, rear_z - dir_z * 0.10)
			tl_halo.layers = 1 << 2
			holder.add_child(tl_halo)

			var beam := MeshInstance3D.new()
			var conem := CylinderMesh.new()
			conem.top_radius = 0.14; conem.bottom_radius = 1.35; conem.height = 6.8
			conem.radial_segments = 12; conem.cap_top = false; conem.cap_bottom = false
			beam.mesh = conem; beam.material_override = beam_mat
			beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			beam.layers = 1 << 2
			beam.position = Vector3(hx, hl_y - 0.18, front_z + dir_z * 3.45)
			beam.rotation.x = (-PI * 0.52) if dir_z > 0.0 else (PI * 0.52)
			holder.add_child(beam)

		# Warm headlight pool lighting the wet road in front of the car (PC only to protect Mobile 8-light limit!)
		if not GameConfig.is_mobile:
			var light := OmniLight3D.new()
			light.light_color = Color(1.0, 0.90, 0.72)
			light.light_energy = 1.8
			light.omni_range = 14.0
			light.shadow_enabled = false
			light.position = Vector3(cx, hl_y + 0.2, front_z + dir_z * 2.4)
			holder.add_child(light)


func _build_murals(murals: Array) -> void:
	var holder := Node3D.new()
	holder.name = "GraffitiMurals"
	add_child(holder)

	var mat_cache: Dictionary = {}
	for m in murals:
		var mkey: String = str(m.get("mural", "wildstyle"))
		var mat: StandardMaterial3D = mat_cache.get(mkey, null)
		if mat == null:
			var tex := _load_tex("mural_%s.png" % mkey)
			if tex == null: continue
			mat = StandardMaterial3D.new()
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.albedo_texture = tex
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			mat_cache[mkey] = mat
		var mi := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(float(m["w"]), float(m["h"]))
		mi.mesh = qm
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(float(m["x"]), float(m["y"]), float(m["z"]))
		mi.rotation.y = float(m.get("rot_y", 0.0))
		holder.add_child(mi)


func _build_floor_decals(decals: Array) -> void:
	var holder := Node3D.new()
	holder.name = "BombsiteDecals"
	add_child(holder)
	for dec in decals:
		var tex := _load_tex("decal_site_%s.png" % str(dec.get("site", "A")).to_lower())
		if tex == null: continue
		var mi := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(float(dec["w"]), float(dec["h"]))
		mi.mesh = qm
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mat.albedo_texture = tex
		mat.roughness = 0.65
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(float(dec["x"]), float(dec["y"]), float(dec["z"]))
		mi.rotation.x = -PI * 0.5
		holder.add_child(mi)


func _build_neon_signs(signs: Array, housing_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "HDRNeonSigns"
	add_child(holder)

	for i in signs.size():
		var ns: Dictionary = signs[i]
		var w: float = float(ns["w"])
		var h: float = float(ns["h"])
		var root := Node3D.new()
		root.position = Vector3(float(ns["x"]), float(ns["y"]), float(ns["z"]))
		root.rotation.y = float(ns.get("rot_y", 0.0))

		# Scratched dark titanium housing behind the glowing neon signboard
		var back := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(w + 0.16, h + 0.16, 0.14)
		back.mesh = bm
		back.material_override = housing_mat
		back.position = Vector3(0.0, 0.0, -0.07)
		back.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(back)

		# Exact 1:1 512x160 web neon sign canvas texture boosted into HDR (>1.85) for soft Bloom & vivid puddle reflection!
		var tex_name: String = str(ns.get("tex", "neon_sign_%d.png" % i))
		var tex := _load_tex(tex_name)
		var face := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(w, h)
		face.mesh = qm
		var fmat := StandardMaterial3D.new()
		fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fmat.albedo_color = Color(1.88, 1.88, 1.88)
		if tex:
			fmat.albedo_texture = tex
			fmat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		face.material_override = fmat
		face.position = Vector3(0.0, 0.0, 0.015)
		face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(face)
		holder.add_child(root)


func _build_holograms(entries: Array) -> void:
	var holder := Node3D.new()
	holder.name = "TerminalHolograms"
	add_child(holder)

	var holo_shader: Shader = load("res://shaders/hologram_banner.gdshader")
	for entry in entries:
		if not (entry is Dictionary):
			continue
		var data: Dictionary = entry
		var root := Node3D.new()
		root.name = str(data.get("id", "Hologram"))
		root.position = Vector3(float(data.get("x", 0.0)), float(data.get("y", 0.0)), float(data.get("z", 0.0)))
		root.rotation.y = float(data.get("rot_y", 0.0))

		var banner := MeshInstance3D.new()
		var banner_mesh := QuadMesh.new()
		banner_mesh.size = Vector2(float(data.get("w", 5.0)), float(data.get("h", 2.0)))
		banner.mesh = banner_mesh
		var banner_material := ShaderMaterial.new()
		banner_material.shader = holo_shader
		banner_material.set_shader_parameter("banner_texture", _load_tex(str(data.get("tex", ""))))
		banner_material.set_shader_parameter("tint", Color(str(data.get("color", "#28e0f5"))))
		banner_material.set_shader_parameter("accent_color", Color(str(data.get("accent", "#ffae42"))))
		banner_material.set_shader_parameter("opacity", float(data.get("opacity", 0.7)))
		banner.material_override = banner_material
		banner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(banner)

		var beam_height := float(data.get("cone_height", 3.0))
		if beam_height > 0.0:
			var beam := MeshInstance3D.new()
			var beam_mesh := CylinderMesh.new()
			beam_mesh.top_radius = 0.025
			beam_mesh.bottom_radius = 0.72
			beam_mesh.height = beam_height
			beam_mesh.radial_segments = 12
			beam.mesh = beam_mesh
			var beam_material := ShaderMaterial.new()
			beam_material.shader = holo_shader
			beam_material.set_shader_parameter("tint", Color(str(data.get("color", "#28e0f5"))))
			beam_material.set_shader_parameter("accent_color", Color(str(data.get("accent", "#ffae42"))))
			beam_material.set_shader_parameter("opacity", float(data.get("opacity", 0.7)))
			beam_material.set_shader_parameter("beam_mode", true)
			beam.material_override = beam_material
			beam.position.y = -beam_height * 0.5
			beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(beam)

		holder.add_child(root)
		holograms.append(root)


func _build_street_lamps(lamps: Array, metal_mat: Material, hood_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "StreetLamps"
	add_child(holder)
	var cone_shader := load("res://shaders/volumetric_rain_cone.gdshader")

	var pole_st := SurfaceTool.new(); pole_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hood_st := SurfaceTool.new(); hood_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mobile_lights_added: int = 0

	for l in lamps:
		var x: float = float(l["x"]); var fy: float = float(l["floor_y"]); var z: float = float(l["z"])
		var ax: float = float(l["arm_x"]); var az: float = float(l["arm_z"])
		var arm_len: float = float(l.get("arm_len", 1.7))
		var h: float = float(l.get("height", 6.4))
		var lx: float = x + ax * arm_len
		var ly: float = fy + h
		var lz: float = z + az * arm_len
		var col := Color(str(l.get("color", "#ffab4a")))

		if not bool(l.get("ceiling_mount", false)):
			_append_box_to_st(hood_st, Vector3(x - 0.19, fy, z - 0.19), Vector3(x + 0.19, fy + 0.34, z + 0.19))
			_append_box_to_st(pole_st, Vector3(x - 0.08, fy, z - 0.08), Vector3(x + 0.08, fy + h, z + 0.08))
			if arm_len > 0.05:
				var hx: float = maxf(0.06, absf(ax) * arm_len * 0.5 + 0.06)
				var hz: float = maxf(0.06, absf(az) * arm_len * 0.5 + 0.06)
				var cx: float = x + ax * arm_len * 0.5
				var cz: float = z + az * arm_len * 0.5
				_append_box_to_st(pole_st, Vector3(cx - hx, ly - 0.055, cz - hz), Vector3(cx + hx, ly + 0.055, cz + hz))

		_append_box_to_st(hood_st, Vector3(lx - 0.34, ly - 0.11, lz - 0.21), Vector3(lx + 0.34, ly + 0.03, lz + 0.21))

		var bulb := MeshInstance3D.new()
		var bbm := BoxMesh.new(); bbm.size = Vector3(0.50, 0.08, 0.28)
		bulb.mesh = bbm
		bulb.material_override = _make_neon(col, 2.2)
		bulb.position = Vector3(lx, ly - 0.12, lz)
		bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(bulb)

		# Subtle optical bloom halo strictly around the lamp bulb (never washes out walls!)
		var bulb_halo := _make_glow_halo(Color(col.r, col.g, col.b, 0.28), 0.85, 1.35)
		bulb_halo.position = Vector3(lx, ly - 0.16, lz)
		bulb_halo.layers = 1 << 2
		holder.add_child(bulb_halo)

		# Delicate atmospheric Volumetric Rain-Lit Light Cone matching web Photo 3!
		var cone := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.24; cm.bottom_radius = float(l.get("cone_radius", 3.2))
		cm.height = maxf(2.6, h - 0.12)
		cm.radial_segments = 12 if GameConfig.is_mobile else 18
		cm.cap_top = false; cm.cap_bottom = false
		cone.mesh = cm
		var cmat := ShaderMaterial.new()
		cmat.shader = cone_shader
		cmat.set_shader_parameter("cone_color", col)
		cmat.set_shader_parameter("opacity", clampf(float(l.get("cone_opacity", 0.14)) * 0.65, 0.09, 0.13))
		cone.material_override = cmat
		cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cone.layers = 1 << 2 # Layer 3: skipped in planar reflections to avoid overdraw!
		cone.position = Vector3(lx, fy + cm.height * 0.5, lz)
		holder.add_child(cone)

		# Respect Mobile Vulkan 8-OmniLight-per-mesh hardware limit: 6 on PC, max 3 static lamps on Mobile!
		if bool(l.get("with_light", true)):
			var allow_light: bool = (not GameConfig.is_mobile) or (mobile_lights_added < 3)
			if allow_light:
				mobile_lights_added += 1
				var light := OmniLight3D.new()
				light.light_color = col
				light.light_energy = 1.65 if not GameConfig.is_mobile else 1.25
				light.omni_range = 20.0 if not GameConfig.is_mobile else 16.0
				light.shadow_enabled = false
				light.position = Vector3(lx, ly - 0.45, lz)
				holder.add_child(light)

	pole_st.generate_tangents()
	var poles_mi := MeshInstance3D.new()
	poles_mi.mesh = pole_st.commit()
	poles_mi.material_override = metal_mat
	poles_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(poles_mi)

	hood_st.generate_tangents()
	var hoods_mi := MeshInstance3D.new()
	hoods_mi.mesh = hood_st.commit()
	hoods_mi.material_override = hood_mat
	hoods_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(hoods_mi)


func _build_planar_reflectors() -> void:
	var holder := Node3D.new()
	holder.name = "PlanarWetRoadReflectors"
	add_child(holder)

	var puddle_mask := _load_tex("asphalt_mask.png")
	var asphalt_normal := _load_tex("asphalt_normal.png")
	var res: int = 192 if GameConfig.is_mobile else 448

	# Exact 10 web flatRoadRects at y = 0.016 (excludes sunken CT Spawn, Pit & Lower B!)
	var flat_road_rects := [
		[-52.0, 52.0,  -52.0, -27.0],
		[-52.0, 3.5,   -27.0, -16.0],
		[25.5,  52.0,  -27.0, -16.0],
		[-52.0, 52.0,  -16.0, -4.5],
		[-52.0, -25.0, -4.5,   4.5],
		[-8.0,  52.0,  -4.5,   4.5],
		[-52.0, 52.0,   4.5,   8.0],
		[-52.0, 36.0,   8.0,  28.0],
		[46.0,  52.0,   8.0,  28.0],
		[-52.0, 52.0,  28.0,  52.0]
	]

	var main_refl := PlanarReflector.new()
	main_refl.name = "MainWetRoadReflector"
	main_refl.setup(flat_road_rects, 0.016, puddle_mask, asphalt_normal, {
		"resolution": res,
		"tile_meters": 6.0,
		"reflection_boost": 0.62,
		"ripple_strength": 0.0022,
		"min_camera_y": -0.35,
		"frame_skip": 3 if GameConfig.is_mobile else 1,
		"frame_offset": 0,
		"fog_color": Color(0.18, 0.24, 0.31),
		"fog_near": 56.0,
		"fog_far": 215.0
	})
	holder.add_child(main_refl)
	reflectors.append(main_refl)

	# Elevated Bombsite A wet deck reflector (enabled on PC; skipped on Mobile to save a SubViewport pass for 60 FPS!)
	if not GameConfig.is_mobile:
		var site_a_refl := PlanarReflector.new()
		site_a_refl.name = "BombsiteAWetDeckReflector"
		site_a_refl.setup([[15.2, 48.3, -48.3, -27.2]], 2.616, puddle_mask, asphalt_normal, {
			"resolution": 384,
			"tile_meters": 5.0,
			"reflection_boost": 0.56,
			"ripple_strength": 0.0022,
			"min_camera_y": 1.5,
			"frame_skip": 1,
			"frame_offset": 1,
			"active_bounds": {"min_x": 4.0, "max_x": 52.0, "min_z": -52.0, "max_z": -10.0},
			"fog_color": Color(0.18, 0.24, 0.31),
			"fog_near": 50.0,
			"fog_far": 195.0
		})
		holder.add_child(site_a_refl)
		reflectors.append(site_a_refl)


func _build_skyline(tower_mat: Material, cyan_mat: Material, mag_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "MetropolisSkyline"
	add_child(holder)

	# Exact 18 web skyscrapers (14 ring + 4 outer mega-towers), batched into 3 single draw calls!
	var towers := [
		[-68, -66, 14, 58], [-32, -74, 16, 72], [8, -78, 18, 84], [46, -70, 15, 64], [74, -56, 14, 60],
		[76, -16, 16, 76], [72, 22, 15, 68], [68, 62, 16, 62],
		[32, 74, 17, 70], [-6, 78, 19, 82], [-42, 72, 15, 64], [-72, 56, 14, 58],
		[-76, 14, 16, 74], [-74, -26, 15, 66],
		[-98, -95, 22, 105], [96, -92, 24, 112], [98, 92, 22, 98], [-96, 94, 22, 102]
	]
	var tower_st := SurfaceTool.new(); tower_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cap_st := SurfaceTool.new(); cap_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for t in towers:
		var tx: float = float(t[0]); var tz: float = float(t[1])
		var w: float = float(t[2]) * 0.5; var h: float = float(t[3])
		_append_box_to_st(tower_st, Vector3(tx - w, -22.0, tz - w), Vector3(tx + w, h, tz + w))
		_append_box_to_st(cap_st, Vector3(tx - w - 0.4, h, tz - w - 0.4), Vector3(tx + w + 0.4, h + 0.9, tz + w + 0.4))
		_append_box_to_st(cap_st, Vector3(tx - 0.25, h + 0.9, tz - 0.25), Vector3(tx + 0.25, h + 11.0, tz + 0.25))

	var t_mi := MeshInstance3D.new()
	t_mi.mesh = tower_st.commit()
	t_mi.material_override = tower_mat
	t_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(t_mi)

	var c_mi := MeshInstance3D.new()
	c_mi.mesh = cap_st.commit()
	c_mi.material_override = cyan_mat
	c_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(c_mi)

	# 4 Translucent Cyan Skybridges linking outer metropolis towers
	var bridge_st := SurfaceTool.new(); bridge_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bridges := [
		[0.0, 26.0, -74.0, 75.0, 1.1, 1.75],
		[0.0, 32.0, 74.0, 75.0, 1.1, 1.75],
		[74.0, 22.0, 0.0, 1.75, 1.1, 70.0],
		[-74.0, 28.0, 0.0, 1.75, 1.1, 70.0]
	]
	for b in bridges:
		_append_box_to_st(bridge_st, Vector3(b[0] - b[3], b[1] - b[4], b[2] - b[5]), Vector3(b[0] + b[3], b[1] + b[4], b[2] + b[5]))
	var bmat := StandardMaterial3D.new()
	bmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bmat.albedo_color = Color(0.0, 0.90, 1.0, 0.44)
	var b_mi := MeshInstance3D.new()
	b_mi.mesh = bridge_st.commit()
	b_mi.material_override = bmat
	b_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(b_mi)

	# Iconic glowing futuristic ring halo in the overcast skyline!
	# NOTE: Godot TorusMesh lies in XZ plane whereas Three.js TorusGeometry lies in XY plane -> add PI*0.5!
	var halo := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 90.85
	tm.outer_radius = 93.15
	tm.rings = 40
	tm.ring_segments = 8
	halo.mesh = tm
	halo.material_override = mag_mat
	halo.position = Vector3(0.0, 36.0, -65.0)
	halo.rotation.x = PI * 0.5 + 0.42
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(halo)


func _build_lightning_bolt() -> void:
	_lightning_bolt = MeshInstance3D.new()
	_lightning_bolt.material_override = _make_neon(Color(0.84, 0.94, 1.0), 4.5)
	_lightning_bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lightning_bolt.visible = false
	add_child(_lightning_bolt)


func _trigger_lightning_bolt() -> void:
	if _lightning_bolt == null:
		return
	var ang: float = randf_range(0.0, TAU)
	var dist: float = randf_range(48.0, 88.0)
	var top := Vector3(cos(ang) * dist, 62.0, sin(ang) * dist)
	if _sky_mat:
		_sky_mat.set_shader_parameter("lightning_dir", top.normalized())
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev := top
	for step in 9:
		var nxt := prev + Vector3(randf_range(-4.5, 4.5), -5.4, randf_range(-4.5, 4.5))
		var w := Vector3(0.36 * (1.0 - float(step) / 11.0), 0.0, 0.0)
		_add_quad(st, prev - w, prev + w, nxt + w, nxt - w)
		prev = nxt
	_lightning_bolt.mesh = st.commit()
	_lightning_bolt.visible = true


func _build_rain_system() -> void:
	rain_particles = GPUParticles3D.new()
	rain_particles.name = "RainParticles"
	rain_particles.amount = 220 if GameConfig.is_mobile else 900
	rain_particles.lifetime = 1.25
	rain_particles.visibility_aabb = AABB(Vector3(-30, -20, -30), Vector3(60, 40, 60))

	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pmat.emission_box_extents = Vector3(24.0, 1.0, 24.0)
	pmat.direction = Vector3(0.06, -1.0, 0.04)
	pmat.spread = 2.0
	pmat.initial_velocity_min = 20.0
	pmat.initial_velocity_max = 26.0
	pmat.gravity = Vector3.ZERO
	rain_particles.process_material = pmat

	# Razor-thin vertical rain streaks (matching web LineSegments — never thick white planks!)
	var drop := QuadMesh.new()
	drop.size = Vector2(0.0055, 0.54)
	var dmat := StandardMaterial3D.new()
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dmat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	dmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	dmat.albedo_color = Color(0.84, 0.92, 1.0, 0.34)
	drop.material = dmat
	rain_particles.draw_pass_1 = drop
	rain_particles.position = Vector3(0.0, 17.0, 0.0)
	rain_particles.layers = PlanarReflector.REFLECTOR_VISUAL_LAYER
	add_child(rain_particles)


func update_planar_reflections(main_cam: Camera3D) -> void:
	if main_cam == null:
		return
	for refl in reflectors:
		if is_instance_valid(refl):
			refl.update_reflection(main_cam)


## Exact Native Port of Web validateObstaclePlacement():
## Verifies that NO container, crate, step, car undercarriage, or glass obstacle sits on a sloped ramp
## or floats with a void gap above its supporting floor/ground!
func validate_obstacle_placement(solids: Array, ramps: Array) -> void:
	placement_warnings.clear()
	var prop_tags := ["container", "crate", "car", "step", "glass_obstacle"]
	for i in solids.size():
		var s: Dictionary = solids[i]
		var tag: String = str(s.get("tag", ""))
		if tag not in prop_tags:
			continue
		var s_min_x: float = float(s["min_x"]); var s_max_x: float = float(s["max_x"])
		var s_min_y: float = float(s["min_y"]); var s_max_y: float = float(s["max_y"])
		var s_min_z: float = float(s["min_z"]); var s_max_z: float = float(s["max_z"])

		# 1. Verify zero unintended overlap with any sloped ramp at matching elevation
		for r in ramps:
			var ox: float = minf(s_max_x, float(r["max_x"])) - maxf(s_min_x, float(r["min_x"]))
			var oz: float = minf(s_max_z, float(r["max_z"])) - maxf(s_min_z, float(r["min_z"]))
			if ox > 0.05 and oz > 0.05:
				var r_min_y: float = minf(float(r["y_at_min"]), float(r["y_at_max"]))
				var r_max_y: float = maxf(float(r["y_at_min"]), float(r["y_at_max"]))
				if s_min_y <= r_max_y + 0.5 and s_max_y >= r_min_y - 0.1:
					placement_warnings.append("Prop (%s) overlaps ramp at X[%.1f..%.1f] Z[%.1f..%.1f]" % [tag, s_min_x, s_max_x, s_min_z, s_max_z])

		# 2. Verify all 4 bottom corners have flush solid ground support (zero void gap > 0.16m!)
		var corners := [
			Vector2(s_min_x + 0.08, s_min_z + 0.08),
			Vector2(s_max_x - 0.08, s_min_z + 0.08),
			Vector2(s_min_x + 0.08, s_max_z - 0.08),
			Vector2(s_max_x - 0.08, s_max_z - 0.08)
		]
		for c in corners:
			var best_sup: float = -999.0
			for j in solids.size():
				if i == j:
					continue
				var sup: Dictionary = solids[j]
				if c.x >= float(sup["min_x"]) - 0.02 and c.x <= float(sup["max_x"]) + 0.02 and c.y >= float(sup["min_z"]) - 0.02 and c.y <= float(sup["max_z"]) + 0.02:
					var sy: float = float(sup["max_y"])
					if sy <= s_min_y + 0.16 and sy > best_sup:
						best_sup = sy
			if s_min_y - best_sup > 0.16:
				placement_warnings.append("Prop (%s) floating gap %.2fm at (%.1f, %.2f, %.1f)" % [tag, s_min_y - best_sup, c.x, s_min_y, c.y])


func update_weather(delta: float, cam_pos: Vector3) -> void:
	if rain_particles:
		rain_particles.global_position = Vector3(cam_pos.x, cam_pos.y + 14.0, cam_pos.z)

	_lightning_timer -= delta
	if _lightning_timer <= 0.0:
		_lightning_timer = randf_range(7.0, 15.0)
		_lightning_flash = 1.0
		_trigger_lightning_bolt()
		AudioManager.play_sfx("thunder", -6.5, 0.12)

	if _lightning_flash > 0.0:
		_lightning_flash = maxf(0.0, _lightning_flash - delta * 3.6)
		if _sky_mat:
			_sky_mat.set_shader_parameter("lightning_flash", _lightning_flash)
		if _lightning_bolt:
			_lightning_bolt.visible = _lightning_flash > 0.55
		if sun_light:
			sun_light.light_energy = _base_sun_energy + _lightning_flash * 2.2


func reset_round_glass() -> void:
	for pane in glass_panes:
		pane.reset_pane(_shared_glass_mat)


func reset_round_doors() -> void:
	for door in doors:
		door.reset_door()


func apply_explosion_to_glass(origin: Vector3, blast_type: String = "he", fx_manager: CombatFxManager = null) -> void:
	var is_c4: bool = (blast_type == "c4")
	var blast_radius: float = 22.0 if is_c4 else 10.5
	var max_dmg: float = 320.0 if is_c4 else 132.0
	var falloff_exp: float = 1.25 if is_c4 else 1.42
	var space := get_world_3d().direct_space_state if is_inside_tree() else null

	for pane in glass_panes:
		if pane.fully_destroyed:
			continue
		# Closest point on this glass pane to blast origin
		var local_orig: Vector3 = pane.to_local(origin)
		var clamped_local := Vector3(
			clampf(local_orig.x, -pane.span_u * 0.5, pane.span_u * 0.5),
			clampf(local_orig.y, -pane.span_v * 0.5, pane.span_v * 0.5),
			0.0
		)
		var closest_world: Vector3 = pane.to_global(clamped_local)
		var dist: float = origin.distance_to(closest_world)
		if dist >= blast_radius:
			continue

		var dmg: float = max_dmg * pow(1.0 - dist / blast_radius, falloff_exp)
		# Concrete wall occlusion check dampens blast overpressure to 25%
		if space != null and dist > 0.8:
			var q := PhysicsRayQueryParameters3D.create(origin, closest_world)
			var hit := space.intersect_ray(q)
			if not hit.is_empty() and hit["collider"] != pane and not (hit["collider"] is ShatterGlassPane):
				dmg *= 0.25

		if dmg < 16.0:
			continue
		var res := pane.apply_bullet_damage(closest_world, dmg, true)
		if fx_manager != null and int(res.get("shard_count", 0)) > 0:
			var blast_n := (closest_world - origin).normalized()
			fx_manager.spawn_glass_shards(closest_world, blast_n, int(res["shard_count"]), bool(res["shattered"]) or bool(res["fully_destroyed"]))


static func get_callout(pos: Vector3) -> String:
	var x := pos.x; var y := pos.y; var z := pos.z
	if z >= 36.0 and x >= -34.0 and x <= 15.0: return "База Т (T-Spawn)"
	if z >= 19.0 and z < 37.0 and x >= -5.0 and x <= 2.0: return "Суицид (Suicide)"
	if x > 14.0 and z >= 34.0: return "Т-Рампа (T-Ramp)"
	if x < -25.0 and z >= 18.0: return "Перед туннелем (Outside B)"
	if x >= 38.0 and z <= -38.0 and y > 1.5: return "Гусь (Goose)"
	if x >= 15.0 and z <= -27.0 and y > 1.5: return "Плент А (Bombsite A)"
	if x < -18.0 and z < -15.0: return "Плент Б (Bombsite B)"
	if x >= 35.5 and z >= 8.0 and z <= 29.0: return "Яма (Pit)"
	if x >= 19.5 and x < 36.0 and z >= 8.0 and z <= 23.0: return "Коробка (Long Doors)"
	if x >= 19.0 and z > 23.0 and z < 37.0: return "Перед Длиной (Outside Long)"
	if x >= 25.2 and z >= -27.0 and z < 8.0: return "Длина А (Long A)"
	if x >= 4.2 and x <= 22.0 and z >= -27.0 and z <= -5.0 and y > 1.3: return "Зига / Шорт (Short A)"
	if x >= 4.2 and x <= 12.0 and z > -5.0 and z <= 17.0 and y > 0.8: return "Парапет (Catwalk)"
	if x >= 3.5 and x <= 25.5 and z >= -27.0 and z <= -16.0 and y < -0.3: return "База КТ (CT-Spawn)"
	if x < -24.5 and z >= -15.0 and z < 18.0: return "Верхний туннель (Upper B)"
	if x >= -25.0 and x <= -8.0 and z >= -5.0 and z <= 5.0: return "Тёмка (Lower B Tunnel)"
	if x >= -18.0 and x <= 4.5 and z < -12.0: return "КТ-Мид (CT Mid)"
	if x >= -9.0 and x <= 8.0 and z >= -12.0 and z <= 25.0: return "Мид (Middle)"
	return "Сектор Dust2"
