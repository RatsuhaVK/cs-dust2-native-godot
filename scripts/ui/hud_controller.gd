extends CanvasLayer
class_name HudController
## Sleek Counter-Strike Cross-Platform HUD:
## - Rotating 2D Radar, Callout & Live Frametime Telemetry (FPS · 1% low · p99 ms · Vulkan/Mobile)
## - Dynamic 4-line CS Crosshair + Sniper Reticle + Flashbang Whiteout + Red Damage Vignette
## - Full CS 1.6 Categorized Armory Buy Menu (Weapons + Armor/Helmet + Grenades + Defuser)
## - C4 Bomb Plant/Defuse Progress Bar, Round Banner, Pause/Live Graphics Menu & Android Touch Controls

signal return_to_menu_requested()
signal restart_round_requested()

var player: PlayerController = null
var world: Dust2World = null
var scores: Dictionary = {"CT": 0, "T": 0}
var round_time_left: float = 115.0
var bomb_planted: bool = false
var bomb_time_left: float = 40.0

var root_panel: Control = null
var radar: TacticalRadar = null
var crosshair: DynamicCrosshair = null
var callout_label: Label = null
var perf_label: Label = null
var score_label: Label = null
var vitals_label: Label = null
var killfeed_box: VBoxContainer = null
var banner_panel: PanelContainer = null
var banner_label: Label = null
var progress_panel: PanelContainer = null
var progress_label: Label = null
var progress_bar: ProgressBar = null
var flash_rect: ColorRect = null
var damage_rect: ColorRect = null

var pause_panel: PanelContainer = null
var buy_panel: PanelContainer = null
var buy_grid: GridContainer = null
var buy_money_lbl: Label = null
var touch_layer: Control = null

var _active_buy_cat: String = "all"
var _flash_alpha: float = 0.0
var _damage_alpha: float = 0.0
var _banner_timer: float = 0.0
var _hud_timer: float = 0.0
var _touch_move_id: int = -1
var _touch_move_origin: Vector2 = Vector2.ZERO
var _touch_look_id: int = -1


func _ready() -> void:
	layer = 10
	_build_hud_ui()
	visible = false


func bind_match(p_player: PlayerController, p_world: Dust2World) -> void:
	player = p_player
	world = p_world
	if radar:
		radar.player_ref = player
		radar.world_ref = world
	if touch_layer:
		touch_layer.visible = GameConfig.is_mobile
	_populate_buy_grid()


func show_hitmarker(is_hs: bool) -> void:
	if crosshair:
		crosshair.hitmarker_alpha = 1.0
		crosshair.hitmarker_hs = is_hs


func trigger_damage_flash() -> void:
	_damage_alpha = 0.52


func trigger_flashbang(duration: float) -> void:
	_flash_alpha = maxf(_flash_alpha, minf(1.0, duration * 0.48))


func show_round_banner(text: String, duration: float = 3.0) -> void:
	_banner_timer = duration
	if banner_panel and banner_label:
		banner_label.text = text
		banner_panel.visible = true


func set_action_progress(active: bool, label_text: String = "", ratio: float = 0.0) -> void:
	if progress_panel == null: return
	progress_panel.visible = active
	if active:
		progress_label.text = label_text
		progress_bar.value = clampf(ratio * 100.0, 0.0, 100.0)


func push_killfeed(text: String) -> void:
	if killfeed_box == null: return
	var p := PanelContainer.new()
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.modulate = Color(0.96, 0.92, 0.78)
	p.add_child(lbl)
	killfeed_box.add_child(p)
	if killfeed_box.get_child_count() > 5:
		killfeed_box.get_child(0).queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if not visible: return
	if event.is_action_pressed("pause_menu"):
		toggle_pause()
	elif event.is_action_pressed("buy_menu"):
		toggle_buy_menu()
	elif event is InputEventScreenTouch:
		_handle_screen_touch(event)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event)


