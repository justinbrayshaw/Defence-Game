class_name FxManager
extends Node2D

const MAX_PARTICLES: int = 360
const MAX_RINGS: int = 48
const MAX_PARTICLES_MOBILE: int = 160
const MAX_RINGS_MOBILE: int = 24

var _max_particles: int = MAX_PARTICLES
var _max_rings: int = MAX_RINGS
var _is_mobile_perf: bool = false
var _high_graphics: bool = true
var _light_layer: LightLayer = null
var _on_shockwave: Callable

# Pass 5 camera-wrapped biome weather ring buffer
var _weather_biome: String = ""
var _weather_items: Array[Dictionary] = []
var _weather_splashes: Array[Dictionary] = []
var _cam_rect: Rect2 = Rect2(0.0, 0.0, 1600.0, 960.0)

func _ready() -> void:
	_is_mobile_perf = OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web")
	set_graphics_quality(not _is_mobile_perf)

func set_light_layer(ll: LightLayer) -> void:
	_light_layer = ll

func set_shockwave_callback(cb: Callable) -> void:
	_on_shockwave = cb

func set_graphics_quality(is_high: bool) -> void:
	_high_graphics = is_high
	_max_particles = MAX_PARTICLES if _high_graphics else MAX_PARTICLES_MOBILE
	_max_rings = MAX_RINGS if _high_graphics else MAX_RINGS_MOBILE
	if _weather_biome != "":
		_rebuild_weather_pool()

func spawn_shockwave(pos: Vector2, start_r: float, end_r: float, duration: float, strength: float) -> void:
	if _on_shockwave.is_valid():
		_on_shockwave.call(pos, start_r, end_r, duration, strength)

func get_active_beams() -> Array[Dictionary]:
	return _beams

func get_active_jets() -> Array[Dictionary]:
	return _jets

func has_active_beams_or_jets() -> bool:
	return (not _beams.is_empty()) or (not _jets.is_empty())

func set_weather_biome(biome: String) -> void:
	var supported: bool = biome in ["cyberpunk", "town", "desert", "outback", "volcanic", "alien", "forest"]
	_weather_biome = biome if supported else ""
	_weather_splashes.clear()
	_rebuild_weather_pool()

func update_camera_rect(cam_rect: Rect2) -> void:
	if cam_rect.size.x > 10.0 and cam_rect.size.y > 10.0:
		_cam_rect = cam_rect

func _rebuild_weather_pool() -> void:
	_weather_items.clear()
	if _weather_biome == "":
		return
	var count: int = 48 if _high_graphics else 20
	for _i in range(count):
		var px: float = randf_range(_cam_rect.position.x, _cam_rect.end.x)
		var py: float = randf_range(_cam_rect.position.y, _cam_rect.end.y)
		var vx: float = 0.0
		var vy: float = 0.0
		var sz: float = 12.0
		var alpha: float = 0.25
		match _weather_biome:
			"cyberpunk", "town":
				var spd := randf_range(520.0, 740.0)
				vx = cos(1.32) * spd
				vy = sin(1.32) * spd
				sz = randf_range(12.0, 22.0)
				alpha = randf_range(0.16, 0.30) if _weather_biome == "town" else randf_range(0.20, 0.36)
			"desert", "outback":
				vx = randf_range(175.0, 310.0)
				vy = randf_range(16.0, 44.0)
				sz = randf_range(20.0, 44.0)
				alpha = randf_range(0.10, 0.22)
			"volcanic":
				vx = randf_range(-24.0, 32.0)
				vy = randf_range(-62.0, -26.0)
				sz = randf_range(1.6, 3.2)
				alpha = randf_range(0.45, 0.85)
			"alien", "forest":
				vx = randf_range(-16.0, 22.0)
				vy = randf_range(-24.0, -8.0)
				sz = randf_range(1.5, 3.0)
				alpha = randf_range(0.32, 0.68)
		_weather_items.append({
			"x": px,
			"y": py,
			"vx": vx,
			"vy": vy,
			"sz": sz,
			"alpha": alpha,
			"phase": randf_range(0.0, TAU),
			"alt": randf() < 0.45,
		})

func get_particle_count() -> int:
	return _particles.size()

var _particles: Array[Dictionary] = []
var _rings: Array[Dictionary] = []
var _flashes: Array[Dictionary] = []
var _texts: Array[Dictionary] = []
var _jets: Array[Dictionary] = []
var _beams: Array[Dictionary] = []
var _pending_fireworks: Array[Dictionary] = []

# Air Strike targeting reticle preview
var airstrike_aiming: bool = false
var airstrike_aim_pos: Vector2 = Vector2.ZERO
var airstrike_radius: float = 125.0
var airstrike_label: String = "HELLFIRE STRIKE"

# Hunter Drone manual target assignment reticle
var drone_assign_aiming: bool = false
var drone_assign_pos: Vector2 = Vector2.ZERO
var drone_assign_has_target: bool = false
var drone_assign_target_pos: Vector2 = Vector2.ZERO
var drone_assign_target_radius: float = 18.0
var _time: float = 0.0

func clear_all() -> void:
	_particles.clear()
	_rings.clear()
	_flashes.clear()
	_texts.clear()
	_jets.clear()
	_beams.clear()
	_pending_fireworks.clear()
	_weather_splashes.clear()
	airstrike_aiming = false
	drone_assign_aiming = false
	queue_redraw()

