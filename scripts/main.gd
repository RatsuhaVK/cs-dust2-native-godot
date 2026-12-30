extends Node3D
## Main Game Coordinator for CS Dust 2 Native (Godot 4.8).
## Unifies Rainy Daylight Dust 2 World, Main Menu with 7-Operator Selector & Live OTA Updater,
## 120Hz First-Person Player, Tactical CT/T Bots, and Round Loop.

var world: Dust2World = null
var menu_camera: Camera3D = null
var player: PlayerController = null
var hud: HudController = null
var bots: Array[BotController] = []

var in_match: bool = false
var round_time: float = 115.0
var round_over_timer: float = 0.0
var scores: Dictionary = {"CT": 0, "T": 0}
var _orbit_time: float = 0.0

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

	menu_camera = Camera3D.new()
	menu_camera.fov = 72.0
	menu_camera.far = 280.0
	menu_camera.current = true
	add_child(menu_camera)

	player = PlayerController.new()
	player.visible = false
	add_child(player)
	player.hit_confirmed.connect(func(hs): hud.show_hitmarker(hs))
	player.killed_enemy.connect(_on_player_killed_enemy)
	player.player_died.connect(_on_player_died)

	hud = HudController.new()
	add_child(hud)
	hud.return_to_menu_requested.connect(exit_to_main_menu)
	hud.restart_round_requested.connect(start_new_round)

	_build_main_menu()
	_connect_ota_signals()
	AssetPatchManager.check_for_updates()


func _connect_ota_signals() -> void:
	AssetPatchManager.status_changed.connect(func(_st, msg):
		if ota_status_lbl:
			ota_status_lbl.text = msg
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

	if round_over_timer > 0.0:
		round_over_timer -= delta
		if round_over_timer <= 0.0:
			start_new_round()
		return

	round_time = maxf(0.0, round_time - delta)
	hud.round_time_left = round_time
	if round_time <= 0.0:
		_end_round("CT", "Время раунда истекло!")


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
	menu_camera.current = true
	menu_layer.visible = true
	for b in bots:
		if is_instance_valid(b):
			b.queue_free()
	bots.clear()


func _spawn_bots() -> void:
	for b in bots:
		if is_instance_valid(b):
			b.queue_free()
	bots.clear()

	for i in GameConfig.ct_bots:
		var b := BotController.new()
		var skin := OperatorCatalog.get_bot_operator_id("CT", i)
		b.setup("CT-%d" % (i + 1), "CT", skin, "m4a1s" if i % 2 == 0 else "mp5")
		b.bot_killed.connect(_on_bot_killed)
		add_child(b)
		bots.append(b)

	for i in GameConfig.t_bots:
		var b := BotController.new()
		var skin := OperatorCatalog.get_bot_operator_id("T", i)
		b.setup("T-%d" % (i + 1), "T", skin, "ak47" if i % 2 == 0 else "galil")
		b.bot_killed.connect(_on_bot_killed)
		add_child(b)
		bots.append(b)


func start_new_round() -> void:
	round_time = 115.0
	round_over_timer = 0.0
	world.reset_round_glass()

	var p_spawns: Array = world.spawns.get(GameConfig.selected_team, [])
	var sp := _spawn_dict_to_vec(p_spawns[0]) if not p_spawns.is_empty() else Vector3(12.0, -1.2, -18.0)
	var pyaw: float = float(p_spawns[0].get("yaw", 0.0)) if not p_spawns.is_empty() else 0.0
	player.reset_loadout(GameConfig.selected_team, false)
	player.spawn_at(sp, pyaw)

	var ct_idx: int = 1
	var t_idx: int = 1
	for b in bots:
		var list: Array = world.spawns.get(b.team, [])
		var idx: int = ct_idx if b.team == "CT" else t_idx
		if b.team == "CT":
			ct_idx += 1
		else:
			t_idx += 1
		var bsp := _spawn_dict_to_vec(list[idx % max(1, list.size())]) if not list.is_empty() else Vector3(0, 1, 0)
		b.spawn_at(bsp + Vector3(randf_range(-0.8, 0.8), 0.1, randf_range(-0.8, 0.8)), 0.0)


func _spawn_dict_to_vec(d: Dictionary) -> Vector3:
	return Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)) + 0.15, float(d.get("z", 0.0)))


