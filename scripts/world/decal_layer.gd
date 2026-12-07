class_name DecalLayer
extends Node2D

const MAX_DECALS: int = 160
const MAX_DECALS_MOBILE: int = 72
const MAX_TREADS: int = 90

var _decals: Array[Dictionary] = []
var _treads: Array[Dictionary] = []
var _tread_cursor: int = 0
var _max_decals: int = MAX_DECALS
var _high_graphics: bool = true
var _biome: String = "alpine"
var _is_snow_biome: bool = false
var _redraw_accum: float = 0.0
var _time: float = 0.0

func _ready() -> void:
	var is_mob := OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web")
	set_graphics_quality(not is_mob)

func set_graphics_quality(is_high: bool) -> void:
	_high_graphics = is_high
	_max_decals = MAX_DECALS if _high_graphics else MAX_DECALS_MOBILE
	if _decals.size() > _max_decals:
		_decals = _decals.slice(_decals.size() - _max_decals)
	queue_redraw()

func set_biome(biome: String) -> void:
	_biome = biome
	_is_snow_biome = (biome == "tundra" or biome == "christmas" or biome == "europa")
	queue_redraw()

func clear_all() -> void:
	_decals.clear()
	_treads.clear()
	_tread_cursor = 0
	queue_redraw()

func add_tread(pos: Vector2, angle: float, track_half_w: float = 10.5) -> void:
	var entry := {
		"pos": pos,
		"angle": angle,
		"half_w": track_half_w,
		"age": 0.0,
		"max_age": 16.0 if _high_graphics else 8.0,
	}
	if _treads.size() < MAX_TREADS:
		_treads.append(entry)
	else:
		_treads[_tread_cursor] = entry
		_tread_cursor = (_tread_cursor + 1) % MAX_TREADS
	queue_redraw()

func add_crater(pos: Vector2, radius: float) -> void:
	_push_decal({
		"kind": "crater",
		"pos": pos,
		"radius": radius,
		"angle": randf_range(0.0, TAU),
		"age": 0.0,
		"max_age": 95.0,
	})

func add_scorch(pos: Vector2, radius: float) -> void:
	_push_decal({
		"kind": "scorch",
		"pos": pos,
		"radius": radius,
		"angle": randf_range(0.0, TAU),
		"age": 0.0,
		"max_age": 70.0,
	})

func add_wreck(pos: Vector2, angle: float, scale_factor: float) -> void:
	_push_decal({
		"kind": "wreck",
		"pos": pos,
		"radius": 14.0 * scale_factor,
		"angle": angle,
		"age": 0.0,
		"max_age": 48.0,
	})

func add_gift_box(pos: Vector2, angle: float, scale_factor: float) -> void:
	var palette: Array[Color] = [
		Color(0.88, 0.16, 0.20),
		Color(0.14, 0.64, 0.28),
		Color(0.18, 0.44, 0.86),
		Color(0.76, 0.22, 0.72),
		Color(0.92, 0.66, 0.14),
	]
	_push_decal({
		"kind": "gift",
		"pos": pos,
		"radius": 10.5 * clampf(scale_factor, 0.9, 1.45),
		"angle": angle,
		"color": palette[randi() % palette.size()],
		"age": 0.0,
		"max_age": 42.0,
	})

func add_frost(pos: Vector2, radius: float) -> void:
	_push_decal({
		"kind": "frost",
		"pos": pos,
		"radius": radius,
		"angle": randf_range(0.0, TAU),
		"age": 0.0,
		"max_age": 6.5,
	})

func _push_decal(d: Dictionary) -> void:
	# Avoid stacking dozens of identical dark blast marks on the exact same pixel
	var pos: Vector2 = d["pos"]
	var kind: String = String(d["kind"])
	if kind != "frost":
		for existing in _decals:
			if String(existing["kind"]) == kind and Vector2(existing["pos"]).distance_squared_to(pos) < 100.0:
				existing["age"] = 0.0
				queue_redraw()
				return
	_decals.append(d)
	if _decals.size() > _max_decals:
		_decals.remove_at(0)
	queue_redraw()

