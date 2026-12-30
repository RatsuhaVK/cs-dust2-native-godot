extends Node3D
class_name Dust2World
## Builds the canonical de_dust2 level natively in Godot 4 from res://data/dust2_map.json
## with Vulkan PBR wet cracked asphalt, SSR/ReflectionProbe, single-sheet shatterable glass,
## volumetric streetlamps, HDR neon signs, overcast stormy daylight sky, periodic lightning & 3D rain.

var map_data: Dictionary = {}
var spawns: Dictionary = {"CT": [], "T": []}
var bombsites: Dictionary = {}
var radar_walls: Array = []
var glass_panes: Array[ShatterGlassPane] = []

var world_env: WorldEnvironment = null
var sun_light: DirectionalLight3D = null
var rain_particles: GPUParticles3D = null
var _shared_glass_mat: StandardMaterial3D = null
var _lightning_timer: float = 6.5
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

	_setup_environment_and_sky()
	var mats := _create_pbr_materials()
	_build_solids(parsed.get("solids", []), mats)
	_build_ramps(parsed.get("ramps", []), mats["asphalt"])
	_build_glass_panes(parsed.get("glass_panes", []), mats["glass"])
	_build_doors(parsed.get("doors", []), mats["door"], mats["neon_cyan"])
	_build_neon_signs(parsed.get("neon_signs", []))
	_build_street_lamps(parsed.get("street_lamps", []), mats["metal"])
	_build_skyline(mats["tower"], mats["neon_cyan"])
	_build_rain_system()

	GameConfig.bind_scene_rendering(world_env, sun_light)


func _setup_environment_and_sky() -> void:
	world_env = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.28, 0.35, 0.44)
	sky_mat.sky_horizon_color = Color(0.56, 0.64, 0.72)
	sky_mat.ground_bottom_color = Color(0.18, 0.21, 0.26)
	sky_mat.ground_horizon_color = Color(0.45, 0.52, 0.60)
	sky_mat.sun_angle_max = 18.0
	sky.sky_material = sky_mat
	env.sky = sky

	# ACES Filmic Cinema Grading + Soft HDR Bloom + Overcast Mist + Native SSR
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.06
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.12
	env.fog_enabled = true
	env.fog_light_color = Color(0.52, 0.60, 0.69)
	env.fog_density = 0.0042
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.68, 0.76, 0.85)
	env.glow_enabled = true
	env.glow_bloom = 0.22
	env.glow_hdr_threshold = 1.05
	env.ssr_enabled = true
	env.ssr_max_steps = 48
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 1.6
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 1.06

	world_env.environment = env
	add_child(world_env)

	# Overcast daylight sun breaking through rain clouds
	sun_light = DirectionalLight3D.new()
	sun_light.light_color = Color(1.0, 0.96, 0.90)
	sun_light.light_energy = _base_sun_energy
	sun_light.shadow_enabled = true
	sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun_light.directional_shadow_max_distance = 110.0
	sun_light.rotation_degrees = Vector3(-52.0, 32.0, 0.0)
	add_child(sun_light)

	# Global ReflectionProbe so Android/Mobile & Low mode still get crisp wet road reflections!
	var probe := ReflectionProbe.new()
	probe.size = Vector3(135.0, 40.0, 135.0)
	probe.position = Vector3(0.0, 12.0, 0.0)
	probe.intensity = 0.95
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	add_child(probe)


func _create_pbr_materials() -> Dictionary:
	var asphalt := ShaderMaterial.new()
	asphalt.shader = load("res://shaders/wet_cracked_asphalt.gdshader")

	var wall := StandardMaterial3D.new()
	wall.albedo_color = Color(0.64, 0.59, 0.51)
	wall.roughness = 0.78
	wall.metallic = 0.04

	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.42, 0.46, 0.52)
	concrete.roughness = 0.68
	concrete.metallic = 0.10

	var crate := StandardMaterial3D.new()
	crate.albedo_color = Color(0.56, 0.40, 0.24)
	crate.roughness = 0.76

	var container := StandardMaterial3D.new()
	container.albedo_color = Color(0.18, 0.34, 0.48)
	container.roughness = 0.46
	container.metallic = 0.62

	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.20, 0.23, 0.28)
	metal.roughness = 0.38
	metal.metallic = 0.72

	var door := StandardMaterial3D.new()
	door.albedo_color = Color(0.16, 0.20, 0.25)
	door.roughness = 0.34
	door.metallic = 0.75

	var neon_cyan := StandardMaterial3D.new()
	neon_cyan.albedo_color = Color(0.05, 0.95, 1.0)
	neon_cyan.emission_enabled = true
	neon_cyan.emission = Color(0.0, 0.92, 1.0)
	neon_cyan.emission_energy_multiplier = 2.6

	var tower := StandardMaterial3D.new()
	tower.albedo_color = Color(0.20, 0.25, 0.33)
	tower.roughness = 0.52
	tower.metallic = 0.28

	_shared_glass_mat = StandardMaterial3D.new()
	_shared_glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shared_glass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shared_glass_mat.albedo_color = Color(0.56, 0.78, 0.92, 0.30)
	_shared_glass_mat.roughness = 0.08
	_shared_glass_mat.metallic = 0.08

	return {
		"asphalt": asphalt,
		"wall": wall,
		"concrete": concrete,
		"crate": crate,
		"container": container,
		"metal": metal,
		"door": door,
		"neon_cyan": neon_cyan,
		"tower": tower,
		"glass": _shared_glass_mat
	}