func _on_player_killed_enemy(victim_name: String, wep_name: String, is_hs: bool) -> void:
	hud.push_killfeed("%s [%s%s] %s" % [GameConfig.player_name, wep_name, " HS" if is_hs else "", victim_name])
	_check_team_wipe()


func _on_bot_killed(victim: BotController, killer_name: String) -> void:
	if killer_name != GameConfig.player_name:
		hud.push_killfeed("%s ✕ %s" % [killer_name, victim.bot_name])
	_check_team_wipe()


func _on_player_died(killer_name: String) -> void:
	hud.push_killfeed("%s ✕ %s" % [killer_name, GameConfig.player_name])
	_check_team_wipe()


func _check_team_wipe() -> void:
	if round_over_timer > 0.0:
		return
	var ct_alive: int = 1 if (player.alive and player.team == "CT") else 0
	var t_alive: int = 1 if (player.alive and player.team == "T") else 0
	for b in bots:
		if b.alive:
			if b.team == "CT": ct_alive += 1
			else: t_alive += 1
	if t_alive == 0:
		_end_round("CT", "Спецназ победил!")
	elif ct_alive == 0:
		_end_round("T", "Террористы победили!")


func _end_round(winner: String, reason: String) -> void:
	scores[winner] += 1
	hud.scores = scores
	hud.push_killfeed("★ %s" % reason)
	player.money = mini(16000, player.money + (3250 if player.team == winner else 1900))
	round_over_timer = 3.0


