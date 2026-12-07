class_name SfxManager
extends Node

const SAMPLE_RATE: int = 22050
const VULCAN_SAMPLE_RATE: int = 32000
const POOL_SIZE: int = 18

var muted: bool = false
var sfx_muted: bool = false
var master_muted: bool = false
var sfx_volume: float = 0.85
var master_volume_db: float = -6.0

var _streams: Dictionary = {}
var _variant_streams: Dictionary = {}
var _last_variant: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next_player: int = 0
var _vulcan_players: Array[AudioStreamPlayer] = []
var _next_vulcan_player: int = 0
var _last_played: Dictionary = {}

var _pool_size: int = POOL_SIZE
var _vulcan_pool_size: int = 4

func _ready() -> void:
	if OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web"):
		_pool_size = 9
		_vulcan_pool_size = 3
	for i in range(_pool_size):
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_players.append(p)
	for i in range(_vulcan_pool_size):
		var vp := AudioStreamPlayer.new()
		vp.bus = "Master"
		add_child(vp)
		_vulcan_players.append(vp)
	_generate_all_sfx()

func is_silenced() -> bool:
	return muted or master_muted or sfx_muted or sfx_volume <= 0.001

func play(sound_name: String, volume_offset_db: float = 0.0, pitch_jitter: float = 0.06, min_interval: float = 0.03, base_pitch: float = 1.0) -> void:
	if is_silenced():
		return
	var stream: AudioStreamWAV = null
	if _variant_streams.has(sound_name):
		var variants: Array = _variant_streams[sound_name]
		if variants.is_empty():
			return
		var prev_idx: int = int(_last_variant.get(sound_name, -1))
		var idx: int = randi() % variants.size()
		if variants.size() > 1 and idx == prev_idx:
			idx = (idx + 1 + (randi() % (variants.size() - 1))) % variants.size()
		_last_variant[sound_name] = idx
		stream = variants[idx]
	elif _streams.has(sound_name):
		stream = _streams[sound_name]
	else:
		return

	var throttle_key: String = "vulcan" if sound_name == "vulcan_heavy" else sound_name
	var now := Time.get_ticks_msec() * 0.001
	var prev: float = _last_played.get(throttle_key, -10.0)
	if now - prev < min_interval:
		return
	_last_played[throttle_key] = now

	var player: AudioStreamPlayer = null
	if throttle_key == "vulcan":
		player = _vulcan_players[_next_vulcan_player]
		_next_vulcan_player = (_next_vulcan_player + 1) % _vulcan_pool_size
	else:
		# Prefer an idle player so rapid SFX never cut off long explosions or jet flybys
		for i in range(_pool_size):
			var candidate: AudioStreamPlayer = _players[(_next_player + i) % _pool_size]
			if not candidate.playing:
				player = candidate
				_next_player = (_next_player + i + 1) % _pool_size
				break
		if player == null:
			player = _players[_next_player]
			_next_player = (_next_player + 1) % _pool_size

	player.stream = stream
	var base_db: float = linear_to_db(clampf(sfx_volume, 0.001, 1.0)) - 4.0
	player.volume_db = base_db + volume_offset_db
	player.pitch_scale = maxf(0.25, base_pitch + randf_range(-pitch_jitter, pitch_jitter))
	player.play()

func set_muted(value: bool) -> void:
	muted = value
	master_muted = value

func set_audio_state(vol: float, muted_sfx: bool, muted_master: bool) -> void:
	sfx_volume = clampf(vol, 0.0, 1.0)
	sfx_muted = muted_sfx
	master_muted = muted_master
	muted = muted_master or muted_sfx