func _handle_screen_touch(ev: InputEventScreenTouch) -> void:
	if touch_layer and not touch_layer.visible:
		touch_layer.visible = true
	var vp_w: float = get_viewport().get_visible_rect().size.x
	if ev.pressed:
		if ev.position.x < vp_w * 0.42 and _touch_move_id == -1:
			_touch_move_id = ev.index
			_touch_move_origin = ev.position
		elif ev.position.x >= vp_w * 0.42 and _touch_look_id == -1:
			_touch_look_id = ev.index
	else:
		if ev.index == _touch_move_id:
			_touch_move_id = -1
			if player: player.touch_move_vec = Vector2.ZERO
		elif ev.index == _touch_look_id:
			_touch_look_id = -1


func _handle_screen_drag(ev: InputEventScreenDrag) -> void:
	if player == null: return
	if ev.index == _touch_move_id:
		var delta_v := (ev.position - _touch_move_origin) / 68.0
		if delta_v.length() > 1.0: delta_v = delta_v.normalized()
		player.touch_move_vec = Vector2(delta_v.x, -delta_v.y)
	elif ev.index == _touch_look_id:
		var s: float = GameConfig.touch_sensitivity
		player.apply_look_delta(ev.relative.x * s, ev.relative.y * s)


func toggle_pause() -> void:
	if buy_panel and buy_panel.visible: buy_panel.visible = false
	if pause_panel == null: return
	pause_panel.visible = not pause_panel.visible
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if pause_panel.visible else Input.MOUSE_MODE_CAPTURED)


func toggle_buy_menu() -> void:
	if pause_panel and pause_panel.visible: pause_panel.visible = false
	if buy_panel == null: return
	buy_panel.visible = not buy_panel.visible
	if buy_panel.visible:
		_populate_buy_grid()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if buy_panel.visible else Input.MOUSE_MODE_CAPTURED)


func _process(delta: float) -> void:
	if not visible or player == null: return
	if _damage_alpha > 0.0:
		_damage_alpha = maxf(0.0, _damage_alpha - delta * 1.8)
		if damage_rect: damage_rect.color.a = _damage_alpha
	if _flash_alpha > 0.0:
		_flash_alpha = maxf(0.0, _flash_alpha - delta * 0.45)
		if flash_rect: flash_rect.color.a = _flash_alpha
	if _banner_timer > 0.0:
		_banner_timer -= delta
		if _banner_timer <= 0.0 and banner_panel:
			banner_panel.visible = false

	if crosshair:
		crosshair.gap = player.get_crosshair_gap()
		var wep := WeaponCatalog.get_weapon(player.active_weapon)
		crosshair.sniper_scoped = player.scope_level > 0 and not bool(wep.get("singleZoom", false))

	_hud_timer += delta
	if _hud_timer >= 0.08:
		_hud_timer = 0.0
		_refresh_labels()


func _refresh_labels() -> void:
	if callout_label:
		callout_label.text = Dust2World.get_callout(player.global_position)
	if perf_label:
		perf_label.text = GameConfig.get_telemetry_string()
	if score_label:
		var net_tag: String = ("   [ID: %s · %dмс]" % [NetworkManager.room_code, NetworkManager.ping_ms]) if NetworkManager.is_in_room else ""
		if bomb_planted:
			score_label.text = "CT %d   |   💣 %dс   |   %d T%s" % [scores["CT"], int(ceil(bomb_time_left)), scores["T"], net_tag]
			score_label.modulate = Color(1.0, 0.32, 0.25)
		else:
			var mins: int = int(round_time_left) / 60
			var secs: int = int(round_time_left) % 60
			score_label.text = "CT %d   |   %d:%02d   |   %d T%s" % [scores["CT"], mins, secs, scores["T"], net_tag]
			score_label.modulate = Color(1.0, 0.85, 0.38)
	if vitals_label:
		var wid: String = player.active_weapon
		var wep := WeaponCatalog.get_weapon(wid)
		var mag: int = int(player.ammo.get(wid, 0))
		var res: int = int(player.reserve.get(wid, 0))
		var ammo_txt := "%d / %d" % [mag, res] if int(wep.get("magSize", 0)) > 0 else ("C4" if wid == "c4" else "—")
		var arm_txt := "%d🛡" % player.armor if player.has_helmet else str(player.armor)
		vitals_label.text = "HP %d   БРОНЯ %s   $%d   |   %s  %s" % [player.hp, arm_txt, player.money, str(wep.get("name", wid)), ammo_txt]
	if buy_money_lbl and buy_panel.visible:
		buy_money_lbl.text = "БЮДЖЕТ: $%d" % player.money


