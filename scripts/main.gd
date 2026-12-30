extends Node3D
## Main Game Coordinator for CS Dust 2 Native v1.1.0 (Godot 4.8).
## Unifies Full Textured PBR Dust 2 World, CombatFxManager, 120Hz Source-Physics Player,
## Rigged Mixamo Dijkstra Bots, Full C4 Plant/Defuse/Blast Loop, Tactical UI & OTA Updater.

var world: Dust2World = null
var fx_manager: CombatFxManager = null
var menu_camera: Camera3D = null
var player: PlayerController = null
var hud: HudController = null
var bots: Array[BotController] = []
var world_c4_mesh: Node3D = null

var in_match: bool = false
var round_phase: String = "freeze" # freeze, live, over
var round_time: float = 115.0
var freeze_timer: float = 2.6
var round_over_timer: float = 0.0
var scores: Dictionary = {"CT": 0, "T": 0}
var _orbit_time: float = 0.0

# C4 Bomb State Machine (40s fuse, accelerating beep, 3.2s plant, 5s/10s defuse!)
var bomb_planted: bool = false
var bomb_pos: Vector3 = Vector3.ZERO
var bomb_timer: float = 40.0
var bomb_beep_timer: float = 1.0
var plant_progress: float = 0.0
var defuse_progress: float = 0.0
var _plant_requested_frame: bool = false
var _defuse_requested_frame: bool = false

# Main Menu UI
var menu_layer: CanvasLayer = null
var ota_status_lbl: Label = null
var ota_download_btn: Button = null
var ota_release_url: String = ""
var op_grid: GridContainer = null
var op_desc_lbl: Label = null
var btn_ct: Button = null
var btn_t: Button = null


func _ready() -> void:
	world = Dust2World.new()
	world.name = "Dust2World"
	add_child(world)
	world.build_from_json("res://data/dust2_map.json")

	fx_manager = CombatFxManager.new()
	fx_manager.name = "CombatFxManager"
	add_child(fx_manager)

	world_c4_mesh = WeaponCatalog.instantiate_weapon_model("c4")
	world_c4_mesh.scale = Vector3.ONE * 1.4
	world_c4_mesh.visible = false
	add_child(world_c4_mesh)

	menu_camera = Camera3D.new()
	menu_camera.fov = 72.0
	menu_camera.far = 280.0
	menu_camera.current = true
	add_child(menu_camera)

	player = PlayerController.new()
	player.visible = false
	player.fx_manager = fx_manager
	player.world_ref = world
	add_child(player)
	player.hit_confirmed.connect(func(hs): hud.show_hitmarker(hs))
	player.damaged_feedback.connect(func(_d): hud.trigger_damage_flash())
	player.flashed_feedback.connect(func(dur): hud.trigger_flashbang(dur))
	player.killed_enemy.connect(_on_player_killed_enemy)
	player.player_died.connect(_on_player_died)
	player.bomb_plant_requested.connect(func(): _plant_requested_frame = true)
	player.bomb_defuse_requested.connect(func(): _defuse_requested_frame = true)

	hud = HudController.new()
	add_child(hud)
	hud.return_to_menu_requested.connect(exit_to_main_menu)
	hud.restart_round_requested.connect(start_new_round)

	_build_main_menu()
	_connect_ota_signals()
	AssetPatchManager.check_for_updates()


func _connect_ota_signals() -> void:
	AssetPatchManager.status_changed.connect(func(_st, msg):
		if ota_status_lbl: ota_status_lbl.text = msg
	)
	AssetPatchManager.binary_update_available.connect(func(ver, url):
		ota_release_url = url
		if ota_download_btn:
			ota_download_btn.text = "Скачать обновление v%s" % ver
			ota_download_btn.visible = true
	)