func _generate_all_sfx() -> void:
	var is_lite: bool = OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web")
	var light_count: int = 3 if is_lite else 4
	var heavy_count: int = 2 if is_lite else 3
	var vulcan_light: Array[AudioStreamWAV] = []
	for i in range(light_count):
		vulcan_light.append(_make_vulcan_variant(i, false))
	_variant_streams["vulcan"] = vulcan_light
	_streams["vulcan"] = vulcan_light[0]

	var vulcan_heavy: Array[AudioStreamWAV] = []
	for i in range(heavy_count):
		vulcan_heavy.append(_make_vulcan_variant(i, true))
	_variant_streams["vulcan_heavy"] = vulcan_heavy
	_streams["vulcan_heavy"] = vulcan_heavy[0]

	_streams["cannon"] = _make_cannon()
	_streams["missile"] = _make_missile()
	_streams["cryo"] = _make_cryo()
	_streams["laser"] = _make_laser()
	_streams["mlrs"] = _make_mlrs()
	_streams["drone_launch"] = _make_drone_launch()
	_streams["drone_fire"] = _make_drone_fire()
	_streams["uav_launch"] = _make_uav_launch()
	_streams["explosion_small"] = _make_explosion(0.28, 120.0, 0.72)
	_streams["explosion_big"] = _make_explosion(0.62, 72.0, 0.95)
	_streams["airstrike_jet"] = _make_jet_flyby()
	_streams["place"] = _make_place()
	_streams["upgrade"] = _make_upgrade()
	_streams["sell"] = _make_sell()
	_streams["wave_start"] = _make_wave_horn()
	_streams["base_hit"] = _make_base_hit()
	_streams["ui_click"] = _make_click()
	_streams["festive_chime"] = _make_festive_chime()

func _build_wav(samples: PackedFloat32Array, mix_rate: int = SAMPLE_RATE) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = mix_rate
	wav.stereo = false
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in range(samples.size()):
		var v := clampi(int(clampf(samples[i], -1.0, 1.0) * 32767.0), -32768, 32767)
		bytes.encode_s16(i * 2, v)
	wav.data = bytes
	return wav

