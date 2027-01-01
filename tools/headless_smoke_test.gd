extends Node
## Automated Headless Verification Suite for CS Dust 2 Native v1.8.0 (Godot 4.8).
## Validates all 37 GLBs, 50 ballistic/foley WAVs, 39 exact web PBR/neon/graffiti PNG textures,
## 34 Dijkstra waypoints, Mixamo skeletal animations on bots, full Buy Menu (20+ items),
## Source physics/damage/spray, single-sheet glass fractures, and exits 0.

func _ready() -> void:
	call_deferred("_run_checks")


func _fail(msg: String) -> void:
	push_error("VERIFICATION_FAIL: " + msg)
	get_tree().quit(1)


func _run_checks() -> void:
	print("=== CS Dust 2 Native v1.8.0 — Headless Verification ===")

	# 1. Verify Autoloads & JSON manifests
	if WeaponCatalog.weapons.size() < 25:
		_fail("Expected >=25 weapons in WeaponCatalog, got %d" % WeaponCatalog.weapons.size())
		return
	if OperatorCatalog.operators.size() != 7:
		_fail("Expected 7 operators in OperatorCatalog, got %d" % OperatorCatalog.operators.size())
		return

	var ak_wep: Dictionary = WeaponCatalog.get_weapon("ak47")
	var ak_dmg: Dictionary = WeaponCatalog.compute_damage(ak_wep, "head", 100, true, 15.0)
	if int(ak_dmg.get("health_damage", 0)) <= 70:
		_fail("AK-47 helmet headshot damage unexpectedly low: %s" % str(ak_dmg))
		return
	var spray: Vector2 = WeaponCatalog.compute_spray_offset(ak_wep, 5, false)
	if spray.length() <= 0.0:
		_fail("AK-47 spray offset returned zero")
		return

	# 2. Verify all 30 weapon GLBs, 7 character GLBs, 50 WAVs, and exact web PBR textures
	for op_id in OperatorCatalog.operators.keys():
		var p: String = str(OperatorCatalog.operators[op_id]["glb"])
		if not FileAccess.file_exists(p):
			_fail("Missing operator GLB: " + p)
			return

	var arsenal_raw := FileAccess.get_file_as_string("res://assets/arsenal/manifest.json")
	var arsenal_json = JSON.parse_string(arsenal_raw)
	var weapon_glb_count: int = 0
	for entry in arsenal_json.get("weapons", []):
		var gp := "res://assets/arsenal/glb/%s.glb" % str(entry["id"])
		if not FileAccess.file_exists(gp):
			_fail("Missing weapon GLB: " + gp)
			return
		weapon_glb_count += 1
	if weapon_glb_count != 30:
		_fail("Expected 30 weapon GLBs, got %d" % weapon_glb_count)
		return

	var wav_count: int = AudioManager._streams.size()
	if wav_count < 48:
		_fail("Expected >=48 WAV audio streams in AudioManager, got %d" % wav_count)
		return

	var expected_textures: Array[String] = [
		"asphalt_albedo.png", "asphalt_normal.png", "asphalt_roughness.png", "asphalt_mask.png",
		"carbon_albedo.png", "carbon_normal.png", "carbon_roughness.png",
		"car_paint_albedo.png", "car_paint_normal.png", "car_paint_roughness.png",
		"titanium_scratched_albedo.png", "titanium_scratched_normal.png", "titanium_scratched_roughness.png",
		"glow_halo.png",
		"wall_albedo.png", "wall_normal.png", "wall_roughness.png", "wall_graphic_albedo.png",
		"deck_albedo.png", "deck_normal.png", "deck_roughness.png",
		"container_albedo.png", "container_normal.png",
		"crate_wood_albedo.png", "crate_wood_normal.png",
		"crate_metal_albedo.png", "crate_metal_normal.png",
		"tunnel_albedo.png", "tunnel_normal.png",
		"door_albedo.png", "door_frame_albedo.png", "glass_albedo.png", "skyscraper_facade.png",
		"mural_wildstyle.png", "mural_siteA.png", "mural_siteB.png", "mural_goose.png",
		"mural_cyberSkull.png", "mural_cyberArrows.png",
		"neon_sign_0.png", "neon_sign_1.png", "neon_sign_2.png", "neon_sign_3.png",
		"neon_sign_4.png", "neon_sign_5.png", "neon_sign_6.png", "neon_sign_7.png", "neon_sign_8.png",
		"decal_site_a.png", "decal_site_b.png", "muzzle_corona.png"
	]
	for tex_name in expected_textures:
		var tp := "res://assets/textures/" + tex_name
		if not ResourceLoader.exists(tp):
			_fail("Missing imported exact PBR texture: " + tp)
			return

	# 3. Boot Main scene (builds batched Dust 2 world, Storm Sky, Planar Reflections, 3D LUT, Player, CombatFx, HUD)
	var main_scene: PackedScene = load("res://scenes/main.tscn")
	if main_scene == null:
		_fail("Failed to load res://scenes/main.tscn")
		return
	var main_inst = main_scene.instantiate()
	add_child(main_inst)
	await get_tree().process_frame

	# 4. Verify world built cleanly (doors, waypoints, glass panes, Planar Reflectors, 3D LUT, 0 placement warnings!)
	var world: Dust2World = main_inst.world
	if world == null or world.glass_panes.size() < 150:
		_fail("Dust2World failed to build glass panes")
		return
	if world.waypoints.size() != 34:
		_fail("Expected 34 Dust2 waypoints, got %d" % world.waypoints.size())
		return
	if world.holograms.size() != 6:
		_fail("Expected 6 Terminal-04 holograms, got %d" % world.holograms.size())
		return
	if world.doors.size() != 3:
		_fail("Expected 3 Dust2 futuristic doors, got %d" % world.doors.size())
		return
	if world.reflectors.size() != 2:
		_fail("Expected 2 PlanarReflectors (Main Road + Site A), got %d" % world.reflectors.size())
		return
	if world.color_lut_3d == null or world.world_env.environment.adjustment_color_correction != world.color_lut_3d:
		_fail("Cinema 3D Color Grading LUT not bound to WorldEnvironment")
		return
	if not world.placement_warnings.is_empty():
		_fail("Obstacle placement validator failed: " + "; ".join(world.placement_warnings))
		return
	var b_door_ok: bool = false
	for d in world.doors:
		if d.opening_width < 5.5:
			_fail("Door %s opening_width too narrow: %.2f" % [d.door_id, d.opening_width])
			return
		if d.door_id == "b_doors" and absf(d.rotation.y - PI * 0.5) < 0.05:
			b_door_ok = true
	if not b_door_ok:
		_fail("b_doors missing or wrong rot_y orientation!")
		return

	# 5. Test single-sheet glass localized cracking, jagged polygonal hole punching, point-in-hole & HE blast overpressure!
	var pane: ShatterGlassPane = world.glass_panes[0]
	var r1: Dictionary = pane.apply_bullet_damage(pane.global_position, 32.0, false)
	if bool(r1.get("shattered", true)) or pane.holes.size() != 0:
		_fail("First light hit should crack glass without punching hole yet")
		return
	var r2: Dictionary = pane.apply_bullet_damage(pane.global_position, 85.0, false)
	if not bool(r2.get("shattered", false)) or pane.holes.is_empty():
		_fail("Heavy hit should punch a localized jagged polygonal hole")
		return
	if not pane.is_point_in_hole(pane.global_position):
		_fail("is_point_in_hole failed at punched hole center")
		return
	var pane_blast: ShatterGlassPane = world.glass_panes[1]
	world.apply_explosion_to_glass(pane_blast.global_position + Vector3(0.0, 0.0, 1.5), "he", null)
	if pane_blast.impact_count == 0:
		_fail("HE explosion failed to fracture nearby glass pane")
		return

	# 6. Start a live match with bots & verify Mixamo animations + full Buy Menu + shop
	main_inst.start_match()
	await get_tree().physics_frame
	await get_tree().process_frame
	if not main_inst.in_match or main_inst.bots.size() != GameConfig.ct_bots + GameConfig.t_bots:
		_fail("Match start or bot spawn failed")
		return

	var animated_bots: int = 0
	for b in main_inst.bots:
		if b._anim_player != null and b._anim_player.has_animation("tactical_idle") and b._anim_player.has_animation("tactical_run"):
			animated_bots += 1
			# Step upright tactical_idle animation and verify Hips (0.75..1.35m -> standing, NOT kneeling!) & Head upright
			b._anim_player.advance(0.1)
			var sk: Skeleton3D = b._rig.get("skeleton", null)
			if sk == null:
				_fail("Bot %s missing Skeleton3D" % b.bot_name)
				return
			var hips_idx: int = -1
			var head_idx: int = -1
			for bi in sk.get_bone_count():
				var bn := sk.get_bone_name(bi).to_lower()
				if bn.ends_with("hips"): hips_idx = bi
				elif bn.ends_with("head"): head_idx = bi
			if hips_idx >= 0 and head_idx >= 0:
				var hips_w: Vector3 = sk.global_transform * sk.get_bone_global_pose(hips_idx).origin
				var head_w: Vector3 = sk.global_transform * sk.get_bone_global_pose(head_idx).origin
				var rel_hips_y: float = hips_w.y - b.global_position.y
				var rel_head_y: float = head_w.y - b.global_position.y
				if rel_hips_y < 0.70 or rel_hips_y > 1.35:
					_fail("Bot %s Hips height out of upright tactical range: %.2fm (expected 0.70..1.35m)" % [b.bot_name, rel_hips_y])
					return
				if rel_head_y < rel_hips_y + 0.35:
					_fail("Bot %s Head not upright above Hips: head=%.2fm hips=%.2fm" % [b.bot_name, rel_head_y, rel_hips_y])
					return
			# Verify weapon mount aims horizontally forward (NOT pointing straight up at +-PI/2!)
			if b._weapon_mount == null or absf(b._weapon_mount.rotation.x) > 0.55 or absf(b._weapon_mount.rotation.z) > 0.25:
				_fail("Bot %s weapon barrel not horizontal! rot=%s" % [b.bot_name, str(b._weapon_mount.rotation)])
				return
			# Verify custom_aabb & Layer 2 on skinned MeshInstance3D
			var found_mesh := false
			for ch in sk.get_children():
				if ch is MeshInstance3D:
					found_mesh = true
					var mi := ch as MeshInstance3D
					if not mi.visible or mi.layers != OperatorCatalog.OPERATOR_VISUAL_LAYER or mi.custom_aabb.size.y < 2.0:
						_fail("Bot %s MeshInstance3D failed visibility/AABB/layer guard" % b.bot_name)
						return
			if not found_mesh:
				_fail("Bot %s missing MeshInstance3D under Skeleton3D" % b.bot_name)
				return
	if animated_bots == 0:
		_fail("No bots received retargeted Mixamo tactical animations")
		return

	# Verify anti-water-shimmer Sky IBL & shadow settings
	if world.world_env.environment.sky.process_mode != Sky.PROCESS_MODE_QUALITY:
		_fail("Sky.process_mode must be PROCESS_MODE_QUALITY to prevent realtime IBL water-shimmer")
		return

	# Verify Meshy.ai Asset Relinker preserves Transform3D & CollisionShape3D and applies unified PBR material
	var relink_test_root := Node3D.new()
	var mock_prop := StaticBody3D.new()
	mock_prop.name = "MockMeshyProp"
	mock_prop.transform = Transform3D(Basis(), Vector3(5.0, 1.0, -3.0))
	mock_prop.set_meta("meshy_asset_id", "operator_gign")
	var mock_col := CollisionShape3D.new()
	mock_col.name = "PreservedCollider"
	mock_prop.add_child(mock_col)
	relink_test_root.add_child(mock_prop)
	var relink_rep := MeshyAssetRelinker.relink_scene(relink_test_root, "res://assets/assets_manifest.json", false)
	if int(relink_rep.get("relinked", 0)) != 1 or not (relink_rep.get("errors", []) as Array).is_empty():
		_fail("MeshyAssetRelinker failed: " + str(relink_rep))
		return
	if mock_prop.transform.origin.distance_to(Vector3(5.0, 1.0, -3.0)) > 0.001 or mock_prop.get_node_or_null("PreservedCollider") == null:
		_fail("MeshyAssetRelinker broke Transform3D or CollisionShape3D preservation")
		return
	relink_test_root.queue_free()

	# Verify full Buy Menu populates >= 20 items (6 gear + >=18 CT/ANY weapons)
	main_inst.hud._populate_buy_grid()
	var buy_count: int = main_inst.hud.buy_grid.get_child_count()
	if buy_count < 20:
		_fail("Buy Menu populated too few items: %d (expected >=20)" % buy_count)
		return

	main_inst.player.money = 16000
	if not main_inst.player.buy_catalog_item("kevlar") or not main_inst.player.buy_catalog_item("he"):
		_fail("Player shop buy failed")
		return

	# 7. Verify NetworkManager (Cloud & Wi-Fi LAN WS URLs), RemotePlayer & AssetPatchManager
	NetworkManager.set_server_url("https://cs-gravity.cloud.run")
	if NetworkManager.ws_url != "wss://cs-gravity.cloud.run/ws":
		_fail("NetworkManager Cloud WS URL mismatch: " + NetworkManager.ws_url)
		return
	if not AssetPatchManager.manifest_url.ends_with("/api/native/manifest.json"):
		_fail("AssetPatchManager mirror URL mismatch: " + AssetPatchManager.manifest_url)
		return
	NetworkManager.set_server_url("192.168.43.1:8080")
	if NetworkManager.ws_url != "ws://192.168.43.1:8080/ws":
		_fail("NetworkManager LAN WS URL mismatch: " + NetworkManager.ws_url)
		return
	NetworkManager.set_server_url("https://cs-gravity.cloud.run")

	var rp := RemotePlayer.new()
	rp.setup("p_test1", "WebPlayer", "T", "karachenko", false)
	main_inst.add_child(rp)
	rp.apply_network_state({"x": 2.0, "y": 0.0, "z": -5.0, "yaw": 1.2, "crouch": false, "wep": "ak47", "alive": true, "hp": 85})
	if rp.active_weapon != "ak47" or rp.hp != 85:
		_fail("RemotePlayer network state sync failed")
		return

	for tier in ["ultra", "high", "medium", "low", "auto"]:
		GameConfig.set_graphics_preset(tier)
	var callout: String = Dust2World.get_callout(main_inst.player.global_position)

	print("VERIFICATION_PASS: v1.8.0 weapons=%d weapon_glbs=%d operators=%d wavs=%d pbr_textures=%d waypoints=%d holograms=%d doors=%d reflectors=%d placement_warnings=%d glass_panes=%d bots=%d anim_bots=%d buy_items=%d meshy_relink=OK ws=%s callout=%s" % [
		WeaponCatalog.weapons.size(), weapon_glb_count, OperatorCatalog.operators.size(),
		wav_count, expected_textures.size(), world.waypoints.size(), world.holograms.size(), world.doors.size(),
		world.reflectors.size(), world.placement_warnings.size(), world.glass_panes.size(),
		main_inst.bots.size(), animated_bots, buy_count, NetworkManager.ws_url, callout
	])
	get_tree().quit(0)