func _process(delta: float) -> void:
	var active_cam: Camera3D = player.camera if (in_match and player and player.camera) else menu_camera
	if world and active_cam:
		world.update_weather(delta, active_cam.global_position)

	if not in_match:
		_orbit_time += delta * 0.18
		menu_camera.position = Vector3(cos(_orbit_time) * 32.0, 14.5, sin(_orbit_time) * 32.0)
		menu_camera.look_at(Vector3(3.0, 2.2, -9.0), Vector3.UP)
		return

	if round_phase == "over":
		round_over_timer -= delta
		if round_over_timer <= 0.0:
			start_new_round()
		return

	if round_phase == "freeze":
		freeze_timer -= delta
		player.round_frozen = true
		if freeze_timer <= 0.0:
			round_phase = "live"
			player.round_frozen = false
		return

	_update_bomb_logic(delta)

	if not bomb_planted:
		round_time = maxf(0.0, round_time - delta)
		hud.round_time_left = round_time
		if round_time <= 0.0:
			_end_round("CT", "Время раунда истекло — точки А и Б защищены!")


func _is_inside_bombsite(pos: Vector3) -> String:
	for key in ["A", "B"]:
		var b: Dictionary = world.bombsites.get(key, {})
		if b.is_empty(): continue
		if pos.x >= float(b.get("minX", 999)) and pos.x <= float(b.get("maxX", -999)) and pos.z >= float(b.get("minZ", 999)) and pos.z <= float(b.get("maxZ", -999)):
			return key
	return ""


func _update_bomb_logic(delta: float) -> void:
	# Planting (T on Bombsite A/B holding E)
	if _plant_requested_frame and not bomb_planted and player.alive and player.team == "T" and player.has_c4:
		var site := _is_inside_bombsite(player.global_position)
		if not site.is_empty():
			plant_progress += delta / 3.2
			hud.set_action_progress(true, "Установка C4 на точку %s..." % site, plant_progress)
			if plant_progress >= 1.0:
				plant_progress = 0.0
				bomb_planted = true
				bomb_timer = 40.0
				bomb_beep_timer = 0.9
				bomb_pos = player.global_position
				player.has_c4 = false
				world_c4_mesh.global_position = bomb_pos + Vector3(0, 0.06, 0)
				world_c4_mesh.visible = true
				hud.bomb_planted = true
				hud.set_action_progress(false)
				hud.show_round_banner("Бомба установлена на точке %s!" % site, 2.4)
				AudioManager.play_sfx("c4_beep", -2.0)
	else:
		plant_progress = 0.0

	# Defusing (CT near planted C4 holding E)
	if _defuse_requested_frame and bomb_planted and player.alive and player.team == "CT" and player.global_position.distance_to(bomb_pos) < 3.4:
		var need_sec: float = 5.0 if player.has_defuser else 10.0
		defuse_progress += delta / need_sec
		hud.set_action_progress(true, "Обезвреживание C4...", defuse_progress)
		if defuse_progress >= 1.0:
			defuse_progress = 0.0
			bomb_planted = false
			world_c4_mesh.visible = false
			hud.bomb_planted = false
			hud.set_action_progress(false)
			_end_round("CT", "Бомба обезврежена! Спецназ победил!")
	else:
		defuse_progress = 0.0

	if plant_progress == 0.0 and defuse_progress == 0.0:
		hud.set_action_progress(false)

	_plant_requested_frame = false
	_defuse_requested_frame = false

	# Active C4 fuse countdown + accelerating military beep + detonation!
	if bomb_planted:
		bomb_timer -= delta
		hud.bomb_time_left = bomb_timer
		bomb_beep_timer -= delta
		if bomb_beep_timer <= 0.0:
			var urgency := clampf(1.0 - bomb_timer / 40.0, 0.0, 1.0)
			bomb_beep_timer = lerpf(0.95, 0.14, urgency * urgency)
			AudioManager.play_sfx_3d("c4_beep", bomb_pos, 2.0, 0.01)
		if bomb_timer <= 0.0:
			bomb_planted = false
			world_c4_mesh.visible = false
			hud.bomb_planted = false
			AudioManager.play_explosion("c4", bomb_pos)
			world.apply_explosion_to_glass(bomb_pos, "c4", fx_manager)
			_end_round("T", "Взрыв C4! Террористы победили!")


