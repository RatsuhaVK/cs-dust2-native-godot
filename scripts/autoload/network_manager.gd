extends Node
## Cross-Play WebSocket Multiplayer Client (100% compatible with web server.js & public/js/game.js!).
## Connects Native Windows/Android clients to the Web Server over:
## - Public Cloud Network: https://cs-gravity.cloud.run (wss://cs-gravity.cloud.run/ws)
## - Local Wi-Fi / LAN Hotspot: http://<LAN_IP>:8080 (ws://<LAN_IP>:8080/ws)
## - Direct 4-letter Running Round ID (e.g. K7M9) for instant drop-in cross-play!

signal connection_changed(connected: bool, status_text: String)
signal rooms_updated(rooms: Array)
signal room_joined(room: Dictionary, is_host: bool, client_id: String)
signal room_updated(room: Dictionary, info: Dictionary)
signal room_left()
signal room_error(message: String)
signal remote_state_received(player_id: String, state: Dictionary)
signal client_action_received(from_id: String, action: Dictionary)
signal world_snapshot_received(snapshot: Dictionary)
signal game_event_received(from_id: String, ev: Dictionary)
signal ping_updated(ping_ms: int)

const DEFAULT_SERVER_URL := "https://cs-gravity.cloud.run"
const NET_CFG_PATH := "user://network.cfg"

var server_url: String = DEFAULT_SERVER_URL
var ws_url: String = "wss://cs-gravity.cloud.run/ws"
var is_connected: bool = false
var is_in_room: bool = false
var is_host: bool = false
var client_id: String = ""
var room_code: String = ""
var current_room: Dictionary = {}
var available_rooms: Array = []
var ping_ms: int = 0
var status_text: String = "Не подключено"

var _ws: WebSocketPeer = null
var _was_open: bool = false
var _ping_timer: float = 0.0
var _last_state_sent: float = 0.0
var _last_snap_sent: float = 0.0


func _ready() -> void:
	_load_config()
	_rebuild_ws_url()


func _load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(NET_CFG_PATH) == OK:
		server_url = str(cfg.get_value("network", "server_url", DEFAULT_SERVER_URL))


func _save_config() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("network", "server_url", server_url)
	cfg.save(NET_CFG_PATH)


func set_server_url(url: String) -> void:
	var clean := url.strip_edges().trim_suffix("/")
	if clean.is_empty():
		clean = DEFAULT_SERVER_URL
	if not clean.begins_with("http://") and not clean.begins_with("https://") and not clean.begins_with("ws://") and not clean.begins_with("wss://"):
		# Local LAN IP addresses default to http://, domain names default to https://
		if clean.begins_with("192.168.") or clean.begins_with("10.") or clean.begins_with("172.") or clean.begins_with("127.") or clean.begins_with("localhost"):
			clean = "http://" + clean
		else:
			clean = "https://" + clean
	server_url = clean
	_rebuild_ws_url()
	_save_config()
	# Also point OTA AssetPatchManager at this server's local/cloud update mirror!
	var http_base := server_url.replace("wss://", "https://").replace("ws://", "http://")
	if http_base.ends_with("/ws"):
		http_base = http_base.trim_suffix("/ws")
	AssetPatchManager.set_server_base_url(http_base)


func _rebuild_ws_url() -> void:
	var u := server_url.strip_edges().trim_suffix("/")
	if u.begins_with("https://"):
		u = "wss://" + u.substr(8)
	elif u.begins_with("http://"):
		u = "ws://" + u.substr(7)
	elif not u.begins_with("ws://") and not u.begins_with("wss://"):
		u = "wss://" + u
	if not u.ends_with("/ws"):
		u += "/ws"
	ws_url = u


func get_platform_tag() -> String:
	if OS.get_name() == "Android":
		return "android"
	if OS.get_name() == "Windows":
		return "windows"
	return "native"


func connect_to_server(custom_url: String = "") -> void:
	if DisplayServer.get_name() == "headless":
		return
	if not custom_url.is_empty():
		set_server_url(custom_url)
	disconnect_from_server(false)

	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 262144
	_ws.outbound_buffer_size = 262144
	var err := _ws.connect_to_url(ws_url)
	if err != OK:
		status_text = "Ошибка подключения к %s" % server_url
		connection_changed.emit(false, status_text)
		return
	status_text = "Подключение к %s..." % server_url
	connection_changed.emit(false, status_text)


func disconnect_from_server(emit_sig: bool = true) -> void:
	if _ws != null:
		_ws.close()
		_ws = null
	_was_open = false
	is_connected = false
	is_in_room = false
	is_host = false
	room_code = ""
	current_room.clear()
	if emit_sig:
		status_text = "Отключено"
		connection_changed.emit(false, status_text)


func send_json(payload: Dictionary) -> void:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	_ws.send_text(JSON.stringify(payload))


func request_rooms_list() -> void:
	send_json({"type": "list_rooms"})


func create_room(p_name: String, team: String, skin: String, room_name: String = "", settings: Dictionary = {}) -> void:
	send_json({
		"type": "create_room",
		"name": p_name,
		"team": team,
		"skin": skin,
		"platform": get_platform_tag(),
		"roomName": room_name if not room_name.is_empty() else ("Wi-Fi / Сеть: " + p_name),
		"settings": settings
	})


