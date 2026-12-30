extends StaticBody3D
class_name ShatterGlassPane
## Exact 1:1 Native Godot 4 Port of Web Single-Sheet Localized Glass Fracturing & Real Area Shattering (map-fx.js):
## - Intact panes share 1 lightweight material (zero extra texture memory until damaged!)
## - On first impact, allocates a per-pane dynamic RGBA Image + ImageTexture seeded from exact web glass_albedo.png
## - Draws strictly localized fracture rays, dark refraction shadows, specular white cracks, spiderweb rings & entry chip
## - Clusters nearby impacts (0.62m bullets / 1.25m blasts); significant damage punches real JAGGED POLYGONAL HOLES (alpha=0)
##   with dark+white broken-glass rim bevels and rim stress cracks!
## - Exact 2D point-in-polygon hole testing (`is_point_in_hole`) lets bullets pass cleanly through punched holes!
## - Small panes / cover barriers / car windows blow out completely into jagged frame teeth and disable collision!

var pane_id: String = "glass"
var glass_tag: String = "glass_wall"
var axis: String = "z"
var facing: int = 1
var span_u: float = 2.0
var span_v: float = 2.0
var max_hp: float = 130.0
var total_damage: float = 0.0
var impact_count: int = 0
var destroyed_area: float = 0.0
var fully_destroyed: bool = false

# Backward-compatible aliases used by tests / callers
var hp: float:
	get: return maxf(0.0, max_hp - total_damage)
var is_broken: bool:
	get: return fully_destroyed

var _mesh_inst: MeshInstance3D = null
var _col_shape: CollisionShape3D = null
var _dyn_img: Image = null
var _dyn_tex: ImageTexture = null
var _dyn_mat: StandardMaterial3D = null
var _img_w: int = 128
var _img_h: int = 128

var damage_zones: Array[Dictionary] = [] # {lu, lv, damage, hits, shattered, hole_r}
var holes: Array[Dictionary] = []        # {lu, lv, radius_m, poly: Array[Vector2], is_full}

static var _base_glass_img: Image = null


static func _get_base_glass_img() -> Image:
	if _base_glass_img == null:
		var path := "res://assets/textures/glass_albedo.png"
		if ResourceLoader.exists(path):
			var tex = ResourceLoader.load(path)
			if tex is Texture2D:
				_base_glass_img = tex.get_image()
				if _base_glass_img and _base_glass_img.is_compressed():
					_base_glass_img.decompress()
				if _base_glass_img:
					_base_glass_img.convert(Image.FORMAT_RGBA8)
	return _base_glass_img


func setup(p_axis: String, p_span_u: float, p_span_v: float, p_max_hp: float, shared_base_mat: Material, p_id: String = "glass", p_tag: String = "glass_wall", p_facing: int = 1) -> void:
	pane_id = p_id
	glass_tag = p_tag
	axis = p_axis
	facing = p_facing
	span_u = maxf(0.1, p_span_u)
	span_v = maxf(0.1, p_span_v)
	max_hp = maxf(40.0, p_max_hp)
	total_damage = 0.0
	impact_count = 0
	destroyed_area = 0.0
	fully_destroyed = false

	_mesh_inst = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(span_u, span_v)
	_mesh_inst.mesh = quad
	_mesh_inst.material_override = shared_base_mat
	_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_inst.layers = 1 << 2 # Layer 3: visible to main camera, skipped by planar reflections!
	add_child(_mesh_inst)

	_col_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(span_u, span_v, 0.08)
	_col_shape.shape = box
	add_child(_col_shape)
	add_to_group("shatter_glass")


func _world_to_local_meters(world_pos: Vector3) -> Vector2:
	var lp: Vector3 = to_local(world_pos)
	var u: float = clampf((lp.x / span_u) + 0.5, 0.015, 0.985)
	var v: float = clampf(0.5 - (lp.y / span_v), 0.015, 0.985)
	return Vector2(u * span_u, v * span_v)


