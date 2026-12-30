extends Node3D
## Main Game Coordinator for CS Dust 2 Native v1.4 (Vulkan Forward+ / Mobile):
## - Unified Cross-Play Multiplayer (Web Browser <-> Windows PC <-> Android APK) over Public Cloud,
##   Local Wi-Fi LAN, or 4-letter Running Round ID (using exact web server.js / game.js protocol!)
## - Full In-App Local & Cloud OTA Updater (progress bar, SHA-256 verification, local .pck import & hot reload)
## - Full Solo vs Bots mode with Dijkstra AI, C4 Bomb plant/defuse loop, and 1:1 Dust 2 map.

var world: Dust2World = null
var fx_manager: CombatFxManager = null
var player: PlayerController = null
var hud: HudController = null
var bots: Array[BotController] = []
var remote_players: Dictionary = {} # peer_id -> RemotePlayer (humans + host-synced bot proxies!)
var menu_camera: Camera3D = null
var world_c4_mesh: Node3D = null

# Main Menu & Tabbed UI references
var menu_layer: CanvasLayer = null
var tab_solo: VBoxContainer = null
var tab_network: VBoxContainer = null
var tab_updates: VBoxContainer = null
var op_grid: HBoxContainer = null
var op_desc_lbl: Label = null

# Network Lobby UI
var net_status_lbl: Label = null
var net_server_input: LineEdit = null
var net_name_input: LineEdit = null
var net_code_input: LineEdit = null
var net_rooms_box: VBoxContainer = null
var net_active_room_card: PanelContainer = null
var net_room_id_lbl: Label = null
var net_room_players_lbl: Label = null

# In-App Updater UI
var ota_status_lbl: Label = null
var ota_source_input: LineEdit = null
var ota_local_pck_input: LineEdit = null
var ota_progress_bar: ProgressBar = null
var ota_detail_lbl: Label = null
var ota_install_btn: Button = null
var ota_apply_btn: Button = null
var ota_binary_btn: Button = null

# Match & C4 Round State
var in_match: bool = false
var is_online_match: bool = false
var scores: Dictionary = {"CT": 0, "T": 0}
var round_number: int = 1
var round_phase: String = "live"
var freeze_timer: float = 0.0
var round_time: float = 115.0
var round_over_timer: float = 0.0
var menu_orbit_angle: float = 0.0

var bomb_planted: bool = false
var bomb_site: String = "A"
var bomb_pos: Vector3 = Vector3.ZERO
var bomb_timer: float = 40.0
var bomb_beep_timer: float = 0.0
var plant_progress: float = 0.0
var defuse_progress: float = 0.0
var _plant_requested_frame: bool = false
var _defuse_requested_frame: bool = false


func _ready() -> void:
	world = Dust2World.new()
	world.name = "Dust2World"
	add_child(world)
	world.build_from_json("res://data/dust2_map.json")

	fx_manager = CombatFxManager.new()
	fx_manager.name = "CombatFxManager"
	add_child(fx_manager)

	world_c4_mesh = WeaponCatalog.instantiate_weapon_model("c4")
	world_c4_mesh.scale = Vector3.ONE * 1.35
	world_c4_mesh.visible = false
	add_child(world_c4_mesh)

	menu_camera = Camera3D.new()
	menu_camera.fov = 65.0
	menu_camera.position = Vector3(0.0, 20.0, 32.0)
	add_child(menu_camera)
	menu_camera.current = true

	player = PlayerController.new()
	player.name = "LocalPlayer"
	player.fx_manager = fx_manager
	player.world_ref = world
	player.visible = false
	add_child(player)
	player.hit_confirmed.connect(func(is_hs): hud.show_hitmarker(is_hs))
	player.killed_enemy.connect(_on_player_killed_enemy)
	player.player_died.connect(_on_player_died)
	player.damaged_feedback.connect(func(_amt): hud.trigger_damage_flash())
	player.flashed_feedback.connect(func(dur): hud.trigger_flashbang(dur))
	player.bomb_plant_requested.connect(func(): _plant_requested_frame = true)
	player.bomb_defuse_requested.connect(func(): _defuse_requested_frame = true)
	player.shot_fired.connect(_on_local_shot_fired)
	player.grenade_thrown_net.connect(_on_local_grenade_thrown)

	hud = HudController.new()
	add_child(hud)
	hud.return_to_menu_requested.connect(return_to_menu)
	hud.restart_round_requested.connect(func():
		if not is_online_match or NetworkManager.is_host:
			start_new_round()
	)

	_connect_network_signals()
	_connect_ota_signals()
	_build_main_menu()

	# Non-blocking background update check (never auto-downloads without user confirmation)
	AssetPatchManager.check_for_updates(false)


func _connect_ota_signals() -> void:
	AssetPatchManager.status_changed.connect(func(_st, msg):
		if ota_status_lbl: ota_status_lbl.text = msg
		if ota_detail_lbl: ota_detail_lbl.text = msg
	)
	AssetPatchManager.download_progress.connect(func(_pid, ratio, got_mb, tot_mb):
		if ota_progress_bar:
			ota_progress_bar.visible = true
			ota_progress_bar.value = clampf(ratio * 100.0, 0.0, 100.0)
		if ota_detail_lbl and tot_mb > 0.1:
			ota_detail_lbl.text = "Загружено %.1f / %.1f МБ (%d%%)" % [got_mb, tot_mb, int(ratio * 100.0)]
	)
	AssetPatchManager.update_discovered.connect(func(info: Dictionary):
		var has_u: bool = bool(info.get("has_update", false))
		if ota_install_btn:
			ota_install_btn.disabled = false
			ota_install_btn.text = ("Установить патч v%s (%.1f МБ)" % [str(info.get("remote_version", "")), float(info.get("pack_size_mb", 0.0))]) if has_u else "Переустановить патч контента"
		if ota_binary_btn:
			ota_binary_btn.visible = has_u and not str(info.get("binary_url", "")).is_empty()
	)
	AssetPatchManager.patch_ready_to_apply.connect(func(_ver: String):
		if ota_apply_btn:
			ota_apply_btn.visible = true
	)


func _connect_network_signals() -> void:
	NetworkManager.connection_changed.connect(func(ok: bool, txt: String):
		if net_status_lbl:
			net_status_lbl.text = txt
			net_status_lbl.modulate = Color(0.45, 1.0, 0.56) if ok else Color(1.0, 0.65, 0.40)
		if not ok and in_match and is_online_match:
			hud.show_round_banner("Соединение с сервером потеряно", 3.0)
	)
	NetworkManager.ping_updated.connect(func(ms: int):
		if net_status_lbl and NetworkManager.is_connected:
			net_status_lbl.text = "Подключено (%s) · Пинг %d мс" % [NetworkManager.server_url, ms]
	)
	NetworkManager.rooms_updated.connect(_refresh_rooms_list_ui)
	NetworkManager.room_joined.connect(func(room: Dictionary, _is_host: bool, _cid: String):
		_refresh_active_room_ui(room)
		_sync_remote_roster(room)
	)
	NetworkManager.room_updated.connect(func(room: Dictionary, info: Dictionary):
		_refresh_active_room_ui(room)
		_sync_remote_roster(room)
		var left_id := str(info.get("leftPlayerId", ""))
		if not left_id.is_empty():
			_remove_remote_player(left_id)
	)
	NetworkManager.room_left.connect(func():
		_refresh_active_room_ui({})
		_clear_remote_players()
	)
	NetworkManager.room_error.connect(func(msg: String):
		if net_status_lbl:
			net_status_lbl.text = "Ошибка: " + msg
			net_status_lbl.modulate = Color(1.0, 0.35, 0.30)
	)
	NetworkManager.remote_state_received.connect(_on_remote_state_received)
	NetworkManager.client_action_received.connect(_on_client_action_for_host)
	NetworkManager.world_snapshot_received.connect(_on_world_snapshot_received)
	NetworkManager.game_event_received.connect(_on_game_event_received)