func _make_vulcan_variant(variant_idx: int, heavy: bool) -> AudioStreamWAV:
	# Authentic M61 Vulcan / GAU-8 / Phalanx CIWS rotary "BRRRT" synthesis (32 kHz):
	# Rapid 62 Hz (3,720 RPM, Lv 1-2) to 78 Hz (4,680 RPM, Lv 3-4) pulse train of
	# Friedlander muzzle blasts + tearing supersonic ballistic cracks + 2-pole SVF
	# chest-rattling propellant rumble + rotary drive whine + booming outdoor tail.
	var sr: float = float(VULCAN_SAMPLE_RATE)
	var inv_sr: float = 1.0 / sr
	var n_rounds: int = 10 if heavy else 7
	var round_dt: float = (1.0 / 78.0) if heavy else (1.0 / 62.0)
	var burst_dur: float = float(n_rounds) * round_dt
	var tail_dur: float = 0.105 if heavy else 0.095
	var dur: float = burst_dur + tail_dur
	var n: int = int(dur * sr)

	var dry := PackedFloat32Array()
	dry.resize(n)
	var buf := PackedFloat32Array()
	buf.resize(n)

	var rng := RandomNumberGenerator.new()
	rng.seed = 771239 + variant_idx * 104729 + (500001 if heavy else 0)

	# Slightly jittered mechanical rotary feeder timing & natural charge variance
	var round_times := PackedFloat32Array()
	var round_amps := PackedFloat32Array()
	round_times.resize(n_rounds)
	round_amps.resize(n_rounds)
	for r in range(n_rounds):
		var jt: float = rng.randf_range(-0.00042, 0.00042) if r > 0 else 0.0
		round_times[r] = maxf(0.0, float(r) * round_dt + jt)
		var amp: float = rng.randf_range(0.90, 1.08)
		if r == 0:
			amp *= 0.80
		elif r == n_rounds - 1:
			amp *= 0.72
		round_amps[r] = amp

	var f_body_hi: float = (250.0 if heavy else 290.0) * (1.0 + rng.randf_range(-0.05, 0.05))
	var f_body_lo: float = (86.0 if heavy else 104.0) * (1.0 + rng.randf_range(-0.05, 0.05))
	var whine_f: float = (580.0 if heavy else 450.0) * (1.0 + rng.randf_range(-0.04, 0.04))
	var m1: float = 1340.0 * (1.0 + rng.randf_range(-0.06, 0.06))
	var m2: float = 2580.0 * (1.0 + rng.randf_range(-0.06, 0.06))
	var d1: int = int((0.0165 + rng.randf_range(-0.0018, 0.0018)) * sr)
	var d2: int = int((0.0340 + rng.randf_range(-0.0030, 0.0030)) * sr)
	var d3: int = int((0.0610 + rng.randf_range(-0.0050, 0.0050)) * sr)

	var lp_b: float = 0.0
	var bp_b: float = 0.0
	var lp_crack_hp: float = 0.0
	var lp_crack_hi: float = 0.0
	var tail_lp1: float = 0.0
	var tail_lp2: float = 0.0
	var refl_lp: float = 0.0

	var a_crack_hp: float = (TAU * 1350.0) / (TAU * 1350.0 + sr)
	var a_crack_hi: float = (TAU * 5800.0) / (TAU * 5800.0 + sr)
	var a_refl_lp: float = (TAU * 980.0) / (TAU * 980.0 + sr)
	var a_tail_burst: float = (TAU * 2400.0) / (TAU * 2400.0 + sr)
	var f_b_hi: float = 2.0 * sin(PI * f_body_hi * inv_sr)
	var f_b_lo: float = 2.0 * sin(PI * f_body_lo * inv_sr)
	var inv_tau_f: float = 1.0 / (0.0020 if heavy else 0.0018)
	var body_mix: float = 0.68 if heavy else 0.60
	var tail_decay: float = 23.0 if heavy else 26.0
	var tail_mix: float = 0.54 if heavy else 0.46
	var inv_tail_dur: float = 1.0 / tail_dur

	var active_r: int = 0
	var peak: float = 0.0001
	for i in range(n):
		var t: float = float(i) * inv_sr
		while active_r + 1 < n_rounds and t >= round_times[active_r + 1]:
			active_r += 1
		var dt: float = t - round_times[active_r]
		var r_amp: float = round_amps[active_r]

		var raw1: float = rng.randf_range(-1.0, 1.0)
		var raw2: float = rng.randf_range(-1.0, 1.0)

		# Supersonic ballistic crack band-limited noise (1.35k - 5.8kHz)
		lp_crack_hp += a_crack_hp * (raw1 - lp_crack_hp)
		var hp_crack: float = raw1 - lp_crack_hp
		lp_crack_hi += a_crack_hi * (hp_crack - lp_crack_hi)

		# 1. Per-round Friedlander muzzle blast + tearing crack + steel rotary breech
		var blast_s: float = 0.0
		var crack_s: float = 0.0
		var mech_s: float = 0.0
		if dt >= 0.0 and dt < 0.030:
			var atk: float = minf(dt * 4500.0, 1.0)
			var fried: float = (1.0 - dt * inv_tau_f) * exp(-dt * 430.0) * atk
			var c_env: float = exp(-dt * 260.0) * 1.15 + exp(-dt * 95.0) * 0.35
			var c_raw: float = (lp_crack_hi * 1.85 + fried * 0.85) * c_env * r_amp
			crack_s = tanh((c_raw + 0.22 * c_raw * c_raw) * 2.1)
			blast_s = (fried * 1.40 + raw2 * 0.80 * exp(-dt * 120.0)) * r_amp
			if dt < 0.012:
				var m_env: float = exp(-dt * 340.0) * r_amp
				mech_s = (sin(TAU * m1 * dt) * 0.55 + sin(TAU * m2 * dt) * 0.45) * (0.65 + 0.35 * raw1) * m_env

		# 2. 2-pole SVF chest-rattling rotary propellant rumble (62-78 Hz BRRRT core)
		var f_b: float = lerpf(f_b_hi, f_b_lo, minf(dt * 85.0, 1.0))
		var hp_b: float = blast_s - lp_b - 0.62 * bp_b
		bp_b += f_b * hp_b
		lp_b += f_b * bp_b
		var body_s: float = tanh((bp_b * 2.15 + lp_b * 0.98) * 1.48)

		# 3. Subtle motorized rotary barrel-drive whirr during active burst
		var whine_s: float = 0.0
		if t < burst_dur + 0.018:
			var g_in: float = minf(t * 125.0, 1.0)
			var g_out: float = 1.0 if t < burst_dur else maxf(0.0, 1.0 - (t - burst_dur) * 55.5)
			whine_s = (sin(TAU * whine_f * t) * 0.65 + sin(TAU * whine_f * 2.03 * t) * 0.35) * g_in * g_out * 0.065

		var dry_s: float = crack_s * 0.52 + body_s * body_mix + mech_s * 0.14 + whine_s
		dry[i] = dry_s

		# 4. Booming outdoor battlefield echo tail (sweeps dark after final round!)
		var a_tail: float = a_tail_burst
		var tail_env: float = minf(t * 65.0, 1.0)
		if t > burst_dur:
			var t_after: float = t - burst_dur
			var fc_tail: float = lerpf(2400.0, 200.0, sqrt(minf(t_after * inv_tail_dur, 1.0)))
			a_tail = (TAU * fc_tail) / (TAU * fc_tail + sr)
			tail_env *= exp(-t_after * tail_decay)
		tail_lp1 += a_tail * (raw2 - tail_lp1)
		tail_lp2 += a_tail * (tail_lp1 - tail_lp2)
		var tail_s: float = tail_lp2 * tail_env * tail_mix

		# 5. Early outdoor terrain/armor slap-back reflections
		var refl_in: float = 0.0
		if i >= d1:
			refl_in += dry[i - d1] * 0.24
		if i >= d2:
			refl_in += dry[i - d2] * 0.15
		if i >= d3:
			refl_in += dry[i - d3] * 0.09
		refl_lp += a_refl_lp * (refl_in - refl_lp)

		var fade_out: float = 1.0
		var rem: float = dur - t
		if rem < 0.018:
			fade_out = maxf(0.0, rem / 0.018)
		var sample: float = tanh((dry_s + tail_s + refl_lp) * 1.32) * fade_out
		buf[i] = sample
		var a_val: float = absf(sample)
		if a_val > peak:
			peak = a_val

	var norm_scale: float = (0.90 if heavy else 0.84) / peak
	for i in range(n):
		buf[i] *= norm_scale
	return _build_wav(buf, VULCAN_SAMPLE_RATE)