func is_point_in_hole(world_pos: Vector3) -> bool:
	if fully_destroyed:
		return true
	if holes.is_empty():
		return false
	var pt := _world_to_local_meters(world_pos)
	for h in holes:
		var poly: Array = h["poly"]
		if _point_in_poly(pt.x, pt.y, poly):
			return true
	return false


func _point_in_poly(px: float, py: float, poly: Array) -> bool:
	var inside: bool = false
	var n: int = poly.size()
	if n < 3:
		return false
	var j: int = n - 1
	for i in n:
		var pi: Vector2 = poly[i]
		var pj: Vector2 = poly[j]
		if ((pi.y > py) != (pj.y > py)) and (px < (pj.x - pi.x) * (py - pi.y) / ((pj.y - pi.y) + 1e-6) + pi.x):
			inside = not inside
		j = i
	return inside


func apply_bullet_damage(world_hit_pos: Vector3, damage: float, is_explosion: bool = false) -> Dictionary:
	if fully_destroyed:
		return {"shattered": false, "fully_destroyed": true, "shard_count": 0}

	_ensure_dynamic_surface()
	impact_count += 1
	total_damage += damage

	var lm := _world_to_local_meters(world_hit_pos)
	var lu: float = lm.x
	var lv: float = lm.y
	var px_per_u: float = float(_img_w) / maxf(0.25, span_u)
	var px_per_v: float = float(_img_h) / maxf(0.25, span_v)
	var cx: float = lu * px_per_u
	var cy: float = lv * px_per_v

	var rng := RandomNumberGenerator.new()
	rng.seed = int(abs(cx * 73856093.0) + abs(cy * 19349663.0) + impact_count * 83492791 + int(damage * 97.0)) | 1

	# Merge into localized damage zone so repeated hits in the SAME spot shatter & punch a jagged hole!
	var merge_dist: float = 1.25 if is_explosion else 0.62
	var zone: Dictionary = {}
	var found_idx: int = -1
	for i in damage_zones.size():
		var z: Dictionary = damage_zones[i]
		if Vector2(float(z["lu"]) - lu, float(z["lv"]) - lv).length() <= merge_dist:
			zone = z
			found_idx = i
			break
	if found_idx == -1:
		zone = {"lu": lu, "lv": lv, "damage": 0.0, "hits": 0, "shattered": false, "hole_r": 0.0}
		damage_zones.append(zone)
		found_idx = damage_zones.size() - 1

	zone["damage"] = float(zone["damage"]) + damage
	zone["hits"] = int(zone["hits"]) + 1
	zone["lu"] = float(zone["lu"]) * 0.72 + lu * 0.28
	zone["lv"] = float(zone["lv"]) * 0.72 + lv * 0.28
	damage_zones[found_idx] = zone

	# Strictly bounded localized fracture radius in world meters (NEVER whole-wall / whole-map!)
	var severity: float = clampf(damage / 42.0, 0.18, 2.6)
	var radius_m: float = minf(1.85, 0.68 + severity * 0.62) if is_explosion else minf(0.92, 0.20 + pow(severity, 0.78) * 0.42)
	var rx_px: float = radius_m * px_per_u
	var ry_px: float = radius_m * px_per_v

	# 1. Subtle localized shatter frosting ONLY inside tight impact radius
	_draw_radial_haze(cx, cy, rx_px * 0.42, ry_px * 0.42, minf(0.55, 0.26 + severity * 0.10))

	# 2. Tight jagged bullet entry chip
	var chip_m: float = 0.04 if is_explosion else (0.015 + minf(0.032, severity * 0.012))
	var chip_rx: float = maxf(2.0, chip_m * px_per_u)
	var chip_ry: float = maxf(2.0, chip_m * px_per_v)
	var chip_poly: Array[Vector2] = []
	for i in 7:
		var a: float = (float(i) / 7.0) * TAU + rng.randf_range(-0.18, 0.18)
		var sc: float = rng.randf_range(0.65, 1.30)
		chip_poly.append(Vector2(cx + cos(a) * chip_rx * sc, cy + sin(a) * chip_ry * sc))
	_fill_poly_color(chip_poly, Color(0.05, 0.10, 0.15, 0.85))
	_stroke_poly(chip_poly, Color(0.95, 0.99, 1.0, 0.96), 1.2)

	# 3. Localized Multi-Segment Jagged Radial Fracture Rays
	var ray_count: int = mini(18, int(round((9.0 if is_explosion else 6.0) + severity * 3.8)))
	var ray_angles: Array[float] = []
	for i in ray_count:
		var base_a: float = (float(i) / float(ray_count)) * TAU + rng.randf_range(-0.55, 0.55) * (PI / float(ray_count))
		ray_angles.append(base_a)
		var len_sc: float = rng.randf_range(0.45, 1.0)
		var segs: int = 3 + rng.randi_range(0, 3)
		var pts: Array[Vector2] = [Vector2(cx, cy)]
		var cur := Vector2(cx, cy)
		var cur_a: float = base_a
		for s in segs:
			cur_a += rng.randf_range(-0.18, 0.18)
			var step_f: float = len_sc / float(segs)
			cur += Vector2(cos(cur_a) * rx_px * step_f, sin(cur_a) * ry_px * step_f)
			pts.append(cur)
		# High-contrast dark refraction shadow + bright specular crystal fracture line
		var dark_col := Color(0.03, 0.09, 0.15, 0.88)
		var bright_col := Color(0.96, 1.0, 1.0, 0.99)
		for s in pts.size() - 1:
			_draw_line_aa(pts[s] + Vector2(1.2, 1.2), pts[s + 1] + Vector2(1.2, 1.2), dark_col, 1.7)
			_draw_line_aa(pts[s], pts[s + 1], bright_col, 1.3)

	# 4. Tight Concentric Spiderweb Cross-Cracks
	var ring_count: int = mini(4, int(round(1.0 + severity * 1.15)))
	var web_dark := Color(0.05, 0.12, 0.18, 0.62)
	var web_col := Color(0.94, 0.99, 1.0, 0.92)
	for r_idx in range(1, ring_count + 1):
		var frac: float = (float(r_idx) / (float(ring_count) + 0.75)) * rng.randf_range(0.64, 0.80)
		for i in ray_angles.size():
			if rng.randf() < 0.24:
				continue
			var a0: float = ray_angles[i]
			var a1: float = ray_angles[(i + 1) % ray_angles.size()]
			var r0: float = frac * rng.randf_range(0.86, 1.14)
			var r1: float = frac * rng.randf_range(0.86, 1.14)
			var p0 := Vector2(cx + cos(a0) * rx_px * r0, cy + sin(a0) * ry_px * r0)
			var p1 := Vector2(cx + cos(a1) * rx_px * r1, cy + sin(a1) * ry_px * r1)
			_draw_line_aa(p0 + Vector2(0.8, 0.8), p1 + Vector2(0.8, 0.8), web_dark, 1.2)
			_draw_line_aa(p0, p1, web_col, 1.1)

	# 5. SIGNIFICANT DAMAGE PUNCHES A REAL JAGGED POLYGONAL HOLE OUT OF THE GLASS!
	var shattered_now: bool = false
	var z_dmg: float = float(zone["damage"])
	var should_shatter: bool = (damage >= 35.0 or z_dmg >= 55.0) if is_explosion else (z_dmg >= 60.0)

	if should_shatter and not fully_destroyed:
		var target_hole_r: float = clampf(0.42 + (z_dmg - 32.0) * 0.0085, 0.45, 1.48) if is_explosion else clampf(0.22 + (z_dmg - 52.0) * 0.0046, 0.24, 0.72)
		if not bool(zone["shattered"]) or target_hole_r > float(zone["hole_r"]) + 0.08:
			zone["shattered"] = true
			zone["hole_r"] = target_hole_r
			damage_zones[found_idx] = zone
			shattered_now = true

			var pane_area: float = span_u * span_v
			var is_small_pane: bool = pane_area <= 8.5 or glass_tag == "glass_obstacle" or glass_tag == "car_glass"
			var proj_destroyed: float = destroyed_area + PI * target_hole_r * target_hole_r * 0.82

			if is_small_pane and (proj_destroyed >= pane_area * 0.56 or total_damage >= max_hp * 1.45):
				# Blow out the entire remaining interior, leaving jagged glass teeth clinging to the titanium frame!
				fully_destroyed = true
				_punch_shattered_hole(span_u * 0.5, span_v * 0.5, maxf(span_u, span_v) * 0.5, rng, true)
				if _col_shape:
					_col_shape.disabled = true
			else:
				_punch_shattered_hole(float(zone["lu"]), float(zone["lv"]), target_hole_r, rng, false)
	else:
		_recut_all_holes()

	_dyn_tex.update(_dyn_img)

	var shard_count: int = mini(22, int(round(3.0 + damage / 14.0 + (9.0 if shattered_now else 0.0) + (8.0 if fully_destroyed else 0.0))))
	AudioManager.play_glass(shattered_now or fully_destroyed, world_hit_pos)
	return {
		"shattered": shattered_now,
		"fully_destroyed": fully_destroyed,
		"shard_count": shard_count
	}