func _process(delta: float) -> void:
	if not in_match:
		menu_orbit_angle += delta * 0.14
		menu_camera.position = Vector3(sin(menu_orbit_angle) * 34.0, 17.5, cos(menu_orbit_angle) * 34.0)
		menu_camera.look_at(Vector3(0.0, 2.0, -6.0), Vector3.UP)
		world.update_weather(delta, menu_camera.position)
		world.update_planar_reflections(menu_camera)
		return

	world.update_weather(delta, player.camera.global_position)
	world.update_planar_reflections(player.camera)

	# 1. Online Replication: 24 Hz local player_state + 20 Hz Host world_snapshot!
	if is_online_match and NetworkManager.is_in_room:
		var skin_id: String = GameConfig.selected_skin_ct if player.team == "CT" else GameConfig.selected_skin_t
		NetworkManager.send_player_state({
			"x": snappedf(player.global_position.x, 0.01),
			"y": snappedf(player.global_position.y, 0.01),
			"z": snappedf(player.global_position.z, 0.01),
			"vx": snappedf(player.velocity.x, 0.01),
			"vy": snappedf(player.velocity.y, 0.01),
			"vz": snappedf(player.velocity.z, 0.01),
			"ground": player.is_on_floor(),
			"yaw": snappedf(player.rotation.y, 0.01),
			"pitch": snappedf(player.head.rotation.x if player.head else 0.0, 0.01),
			"crouch": player.is_crouching,
			"wep": player.active_weapon,
			"skin": skin_id,
			"reload": player._reload_timer > 0.0
		})
		if NetworkManager.is_host:
			_send_host_world_snapshot()

	# Client-side round updates come from Host snapshots/events; Host/Solo runs authoritative timers!
	if is_online_match and not NetworkManager.is_host:
		_process_client_bomb_and_actions(delta)
		return

	# Authoritative Round Freeze / Live / Over loop (Solo & Host)
	if round_phase == "freeze":
		freeze_timer -= delta
		if freeze_timer <= 0.0:
			round_phase = "live"
			player.round_frozen = false
			for b in bots: b.round_frozen = false
		return

	if round_phase == "over":
		round_over_timer -= delta
		if round_over_timer <= 0.0:
			start_new_round()
		return

	if not bomb_planted:
		round_time = maxf(0.0, round_time - delta)
		hud.round_time_left = round_time
		if round_time <= 0.0:
			_end_round("CT", "Время вышло — Спецназ победил!")
			return

	_process_bomb_loop(delta)


func _process_client_bomb_and_actions(delta: float) -> void:
	if _plant_requested_frame and not bomb_planted and player.alive and player.team == "T" and player.has_c4:
		var site := _get_bombsite_at(player.global_position)
		if not site.is_empty():
			plant_progress += delta / 3.2
			hud.set_action_progress(true, "Установка C4 на точке %s..." % site, plant_progress)
			if plant_progress >= 1.0:
				plant_progress = 0.0
				hud.set_action_progress(false)
				NetworkManager.send_player_action({
					"kind": "plant_c4", "site": site,
					"x": player.global_position.x, "y": player.global_position.y, "z": player.global_position.z
				})
	else:
		plant_progress = 0.0

	if _defuse_requested_frame and bomb_planted and player.alive and player.team == "CT" and player.global_position.distance_to(bomb_pos) < 3.4:
		var need_sec: float = 5.0 if player.has_defuser else 10.0
		defuse_progress += delta / need_sec
		hud.set_action_progress(true, "Обезвреживание C4...", defuse_progress)
		if defuse_progress >= 1.0:
			defuse_progress = 0.0
			hud.set_action_progress(false)
			NetworkManager.send_player_action({"kind": "defuse_c4"})
	else:
		defuse_progress = 0.0

	if plant_progress == 0.0 and defuse_progress == 0.0:
		hud.set_action_progress(false)
	_plant_requested_frame = false
	_defuse_requested_frame = false

	if bomb_planted:
		bomb_timer = maxf(0.0, bomb_timer - delta)
		hud.bomb_time_left = bomb_timer
		bomb_beep_timer -= delta
		if bomb_beep_timer <= 0.0:
			var urgency := clampf(1.0 - bomb_timer / 40.0, 0.0, 1.0)
			bomb_beep_timer = lerpf(0.95, 0.14, urgency * urgency)
			AudioManager.play_sfx_3d("c4_beep", bomb_pos, 2.0, 0.01)


func _process_bomb_loop(delta: float) -> void:
	if _plant_requested_frame and not bomb_planted and player.alive and player.team == "T" and player.has_c4:
		var site := _get_bombsite_at(player.global_position)
		if not site.is_empty():
			plant_progress += delta / 3.2
			hud.set_action_progress(true, "Установка C4 на точке %s..." % site, plant_progress)
			if plant_progress >= 1.0:
				plant_progress = 0.0
				player.has_c4 = false
				_trigger_bomb_planted(player.global_position, site)
	else:
		plant_progress = 0.0

	if _defuse_requested_frame and bomb_planted and player.alive and player.team == "CT" and player.global_position.distance_to(bomb_pos) < 3.4:
		var need_sec: float = 5.0 if player.has_defuser else 10.0
		defuse_progress += delta / need_sec
		hud.set_action_progress(true, "Обезвреживание C4...", defuse_progress)
		if defuse_progress >= 1.0:
			defuse_progress = 0.0
			_trigger_bomb_defused()
	else:
		defuse_progress = 0.0

	if plant_progress == 0.0 and defuse_progress == 0.0:
		hud.set_action_progress(false)
	_plant_requested_frame = false
	_defuse_requested_frame = false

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


func _trigger_bomb_planted(pos: Vector3, site: String) -> void:
	bomb_planted = true
	bomb_site = site
	bomb_pos = pos
	bomb_timer = 40.0
	bomb_beep_timer = 0.2
	world_c4_mesh.global_position = bomb_pos + Vector3(0.0, 0.06, 0.0)
	world_c4_mesh.visible = true
	hud.bomb_planted = true
	hud.set_action_progress(false)
	hud.show_round_banner("Бомба установлена на точке %s!" % site, 2.4)
	AudioManager.play_sfx("c4_beep", -2.0)
	if is_online_match and NetworkManager.is_host:
		NetworkManager.send_host_event({
			"kind": "bomb_planted", "site": site,
			"x": pos.x, "y": pos.y, "z": pos.z
		})


