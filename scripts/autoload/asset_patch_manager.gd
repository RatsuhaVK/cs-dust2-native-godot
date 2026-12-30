extends Node
## In-App Local & Cloud OTA Update Manager for PC (Windows) & Mobile (Android).
## Supports:
## 1. Local/Cloud Web Server mirror (<server_url>/api/native/manifest.json — works over offline Wi-Fi LAN!)
## 2. Official GitHub Releases fallback (manifest.json + content_patch.pck + .apk/.zip)
## 3. Live in-app download progress (% + MB), SHA-256 verification, hot-mounting .pck via
##    ProjectSettings.load_resource_pack(), and 1-click hot reload right inside the app!
## 4. Direct local .pck file import (user://patches/content_patch.pck).

signal status_changed(state: String, message: String)
signal download_progress(pack_name: String, ratio: float, downloaded_mb: float, total_mb: float)
signal update_discovered(info: Dictionary)
signal patch_ready_to_apply(version: String)
signal binary_update_available(latest_version: String, download_url: String)
signal patches_mounted(mounted_packs: Array[String])

const GITHUB_MANIFEST_URL := "https://github.com/RatsuhaVK/cs-dust2-native-godot/releases/latest/download/manifest.json"
const DEFAULT_SERVER_URL := "https://cs-gravity.cloud.run"
const PATCH_DIR := "user://patches"
const LOCAL_INDEX_PATH := "user://patches/local_manifest.json"
const UPDATE_CFG_PATH := "user://update_source.cfg"

var manifest_url: String = DEFAULT_SERVER_URL + "/api/native/manifest.json"
var use_server_mirror: bool = true
var current_app_version: String = "1.4.0"
var installed_content_version: String = "1.4.0"
var mounted_packs: Array[String] = []
var last_status_message: String = "Локальные ресурсы готовы"
var latest_manifest: Dictionary = {}
var has_pending_update: bool = false
var latest_binary_url: String = ""
var latest_remote_version: String = ""

var _http: HTTPRequest = null
var _pending_packs: Array[Dictionary] = []
var _active_pack: Dictionary = {}
var _local_hashes: Dictionary = {}
var _tried_fallback: bool = false
var _auto_download_on_check: bool = false
var _is_downloading_pack: bool = false
var _progress_timer: float = 0.0


func _ready() -> void:
	current_app_version = str(ProjectSettings.get_setting("application/config/version", "1.4.0"))
	installed_content_version = current_app_version
	_load_custom_source()
	DirAccess.make_dir_recursive_absolute(PATCH_DIR)
	_load_local_index()
	_mount_cached_patches()

	_http = HTTPRequest.new()
	_http.timeout = 180.0
	_http.max_redirects = 8
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)


func _process(delta: float) -> void:
	if not _is_downloading_pack or _http == null:
		return
	_progress_timer += delta
	if _progress_timer < 0.12:
		return
	_progress_timer = 0.0
	var got_b: int = _http.get_downloaded_bytes()
	var tot_b: int = _http.get_body_size()
	if tot_b <= 0:
		tot_b = int(_active_pack.get("size", 0))
	var ratio: float = clampf(float(got_b) / float(maxi(1, tot_b)), 0.0, 0.99) if tot_b > 0 else 0.05
	var pid: String = str(_active_pack.get("id", "content_patch"))
	var got_mb: float = float(got_b) / 1048576.0
	var tot_mb: float = float(tot_b) / 1048576.0
	download_progress.emit(pid, ratio, got_mb, tot_mb)
	if tot_mb > 0.1:
		_set_status("downloading", "Загрузка обновления: %.1f / %.1f МБ (%d%%)" % [got_mb, tot_mb, int(ratio * 100.0)])
	else:
		_set_status("downloading", "Загрузка обновления: %.1f МБ..." % got_mb)


func set_server_base_url(server_base: String) -> void:
	var clean := server_base.strip_edges().trim_suffix("/")
	if clean.is_empty():
		clean = DEFAULT_SERVER_URL
	if not clean.begins_with("http://") and not clean.begins_with("https://"):
		clean = "http://" + clean
	manifest_url = clean + "/api/native/manifest.json"
	use_server_mirror = true
	_save_custom_source()


func set_custom_manifest_url(url: String) -> void:
	manifest_url = url.strip_edges()
	if manifest_url.is_empty():
		manifest_url = GITHUB_MANIFEST_URL
	use_server_mirror = (manifest_url != GITHUB_MANIFEST_URL)
	_save_custom_source()


