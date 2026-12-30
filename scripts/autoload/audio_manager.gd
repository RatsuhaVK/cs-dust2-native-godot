extends Node
## Full 1:1 Tactical Ballistic & Spatial 3D Audio Engine (ported from web audio.js).
## Uses 50 pre-rendered physical-modeling WAV samples + 2D/3D audio pools + reload/bolt/pump sequences + looping rain.

const AUDIO_KEYS: Array[String] = [
	"bolt_pull", "bolt_snap", "c4_beep", "door_close", "door_open", "dry_click",
	"exp_c4", "exp_flash", "exp_he", "exp_smoke", "footstep",
	"glass_crack", "glass_shatter", "impact_body", "impact_head",
	"knife_slash", "mag_in", "mag_out", "pump_back", "pump_fwd",
	"rain_loop", "scope_click", "shield_bash", "shield_hit",
	"shot_ak47", "shot_aug", "shot_awp", "shot_deagle", "shot_elite",
	"shot_famas", "shot_fiveseven", "shot_g3sg1", "shot_galil", "shot_glock",
	"shot_m249", "shot_m3", "shot_m4a1s", "shot_mac10", "shot_mp5",
	"shot_p228", "shot_p90", "shot_sg550", "shot_sg552", "shot_ssg08",
	"shot_tmp", "shot_ump45", "shot_usps", "shot_xm1014",
	"thunder", "ui_tick"
]

var _streams: Dictionary = {}
var _pool_2d: Array[AudioStreamPlayer] = []
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _idx_2d: int = 0
var _idx_3d: int = 0
var _rain_player: AudioStreamPlayer = null
var enabled: bool = true


func _ready() -> void:
	_preload_audio_dir("res://assets/audio")
	if DisplayServer.get_name() == "headless":
		return
	for i in 12:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool_2d.append(p)
	for i in 18:
		var p3 := AudioStreamPlayer3D.new()
		p3.max_distance = 92.0
		p3.unit_size = 6.0
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p3)
		_pool_3d.append(p3)

	# Continuous subtle overcast rain ambient bed
	if _streams.has("rain_loop"):
		var rain_wav: AudioStreamWAV = _streams["rain_loop"]
		if rain_wav is AudioStreamWAV:
			rain_wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			rain_wav.loop_end = int(rain_wav.get_length() * rain_wav.mix_rate)
		_rain_player = AudioStreamPlayer.new()
		_rain_player.stream = rain_wav
		_rain_player.volume_db = -18.0
		add_child(_rain_player)
		_rain_player.play()


func _preload_audio_dir(dir_path: String) -> void:
	# 1. Explicit manifest load (100% reliable in exported Windows/Android PCKs)
	for key in AUDIO_KEYS:
		var path := "%s/%s.wav" % [dir_path, key]
		if ResourceLoader.exists(path):
			var res := ResourceLoader.load(path)
			if res is AudioStream:
				_streams[key] = res

	# 2. Also scan directory (handling .import / .remap suffixes for future OTA .pck SFX)
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var fn := dir.get_next()
	while not fn.is_empty():
		if not dir.current_is_dir():
			var clean := fn.trim_suffix(".import").trim_suffix(".remap")
			if clean.ends_with(".wav"):
				var key := clean.get_basename()
				if not _streams.has(key):
					var res := ResourceLoader.load("%s/%s" % [dir_path, clean])
					if res is AudioStream:
						_streams[key] = res
		fn = dir.get_next()
	dir.list_dir_end()


func play_sfx(key: String, volume_db: float = -3.0, pitch_jitter: float = 0.04) -> void:
	if not enabled or _pool_2d.is_empty() or not _streams.has(key):
		return
	var p := _pool_2d[_idx_2d]
	_idx_2d = (_idx_2d + 1) % _pool_2d.size()
	p.stream = _streams[key]
	p.volume_db = volume_db
	p.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	p.play()