func _trigger_bomb_defused() -> void:
	bomb_planted = false
	world_c4_mesh.visible = false
	hud.bomb_planted = false
	hud.set_action_progress(false)
	_end_round("CT", "Бомба обезврежена! Спецназ победил!")


# =========================================================================
# MATCH START / STOP / ROUNDS
# =========================================================================

func start_match(online: bool = false) -> void:
	is_online_match = online and NetworkManager.is_in_room
	in_match = true
	scores = {"CT": 0, "T": 0}
	round_number = 1
	hud.scores = scores
	menu_layer.visible = false
	hud.visible = true
	player.visible = true
	player.money = GameConfig.start_money
	player.kills = 0
	player.deaths = 0
	player.camera.current = true
	hud.bind_match(player, world)

	if is_online_match and not NetworkManager.is_host:
		# Client joins an already running round (Web Host or Native Host!)
		for b in bots:
			if is_instance_valid(b): b.queue_free()
		bots.clear()
		_sync_remote_roster(NetworkManager.current_room)
		var p_spawns: Array = world.spawns.get(GameConfig.selected_team, [])
		var sp := _spawn_dict_to_vec(p_spawns[1 % max(1, p_spawns.size())]) if not p_spawns.is_empty() else Vector3(12.0, -1.2, -18.0)
		player.reset_loadout(GameConfig.selected_team, true)
		player.spawn_at(sp, 0.0)
		player.round_frozen = false
		hud.show_round_banner("Вы в раунде ID: %s" % NetworkManager.room_code, 2.6)
	else:
		_spawn_bots()
		if is_online_match:
			_sync_remote_roster(NetworkManager.current_room)
		start_new_round()

	if not GameConfig.is_mobile:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func return_to_menu() -> void:
	in_match = false
	is_online_match = false
	hud.visible = false
	player.visible = false
	world_c4_mesh.visible = false
	menu_layer.visible = true
	menu_camera.current = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	for b in bots:
		if is_instance_valid(b): b.queue_free()
	bots.clear()
	_clear_remote_players()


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
	freeze_timer = 2.0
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
		var bsp := _spawn_dict_to_vec(list[idx % list.size()]) if not list.is_empty() else Vector3(0.0, 0.5, 0.0)
		var byaw: float = float(list[idx % list.size()].get("yaw", 0.0)) if not list.is_empty() else 0.0
		b.spawn_at(bsp, byaw, t_site)
		b.round_frozen = true

	for rp in remote_players.values():
		var r: RemotePlayer = rp as RemotePlayer
		if not r.is_bot_proxy:
			r.alive = true
			r.hp = 100

	var banner := "Раунд %d · ID: %s" % [round_number, NetworkManager.room_code] if is_online_match else "Раунд %d — В бой!" % round_number
	hud.show_round_banner(banner, 2.2)

	if is_online_match and NetworkManager.is_host:
		NetworkManager.send_host_event({
			"kind": "round_start",
			"roundNumber": round_number,
			"scores": scores
		})


func _end_round(winner: String, reason: String) -> void:
	round_phase = "over"
	scores[winner] += 1
	round_number += 1
	hud.scores = scores
	hud.show_round_banner(reason, 3.0)
	player.money = mini(16000, player.money + (3250 if player.team == winner else 1900))
	round_over_timer = 3.2
	if is_online_match and NetworkManager.is_host:
		NetworkManager.send_host_event({
			"kind": "round_end",
			"scores": scores,
			"title": reason,
			"reasonText": "Следующий раунд через 3 сек."
		})


# =========================================================================
# CROSS-PLAY NETWORK REPLICATION (100% COMPATIBLE WITH WEB game.js!)
# =========================================================================

func _sync_remote_roster(room: Dictionary) -> void:
	var seen: Dictionary = {}
	for p in room.get("players", []):
		if not (p is Dictionary): continue
		var pid: String = str(p.get("id", ""))
		if pid.is_empty() or pid == NetworkManager.client_id: continue
		seen[pid] = true
		if not remote_players.has(pid):
			var rp := RemotePlayer.new()
			rp.name = "Peer_" + pid
			rp.setup(pid, str(p.get("name", "Игрок")), str(p.get("team", "CT")), str(p.get("skin", "")), false)
			add_child(rp)
			remote_players[pid] = rp
	for pid in remote_players.keys():
		var rp: RemotePlayer = remote_players[pid]
		if not rp.is_bot_proxy and not seen.has(pid):
			_remove_remote_player(str(pid))


func _remove_remote_player(pid: String) -> void:
	if remote_players.has(pid):
		var rp = remote_players[pid]
		if is_instance_valid(rp): rp.queue_free()
		remote_players.erase(pid)


func _clear_remote_players() -> void:
	for rp in remote_players.values():
		if is_instance_valid(rp): rp.queue_free()
	remote_players.clear()


func _on_remote_state_received(pid: String, st: Dictionary) -> void:
	if not in_match: return
	var rp: RemotePlayer = remote_players.get(pid, null)
	if rp != null:
		rp.apply_network_state(st)


func _on_local_shot_fired(weapon_id: String, origin: Vector3, muzzle_pos: Vector3, end_pos: Vector3, hit_peer_id: String, hit_zone: String, hit_dist: float) -> void:
	if not is_online_match or not NetworkManager.is_in_room:
		return
	var o_dict := {"x": origin.x, "y": origin.y, "z": origin.z}
	var m_dict := {"x": muzzle_pos.x, "y": muzzle_pos.y, "z": muzzle_pos.z}
	var e_dict := {"x": end_pos.x, "y": end_pos.y, "z": end_pos.z}

	if NetworkManager.is_host:
		if not hit_peer_id.is_empty():
			_apply_host_damage_to_peer(GameConfig.player_name, hit_peer_id, weapon_id, hit_zone, hit_dist)
		NetworkManager.send_host_event({
			"kind": "fx_shot", "shooterId": NetworkManager.client_id, "weaponId": weapon_id,
			"origin": o_dict, "tracerStart": m_dict, "endPoint": e_dict
		})
	else:
		if not hit_peer_id.is_empty():
			NetworkManager.send_player_action({
				"kind": "client_shot", "weaponId": weapon_id,
				"origin": o_dict, "tracerStart": m_dict, "endPoint": e_dict,
				"hitTargetId": hit_peer_id, "hitZone": hit_zone, "distance": hit_dist
			})
		else:
			NetworkManager.send_player_action({
				"kind": "fx_shot", "shooterId": NetworkManager.client_id, "weaponId": weapon_id,
				"origin": o_dict, "tracerStart": m_dict, "endPoint": e_dict
			})


func _on_local_grenade_thrown(kind: String, origin: Vector3, vel: Vector3) -> void:
	if not is_online_match or not NetworkManager.is_in_room:
		return
	var evt := {
		"kind": "grenade_thrown", "grenadeType": kind,
		"origin": {"x": origin.x, "y": origin.y, "z": origin.z},
		"vel": {"x": vel.x, "y": vel.y, "z": vel.z},
		"ownerId": NetworkManager.client_id, "team": player.team
	}
	if NetworkManager.is_host:
		NetworkManager.send_host_event(evt)
	else:
		NetworkManager.send_player_action(evt)