func _punch_shattered_hole(lu: float, lv: float, radius_m: float, rng: RandomNumberGenerator, is_full: bool) -> void:
	var margin: float = 0.07 if is_full else 0.06
	var poly_m: Array[Vector2] = []

	if is_full:
		var w: float = span_u
		var h: float = span_v
		var perim: Array[Vector2] = [
			Vector2(margin, margin),
			Vector2(w * 0.25, margin + rng.randf() * 0.14),
			Vector2(w * 0.50, margin + rng.randf() * 0.12),
			Vector2(w * 0.75, margin + rng.randf() * 0.15),
			Vector2(w - margin, margin),
			Vector2(w - margin - rng.randf() * 0.14, h * 0.34),
			Vector2(w - margin - rng.randf() * 0.16, h * 0.68),
			Vector2(w - margin, h - margin),
			Vector2(w * 0.72, h - margin - rng.randf() * 0.14),
			Vector2(w * 0.48, h - margin - rng.randf() * 0.12),
			Vector2(w * 0.24, h - margin - rng.randf() * 0.15),
			Vector2(margin, h - margin),
			Vector2(margin + rng.randf() * 0.15, h * 0.66),
			Vector2(margin + rng.randf() * 0.13, h * 0.32)
		]
		poly_m = perim
	else:
		var sides: int = 11 + rng.randi_range(0, 4)
		for i in sides:
			var a: float = (float(i) / float(sides)) * TAU + rng.randf_range(-0.37, 0.37) * (PI / float(sides))
			var tooth: float = (1.08 if (i % 2 == 0) else 0.76) + rng.randf_range(-0.13, 0.13)
			var r: float = radius_m * tooth
			var pu: float = clampf(lu + cos(a) * r, margin, span_u - margin)
			var pv: float = clampf(lv + sin(a) * r, margin, span_v - margin)
			poly_m.append(Vector2(pu, pv))

	holes.append({"lu": lu, "lv": lv, "radius_m": radius_m, "poly": poly_m, "is_full": is_full})
	destroyed_area += (span_u * span_v) if is_full else (PI * radius_m * radius_m * 0.82)

	# Draw short radial rim stress cracks & jagged dark+white broken-glass rim bevel around polygon!
	var px_per_u: float = float(_img_w) / maxf(0.25, span_u)
	var px_per_v: float = float(_img_h) / maxf(0.25, span_v)
	var poly_px: Array[Vector2] = []
	for p in poly_m:
		poly_px.append(Vector2(p.x * px_per_u, p.y * px_per_v))

	var center_px := Vector2(lu * px_per_u, lv * px_per_v)
	for i in poly_px.size():
		if rng.randf() < 0.35:
			continue
		var vp := poly_px[i]
		var out_dir := (vp - center_px).normalized()
		if out_dir.length_squared() < 0.01:
			out_dir = Vector2(1.0, 0.0)
		var crack_len: float = rng.randf_range(0.14, 0.34) * ((px_per_u + px_per_v) * 0.5)
		var mid := vp + out_dir.rotated(rng.randf_range(-0.22, 0.22)) * (crack_len * 0.52)
		var end_pt := mid + out_dir.rotated(rng.randf_range(-0.28, 0.28)) * (crack_len * 0.48)
		_draw_line_aa(vp, mid, Color(0.94, 0.99, 1.0, 0.94), 1.3)
		_draw_line_aa(mid, end_pt, Color(0.90, 0.98, 1.0, 0.82), 1.0)

	_stroke_poly(poly_px, Color(0.07, 0.15, 0.21, 0.86), 2.8)
	_stroke_poly(poly_px, Color(0.95, 0.99, 1.0, 0.98), 1.6)
	_recut_all_holes()