func add_beam(from_pos: Vector2, to_pos: Vector2, ramp_u: float, color: Color) -> void:
	_beams.append({
		"from": from_pos,
		"to": to_pos,
		"ramp": clampf(ramp_u, 0.0, 1.0),
		"color": color,
		"fresh": true,
	})
	queue_redraw()

func spawn_shield_break(pos: Vector2, radius: float = 28.0) -> void:
	_rings.append({
		"pos": pos,
		"start_r": radius * 0.45,
		"end_r": radius * 1.9,
		"color": Color(0.38, 0.92, 1.0, 0.92),
		"width": 3.4,
		"age": 0.0,
		"life": 0.30,
	})
	spawn_spark_hit(pos, Color(0.45, 0.94, 1.0), 12)
	if _light_layer != null:
		_light_layer.add_cryo_flash(pos, maxf(46.0, radius * 1.8))
	spawn_shockwave(pos, 14.0, 85.0, 0.26, 0.009)

func spawn_muzzle_flash(pos: Vector2, angle: float, size: float = 12.0, color: Color = Color(1.0, 0.88, 0.45)) -> void:
	_flashes.append({
		"pos": pos,
		"angle": angle,
		"size": size,
		"color": color,
		"age": 0.0,
		"life": 0.075,
	})
	if _light_layer != null:
		_light_layer.add_flash(pos, size * 4.2, Color(color.r, color.g, color.b, 0.38), 0.08)

func spawn_shell_casing(pos: Vector2, eject_angle: float) -> void:
	if _particles.size() >= _max_particles:
		return
	var spd := randf_range(38.0, 74.0)
	var ang := eject_angle + randf_range(-0.35, 0.35)
	_particles.append({
		"pos": pos,
		"vel": Vector2.from_angle(ang) * spd,
		"drag": 4.2,
		"size": 2.4,
		"end_size": 1.8,
		"color": Color(0.95, 0.78, 0.32, 0.95),
		"end_color": Color(0.65, 0.52, 0.22, 0.0),
		"age": 0.0,
		"life": 0.42,
		"shape": "casing",
		"rot": randf_range(0.0, TAU),
		"rot_spd": randf_range(-16.0, 16.0),
	})

func spawn_smoke(pos: Vector2, size: float = 7.0, life: float = 0.55, darkness: float = 0.28) -> void:
	if _particles.size() >= _max_particles:
		return
	var drift := Vector2(randf_range(-14.0, 14.0), randf_range(-18.0, -6.0))
	_particles.append({
		"pos": pos + Vector2(randf_range(-2.0, 2.0), randf_range(-2.0, 2.0)),
		"vel": drift,
		"drag": 1.6,
		"size": size,
		"end_size": size * 2.1,
		"color": Color(darkness, darkness, darkness * 0.96, 0.52),
		"end_color": Color(darkness * 0.85, darkness * 0.85, darkness * 0.85, 0.0),
		"age": 0.0,
		"life": life,
		"shape": "circle",
	})

func spawn_dust(pos: Vector2, size: float = 5.0, life: float = 0.48) -> void:
	if _particles.size() >= _max_particles:
		return
	var drift := Vector2(randf_range(-8.0, 8.0), randf_range(-8.0, 8.0))
	_particles.append({
		"pos": pos + Vector2(randf_range(-2.5, 2.5), randf_range(-2.5, 2.5)),
		"vel": drift,
		"drag": 2.2,
		"size": size,
		"end_size": size * 2.0,
		"color": Color(0.46, 0.42, 0.33, 0.24),
		"end_color": Color(0.42, 0.39, 0.31, 0.0),
		"age": 0.0,
		"life": life,
		"shape": "circle",
	})

func spawn_contrail(pos: Vector2, size: float = 2.6, life: float = 0.42) -> void:
	if _particles.size() >= _max_particles:
		return
	_particles.append({
		"pos": pos,
		"vel": Vector2.ZERO,
		"drag": 1.0,
		"size": size,
		"end_size": size * 2.2,
		"color": Color(0.86, 0.90, 0.94, 0.28),
		"end_color": Color(0.86, 0.90, 0.94, 0.0),
		"age": 0.0,
		"life": life,
		"shape": "circle",
	})

func spawn_spark_hit(pos: Vector2, color: Color = Color(1.0, 0.82, 0.35), count: int = 6) -> void:
	var n_sparks: int = maxi(1, count / 2) if _is_mobile_perf else count
	for _i in range(n_sparks):
		if _particles.size() >= _max_particles:
			return
		var ang := randf_range(0.0, TAU)
		var spd := randf_range(50.0, 155.0)
		_particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(ang) * spd,
			"drag": 5.5,
			"size": randf_range(2.0, 3.4),
			"end_size": 0.5,
			"color": color,
			"end_color": Color(color.r, color.g * 0.5, 0.1, 0.0),
			"age": 0.0,
			"life": randf_range(0.14, 0.28),
			"shape": "spark",
		})

