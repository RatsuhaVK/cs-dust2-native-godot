extends Node
## Cross-Platform Native Graphics, VSync, and Frame-Time Telemetry Manager.
## Automatically tunes Vulkan Forward+ (PC) vs Vulkan Mobile (Android) presets
## and tracks live FPS, 1% Low FPS, and p99 frame time.

signal graphics_changed(preset: String)

const CONFIG_PATH := "user://settings.cfg"

var is_mobile: bool = false
var graphics_preset: String = "auto" # auto, ultra, high, medium, low
var effective_tier: String = "high"
var fps_mode: int = 0 # 0 = Native VSync (PC default), 60, 90, 120
var mouse_sensitivity: float = 0.0022
var touch_sensitivity: float = 0.0042
var player_name: String = "Стрелок"
var selected_team: String = "CT"
var selected_skin_ct: String = "gign"
var selected_skin_t: String = "karachenko"
var bot_difficulty: int = 2
var ct_bots: int = 4
var t_bots: int = 5
var start_money: int = 800

# Ring buffer for accurate 1% Low FPS & p99 frametime telemetry
var _frame_ring: PackedFloat32Array = PackedFloat32Array()
var _ring_idx: int = 0
var _ring_count: int = 0
var _stats_timer: float = 0.0

var live_fps: int = 60
var live_one_percent_low: int = 60
var live_p99_ms: float = 16.7
var live_avg_ms: float = 16.7

var _world_env: WorldEnvironment = null
var _sun_light: DirectionalLight3D = null
var _reflectors: Array = []


func _ready() -> void:
	is_mobile = OS.has_feature("mobile") or OS.get_name() in ["Android", "iOS"]
	fps_mode = 60 if is_mobile else 0
	_frame_ring.resize(120)
	# Disable OS input batching so high-polling-rate (1000Hz+) PC mice feel 1:1 raw
	Input.use_accumulated_input = false
	load_settings()
	effective_tier = _resolve_tier(graphics_preset)
	apply_fps_mode()
	apply_graphics_to_viewport()


func _process(delta: float) -> void:
	var dt_ms: float = delta * 1000.0
	if dt_ms > 0.4 and dt_ms < 250.0:
		_frame_ring[_ring_idx] = dt_ms
		_ring_idx = (_ring_idx + 1) % _frame_ring.size()
		if _ring_count < _frame_ring.size():
			_ring_count += 1
	_stats_timer += delta
	if _stats_timer >= 0.25 and _ring_count >= 12:
		_stats_timer = 0.0
		_recompute_stats()


func _recompute_stats() -> void:
	var samples: Array[float] = []
	samples.resize(_ring_count)
	var total: float = 0.0
	for i in _ring_count:
		var v: float = _frame_ring[i]
		samples[i] = v
		total += v
	samples.sort()
	live_avg_ms = total / float(_ring_count)
	live_p99_ms = samples[min(_ring_count - 1, int(floor(_ring_count * 0.99)))]
	live_fps = int(round(1000.0 / maxf(0.1, live_avg_ms)))
	live_one_percent_low = int(round(1000.0 / maxf(0.1, live_p99_ms)))


func bind_scene_rendering(world_env: WorldEnvironment, sun_light: DirectionalLight3D, reflectors: Array = []) -> void:
	_world_env = world_env
	_sun_light = sun_light
	_reflectors = reflectors
	apply_graphics_to_viewport()


func _resolve_tier(preset: String) -> String:
	if preset in ["ultra", "high", "medium", "low"]:
		return preset
	if is_mobile:
		return "medium"
	var gpu: String = RenderingServer.get_video_adapter_name().to_lower()
	if gpu.contains("rtx") or gpu.contains("gtx") or gpu.contains("radeon rx") or gpu.contains("apple m") or gpu.contains("arc"):
		return "ultra"
	if gpu.contains("intel") or gpu.contains("uhd") or gpu.contains("iris") or gpu.contains("vega") or gpu.contains("llvmpipe") or gpu.contains("swiftshader"):
		return "medium"
	return "high"


func set_graphics_preset(preset: String) -> void:
	if preset not in ["auto", "ultra", "high", "medium", "low"]:
		preset = "auto"
	graphics_preset = preset
	effective_tier = _resolve_tier(preset)
	apply_graphics_to_viewport()
	save_settings()
	graphics_changed.emit(effective_tier)


func set_fps_mode(mode: int) -> void:
	if mode not in [0, 60, 90, 120]:
		mode = 60 if is_mobile else 0
	fps_mode = mode
	apply_fps_mode()
	save_settings()


func apply_fps_mode() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if fps_mode == 0:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
		Engine.max_fps = 0
	else:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = fps_mode