func start_match() -> void:
	in_match = true
	scores = {"CT": 0, "T": 0}
	hud.scores = scores
	menu_layer.visible = false
	hud.visible = true
	player.visible = true
	player.money = GameConfig.start_money
	player.kills = 0
	player.deaths = 0
	player.camera.current = true
	hud.bind_match(player, world)
	_spawn_bots()
	start_new_round()
	if not GameConfig.is_mobile:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func exit_to_main_menu() -> void:
	in_match = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	hud.visible = false
	player.visible = false
	world_c4_mesh.visible = false
	menu_camera.current = true
	menu_layer.visible = true
	for b in bots:
		if is_instance_valid(b): b.queue_free()
	bots.clear()


func _spawn_bots() -> void:
	for b in bots:
		if is_instance_valid(b): b.queue_free()
	bots.clear()

	var ct_names := ["Phoenix_CT", "Alpha", "Guardian", "Sokol", "Vanguard"]
	var t_names := ["Mirage_T", "Kobra", "Baron", "Shakal", "DustKing"]
	var ct_weps := ["m4a1s", "aug", "mp5", "famas", "awp"]
	var t_weps := ["ak47", "galil", "sg552", "p90", "awp"]

	for i in GameConfig.ct_bots:
		var b := BotController.new()
		var skin := OperatorCatalog.get_bot_operator_id("CT", i)
		b.setup("[БОТ] %s" % ct_names[i % ct_names.size()], "CT", skin, ct_weps[i % ct_weps.size()], world, fx_manager)
		b.bot_killed.connect(_on_bot_killed)
		add_child(b)
		bots.append(b)

	for i in GameConfig.t_bots:
		var b := BotController.new()
		var skin := OperatorCatalog.get_bot_operator_id("T", i)
		b.setup("[БОТ] %s" % t_names[i % t_names.size()], "T", skin, t_weps[i % t_weps.size()], world, fx_manager)
		b.bot_killed.connect(_on_bot_killed)
		add_child(b)
		bots.append(b)


func start_new_round() -> void:
	round_phase = "freeze"
	freeze_timer = 2.2
	round_time = 115.0
	round_over_timer = 0.0
	bomb_planted = false
	plant_progress = 0.0
	defuse_progress = 0.0
	world_c4_mesh.visible = false
	hud.bomb_planted = false
	hud.set_action_progress(false)
	world.reset_round_glass()
	world.reset_round_doors()
	fx_manager.clear_round_fx()

	var t_site: String = "A" if randf() < 0.5 else "B"
	player.has_c4 = (GameConfig.selected_team == "T")

	var p_spawns: Array = world.spawns.get(GameConfig.selected_team, [])
	var sp := _spawn_dict_to_vec(p_spawns[0]) if not p_spawns.is_empty() else Vector3(12.0, -1.2, -18.0)
	var pyaw: float = float(p_spawns[0].get("yaw", 0.0)) if not p_spawns.is_empty() else 0.0
	player.reset_loadout(GameConfig.selected_team, false)
	player.spawn_at(sp, pyaw)
	player.round_frozen = true

	var ct_idx: int = 1
	var t_idx: int = 1
	var gave_bot_c4: bool = player.has_c4
	for b in bots:
		var list: Array = world.spawns.get(b.team, [])
		var idx: int = ct_idx if b.team == "CT" else t_idx
		if b.team == "CT": ct_idx += 1
		else: t_idx += 1
		b.has_c4 = false
		if b.team == "T" and not gave_bot_c4:
			b.has_c4 = true
			gave_bot_c4 = true
		var bsp := _spawn_dict_to_vec(list[idx % max(1, list.size())]) if not list.is_empty() else Vector3(0, 1, 0)
		b.spawn_at(bsp + Vector3(randf_range(-0.8, 0.8), 0.1, randf_range(-0.8, 0.8)), 0.0, t_site)


func _spawn_dict_to_vec(d: Dictionary) -> Vector3:
	return Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)) + 0.15, float(d.get("z", 0.0)))