func spawn_explosion(pos: Vector2, radius: float = 42.0, intense: bool = false) -> void:
	if _light_layer != null:
		_light_layer.add_explosion_flash(pos, radius)
	# Bright initial shockwave ring
	if _rings.size() < _max_rings:
		_rings.append({
			"pos": pos,
			"start_r": radius * 0.18,
			"end_r": radius * 1.25,
			"color": Color(1.0, 0.78, 0.38, 0.85),
			"width": 3.5 if intense else 2.2,
			"age": 0.0,
			"life": 0.32 if intense else 0.24,
		})

	# Secondary dark shockwave ring for heavy blasts
	if intense and _rings.size() < _max_rings:
		_rings.append({
			"pos": pos,
			"start_r": radius * 0.1,
			"end_r": radius * 1.55,
			"color": Color(0.95, 0.42, 0.14, 0.55),
			"width": 4.5,
			"age": 0.0,
			"life": 0.45,
		})

	if _particles.size() >= _max_particles:
		return

	# Core hot flash
	_particles.append({
		"pos": pos,
		"vel": Vector2.ZERO,
		"drag": 1.0,
		"size": radius * 0.52,
		"end_size": radius * 0.92,
		"color": Color(1.0, 0.96, 0.78, 0.95),
		"end_color": Color(1.0, 0.45, 0.10, 0.0),
		"age": 0.0,
		"life": 0.16,
		"shape": "circle",
	})

	# Fireball plumes
	var fire_count := (6 if intense else 4) if _is_mobile_perf else (12 if intense else 7)
	for _i in range(fire_count):
		if _particles.size() >= _max_particles:
			return
		var ang := randf_range(0.0, TAU)
		var spd := randf_range(radius * 0.4, radius * 2.1)
		_particles.append({
			"pos": pos + Vector2.from_angle(ang) * randf_range(0.0, radius * 0.22),
			"vel": Vector2.from_angle(ang) * spd,
			"drag": 4.6,
			"size": randf_range(radius * 0.22, radius * 0.42),
			"end_size": radius * 0.12,
			"color": Color(1.0, randf_range(0.46, 0.76), 0.12, 0.92),
			"end_color": Color(0.45, 0.12, 0.05, 0.0),
			"age": 0.0,
			"life": randf_range(0.24, 0.48),
			"shape": "circle",
		})

	# Billowing smoke puffs
	var smoke_count := (6 if intense else 3) if _is_mobile_perf else (14 if intense else 8)
	for _i in range(smoke_count):
		if _particles.size() >= _max_particles:
			return
		var ang := randf_range(0.0, TAU)
		var spd := randf_range(radius * 0.25, radius * 1.45)
		var shade := randf_range(0.14, 0.28)
		_particles.append({
			"pos": pos + Vector2.from_angle(ang) * randf_range(0.0, radius * 0.35),
			"vel": Vector2.from_angle(ang) * spd + Vector2(0.0, -14.0),
			"drag": 2.4,
			"size": randf_range(radius * 0.20, radius * 0.36),
			"end_size": radius * 0.65,
			"color": Color(shade, shade, shade * 0.95, 0.62),
			"end_color": Color(shade * 0.8, shade * 0.8, shade * 0.8, 0.0),
			"age": 0.0,
			"life": randf_range(0.55, 1.05),
			"shape": "circle",
		})

	# Shrapnel / glowing sparks
	var spark_count := (7 if intense else 4) if _is_mobile_perf else (16 if intense else 8)
	for _i in range(spark_count):
		if _particles.size() >= _max_particles:
			return
		var ang := randf_range(0.0, TAU)
		var spd := randf_range(radius * 2.2, radius * 5.2)
		_particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(ang) * spd,
			"drag": 3.8,
			"size": randf_range(2.2, 3.6),
			"end_size": 0.6,
			"color": Color(1.0, 0.88, 0.42, 1.0),
			"end_color": Color(0.95, 0.28, 0.08, 0.0),
			"age": 0.0,
			"life": randf_range(0.22, 0.52),
			"shape": "spark",
		})

	# Spinning dark-metal tumbling debris shards on heavy kills & artillery impacts
	if intense:
		var debris_count: int = randi_range(3, 5) if _high_graphics else 3
		for _i in range(debris_count):
			if _particles.size() >= _max_particles:
				return
			var ang := randf_range(0.0, TAU)
			var spd := randf_range(radius * 1.3, radius * 3.4)
			var shade := randf_range(0.14, 0.28)
			_particles.append({
				"pos": pos + Vector2.from_angle(ang) * randf_range(0.0, radius * 0.25),
				"vel": Vector2.from_angle(ang) * spd,
				"drag": 2.9,
				"size": randf_range(3.2, 5.4),
				"end_size": randf_range(2.2, 3.6),
				"color": Color(shade, shade * 0.98, shade * 0.94, 0.95),
				"end_color": Color(shade * 0.7, shade * 0.7, shade * 0.7, 0.0),
				"age": 0.0,
				"life": randf_range(0.45, 0.85),
				"shape": "debris",
				"rot": randf_range(0.0, TAU),
				"rot_spd": randf_range(-14.0, 14.0),
				"smoke_cd": 0.10,
			})

func spawn_cryo_burst(pos: Vector2, radius: float = 65.0) -> void:
	if _light_layer != null:
		_light_layer.add_cryo_flash(pos, radius)
	_rings.append({
		"pos": pos,
		"start_r": 10.0,
		"end_r": radius,
		"color": Color(0.45, 0.90, 1.0, 0.78),
		"width": 2.6,
		"age": 0.0,
		"life": 0.34,
	})
	for _i in range(12):
		var ang := randf_range(0.0, TAU)
		var spd := randf_range(radius * 0.55, radius * 1.9)
		_particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(ang) * spd,
			"drag": 3.2,
			"size": randf_range(5.0, 11.0),
			"end_size": 18.0,
			"color": Color(0.58, 0.92, 1.0, 0.52),
			"end_color": Color(0.80, 0.96, 1.0, 0.0),
			"age": 0.0,
			"life": randf_range(0.32, 0.58),
			"shape": "circle",
		})

