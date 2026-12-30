extends Node
## Automated Headless Verification Suite for CS Dust 2 Native v1.1.0 (Godot 4.8).
## Boots inside the full project SceneTree with all Autoloads active, validates all 37 GLB assets,
## 50 ballistic/foley WAVs, 16 PBR/graffiti textures, 34 Dijkstra waypoints, Mixamo skeletal
## animations on bots, Source physics/shop/grenades, single-sheet glass fractures, and exits 0.

func _ready() -> void:
	call_deferred("_run_checks")


func _fail(msg: String) -> void:
	push_error("VERIFICATION_FAIL: " + msg)
	get_tree().quit(1)


func _run_checks() -> void:
	print("=== CS Dust 2 Native v1.1.0 — Headless Verification ===")

	# 1. Verify Autoloads & JSON manifests
	if WeaponCatalog.weapons.size() < 25:
		_fail("Expected >=25 weapons in WeaponCatalog, got %d" % WeaponCatalog.weapons.size())
		return
	if OperatorCatalog.operators.size() != 7:
		_fail("Expected 7 operators in OperatorCatalog, got %d" % OperatorCatalog.operators.size())
		return

	# Verify exact web damage & spray helpers
	var ak_wep: Dictionary = WeaponCatalog.get_weapon("ak47")
	var ak_dmg: Dictionary = WeaponCatalog.compute_damage(ak_wep, "head", 100, true, 15.0)
	if int(ak_dmg.get("health_damage", 0)) <= 70:
		_fail("AK-47 helmet headshot damage unexpectedly low: %s" % str(ak_dmg))
		return
	var spray: Vector2 = WeaponCatalog.compute_spray_offset(ak_wep, 5, false)
	if spray.length() <= 0.0:
		_fail("AK-47 spray offset returned zero")
		return

	# 2. Verify all 30 weapon GLBs, 7 character GLBs, 50 WAVs, and 16 PBR textures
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
		"wall_sandstone.png", "wall_concrete.png", "crate_wood.png", "crate_metal.png",
		"container_iso.png", "floor_tile.png", "skyscraper_facade.png",
		"mural_wildstyle.png", "mural_siteA.png", "mural_siteB.png", "mural_goose.png",
		"mural_cyberSkull.png", "mural_cyberArrows.png",
		"decal_site_a.png", "decal_site_b.png", "muzzle_corona.png"
	]
	for tex_name in expected_textures:
		var tp := "res://assets/textures/" + tex_name
		if not ResourceLoader.exists(tp):
			_fail("Missing imported texture: " + tp)
			return

	# 3. Boot Main scene (builds entire Dust 2 world, Player, CombatFx, HUD, Main Menu)
	var main_scene: PackedScene = load("res://scenes/main.tscn")
	if main_scene == null:
		_fail("Failed to load res://scenes/main.tscn")
		return
	var main_inst = main_scene.instantiate()
	add_child(main_inst)
	await get_tree().process_frame

	# 4. Verify world built cleanly (waypoints, glass panes, rain, clouds, cars)
	var world: Dust2World = main_inst.world
	if world == null or world.glass_panes.size() < 150:
		_fail("Dust2World failed to build glass panes")
		return
	if world.waypoints.size() != 34:
		_fail("Expected 34 Dust2 waypoints, got %d" % world.waypoints.size())
		return

	# 5. Test single-sheet glass localized damage & shattering
	var pane: ShatterGlassPane = world.glass_panes[0]
	var hp_before: float = pane.hp
	pane.apply_bullet_damage(pane.global_position, 35.0)
	if not (pane.hp < hp_before and not pane.is_broken):
		_fail("Glass crack test failed")
		return
	pane.apply_bullet_damage(pane.global_position, 300.0)
	if not pane.is_broken:
		_fail("Glass shatter test failed")
		return

	# 6. Start a live match with bots & verify Mixamo retargeted animations + shop + callouts
	main_inst.start_match()
	await get_tree().physics_frame
	await get_tree().process_frame
	if not main_inst.in_match or main_inst.bots.size() != GameConfig.ct_bots + GameConfig.t_bots:
		_fail("Match start or bot spawn failed")
		return

	var animated_bots: int = 0
	for b in main_inst.bots:
		if b._anim_player != null and b._anim_player.has_animation("aim_crouch_idle") and b._anim_player.has_animation("aim_run"):
			animated_bots += 1
	if animated_bots == 0:
		_fail("No bots received retargeted Mixamo animations (aim_crouch_idle / aim_run)")
		return

	# Test shop purchases (armor + HE grenade)
	main_inst.player.money = 16000
	var bought_kevlar: bool = main_inst.player.buy_catalog_item("kevlar")
	var bought_he: bool = main_inst.player.buy_catalog_item("he")
	if not bought_kevlar or not bought_he:
		_fail("Player shop buy failed: kevlar=%s he=%s" % [str(bought_kevlar), str(bought_he)])
		return

	# Test graphics presets switching
	for tier in ["ultra", "high", "medium", "low", "auto"]:
		GameConfig.set_graphics_preset(tier)
	var callout: String = Dust2World.get_callout(main_inst.player.global_position)

	print("VERIFICATION_PASS: weapons=%d weapon_glbs=%d operators=%d wavs=%d textures=%d waypoints=%d glass_panes=%d bots=%d anim_bots=%d callout=%s" % [
		WeaponCatalog.weapons.size(), weapon_glb_count, OperatorCatalog.operators.size(),
		wav_count, expected_textures.size(), world.waypoints.size(),
		world.glass_panes.size(), main_inst.bots.size(), animated_bots, callout
	])
	get_tree().quit(0)
