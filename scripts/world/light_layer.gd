class_name LightLayer
extends Node2D

const MAX_TRANSIENT_HIGH: int = 96
const MAX_TRANSIENT_BALANCED: int = 48

var _radial_tex: ImageTexture
var _cone_tex: ImageTexture
var _transient_lights: Array[Dictionary] = []
var _frame_radials: Array[Dictionary] = []
var _time: float = 0.0

var _biome: String = "alpine"
var _is_dark: bool = false
var _is_festive: bool = false
var _base_pos: Vector2 = Vector2(1480.0, 480.0)
var _hq_integrity: float = 1.0
var _high_graphics: bool = true

var _active_enemies: Array[Enemy] = []
var _has_enemies_ref: bool = false
var _turrets_node: Node = null
var _projectiles_node: Node = null
var _fx: FxManager = null
var _redraw_accum: float = 0.0

static func is_dark_biome(biome: String) -> bool:
	return biome in ["christmas", "volcanic", "swamp", "cyberpunk", "moon", "europa", "alien"]

func _ready() -> void:
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = mat
	_generate_textures()

func _generate_textures() -> void:
	# 64x64 procedural smooth radial glow texture (guaranteed 0 alpha at perimeter — zero quad edges!)
	var r_bytes := PackedByteArray()
	r_bytes.resize(64 * 64 * 4)
	var bi := 0
	for y in range(64):
		var dy: float = (float(y) + 0.5) / 32.0 - 1.0
		for x in range(64):
			var dx: float = (float(x) + 0.5) / 32.0 - 1.0
			var dist: float = sqrt(dx * dx + dy * dy)
			var edge: float = clampf(1.0 - dist, 0.0, 1.0)
			var a: float = pow(edge, 2.2) * smoothstep(0.0, 0.14, edge)
			if x == 0 or x == 63 or y == 0 or y == 63:
				a = 0.0
			r_bytes[bi] = 255
			r_bytes[bi + 1] = 255
			r_bytes[bi + 2] = 255
			r_bytes[bi + 3] = clampi(int(round(a * 255.0)), 0, 255)
			bi += 4
	var r_img := Image.create_from_data(64, 64, false, Image.FORMAT_RGBA8, r_bytes)
	_radial_tex = ImageTexture.create_from_image(r_img)

	# 64x64 procedural forward light cone texture (origin at left-center, fanning right along +X)
	var c_bytes := PackedByteArray()
	c_bytes.resize(64 * 64 * 4)
	bi = 0
	for y in range(64):
		var v: float = ((float(y) + 0.5) / 64.0) * 2.0 - 1.0
		for x in range(64):
			var u: float = (float(x) + 0.5) / 64.0
			var half_w: float = lerpf(0.16, 0.90, u)
			var lat: float = clampf(1.0 - absf(v) / maxf(0.01, half_w), 0.0, 1.0)
			var lng: float = pow(clampf(1.0 - u, 0.0, 1.0), 1.15) * smoothstep(0.0, 0.08, u)
			var a: float = pow(lat, 1.35) * lng
			if x == 0 or x == 63 or y == 0 or y == 63:
				a = 0.0
			c_bytes[bi] = 255
			c_bytes[bi + 1] = 255
			c_bytes[bi + 2] = 255
			c_bytes[bi + 3] = clampi(int(round(a * 255.0)), 0, 255)
			bi += 4
	var c_img := Image.create_from_data(64, 64, false, Image.FORMAT_RGBA8, c_bytes)
	_cone_tex = ImageTexture.create_from_image(c_img)

func setup_references(active_enemies_ref: Array[Enemy], turrets_node: Node, projectiles_node: Node, fx_manager: FxManager) -> void:
	_active_enemies = active_enemies_ref
	_has_enemies_ref = true
	_turrets_node = turrets_node
	_projectiles_node = projectiles_node
	_fx = fx_manager

func set_sector(map_data: Dictionary) -> void:
	_biome = String(map_data.get("biome", "alpine"))
	_is_dark = is_dark_biome(_biome)
	_is_festive = bool(map_data.get("festive_mode", false))
	_base_pos = Vector2(map_data.get("base_pos", Vector2(1480.0, 480.0)))
	queue_redraw()

func set_hq_integrity(ratio: float) -> void:
	_hq_integrity = clampf(ratio, 0.0, 1.0)

func set_graphics_quality(is_high: bool) -> void:
	_high_graphics = is_high
	var cap: int = MAX_TRANSIENT_HIGH if _high_graphics else MAX_TRANSIENT_BALANCED
	if _transient_lights.size() > cap:
		_transient_lights = _transient_lights.slice(_transient_lights.size() - cap)
	queue_redraw()

func clear_all() -> void:
	_transient_lights.clear()
	_frame_radials.clear()
	queue_redraw()