func spawn_festive_pop(pos: Vector2, radius: float = 36.0) -> void:
	_rings.append({
		"pos": pos,
		"start_r": 6.0,
		"end_r": radius * 1.15,
		"color": Color(1.0, 0.88, 0.36, 0.90),
		"width": 2.8,
		"age": 0.0,
		"life": 0.34,
	})
	var colors: Array[Color] = [
		Color(0.96, 0.22, 0.24, 1.0),
		Color(0.22, 0.88, 0.42, 1.0),
		Color(1.0, 0.86, 0.28, 1.0),
		Color(0.42, 0.88, 1.0, 1.0),
		Color(0.98, 0.98, 1.0, 1.0),
	]
	for _i in range(18):
		var ang: float = randf_range(0.0, TAU)
		var spd: float = randf_range(radius * 1.2, radius * 3.8)
		var c: Color = colors[randi() % colors.size()]
		_particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(ang) * spd,
			"drag": 3.4,
			"size": randf_range(2.6, 4.6),
			"end_size": 0.8,
			"color": c,
			"end_color": Color(c.r, c.g, c.b, 0.0),
			"age": 0.0,
			"life": randf_range(0.30, 0.62),
			"shape": "casing" if randf() < 0.6 else "circle",
			"rot": randf_range(0.0, TAU),
			"rot_spd": randf_range(-18.0, 18.0),
		})

func spawn_floating_text(pos: Vector2, text: String, color: Color = Color(0.96, 0.86, 0.36), life: float = 0.85, callout: bool = false) -> void:
	_texts.append({
		"pos": pos,
		"text": text,
		"color": color,
		"age": 0.0,
		"life": life,
		"callout": callout,
	})

func spawn_victory_fireworks(center_pos: Vector2, burst_count: int = 8) -> void:
	var palette: Array[Color] = [
		Color(1.0, 0.84, 0.24, 1.0),
		Color(0.98, 0.26, 0.24, 1.0),
		Color(0.32, 0.92, 0.48, 1.0),
		Color(0.38, 0.88, 1.0, 1.0),
		Color(0.98, 0.42, 0.86, 1.0),
		Color(1.0, 0.96, 0.82, 1.0),
	]
	for i in range(burst_count):
		var ang := randf_range(0.0, TAU)
		var dist := randf_range(28.0, 185.0)
		_pending_fireworks.append({
			"pos": center_pos + Vector2.from_angle(ang) * dist + Vector2(0, randf_range(-65.0, 25.0)),
			"delay": float(i) * 0.26 + randf_range(0.0, 0.14),
			"color": palette[i % palette.size()],
			"radius": randf_range(44.0, 74.0),
		})

func _trigger_firework_burst(pos: Vector2, col: Color, radius: float) -> void:
	if _light_layer != null:
		_light_layer.add_flash(pos, radius * 2.2, Color(col.r, col.g, col.b, 0.52), 0.36, radius * 2.8)
	_rings.append({
		"pos": pos,
		"start_r": 6.0,
		"end_r": radius * 1.15,
		"color": Color(col.r, col.g, col.b, 0.88),
		"width": 2.6,
		"age": 0.0,
		"life": 0.55,
	})
	_particles.append({
		"pos": pos,
		"vel": Vector2.ZERO,
		"drag": 1.0,
		"size": radius * 0.34,
		"end_size": radius * 0.08,
		"color": Color(1.0, 0.98, 0.90, 0.95),
		"end_color": Color(col.r, col.g, col.b, 0.0),
		"age": 0.0,
		"life": 0.24,
		"shape": "circle",
	})
	var sparks := 26
	for k in range(sparks):
		var a := (float(k) / float(sparks)) * TAU + randf_range(-0.12, 0.12)
		var spd := randf_range(radius * 1.4, radius * 3.1)
		var c := col if (k % 3 != 0) else Color(1.0, 0.95, 0.72, 1.0)
		_particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(a) * spd,
			"drag": 2.4,
			"size": randf_range(2.6, 4.2),
			"end_size": 0.6,
			"color": c,
			"end_color": Color(c.r, c.g, c.b, 0.0),
			"age": 0.0,
			"life": randf_range(0.65, 1.15),
			"shape": "spark" if (k % 2 == 0) else "circle",
		})

func spawn_airstrike_jets(target_pos: Vector2, dir: Vector2) -> void:
	var n_dir := dir.normalized()
	var perp := Vector2(-n_dir.y, n_dir.x)
	# Twin strike jets in close tactical formation
	for side: float in [-1.0, 1.0]:
		var start_pos: Vector2 = target_pos - n_dir * 860.0 + perp * (side * 34.0) - n_dir * (absf(side) * 20.0)
		_jets.append({
			"pos": start_pos,
			"dir": n_dir,
			"speed": 980.0,
			"age": 0.0,
			"life": 2.2,
			"trail_timer": 0.0,
		})