func _make_cannon() -> AudioStreamWAV:
	var dur := 0.34
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	var lp := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var freq := lerpf(155.0, 32.0, minf(t / 0.14, 1.0))
		phase += TAU * freq / SAMPLE_RATE
		var boom := sin(phase) * exp(-t * 9.5)
		var crack := randf_range(-1.0, 1.0) * exp(-t * 28.0)
		lp = lp * 0.82 + randf_range(-1.0, 1.0) * 0.18
		var rumble := lp * exp(-t * 6.5)
		buf[i] = clampf((boom * 0.72 + crack * 0.42 + rumble * 0.48) * 0.85, -1.0, 1.0)
	return _build_wav(buf)

func _make_missile() -> AudioStreamWAV:
	var dur := 0.26
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	var hp := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var attack := minf(t / 0.03, 1.0)
		var env := attack * exp(-t * 7.5)
		var raw := randf_range(-1.0, 1.0)
		lp = lp * 0.76 + raw * 0.24
		hp = raw - lp
		var whistle := sin(TAU * lerpf(380.0, 740.0, t / dur) * t) * 0.14
		buf[i] = (lp * 0.55 + hp * 0.35 + whistle) * env * 0.65
	return _build_wav(buf)

func _make_cryo() -> AudioStreamWAV:
	var dur := 0.20
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var prev := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var env := minf(t / 0.015, 1.0) * exp(-t * 14.0)
		var raw := randf_range(-1.0, 1.0)
		var hiss := raw - prev * 0.7
		prev = raw
		var chime := sin(TAU * 1320.0 * t) * 0.22 + sin(TAU * 1980.0 * t) * 0.16
		buf[i] = (hiss * 0.38 + chime) * env * 0.48
	return _build_wav(buf)