func add_flash(pos: Vector2, radius: float, color: Color, life: float = 0.08, end_radius: float = -1.0) -> void:
	var cap: int = MAX_TRANSIENT_HIGH if _high_graphics else MAX_TRANSIENT_BALANCED
	if _transient_lights.size() >= cap:
		_transient_lights[0] = {
			"pos": pos,
			"r0": radius,
			"r1": radius if end_radius < 0.0 else end_radius,
			"color": color,
			"age": 0.0,
			"life": maxf(0.02, life),
		}
		return
	_transient_lights.append({
		"pos": pos,
		"r0": radius,
		"r1": radius if end_radius < 0.0 else end_radius,
		"color": color,
		"age": 0.0,
		"life": maxf(0.02, life),
	})

func add_explosion_flash(pos: Vector2, blast_r: float) -> void:
	# Stage 1: hot white-gold ignition flash
	add_flash(pos, blast_r * 1.15, Color(1.0, 0.94, 0.72, 0.62), 0.18, blast_r * 1.65)
	# Stage 2: expanding warm orange afterglow
	add_flash(pos, blast_r * 1.35, Color(1.0, 0.46, 0.12, 0.38), 0.42, blast_r * 2.60)

func add_cryo_flash(pos: Vector2, radius: float) -> void:
	add_flash(pos, radius * 0.95, Color(0.32, 0.85, 1.0, 0.42), 0.24, radius * 1.45)

func add_frame_radial(pos: Vector2, radius: float, color: Color) -> void:
	if _frame_radials.size() < 48:
		_frame_radials.append({"pos": pos, "r": radius, "color": color})

func _process(delta: float) -> void:
	_time += delta
	var i: int = _transient_lights.size() - 1
	while i >= 0:
		var l: Dictionary = _transient_lights[i]
		l["age"] = float(l["age"]) + delta
		if float(l["age"]) >= float(l["life"]):
			var last_i: int = _transient_lights.size() - 1
			if i != last_i:
				_transient_lights[i] = _transient_lights[last_i]
			_transient_lights.pop_back()
		i -= 1

	var has_dynamic: bool = _is_dark or (_hq_integrity < 0.40) or (not _transient_lights.is_empty()) or (not _frame_radials.is_empty())
	if not has_dynamic and _fx != null:
		has_dynamic = _fx.has_active_beams_or_jets()
	if not has_dynamic and _projectiles_node != null and _projectiles_node.get_child_count() > 0:
		has_dynamic = true

	if has_dynamic:
		if not _high_graphics:
			_redraw_accum += delta
			if _redraw_accum < 0.033 and _transient_lights.is_empty():
				return
			_redraw_accum = 0.0
		queue_redraw()

func _draw_radial(pos: Vector2, radius: float, col: Color) -> void:
	if radius <= 0.5 or col.a <= 0.005 or _radial_tex == null:
		return
	var rect := Rect2(pos.x - radius, pos.y - radius, radius * 2.0, radius * 2.0)
	draw_texture_rect(_radial_tex, rect, false, col)

func _draw_cone(origin: Vector2, angle: float, length: float, half_w: float, col: Color) -> void:
	if length <= 1.0 or col.a <= 0.005 or _cone_tex == null:
		return
	draw_set_transform(origin, angle)
	draw_texture_rect(_cone_tex, Rect2(0.0, -half_w, length, half_w * 2.0), false, col)