func _process(delta: float) -> void:
	_time += delta
	var had_beams := not _beams.is_empty()
	for i in range(_beams.size() - 1, -1, -1):
		if bool(_beams[i]["fresh"]):
			_beams[i]["fresh"] = false
		else:
			_beams.remove_at(i)

	for i in range(_pending_fireworks.size() - 1, -1, -1):
		var fw: Dictionary = _pending_fireworks[i]
		fw["delay"] = float(fw["delay"]) - delta
		if float(fw["delay"]) <= 0.0:
			_trigger_firework_burst(fw["pos"], fw["color"], float(fw["radius"]))
			_pending_fireworks.remove_at(i)

	var active := airstrike_aiming or drone_assign_aiming or had_beams or not _beams.is_empty() or not _particles.is_empty() or not _rings.is_empty() or not _flashes.is_empty() or not _texts.is_empty() or not _jets.is_empty() or not _pending_fireworks.is_empty() or not _weather_items.is_empty() or not _weather_splashes.is_empty()

	if _particles.size() > _max_particles:
		_particles = _particles.slice(_particles.size() - _max_particles)
	if _rings.size() > _max_rings:
		_rings = _rings.slice(_rings.size() - _max_rings)

	var p_i: int = _particles.size() - 1
	while p_i >= 0:
		var p := _particles[p_i]
		p["age"] = float(p["age"]) + delta
		if float(p["age"]) >= float(p["life"]):
			var last_idx: int = _particles.size() - 1
			if p_i != last_idx:
				_particles[p_i] = _particles[last_idx]
			_particles.pop_back()
			p_i -= 1
			continue
		var vel: Vector2 = p["vel"]
		var drag: float = p["drag"]
		vel = vel.lerp(Vector2.ZERO, minf(1.0, drag * delta))
		p["vel"] = vel
		p["pos"] = Vector2(p["pos"]) + vel * delta
		if p.has("rot"):
			p["rot"] = float(p["rot"]) + float(p["rot_spd"]) * delta
		if _high_graphics and String(p["shape"]) == "debris" and p.has("smoke_cd"):
			var scd: float = float(p["smoke_cd"]) - delta
			if scd <= 0.0:
				p["smoke_cd"] = 0.14
				spawn_smoke(Vector2(p["pos"]), 2.8, 0.34, 0.22)
			else:
				p["smoke_cd"] = scd
		p_i -= 1

	var r_i: int = _rings.size() - 1
	while r_i >= 0:
		var r := _rings[r_i]
		r["age"] = float(r["age"]) + delta
		if float(r["age"]) >= float(r["life"]):
			var last_r: int = _rings.size() - 1
			if r_i != last_r:
				_rings[r_i] = _rings[last_r]
			_rings.pop_back()
		r_i -= 1

	var f_i: int = _flashes.size() - 1
	while f_i >= 0:
		var f := _flashes[f_i]
		f["age"] = float(f["age"]) + delta
		if float(f["age"]) >= float(f["life"]):
			var last_f: int = _flashes.size() - 1
			if f_i != last_f:
				_flashes[f_i] = _flashes[last_f]
			_flashes.pop_back()
		f_i -= 1

	for i in range(_texts.size() - 1, -1, -1):
		var t := _texts[i]
		t["age"] = float(t["age"]) + delta
		if float(t["age"]) >= float(t["life"]):
			_texts.remove_at(i)
			continue
		t["pos"] = Vector2(t["pos"]) + Vector2(0.0, -28.0 * delta)

	for i in range(_jets.size() - 1, -1, -1):
		var j := _jets[i]
		j["age"] = float(j["age"]) + delta
		if float(j["age"]) >= float(j["life"]):
			_jets.remove_at(i)
			continue
		var jdir: Vector2 = j["dir"]
		j["pos"] = Vector2(j["pos"]) + jdir * float(j["speed"]) * delta
		j["trail_timer"] = float(j["trail_timer"]) + delta
		if float(j["trail_timer"]) >= 0.022:
			j["trail_timer"] = 0.0
			var perp := Vector2(-jdir.y, jdir.x)
			var jp: Vector2 = j["pos"]
			spawn_smoke(jp - jdir * 26.0 + perp * 16.0, 3.2, 0.42, 0.72)
			spawn_smoke(jp - jdir * 26.0 - perp * 16.0, 3.2, 0.42, 0.72)

	# Camera-wrapped live biome weather
	if not _weather_items.is_empty():
		var rx: float = _cam_rect.position.x
		var ry: float = _cam_rect.position.y
		var rw: float = maxf(64.0, _cam_rect.size.x)
		var rh: float = maxf(64.0, _cam_rect.size.y)
		var is_rain: bool = (_weather_biome == "cyberpunk" or _weather_biome == "town")
		var is_volc: bool = (_weather_biome == "volcanic")
		for wi in _weather_items:
			var nx: float = float(wi["x"]) + float(wi["vx"]) * delta
			var ny: float = float(wi["y"]) + float(wi["vy"]) * delta
			var wrapped: bool = (ny >= ry + rh)
			wi["x"] = rx + fposmod(nx - rx, rw)
			wi["y"] = ry + fposmod(ny - ry, rh)
			if is_rain and _high_graphics and wrapped and _weather_splashes.size() < 16 and randf() < 0.35:
				_weather_splashes.append({
					"pos": Vector2(randf_range(rx, rx + rw), randf_range(ry, ry + rh)),
					"age": 0.0,
					"life": 0.22,
					"max_r": randf_range(4.0, 7.5),
				})
			elif is_volc and _high_graphics and _light_layer != null and bool(wi["alt"]):
				_light_layer.add_frame_radial(Vector2(float(wi["x"]), float(wi["y"])), 14.0, Color(1.0, 0.42, 0.08, 0.12))

	var sp_i: int = _weather_splashes.size() - 1
	while sp_i >= 0:
		var sp := _weather_splashes[sp_i]
		sp["age"] = float(sp["age"]) + delta
		if float(sp["age"]) >= float(sp["life"]):
			var last_sp: int = _weather_splashes.size() - 1
			if sp_i != last_sp:
				_weather_splashes[sp_i] = _weather_splashes[last_sp]
			_weather_splashes.pop_back()
		sp_i -= 1

	if active:
		queue_redraw()

