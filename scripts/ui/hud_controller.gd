extends CanvasLayer
class_name HudController
## Complete Cross-Platform In-Game HUD:
## - Rotating Radar, Callout & Live Telemetry (FPS · 1% low · ms · Vulkan/Mobile)
## - Round Score, Timer, Killfeed, Dynamic Crosshair & Hitmarker
## - CS 1.6 Buy Menu (B) & Pause/Live Graphics Menu (Esc/Tab)
## - Adaptive Touch Controls (shown automatically on Android/touch, hidden on PC!)

signal return_to_menu_requested()
signal restart_round_requested()

var player: PlayerController = null
var world: Dust2World = null
var scores: Dictionary = {"CT": 0, "T": 0}
var round_time_left: float = 115.0

var root_panel: Control = null
var radar: TacticalRadar = null
var callout_label: Label = null
var perf_label: Label = null
var score_label: Label = null
var vitals_label: Label = null
var killfeed_box: VBoxContainer = null
var hitmarker_lbl: Label = null
var scope_overlay: ColorRect = null

var pause_panel: PanelContainer = null
var buy_panel: PanelContainer = null
var buy_grid: GridContainer = null
var touch_layer: Control = null

var _hitmarker_timer: float = 0.0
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
	_hitmarker_timer = 0.14
	if hitmarker_lbl:
		hitmarker_lbl.visible = true
		hitmarker_lbl.modulate = Color(1.0, 0.22, 0.18) if is_hs else Color(1.0, 0.72, 0.16)


func push_killfeed(text: String) -> void:
	if killfeed_box == null:
		return
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.modulate = Color(0.96, 0.92, 0.78)
	killfeed_box.add_child(lbl)
	if killfeed_box.get_child_count() > 5:
		killfeed_box.get_child(0).queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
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
			if player:
				player.touch_move_vec = Vector2.ZERO
		elif ev.index == _touch_look_id:
			_touch_look_id = -1


func _handle_screen_drag(ev: InputEventScreenDrag) -> void:
	if player == null:
		return
	if ev.index == _touch_move_id:
		var delta_v := (ev.position - _touch_move_origin) / 68.0
		if delta_v.length() > 1.0:
			delta_v = delta_v.normalized()
		player.touch_move_vec = Vector2(delta_v.x, -delta_v.y)
	elif ev.index == _touch_look_id:
		var s: float = GameConfig.touch_sensitivity
		player.apply_look_delta(ev.relative.x * s, ev.relative.y * s)


func toggle_pause() -> void:
	if buy_panel and buy_panel.visible:
		buy_panel.visible = false
	if pause_panel == null:
		return
	pause_panel.visible = not pause_panel.visible
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if pause_panel.visible else Input.MOUSE_MODE_CAPTURED)


func toggle_buy_menu() -> void:
	if pause_panel and pause_panel.visible:
		pause_panel.visible = false
	if buy_panel == null:
		return
	buy_panel.visible = not buy_panel.visible
	if buy_panel.visible:
		_populate_buy_grid()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if buy_panel.visible else Input.MOUSE_MODE_CAPTURED)


func _process(delta: float) -> void:
	if not visible or player == null:
		return
	if _hitmarker_timer > 0.0:
		_hitmarker_timer -= delta
		if _hitmarker_timer <= 0.0 and hitmarker_lbl:
			hitmarker_lbl.visible = false

	if scope_overlay:
		var wep := WeaponCatalog.get_weapon(player.active_weapon)
		scope_overlay.visible = player.scope_level > 0 and not bool(wep.get("singleZoom", false))

	_hud_timer += delta
	if _hud_timer >= 0.10:
		_hud_timer = 0.0
		_refresh_labels()


