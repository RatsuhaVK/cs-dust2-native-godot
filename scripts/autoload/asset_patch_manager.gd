extends Node
## Two-Contour OTA Update Manager for PC (Windows) & Mobile (Android).
## Contour 1 (Content Hot-Update): Downloads SHA-256 verified .pck packs (maps, weapons, operators, balance JSON)
##   into user://patches/ and mounts them via ProjectSettings.load_resource_pack() without reinstalling the app!
## Contour 2 (App Binary Update): Compares app_version against manifest.json and reports available .exe/.apk release URLs.

signal status_changed(state: String, message: String)
signal download_progress(pack_name: String, ratio: float)
signal binary_update_available(latest_version: String, download_url: String)
signal patches_mounted(mounted_packs: Array[String])

const DEFAULT_MANIFEST_URL := "https://github.com/RatsuhaVK/cs-dust2-native-godot/releases/latest/download/manifest.json"
const PATCH_DIR := "user://patches"
const LOCAL_INDEX_PATH := "user://patches/local_manifest.json"
const UPDATE_CFG_PATH := "user://update_source.cfg"

var manifest_url: String = DEFAULT_MANIFEST_URL
var current_app_version: String = "1.0.0"
var mounted_packs: Array[String] = []
var last_status_message: String = "Локальные ресурсы готовы"

var _http: HTTPRequest = null
var _pending_packs: Array[Dictionary] = []
var _active_pack: Dictionary = {}
var _local_hashes: Dictionary = {}


func _ready() -> void:
	current_app_version = str(ProjectSettings.get_setting("application/config/version", "1.0.0"))
	_load_custom_source()
	DirAccess.make_dir_recursive_absolute(PATCH_DIR)
	_load_local_index()
	_mount_cached_patches()

	_http = HTTPRequest.new()
	_http.timeout = 12.0
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)


func _load_custom_source() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(UPDATE_CFG_PATH) == OK:
		manifest_url = str(cfg.get_value("ota", "manifest_url", DEFAULT_MANIFEST_URL))


func _load_local_index() -> void:
	if not FileAccess.file_exists(LOCAL_INDEX_PATH):
		return
	var raw := FileAccess.get_file_as_string(LOCAL_INDEX_PATH)
	var parsed = JSON.parse_string(raw)
	if parsed is Dictionary:
		_local_hashes = parsed


func _save_local_index() -> void:
	var f := FileAccess.open(LOCAL_INDEX_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_local_hashes, "  "))


func _mount_cached_patches() -> void:
	mounted_packs.clear()
	for pack_id in _local_hashes.keys():
		var pck_path: String = "%s/%s.pck" % [PATCH_DIR, pack_id]
		if FileAccess.file_exists(pck_path):
			if ProjectSettings.load_resource_pack(pck_path, true):
				mounted_packs.append(str(pack_id))
	if not mounted_packs.is_empty():
		patches_mounted.emit(mounted_packs)


func check_for_updates() -> void:
	if DisplayServer.get_name() == "headless":
		_set_status("idle", "Headless режим (OTA пропущен)")
		return
	if _http == null:
		return
	_active_pack.clear()
	_pending_packs.clear()
	_set_status("checking", "Проверка обновлений v%s..." % current_app_version)
	var err := _http.request(manifest_url)
	if err != OK:
		_set_status("offline", "Офлайн-режим (v%s)" % current_app_version)


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _active_pack.is_empty():
		# Manifest response
		if result != HTTPRequest.RESULT_SUCCESS or response_code < 200 or response_code >= 300:
			_set_status("offline", "Версия v%s (автономный режим)" % current_app_version)
			return
		var parsed = JSON.parse_string(body.get_string_from_utf8())
		if not (parsed is Dictionary):
			_set_status("idle", "Версия v%s актуальна" % current_app_version)
			return
		_handle_manifest(parsed)
	else:
		# Content .pck download response
		_handle_pack_download(result, response_code, body)


func _handle_manifest(manifest: Dictionary) -> void:
	# Contour 2: Binary app update check (Windows .exe / Android .apk)
	var remote_ver: String = str(manifest.get("app_version", current_app_version))
	var has_newer_ver: bool = _is_version_newer(remote_ver, current_app_version)
	if has_newer_ver:
		var plat_key: String = "android_url" if GameConfig.is_mobile else "windows_url"
		var dl_url: String = str(manifest.get(plat_key, manifest.get("release_url", "")))
		if not dl_url.is_empty():
			binary_update_available.emit(remote_ver, dl_url)
			_set_status("binary_update", "Доступно обновление приложения v%s" % remote_ver)

	# Contour 1: Content .pck hot-patches — ONLY download when remote version is newer than bundled binary!
	if has_newer_ver:
		var packs = manifest.get("packs", [])
		if packs is Array:
			for item in packs:
				if not (item is Dictionary):
					continue
				var pid: String = str(item.get("id", ""))
				var sha: String = str(item.get("sha256", "")).to_lower()
				var url: String = str(item.get("url", ""))
				if pid.is_empty() or url.is_empty():
					continue
				if str(_local_hashes.get(pid, "")).to_lower() != sha:
					_pending_packs.append(item)

	if _pending_packs.is_empty():
		if not has_newer_ver:
			_set_status("up_to_date", "Актуальная версия v%s" % current_app_version)
		return

	_download_next_pack()


func _download_next_pack() -> void:
	if _pending_packs.is_empty():
		_active_pack.clear()
		_save_local_index()
		_mount_cached_patches()
		_set_status("updated", "Контент обновлён (%d паков активно)" % mounted_packs.size())
		return

	_active_pack = _pending_packs.pop_front()
	var pid: String = str(_active_pack.get("id", "patch"))
	var url: String = str(_active_pack.get("url", ""))
	_set_status("downloading", "Загрузка пака %s..." % pid)
	download_progress.emit(pid, 0.1)
	var err := _http.request(url)
	if err != OK:
		_active_pack.clear()
		_set_status("error", "Ошибка загрузки обновления")


func _handle_pack_download(result: int, response_code: int, body: PackedByteArray) -> void:
	var pid: String = str(_active_pack.get("id", ""))
	var expected_sha: String = str(_active_pack.get("sha256", "")).to_lower()
	if result != HTTPRequest.RESULT_SUCCESS or response_code < 200 or response_code >= 300:
		_set_status("error", "Не удалось скачать пак %s" % pid)
		_active_pack.clear()
		return

	if not expected_sha.is_empty():
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(body)
		var actual_sha: String = ctx.finish().hex_encode().to_lower()
		if actual_sha != expected_sha:
			_set_status("error", "Ошибка SHA-256 пака %s" % pid)
			_active_pack.clear()
			return

	var out_path: String = "%s/%s.pck" % [PATCH_DIR, pid]
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f:
		f.store_buffer(body)
		f.close()
		_local_hashes[pid] = expected_sha
		download_progress.emit(pid, 1.0)
	_download_next_pack()


func _is_version_newer(remote_v: String, local_v: String) -> bool:
	var r_parts := remote_v.trim_prefix("v").split(".")
	var l_parts := local_v.trim_prefix("v").split(".")
	for i in range(max(r_parts.size(), l_parts.size())):
		var rv: int = int(r_parts[i]) if i < r_parts.size() else 0
		var lv: int = int(l_parts[i]) if i < l_parts.size() else 0
		if rv != lv:
			return rv > lv
	return false


func _set_status(state: String, msg: String) -> void:
	last_status_message = msg
	status_changed.emit(state, msg)