func _build_hud_ui() -> void:
	root_panel = Control.new()
	root_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.theme = TacticalTheme.build()
	add_child(root_panel)

	# Fullscreen Crosshair + Sniper Reticle layer
	crosshair = DynamicCrosshair.new()
	crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.add_child(crosshair)

	# Red damage flash & White flashbang overlay
	damage_rect = ColorRect.new()
	damage_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	damage_rect.color = Color(0.86, 0.12, 0.10, 0.0)
	damage_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.add_child(damage_rect)

	flash_rect = ColorRect.new()
	flash_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	flash_rect.color = Color(1.0, 1.0, 1.0, 0.0)
	flash_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.add_child(flash_rect)

	# Top-left Radar + Callout + Telemetry Pill
	var tl := VBoxContainer.new()
	tl.position = Vector2(14, 14)
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.add_child(tl)

	radar = TacticalRadar.new()
	radar.custom_minimum_size = Vector2(150, 150)
	tl.add_child(radar)

	var callout_box := PanelContainer.new()
	callout_label = Label.new()
	callout_label.text = "База КТ"
	callout_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	callout_label.add_theme_font_size_override("font_size", 13)
	callout_label.modulate = Color(0.45, 1.0, 0.60)
	callout_box.add_child(callout_label)
	tl.add_child(callout_box)

	var perf_box := PanelContainer.new()
	perf_label = Label.new()
	perf_label.text = "VSync · Vulkan"
	perf_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	perf_label.add_theme_font_size_override("font_size", 11)
	perf_label.modulate = Color(0.68, 0.88, 1.0)
	perf_box.add_child(perf_label)
	tl.add_child(perf_box)

	# Top-center Score & Timer
	var top_bar := PanelContainer.new()
	top_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	top_bar.offset_left = -255
	top_bar.offset_right = 255
	top_bar.offset_top = 12
	top_bar.offset_bottom = 52
	root_panel.add_child(top_bar)

	score_label = Label.new()
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	score_label.add_theme_font_size_override("font_size", 18)
	top_bar.add_child(score_label)

	# Top-right Killfeed (placed cleanly below Menu / Buy buttons!)
	killfeed_box = VBoxContainer.new()
	killfeed_box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	killfeed_box.offset_left = -360
	killfeed_box.offset_right = -14
	killfeed_box.offset_top = 68
	killfeed_box.offset_bottom = 260
	killfeed_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.add_child(killfeed_box)

	# Round Winner Banner
	banner_panel = PanelContainer.new()
	banner_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	banner_panel.offset_left = -240
	banner_panel.offset_right = 240
	banner_panel.offset_top = 74
	banner_panel.offset_bottom = 124
	banner_panel.visible = false
	root_panel.add_child(banner_panel)
	banner_label = Label.new()
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	banner_label.add_theme_font_size_override("font_size", 20)
	banner_label.modulate = Color(1.0, 0.85, 0.32)
	banner_panel.add_child(banner_label)

	# Bomb Plant / Defuse Progress Box
	progress_panel = PanelContainer.new()
	progress_panel.set_anchors_preset(Control.PRESET_CENTER)
	progress_panel.offset_left = -150
	progress_panel.offset_right = 150
	progress_panel.offset_top = 75
	progress_panel.offset_bottom = 132
	progress_panel.visible = false
	root_panel.add_child(progress_panel)
	var pvb := VBoxContainer.new()
	progress_panel.add_child(pvb)
	progress_label = Label.new()
	progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pvb.add_child(progress_label)
	progress_bar = ProgressBar.new()
	progress_bar.max_value = 100.0
	pvb.add_child(progress_bar)

	# Bottom Vitals Bar
	var vitals_box := PanelContainer.new()
	vitals_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	vitals_box.offset_left = -320
	vitals_box.offset_right = 320
	vitals_box.offset_top = -56
	vitals_box.offset_bottom = -12
	root_panel.add_child(vitals_box)

	vitals_label = Label.new()
	vitals_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vitals_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	vitals_label.add_theme_font_size_override("font_size", 17)
	vitals_label.modulate = Color(1.0, 0.86, 0.36)
	vitals_box.add_child(vitals_label)

	_build_touch_controls()
	_build_pause_panel()
	_build_buy_panel()