func _draw() -> void:
	var use_aa: bool = not _is_mobile_perf
	# 1. Particles
	for p in _particles:
		var u := clampf(float(p["age"]) / float(p["life"]), 0.0, 1.0)
		var col: Color = Color(p["color"]).lerp(Color(p["end_color"]), u)
		var sz := lerpf(float(p["size"]), float(p["end_size"]), u)
		var pos: Vector2 = p["pos"]
		var shape: String = p["shape"]

		if shape == "circle":
			draw_circle(pos, maxf(0.5, sz), col)
		elif shape == "spark":
			var vel: Vector2 = p["vel"]
			var tail := pos - vel.normalized() * minf(12.0, vel.length() * 0.055)
			draw_line(tail, pos, col, maxf(1.2, sz * 0.75), use_aa)
		elif shape == "casing":
			var d := Vector2.from_angle(float(p["rot"])) * sz
			draw_line(pos - d, pos + d, col, 1.8, use_aa)
		elif shape == "debris":
			var rot_a: float = float(p["rot"])
			var fwd := Vector2.from_angle(rot_a)
			var perp := Vector2(-fwd.y, fwd.x)
			var tri := PackedVector2Array([
				pos + fwd * sz,
				pos - fwd * (sz * 0.7) + perp * (sz * 0.58),
				pos - fwd * (sz * 0.5) - perp * (sz * 0.46),
			])
			draw_colored_polygon(tri, col)

	# 2. Shockwave rings
	var ring_segs: int = 18 if _is_mobile_perf else 36
	for r in _rings:
		var u := clampf(float(r["age"]) / float(r["life"]), 0.0, 1.0)
		var eased := 1.0 - pow(1.0 - u, 2.2)
		var rad := lerpf(float(r["start_r"]), float(r["end_r"]), eased)
		var col: Color = r["color"]
		col.a *= (1.0 - u)
		draw_arc(r["pos"], rad, 0.0, TAU, ring_segs, col, float(r["width"]) * (1.0 - u * 0.5), use_aa)

	# 3. Muzzle flashes
	for f in _flashes:
		var u := clampf(float(f["age"]) / float(f["life"]), 0.0, 1.0)
		var pos: Vector2 = f["pos"]
		var ang: float = f["angle"]
		var sz := float(f["size"]) * (1.0 - u * 0.4)
		var col: Color = f["color"]
		col.a = 1.0 - u
		var dir := Vector2.from_angle(ang)
		var perp := Vector2(-dir.y, dir.x)
		var poly := PackedVector2Array([
			pos - perp * (sz * 0.25),
			pos + dir * (sz * 1.45),
			pos + perp * (sz * 0.25),
			pos - dir * (sz * 0.15),
		])
		draw_colored_polygon(poly, col)
		draw_circle(pos + dir * (sz * 0.3), sz * 0.38, Color(1.0, 0.98, 0.88, col.a))

	# 3.5. Directed-Energy HEL Laser beams (rendered cleanly over ground & air units)
	for b in _beams:
		var from_p: Vector2 = b["from"]
		var to_p: Vector2 = b["to"]
		var ramp: float = float(b["ramp"])
		var col: Color = b["color"]
		var outer_w: float = lerpf(5.0, 10.5, ramp)
		var mid_w: float = lerpf(2.6, 5.4, ramp)
		var core_w: float = lerpf(1.2, 2.6, ramp)
		draw_line(from_p, to_p, Color(col.r, col.g, col.b, 0.28 + ramp * 0.20), outer_w, use_aa)
		draw_line(from_p, to_p, Color(col.r, col.g, col.b, 0.86), mid_w, use_aa)
		draw_line(from_p, to_p, Color(1.0, 0.94, 0.98, 0.96), core_w, use_aa)
		# Thermal impact flare at lock point
		var flare_r: float = lerpf(5.0, 11.5, ramp) * (0.85 + 0.15 * sin(_time * 42.0))
		draw_circle(to_p, flare_r, Color(col.r, col.g, col.b, 0.38))
		draw_circle(to_p, flare_r * 0.45, Color(1.0, 0.96, 0.98, 0.92))

	# 4. Strike Jets (high altitude, drawn above everything)
	for j in _jets:
		_draw_strike_jet(j["pos"], j["dir"])

	# 5. Floating texts
	var font := ThemeDB.fallback_font
	for t in _texts:
		var u := clampf(float(t["age"]) / float(t["life"]), 0.0, 1.0)
		var col: Color = t["color"]
		var is_callout: bool = bool(t.get("callout", false))
		col.a = 1.0 - pow(u, 2.2 if is_callout else 1.6)
		var txt := String(t["text"])
		if is_callout:
			var fsize := 15
			var tsz := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
			var cx: float = Vector2(t["pos"]).x
			var cy: float = Vector2(t["pos"]).y
			var pad_x := 8.0
			var pad_y := 4.0
			var box := Rect2(cx - tsz.x * 0.5 - pad_x, cy - fsize - pad_y + 2.0, tsz.x + pad_x * 2.0, float(fsize) + pad_y * 2.0)
			draw_rect(box, Color(0.05, 0.06, 0.05, col.a * 0.88))
			draw_rect(box, Color(col.r, col.g, col.b, col.a * 0.85), false, 1.4)
			draw_string(font, Vector2(cx - tsz.x * 0.5, cy), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)
		else:
			var pos: Vector2 = Vector2(t["pos"]) - Vector2(90.0, 0.0)
			draw_string(font, pos + Vector2(1.0, 1.0), txt, HORIZONTAL_ALIGNMENT_CENTER, 180.0, 13, Color(0.0, 0.0, 0.0, col.a * 0.85))
			draw_string(font, pos, txt, HORIZONTAL_ALIGNMENT_CENTER, 180.0, 13, col)

	# 6. Air Strike Targeting Reticle
	if airstrike_aiming:
		_draw_airstrike_reticle()

	# 7. Hunter Drone Manual Target Assign Reticle
	if drone_assign_aiming:
		_draw_drone_assign_reticle()

	# 8. Camera-wrapped Per-Biome Live Weather
	if not _weather_items.is_empty():
		_draw_weather(use_aa)