func _apply_host_damage_to_peer(attacker_name: String, target_id: String, weapon_id: String, zone: String, dist: float) -> void:
	var wep := WeaponCatalog.get_weapon(weapon_id)
	var rp: RemotePlayer = remote_players.get(target_id, null)
	if rp != null and rp.alive:
		var dmg := WeaponCatalog.compute_damage(wep, zone, rp.armor, rp.has_helmet, dist)
		rp.hp = maxi(0, rp.hp - int(dmg["health_damage"]))
		rp.armor = maxi(0, rp.armor - int(dmg["armor_damage"]))
		NetworkManager.send_host_event({"kind": "player_damaged", "targetId": target_id, "hp": rp.hp, "armor": rp.armor})
		if rp.hp <= 0:
			rp.alive = false
			var is_hs: bool = (zone == "head")
			var wname: String = str(wep.get("name", weapon_id))
			hud.push_killfeed("%s [%s%s] %s" % [attacker_name, wname, " ★" if is_hs else "", rp.player_name])
			NetworkManager.send_host_event({
				"kind": "kill", "victimId": target_id, "victimName": rp.player_name,
				"killerName": attacker_name, "weaponName": wname, "headshot": is_hs
			})
			_check_round_winner()
		return
	# Also check if client shot one of Host's bots (id = "bot_<idx>")
	if target_id.begins_with("bot_"):
		var bidx: int = int(target_id.trim_prefix("bot_"))
		if bidx >= 0 and bidx < bots.size() and bots[bidx].alive:
			var b: BotController = bots[bidx]
			var dmg := WeaponCatalog.compute_damage(wep, zone, b.armor, b.has_helmet, dist)
			if b.take_damage(float(dmg["health_damage"]), int(dmg["armor_damage"]), attacker_name):
				var wname: String = str(wep.get("name", weapon_id))
				NetworkManager.send_host_event({
					"kind": "kill", "victimId": target_id, "victimName": b.bot_name,
					"killerName": attacker_name, "weaponName": wname, "headshot": zone == "head"
				})


func _on_client_action_for_host(from_id: String, action: Dictionary) -> void:
	if not in_match or not NetworkManager.is_host:
		return
	var kind: String = str(action.get("kind", ""))
	var rp: RemotePlayer = remote_players.get(from_id, null)
	var sender_name: String = rp.player_name if rp else "Игрок"

	match kind:
		"client_shot", "fx_shot":
			_play_remote_shot_fx(action)
			var target_id: String = str(action.get("hitTargetId", ""))
			if kind == "client_shot" and not target_id.is_empty():
				if target_id == NetworkManager.client_id:
					var wep := WeaponCatalog.get_weapon(str(action.get("weaponId", "ak47")))
					var dmg := WeaponCatalog.compute_damage(wep, str(action.get("hitZone", "chest")), player.armor, player.has_helmet, float(action.get("distance", 15.0)))
					player.take_damage(float(dmg["health_damage"]), sender_name)
				else:
					_apply_host_damage_to_peer(sender_name, target_id, str(action.get("weaponId", "ak47")), str(action.get("hitZone", "chest")), float(action.get("distance", 15.0)))
			var fwd_ev := action.duplicate()
			fwd_ev["kind"] = "fx_shot"
			fwd_ev["shooterId"] = from_id
			NetworkManager.send_host_event(fwd_ev)
		"grenade_thrown":
			_spawn_replicated_grenade(action)
			NetworkManager.send_host_event(action)
		"plant_c4":
			if not bomb_planted:
				_trigger_bomb_planted(Vector3(float(action.get("x", 0)), float(action.get("y", 0)), float(action.get("z", 0))), str(action.get("site", "A")))
		"defuse_c4":
			if bomb_planted:
				_trigger_bomb_defused()


func _send_host_world_snapshot() -> void:
	var chars: Array = []
	var local_skin: String = GameConfig.selected_skin_ct if player.team == "CT" else GameConfig.selected_skin_t
	chars.append({
		"id": NetworkManager.client_id, "name": GameConfig.player_name, "isBot": false,
		"team": player.team, "skin": local_skin, "alive": player.alive, "hp": player.hp,
		"armor": player.armor, "money": player.money, "kills": player.kills, "deaths": player.deaths,
		"hasC4": player.has_c4, "x": snappedf(player.global_position.x, 0.01),
		"y": snappedf(player.global_position.y, 0.01), "z": snappedf(player.global_position.z, 0.01),
		"vy": snappedf(player.velocity.y, 0.01), "ground": player.is_on_floor(),
		"yaw": snappedf(player.rotation.y, 0.01), "pitch": 0.0, "crouch": player.is_crouching,
		"wep": player.active_weapon, "reload": player._reload_timer > 0.0
	})
	for pid in remote_players.keys():
		var rp: RemotePlayer = remote_players[pid]
		if rp.is_bot_proxy: continue
		chars.append({
			"id": rp.peer_id, "name": rp.player_name, "isBot": false, "team": rp.team,
			"skin": rp.skin_id, "alive": rp.alive, "hp": rp.hp, "armor": rp.armor,
			"money": 800, "kills": 0, "deaths": 0, "hasC4": rp.has_c4,
			"x": snappedf(rp.global_position.x, 0.01), "y": snappedf(rp.global_position.y, 0.01), "z": snappedf(rp.global_position.z, 0.01),
			"vy": 0.0, "ground": rp.on_ground, "yaw": snappedf(rp.target_yaw, 0.01), "pitch": 0.0,
			"crouch": rp.is_crouching, "wep": rp.active_weapon, "reload": false
		})
	for i in bots.size():
		var b: BotController = bots[i]
		chars.append({
			"id": "bot_%d" % i, "name": b.bot_name, "isBot": true, "team": b.team,
			"skin": b.skin_id, "alive": b.alive, "hp": b.hp, "armor": b.armor,
			"money": 800, "kills": 0, "deaths": 0, "hasC4": b.has_c4,
			"x": snappedf(b.global_position.x, 0.01), "y": snappedf(b.global_position.y, 0.01), "z": snappedf(b.global_position.z, 0.01),
			"vy": snappedf(b.velocity.y, 0.01), "ground": b.is_on_floor(),
			"yaw": snappedf(b.rotation.y - PI, 0.01), "pitch": 0.0, "crouch": b.is_crouching,
			"wep": b.active_weapon, "reload": false
		})
	NetworkManager.send_world_snapshot({
		"phase": round_phase,
		"remPhaseMs": int(round_time * 1000.0),
		"scores": scores,
		"bombPlanted": bomb_planted,
		"remBombMs": int(bomb_timer * 1000.0) if bomb_planted else 0,
		"chars": chars
	})