func join_room(code: String, p_name: String, team: String, skin: String) -> void:
	var clean_code := code.strip_edges().to_upper()
	if clean_code.is_empty():
		room_error.emit("Введите 4-значный ID комнаты/раунда")
		return
	send_json({
		"type": "join_room",
		"code": clean_code,
		"name": p_name,
		"team": team,
		"skin": skin,
		"platform": get_platform_tag()
	})


func leave_room() -> void:
	if is_in_room:
		send_json({"type": "leave_room"})
	is_in_room = false
	is_host = false
	room_code = ""
	current_room.clear()
	room_left.emit()


func switch_team(team: String) -> void:
	if is_in_room:
		send_json({"type": "switch_team", "team": team})


func update_settings(settings: Dictionary) -> void:
	if is_in_room and is_host:
		send_json({"type": "update_settings", "settings": settings})


func send_player_state(state: Dictionary) -> void:
	if not is_in_room:
		return
	var now: float = Time.get_ticks_msec() * 0.001
	if now - _last_state_sent < 0.042: # ~24 Hz exact match to web game.js
		return
	_last_state_sent = now
	send_json({"type": "player_state", "state": state})


func send_player_action(action: Dictionary) -> void:
	if not is_in_room:
		return
	send_json({"type": "player_action", "action": action})


func send_world_snapshot(snapshot: Dictionary) -> void:
	if not is_in_room or not is_host:
		return
	var now: float = Time.get_ticks_msec() * 0.001
	if now - _last_snap_sent < 0.050: # ~20 Hz exact match to web game.js
		return
	_last_snap_sent = now
	send_json({"type": "world_snapshot", "snapshot": snapshot})


func send_host_event(ev: Dictionary) -> void:
	if not is_in_room or not is_host:
		return
	send_json({"type": "host_event", "event": ev})


func _process(delta: float) -> void:
	if _ws == null:
		return
	_ws.poll()
	var st := _ws.get_ready_state()

	if st == WebSocketPeer.STATE_OPEN:
		if not _was_open:
			_was_open = true
			is_connected = true
			status_text = "Подключено к %s" % server_url
			connection_changed.emit(true, status_text)
			send_json({"type": "ping_check", "t": Time.get_ticks_msec()})

		_ping_timer += delta
		if _ping_timer >= 3.0:
			_ping_timer = 0.0
			send_json({"type": "ping_check", "t": Time.get_ticks_msec()})

		while _ws.get_available_packet_count() > 0:
			var raw_str := _ws.get_packet().get_string_from_utf8()
			_handle_packet(raw_str)
	elif st == WebSocketPeer.STATE_CLOSED:
		var was_conn := is_connected
		_ws = null
		_was_open = false
		is_connected = false
		is_in_room = false
		is_host = false
		room_code = ""
		current_room.clear()
		status_text = "Соединение закрыто" if was_conn else "Не удалось подключиться к серверу"
		connection_changed.emit(false, status_text)


func _handle_packet(raw_str: String) -> void:
	var parsed = JSON.parse_string(raw_str)
	if not (parsed is Dictionary):
		return
	var mtype: String = str(parsed.get("type", ""))
	match mtype:
		"welcome":
			client_id = str(parsed.get("clientId", ""))
		"pong_check":
			var sent_t: int = int(parsed.get("t", 0))
			if sent_t > 0:
				ping_ms = maxi(1, Time.get_ticks_msec() - sent_t)
				ping_updated.emit(ping_ms)
		"rooms_list":
			var rooms = parsed.get("rooms", [])
			if rooms is Array:
				available_rooms = rooms
				rooms_updated.emit(available_rooms)
		"room_joined":
			is_in_room = true
			is_host = bool(parsed.get("isHost", false))
			client_id = str(parsed.get("clientId", client_id))
			var rm = parsed.get("room", {})
			if rm is Dictionary:
				current_room = rm
				room_code = str(rm.get("code", ""))
			room_joined.emit(current_room, is_host, client_id)
		"room_updated":
			var rm = parsed.get("room", {})
			if rm is Dictionary:
				current_room = rm
				room_code = str(rm.get("code", room_code))
				is_host = (str(rm.get("hostId", "")) == client_id)
			room_updated.emit(current_room, parsed)
		"settings_updated":
			var rm = parsed.get("room", {})
			if rm is Dictionary:
				current_room = rm
			room_updated.emit(current_room, parsed)
		"room_left":
			is_in_room = false
			is_host = false
			room_code = ""
			current_room.clear()
			room_left.emit()
		"room_error":
			room_error.emit(str(parsed.get("message", "Ошибка комнаты")))
		"remote_player_state":
			var pid: String = str(parsed.get("id", ""))
			var st = parsed.get("state", {})
			if not pid.is_empty() and st is Dictionary:
				remote_state_received.emit(pid, st)
		"client_action_for_host":
			var fid: String = str(parsed.get("fromId", ""))
			var act = parsed.get("action", {})
			if not fid.is_empty() and act is Dictionary:
				client_action_received.emit(fid, act)
		"world_snapshot":
			var snap = parsed.get("snapshot", {})
			if snap is Dictionary:
				world_snapshot_received.emit(snap)
		"game_event":
			var fid: String = str(parsed.get("fromId", ""))
			var ev = parsed.get("event", {})
			if ev is Dictionary:
				game_event_received.emit(fid, ev)