func _build_main_menu() -> void:
	menu_layer = CanvasLayer.new()
	menu_layer.layer = 20
	add_child(menu_layer)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	menu_layer.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(680, 520)
	center.add_child(card)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_right", 22)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_bottom", 18)
	card.add_child(margin)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	margin.add_child(vb)

	var h1 := Label.new()
	h1.text = "COUNTER-STRIKE DUST 2 · NATIVE (GODOT 4 VULKAN)"
	h1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	h1.add_theme_font_size_override("font_size", 21)
	h1.modulate = Color(1.0, 0.84, 0.36)
	vb.add_child(h1)

	# OTA Update Status Bar
	var ota_row := HBoxContainer.new()
	vb.add_child(ota_row)
	ota_status_lbl = Label.new()
	ota_status_lbl.text = AssetPatchManager.last_status_message
	ota_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ota_status_lbl.modulate = Color(0.60, 0.90, 1.0)
	ota_row.add_child(ota_status_lbl)

	var check_btn := Button.new()
	check_btn.text = "Проверить обновления"
	check_btn.pressed.connect(AssetPatchManager.check_for_updates)
	ota_row.add_child(check_btn)

	ota_download_btn = Button.new()
	ota_download_btn.visible = false
	ota_download_btn.pressed.connect(func():
		if not ota_release_url.is_empty():
			OS.shell_open(ota_release_url)
	)
	ota_row.add_child(ota_download_btn)

	# Team Picker
	var team_row := HBoxContainer.new()
	team_row.add_theme_constant_override("separation", 10)
	vb.add_child(team_row)
	btn_ct = Button.new()
	btn_ct.text = "Спецназ (CT · 4 модели)"
	btn_ct.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_ct.pressed.connect(func(): _select_team("CT"))
	team_row.add_child(btn_ct)

	btn_t = Button.new()
	btn_t.text = "Террористы (T · 3 модели)"
	btn_t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_t.pressed.connect(func(): _select_team("T"))
	team_row.add_child(btn_t)

	# Operator Grid (4 CT / 3 T with portraits!)
	op_grid = GridContainer.new()
	op_grid.columns = 4
	op_grid.add_theme_constant_override("h_separation", 8)
	vb.add_child(op_grid)

	op_desc_lbl = Label.new()
	op_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	op_desc_lbl.modulate = Color(0.82, 0.88, 0.94)
	vb.add_child(op_desc_lbl)

	# Graphics & VSync/FPS Controls
	var settings_row := HBoxContainer.new()
	settings_row.add_theme_constant_override("separation", 10)
	vb.add_child(settings_row)

	var gfx_opt := OptionButton.new()
	gfx_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Графика: Авто", "auto"], ["Ультра (ПК SSR/Bloom)", "ultra"], ["Высокое", "high"], ["Среднее", "medium"], ["Производительность", "low"]]:
		gfx_opt.add_item(pair[0])
		gfx_opt.set_item_metadata(gfx_opt.item_count - 1, pair[1])
		if pair[1] == GameConfig.graphics_preset:
			gfx_opt.select(gfx_opt.item_count - 1)
	gfx_opt.item_selected.connect(func(i): GameConfig.set_graphics_preset(str(gfx_opt.get_item_metadata(i))))
	settings_row.add_child(gfx_opt)

	var fps_opt := OptionButton.new()
	fps_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Native VSync (ПК)", 0], ["60 FPS (Мобильный)", 60], ["90 FPS", 90], ["120 FPS", 120]]:
		fps_opt.add_item(pair[0])
		fps_opt.set_item_metadata(fps_opt.item_count - 1, pair[1])
		if int(pair[1]) == GameConfig.fps_mode:
			fps_opt.select(fps_opt.item_count - 1)
	fps_opt.item_selected.connect(func(i): GameConfig.set_fps_mode(int(fps_opt.get_item_metadata(i))))
	settings_row.add_child(fps_opt)

	var play_btn := Button.new()
	play_btn.text = "ИГРАТЬ НА DE_DUST2 (120 Hz NATIVE)"
	play_btn.custom_minimum_size = Vector2(0, 52)
	play_btn.add_theme_font_size_override("font_size", 18)
	play_btn.pressed.connect(start_match)
	vb.add_child(play_btn)

	_select_team(GameConfig.selected_team)


func _select_team(team: String) -> void:
	GameConfig.selected_team = team
	GameConfig.save_settings()
	_refresh_operator_grid()


func _refresh_operator_grid() -> void:
	if op_grid == null:
		return
	for c in op_grid.get_children():
		c.queue_free()
	var team := GameConfig.selected_team
	var ids: Array = OperatorCatalog.team_operators.get(team, [])
	var active_skin: String = GameConfig.selected_skin_ct if team == "CT" else GameConfig.selected_skin_t
	active_skin = OperatorCatalog.resolve_operator_id(team, active_skin)

	for id_val in ids:
		var sid: String = str(id_val)
		var op := OperatorCatalog.get_operator(sid)
		var btn := Button.new()
		btn.text = str(op.get("name", sid)) + (" ✓" if sid == active_skin else "")
		btn.custom_minimum_size = Vector2(145, 76)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var p_path: String = str(op.get("portrait", ""))
		if ResourceLoader.exists(p_path):
			var tex = ResourceLoader.load(p_path)
			if tex is Texture2D:
				btn.icon = tex
				btn.expand_icon = true
		btn.pressed.connect(func():
			if team == "CT":
				GameConfig.selected_skin_ct = sid
			else:
				GameConfig.selected_skin_t = sid
			GameConfig.save_settings()
			_refresh_operator_grid()
		)
		op_grid.add_child(btn)

	var active_op := OperatorCatalog.get_operator(active_skin)
	if op_desc_lbl:
		op_desc_lbl.text = "%s — %s" % [str(active_op.get("role", "")), str(active_op.get("desc", ""))]