func _on_world_snapshot_received(snap: Dictionary) -> void:
	if not in_match or NetworkManager.is_host:
		return
	round_phase = str(snap.get("phase", "live"))
	round_time = float(snap.get("remPhaseMs", 115000)) * 0.001
	hud.round_time_left = round_time
	var sc = snap.get("scores", null)
	if sc is Dictionary:
		scores = {"CT": int(sc.get("CT", 0)), "T": int(sc.get("T", 0))}
		hud.scores = scores
	if bool(snap.get("bombPlanted", false)):
		bomb_planted = true
		bomb_timer = float(snap.get("remBombMs", 0)) * 0.001
		hud.bomb_planted = true
		hud.bomb_time_left = bomb_timer

	var seen_bots: Dictionary = {}
	for entry in snap.get("chars", []):
		if not (entry is Dictionary): continue
		var cid: String = str(entry.get("id", ""))
		if cid == NetworkManager.client_id:
			player.alive = bool(entry.get("alive", true))
			player.hp = int(entry.get("hp", player.hp))
			player.armor = int(entry.get("armor", player.armor))
			player.has_c4 = bool(entry.get("hasC4", false))
			continue
		var is_b: bool = bool(entry.get("isBot", false))
		if is_b:
			seen_bots[cid] = true
		var rp: RemotePlayer = remote_players.get(cid, null)
		if rp == null and is_b:
			rp = RemotePlayer.new()
			rp.name = "BotProxy_" + cid
			rp.setup(cid, str(entry.get("name", "[БОТ]")), str(entry.get("team", "T")), str(entry.get("skin", "")), true)
			add_child(rp)
			remote_players[cid] = rp
		if rp != null:
			rp.apply_network_state(entry)

	for pid in remote_players.keys():
		var rp: RemotePlayer = remote_players[pid]
		if rp.is_bot_proxy and not seen_bots.has(pid):
			_remove_remote_player(str(pid))


func _on_game_event_received(_from_id: String, ev: Dictionary) -> void:
	if not in_match: return
	var kind: String = str(ev.get("kind", ""))
	match kind:
		"fx_shot":
			if str(ev.get("shooterId", "")) != NetworkManager.client_id:
				_play_remote_shot_fx(ev)
		"grenade_thrown":
			if str(ev.get("ownerId", "")) != NetworkManager.client_id:
				_spawn_replicated_grenade(ev)
		"player_damaged":
			if str(ev.get("targetId", "")) == NetworkManager.client_id:
				player.hp = int(ev.get("hp", player.hp))
				player.armor = int(ev.get("armor", player.armor))
				hud.trigger_damage_flash()
		"kill":
			if str(ev.get("victimId", "")) == NetworkManager.client_id:
				player.alive = false
				player.hp = 0
				player.set_scope_level(0)
			var k_name := str(ev.get("killerName", "Игрок"))
			var v_name := str(ev.get("victimName", "Боец"))
			var w_name := str(ev.get("weaponName", ""))
			hud.push_killfeed("%s [%s%s] %s" % [k_name, w_name, " ★" if bool(ev.get("headshot", false)) else "", v_name])
		"bomb_planted":
			bomb_planted = true
			bomb_site = str(ev.get("site", "A"))
			bomb_pos = Vector3(float(ev.get("x", 0)), float(ev.get("y", 0)), float(ev.get("z", 0)))
			bomb_timer = 40.0
			world_c4_mesh.global_position = bomb_pos + Vector3(0.0, 0.06, 0.0)
			world_c4_mesh.visible = true
			hud.bomb_planted = true
			hud.show_round_banner("Бомба установлена на точке %s!" % bomb_site, 2.8)
		"round_start":
			round_number = int(ev.get("roundNumber", round_number + 1))
			var sc = ev.get("scores", null)
			if sc is Dictionary:
				scores = {"CT": int(sc.get("CT", 0)), "T": int(sc.get("T", 0))}
				hud.scores = scores
			bomb_planted = false
			world_c4_mesh.visible = false
			hud.bomb_planted = false
			world.reset_round_glass()
			world.reset_round_doors()
			fx_manager.clear_round_fx()
			var p_spawns: Array = world.spawns.get(GameConfig.selected_team, [])
			var sp := _spawn_dict_to_vec(p_spawns[1 % max(1, p_spawns.size())]) if not p_spawns.is_empty() else Vector3(12.0, -1.2, -18.0)
			player.reset_loadout(GameConfig.selected_team, false)
			player.spawn_at(sp, 0.0)
			hud.show_round_banner("Раунд %d · ID: %s" % [round_number, NetworkManager.room_code], 2.4)
		"round_end":
			var sc = ev.get("scores", null)
			if sc is Dictionary:
				scores = {"CT": int(sc.get("CT", 0)), "T": int(sc.get("T", 0))}
				hud.scores = scores
			hud.show_round_banner(str(ev.get("title", "Раунд завершён")), 3.2)


func _play_remote_shot_fx(ev: Dictionary) -> void:
	var orig_d = ev.get("origin", null)
	var end_d = ev.get("endPoint", null)
	if not (orig_d is Dictionary) or not (end_d is Dictionary):
		return
	var orig := Vector3(float(orig_d.get("x", 0)), float(orig_d.get("y", 1.5)), float(orig_d.get("z", 0)))
	var tr_d = ev.get("tracerStart", orig_d)
	var tr_start := Vector3(float(tr_d.get("x", orig.x)), float(tr_d.get("y", orig.y)), float(tr_d.get("z", orig.z)))
	var end_p := Vector3(float(end_d.get("x", 0)), float(end_d.get("y", 1.5)), float(end_d.get("z", 0)))
	var wid: String = str(ev.get("weaponId", "ak47"))
	AudioManager.play_weapon_fire(wid, false, orig)
	if fx_manager:
		fx_manager.spawn_tracer(tr_start, end_p)
	# Also shatter glass on remote shots so broken windows stay synchronized across all players!
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(orig, end_p + (end_p - orig).normalized() * 0.25)
	var hit := space.intersect_ray(q)
	if not hit.is_empty() and hit["collider"] is ShatterGlassPane:
		var pane: ShatterGlassPane = hit["collider"] as ShatterGlassPane
		if not pane.is_point_in_hole(hit["position"]):
			var gres := pane.apply_bullet_damage(hit["position"], 36.0, false)
			if fx_manager:
				fx_manager.spawn_glass_shards(hit["position"], hit["normal"], int(gres.get("shard_count", 6)), bool(gres.get("shattered", false)))


func _spawn_replicated_grenade(ev: Dictionary) -> void:
	var od = ev.get("origin", null)
	var vd = ev.get("vel", null)
	if not (od is Dictionary) or not (vd is Dictionary) or fx_manager == null:
		return
	var g_orig := Vector3(float(od.get("x", 0)), float(od.get("y", 1.5)), float(od.get("z", 0)))
	var g_vel := Vector3(float(vd.get("x", 0)), float(vd.get("y", 4.0)), float(vd.get("z", 0)))
	var gtype: String = str(ev.get("grenadeType", "he"))
	fx_manager.spawn_grenade(gtype, g_orig, g_vel, str(ev.get("team", "T")), Callable(self, "_on_remote_grenade_detonate"))


func _on_remote_grenade_detonate(kind: String, pos: Vector3, _team: String) -> void:
	AudioManager.play_explosion(kind, pos)
	if kind == "smoke" and fx_manager:
		fx_manager.spawn_smoke_cloud(pos)
	elif kind == "flash":
		if player.global_position.distance_to(pos) < 26.0:
			hud.trigger_flashbang(2.0)
	elif kind == "he" and world:
		world.apply_explosion_to_glass(pos, "he", fx_manager)


# =========================================================================
# HELPERS & ROUND WIN CHECK
# =========================================================================