func _process(delta: float) -> void:
	_time += delta
	if _decals.is_empty() and _treads.is_empty():
		return
	_redraw_accum += delta
	if _redraw_accum < 0.125:
		return
	var step: float = _redraw_accum
	_redraw_accum = 0.0
	var dirty := false

	for i in range(_treads.size() - 1, -1, -1):
		var tr: Dictionary = _treads[i]
		var age: float = float(tr["age"]) + step
		var max_age: float = float(tr["max_age"])
		tr["age"] = age
		if age >= max_age:
			_treads.remove_at(i)
			if _tread_cursor >= _treads.size():
				_tread_cursor = 0
			dirty = true
		elif age > max_age - 4.0:
			dirty = true

	for i in range(_decals.size() - 1, -1, -1):
		var d := _decals[i]
		d["age"] = float(d["age"]) + step
		var age: float = d["age"]
		var max_age: float = d["max_age"]
		var kind: String = String(d["kind"])
		if age >= max_age:
			_decals.remove_at(i)
			dirty = true
		elif age > max_age - 8.0 or kind == "frost" or (kind == "wreck" and age < 7.2):
			dirty = true

	if dirty:
		queue_redraw()

func _draw() -> void:
	var use_aa: bool = _high_graphics

	# 1. Separate ring-buffered heavy tank tread marks (drawn beneath craters/wrecks)
	for tr in _treads:
		var pos: Vector2 = tr["pos"]
		var ang: float = float(tr["angle"])
		var hw: float = float(tr["half_w"])
		var age: float = float(tr["age"])
		var max_age: float = float(tr["max_age"])
		var fade: float = clampf((max_age - age) / minf(4.0, max_age * 0.5), 0.0, 1.0)
		var dir := Vector2.from_angle(ang)
		var perp := Vector2(-dir.y, dir.x)
		var tc := Color(0.35, 0.46, 0.58, 0.24 * fade) if _is_snow_biome else Color(0.06, 0.05, 0.04, 0.22 * fade)
		for side: float in [-1.0, 1.0]:
			var c: Vector2 = pos + perp * (side * hw)
			draw_line(c - dir * 4.2, c + dir * 4.2, tc, 2.2, false)

	# 2. Combat scars, jagged craters, multi-part wrecks, frost & festive boxes
	for d in _decals:
		var pos: Vector2 = d["pos"]
		var r: float = d["radius"]
		var age: float = d["age"]
		var max_age: float = d["max_age"]
		var fade := clampf((max_age - age) / minf(8.0, max_age * 0.45), 0.0, 1.0)
		var kind: String = d["kind"]

		if kind == "crater":
			var seed_ang: float = float(d["angle"])
			# Deterministic jagged radial blast/ejecta scorch rays
			var ray_count: int = 6 if _high_graphics else 4
			for ri in range(ray_count):
				var ra: float = seed_ang + float(ri) * (TAU / float(ray_count)) + sin(seed_ang * 3.1 + float(ri) * 2.3) * 0.26
				var rlen: float = r * (1.28 + 0.36 * absf(cos(seed_ang * 2.0 + float(ri) * 1.7)))
				var rdir := Vector2.from_angle(ra)
				draw_line(pos + rdir * (r * 0.42), pos + rdir * rlen, Color(0.05, 0.04, 0.03, 0.32 * fade), maxf(1.4, r * 0.14), use_aa)
			draw_circle(pos, r * 1.12, Color(0.05, 0.04, 0.03, 0.34 * fade))
			draw_circle(pos, r * 0.72, Color(0.11, 0.09, 0.07, 0.54 * fade))
			draw_circle(pos + Vector2(1.5, 1.5), r * 0.42, Color(0.04, 0.04, 0.03, 0.64 * fade))
			draw_arc(pos, r * 0.78, 0.0, TAU, 18 if _high_graphics else 12, Color(0.28, 0.24, 0.19, 0.30 * fade), 1.5, use_aa)
			# Displaced sunlit rim highlight on top-left sunward lip
			draw_arc(pos, r * 0.80, PI * 0.85, PI * 1.65, 10, Color(0.56, 0.50, 0.40, 0.42 * fade), 1.8, use_aa)
		elif kind == "scorch":
			draw_circle(pos, r, Color(0.06, 0.05, 0.04, 0.32 * fade))
			draw_circle(pos, r * 0.52, Color(0.03, 0.03, 0.02, 0.45 * fade))
		elif kind == "frost":
			draw_circle(pos, r, Color(0.52, 0.86, 0.98, 0.18 * fade))
			draw_arc(pos, r * 0.75, 0.0, TAU, 18, Color(0.75, 0.94, 1.0, 0.28 * fade), 1.4, use_aa)
		elif kind == "wreck":
			var ang: float = d["angle"]
			var dir := Vector2.from_angle(ang)
			var perp := Vector2(-dir.y, dir.x)
			# Dark oil & soot blast stain underneath
			draw_circle(pos, r * 1.24, Color(0.04, 0.035, 0.03, 0.48 * fade))
			draw_circle(pos + Vector2(2.0, 2.4), r * 0.88, Color(0.02, 0.02, 0.02, 0.36 * fade))
			# Scorched irregular charred hull polygon
			var hl: float = r * 0.86
			var hw: float = r * 0.52
			var hull := PackedVector2Array([
				pos + dir * hl + perp * (hw * 0.78),
				pos + dir * (hl * 0.90) - perp * hw,
				pos - dir * (hl * 0.82) - perp * (hw * 0.86),
				pos - dir * hl + perp * (hw * 0.92),
				pos + dir * (hl * 0.18) + perp * (hw * 1.05),
			])
			draw_colored_polygon(hull, Color(0.13, 0.12, 0.11, 0.82 * fade))
			draw_line(pos - dir * (hl * 0.6), pos + dir * (hl * 0.5), Color(0.24, 0.22, 0.20, 0.55 * fade), 1.5, use_aa)
			# Displaced knocked-off turret / wheel assembly resting nearby at skewed angle
			var t_ang: float = ang + 0.9
			var t_dir := Vector2.from_angle(t_ang)
			var t_perp := Vector2(-t_dir.y, t_dir.x)
			var t_off: Vector2 = pos + perp * (r * 0.48) - dir * (r * 0.18)
			var t_sz: float = r * 0.34
			var tur_poly := PackedVector2Array([
				t_off + t_dir * t_sz + t_perp * (t_sz * 0.82),
				t_off + t_dir * t_sz - t_perp * (t_sz * 0.82),
				t_off - t_dir * t_sz - t_perp * (t_sz * 0.82),
				t_off - t_dir * t_sz + t_perp * (t_sz * 0.82),
			])
			draw_colored_polygon(tur_poly, Color(0.17, 0.16, 0.15, 0.84 * fade))
			draw_line(t_off, t_off + t_dir * (r * 0.72), Color(0.10, 0.10, 0.09, 0.80 * fade), maxf(1.8, r * 0.14), use_aa)
			# Flickering orange-gold ember core for the first 7 seconds
			if age < 7.0:
				var flick: float = 0.65 + 0.35 * sin(_time * 16.0 + ang * 4.0)
				var ember: float = (1.0 - age / 7.0) * 0.90 * flick
				draw_circle(pos + dir * 2.0, r * 0.30, Color(1.0, 0.38, 0.08, ember))
				draw_circle(pos + dir * 2.0, r * 0.14, Color(1.0, 0.86, 0.36, ember * 0.92))
		elif kind == "gift":
			var ang: float = float(d["angle"])
			var box_col: Color = d["color"]
			box_col.a = 0.95 * fade
			var rib_col := Color(0.98, 0.86, 0.30, 0.95 * fade)
			var dir := Vector2.from_angle(ang)
			var perp := Vector2(-dir.y, dir.x)
			var half_s: float = r * 0.62
			var sh_off := Vector2(2.4, 2.8)
			var sh_poly := PackedVector2Array([
				pos + sh_off + dir * half_s + perp * half_s,
				pos + sh_off + dir * half_s - perp * half_s,
				pos + sh_off - dir * half_s - perp * half_s,
				pos + sh_off - dir * half_s + perp * half_s,
			])
			var poly := PackedVector2Array([
				pos + dir * half_s + perp * half_s,
				pos + dir * half_s - perp * half_s,
				pos - dir * half_s - perp * half_s,
				pos - dir * half_s + perp * half_s,
			])
			draw_colored_polygon(sh_poly, Color(0.06, 0.12, 0.24, 0.32 * fade))
			draw_colored_polygon(poly, box_col)
			draw_line(pos - dir * half_s, pos + dir * half_s, rib_col, 2.4, use_aa)
			draw_line(pos - perp * half_s, pos + perp * half_s, rib_col, 2.4, use_aa)
			draw_circle(pos, 2.5, rib_col)