func _on_player_killed_enemy(victim_name: String, wep_name: String, is_hs: bool) -> void:
	hud.push_killfeed("%s [%s%s] %s" % [GameConfig.player_name, wep_name, " ⌖HS" if is_hs else "", victim_name])
	_check_team_wipe()


func _on_bot_killed(victim: BotController, killer_name: String) -> void:
	if killer_name != GameConfig.player_name:
		hud.push_killfeed("%s ✕ %s" % [killer_name, victim.bot_name])
	_check_team_wipe()


func _on_player_died(killer_name: String) -> void:
	hud.push_killfeed("%s ✕ %s" % [killer_name, GameConfig.player_name])
	_check_team_wipe()


func _check_team_wipe() -> void:
	if round_phase == "over": return
	var ct_alive: int = 1 if (player.alive and player.team == "CT") else 0
	var t_alive: int = 1 if (player.alive and player.team == "T") else 0
	for b in bots:
		if b.alive:
			if b.team == "CT": ct_alive += 1
			else: t_alive += 1
	if t_alive == 0 and not bomb_planted:
		_end_round("CT", "Спецназ победил!")
	elif ct_alive == 0:
		_end_round("T", "Террористы победили!")


func _end_round(winner: String, reason: String) -> void:
	round_phase = "over"
	scores[winner] += 1
	hud.scores = scores
	hud.show_round_banner(reason, 3.0)
	player.money = mini(16000, player.money + (3250 if player.team == winner else 1900))
	round_over_timer = 3.2


func _build_main_menu() -> void:
	menu_layer = CanvasLayer.new()
	menu_layer.layer = 20
	add_child(menu_layer)

	var bg := Control.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.theme = TacticalTheme.build()
	menu_layer.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(720, 560)
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	card.add_child(vb)

	var h1 := Label.new()
	h1.text = "COUNTER-STRIKE DUST 2 · NATIVE v1.3 (VULKAN)"
	h1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	h1.add_theme_font_size_override("font_size", 22)
	h1.modulate = Color(1.0, 0.85, 0.36)
	vb.add_child(h1)

	# OTA Status Bar
	var ota_row := HBoxContainer.new()
	vb.add_child(ota_row)
	ota_status_lbl = Label.new()
	ota_status_lbl.text = AssetPatchManager.last_status_message
	ota_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ota_status_lbl.modulate = Color(0.55, 0.90, 1.0)
	ota_row.add_child(ota_status_lbl)

	var check_btn := Button.new()
	check_btn.text = "Обновления"
	check_btn.pressed.connect(AssetPatchManager.check_for_updates)
	ota_row.add_child(check_btn)

	ota_download_btn = Button.new()
	ota_download_btn.visible = false
	ota_download_btn.pressed.connect(func():
		if not ota_release_url.is_empty(): OS.shell_open(ota_release_url)
	)
	ota_row.add_child(ota_download_btn)

	# Team Picker
	var team_row := HBoxContainer.new()
	team_row.add_theme_constant_override("separation", 10)
	vb.add_child(team_row)
	btn_ct = Button.new()
	btn_ct.text = "Спецназ (CT · 4 бойца)"
	btn_ct.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_ct.pressed.connect(func(): _select_team("CT"))
	team_row.add_child(btn_ct)

	btn_t = Button.new()
	btn_t.text = "Террористы (T · 3 бойца)"
	btn_t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_t.pressed.connect(func(): _select_team("T"))
	team_row.add_child(btn_t)

	# Operator Grid
	op_grid = GridContainer.new()
	op_grid.columns = 4
	op_grid.add_theme_constant_override("h_separation", 8)
	vb.add_child(op_grid)

	op_desc_lbl = Label.new()
	op_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	op_desc_lbl.modulate = Color(0.84, 0.90, 0.96)
	vb.add_child(op_desc_lbl)

	# Bot Difficulty + Graphics + VSync/FPS Controls
	var settings_row := HBoxContainer.new()
	settings_row.add_theme_constant_override("separation", 8)
	vb.add_child(settings_row)

	var diff_opt := OptionButton.new()
	diff_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Боты: Пассивный", 0], ["Боты: Лёгкий", 1], ["Боты: Средний", 2], ["Боты: Сложный", 3], ["Боты: Эксперт", 4]]:
		diff_opt.add_item(pair[0])
		diff_opt.set_item_metadata(diff_opt.item_count - 1, pair[1])
		if int(pair[1]) == GameConfig.bot_difficulty: diff_opt.select(diff_opt.item_count - 1)
	diff_opt.item_selected.connect(func(i):
		GameConfig.bot_difficulty = int(diff_opt.get_item_metadata(i))
		GameConfig.save_settings()
	)
	settings_row.add_child(diff_opt)

	var gfx_opt := OptionButton.new()
	gfx_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Графика: Авто", "auto"], ["Ультра (SSR)", "ultra"], ["Высокое", "high"], ["Среднее", "medium"], ["Производ.", "low"]]:
		gfx_opt.add_item(pair[0])
		gfx_opt.set_item_metadata(gfx_opt.item_count - 1, pair[1])
		if pair[1] == GameConfig.graphics_preset: gfx_opt.select(gfx_opt.item_count - 1)
	gfx_opt.item_selected.connect(func(i): GameConfig.set_graphics_preset(str(gfx_opt.get_item_metadata(i))))
	settings_row.add_child(gfx_opt)

	var fps_opt := OptionButton.new()
	fps_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Native VSync (ПК)", 0], ["60 FPS", 60], ["90 FPS", 90], ["120 FPS", 120]]:
		fps_opt.add_item(pair[0])
		fps_opt.set_item_metadata(fps_opt.item_count - 1, pair[1])
		if int(pair[1]) == GameConfig.fps_mode: fps_opt.select(fps_opt.item_count - 1)
	fps_opt.item_selected.connect(func(i): GameConfig.set_fps_mode(int(fps_opt.get_item_metadata(i))))
	settings_row.add_child(fps_opt)

	var play_btn := Button.new()
	play_btn.text = "ИГРАТЬ НА DE_DUST2 (120 Hz · VULKAN)"
	play_btn.custom_minimum_size = Vector2(0, 54)
	play_btn.add_theme_font_size_override("font_size", 18)
	play_btn.pressed.connect(start_match)
	vb.add_child(play_btn)

	_select_team(GameConfig.selected_team)


