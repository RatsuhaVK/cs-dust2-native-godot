extends Node
## Automated Headless Verification Suite for CS Dust 2 Native (Godot 4.8).
## Boots inside the full project SceneTree with all Autoloads active, validates all 37 GLB assets,
## builds Dust2World, verifies single-sheet glass fractures, starts a match with bots, and exits 0.

func _ready() -> void:
	call_deferred("_run_checks")


func _run_checks() -> void:
	print("=== CS Dust 2 Native — Headless Verification ===")

	# 1. Verify Autoloads & JSON manifests
	if WeaponCatalog.weapons.size() < 25:
		push_error("Expected >=25 weapons in WeaponCatalog")
		get_tree().quit(1)
		return
	if OperatorCatalog.operators.size() != 7:
		push_error("Expected 7 operators in OperatorCatalog")
		get_tree().quit(1)
		return

	# 2. Verify all 30 weapon GLBs and 7 character GLBs exist in res://
	for op_id in OperatorCatalog.operators.keys():
		var p: String = str(OperatorCatalog.operators[op_id]["glb"])
		if not FileAccess.file_exists(p):
			push_error("Missing operator GLB: " + p)
			get_tree().quit(1)
			return

	var arsenal_raw := FileAccess.get_file_as_string("res://assets/arsenal/manifest.json")
	var arsenal_json = JSON.parse_string(arsenal_raw)
	var weapon_glb_count: int = 0
	for entry in arsenal_json.get("weapons", []):
		var gp := "res://assets/arsenal/glb/%s.glb" % str(entry["id"])
		if not FileAccess.file_exists(gp):
			push_error("Missing weapon GLB: " + gp)
			get_tree().quit(1)
			return
		weapon_glb_count += 1
	if weapon_glb_count != 30:
		push_error("Expected 30 weapon GLBs, got %d" % weapon_glb_count)
		get_tree().quit(1)
		return

	# 3. Boot Main scene (builds entire Dust 2 world, Player, HUD, Main Menu)
	var main_scene: PackedScene = load("res://scenes/main.tscn")
	if main_scene == null:
		push_error("Failed to load res://scenes/main.tscn")
		get_tree().quit(1)
		return
	var main_inst = main_scene.instantiate()
	add_child(main_inst)
	await get_tree().process_frame

	# 4. Verify world built cleanly
	var world: Dust2World = main_inst.world
	if world == null or world.glass_panes.size() < 150:
		push_error("Dust2World failed to build glass panes")
		get_tree().quit(1)
		return

	# 5. Test single-sheet glass localized damage & shattering
	var pane: ShatterGlassPane = world.glass_panes[0]
	var hp_before: float = pane.hp
	pane.apply_bullet_damage(pane.global_position, 35.0)
	if not (pane.hp < hp_before and not pane.is_broken):
		push_error("Glass crack test failed")
		get_tree().quit(1)
		return
	pane.apply_bullet_damage(pane.global_position, 300.0)
	if not pane.is_broken:
		push_error("Glass shatter test failed")
		get_tree().quit(1)
		return

	# 6. Start a live match with bots & test callout + graphics switching
	main_inst.start_match()
	await get_tree().physics_frame
	if not main_inst.in_match or main_inst.bots.size() != GameConfig.ct_bots + GameConfig.t_bots:
		push_error("Match start or bot spawn failed")
		get_tree().quit(1)
		return

	for tier in ["ultra", "high", "medium", "low", "auto"]:
		GameConfig.set_graphics_preset(tier)
	var callout: String = Dust2World.get_callout(main_inst.player.global_position)

	print("VERIFICATION_PASS: weapons=%d weapon_glbs=%d operators=%d glass_panes=%d bots=%d callout=%s" % [
		WeaponCatalog.weapons.size(), weapon_glb_count, OperatorCatalog.operators.size(),
		world.glass_panes.size(), main_inst.bots.size(), callout
	])
	get_tree().quit(0)