func _recut_all_holes() -> void:
	if _dyn_img == null:
		return
	var px_per_u: float = float(_img_w) / maxf(0.25, span_u)
	var px_per_v: float = float(_img_h) / maxf(0.25, span_v)
	for h in holes:
		var poly_m: Array = h["poly"]
		var poly_px: Array[Vector2] = []
		for p in poly_m:
			poly_px.append(Vector2(p.x * px_per_u, p.y * px_per_v))
		_cut_polygon_alpha(poly_px)


func _ensure_dynamic_surface() -> void:
	if _dyn_img != null:
		return
	var max_dim: float = 224.0 if not GameConfig.is_mobile else 160.0
	var scale_px: float = minf(48.0, max_dim / maxf(0.5, maxf(span_u, span_v)))
	_img_w = clampi(int(round(span_u * scale_px)), 80, int(max_dim))
	_img_h = clampi(int(round(span_v * scale_px)), 80, int(max_dim))

	var base := _get_base_glass_img()
	if base != null:
		_dyn_img = base.duplicate()
		_dyn_img.resize(_img_w, _img_h, Image.INTERPOLATE_BILINEAR)
		# Apply base 0.44 translucency cleanly into the RGBA alpha channel
		for y in _img_h:
			for x in _img_w:
				var c := _dyn_img.get_pixel(x, y)
				_dyn_img.set_pixel(x, y, Color(c.r * 0.88, c.g * 0.97, c.b, c.a * 0.44))
	else:
		_dyn_img = Image.create(_img_w, _img_h, false, Image.FORMAT_RGBA8)
		_dyn_img.fill(Color(0.55, 0.80, 0.94, 0.44))

	_dyn_tex = ImageTexture.create_from_image(_dyn_img)
	_dyn_mat = StandardMaterial3D.new()
	_dyn_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_dyn_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_dyn_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_dyn_mat.albedo_texture = _dyn_tex
	_dyn_mat.roughness = 0.06
	_dyn_mat.metallic = 0.24
	_dyn_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_mesh_inst.material_override = _dyn_mat