func _make_explosion(dur: float, start_freq: float, gain: float) -> AudioStreamWAV:
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	var lp := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var freq := lerpf(start_freq, 22.0, minf(t / (dur * 0.65), 1.0))
		phase += TAU * freq / SAMPLE_RATE
		var raw := randf_range(-1.0, 1.0)
		lp = lp * 0.86 + raw * 0.14
		var sub := sin(phase) * exp(-t * (5.5 / dur) * 0.7)
		var blast := lp * exp(-t * (4.2 / dur))
		var transient := raw * exp(-t * 42.0) * 0.45
		buf[i] = clampf((sub * 0.55 + blast * 0.72 + transient) * gain, -1.0, 1.0)
	return _build_wav(buf)

func _make_jet_flyby() -> AudioStreamWAV:
	var dur := 1.25
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	var phase := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var u := t / dur
		var env := sin(PI * u)
		env = env * env
		var raw := randf_range(-1.0, 1.0)
		var cutoff := lerpf(0.75, 0.92, u)
		lp = lp * cutoff + raw * (1.0 - cutoff)
		var turbine := lerpf(540.0, 165.0, u)
		phase += TAU * turbine / SAMPLE_RATE
		var whine := sin(phase) * 0.18
		buf[i] = clampf((lp * 0.85 + whine) * env * 0.75, -1.0, 1.0)
	return _build_wav(buf)

func _make_place() -> AudioStreamWAV:
	var dur := 0.17
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var clank1 := sin(TAU * 175.0 * t) * exp(-t * 32.0)
		var t2 := maxf(0.0, t - 0.045)
		var clank2 := (sin(TAU * 310.0 * t2) + 0.5 * sin(TAU * 520.0 * t2)) * exp(-t2 * 38.0) * (1.0 if t > 0.045 else 0.0)
		var noise := randf_range(-1.0, 1.0) * exp(-t * 50.0) * 0.25
		buf[i] = clampf((clank1 * 0.6 + clank2 * 0.45 + noise) * 0.7, -1.0, 1.0)
	return _build_wav(buf)

func _make_upgrade() -> AudioStreamWAV:
	var dur := 0.24
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var a := sin(TAU * 440.0 * t) * exp(-t * 24.0)
		var t2 := maxf(0.0, t - 0.075)
		var b := (sin(TAU * 660.0 * t2) + 0.4 * sin(TAU * 990.0 * t2)) * exp(-t2 * 18.0) * (1.0 if t > 0.075 else 0.0)
		buf[i] = clampf((a * 0.45 + b * 0.55) * 0.6, -1.0, 1.0)
	return _build_wav(buf)

func _make_sell() -> AudioStreamWAV:
	var dur := 0.18
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var a := sin(TAU * 520.0 * t) * exp(-t * 26.0)
		var t2 := maxf(0.0, t - 0.055)
		var b := sin(TAU * 360.0 * t2) * exp(-t2 * 22.0) * (1.0 if t > 0.055 else 0.0)
		buf[i] = clampf((a * 0.45 + b * 0.45) * 0.55, -1.0, 1.0)
	return _build_wav(buf)

func _make_wave_horn() -> AudioStreamWAV:
	var dur := 0.44
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var pulse := 1.0 if (t < 0.16 or (t > 0.22 and t < 0.40)) else 0.0
		var freq := 340.0 if t < 0.20 else 440.0
		var sig := sin(TAU * freq * t) + 0.3 * sin(TAU * freq * 2.0 * t)
		var env := pulse * minf(t / 0.015, 1.0) * exp(-maxf(0.0, t - 0.34) * 28.0)
		buf[i] = clampf(sig * env * 0.35, -1.0, 1.0)
	return _build_wav(buf)

func _make_base_hit() -> AudioStreamWAV:
	var dur := 0.36
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var freq := lerpf(210.0, 110.0, t / dur)
		var buzz := signf(sin(TAU * freq * t)) * 0.45 + sin(TAU * freq * 0.5 * t) * 0.55
		var env := exp(-t * 7.5)
		buf[i] = clampf(buzz * env * 0.5, -1.0, 1.0)
	return _build_wav(buf)

func _make_click() -> AudioStreamWAV:
	var dur := 0.04
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var sig := sin(TAU * 920.0 * t) * exp(-t * 85.0)
		buf[i] = sig * 0.42
	return _build_wav(buf)