func _get_bombsite_at(pos: Vector3) -> String:
	for site_key in ["A", "B"]:
		var box = world.bombsites.get(site_key, null)
		if box is Dictionary:
			if pos.x >= float(box.get("minX", 999)) and pos.x <= float(box.get("maxX", -999)) and pos.z >= float(box.get("minZ", 999)) and pos.z <= float(box.get("maxZ", -999)):
				return site_key
	return ""


func _spawn_dict_to_vec(d: Dictionary) -> Vector3:
	return Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)) + 0.1, float(d.get("z", 0.0)))


func _on_player_killed_enemy(victim_name: String, weapon_name: String, is_hs: bool) -> void:
	hud.push_killfeed("%s [%s%s] %s" % [GameConfig.player_name, weapon_name, " ★" if is_hs else "", victim_name])
	_check_round_winner()


func _on_bot_killed(b_name: String, killer_name: String) -> void:
	hud.push_killfeed("%s убил %s" % [killer_name, b_name])
	_check_round_winner()


func _on_player_died(killer_name: String) -> void:
	hud.push_killfeed("%s убил %s" % [killer_name, GameConfig.player_name])
	_check_round_winner()


func _check_round_winner() -> void:
	if round_phase != "live": return
	if is_online_match and not NetworkManager.is_host: return
	var ct_alive: int = 1 if (player.alive and player.team == "CT") else 0
	var t_alive: int = 1 if (player.alive and player.team == "T") else 0
	for b in bots:
		if b.alive:
			if b.team == "CT": ct_alive += 1
			else: t_alive += 1
	for rp in remote_players.values():
		var r: RemotePlayer = rp as RemotePlayer
		if not r.is_bot_proxy and r.alive:
			if r.team == "CT": ct_alive += 1
			else: t_alive += 1
	if t_alive == 0 and not bomb_planted:
		_end_round("CT", "Спецназ победил!")
	elif ct_alive == 0:
		_end_round("T", "Террористы победили!")


# =========================================================================
# TABBED MAIN MENU: SOLO / NETWORK WI-FI & ROUND ID / IN-APP LOCAL UPDATER
# =========================================================================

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
	card.custom_minimum_size = Vector2(780, 590)
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var h1 := Label.new()
	h1.text = "COUNTER-STRIKE DUST 2 · NATIVE v1.4 (VULKAN)"
	h1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	h1.add_theme_font_size_override("font_size", 21)
	h1.modulate = Color(1.0, 0.85, 0.36)
	vb.add_child(h1)

	# Compact OTA Status Strip + 3 Main Mode Tabs
	var top_tabs := HBoxContainer.new()
	top_tabs.add_theme_constant_override("separation", 8)
	vb.add_child(top_tabs)

	var btn_solo := Button.new()
	btn_solo.text = "Одиночная (Боты)"
	btn_solo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_solo.pressed.connect(func(): _switch_menu_tab("solo"))
	top_tabs.add_child(btn_solo)

	var btn_net := Button.new()
	btn_net.text = "Сеть / Wi-Fi / ID раунда"
	btn_net.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_net.pressed.connect(func():
		_switch_menu_tab("network")
		if not NetworkManager.is_connected:
			NetworkManager.connect_to_server()
	)
	top_tabs.add_child(btn_net)

	var btn_ota := Button.new()
	btn_ota.text = "Обновления (Локально)"
	btn_ota.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_ota.pressed.connect(func(): _switch_menu_tab("updates"))
	top_tabs.add_child(btn_ota)

	ota_status_lbl = Label.new()
	ota_status_lbl.text = AssetPatchManager.last_status_message
	ota_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ota_status_lbl.add_theme_font_size_override("font_size", 12)
	ota_status_lbl.modulate = Color(0.55, 0.90, 1.0)
	vb.add_child(ota_status_lbl)

	# ---- TAB 1: SOLO ----
	tab_solo = VBoxContainer.new()
	tab_solo.add_theme_constant_override("separation", 10)
	tab_solo.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(tab_solo)
	_build_solo_tab()

	# ---- TAB 2: NETWORK WI-FI / CLOUD / ROUND ID ----
	tab_network = VBoxContainer.new()
	tab_network.add_theme_constant_override("separation", 8)
	tab_network.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tab_network.visible = false
	vb.add_child(tab_network)
	_build_network_tab()

	# ---- TAB 3: IN-APP LOCAL UPDATER ----
	tab_updates = VBoxContainer.new()
	tab_updates.add_theme_constant_override("separation", 10)
	tab_updates.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tab_updates.visible = false
	vb.add_child(tab_updates)
	_build_updates_tab()


func _switch_menu_tab(which: String) -> void:
	tab_solo.visible = (which == "solo")
	tab_network.visible = (which == "network")
	tab_updates.visible = (which == "updates")


func _build_solo_tab() -> void:
	var team_row := HBoxContainer.new()
	team_row.add_theme_constant_override("separation", 10)
	tab_solo.add_child(team_row)
	var ct_btn := Button.new()
	ct_btn.text = "Спецназ (CT · 4 бойца)"
	ct_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ct_btn.pressed.connect(func():
		GameConfig.selected_team = "CT"
		GameConfig.save_settings()
		_rebuild_operator_cards()
	)
	team_row.add_child(ct_btn)

	var t_btn := Button.new()
	t_btn.text = "Террористы (T · 3 бойца)"
	t_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t_btn.pressed.connect(func():
		GameConfig.selected_team = "T"
		GameConfig.save_settings()
		_rebuild_operator_cards()
	)
	team_row.add_child(t_btn)

	op_grid = HBoxContainer.new()
	op_grid.add_theme_constant_override("separation", 8)
	tab_solo.add_child(op_grid)

	op_desc_lbl = Label.new()
	op_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	op_desc_lbl.modulate = Color(0.84, 0.90, 0.96)
	tab_solo.add_child(op_desc_lbl)
	_rebuild_operator_cards()

	var settings_row := HBoxContainer.new()
	settings_row.add_theme_constant_override("separation", 8)
	tab_solo.add_child(settings_row)

	var diff_opt := OptionButton.new()
	diff_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Боты: Пассивный", 0], ["Боты: Лёгкий", 1], ["Боты: Средний", 2], ["Боты: Высокий", 3], ["Боты: Эксперт", 4]]:
		diff_opt.add_item(pair[0])
		diff_opt.set_item_metadata(diff_opt.item_count - 1, pair[1])
		if int(pair[1]) == GameConfig.bot_difficulty: diff_opt.select(diff_opt.item_count - 1)
	diff_opt.item_selected.connect(func(i): GameConfig.bot_difficulty = int(diff_opt.get_item_metadata(i)); GameConfig.save_settings())
	settings_row.add_child(diff_opt)

	var gfx_opt := OptionButton.new()
	gfx_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Графика: Авто", "auto"], ["Ультра", "ultra"], ["Высокая", "high"], ["Средняя", "medium"], ["Производ.", "low"]]:
		gfx_opt.add_item(pair[0])
		gfx_opt.set_item_metadata(gfx_opt.item_count - 1, pair[1])
		if pair[1] == GameConfig.graphics_preset: gfx_opt.select(gfx_opt.item_count - 1)
	gfx_opt.item_selected.connect(func(i): GameConfig.set_graphics_preset(str(gfx_opt.get_item_metadata(i))))
	settings_row.add_child(gfx_opt)

	var fps_opt := OptionButton.new()
	fps_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pair in [["Native VSync", 0], ["60 FPS", 60], ["90 FPS", 90], ["120 FPS", 120]]:
		fps_opt.add_item(pair[0])
		fps_opt.set_item_metadata(fps_opt.item_count - 1, pair[1])
		if int(pair[1]) == GameConfig.fps_mode: fps_opt.select(fps_opt.item_count - 1)
	fps_opt.item_selected.connect(func(i): GameConfig.set_fps_mode(int(fps_opt.get_item_metadata(i))))
	settings_row.add_child(fps_opt)

	var play_btn := Button.new()
	play_btn.text = "ИГРАТЬ НА DE_DUST2 (120 Hz · VULKAN)"
	play_btn.custom_minimum_size = Vector2(0, 52)
	play_btn.pressed.connect(func(): start_match(false))
	tab_solo.add_child(play_btn)