func _pick_material_for_tag(tag: String, mats: Dictionary) -> Material:
	match tag:
		"floor", "road", "ground":
			return mats["asphalt"]
		"crate":
			return mats["crate"]
		"container":
			return mats["container"]
		"trim", "mullion", "car", "metal":
			return mats["metal"]
		"ceiling", "platform":
			return mats["concrete"]
		_:
			return mats["wall"]


func _build_solids(solids: Array, mats: Dictionary) -> void:
	var static_body := StaticBody3D.new()
	static_body.name = "Dust2StaticGeometry"
	add_child(static_body)

	for s in solids:
		var sx: float = maxf(0.04, float(s["max_x"]) - float(s["min_x"]))
		var sy: float = maxf(0.04, float(s["max_y"]) - float(s["min_y"]))
		var sz: float = maxf(0.04, float(s["max_z"]) - float(s["min_z"]))
		var center := Vector3(
			(float(s["min_x"]) + float(s["max_x"])) * 0.5,
			(float(s["min_y"]) + float(s["max_y"])) * 0.5,
			(float(s["min_z"]) + float(s["max_z"])) * 0.5
		)
		var tag: String = str(s.get("tag", "wall"))

		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(sx, sy, sz)
		mi.mesh = bm
		mi.position = center
		mi.material_override = _pick_material_for_tag(tag, mats)
		static_body.add_child(mi)

		if not bool(s.get("no_collide", false)):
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

		# Top walkable sloped deck + side walls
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
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
	st.add_vertex(a)
	st.add_vertex(c)
	st.add_vertex(d)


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
		back_mat.albedo_color = Color(0.05, 0.07, 0.10)
		back.material_override = back_mat
		root.add_child(back)

		var lbl := Label3D.new()
		lbl.text = "%s\n%s" % [str(ns.get("title", "")), str(ns.get("subtitle", ""))]
		lbl.pixel_size = 0.0085
		lbl.font_size = 56
		lbl.modulate = Color(str(ns.get("main_color", "#00f0ff"))) * 2.2
		lbl.outline_modulate = Color(str(ns.get("accent_color", "#ff208c")))
		lbl.outline_size = 8
		lbl.position = Vector3(0, 0, 0.09)
		root.add_child(lbl)
		holder.add_child(root)


func _build_street_lamps(lamps: Array, metal_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "StreetLamps"
	add_child(holder)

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
		var bmat := StandardMaterial3D.new()
		bmat.albedo_color = col
		bmat.emission_enabled = true
		bmat.emission = col
		bmat.emission_energy_multiplier = 4.0
		bulb.material_override = bmat
		bulb.position = Vector3(lx, ly, lz)
		holder.add_child(bulb)

		if bool(l.get("with_light", true)):
			var light := OmniLight3D.new()
			light.light_color = col
			light.light_energy = 2.6
			light.omni_range = 24.0
			light.shadow_enabled = false
			light.position = Vector3(lx, ly - 0.35, lz)
			holder.add_child(light)


func _build_skyline(tower_mat: Material, neon_mat: Material) -> void:
	var holder := Node3D.new()
	holder.name = "MetropolisSkyline"
	add_child(holder)

	var towers := [
		[-68, -66, 14, 58], [-32, -74, 16, 72], [8, -78, 18, 84], [46, -70, 15, 64],
		[76, -16, 16, 76], [72, 22, 15, 68], [32, 74, 17, 70], [-6, 78, 19, 82],
		[-42, 72, 15, 64], [-76, 14, 16, 74], [-74, -26, 15, 66]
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
		cm.size = Vector3(float(t[2]) + 0.6, 0.8, float(t[2]) + 0.6)
		cap.mesh = cm
		cap.position = Vector3(float(t[0]), float(t[3]) + 0.4, float(t[1]))
		cap.material_override = neon_mat
		cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(cap)


func _build_rain_system() -> void:
	rain_particles = GPUParticles3D.new()
	rain_particles.name = "RainParticles"
	rain_particles.amount = 650 if GameConfig.is_mobile else 1400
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

	# Periodic storm lightning flash + distant thunder
	_lightning_timer -= delta
	if _lightning_timer <= 0.0:
		_lightning_timer = randf_range(7.5, 16.5)
		_lightning_flash = 1.0
		AudioManager.play_sfx("thunder", -9.0, 0.14)

	if _lightning_flash > 0.0:
		_lightning_flash = maxf(0.0, _lightning_flash - delta * 3.8)
		if sun_light:
			sun_light.light_energy = _base_sun_energy + _lightning_flash * 2.4


func reset_round_glass() -> void:
	for pane in glass_panes:
		pane.reset_pane(_shared_glass_mat)


static func get_callout(pos: Vector3) -> String:
	var x := pos.x
	var y := pos.y
	var z := pos.z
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