func _make_festive_chime() -> AudioStreamWAV:
	# Sparkling 4-note sleigh-bell / music-box holiday jingle (E5-E5-E5-G5-C5-D5-E5 cadence!)
	var dur := 0.72
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var notes: Array[float] = [659.25, 783.99, 1046.50, 1318.51]
	var starts: Array[float] = [0.0, 0.11, 0.22, 0.34]
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var sample := 0.0
		for k in range(notes.size()):
			var dt := t - starts[k]
			if dt >= 0.0:
				var freq: float = notes[k]
				var bell := sin(TAU * freq * dt) + 0.35 * sin(TAU * freq * 2.0 * dt) + 0.15 * sin(TAU * freq * 3.0 * dt)
				sample += bell * exp(-dt * 9.0) * 0.28
		# Subtle sleigh-bell shimmer
		var jingle := randf_range(-1.0, 1.0) * sin(TAU * 4200.0 * t) * exp(-t * 4.5) * 0.08
		buf[i] = clampf(sample + jingle, -1.0, 1.0)
	return _build_wav(buf)

func _make_laser() -> AudioStreamWAV:
	# High-energy directed-energy hum + crisp thermal sizzle
	var dur := 0.16
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var env := sin(PI * clampf(t / dur, 0.0, 1.0))
		var hum := sin(TAU * 220.0 * t) * 0.42 + sin(TAU * 440.0 * t) * 0.28 + sin(TAU * 880.0 * t) * 0.14
		var sizzle := randf_range(-1.0, 1.0) * 0.16
		buf[i] = clampf((hum + sizzle) * env * 0.48, -1.0, 1.0)
	return _build_wav(buf)

func _make_mlrs() -> AudioStreamWAV:
	# Punchy rapid HIMARS rocket ignition whoosh
	var dur := 0.20
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var env := minf(t / 0.018, 1.0) * exp(-t * 10.5)
		var raw := randf_range(-1.0, 1.0)
		lp = lp * 0.70 + raw * 0.30
		var roar := sin(TAU * lerpf(210.0, 520.0, t / dur) * t) * 0.24
		buf[i] = clampf((lp * 0.72 + roar) * env * 0.72, -1.0, 1.0)
	return _build_wav(buf)

func _make_drone_launch() -> AudioStreamWAV:
	# Rising brushless rotor spool-up + pneumatic launch snap
	var dur := 0.28
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var u := t / dur
		var freq := lerpf(260.0, 960.0, u * u)
		phase += TAU * freq / SAMPLE_RATE
		var env := minf(t / 0.025, 1.0) * exp(-maxf(0.0, t - 0.14) * 14.0)
		var whirr := sin(phase) * 0.55 + sin(phase * 2.0) * 0.22
		var pop := randf_range(-1.0, 1.0) * exp(-t * 45.0) * 0.35
		buf[i] = clampf((whirr + pop) * env * 0.52, -1.0, 1.0)
	return _build_wav(buf)

func _make_drone_fire() -> AudioStreamWAV:
	# Tight suppressed tactical micro-burst
	var dur := 0.055
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var env := exp(-t * 62.0)
		var snap := sin(TAU * lerpf(640.0, 180.0, t / dur) * t) * 0.55
		var crack := randf_range(-1.0, 1.0) * 0.45
		buf[i] = clampf((snap + crack) * env * 0.46, -1.0, 1.0)
	return _build_wav(buf)

func _make_uav_launch() -> AudioStreamWAV:
	# Hostile catapult buzz launch
	var dur := 0.22
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	for i in range(n):
		var t := float(i) / SAMPLE_RATE
		var freq := lerpf(190.0, 480.0, t / dur)
		phase += TAU * freq / SAMPLE_RATE
		var env := minf(t / 0.02, 1.0) * exp(-t * 9.0)
		var buzz := signf(sin(phase)) * 0.25 + sin(phase) * 0.45
		buf[i] = clampf(buzz * env * 0.42, -1.0, 1.0)
	return _build_wav(buf)