func _build_touch_controls() -> void:
	touch_layer = Control.new()
	touch_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	touch_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	touch_layer.visible = GameConfig.is_mobile
	root_panel.add_child(touch_layer)

	var actions := [
		["ОГОНЬ", Vector2(-130, -180), Vector2(105, 105), func(p): player.touch_firing = p],
		["ЗУМ", Vector2(-245, -155), Vector2(85, 64), func(p): if p: player.toggle_scope()],
		["ПРЫЖОК", Vector2(-125, -265), Vector2(96, 56), func(p): player.touch_jump = p],
		["ПРИСЕД", Vector2(-245, -230), Vector2(88, 56), func(p): if p: player.touch_crouch = not player.touch_crouch],
		["ПЕРЕЗ.", Vector2(-345, -155), Vector2(82, 56), func(p): if p: player.start_reload()],
		["C4 / E", Vector2(-345, -230), Vector2(82, 56), func(p): player.touch_use = p],
		["$ КУП.", Vector2(-120, 68), Vector2(96, 44), func(p): if p: toggle_buy_menu()],
		["МЕНЮ", Vector2(-226, 68), Vector2(96, 44), func(p): if p: toggle_pause()]
	]
	for a in actions:
		var btn := Button.new()
		btn.text = str(a[0])
		btn.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT if a[1].y < 0 else Control.PRESET_TOP_RIGHT)
		btn.offset_left = a[1].x; btn.offset_top = a[1].y
		btn.offset_right = a[1].x + a[2].x; btn.offset_bottom = a[1].y + a[2].y
		btn.button_down.connect(func(): a[3].call(true))
		btn.button_up.connect(func(): a[3].call(false))
		touch_layer.add_child(btn)


func _build_pause_panel() -> void:
	pause_panel = PanelContainer.new()
	pause_panel.set_anchors_preset(Control.PRESET_CENTER)
	pause_panel.offset_left = -230; pause_panel.offset_right = 230
	pause_panel.offset_top = -190; pause_panel.offset_bottom = 190
	pause_panel.visible = false
	root_panel.add_child(pause_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	pause_panel.add_child(vb)

	var title := Label.new()
	title.text = "Пауза · Графика и VSync (Vulkan)"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 18)
	title.modulate = Color(1.0, 0.84, 0.36)
	vb.add_child(title)

	var gfx_opt := OptionButton.new()
	for pair in [["Графика: Авто", "auto"], ["Ультра (ПК SSR/Bloom)", "ultra"], ["Высокое", "high"], ["Среднее", "medium"], ["Производительность", "low"]]:
		gfx_opt.add_item(pair[0])
		gfx_opt.set_item_metadata(gfx_opt.item_count - 1, pair[1])
		if pair[1] == GameConfig.graphics_preset: gfx_opt.select(gfx_opt.item_count - 1)
	gfx_opt.item_selected.connect(func(i): GameConfig.set_graphics_preset(str(gfx_opt.get_item_metadata(i))))
	vb.add_child(gfx_opt)

	var fps_opt := OptionButton.new()
	for pair in [["Native VSync (ПК — плавно)", 0], ["60 FPS", 60], ["90 FPS", 90], ["120 FPS", 120]]:
		fps_opt.add_item(pair[0])
		fps_opt.set_item_metadata(fps_opt.item_count - 1, pair[1])
		if int(pair[1]) == GameConfig.fps_mode: fps_opt.select(fps_opt.item_count - 1)
	fps_opt.item_selected.connect(func(i): GameConfig.set_fps_mode(int(fps_opt.get_item_metadata(i))))
	vb.add_child(fps_opt)

	var resume_btn := Button.new()
	resume_btn.text = "Вернуться в бой"
	resume_btn.pressed.connect(toggle_pause)
	vb.add_child(resume_btn)

	var restart_btn := Button.new()
	restart_btn.text = "Новый раунд"
	restart_btn.pressed.connect(func():
		toggle_pause()
		restart_round_requested.emit()
	)
	vb.add_child(restart_btn)

	var menu_btn := Button.new()
	menu_btn.text = "В главное меню"
	menu_btn.pressed.connect(func():
		pause_panel.visible = false
		return_to_menu_requested.emit()
	)
	vb.add_child(menu_btn)