func _draw() -> void:
	if _radial_tex == null:
		return

	# === BATCH 1: All _radial_tex lights (single GPU draw call!) ===
	# 1. Transient muzzle flashes, explosions, cryo/shield breaks
	for l in _transient_lights:
		var u: float = clampf(float(l["age"]) / float(l["life"]), 0.0, 1.0)
		var r: float = lerpf(float(l["r0"]), float(l["r1"]), 1.0 - pow(1.0 - u, 1.8))
		var c: Color = l["color"]
		c.a *= (1.0 - u) * (1.0 - u * 0.35)
		_draw_radial(Vector2(l["pos"]), r, c)

	# 2. Per-frame dynamic radials (volcanic embers, etc.)
	for fr in _frame_radials:
		_draw_radial(Vector2(fr["pos"]), float(fr["r"]), fr["color"])
	_frame_radials.clear()

	# 3. Active HIMARS FireZones & Rocket Thrusters
	if _projectiles_node != null:
		for child in _projectiles_node.get_children():
			if not is_instance_valid(child):
				continue
			if child is FireZone:
				var fz: FireZone = child
				var life_frac: float = clampf(1.0 - (fz._age / maxf(0.1, fz.duration)), 0.0, 1.0)
				var fade: float = clampf(life_frac * 3.0, 0.0, 1.0) * minf(1.0, fz._age * 8.0)
				var flick: float = 0.86 + 0.14 * sin(_time * 14.0 + fz._phase)
				_draw_radial(fz.position, fz.radius * 1.65 * flick, Color(1.0, 0.40, 0.08, 0.26 * fade))
			elif child is Projectile:
				var pr: Projectile = child
				if pr.turret_type == TurretData.TurretType.MISSILE or pr.turret_type == TurretData.TurretType.MLRS:
					var back := Vector2.from_angle(pr.rotation) * 9.0
					_draw_radial(pr.position - back, 22.0, Color(1.0, 0.64, 0.18, 0.34))

	# 4. Active Dragonfire HEL Lasers & Strike Jet Afterburners
	if _fx != null:
		for b in _fx.get_active_beams():
			var from_p: Vector2 = b["from"]
			var to_p: Vector2 = b["to"]
			var ramp: float = float(b["ramp"])
			var col: Color = b["color"]
			var pulse: float = 0.88 + 0.12 * sin(_time * 36.0)
			# Muzzle & lock-point hot glow pools
			_draw_radial(from_p, 34.0 * pulse, Color(col.r, col.g, col.b, 0.36))
			_draw_radial(to_p, 56.0 * (0.7 + 0.5 * ramp) * pulse, Color(col.r, col.g, col.b, 0.44 + ramp * 0.18))
			# Stretched additive glow quad along the beam axis
			var delta_v := to_p - from_p
			var blen := delta_v.length()
			if blen > 4.0:
				var mid := (from_p + to_p) * 0.5
				var bw: float = lerpf(16.0, 28.0, ramp)
				draw_set_transform(mid, delta_v.angle())
				draw_texture_rect(_radial_tex, Rect2(-blen * 0.56, -bw, blen * 1.12, bw * 2.0), false, Color(col.r, col.g, col.b, 0.30 + ramp * 0.16))
				draw_set_transform(Vector2.ZERO, 0.0)

		for j in _fx.get_active_jets():
			var jp: Vector2 = j["pos"]
			var jdir: Vector2 = j["dir"]
			_draw_radial(jp - jdir * 30.0, 42.0, Color(1.0, 0.58, 0.18, 0.48))

	# 5. Night / Twilight Turret Pad Status Beacons
	if _is_dark and _turrets_node != null:
		for child in _turrets_node.get_children():
			if child is Turret and is_instance_valid(child):
				var t: Turret = child
				var acc: Color = t.config.get("accent", Color(0.95, 0.72, 0.25))
				_draw_radial(t.position, 22.0, Color(acc.r, acc.g, acc.b, 0.13))

	# 6. Command HQ Critical Siege Emergency Red Strobe Pulse
	if _hq_integrity < 0.40:
		var strobe: float = maxf(0.0, sin(_time * 9.5))
		if strobe > 0.05:
			_draw_radial(_base_pos + Vector2(-8.0, 0.0), 96.0, Color(1.0, 0.16, 0.12, 0.28 * strobe))

	# === BATCH 2: All _cone_tex directional beams (dark/twilight biomes only!) ===
	if _is_dark and _cone_tex != null:
		# A. Ground vehicle headlights
		if _has_enemies_ref:
			var hl_cap: int = 40 if _high_graphics else 20
			var drawn_hl: int = 0
			for e in _active_enemies:
				if drawn_hl >= hl_cap:
					break
				if not is_instance_valid(e) or not e.alive or e.is_air:
					continue
				var sc: float = float(e.config.get("scale", 1.0))
				var fwd := Vector2.from_angle(e.heading)
				var nose: Vector2 = e.position + fwd * (e.hit_radius * 0.65)
				var hl_col: Color
				if _is_festive:
					hl_col = Color(1.0, 0.88, 0.50, 0.30)
				elif e.enemy_type == EnemyData.EnemyType.APS_TANK:
					hl_col = Color(0.54, 0.92, 1.0, 0.30)
				else:
					hl_col = Color(1.0, 0.95, 0.78, 0.28)
				_draw_cone(nose, e.heading, 64.0 * sc, 24.0 * sc, hl_col)
				drawn_hl += 1

		# B. Command HQ Counter-Sweeping Perimeter Searchlights
		var sl_col := Color(1.0, 0.88, 0.52, 0.24) if _is_festive else Color(0.86, 0.94, 1.0, 0.24)
		var ang_a: float = PI + sin(_time * 0.62) * 0.85
		var ang_b: float = PI - sin(_time * 0.48 + 1.2) * 0.92
		_draw_cone(_base_pos + Vector2(-36.0, -44.0), ang_a, 185.0, 44.0, sl_col)
		_draw_cone(_base_pos + Vector2(-36.0, 44.0), ang_b, 185.0, 44.0, sl_col)

		draw_set_transform(Vector2.ZERO, 0.0)