func apply_graphics_to_viewport() -> void:
	var vp: Viewport = get_viewport()
	if vp == null:
		return

	match effective_tier:
		"ultra":
			vp.scaling_3d_scale = 1.0 if not is_mobile else 0.88
			vp.msaa_3d = Viewport.MSAA_4X if not is_mobile else Viewport.MSAA_DISABLED
			vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			_apply_env(not is_mobile, true, not is_mobile, not is_mobile, 0.48, 0.14)
			_apply_shadows(true, 1.0)
			_apply_planar_reflections(true, 448 if not is_mobile else 224, 1 if not is_mobile else 3)
		"high":
			vp.scaling_3d_scale = 1.0 if not is_mobile else 0.82
			vp.msaa_3d = Viewport.MSAA_2X if not is_mobile else Viewport.MSAA_DISABLED
			vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			_apply_env(not is_mobile, true, not is_mobile, not is_mobile, 0.44, 0.12)
			_apply_shadows(true, 0.85)
			_apply_planar_reflections(true, 384 if not is_mobile else 192, 1 if not is_mobile else 3)
		"medium":
			vp.scaling_3d_scale = 0.88 if not is_mobile else 0.76
			vp.msaa_3d = Viewport.MSAA_DISABLED
			vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if not is_mobile else Viewport.SCREEN_SPACE_AA_DISABLED
			_apply_env(false, true, false, false, 0.38, 0.10)
			_apply_shadows(true, 0.78)
			_apply_planar_reflections(true, 288 if not is_mobile else 192, 2 if not is_mobile else 4)
		_: # low (Performance)
			vp.scaling_3d_scale = 0.78 if not is_mobile else 0.68
			vp.msaa_3d = Viewport.MSAA_DISABLED
			vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
			_apply_env(false, false, false, false, 0.0, 0.0)
			_apply_shadows(false, 0.0)
			_apply_planar_reflections(false, 192, 6)


func _apply_env(ssr: bool, glow: bool, vol_fog: bool, ssao: bool, glow_intensity: float, glow_bloom: float = 0.12) -> void:
	if _world_env == null or _world_env.environment == null:
		return
	var env: Environment = _world_env.environment
	env.ssr_enabled = ssr
	env.glow_enabled = glow
	env.glow_intensity = glow_intensity
	env.glow_bloom = glow_bloom
	env.volumetric_fog_enabled = vol_fog
	env.ssao_enabled = ssao


func _apply_planar_reflections(enabled: bool, resolution: int, skip: int) -> void:
	for refl in _reflectors:
		if is_instance_valid(refl) and refl.has_method("set_quality"):
			refl.set_quality(enabled, resolution, skip)


func _apply_shadows(enabled: bool, max_dist_scale: float) -> void:
	if _sun_light == null:
		return
	_sun_light.shadow_enabled = enabled
	if enabled:
		var base_dist: float = 46.0 if is_mobile else 110.0
		_sun_light.directional_shadow_max_distance = base_dist * max_dist_scale


func get_telemetry_string() -> String:
	var api: String = "Mobile" if is_mobile else "Vulkan"
	var cap: String = "VSync" if fps_mode == 0 else str(fps_mode)
	return "%d FPS · 1%% %d · %.1fms · %s/%s (%s)" % [
		live_fps, live_one_percent_low, live_p99_ms,
		effective_tier.to_upper(), cap, api
	]


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	graphics_preset = str(cfg.get_value("video", "preset", graphics_preset))
	fps_mode = int(cfg.get_value("video", "fps_mode", fps_mode))
	mouse_sensitivity = float(cfg.get_value("controls", "mouse_sens", mouse_sensitivity))
	touch_sensitivity = float(cfg.get_value("controls", "touch_sens", touch_sensitivity))
	player_name = str(cfg.get_value("profile", "name", player_name))
	selected_team = str(cfg.get_value("profile", "team", selected_team))
	selected_skin_ct = str(cfg.get_value("profile", "skin_ct", selected_skin_ct))
	selected_skin_t = str(cfg.get_value("profile", "skin_t", selected_skin_t))
	bot_difficulty = int(cfg.get_value("match", "bot_difficulty", bot_difficulty))
	ct_bots = int(cfg.get_value("match", "ct_bots", ct_bots))
	t_bots = int(cfg.get_value("match", "t_bots", t_bots))
	start_money = int(cfg.get_value("match", "start_money", start_money))


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "preset", graphics_preset)
	cfg.set_value("video", "fps_mode", fps_mode)
	cfg.set_value("controls", "mouse_sens", mouse_sensitivity)
	cfg.set_value("controls", "touch_sens", touch_sensitivity)
	cfg.set_value("profile", "name", player_name)
	cfg.set_value("profile", "team", selected_team)
	cfg.set_value("profile", "skin_ct", selected_skin_ct)
	cfg.set_value("profile", "skin_t", selected_skin_t)
	cfg.set_value("match", "bot_difficulty", bot_difficulty)
	cfg.set_value("match", "ct_bots", ct_bots)
	cfg.set_value("match", "t_bots", t_bots)
	cfg.set_value("match", "start_money", start_money)
	cfg.save(CONFIG_PATH)