func _build_network_tab() -> void:
	# Row 1: Server URL (Cloud cs-gravity.cloud.run OR Local Wi-Fi LAN IP)
	var srv_row := HBoxContainer.new()
	srv_row.add_theme_constant_override("separation", 6)
	tab_network.add_child(srv_row)

	net_server_input = LineEdit.new()
	net_server_input.text = NetworkManager.server_url
	net_server_input.placeholder_text = "https://cs-gravity.cloud.run или 192.168.1.10:8080"
	net_server_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	srv_row.add_child(net_server_input)

	var cloud_btn := Button.new()
	cloud_btn.text = "Облако"
	cloud_btn.pressed.connect(func():
		net_server_input.text = NetworkManager.DEFAULT_SERVER_URL
		NetworkManager.connect_to_server(net_server_input.text)
	)
	srv_row.add_child(cloud_btn)

	var lan_btn := Button.new()
	lan_btn.text = "Wi-Fi IP"
	lan_btn.pressed.connect(func():
		net_server_input.text = "http://192.168.43.1:8080"
	)
	srv_row.add_child(lan_btn)

	var conn_btn := Button.new()
	conn_btn.text = "Подкл."
	conn_btn.pressed.connect(func(): NetworkManager.connect_to_server(net_server_input.text))
	srv_row.add_child(conn_btn)

	net_status_lbl = Label.new()
	net_status_lbl.text = NetworkManager.status_text
	net_status_lbl.modulate = Color(0.55, 0.90, 1.0)
	tab_network.add_child(net_status_lbl)

	# Row 2: Player Name + Join by 4-char Round ID + Create Room
	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 6)
	tab_network.add_child(join_row)

	net_name_input = LineEdit.new()
	net_name_input.text = GameConfig.player_name
	net_name_input.placeholder_text = "Ваш ник"
	net_name_input.custom_minimum_size = Vector2(140, 0)
	net_name_input.text_changed.connect(func(t): GameConfig.player_name = t.strip_edges() if not t.strip_edges().is_empty() else "Стрелок")
	join_row.add_child(net_name_input)

	net_code_input = LineEdit.new()
	net_code_input.placeholder_text = "ID раунда (напр. K7M9)"
	net_code_input.custom_minimum_size = Vector2(170, 0)
	join_row.add_child(net_code_input)

	var join_btn := Button.new()
	join_btn.text = "Войти по ID"
	join_btn.pressed.connect(func():
		var skin := GameConfig.selected_skin_ct if GameConfig.selected_team == "CT" else GameConfig.selected_skin_t
		NetworkManager.join_room(net_code_input.text, GameConfig.player_name, GameConfig.selected_team, skin)
	)
	join_row.add_child(join_btn)

	var create_btn := Button.new()
	create_btn.text = "Создать раунд"
	create_btn.pressed.connect(func():
		var skin := GameConfig.selected_skin_ct if GameConfig.selected_team == "CT" else GameConfig.selected_skin_t
		NetworkManager.create_room(GameConfig.player_name, GameConfig.selected_team, skin, "Dust2: " + GameConfig.player_name, {
			"botDifficulty": GameConfig.bot_difficulty,
			"ctBots": GameConfig.ct_bots,
			"tBots": GameConfig.t_bots,
			"startMoney": GameConfig.start_money
		})
	)
	join_row.add_child(create_btn)

	var ref_btn := Button.new()
	ref_btn.text = "Обн."
	ref_btn.pressed.connect(func(): NetworkManager.request_rooms_list())
	join_row.add_child(ref_btn)

	# Active Room Lobby Card (shown once created or joined)
	net_active_room_card = PanelContainer.new()
	net_active_room_card.visible = false
	tab_network.add_child(net_active_room_card)

	var rvb := VBoxContainer.new()
	rvb.add_theme_constant_override("separation", 6)
	net_active_room_card.add_child(rvb)

	var rhead := HBoxContainer.new()
	rvb.add_child(rhead)
	net_room_id_lbl = Label.new()
	net_room_id_lbl.text = "ID РАУНДА: ----"
	net_room_id_lbl.add_theme_font_size_override("font_size", 18)
	net_room_id_lbl.modulate = Color(0.45, 1.0, 0.56)
	net_room_id_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rhead.add_child(net_room_id_lbl)

	var copy_btn := Button.new()
	copy_btn.text = "Копировать ID"
	copy_btn.pressed.connect(func(): DisplayServer.clipboard_set(NetworkManager.room_code))
	rhead.add_child(copy_btn)

	var sw_btn := Button.new()
	sw_btn.text = "Сменить CT/T"
	sw_btn.pressed.connect(func():
		GameConfig.selected_team = "T" if GameConfig.selected_team == "CT" else "CT"
		NetworkManager.switch_team(GameConfig.selected_team)
	)
	rhead.add_child(sw_btn)

	var lv_btn := Button.new()
	lv_btn.text = "Выйти"
	lv_btn.pressed.connect(func(): NetworkManager.leave_room())
	rhead.add_child(lv_btn)

	net_room_players_lbl = Label.new()
	net_room_players_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rvb.add_child(net_room_players_lbl)

	var go_online_btn := Button.new()
	go_online_btn.text = "ВОЙТИ В СЕТЕВОЙ БОЙ (КРОССПЛЕЙ WEB + APK + PC)"
	go_online_btn.custom_minimum_size = Vector2(0, 44)
	go_online_btn.pressed.connect(func(): start_match(true))
	rvb.add_child(go_online_btn)

	# Scrollable Live Rooms List (Wi-Fi & Public Network)
	var rooms_hdr := Label.new()
	rooms_hdr.text = "Активные комнаты (Wi-Fi и Общая сеть — совместимо с веб-версией):"
	rooms_hdr.add_theme_font_size_override("font_size", 13)
	rooms_hdr.modulate = Color(0.75, 0.86, 0.96)
	tab_network.add_child(rooms_hdr)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tab_network.add_child(scroll)

	net_rooms_box = VBoxContainer.new()
	net_rooms_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	net_rooms_box.add_theme_constant_override("separation", 6)
	scroll.add_child(net_rooms_box)