func _refresh_labels() -> void:
	if callout_label:
		callout_label.text = Dust2World.get_callout(player.global_position)
	if perf_label:
		perf_label.text = GameConfig.get_telemetry_string()
	if score_label:
		var mins: int = int(round_time_left) / 60
		var secs: int = int(round_time_left) % 60
		score_label.text = "CT %d   |   %d:%02d   |   %d T" % [scores["CT"], mins, secs, scores["T"]]
	if vitals_label:
		var wid: String = player.active_weapon
		var wep := WeaponCatalog.get_weapon(wid)
		var mag: int = int(player.ammo.get(wid, 0))
		var res: int = int(player.reserve.get(wid, 0))
		var ammo_txt := "%d / %d" % [mag, res] if int(wep.get("magSize", 0)) > 0 else "—"
		vitals_label.text = "HP %d   БРОНЯ %d   $%d   |   %s  %s" % [player.hp, player.armor, player.money, str(wep.get("name", wid)), ammo_txt]


func _build_hud_ui() -> void:
	root_panel = Control.new()
	root_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root_panel)

	# Sniper dark mask
	scope_overlay = ColorRect.new()
	scope_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	scope_overlay.color = Color(0.0, 0.0, 0.0, 0.55)
	scope_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scope_overlay.visible = false
	root_panel.add_child(scope_overlay)

	# Top-left Radar + Callout + Telemetry Pill
	var tl := VBoxContainer.new()
	tl.position = Vector2(14, 14)
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.add_child(tl)

	radar = TacticalRadar.new()
	radar.custom_minimum_size = Vector2(148, 148)
	tl.add_child(radar)

	callout_label = Label.new()
	callout_label.text = "База КТ"
	callout_label.add_theme_font_size_override("font_size", 14)
	callout_label.modulate = Color(0.45, 1.0, 0.60)
	tl.add_child(callout_label)

	perf_label = Label.new()
	perf_label.text = "60 FPS · VSync"
	perf_label.add_theme_font_size_override("font_size", 12)
	perf_label.modulate = Color(0.68, 0.88, 1.0)
	tl.add_child(perf_label)

	# Top-center Score & Timer
	var top_bar := PanelContainer.new()
	top_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	top_bar.offset_left = -160
	top_bar.offset_right = 160
	top_bar.offset_top = 12
	top_bar.offset_bottom = 48
	root_panel.add_child(top_bar)

	score_label = Label.new()
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	score_label.add_theme_font_size_override("font_size", 18)
	top_bar.add_child(score_label)

	# Top-right Killfeed
	killfeed_box = VBoxContainer.new()
	killfeed_box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	killfeed_box.offset_left = -320
	killfeed_box.offset_right = -14
	killfeed_box.offset_top = 14
	killfeed_box.offset_bottom = 180
	killfeed_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_panel.add_child(killfeed_box)

	# Center Crosshair & Hitmarker
	var ch := Label.new()
	ch.text = "+"
	ch.set_anchors_preset(Control.PRESET_CENTER)
	ch.offset_left = -14
	ch.offset_right = 14
	ch.offset_top = -18
	ch.offset_bottom = 18
	ch.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ch.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ch.add_theme_font_size_override("font_size", 28)
	ch.modulate = Color(0.22, 1.0, 0.12)
	root_panel.add_child(ch)

	hitmarker_lbl = Label.new()
	hitmarker_lbl.text = "×"
	hitmarker_lbl.set_anchors_preset(Control.PRESET_CENTER)
	hitmarker_lbl.offset_left = -18
	hitmarker_lbl.offset_right = 18
	hitmarker_lbl.offset_top = -22
	hitmarker_lbl.offset_bottom = 22
	hitmarker_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hitmarker_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hitmarker_lbl.add_theme_font_size_override("font_size", 32)
	hitmarker_lbl.visible = false
	root_panel.add_child(hitmarker_lbl)

	# Bottom Vitals Bar
	var vitals_box := PanelContainer.new()
	vitals_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	vitals_box.offset_left = -280
	vitals_box.offset_right = 280
	vitals_box.offset_top = -54
	vitals_box.offset_bottom = -12
	root_panel.add_child(vitals_box)

	vitals_label = Label.new()
	vitals_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vitals_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	vitals_label.add_theme_font_size_override("font_size", 17)
	vitals_label.modulate = Color(1.0, 0.85, 0.35)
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
		["$ КУП.", Vector2(-120, 68), Vector2(96, 44), func(p): if p: toggle_buy_menu()],
		["МЕНЮ", Vector2(-226, 68), Vector2(96, 44), func(p): if p: toggle_pause()]
	]
	for a in actions:
		var btn := Button.new()
		btn.text = str(a[0])
		btn.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT if a[1].y < 0 else Control.PRESET_TOP_RIGHT)
		btn.offset_left = a[1].x
		btn.offset_top = a[1].y
		btn.offset_right = a[1].x + a[2].x
		btn.offset_bottom = a[1].y + a[2].y
		btn.button_down.connect(func(): a[3].call(true))
		btn.button_up.connect(func(): a[3].call(false))
		touch_layer.add_child(btn)