func play_sfx_3d(key: String, world_pos: Vector3, volume_db: float = -1.0, pitch_jitter: float = 0.04) -> void:
	if not enabled or _pool_3d.is_empty() or not _streams.has(key):
		return
	var p3 := _pool_3d[_idx_3d]
	_idx_3d = (_idx_3d + 1) % _pool_3d.size()
	p3.stream = _streams[key]
	p3.global_position = world_pos
	p3.volume_db = volume_db
	p3.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	p3.play()


func play_weapon_fire(weapon_id: String, is_local: bool, world_pos: Vector3 = Vector3.ZERO) -> void:
	if weapon_id == "knife":
		if is_local: play_sfx("knife_slash", -4.0, 0.05)
		else: play_sfx_3d("knife_slash", world_pos, -4.0, 0.05)
		return
	if weapon_id == "shield":
		if is_local: play_sfx("shield_bash", -2.0, 0.05)
		else: play_sfx_3d("shield_bash", world_pos, -2.0, 0.05)
		return

	var key := "shot_%s" % weapon_id
	if not _streams.has(key):
		key = "shot_ak47"
	if is_local:
		play_sfx(key, -2.5, 0.03)
	else:
		play_sfx_3d(key, world_pos, 1.0, 0.03)

	# Authentic delayed pump / bolt-action mechanical rack (M3, AWP, Scout)
	if weapon_id == "m3":
		_play_delayed("pump_back", 0.30, is_local, world_pos, -7.0)
		_play_delayed("pump_fwd", 0.41, is_local, world_pos, -6.0)
	elif weapon_id == "awp":
		_play_delayed("bolt_pull", 0.46, is_local, world_pos, -7.5)
		_play_delayed("bolt_snap", 0.58, is_local, world_pos, -6.5)
	elif weapon_id == "ssg08":
		_play_delayed("bolt_pull", 0.36, is_local, world_pos, -7.5)
		_play_delayed("bolt_snap", 0.48, is_local, world_pos, -6.5)


func play_reload_sequence(reload_sec: float) -> void:
	if not enabled or _pool_2d.is_empty():
		return
	var dur: float = clampf(reload_sec, 1.2, 4.8)
	_play_delayed("dry_click", 0.03, true, Vector3.ZERO, -9.0)
	_play_delayed("mag_out", 0.07, true, Vector3.ZERO, -7.0)
	_play_delayed("mag_in", dur * 0.48, true, Vector3.ZERO, -5.5)
	_play_delayed("bolt_pull", dur * 0.78, true, Vector3.ZERO, -6.5)
	_play_delayed("bolt_snap", dur * 0.78 + 0.09, true, Vector3.ZERO, -5.5)


func play_hit_marker(is_headshot: bool) -> void:
	play_sfx("impact_head" if is_headshot else "impact_body", -4.0 if is_headshot else -7.0, 0.05)


func play_glass(shattered: bool, world_pos: Vector3) -> void:
	play_sfx_3d("glass_shatter" if shattered else "glass_crack", world_pos, 1.0 if shattered else -2.0, 0.08)


func play_door(opening: bool, world_pos: Vector3) -> void:
	play_sfx_3d("door_open" if opening else "door_close", world_pos, -4.0, 0.04)


func play_explosion(kind: String, world_pos: Vector3) -> void:
	var key := "exp_%s" % kind
	if not _streams.has(key):
		key = "exp_he"
	play_sfx_3d(key, world_pos, 6.0 if kind == "c4" else 3.5, 0.05)


func _play_delayed(key: String, delay_sec: float, is_local: bool, world_pos: Vector3, vol_db: float) -> void:
	var t := get_tree().create_timer(delay_sec)
	t.timeout.connect(func():
		if is_local:
			play_sfx(key, vol_db, 0.04)
		else:
			play_sfx_3d(key, world_pos, vol_db, 0.04)
	)
