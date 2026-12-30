extends Node3D
class_name Dust2World
## Full 1:1 Native Godot 4 Port of Rainy Overcast Daylight de_dust2:
## - 425 textured PBR boxes (walls, tunnels, wooden/metal crates, ISO containers, window mullions, neon strips, cars)
## - Vulkan wet cracked asphalt shader + SSR (PC) / ReflectionProbe (Android)
## - 191 independent single-sheet shatterable glass panes + 3 automatic sliding doors + 14 ramps
## - 20 vibrant street graffiti murals, 2 Bombsite A/B decals, 9 HDR neon signs, 2 Cyber-Cars w/ headlights
## - 14 volumetric rain-lit streetlamps, 3D drifting storm clouds, forked sky lightning & 3D rain particles!

var map_data: Dictionary = {}
var spawns: Dictionary = {"CT": [], "T": []}
var bombsites: Dictionary = {}
var radar_walls: Array = []
var waypoints: Array = []
var bot_difficulties: Array = []
var glass_panes: Array[ShatterGlassPane] = []

var world_env: WorldEnvironment = null
var sun_light: DirectionalLight3D = null
var rain_particles: GPUParticles3D = null
var _cloud_group: Node3D = null
var _lightning_bolt: MeshInstance3D = null
var _shared_glass_mat: StandardMaterial3D = null
var _lightning_timer: float = 5.5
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
	_build_solids(parsed.get("solids", []), mats)
	_build_ramps(parsed.get("ramps", []), mats["floor"])
	_build_glass_panes(parsed.get("glass_panes", []), mats["glass"])
	_build_doors(parsed.get("doors", []), mats["doorDarkTrim"], mats["neonCyan"])
	_build_cyber_cars(parsed.get("cyber_cars", []), mats)
	_build_murals(parsed.get("murals", []))
	_build_floor_decals(parsed.get("floor_decals", []))
	_build_neon_signs(parsed.get("neon_signs", []))
	_build_street_lamps(parsed.get("street_lamps", []), mats["trim"])
	_build_skyline(mats["tower"], mats["neonCyan"], mats["neonMagenta"])
	_build_storm_clouds_and_lightning()
	_build_rain_system()

	GameConfig.bind_scene_rendering(world_env, sun_light)


func _load_tex(name: String) -> Texture2D:
	var p := "res://assets/textures/%s" % name
	if ResourceLoader.exists(p):
		var res := ResourceLoader.load(p)
		if res is Texture2D:
			return res
	return null