func _build_pause_panel() -> void:
	pause_panel = PanelContainer.new()
	pause_panel.set_anchors_preset(Control.PRESET_CENTER)
	pause_panel.offset_left = -220
	pause_panel.offset_right = 220
	pause_panel.offset_top = -180
	pause_panel.offset_bottom = 180
	pause_panel.visible = false
	root_panel.add_child(pause_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	pause_panel.add_child(vb)

	var title := Label.new()
	title.text = "Пауза и Настройки (Vulkan / Native)"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 18)
	vb.add_child(title)

	var gfx_opt := OptionButton.new()
	for pair in [["Авто", "auto"], ["Ультра (ПК SSR/Bloom)", "ultra"], ["Высокое", "high"], ["Среднее", "medium"], ["Производительность", "low"]]:
		gfx_opt.add_item(pair[0])
		gfx_opt.set_item_metadata(gfx_opt.item_count - 1, pair[1])
	gfx_opt.item_selected.connect(func(i): GameConfig.set_graphics_preset(str(gfx_opt.get_item_metadata(i))))
	vb.add_child(gfx_opt)

	var fps_opt := OptionButton.new()
	for pair in [["Native VSync (ПК — плавно)", 0], ["60 FPS", 60], ["90 FPS", 90], ["120 FPS", 120]]:
		fps_opt.add_item(pair[0])
		fps_opt.set_item_metadata(fps_opt.item_count - 1, pair[1])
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
	buy_panel.offset_left = -380
	buy_panel.offset_right = 380
	buy_panel.offset_top = -240
	buy_panel.offset_bottom = 240
	buy_panel.visible = false
	root_panel.add_child(buy_panel)

	var vb := VBoxContainer.new()
	buy_panel.add_child(vb)

	var top := HBoxContainer.new()
	vb.add_child(top)
	var title := Label.new()
	title.text = "Арсенал CS 1.6 (Нажми B для закрытия)"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "Закрыть"
	close_btn.pressed.connect(toggle_buy_menu)
	top.add_child(close_btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(scroll)

	buy_grid = GridContainer.new()
	buy_grid.columns = 3
	buy_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(buy_grid)


func _populate_buy_grid() -> void:
	if buy_grid == null or player == null:
		return
	for c in buy_grid.get_children():
		c.queue_free()
	for wid in WeaponCatalog.weapons.keys():
		var wep := WeaponCatalog.get_weapon(str(wid))
		var team_req: String = str(wep.get("team", "BOTH"))
		if team_req != "BOTH" and team_req != player.team:
			continue
		var slot: String = str(wep.get("slot", ""))
		if slot != "primary" and slot != "secondary":
			continue
		var btn := Button.new()
		btn.text = "%s\n$%d · DMG %d" % [str(wep.get("name", wid)), int(wep.get("price", 0)), int(wep.get("damage", 30))]
		btn.custom_minimum_size = Vector2(220, 56)
		btn.pressed.connect(func():
			if player.buy_item(str(wid)):
				toggle_buy_menu()
		)
		buy_grid.add_child(btn)