func _draw_weather(use_aa: bool) -> void:
	match _weather_biome:
		"cyberpunk", "town":
			var dir := Vector2(cos(1.32), sin(1.32))
			for wi in _weather_items:
				var p := Vector2(float(wi["x"]), float(wi["y"]))
				var sz: float = float(wi["sz"])
				var a: float = float(wi["alpha"])
				var col: Color
				if _weather_biome == "cyberpunk":
					col = Color(0.45, 0.90, 1.0, a) if bool(wi["alt"]) else Color(1.0, 0.45, 0.88, a * 0.85)
				else:
					col = Color(0.76, 0.84, 0.90, a)
				draw_line(p - dir * sz, p, col, 1.15, use_aa)
			for sp in _weather_splashes:
				var u: float = clampf(float(sp["age"]) / float(sp["life"]), 0.0, 1.0)
				var r: float = lerpf(1.2, float(sp["max_r"]), u)
				var sc := Color(0.62, 0.88, 0.98, (1.0 - u) * 0.34) if _weather_biome == "cyberpunk" else Color(0.78, 0.84, 0.88, (1.0 - u) * 0.28)
				draw_arc(Vector2(sp["pos"]), r, 0.0, TAU, 10, sc, 1.0, use_aa)
		"desert", "outback":
			for wi in _weather_items:
				var p := Vector2(float(wi["x"]), float(wi["y"]))
				var sz: float = float(wi["sz"])
				var a: float = float(wi["alpha"])
				var col := Color(0.86, 0.56, 0.32, a) if _weather_biome == "outback" else Color(0.92, 0.78, 0.50, a)
				draw_line(p - Vector2(sz, sz * 0.14), p, col, 1.8, use_aa)
		"volcanic":
			for wi in _weather_items:
				var p := Vector2(float(wi["x"]), float(wi["y"]))
				var sz: float = float(wi["sz"])
				var tw: float = 0.55 + 0.45 * sin(_time * 6.5 + float(wi["phase"]))
				if bool(wi["alt"]):
					draw_circle(p, sz * 1.8, Color(1.0, 0.38, 0.08, 0.20 * tw))
					draw_circle(p, sz * 0.85, Color(1.0, 0.82, 0.28, 0.88 * tw))
				else:
					draw_circle(p, sz * 0.9, Color(0.18, 0.15, 0.15, 0.42))
		"alien", "forest":
			for wi in _weather_items:
				var p := Vector2(float(wi["x"]), float(wi["y"]))
				var sz: float = float(wi["sz"])
				var tw: float = 0.40 + 0.60 * sin(_time * 3.8 + float(wi["phase"]))
				var col: Color
				if _weather_biome == "alien":
					col = Color(0.24, 0.96, 1.0) if bool(wi["alt"]) else Color(0.94, 0.34, 0.96)
				else:
					col = Color(0.96, 0.92, 0.44) if bool(wi["alt"]) else Color(0.72, 0.94, 0.42)
				draw_circle(p, sz * 2.2, Color(col.r, col.g, col.b, 0.18 * tw))
				draw_circle(p, sz * 0.85, Color(col.r, col.g, col.b, float(wi["alpha"]) * tw))

