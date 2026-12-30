extends Node
## Zero-asset procedural tactical audio synthesizer for native Godot 4 (gunshots, footsteps, glass cracks/shatter, thunder, UI).

const SAMPLE_RATE := 22050
var _cache: Dictionary = {}
var _pool: Array[AudioStreamPlayer] = []
var _pool_idx: int = 0


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		return
	for i in 12:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool.append(p)
	_cache["rifle"] = _make_shot_wav(0.16, 150.0, 0.95)
	_cache["pistol"] = _make_shot_wav(0.11, 260.0, 0.72)
	_cache["sniper"] = _make_shot_wav(0.28, 95.0, 1.0)
	_cache["glass_hit"] = _make_glass_wav(0.10, 2600.0, 0.55)
	_cache["glass_break"] = _make_glass_wav(0.32, 1850.0, 0.90)
	_cache["step"] = _make_noise_burst(0.055, 0.22)
	_cache["thunder"] = _make_shot_wav(0.85, 58.0, 0.65)
	_cache["ui"] = _make_tone_wav(0.05, 640.0, 0.22)
	_cache["hit"] = _make_tone_wav(0.045, 1180.0, 0.35)


func play_sfx(key: String, volume_db: float = -4.0, pitch_jitter: float = 0.06) -> void:
	if _pool.is_empty() or not _cache.has(key):
		return
	var p := _pool[_pool_idx]
	_pool_idx = (_pool_idx + 1) % _pool.size()
	p.stream = _cache[key]
	p.volume_db = volume_db
	p.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	p.play()


func _make_shot_wav(dur: float, base_freq: float, amp: float) -> AudioStreamWAV:
	var n: int = int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t: float = float(i) / float(SAMPLE_RATE)
		var env: float = exp(-t * (18.0 / maxf(0.1, dur)))
		var punch: float = sin(TAU * base_freq * exp(-t * 14.0) * t) * 0.55
		var noise: float = randf_range(-1.0, 1.0) * 0.72
		var s: float = clampf((punch + noise) * env * amp, -1.0, 1.0)
		var v: int = int(s * 32767.0)
		data[i * 2] = v & 0xFF
		data[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.data = data
	return wav


func _make_glass_wav(dur: float, freq: float, amp: float) -> AudioStreamWAV:
	var n: int = int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t: float = float(i) / float(SAMPLE_RATE)
		var env: float = exp(-t * (11.0 / maxf(0.1, dur)))
		var ring: float = (sin(TAU * freq * t) + 0.6 * sin(TAU * (freq * 1.47) * t) + randf_range(-0.6, 0.6)) * 0.45
		var s: float = clampf(ring * env * amp, -1.0, 1.0)
		var v: int = int(s * 32767.0)
		data[i * 2] = v & 0xFF
		data[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.data = data
	return wav


func _make_noise_burst(dur: float, amp: float) -> AudioStreamWAV:
	var n: int = int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	var lp: float = 0.0
	for i in n:
		var t: float = float(i) / float(SAMPLE_RATE)
		var env: float = sin(PI * clampf(t / dur, 0.0, 1.0))
		lp = lerpf(lp, randf_range(-1.0, 1.0), 0.25)
		var v: int = int(clampf(lp * env * amp, -1.0, 1.0) * 32767.0)
		data[i * 2] = v & 0xFF
		data[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.data = data
	return wav


func _make_tone_wav(dur: float, freq: float, amp: float) -> AudioStreamWAV:
	var n: int = int(SAMPLE_RATE * dur)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t: float = float(i) / float(SAMPLE_RATE)
		var env: float = 1.0 - (t / dur)
		var s: float = sin(TAU * freq * t) * env * amp
		var v: int = int(clampf(s, -1.0, 1.0) * 32767.0)
		data[i * 2] = v & 0xFF
		data[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.data = data
	return wav