func _make_triplanar_pbr(tex_file: String, tint: Color, rough: float, metal: float, uv_scale: float = 0.25) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.roughness = rough
	m.metallic = metal
	var t := _load_tex(tex_file)
	if t != null:
		m.albedo_texture = t
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3(uv_scale, uv_scale, uv_scale)
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _make_box_pbr(tex_file: String, tint: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.roughness = rough
	m.metallic = metal
	var t := _load_tex(tex_file)
	if t != null:
		m.albedo_texture = t
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _make_neon(col: Color, energy: float = 3.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	return m


func _setup_environment_and_sky() -> void:
	world_env = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.24, 0.31, 0.40)
	sky_mat.sky_horizon_color = Color(0.54, 0.62, 0.71)
	sky_mat.ground_bottom_color = Color(0.16, 0.20, 0.25)
	sky_mat.ground_horizon_color = Color(0.45, 0.52, 0.60)
	sky_mat.sun_angle_max = 18.0
	sky.sky_material = sky_mat
	env.sky = sky

	# Cinematic overcast grading + soft HDR Bloom + Volumetric rain fog + Native SSR
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.08
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.15
	env.fog_enabled = true
	env.fog_light_color = Color(0.51, 0.59, 0.68)
	env.fog_density = 0.0038
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.011
	env.volumetric_fog_albedo = Color(0.68, 0.76, 0.85)
	env.glow_enabled = true
	env.glow_bloom = 0.25
	env.glow_hdr_threshold = 1.02
	env.ssr_enabled = true
	env.ssr_max_steps = 48
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 1.6
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.10
	env.adjustment_saturation = 1.08

	world_env.environment = env
	add_child(world_env)

	sun_light = DirectionalLight3D.new()
	sun_light.light_color = Color(1.0, 0.96, 0.89)
	sun_light.light_energy = _base_sun_energy
	sun_light.shadow_enabled = true
	sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun_light.directional_shadow_max_distance = 115.0
	sun_light.rotation_degrees = Vector3(-52.0, 32.0, 0.0)
	add_child(sun_light)

	var probe := ReflectionProbe.new()
	probe.size = Vector3(135.0, 42.0, 135.0)
	probe.position = Vector3(0.0, 12.0, 0.0)
	probe.intensity = 1.0
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	add_child(probe)


func _create_pbr_materials() -> Dictionary:
	var asphalt := ShaderMaterial.new()
	asphalt.shader = load("res://shaders/wet_cracked_asphalt.gdshader")

	var wall := _make_triplanar_pbr("wall_sandstone.png", Color(0.95, 0.93, 0.90), 0.78, 0.04, 0.24)
	var wall_graphic := _make_triplanar_pbr("wall_concrete.png", Color(0.88, 0.92, 0.98), 0.65, 0.12, 0.22)
	var tunnel := _make_triplanar_pbr("wall_concrete.png", Color(0.76, 0.80, 0.86), 0.72, 0.10, 0.26)
	var tile := _make_triplanar_pbr("floor_tile.png", Color(0.84, 0.88, 0.92), 0.34, 0.14, 0.28)
	var crate := _make_box_pbr("crate_wood.png", Color(1.0, 0.96, 0.90), 0.76, 0.04)
	var metal_crate := _make_box_pbr("crate_metal.png", Color(0.92, 0.95, 1.0), 0.44, 0.56)
	var container := _make_box_pbr("container_iso.png", Color(0.95, 0.98, 1.0), 0.42, 0.62)
	var tower := _make_triplanar_pbr("skyscraper_facade.png", Color(0.92, 0.95, 1.0), 0.48, 0.28, 0.08)

	var trim := StandardMaterial3D.new()
	trim.albedo_color = Color(0.14, 0.17, 0.21)
	trim.roughness = 0.35
	trim.metallic = 0.75

	var door_dark := StandardMaterial3D.new()
	door_dark.albedo_color = Color(0.12, 0.15, 0.19)
	door_dark.roughness = 0.34
	door_dark.metallic = 0.78

	var blue_car := StandardMaterial3D.new()
	blue_car.albedo_color = Color(0.14, 0.30, 0.50)
	blue_car.roughness = 0.22
	blue_car.metallic = 0.76

	var car_tire := StandardMaterial3D.new()
	car_tire.albedo_color = Color(0.08, 0.09, 0.10)
	car_tire.roughness = 0.85

	_shared_glass_mat = StandardMaterial3D.new()
	_shared_glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shared_glass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shared_glass_mat.albedo_color = Color(0.56, 0.80, 0.94, 0.28)
	_shared_glass_mat.roughness = 0.07
	_shared_glass_mat.metallic = 0.10

	return {
		"floor": asphalt,
		"wall": wall,
		"wallGraphic": wall_graphic,
		"tunnel": tunnel,
		"tile": tile,
		"crate": crate,
		"metalCrate": metal_crate,
		"container": container,
		"trim": trim,
		"doorDarkTrim": door_dark,
		"blueCar": blue_car,
		"carTire": car_tire,
		"headlightMat": _make_neon(Color(1.0, 0.93, 0.76), 4.2),
		"taillightMat": _make_neon(Color(1.0, 0.14, 0.12), 3.6),
		"neonCyan": _make_neon(Color(0.0, 0.94, 1.0), 3.2),
		"neonMagenta": _make_neon(Color(1.0, 0.14, 0.56), 3.0),
		"neonLime": _make_neon(Color(0.72, 1.0, 0.06), 2.8),
		"neonAmber": _make_neon(Color(1.0, 0.68, 0.22), 3.0),
		"tower": tower,
		"glass": _shared_glass_mat
	}


func _build_solids(solids: Array, mats: Dictionary) -> void:
	var static_body := StaticBody3D.new()
	static_body.name = "Dust2StaticGeometry"
	add_child(static_body)

	for s in solids:
		var sx: float = maxf(0.03, float(s["max_x"]) - float(s["min_x"]))
		var sy: float = maxf(0.03, float(s["max_y"]) - float(s["min_y"]))
		var sz: float = maxf(0.03, float(s["max_z"]) - float(s["min_z"]))
		var center := Vector3(
			(float(s["min_x"]) + float(s["max_x"])) * 0.5,
			(float(s["min_y"]) + float(s["max_y"])) * 0.5,
			(float(s["min_z"]) + float(s["max_z"])) * 0.5
		)
		var mat_key: String = str(s.get("mat", "wall"))
		var tag: String = str(s.get("tag", "wall"))
		var use_mat: Material = mats.get(mat_key, mats["wall"])

		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(sx, sy, sz)
		mi.mesh = bm
		mi.position = center
		mi.material_override = use_mat
		if tag == "trim" or mat_key.begins_with("neon"):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		static_body.add_child(mi)

		if not bool(s.get("no_collide", false)) and not bool(s.get("visual_only", false)):
			var col := CollisionShape3D.new()
			var shape := BoxShape3D.new()
			shape.size = Vector3(sx, sy, sz)
			col.shape = shape
			col.position = center
			static_body.add_child(col)


func _build_ramps(ramps: Array, mat: Material) -> void:
	var ramp_body := StaticBody3D.new()
	ramp_body.name = "Dust2Ramps"
	add_child(ramp_body)

	for r in ramps:
		var min_x: float = float(r["min_x"])
		var max_x: float = float(r["max_x"])
		var min_z: float = float(r["min_z"])
		var max_z: float = float(r["max_z"])
		var y0: float = float(r["y_at_min"])
		var y1: float = float(r["y_at_max"])
		var axis: String = str(r.get("axis", "z"))
		var base_y: float = minf(y0, y1) - 0.5

		var y00: float = y0
		var y10: float = y1 if axis == "x" else y0
		var y11: float = y1
		var y01: float = y0 if axis == "x" else y1

		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var t00 := Vector3(min_x, y00, min_z)
		var t10 := Vector3(max_x, y10, min_z)
		var t11 := Vector3(max_x, y11, max_z)
		var t01 := Vector3(min_x, y01, max_z)
		var b00 := Vector3(min_x, base_y, min_z)
		var b10 := Vector3(max_x, base_y, min_z)
		var b11 := Vector3(max_x, base_y, max_z)
		var b01 := Vector3(min_x, base_y, max_z)

		_add_quad(st, t00, t10, t11, t01)
		_add_quad(st, b00, t00, t01, b01)
		_add_quad(st, b10, b11, t11, t10)
		_add_quad(st, b00, b10, t10, t00)
		_add_quad(st, b01, t01, t11, b11)
		st.generate_normals()
		var mesh := st.commit()

		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		ramp_body.add_child(mi)

		var col := CollisionShape3D.new()
		col.shape = mesh.create_trimesh_shape()
		ramp_body.add_child(col)


func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	st.add_vertex(a); st.add_vertex(b); st.add_vertex(c)
	st.add_vertex(a); st.add_vertex(c); st.add_vertex(d)


func _build_glass_panes(panes: Array, shared_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "ShatterableGlass"
	add_child(holder)

	for g in panes:
		var axis: String = str(g.get("axis", "z"))
		var u_min: float = float(g["u_min"])
		var u_max: float = float(g["u_max"])
		var v_min: float = float(g["v_min"])
		var v_max: float = float(g["v_max"])
		var span_u: float = u_max - u_min
		var span_v: float = v_max - v_min
		if span_u <= 0.05 or span_v <= 0.05:
			continue
		var cu: float = (u_min + u_max) * 0.5
		var cv: float = (v_min + v_max) * 0.5
		var plane_c: float = float(g["plane_coord"])

		var pane := ShatterGlassPane.new()
		pane.name = str(g.get("id", "glass"))
		pane.setup(axis, span_u, span_v, float(g.get("max_hp", 130.0)), shared_mat)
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


func _build_doors(doors: Array, door_mat: Material, trim_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "AutomaticDoors"
	add_child(holder)

	for d in doors:
		var door := AutoSlidingDoor.new()
		door.setup(float(d.get("span", 3.6)), float(d.get("height", 3.4)), door_mat, trim_mat)
		door.position = Vector3(float(d["cx"]), float(d["floor_y"]), float(d["cz"]))
		if str(d.get("axis", "z")) == "x":
			door.rotation.y = PI * 0.5
		holder.add_child(door)


func _build_cyber_cars(cars: Array, mats: Dictionary) -> void:
	var holder := Node3D.new()
	holder.name = "CyberCars"
	add_child(holder)
	var cone_shader := load("res://shaders/volumetric_rain_cone.gdshader")

	for c in cars:
		var min_x: float = float(c["min_x"])
		var max_x: float = float(c["max_x"])
		var fy: float = float(c["floor_y"])
		var min_z: float = float(c["min_z"])
		var max_z: float = float(c["max_z"])
		var dir_z: float = float(c.get("dir_z", 1.0))

		# 4 rubber tires flush on floor_y
		for wx in [min_x + 0.10, max_x - 0.10]:
			for wz in [min_z + 1.05, max_z - 1.05]:
				var tire := MeshInstance3D.new()
				var cm := CylinderMesh.new()
				cm.top_radius = 0.32
				cm.bottom_radius = 0.32
				cm.height = 0.28
				tire.mesh = cm
				tire.material_override = mats["carTire"]
				tire.position = Vector3(wx, fy + 0.32, wz)
				tire.rotation.z = PI * 0.5
				holder.add_child(tire)

		# Glowing HDR Headlights + Volumetric Rain Cones + Red Taillights
		var front_z: float = (max_z + 0.03) if dir_z > 0.0 else (min_z - 0.03)
		var rear_z: float = (min_z - 0.03) if dir_z > 0.0 else (max_z + 0.03)
		var hl_y: float = fy + 0.78
		var beam_mat := ShaderMaterial.new()
		beam_mat.shader = cone_shader
		beam_mat.set_shader_parameter("cone_color", Color(1.0, 0.93, 0.80))
		beam_mat.set_shader_parameter("opacity", 0.14)

		for hx in [min_x + 0.58, max_x - 0.58]:
			var hl := MeshInstance3D.new()
			var hbm := BoxMesh.new()
			hbm.size = Vector3(0.54, 0.18, 0.08)
			hl.mesh = hbm
			hl.material_override = mats["headlightMat"]
			hl.position = Vector3(hx, hl_y, front_z)
			holder.add_child(hl)

			var tl := MeshInstance3D.new()
			var tbm := BoxMesh.new()
			tbm.size = Vector3(0.62, 0.14, 0.08)
			tl.mesh = tbm
			tl.material_override = mats["taillightMat"]
			tl.position = Vector3(hx, hl_y + 0.06, rear_z)
			holder.add_child(tl)

			var beam := MeshInstance3D.new()
			var conem := CylinderMesh.new()
			conem.top_radius = 0.14
			conem.bottom_radius = 1.45
			conem.height = 7.0
			conem.cap_top = false
			conem.cap_bottom = false
			beam.mesh = conem
			beam.material_override = beam_mat
			beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			beam.position = Vector3(hx, hl_y - 0.20, front_z + dir_z * 3.55)
			beam.rotation.x = (-PI * 0.52) if dir_z > 0.0 else (PI * 0.52)
			holder.add_child(beam)

		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.88, 0.70)
		light.light_energy = 2.4
		light.omni_range = 15.0
		light.position = Vector3((min_x + max_x) * 0.5, hl_y + 0.2, front_z + dir_z * 2.2)
		holder.add_child(light)


func _build_murals(murals: Array) -> void:
	var holder := Node3D.new()
	holder.name = "GraffitiMurals"
	add_child(holder)

	for m in murals:
		var tex := _load_tex("mural_%s.png" % str(m.get("mural", "wildstyle")))
		if tex == null:
			continue
		var mi := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(float(m["w"]), float(m["h"]))
		mi.mesh = qm
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_texture = tex
		mat.emission_enabled = true
		mat.emission_texture = tex
		mat.emission_energy_multiplier = 0.65
		mat.roughness = 0.72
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
		if tex == null:
			continue
		var mi := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(float(dec["w"]), float(dec["h"]))
		mi.mesh = qm
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_texture = tex
		mat.roughness = 0.65
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(float(dec["x"]), float(dec["y"]), float(dec["z"]))
		mi.rotation.x = -PI * 0.5
		holder.add_child(mi)


func _build_neon_signs(signs: Array) -> void:
	var holder := Node3D.new()
	holder.name = "HDRNeonSigns"
	add_child(holder)

	for ns in signs:
		var root := Node3D.new()
		root.position = Vector3(float(ns["x"]), float(ns["y"]), float(ns["z"]))
		root.rotation.y = float(ns.get("rot_y", 0.0))

		var back := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(float(ns["w"]) + 0.16, float(ns["h"]) + 0.16, 0.14)
		back.mesh = bm
		var back_mat := StandardMaterial3D.new()
		back_mat.albedo_color = Color(0.04, 0.06, 0.09)
		back.material_override = back_mat
		root.add_child(back)

		var main_col := Color(str(ns.get("main_color", "#00f0ff")))
		var border := MeshInstance3D.new()
		var bdm := BoxMesh.new()
		bdm.size = Vector3(float(ns["w"]) + 0.08, float(ns["h"]) + 0.08, 0.04)
		border.mesh = bdm
		border.material_override = _make_neon(main_col, 2.2)
		border.position = Vector3(0, 0, 0.06)
		root.add_child(border)

		var lbl := Label3D.new()
		lbl.text = "%s\n%s" % [str(ns.get("title", "")), str(ns.get("subtitle", ""))]
		lbl.pixel_size = 0.0085
		lbl.font_size = 56
		lbl.modulate = main_col * 2.4
		lbl.outline_modulate = Color(str(ns.get("accent_color", "#ff208c")))
		lbl.outline_size = 8
		lbl.position = Vector3(0, 0, 0.10)
		root.add_child(lbl)
		holder.add_child(root)


func _build_street_lamps(lamps: Array, metal_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "StreetLamps"
	add_child(holder)
	var cone_shader := load("res://shaders/volumetric_rain_cone.gdshader")

	for l in lamps:
		var lx: float = float(l["x"]) + float(l["arm_x"]) * float(l["arm_len"])
		var ly: float = float(l["floor_y"]) + float(l["height"])
		var lz: float = float(l["z"]) + float(l["arm_z"]) * float(l["arm_len"])
		var col := Color(str(l.get("color", "#ffaa48")))

		if not bool(l.get("ceiling_mount", false)):
			var pole := MeshInstance3D.new()
			var pm := CylinderMesh.new()
			pm.top_radius = 0.07
			pm.bottom_radius = 0.11
			pm.height = float(l["height"])
			pole.mesh = pm
			pole.material_override = metal_mat
			pole.position = Vector3(float(l["x"]), float(l["floor_y"]) + float(l["height"]) * 0.5, float(l["z"]))
			holder.add_child(pole)

		var bulb := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.18
		bulb.mesh = sm
		bulb.material_override = _make_neon(col, 4.2)
		bulb.position = Vector3(lx, ly, lz)
		holder.add_child(bulb)

		# Volumetric Rain-Lit Light Cone under every streetlamp!
		var cone := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.22
		cm.bottom_radius = float(l.get("cone_radius", 3.4))
		cm.height = float(l["height"]) - 0.15
		cm.cap_top = false
		cm.cap_bottom = false
		cone.mesh = cm
		var cmat := ShaderMaterial.new()
		cmat.shader = cone_shader
		cmat.set_shader_parameter("cone_color", col)
		cmat.set_shader_parameter("opacity", float(l.get("cone_opacity", 0.19)))
		cone.material_override = cmat
		cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cone.position = Vector3(lx, float(l["floor_y"]) + (float(l["height"]) - 0.15) * 0.5, lz)
		holder.add_child(cone)

		if bool(l.get("with_light", true)):
			var light := OmniLight3D.new()
			light.light_color = col
			light.light_energy = 2.8
			light.omni_range = 25.0
			light.shadow_enabled = false
			light.position = Vector3(lx, ly - 0.35, lz)
			holder.add_child(light)


func _build_skyline(tower_mat: Material, cyan_mat: Material, mag_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "MetropolisSkyline"
	add_child(holder)

	var towers := [
		[-68, -66, 14, 58], [-32, -74, 16, 72], [8, -78, 18, 84], [46, -70, 15, 64], [74, -56, 14, 60],
		[76, -16, 16, 76], [72, 22, 15, 68], [68, 62, 16, 62],
		[32, 74, 17, 70], [-6, 78, 19, 82], [-42, 72, 15, 64], [-72, 56, 14, 58],
		[-76, 14, 16, 74], [-74, -26, 15, 66]
	]
	for t in towers:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var h: float = float(t[3]) + 20.0
		bm.size = Vector3(float(t[2]), h, float(t[2]))
		mi.mesh = bm
		mi.position = Vector3(float(t[0]), h * 0.5 - 20.0, float(t[1]))
		mi.material_override = tower_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(mi)

		var cap := MeshInstance3D.new()
		var cm := BoxMesh.new()
		cm.size = Vector3(float(t[2]) + 0.8, 0.9, float(t[2]) + 0.8)
		cap.mesh = cm
		cap.position = Vector3(float(t[0]), float(t[3]) + 0.45, float(t[1]))
		cap.material_override = cyan_mat
		cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(cap)

	# Iconic glowing futuristic ring halo in the overcast skyline
	var halo := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 90.0
	tm.outer_radius = 92.2
	halo.mesh = tm
	halo.material_override = mag_mat
	halo.position = Vector3(0, 36, -65)
	halo.rotation.x = 0.42
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(halo)


func _build_storm_clouds_and_lightning() -> void:
	_cloud_group = Node3D.new()
	_cloud_group.name = "StormClouds"
	add_child(_cloud_group)

	var cmat := StandardMaterial3D.new()
	cmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cmat.albedo_color = Color(0.28, 0.34, 0.42, 0.55)

	for i in 18:
		var mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = randf_range(16.0, 28.0)
		sm.height = sm.radius * 0.55
		sm.radial_segments = 10
		sm.rings = 5
		mi.mesh = sm
		mi.material_override = cmat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ang: float = (float(i) / 18.0) * TAU + randf_range(-0.2, 0.2)
		var dist: float = randf_range(35.0, 95.0)
		mi.position = Vector3(cos(ang) * dist, randf_range(36.0, 52.0), sin(ang) * dist)
		_cloud_group.add_child(mi)

	# Forked sky lightning bolt mesh (shown briefly on lightning strikes!)
	_lightning_bolt = MeshInstance3D.new()
	_lightning_bolt.material_override = _make_neon(Color(0.84, 0.94, 1.0), 8.5)
	_lightning_bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lightning_bolt.visible = false
	add_child(_lightning_bolt)


func _trigger_lightning_bolt() -> void:
	if _lightning_bolt == null:
		return
	var ang: float = randf_range(0.0, TAU)
	var dist: float = randf_range(42.0, 82.0)
	var top := Vector3(cos(ang) * dist, 56.0, sin(ang) * dist)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev := top
	for step in 9:
		var nxt := prev + Vector3(randf_range(-4.5, 4.5), -5.2, randf_range(-4.5, 4.5))
		var w := Vector3(0.45 * (1.0 - float(step) / 11.0), 0.0, 0.0)
		_add_quad(st, prev - w, prev + w, nxt + w, nxt - w)
		prev = nxt
	_lightning_bolt.mesh = st.commit()
	_lightning_bolt.visible = true


func _build_rain_system() -> void:
	rain_particles = GPUParticles3D.new()
	rain_particles.name = "RainParticles"
	rain_particles.amount = 700 if GameConfig.is_mobile else 1450
	rain_particles.lifetime = 1.35
	rain_particles.visibility_aabb = AABB(Vector3(-32, -20, -32), Vector3(64, 40, 64))

	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pmat.emission_box_extents = Vector3(26.0, 1.0, 26.0)
	pmat.direction = Vector3(0.08, -1.0, 0.05)
	pmat.spread = 3.0
	pmat.initial_velocity_min = 18.0
	pmat.initial_velocity_max = 24.0
	pmat.gravity = Vector3.ZERO
	rain_particles.process_material = pmat

	var drop := BoxMesh.new()
	drop.size = Vector3(0.018, 0.62, 0.018)
	var dmat := StandardMaterial3D.new()
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dmat.albedo_color = Color(0.84, 0.92, 1.0, 0.36)
	drop.material = dmat
	rain_particles.draw_pass_1 = drop
	rain_particles.position = Vector3(0, 18, 0)
	add_child(rain_particles)


func update_weather(delta: float, cam_pos: Vector3) -> void:
	if rain_particles:
		rain_particles.global_position = Vector3(cam_pos.x, cam_pos.y + 15.0, cam_pos.z)
	if _cloud_group:
		_cloud_group.rotate_y(delta * 0.006)

	_lightning_timer -= delta
	if _lightning_timer <= 0.0:
		_lightning_timer = randf_range(7.0, 15.0)
		_lightning_flash = 1.0
		_trigger_lightning_bolt()
		AudioManager.play_sfx("thunder", -6.5, 0.12)

	if _lightning_flash > 0.0:
		_lightning_flash = maxf(0.0, _lightning_flash - delta * 3.6)
		if _lightning_bolt:
			_lightning_bolt.visible = _lightning_flash > 0.55
		if sun_light:
			sun_light.light_energy = _base_sun_energy + _lightning_flash * 2.8


func reset_round_glass() -> void:
	for pane in glass_panes:
		pane.reset_pane(_shared_glass_mat)


func apply_explosion_to_glass(origin: Vector3, radius: float, peak_dmg: float) -> void:
	for pane in glass_panes:
		if pane.is_broken:
			continue
		var d: float = pane.global_position.distance_to(origin)
		if d < radius:
			var dmg: float = peak_dmg * (1.0 - d / radius)
			pane.apply_bullet_damage(pane.global_position, dmg)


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