func _load_custom_source() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(UPDATE_CFG_PATH) == OK:
		manifest_url = str(cfg.get_value("ota", "manifest_url", DEFAULT_SERVER_URL + "/api/native/manifest.json"))
		use_server_mirror = bool(cfg.get_value("ota", "use_server_mirror", true))


func _save_custom_source() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("ota", "manifest_url", manifest_url)
	cfg.set_value("ota", "use_server_mirror", use_server_mirror)
	cfg.save(UPDATE_CFG_PATH)


func _load_local_index() -> void:
	if not FileAccess.file_exists(LOCAL_INDEX_PATH):
		return
	var raw := FileAccess.get_file_as_string(LOCAL_INDEX_PATH)
	var parsed = JSON.parse_string(raw)
	if parsed is Dictionary:
		_local_hashes = parsed
		var saved_ver := str(_local_hashes.get("_content_version", ""))
		if not saved_ver.is_empty() and _is_version_newer(saved_ver, current_app_version):
			installed_content_version = saved_ver


func _save_local_index() -> void:
	_local_hashes["_content_version"] = installed_content_version
	var f := FileAccess.open(LOCAL_INDEX_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_local_hashes, "  "))


func _mount_cached_patches() -> void:
	mounted_packs.clear()
	for pack_id in _local_hashes.keys():
		if str(pack_id).begins_with("_"):
			continue
		var pck_path: String = "%s/%s.pck" % [PATCH_DIR, str(pack_id)]
		if FileAccess.file_exists(pck_path):
			if ProjectSettings.load_resource_pack(pck_path, true):
				mounted_packs.append(str(pack_id))
	if not mounted_packs.is_empty():
		patches_mounted.emit(mounted_packs)


func check_for_updates(auto_download: bool = false) -> void:
	if DisplayServer.get_name() == "headless":
		_set_status("idle", "Headless режим (OTA пропущен)")
		return
	if _http == null or _is_downloading_pack:
		return
	_http.cancel_request()
	_active_pack.clear()
	_pending_packs.clear()
	_tried_fallback = false
	_auto_download_on_check = auto_download
	_set_status("checking", "Проверка обновлений v%s..." % installed_content_version)
	var err := _http.request(manifest_url)
	if err != OK:
		_set_status("offline", "Офлайн-режим (v%s)" % installed_content_version)


func start_in_app_patch_download() -> void:
	if _is_downloading_pack:
		return
	if latest_manifest.is_empty():
		check_for_updates(true)
		return
	_pending_packs.clear()
	var packs = latest_manifest.get("packs", [])
	if packs is Array:
		for item in packs:
			if item is Dictionary and not str(item.get("url", "")).is_empty():
				_pending_packs.append(item)
	if _pending_packs.is_empty():
		_set_status("up_to_date", "Нет пакетов обновления для загрузки")
		return
	_download_next_pack()


func import_local_pck(source_path: String) -> bool:
	var clean := source_path.strip_edges()
	if clean.is_empty() or not FileAccess.file_exists(clean):
		_set_status("error", "Локальный .pck не найден: %s" % clean)
		return false
	var bytes := FileAccess.get_file_as_bytes(clean)
	if bytes.is_empty():
		_set_status("error", "Пустой .pck файл")
		return false
	var dst := "%s/content_patch.pck" % PATCH_DIR
	var f := FileAccess.open(dst, FileAccess.WRITE)
	if f == null:
		_set_status("error", "Нет прав записи в %s" % PATCH_DIR)
		return false
	f.store_buffer(bytes)
	f.close()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	_local_hashes["content_patch"] = ctx.finish().hex_encode().to_lower()
	_save_local_index()
	if ProjectSettings.load_resource_pack(dst, true):
		_mount_cached_patches()
		_set_status("updated", "Локальный патч подключён (%.1f МБ) — нажмите «Применить»" % (float(bytes.size()) / 1048576.0))
		patch_ready_to_apply.emit("local")
		return true
	_set_status("error", "Не удалось смонтировать локальный .pck")
	return false


func apply_and_reload_app() -> void:
	_mount_cached_patches()
	get_tree().reload_current_scene()


func open_binary_download() -> void:
	if not latest_binary_url.is_empty():
		OS.shell_open(latest_binary_url)


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _active_pack.is_empty():
		if result != HTTPRequest.RESULT_SUCCESS or response_code < 200 or response_code >= 300:
			# Automatic fallback from web/LAN mirror to direct GitHub Release manifest
			if not _tried_fallback and manifest_url != GITHUB_MANIFEST_URL:
				_tried_fallback = true
				_set_status("checking", "Сервер недоступен, проверяем GitHub...")
				if _http.request(GITHUB_MANIFEST_URL) == OK:
					return
			_set_status("offline", "Версия v%s (автономный режим)" % installed_content_version)
			return
		var parsed = JSON.parse_string(body.get_string_from_utf8())
		if not (parsed is Dictionary):
			_set_status("idle", "Версия v%s актуальна" % installed_content_version)
			return
		_handle_manifest(parsed)
	else:
		_is_downloading_pack = false
		_handle_pack_download(result, response_code, body)