func _draw_strike_jet(pos: Vector2, dir: Vector2) -> void:
	var perp := Vector2(-dir.y, dir.x)
	var shadow_off := Vector2(46.0, 52.0)

	var body_local := PackedVector2Array([
		Vector2(34, 0),
		Vector2(14, 5.5),
		Vector2(4, 8),
		Vector2(-9, 28),
		Vector2(-17, 28),
		Vector2(-12, 8),
		Vector2(-26, 15),
		Vector2(-29, 13),
		Vector2(-26, 5),
		Vector2(-23, 0),
		Vector2(-26, -5),
		Vector2(-29, -13),
		Vector2(-26, -15),
		Vector2(-12, -8),
		Vector2(-17, -28),
		Vector2(-9, -28),
		Vector2(4, -8),
		Vector2(14, -5.5),
	])
	var world_pts := PackedVector2Array()
	var shadow_pts := PackedVector2Array()
	for pt in body_local:
		var wp := pos + dir * pt.x + perp * pt.y
		world_pts.append(wp)
		shadow_pts.append(wp + shadow_off)

	# Ground shadow
	draw_colored_polygon(shadow_pts, Color(0.0, 0.0, 0.0, 0.25))

	# Twin blazing afterburner shock-diamond cones
	for side: float in [-1.0, 1.0]:
		var noz := pos - dir * 25.0 + perp * (side * 3.8)
		var outer := PackedVector2Array([
			noz + perp * 2.4, noz - perp * 2.4, noz - dir * 18.0
		])
		var inner := PackedVector2Array([
			noz + perp * 1.2, noz - perp * 1.2, noz - dir * 10.0
		])
		draw_colored_polygon(outer, Color(1.0, 0.52, 0.14, 0.92))
		draw_colored_polygon(inner, Color(0.84, 0.96, 1.0, 0.96))

	# Jet fuselage & crisp military outline
	draw_colored_polygon(world_pts, Color(0.28, 0.33, 0.36))
	var outline := PackedVector2Array(world_pts)
	outline.append(world_pts[0])
	draw_polyline(outline, Color(0.11, 0.13, 0.15), 1.4, true)

	# Wing tactical stripes & vertical stabilizers
	for side: float in [-1.0, 1.0]:
		draw_line(pos - dir * 6.0 + perp * (side * 19.0), pos - dir * 12.0 + perp * (side * 19.0), Color(0.92, 0.68, 0.20, 0.85), 2.8, true)
		draw_line(pos - dir * 16.0 + perp * (side * 4.5), pos - dir * 26.0 + perp * (side * 6.5), Color(0.46, 0.52, 0.56), 2.4, true)
	# Cockpit canopy + glare
	draw_line(pos + dir * 20.0, pos + dir * 8.0, Color(0.24, 0.52, 0.64, 0.96), 4.6, true)
	draw_line(pos + dir * 18.0 - perp * 1.0, pos + dir * 10.0 - perp * 1.2, Color(0.80, 0.95, 1.0, 0.85), 1.6, true)

func _draw_airstrike_reticle() -> void:
	var p := airstrike_aim_pos
	var r := airstrike_radius
	var pulse := 0.5 + 0.5 * sin(_time * 8.0)
	var col := Color(1.0, 0.34, 0.18, 0.85)

	# Blast zone fill & pulsing border
	draw_circle(p, r, Color(1.0, 0.28, 0.12, 0.14 + pulse * 0.06))
	draw_arc(p, r, 0.0, TAU, 48, col, 2.4, true)
	draw_arc(p, r * 0.55, 0.0, TAU, 36, Color(1.0, 0.55, 0.25, 0.45), 1.4, true)

	# Bombing run corridor lines
	var run_dir := Vector2(1.0, -0.25).normalized()
	draw_line(p - run_dir * (r * 1.45), p + run_dir * (r * 1.45), Color(1.0, 0.42, 0.20, 0.5), 1.8, true)

	# Rotating tactical brackets
	var rot := _time * 1.4
	for i in range(4):
		var a := rot + float(i) * PI * 0.5
		draw_arc(p, r + 9.0, a - 0.22, a + 0.22, 8, Color(1.0, 0.80, 0.32, 0.9), 3.0, true)

	var font := ThemeDB.fallback_font
	var fsize := 13
	var tsz := font.get_string_size(airstrike_label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
	var ly: float = p.y - r - 16.0
	if ly < 56.0:
		ly = p.y + r + 24.0
	var box := Rect2(p.x - tsz.x * 0.5 - 9.0, ly - float(fsize) - 4.0, tsz.x + 18.0, float(fsize) + 10.0)
	draw_rect(box, Color(0.08, 0.04, 0.04, 0.90))
	draw_rect(box, Color(1.0, 0.56, 0.24, 0.92), false, 1.5)
	draw_string(font, Vector2(p.x - tsz.x * 0.5, ly), airstrike_label, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(1.0, 0.88, 0.44, 0.98))

func _draw_drone_assign_reticle() -> void:
	var p: Vector2 = drone_assign_target_pos if drone_assign_has_target else drone_assign_pos
	var r: float = (drone_assign_target_radius + 10.0) if drone_assign_has_target else 22.0
	var col: Color = Color(0.56, 0.98, 0.34, 0.95) if drone_assign_has_target else Color(0.84, 0.92, 0.56, 0.65)
	var pulse: float = 0.5 + 0.5 * sin(_time * 10.0)

	draw_circle(p, r, Color(col.r, col.g, col.b, 0.14 if drone_assign_has_target else 0.06))
	draw_arc(p, r, 0.0, TAU, 36, col, 2.0, true)
	var rot: float = _time * 2.2
	for i in range(4):
		var a: float = rot + float(i) * PI * 0.5
		draw_arc(p, r + 5.0 + pulse * 2.5, a - 0.28, a + 0.28, 6, col, 2.4, true)
	var lbl: String = "LOCK TARGET [LMB]" if drone_assign_has_target else "CLICK HOSTILE TO HUNT"
	draw_string(ThemeDB.fallback_font, p + Vector2(-72.0, -r - 14.0), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)