# ---- Fast Pure-GDScript Localized Glass Rasterizer Helpers ----

func _blend_pixel(x: int, y: int, col: Color) -> void:
	if x < 0 or x >= _img_w or y < 0 or y >= _img_h:
		return
	var dst := _dyn_img.get_pixel(x, y)
	var a := col.a
	var out_a := clampf(dst.a + a * (1.0 - dst.a), 0.0, 1.0)
	var out_r := lerpf(dst.r, col.r, a)
	var out_g := lerpf(dst.g, col.g, a)
	var out_b := lerpf(dst.b, col.b, a)
	_dyn_img.set_pixel(x, y, Color(out_r, out_g, out_b, out_a))


func _draw_radial_haze(cx: float, cy: float, rx: float, ry: float, peak_a: float) -> void:
	if rx < 1.0 or ry < 1.0:
		return
	var x0: int = maxi(0, int(floor(cx - rx)))
	var x1: int = mini(_img_w - 1, int(ceil(cx + rx)))
	var y0: int = maxi(0, int(floor(cy - ry)))
	var y1: int = mini(_img_h - 1, int(ceil(cy + ry)))
	for y in range(y0, y1 + 1):
		var dy: float = (float(y) - cy) / ry
		var dy2: float = dy * dy
		for x in range(x0, x1 + 1):
			var dx: float = (float(x) - cx) / rx
			var d2: float = dx * dx + dy2
			if d2 < 1.0:
				var falloff: float = (1.0 - sqrt(d2))
				_blend_pixel(x, y, Color(0.88, 0.98, 1.0, peak_a * falloff * falloff))