func _build_buy_panel() -> void:
	buy_panel = PanelContainer.new()
	buy_panel.set_anchors_preset(Control.PRESET_CENTER)
	buy_panel.offset_left = -420; buy_panel.offset_right = 420
	buy_panel.offset_top = -265; buy_panel.offset_bottom = 265
	buy_panel.visible = false
	root_panel.add_child(buy_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	buy_panel.add_child(vb)

	var top := HBoxContainer.new()
	vb.add_child(top)
	var title := Label.new()
	title.text = "Арсенал CS 1.6 (B — закрыть)"
	title.add_theme_font_size_override("font_size", 18)
	title.modulate = Color(1.0, 0.85, 0.36)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	buy_money_lbl = Label.new()
	buy_money_lbl.text = "БЮДЖЕТ: $800"
	buy_money_lbl.modulate = Color(0.45, 1.0, 0.56)
	top.add_child(buy_money_lbl)
	var close_btn := Button.new()
	close_btn.text = "Закрыть"
	close_btn.pressed.connect(toggle_buy_menu)
	top.add_child(close_btn)

	# Category Filter Row
	var cat_row := HBoxContainer.new()
	cat_row.add_theme_constant_override("separation", 5)
	vb.add_child(cat_row)
	for pair in [["Все", "all"], ["Пистолеты", "pistols"], ["Дробовики", "shotguns"], ["ПП", "smgs"], ["Винтовки", "rifles"], ["Снайперки", "snipers"], ["Снаряжение", "gear"]]:
		var cb := Button.new()
		cb.text = pair[0]
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.pressed.connect(func():
			_active_buy_cat = pair[1]
			_populate_buy_grid()
		)
		cat_row.add_child(cb)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(scroll)

	buy_grid = GridContainer.new()
	buy_grid.columns = 3
	buy_grid.add_theme_constant_override("h_separation", 8)
	buy_grid.add_theme_constant_override("v_separation", 8)
	buy_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(buy_grid)


func _populate_buy_grid() -> void:
	if buy_grid == null or player == null: return
	for c in buy_grid.get_children():
		buy_grid.remove_child(c)
		c.queue_free()

	# Tactical Gear & Grenades
	if _active_buy_cat == "all" or _active_buy_cat == "gear":
		var gear_items := [
			["kevlar", "Бронежилет (100)", 650],
			["kevlar_helmet", "Броня + Шлем", 1000],
			["he", "HE Граната", 300],
			["flash", "Светошумовая", 200],
			["smoke", "Дымовая", 300]
		]
		if player.team == "CT":
			gear_items.append(["defuser", "Щипцы сапёра (C4)", 200])
		for g in gear_items:
			var btn := Button.new()
			btn.text = "%s\n$%d" % [g[1], g[2]]
			btn.custom_minimum_size = Vector2(240, 54)
			btn.pressed.connect(func():
				if player.buy_catalog_item(str(g[0])):
					_refresh_labels()
			)
			buy_grid.add_child(btn)

	if _active_buy_cat == "gear": return

	for wid in WeaponCatalog.weapons.keys():
		var wep := WeaponCatalog.get_weapon(str(wid))
		var team_req: String = str(wep.get("team", "ANY")).to_upper()
		if team_req != "ANY" and team_req != "BOTH" and not team_req.is_empty() and team_req != player.team:
			continue
		var slot: String = str(wep.get("slot", ""))
		if slot != "primary" and slot != "secondary":
			continue
		var cat: String = str(wep.get("category", "rifles"))
		if _active_buy_cat != "all":
			if _active_buy_cat == "rifles" and cat == "heavy":
				pass
			elif cat != _active_buy_cat:
				continue

		var btn := Button.new()
		btn.text = "%s\n$%d · Урон %d · %d RPM" % [str(wep.get("name", wid)), int(wep.get("price", 0)), int(wep.get("damage", 30)), int(wep.get("rpm", 600))]
		btn.custom_minimum_size = Vector2(240, 56)
		btn.pressed.connect(func():
			if player.buy_catalog_item(str(wid)):
				toggle_buy_menu()
		)
		buy_grid.add_child(btn)