func _handle_manifest(manifest: Dictionary) -> void:
	latest_manifest = manifest
	var remote_ver: String = str(manifest.get("app_version", installed_content_version))
	latest_remote_version = remote_ver
	var has_newer_ver: bool = _is_version_newer(remote_ver, installed_content_version)
	var plat_key: String = "android_url" if GameConfig.is_mobile else "windows_url"
	latest_binary_url = str(manifest.get(plat_key, manifest.get("release_url", "")))

	var pack_size_mb: float = 0.0
	var packs = manifest.get("packs", [])
	if packs is Array and not packs.is_empty() and packs[0] is Dictionary:
		pack_size_mb = float(packs[0].get("size", 0)) / 1048576.0

	has_pending_update = has_newer_ver
	var src_label: String = "Локальный Wi-Fi" if str(manifest.get("source", "")) == "local-lan" else ("Сервер игры" if str(manifest.get("source", "")) == "cloud-mirror" else "GitHub")

	update_discovered.emit({
		"has_update": has_newer_ver,
		"current_version": installed_content_version,
		"remote_version": remote_ver,
		"pack_size_mb": pack_size_mb,
		"binary_url": latest_binary_url,
		"source": src_label
	})

	if has_newer_ver:
		if not latest_binary_url.is_empty():
			binary_update_available.emit(remote_ver, latest_binary_url)
		_set_status("update_available", "Доступно обновление v%s (%s · %.1f МБ)" % [remote_ver, src_label, pack_size_mb])
		if _auto_download_on_check:
			start_in_app_patch_download()
	else:
		_set_status("up_to_date", "Актуальная версия v%s (%s)" % [installed_content_version, src_label])


func _download_next_pack() -> void:
	if _pending_packs.is_empty():
		_active_pack.clear()
		_is_downloading_pack = false
		if not latest_remote_version.is_empty():
			installed_content_version = latest_remote_version
		_save_local_index()
		_mount_cached_patches()
		has_pending_update = false
		_set_status("updated", "Обновление v%s установлено! Нажмите «Применить»" % installed_content_version)
		patch_ready_to_apply.emit(installed_content_version)
		return

	_active_pack = _pending_packs.pop_front()
	var pid: String = str(_active_pack.get("id", "content_patch"))
	var url: String = str(_active_pack.get("url", ""))
	_is_downloading_pack = true
	_progress_timer = 0.0
	_set_status("downloading", "Загрузка пака %s..." % pid)
	download_progress.emit(pid, 0.02, 0.0, float(_active_pack.get("size", 0)) / 1048576.0)
	var err := _http.request(url)
	if err != OK:
		_is_downloading_pack = false
		_active_pack.clear()
		_set_status("error", "Ошибка запуска загрузки обновления")


func _handle_pack_download(result: int, response_code: int, body: PackedByteArray) -> void:
	var pid: String = str(_active_pack.get("id", ""))
	var expected_sha: String = str(_active_pack.get("sha256", "")).to_lower()
	if result != HTTPRequest.RESULT_SUCCESS or response_code < 200 or response_code >= 300 or body.is_empty():
		_set_status("error", "Не удалось скачать пак %s (HTTP %d)" % [pid, response_code])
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

	var dst_path: String = "%s/%s.pck" % [PATCH_DIR, pid]
	var f := FileAccess.open(dst_path, FileAccess.WRITE)
	if f:
		f.store_buffer(body)
		f.close()
		_local_hashes[pid] = expected_sha
		var mb: float = float(body.size()) / 1048576.0
		download_progress.emit(pid, 1.0, mb, mb)

	_download_next_pack()


func _set_status(state: String, msg: String) -> void:
	last_status_message = msg
	status_changed.emit(state, msg)


func _is_version_newer(remote_v: String, local_v: String) -> bool:
	var r := remote_v.trim_prefix("v").split(".")
	var l := local_v.trim_prefix("v").split(".")
	for i in range(max(r.size(), l.size())):
		var rv: int = int(r[i]) if i < r.size() else 0
		var lv: int = int(l[i]) if i < l.size() else 0
		if rv != lv:
			return rv > lv
	return false