func _select_team(team: String) -> void:
	GameConfig.selected_team = team
	GameConfig.save_settings()
	_refresh_operator_grid()


func _refresh_operator_grid() -> void:
	if op_grid == null: return
	for c in op_grid.get_children(): c.queue_free()
	var team := GameConfig.selected_team
	var ids: Array = OperatorCatalog.team_operators.get(team, [])
	var active_skin: String = GameConfig.selected_skin_ct if team == "CT" else GameConfig.selected_skin_t
	active_skin = OperatorCatalog.resolve_operator_id(team, active_skin)

	for id_val in ids:
		var sid: String = str(id_val)
		var op := OperatorCatalog.get_operator(sid)
		var btn := Button.new()
		btn.text = str(op.get("name", sid)) + (" ✓" if sid == active_skin else "")
		btn.custom_minimum_size = Vector2(150, 82)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var p_path: String = str(op.get("portrait", ""))
		if ResourceLoader.exists(p_path):
			var tex = ResourceLoader.load(p_path)
			if tex is Texture2D:
				btn.icon = tex
				btn.expand_icon = true
		btn.pressed.connect(func():
			if team == "CT": GameConfig.selected_skin_ct = sid
			else: GameConfig.selected_skin_t = sid
			GameConfig.save_settings()
			_refresh_operator_grid()
		)
		op_grid.add_child(btn)

	var active_op := OperatorCatalog.get_operator(active_skin)
	if op_desc_lbl:
		op_desc_lbl.text = "%s — %s" % [str(active_op.get("role", "")), str(active_op.get("desc", ""))]