func _draw_line_aa(p0: Vector2, p1: Vector2, col: Color, width: float) -> void:
	var dist: float = p0.distance_to(p1)
	var steps: int = maxi(1, int(ceil(dist * 1.4)))
	var half_w: int = int(floor(width * 0.5))
	for s in range(steps + 1):
		var t: float = float(s) / float(steps)
		var px: int = int(round(lerpf(p0.x, p1.x, t)))
		var py: int = int(round(lerpf(p0.y, p1.y, t)))
		if half_w <= 0:
			_blend_pixel(px, py, col)
		else:
			for oy in range(-half_w, half_w + 1):
				for ox in range(-half_w, half_w + 1):
					var fall: float = 1.0 if (ox == 0 and oy == 0) else 0.55
					_blend_pixel(px + ox, py + oy, Color(col.r, col.g, col.b, col.a * fall))


func _stroke_poly(poly: Array[Vector2], col: Color, width: float) -> void:
	var n: int = poly.size()
	for i in n:
		_draw_line_aa(poly[i], poly[(i + 1) % n], col, width)


func _fill_poly_color(poly: Array[Vector2], col: Color) -> void:
	if poly.size() < 3:
		return
	var min_y: float = 1e9; var max_y: float = -1e9
	for p in poly:
		min_y = minf(min_y, p.y); max_y = maxf(max_y, p.y)
	var y0: int = maxi(0, int(floor(min_y)))
	var y1: int = mini(_img_h - 1, int(ceil(max_y)))
	for y in range(y0, y1 + 1):
		var xs := _scanline_intersections(poly, float(y) + 0.5)
		var idx: int = 0
		while idx + 1 < xs.size():
			var x0: int = maxi(0, int(floor(xs[idx])))
			var x1: int = mini(_img_w - 1, int(ceil(xs[idx + 1])))
			for x in range(x0, x1 + 1):
				_blend_pixel(x, y, col)
			idx += 2


func _cut_polygon_alpha(poly: Array[Vector2]) -> void:
	if poly.size() < 3:
		return
	var min_y: float = 1e9; var max_y: float = -1e9
	for p in poly:
		min_y = minf(min_y, p.y); max_y = maxf(max_y, p.y)
	var y0: int = maxi(0, int(floor(min_y)))
	var y1: int = mini(_img_h - 1, int(ceil(max_y)))
	var zero := Color(0.0, 0.0, 0.0, 0.0)
	for y in range(y0, y1 + 1):
		var xs := _scanline_intersections(poly, float(y) + 0.5)
		var idx: int = 0
		while idx + 1 < xs.size():
			var x0: int = maxi(0, int(ceil(xs[idx])))
			var x1: int = mini(_img_w - 1, int(floor(xs[idx + 1])))
			for x in range(x0, x1 + 1):
				_dyn_img.set_pixel(x, y, zero)
			idx += 2


func _scanline_intersections(poly: Array[Vector2], sy: float) -> Array[float]:
	var xs: Array[float] = []
	var n: int = poly.size()
	var j: int = n - 1
	for i in n:
		var pi: Vector2 = poly[i]
		var pj: Vector2 = poly[j]
		if (pi.y <= sy and pj.y > sy) or (pj.y <= sy and pi.y > sy):
			var ix: float = pi.x + (sy - pi.y) / (pj.y - pi.y) * (pj.x - pi.x)
			xs.append(ix)
		j = i
	xs.sort()
	return xs


func reset_pane(shared_base_mat: Material) -> void:
	fully_destroyed = false
	total_damage = 0.0
	impact_count = 0
	destroyed_area = 0.0
	damage_zones.clear()
	holes.clear()
	_dyn_img = null
	_dyn_tex = null
	_dyn_mat = null
	if _mesh_inst:
		_mesh_inst.visible = true
		_mesh_inst.material_override = shared_base_mat
	if _col_shape:
		_col_shape.disabled = false