func _refresh_rooms_list_ui(rooms: Array) -> void:
	if net_rooms_box == null: return
	for c in net_rooms_box.get_children():
		net_rooms_box.remove_child(c)
		c.queue_free()
	if rooms.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "Активных комнат пока нет — нажмите «Создать раунд» или откройте игру в браузере."
		empty_lbl.modulate = Color(0.65, 0.75, 0.85)
		net_rooms_box.add_child(empty_lbl)
		return
	for rm in rooms:
		if not (rm is Dictionary): continue
		var code: String = str(rm.get("code", ""))
		var rname: String = str(rm.get("roomName", "Комната"))
		var same_wifi: bool = bool(rm.get("sameWifi", false))
		var pcount: int = int(rm.get("playerCount", 1))
		var pmax: int = int(rm.get("maxPlayers", 10))

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := Label.new()
		lbl.text = "%s [%s] %s · %d/%d" % ["[Wi-Fi]" if same_wifi else "[Сеть]", code, rname, pcount, pmax]
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.modulate = Color(0.45, 1.0, 0.65) if same_wifi else Color(0.85, 0.92, 1.0)
		row.add_child(lbl)

		var jbtn := Button.new()
		jbtn.text = "Войти"
		jbtn.pressed.connect(func():
			var skin := GameConfig.selected_skin_ct if GameConfig.selected_team == "CT" else GameConfig.selected_skin_t
			NetworkManager.join_room(code, GameConfig.player_name, GameConfig.selected_team, skin)
		)
		row.add_child(jbtn)
		net_rooms_box.add_child(row)


func _refresh_active_room_ui(room: Dictionary) -> void:
	if net_active_room_card == null: return
	if room.is_empty():
		net_active_room_card.visible = false
		return
	net_active_room_card.visible = true
	var role := "ХОСТ" if NetworkManager.is_host else "КЛИЕНТ"
	net_room_id_lbl.text = "ID РАУНДА: %s  (%s)" % [str(room.get("code", "")), role]
	var names: Array[String] = []
	for p in room.get("players", []):
		if p is Dictionary:
			var plat := str(p.get("platform", "web")).to_upper()
			var host_tag := " ★" if bool(p.get("isHost", false)) else ""
			names.append("[%s|%s] %s%s" % [str(p.get("team", "CT")), plat, str(p.get("name", "Игрок")), host_tag])
	net_room_players_lbl.text = "Игроки (%d): " % names.size() + ", ".join(names)


func _build_updates_tab() -> void:
	var info := Label.new()
	info.text = "Локальное и сетевое обновление внутри приложения (текущая версия: v%s)\nПоддерживает обновление с веб-сервера / локального Wi-Fi сервера (./native-updates/) или GitHub." % AssetPatchManager.installed_content_version
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.modulate = Color(0.84, 0.90, 0.96)
	tab_updates.add_child(info)

	var src_row := HBoxContainer.new()
	src_row.add_theme_constant_override("separation", 6)
	tab_updates.add_child(src_row)

	ota_source_input = LineEdit.new()
	ota_source_input.text = AssetPatchManager.manifest_url
	ota_source_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	src_row.add_child(ota_source_input)

	var set_srv_btn := Button.new()
	set_srv_btn.text = "С сервера игры"
	set_srv_btn.pressed.connect(func():
		AssetPatchManager.set_server_base_url(NetworkManager.server_url)
		ota_source_input.text = AssetPatchManager.manifest_url
		AssetPatchManager.check_for_updates(false)
	)
	src_row.add_child(set_srv_btn)

	var set_gh_btn := Button.new()
	set_gh_btn.text = "GitHub"
	set_gh_btn.pressed.connect(func():
		AssetPatchManager.set_custom_manifest_url(AssetPatchManager.GITHUB_MANIFEST_URL)
		ota_source_input.text = AssetPatchManager.manifest_url
		AssetPatchManager.check_for_updates(false)
	)
	src_row.add_child(set_gh_btn)

	ota_detail_lbl = Label.new()
	ota_detail_lbl.text = AssetPatchManager.last_status_message
	ota_detail_lbl.modulate = Color(0.45, 0.95, 1.0)
	tab_updates.add_child(ota_detail_lbl)

	ota_progress_bar = ProgressBar.new()
	ota_progress_bar.max_value = 100.0
	ota_progress_bar.value = 0.0
	ota_progress_bar.visible = false
	tab_updates.add_child(ota_progress_bar)

	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	tab_updates.add_child(act_row)

	var chk_btn := Button.new()
	chk_btn.text = "Проверить обновления"
	chk_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chk_btn.pressed.connect(func():
		AssetPatchManager.set_custom_manifest_url(ota_source_input.text)
		AssetPatchManager.check_for_updates(false)
	)
	act_row.add_child(chk_btn)

	ota_install_btn = Button.new()
	ota_install_btn.text = "Установить патч в приложении"
	ota_install_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ota_install_btn.pressed.connect(func(): AssetPatchManager.start_in_app_patch_download())
	act_row.add_child(ota_install_btn)

	ota_apply_btn = Button.new()
	ota_apply_btn.text = "Применить (Перезагрузить)"
	ota_apply_btn.visible = false
	ota_apply_btn.pressed.connect(func(): AssetPatchManager.apply_and_reload_app())
	act_row.add_child(ota_apply_btn)

	ota_binary_btn = Button.new()
	ota_binary_btn.text = "Скачать полный .APK / .ZIP"
	ota_binary_btn.visible = false
	ota_binary_btn.pressed.connect(func(): AssetPatchManager.open_binary_download())
	tab_updates.add_child(ota_binary_btn)

	# Local offline .pck file import row
	var loc_row := HBoxContainer.new()
	loc_row.add_theme_constant_override("separation", 6)
	tab_updates.add_child(loc_row)

	ota_local_pck_input = LineEdit.new()
	ota_local_pck_input.placeholder_text = "Путь к локальному content_patch.pck (например /sdcard/Download/content_patch.pck)"
	ota_local_pck_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	loc_row.add_child(ota_local_pck_input)

	var imp_btn := Button.new()
	imp_btn.text = "Импорт .pck"
	imp_btn.pressed.connect(func(): AssetPatchManager.import_local_pck(ota_local_pck_input.text))
	loc_row.add_child(imp_btn)


func _rebuild_operator_cards() -> void:
	if op_grid == null: return
	for c in op_grid.get_children():
		op_grid.remove_child(c)
		c.queue_free()
	var team: String = GameConfig.selected_team
	var ids: Array = OperatorCatalog.team_operators.get(team, [])
	var cur_skin: String = GameConfig.selected_skin_ct if team == "CT" else GameConfig.selected_skin_t
	for raw_id in ids:
		var oid: String = str(raw_id)
		var op := OperatorCatalog.get_operator(oid)
		var btn := Button.new()
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 94)
		btn.text = str(op.get("name", oid)) + (" ✓" if oid == cur_skin else "")
		var p_path := str(op.get("portrait", ""))
		if ResourceLoader.exists(p_path):
			btn.icon = ResourceLoader.load(p_path)
			btn.expand_icon = true
		btn.pressed.connect(func():
			if team == "CT": GameConfig.selected_skin_ct = oid
			else: GameConfig.selected_skin_t = oid
			GameConfig.save_settings()
			_rebuild_operator_cards()
		)
		op_grid.add_child(btn)
		if oid == cur_skin and op_desc_lbl:
			op_desc_lbl.text = "%s — %s" % [str(op.get("role", "")), str(op.get("desc", ""))]
