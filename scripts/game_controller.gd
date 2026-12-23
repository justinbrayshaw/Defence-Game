class_name GameController
extends Node2D

const AIRSTRIKE_COOLDOWN: float = 36.0
const AIRSTRIKE_RADIUS: float = 120.0
const INTER_WAVE_TIME: float = 14.0
const HUD_TOP_SAFE: float = 58.0
const HUD_BOTTOM_SAFE: float = 104.0
const TOUCH_TAP_SLOP: float = 14.0
const TOUCH_PAD_RADIUS: float = 42.0
const TOUCH_ENEMY_RADIUS: float = 64.0
const SHOCKWAVE_SHADER: Shader = preload("res://shaders/shockwave_overlay.gdshader")
const VIGNETTE_SHADER: Shader = preload("res://shaders/tactical_vignette.gdshader")

var map_data: Dictionary = {}
var waves: Array[Dictionary] = []
var difficulty: WaveData.Difficulty = WaveData.Difficulty.NORMAL
var diff_cfg: Dictionary = {}
var active_directives: Array[String] = []
var _banned_turrets: Array[TurretData.TurretType] = []

# Economy & state
var game_started: bool = false
var game_over: bool = false
var paused: bool = false
var pause_menu_open: bool = false
var game_speed: float = 1.0
var cash: int = 280
var lives: int = 20
var max_lives: int = 20
var total_kills: int = 0
var damage_by_source: Dictionary = {}
var _play_time_accum: float = 0.0
var _callout_cd: float = 18.0
var _leak_taunt_cd: float = 0.0

# Wave state
var current_wave_index: int = -1 # -1 before Wave 1
var active_spawners: Array[Dictionary] = []
var inter_wave_timer: float = 0.0
var waiting_for_next_wave: bool = false
var _unclaimed_wave_bonuses: Array[int] = []

# Placement / selection / ability state
var placing_type: Variant = null # TurretData.TurretType or null
var selected_turret: Turret = null
var airstrike_cd: float = 0.0
var airstrike_aiming: bool = false
var drone_assign_aiming: bool = false
var pending_bombs: Array[Dictionary] = []

# Camera & input state
var _cam_target_pos: Vector2 = Vector2(800, 480)
var _cam_target_zoom: float = 0.82
var _shake_strength: float = 0.0
var _panning: bool = false
var _pan_dragged: bool = false
var _last_mouse_screen: Vector2 = Vector2.ZERO
var _secret_code_buf: String = ""

# Touch & mobile lifecycle state
var _is_touch_mode: bool = false
var _touch_points: Dictionary = {} # touch_index -> Vector2 screen pos
var _touch_start_pos: Vector2 = Vector2.ZERO
var _touch_dragged: bool = false
var _touch_had_multi: bool = false
var _pinch_last_dist: float = 0.0
var _pinch_last_mid: Vector2 = Vector2.ZERO
var _preview_pad_index: int = -1
var _airstrike_preview_active: bool = false
var _airstrike_preview_pos: Vector2 = Vector2.ZERO
var _bg_audio_suspended: bool = false
var _hud_refresh_accum: float = 0.0
var _medals_check_dirty: bool = false
var _medals_check_accum: float = 0.0
var _use_enemy_sprite_cache: bool = false
var _pending_preview_map_id: String = ""
var _preview_debounce_timer: float = 0.0
var _active_enemies: Array[Enemy] = []
var _wave_bonus_check_accum: float = 0.0

# Scene nodes
var _camera: Camera2D
var _terrain: TerrainLayer
var _enemy_sprite_cache: EnemySpriteCache
var _turret_sprite_cache: TurretSpriteCache
var _sim_world: Node2D
var _decals: DecalLayer
var _turrets_node: Node2D
var _enemies_node: Node2D
var _projectiles_node: Node2D
var _light_layer: LightLayer
var _fx: FxManager
var _shockwave_layer: CanvasLayer
var _shockwave_rect: ColorRect
var _shockwave_mat: ShaderMaterial
var _active_shockwaves: Array[Dictionary] = []
var _vignette_layer: CanvasLayer
var _vignette_rect: ColorRect
var _vignette_mat: ShaderMaterial
var _high_graphics: bool = true
var _sfx: SfxManager
var _voice: VoiceManager
var _music: MusicManager
var _save: SaveManager
var _hud: GameHud

func _ready() -> void:
	map_data = MapData.get_iron_valley()
	waves = WaveData.get_waves_for_map(String(map_data["id"]))
	diff_cfg = WaveData.get_difficulty_config(difficulty)
	_save = SaveManager.new()

	_build_scene_tree()
	_connect_hud()
	_is_touch_mode = _detect_initial_touch_mode()
	_hud.set_touch_mode(_is_touch_mode)
	get_tree().set_quit_on_go_back(false)
	if OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios"):
		DisplayServer.screen_set_keep_on(true)
		# Cap high-DPI 2560x1600+ mobile tablets to crisp 1280x800 viewport framebuffer (4x fewer GPU pixels/frame!)
		var scr := DisplayServer.screen_get_size()
		if maxi(scr.x, scr.y) > 1600:
			get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	elif OS.has_feature("web") and _is_touch_mode:
		# Cap high-DPI Retina iPads (e.g. 2732x2048 iPad Pro) to ~1280px logical framebuffer on WebGL2
		var win := DisplayServer.window_get_size()
		if maxi(win.x, win.y) > 1600:
			get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	_apply_saved_audio_settings()
	_apply_saved_graphics_settings()
	_sync_sector_visual_layers()
	_hud.set_sector_records(_save.get_all_sector_records())
	_hud.set_medals_data(_save.get_unlocked_medals(), _save.get_stats(), _save.get_all_sector_records())
	_hud.set_general_avatar(_save.get_general_avatar())
	get_viewport().size_changed.connect(_on_viewport_resized)
	_reset_camera()
	_hud.show_menu()
	_music.set_mode(MusicManager.Mode.MENU)
	_refresh_hud()

func _detect_initial_touch_mode() -> bool:
	if OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios"):
		return true
	# iPadOS Safari spoofs macOS desktop User-Agent; check CSS coarse pointer (iPad/iPhone = true, Mac/desktop = false)
	if OS.has_feature("web"):
		var coarse: Variant = JavaScriptBridge.eval("(window.matchMedia && window.matchMedia('(pointer: coarse)').matches) ? 1 : 0")
		if coarse != null and int(coarse) == 1:
			return true
		if coarse == null and DisplayServer.is_touchscreen_available():
			return true
	return false

func _set_touch_mode(enabled: bool) -> void:
	if _is_touch_mode == enabled:
		return
	_is_touch_mode = enabled
	_preview_pad_index = -1
	_airstrike_preview_active = false
	if _hud != null:
		_hud.set_touch_mode(enabled)
	_clamp_camera_target()
	_refresh_hud()

func _rebake_gpu_caches() -> void:
	if _terrain != null and is_instance_valid(_terrain):
		_terrain.rebake_terrain()
	if _enemy_sprite_cache != null and is_instance_valid(_enemy_sprite_cache):
		_enemy_sprite_cache.rebake_all()
	if _turret_sprite_cache != null and is_instance_valid(_turret_sprite_cache):
		_turret_sprite_cache.rebake_all()

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_touch_points.clear()
			_panning = false
			_flush_play_time()
			if game_started and not game_over and not pause_menu_open:
				_open_pause_menu()
			if not _bg_audio_suspended:
				_bg_audio_suspended = true
				AudioServer.set_bus_mute(0, true)
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_touch_points.clear()
			_panning = false
			_flush_play_time()
			var web_hidden: bool = false
			if OS.has_feature("web"):
				var hid: Variant = JavaScriptBridge.eval("document.hidden ? 1 : 0")
				web_hidden = (hid != null and int(hid) == 1)
			if (OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or web_hidden) and game_started and not game_over and not pause_menu_open:
				_open_pause_menu()
			if web_hidden and not _bg_audio_suspended:
				_bg_audio_suspended = true
				AudioServer.set_bus_mute(0, true)
		NOTIFICATION_APPLICATION_FOCUS_IN:
			if OS.has_feature("web"):
				if _bg_audio_suspended:
					_bg_audio_suspended = false
					AudioServer.set_bus_mute(0, false)
					_apply_saved_audio_settings()
				var restored: Variant = JavaScriptBridge.eval("window._sawpContextRestored ? (window._sawpContextRestored = false, 1) : 0")
				if restored != null and int(restored) == 1:
					_rebake_gpu_caches()
		NOTIFICATION_APPLICATION_RESUMED:
			if _bg_audio_suspended:
				_bg_audio_suspended = false
				AudioServer.set_bus_mute(0, false)
				_apply_saved_audio_settings()
			_rebake_gpu_caches()
		NOTIFICATION_WM_GO_BACK_REQUEST:
			_handle_back_action()

func _handle_back_action() -> void:
	if not game_started:
		if _hud.is_medals_hall_visible():
			_hud.hide_medals_hall()
		elif _hud.is_directives_overlay_visible():
			_hud.hide_directives_overlay()
		elif _hud.is_about_overlay_visible():
			_hud.hide_about_overlay()
		elif _hud.is_audio_overlay_visible():
			_hud.hide_audio_overlay()
		return
	if game_over:
		_on_restart_requested()
		return
	if pause_menu_open:
		if _hud.is_medals_hall_visible():
			_hud.hide_medals_hall()
		else:
			_close_pause_menu()
		return
	if _has_active_mode():
		_cancel_modes()
	else:
		_open_pause_menu()

func _on_viewport_resized() -> void:
	if _camera == null or map_data.is_empty():
		return
	var fit := _get_fit_zoom()
	if not game_started or _cam_target_zoom < fit:
		_cam_target_zoom = fit
	_clamp_camera_target()

func _build_scene_tree() -> void:
	_camera = Camera2D.new()
	_camera.position = Vector2(float(map_data["width"]) * 0.5, float(map_data["height"]) * 0.5)
	_camera.zoom = Vector2(_cam_target_zoom, _cam_target_zoom)
	_camera.position_smoothing_enabled = false
	add_child(_camera)
	_camera.make_current()

	_terrain = TerrainLayer.new()
	_terrain.z_index = 0
	add_child(_terrain)
	_terrain.setup(map_data)

	_use_enemy_sprite_cache = OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web")
	if _use_enemy_sprite_cache:
		_enemy_sprite_cache = EnemySpriteCache.new()
		add_child(_enemy_sprite_cache)
		_turret_sprite_cache = TurretSpriteCache.new()
		add_child(_turret_sprite_cache)

	_sim_world = Node2D.new()
	add_child(_sim_world)

	_decals = DecalLayer.new()
	_decals.z_index = 5
	_sim_world.add_child(_decals)

	_enemies_node = Node2D.new()
	_enemies_node.z_index = 15
	_sim_world.add_child(_enemies_node)

	_turrets_node = Node2D.new()
	_turrets_node.z_index = 20
	_sim_world.add_child(_turrets_node)

	_projectiles_node = Node2D.new()
	_projectiles_node.z_index = 40
	_sim_world.add_child(_projectiles_node)

	_fx = FxManager.new()
	_fx.z_index = 50
	_fx.airstrike_radius = AIRSTRIKE_RADIUS
	_sim_world.add_child(_fx)

	_light_layer = LightLayer.new()
	_light_layer.z_index = 48
	_sim_world.add_child(_light_layer)
	_light_layer.setup_references(_active_enemies, _turrets_node, _projectiles_node, _fx)
	_fx.set_light_layer(_light_layer)
	_fx.set_shockwave_callback(Callable(self, "spawn_shockwave"))
	_terrain.set_fx_ref(_fx)

	# Pass 2: Screen-space blast shockwave layer (layer 1, strictly below Vignette & GameHud; visible=false when idle!)
	_shockwave_layer = CanvasLayer.new()
	_shockwave_layer.layer = 1
	add_child(_shockwave_layer)
	_shockwave_rect = ColorRect.new()
	_shockwave_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shockwave_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shockwave_rect.visible = false
	if SHOCKWAVE_SHADER != null:
		_shockwave_mat = ShaderMaterial.new()
		_shockwave_mat.shader = SHOCKWAVE_SHADER
		_shockwave_rect.material = _shockwave_mat
	_shockwave_layer.add_child(_shockwave_rect)

	# Pass 5: Subtle biome-tinted tactical vignette (layer 2, below GameHud at layer 10; zero screen-texture read!)
	_vignette_layer = CanvasLayer.new()
	_vignette_layer.layer = 2
	add_child(_vignette_layer)
	_vignette_rect = ColorRect.new()
	_vignette_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if VIGNETTE_SHADER != null:
		_vignette_mat = ShaderMaterial.new()
		_vignette_mat.shader = VIGNETTE_SHADER
		_vignette_rect.material = _vignette_mat
	_vignette_layer.add_child(_vignette_rect)

	_sfx = SfxManager.new()
	add_child(_sfx)

	_voice = VoiceManager.new()
	add_child(_voice)

	_music = MusicManager.new()
	add_child(_music)

	_hud = GameHud.new()
	add_child(_hud)

func _connect_hud() -> void:
	_hud.start_game_requested.connect(_on_start_game)
	_hud.sector_selected.connect(_on_sector_selected)
	_hud.next_sector_requested.connect(_on_next_sector_requested)
	_hud.secret_sector_requested.connect(_on_secret_sector_requested)
	_hud.turret_card_selected.connect(_on_turret_card_selected)
	_hud.airstrike_requested.connect(_on_airstrike_requested)
	_hud.next_wave_requested.connect(_on_next_wave_requested)
	_hud.speed_changed.connect(_on_speed_changed)
	_hud.pause_toggled.connect(_on_pause_toggled)
	_hud.pause_menu_requested.connect(_on_pause_menu_requested)
	_hud.pause_menu_resumed.connect(_on_pause_menu_resumed)
	_hud.mute_toggled.connect(_on_mute_toggled)
	_hud.audio_settings_changed.connect(_on_audio_settings_changed)
	_hud.graphics_quality_changed.connect(_on_graphics_quality_changed)
	_hud.avatar_style_changed.connect(_on_avatar_style_changed)
	_hud.reset_save_requested.connect(_on_reset_save_requested)
	_hud.dossier_export_requested.connect(_on_dossier_export_requested)
	_hud.dossier_import_requested.connect(_on_dossier_import_requested)
	_hud.restart_requested.connect(_on_restart_requested)
	_hud.replay_sector_requested.connect(_on_replay_sector_requested)
	_hud.upgrade_requested.connect(_on_upgrade_selected)
	_hud.target_mode_requested.connect(_on_cycle_target_mode)
	_hud.sell_requested.connect(_on_sell_selected)
	_hud.drone_hold_toggled.connect(_on_drone_hold_toggled)
	_hud.drone_assign_requested.connect(_on_drone_assign_requested)
	_hud.inspector_close_requested.connect(_on_inspector_close_requested)
	_hud.title_easter_egg_tapped.connect(_on_title_easter_egg_tapped)

func _get_hud_safe_margins() -> Dictionary:
	if _hud != null and is_instance_valid(_hud):
		return _hud.get_hud_safe_margins()
	return {"top": HUD_TOP_SAFE, "bottom": HUD_BOTTOM_SAFE, "left": 8.0, "right": 8.0}

func _get_playable_vertical_bounds() -> Vector2:
	var mh: float = float(map_data["height"])
	var min_y: float = mh
	var max_y: float = 0.0
	var pads: Array = map_data.get("pads", [])
	for p in pads:
		var py: float = (p as Vector2).y
		min_y = minf(min_y, py)
		max_y = maxf(max_y, py)
	if map_data.has("base_pos"):
		var by: float = (map_data["base_pos"] as Vector2).y
		min_y = minf(min_y, by)
		max_y = maxf(max_y, by)
	if min_y >= max_y:
		return Vector2(0.0, mh)
	# Include scaled pad/turret radius clearance (38 world px) so top & bottom rows sit clear of HUD bars
	return Vector2(maxf(0.0, min_y - 38.0), minf(mh, max_y + 38.0))

func _get_fit_zoom() -> float:
	var vp: Vector2 = get_viewport_rect().size
	var m := _get_hud_safe_margins()
	if _is_touch_mode:
		# Tablet framing: fill screen width unless a map's active pads/HQ span taller than the clear HUD window
		var touch_w: float = maxf(320.0, vp.x - float(m["left"]) - float(m["right"]))
		var fit_x: float = touch_w / float(map_data["width"])
		var usable_h: float = maxf(240.0, vp.y - float(m["top"]) - float(m["bottom"]))
		var bounds_y := _get_playable_vertical_bounds()
		var fit_playable_y: float = usable_h / maxf(240.0, bounds_y.y - bounds_y.x)
		return clampf(minf(fit_x, fit_playable_y), 0.55, 1.35)
	var usable_w: float = maxf(320.0, vp.x - float(m["left"]) - float(m["right"]) - 16.0)
	var usable_h: float = maxf(240.0, vp.y - float(m["top"]) - float(m["bottom"]))
	var fit_x: float = usable_w / float(map_data["width"])
	var fit_y: float = usable_h / float(map_data["height"])
	return clampf(minf(fit_x, fit_y), 0.45, 1.2)

func _reset_camera() -> void:
	_cam_target_zoom = _get_fit_zoom()
	var m := _get_hud_safe_margins()
	var mw: float = float(map_data["width"])
	var mh: float = float(map_data["height"])
	if _is_touch_mode:
		var vp: Vector2 = get_viewport_rect().size
		var bounds_y := _get_playable_vertical_bounds()
		var playable_mid_y: float = (bounds_y.x + bounds_y.y) * 0.5
		var clear_mid_screen_y: float = (float(m["top"]) + (vp.y - float(m["bottom"]))) * 0.5
		var offset_from_center: float = clear_mid_screen_y - vp.y * 0.5
		var cam_y: float = playable_mid_y - offset_from_center / _cam_target_zoom
		_cam_target_pos = Vector2(mw * 0.5, cam_y)
	else:
		var vertical_bias: float = (float(m["bottom"]) - float(m["top"])) * 0.5 / _cam_target_zoom
		_cam_target_pos = Vector2(mw * 0.5, mh * 0.5 + vertical_bias)
	_clamp_camera_target()
	_camera.position = _cam_target_pos
	_camera.zoom = Vector2(_cam_target_zoom, _cam_target_zoom)

func _clear_battlefield() -> void:
	_active_enemies.clear()
	for c in _enemies_node.get_children():
		c.queue_free()
	for c in _turrets_node.get_children():
		c.queue_free()
	for c in _projectiles_node.get_children():
		c.queue_free()
	_terrain.occupied_pads.clear()
	_decals.clear_all()
	_fx.clear_all()
	if _light_layer != null:
		_light_layer.clear_all()
	_active_shockwaves.clear()
	if _shockwave_rect != null:
		_shockwave_rect.visible = false
	active_spawners.clear()
	_unclaimed_wave_bonuses.clear()
	pending_bombs.clear()
	damage_by_source.clear()
	selected_turret = null
	placing_type = null
	airstrike_aiming = false
	drone_assign_aiming = false
	_preview_pad_index = -1
	_airstrike_preview_active = false
	_touch_points.clear()
	_terrain.placement_active = false
	_terrain.hovered_pad_index = -1
	_terrain.placement_confirm_hint = ""

func _load_sector(map_id: String) -> void:
	if String(map_data.get("id", "")) == map_id and _terrain != null:
		return
	map_data = MapData.get_map_by_id(map_id)
	waves = WaveData.get_waves_for_map(map_id)
	_terrain.setup(map_data)
	_sync_sector_visual_layers()
	_reset_camera()

func _on_sector_selected(map_id: String) -> void:
	_sfx.play("ui_click")
	_clear_battlefield()
	if _use_enemy_sprite_cache:
		# Update Briefing UI immediately (0 ms click latency) and debounce background terrain bake on mobile
		_pending_preview_map_id = map_id
		_preview_debounce_timer = 0.12
	else:
		_load_sector(map_id)
		_refresh_hud()

func _get_next_sector_id() -> String:
	var all_maps := MapData.get_all_maps()
	var cur_id: String = String(map_data["id"])
	for i in range(all_maps.size() - 1):
		if String(all_maps[i]["id"]) == cur_id:
			return String(all_maps[i + 1]["id"])
	return ""

func has_directive(id: String) -> bool:
	return active_directives.has(id)

func _get_airstrike_cooldown() -> float:
	return AIRSTRIKE_COOLDOWN * 0.80 if has_directive("bus_lane") else AIRSTRIKE_COOLDOWN

func _on_next_sector_requested() -> void:
	var next_id := _get_next_sector_id()
	if next_id == "":
		_on_restart_requested()
		return
	_hud.select_sector_external(next_id)
	_on_start_game(next_id, difficulty, active_directives, true)

func _is_festive_map() -> bool:
	return bool(map_data.get("festive_mode", false))

func _on_secret_sector_requested(map_id: String) -> void:
	_hud.hide_menu()
	_on_start_game(map_id, _hud.get_selected_difficulty(), _hud.get_selected_directives(), false)

func _on_start_game(map_id: String, selected_diff: WaveData.Difficulty, directives: Array[String] = [], allow_seasonal_intercept: bool = true) -> void:
	var target_map_id: String = map_id
	var intercepted_banner: String = ""

	# During active seasonal windows (e.g. Nov 20 – Jan 6 for Christmas), ~5% chance of
	# intercepting a secret seasonal distress signal instead of the chosen regular sector!
	if allow_seasonal_intercept and target_map_id != "north_pole":
		var season := SeasonalData.get_active_seasonal_event()
		if not season.is_empty() and randf() < SeasonalData.RANDOM_INTERCEPT_CHANCE:
			target_map_id = String(season["map_id"])
			intercepted_banner = String(season["banner"])

	_pending_preview_map_id = ""
	_preview_debounce_timer = 0.0
	_clear_battlefield()
	_load_sector(target_map_id)
	_reset_camera()
	difficulty = selected_diff
	diff_cfg = WaveData.get_difficulty_config(difficulty)
	active_directives = directives.duplicate()
	_banned_turrets = DirectiveData.get_banned_turrets(target_map_id) if has_directive("procurement") else ([] as Array[TurretData.TurretType])

	var base_start_cash: int = int(diff_cfg["start_cash"]) + int(map_data.get("cash_bonus", 0))
	cash = DirectiveData.compute_effective_start_cash(base_start_cash, active_directives)
	max_lives = 1 if has_directive("glass_hq") else int(diff_cfg["start_lives"])
	lives = max_lives
	total_kills = 0
	_callout_cd = randf_range(16.0, 26.0)
	_leak_taunt_cd = 0.0
	current_wave_index = -1
	inter_wave_timer = 0.0
	waiting_for_next_wave = true
	_unclaimed_wave_bonuses.clear()
	airstrike_cd = 0.0
	game_started = true
	game_over = false
	paused = false
	pause_menu_open = false
	game_speed = 1.0
	Engine.time_scale = 1.0
	_sim_world.process_mode = Node.PROCESS_MODE_INHERIT
	_fx.process_mode = Node.PROCESS_MODE_INHERIT
	if _light_layer != null:
		_light_layer.process_mode = Node.PROCESS_MODE_INHERIT
	_update_hq_integrity()
	_hud.hide_pause_menu()
	_voice.stop_all()
	_music.set_paused_duck(false)
	_music.set_mode(MusicManager.Mode.FESTIVE if _is_festive_map() else MusicManager.Mode.COMBAT)

	if _is_festive_map():
		_sfx.play("festive_chime", -1.0, 0.0, 0.0)
		var fallback_b: String = ("%s  •  TAP LAUNCH WAVE 1!" % String(map_data["name"])) if _is_touch_mode else ("%s  •  PRESS [N] TO START!" % String(map_data["name"]))
		var b_text: String = intercepted_banner if intercepted_banner != "" else fallback_b
		_hud.show_wave_banner(b_text)
	else:
		_sfx.play("wave_start", -2.0, 0.0)
		var start_b: String = ("%s  •  TAP LAUNCH WAVE 1" % String(map_data["name"])) if _is_touch_mode else ("%s  •  PRESS [N] TO LAUNCH WAVE 1" % String(map_data["name"]))
		_hud.show_wave_banner(start_b)
	_refresh_hud()

func _on_replay_sector_requested() -> void:
	_sfx.play("ui_click")
	_on_start_game(String(map_data["id"]), difficulty, active_directives, false)

func _on_restart_requested() -> void:
	_flush_play_time()
	_sfx.play("ui_click")
	_clear_battlefield()
	game_started = false
	game_over = false
	paused = false
	pause_menu_open = false
	game_speed = 1.0
	Engine.time_scale = 1.0
	_sim_world.process_mode = Node.PROCESS_MODE_INHERIT
	_fx.process_mode = Node.PROCESS_MODE_INHERIT
	if _light_layer != null:
		_light_layer.process_mode = Node.PROCESS_MODE_INHERIT
	_terrain.set_hq_integrity(1.0)
	if _light_layer != null:
		_light_layer.set_hq_integrity(1.0)
	_voice.stop_all()
	_music.set_paused_duck(false)
	_music.set_mode(MusicManager.Mode.MENU)
	_hud.set_sector_records(_save.get_all_sector_records())
	_hud.set_medals_data(_save.get_unlocked_medals(), _save.get_stats(), _save.get_all_sector_records())
	_hud.show_menu()
	_refresh_hud()

func _process(delta: float) -> void:
	var real_delta := delta / maxf(0.01, Engine.time_scale)
	_update_camera(real_delta)
	_update_hover_feedback()

	if not game_started:
		if _pending_preview_map_id != "":
			_preview_debounce_timer -= real_delta
			if _preview_debounce_timer <= 0.0:
				var next_preview := _pending_preview_map_id
				_pending_preview_map_id = ""
				_load_sector(next_preview)
				_refresh_hud()
		return
	if game_over or paused:
		return

	_update_shockwaves(delta)

	# Track real duty time for career medals (flushed every 5s)
	_play_time_accum += real_delta
	if _play_time_accum >= 5.0:
		_flush_play_time()

	# Ability cooldown
	if airstrike_cd > 0.0:
		airstrike_cd = maxf(0.0, airstrike_cd - delta)
	if _callout_cd > 0.0:
		_callout_cd = maxf(0.0, _callout_cd - real_delta)
	if _leak_taunt_cd > 0.0:
		_leak_taunt_cd = maxf(0.0, _leak_taunt_cd - real_delta)

	# Staggered Air Strike bombs
	_update_pending_bombs(delta)

	# Active wave spawners
	_update_spawners(delta)

	# Award wave-clear bonus per wave as soon as all units of that wave are cleared
	# (even if the player manually called the next wave early!)
	if not _unclaimed_wave_bonuses.is_empty():
		_wave_bonus_check_accum += real_delta
		if _active_enemies.is_empty() or _wave_bonus_check_accum >= 0.2:
			_wave_bonus_check_accum = 0.0
			_check_unclaimed_wave_bonuses()

	# Check wave completion & inter-wave auto-launch countdown
	# (auto-launch waits until all enemies are cleared; manual [N] early call is available once spawning finishes)
	var enemies_alive := _count_alive_enemies()
	var spawning_done := active_spawners.is_empty()

	if spawning_done and enemies_alive == 0 and current_wave_index >= 0:
		if current_wave_index == waves.size() - 1:
			_trigger_end_game(true)
			return
		if not waiting_for_next_wave:
			waiting_for_next_wave = true
			inter_wave_timer = INTER_WAVE_TIME
		else:
			inter_wave_timer -= delta
			if inter_wave_timer <= 0.0:
				_launch_next_wave(false)

	_hud_refresh_accum += real_delta
	if _hud_refresh_accum >= 0.125:
		_hud_refresh_accum = 0.0
		_refresh_hud()

	if _medals_check_dirty:
		_medals_check_accum += real_delta
		if _medals_check_accum >= 1.0:
			_medals_check_accum = 0.0
			_medals_check_dirty = false
			_check_medals()

func _update_camera(real_delta: float) -> void:
	var move := Vector2.ZERO
	if game_started and not game_over and not pause_menu_open:
		if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
			move.y -= 1.0
		if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
			move.y += 1.0
		if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
			move.x -= 1.0
		if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
			move.x += 1.0
	if move.length_squared() > 0.0:
		_cam_target_pos += move.normalized() * (560.0 / _cam_target_zoom) * real_delta

	_clamp_camera_target()

	var cam_lerp: float = minf(1.0, real_delta * 15.0)
	_camera.zoom = _camera.zoom.lerp(Vector2(_cam_target_zoom, _cam_target_zoom), cam_lerp)
	var shake_off := Vector2.ZERO
	if _shake_strength > 0.05:
		shake_off = Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * _shake_strength
		_shake_strength = lerpf(_shake_strength, 0.0, minf(1.0, real_delta * 11.0))
	else:
		_shake_strength = 0.0
	_camera.position = _camera.position.lerp(_cam_target_pos, cam_lerp) + shake_off
	if _fx != null:
		var vp: Vector2 = get_viewport_rect().size
		var inv_z: float = 1.0 / maxf(0.1, _camera.zoom.x)
		var vis_sz: Vector2 = vp * inv_z
		_fx.update_camera_rect(Rect2(_camera.position - vis_sz * 0.5, vis_sz))

func _zoom_camera_at(zoom_factor: float, screen_pos: Vector2) -> void:
	var vp_center: Vector2 = get_viewport_rect().size * 0.5
	var offset_from_center: Vector2 = screen_pos - vp_center
	var old_zoom: float = _cam_target_zoom
	var min_zoom: float = _get_fit_zoom()
	var new_zoom: float = clampf(old_zoom * zoom_factor, min_zoom, 2.0)
	if is_equal_approx(old_zoom, new_zoom):
		return
	var world_under_cursor: Vector2 = _cam_target_pos + offset_from_center / old_zoom
	_cam_target_zoom = new_zoom
	_cam_target_pos = world_under_cursor - offset_from_center / new_zoom
	_clamp_camera_target()

func _clamp_camera_target() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var mw: float = float(map_data["width"])
	var mh: float = float(map_data["height"])
	var z: float = maxf(0.1, _cam_target_zoom)
	var half_vis_w: float = (vp.x * 0.5) / z
	var half_vis_h: float = (vp.y * 0.5) / z
	var m := _get_hud_safe_margins()
	var top_world: float = float(m["top"]) / z
	var bot_world: float = float(m["bottom"]) / z
	var side_pad: float = 0.0 if _is_touch_mode else 8.0
	var left_world: float = (float(m["left"]) + side_pad) / z
	var right_world: float = (float(m["right"]) + side_pad) / z

	var min_x: float = half_vis_w - left_world
	var max_x: float = mw - half_vis_w + right_world
	if min_x >= max_x:
		_cam_target_pos.x = mw * 0.5 + (right_world - left_world) * 0.5
	else:
		_cam_target_pos.x = clampf(_cam_target_pos.x, min_x, max_x)

	var min_y: float = half_vis_h - top_world
	var max_y: float = mh - half_vis_h + bot_world
	if min_y >= max_y:
		_cam_target_pos.y = mh * 0.5 + (bot_world - top_world) * 0.5
	else:
		_cam_target_pos.y = clampf(_cam_target_pos.y, min_y, max_y)

func _add_camera_shake(amount: float) -> void:
	_shake_strength = minf(16.0, maxf(_shake_strength, amount))

func _get_world_mouse_pos() -> Vector2:
	return get_global_mouse_position()

func _screen_to_world(screen_pos: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform().affine_inverse() * screen_pos

func _update_hover_feedback() -> void:
	if drone_assign_aiming:
		if selected_turret == null or not is_instance_valid(selected_turret) or not selected_turret.can_launch_drone():
			drone_assign_aiming = false

	if placing_type != null:
		var cfg := TurretData.get_config(placing_type)
		var lv0: Dictionary = cfg["levels"][0]
		_terrain.placement_active = true
		_terrain.placement_range = float(lv0["range"])
		_terrain.placement_affordable = cash >= int(cfg["base_cost"])
		_terrain.placement_accent = cfg["accent"]
	else:
		_terrain.placement_active = false

	if _is_touch_mode:
		_fx.airstrike_aiming = airstrike_aiming and _airstrike_preview_active
		if _fx.airstrike_aiming:
			_fx.airstrike_aim_pos = _airstrike_preview_pos
			_fx.airstrike_label = "TAP AGAIN TO STRIKE"
		_fx.drone_assign_aiming = false

		if placing_type != null:
			if _preview_pad_index != -1 and _terrain.occupied_pads.has(_preview_pad_index):
				_preview_pad_index = -1
			_terrain.hovered_pad_index = _preview_pad_index
			if _preview_pad_index != -1:
				var cfg := TurretData.get_config(placing_type)
				var cost: int = int(cfg["base_cost"])
				_terrain.placement_confirm_hint = ("TAP AGAIN TO BUILD ($%d)" % cost) if cash >= cost else ("NEED $%d" % cost)
			else:
				_terrain.placement_confirm_hint = ""
		else:
			_preview_pad_index = -1
			_terrain.hovered_pad_index = -1
			_terrain.placement_confirm_hint = ""
		return

	var mpos := _get_world_mouse_pos()
	_fx.airstrike_aiming = airstrike_aiming
	_fx.airstrike_label = "HELLFIRE STRIKE"
	if airstrike_aiming:
		_fx.airstrike_aim_pos = mpos

	_fx.drone_assign_aiming = drone_assign_aiming
	if drone_assign_aiming:
		_fx.drone_assign_pos = mpos
		var hov := _find_enemy_at(mpos, 46.0)
		_fx.drone_assign_has_target = (hov != null)
		if hov != null:
			_fx.drone_assign_target_pos = hov.position
			_fx.drone_assign_target_radius = hov.hit_radius

	_terrain.placement_confirm_hint = ""
	_terrain.hovered_pad_index = _find_pad_at(mpos, 32.0)

func _find_enemy_at(world_pos: Vector2, max_dist: float) -> Enemy:
	var best: Enemy = null
	var best_d: float = max_dist
	for e in _active_enemies:
		if not is_instance_valid(e) or not e.alive:
			continue
		var d: float = world_pos.distance_to(e.position) - e.hit_radius * 0.55
		if d < best_d:
			best_d = d
			best = e
	return best

func _find_pad_at(world_pos: Vector2, max_dist: float) -> int:
	var pads: Array = map_data["pads"]
	var best_idx := -1
	var best_d := max_dist
	for i in range(pads.size()):
		var d := world_pos.distance_to(pads[i])
		if d < best_d:
			best_d = d
			best_idx = i
	return best_idx

func _unhandled_input(event: InputEvent) -> void:
	# Listen for secret seasonal codes (e.g. HOHOHO / XMAS) while on the Mission Briefing screen
	if not game_started:
		if event is InputEventKey and event.pressed and not event.echo:
			var kc: Key = event.keycode
			if kc == KEY_ESCAPE:
				if _hud.is_medals_hall_visible():
					_hud.hide_medals_hall()
					return
				if _hud.is_directives_overlay_visible():
					_hud.hide_directives_overlay()
					return
				if _hud.is_about_overlay_visible():
					_hud.hide_about_overlay()
					return
				if _hud.is_audio_overlay_visible():
					_hud.hide_audio_overlay()
					return
			if _hud.is_medals_hall_visible() or _hud.is_directives_overlay_visible() or _hud.is_about_overlay_visible() or _hud.is_audio_overlay_visible():
				return
			if kc >= KEY_A and kc <= KEY_Z:
				var ch: String = char(int(kc))
				_secret_code_buf = (_secret_code_buf + ch).right(12)
				var matched_map := SeasonalData.check_secret_code(_secret_code_buf)
				if matched_map != "":
					_secret_code_buf = ""
					_on_secret_sector_requested(matched_map)
		return
	if game_over:
		return

	if pause_menu_open:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			if _hud.is_medals_hall_visible():
				_hud.hide_medals_hall()
			else:
				_close_pause_menu()
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var kc: Key = event.keycode
		if kc >= KEY_1 and kc <= KEY_7:
			var ordered := TurretData.get_all_types()
			var idx: int = int(kc) - int(KEY_1)
			if idx >= 0 and idx < ordered.size():
				_on_turret_card_selected(ordered[idx])
			return
		match kc:
			KEY_Q:
				_on_airstrike_requested()
			KEY_F:
				_on_drone_assign_requested()
			KEY_H:
				_on_drone_hold_toggled()
			KEY_N:
				_on_next_wave_requested()
			KEY_SPACE:
				_on_pause_toggled()
			KEY_U:
				_on_upgrade_selected()
			KEY_T:
				_on_cycle_target_mode()
			KEY_BACKSPACE, KEY_DELETE:
				_on_sell_selected()
			KEY_ESCAPE:
				if _has_active_mode():
					_cancel_modes()
				else:
					_open_pause_menu()

	elif event is InputEventScreenTouch:
		_set_touch_mode(true)
		_handle_screen_touch(event as InputEventScreenTouch)

	elif event is InputEventScreenDrag:
		_set_touch_mode(true)
		_handle_screen_drag(event as InputEventScreenDrag)

	elif event is InputEventMouseButton:
		if event.device == InputEvent.DEVICE_ID_EMULATION:
			return
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_camera_at(1.14, mb.position)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_camera_at(1.0 / 1.14, mb.position)
		elif mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_MIDDLE:
			if mb.pressed:
				_panning = true
				_pan_dragged = false
				_last_mouse_screen = mb.position
			else:
				if mb.button_index == MOUSE_BUTTON_RIGHT and not _pan_dragged:
					_cancel_modes()
				_panning = false
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			_handle_left_click(_get_world_mouse_pos())

	elif event is InputEventMouseMotion:
		if event.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if _panning:
			var delta_screen: Vector2 = event.position - _last_mouse_screen
			_last_mouse_screen = event.position
			if delta_screen.length_squared() > 2.0:
				_pan_dragged = true
			_cam_target_pos -= delta_screen / _camera.zoom.x
			_clamp_camera_target()

func _handle_screen_touch(ev: InputEventScreenTouch) -> void:
	if ev.pressed:
		_touch_points[ev.index] = ev.position
		if _touch_points.size() == 1:
			_touch_start_pos = ev.position
			_touch_dragged = false
			_touch_had_multi = false
		elif _touch_points.size() >= 2:
			_touch_had_multi = true
			_touch_dragged = true
			var keys := _touch_points.keys()
			var p0: Vector2 = _touch_points[keys[0]]
			var p1: Vector2 = _touch_points[keys[1]]
			_pinch_last_dist = p0.distance_to(p1)
			_pinch_last_mid = (p0 + p1) * 0.5
	else:
		var was_tracked: bool = _touch_points.has(ev.index)
		_touch_points.erase(ev.index)
		if was_tracked and _touch_points.is_empty() and not _touch_dragged and not _touch_had_multi:
			_handle_touch_tap(_screen_to_world(ev.position))
		if _touch_points.is_empty():
			_touch_dragged = false
			_touch_had_multi = false
		elif _touch_points.size() >= 2:
			var keys := _touch_points.keys()
			var p0: Vector2 = _touch_points[keys[0]]
			var p1: Vector2 = _touch_points[keys[1]]
			_pinch_last_dist = p0.distance_to(p1)
			_pinch_last_mid = (p0 + p1) * 0.5

func _handle_screen_drag(ev: InputEventScreenDrag) -> void:
	if not _touch_points.has(ev.index):
		return
	_touch_points[ev.index] = ev.position
	if _touch_points.size() == 1 and not _touch_had_multi:
		if not _touch_dragged and ev.position.distance_to(_touch_start_pos) > TOUCH_TAP_SLOP:
			_touch_dragged = true
		if _touch_dragged:
			_cam_target_pos -= ev.relative / _camera.zoom.x
			_clamp_camera_target()
	elif _touch_points.size() >= 2:
		var keys := _touch_points.keys()
		var p0: Vector2 = _touch_points[keys[0]]
		var p1: Vector2 = _touch_points[keys[1]]
		var dist: float = p0.distance_to(p1)
		var mid: Vector2 = (p0 + p1) * 0.5
		if _pinch_last_dist > 10.0:
			var mid_delta: Vector2 = mid - _pinch_last_mid
			_cam_target_pos -= mid_delta / _camera.zoom.x
			if dist > 10.0:
				var zoom_factor: float = clampf(dist / _pinch_last_dist, 0.85, 1.18)
				_zoom_camera_at(zoom_factor, mid)
		_pinch_last_dist = dist
		_pinch_last_mid = mid
		_clamp_camera_target()

func _handle_touch_tap(world_pos: Vector2) -> void:
	# 1. Hellfire Air Strike: tap map to preview reticle, tap inside reticle again to strike!
	if airstrike_aiming:
		if _airstrike_preview_active and world_pos.distance_to(_airstrike_preview_pos) <= AIRSTRIKE_RADIUS * 1.08:
			var strike_pos := _airstrike_preview_pos
			_airstrike_preview_active = false
			_trigger_airstrike(strike_pos)
		else:
			_airstrike_preview_active = true
			_airstrike_preview_pos = world_pos
			_sfx.play("ui_click", -4.0)
			_refresh_hud()
		return

	# 1.5. Hunter Drone manual target lock: generous single tap on moving hostiles
	if drone_assign_aiming:
		var target_enemy := _find_enemy_at(world_pos, TOUCH_ENEMY_RADIUS)
		if target_enemy != null and selected_turret != null and is_instance_valid(selected_turret):
			if selected_turret.assign_manual_target(target_enemy):
				_fx.spawn_floating_text(target_enemy.position + Vector2(0, -18), "DRONE LOCKED!", Color(0.56, 0.96, 0.34))
		drone_assign_aiming = false
		_refresh_hud()
		return

	var pad_idx := _find_pad_at(world_pos, TOUCH_PAD_RADIUS)

	# 2. Turret placement: tap empty pad to preview range, tap same pad again to build!
	if placing_type != null:
		if pad_idx != -1 and not _terrain.occupied_pads.has(pad_idx):
			if pad_idx == _preview_pad_index:
				_try_place_turret(placing_type, pad_idx)
				_preview_pad_index = -1
			else:
				_preview_pad_index = pad_idx
				_sfx.play("ui_click", -4.0)
		elif pad_idx != -1 and _terrain.occupied_pads.has(pad_idx):
			placing_type = null
			_preview_pad_index = -1
			_select_turret(_terrain.occupied_pads[pad_idx])
		else:
			placing_type = null
			_preview_pad_index = -1
		_refresh_hud()
		return

	# 3. Select existing turret on pad (or dismiss inspector)
	if pad_idx != -1 and _terrain.occupied_pads.has(pad_idx):
		_select_turret(_terrain.occupied_pads[pad_idx])
	else:
		_select_turret(null)
	_refresh_hud()

func _has_active_mode() -> bool:
	return placing_type != null or airstrike_aiming or drone_assign_aiming or (selected_turret != null and is_instance_valid(selected_turret))

func _cancel_modes() -> void:
	placing_type = null
	airstrike_aiming = false
	drone_assign_aiming = false
	_preview_pad_index = -1
	_airstrike_preview_active = false
	_select_turret(null)
	_refresh_hud()

func _handle_left_click(world_pos: Vector2) -> void:
	# 1. Execute Hellfire Air Strike if aiming
	if airstrike_aiming:
		_trigger_airstrike(world_pos)
		return

	# 1.5. Execute Manual Hunter Drone target lock if aiming
	if drone_assign_aiming:
		var target_enemy := _find_enemy_at(world_pos, 46.0)
		if target_enemy != null and selected_turret != null and is_instance_valid(selected_turret):
			if selected_turret.assign_manual_target(target_enemy):
				_fx.spawn_floating_text(target_enemy.position + Vector2(0, -18), "DRONE LOCKED!", Color(0.56, 0.96, 0.34))
		drone_assign_aiming = false
		_refresh_hud()
		return

	var pad_idx := _find_pad_at(world_pos, 32.0)

	# 2. Place turret if in placement mode
	if placing_type != null:
		if pad_idx != -1 and not _terrain.occupied_pads.has(pad_idx):
			_try_place_turret(placing_type, pad_idx)
		elif pad_idx != -1 and _terrain.occupied_pads.has(pad_idx):
			placing_type = null
			_select_turret(_terrain.occupied_pads[pad_idx])
		else:
			placing_type = null
		_refresh_hud()
		return

	# 3. Select existing turret on pad
	if pad_idx != -1 and _terrain.occupied_pads.has(pad_idx):
		_select_turret(_terrain.occupied_pads[pad_idx])
	else:
		_select_turret(null)
	_refresh_hud()

func _try_place_turret(t_type: TurretData.TurretType, pad_idx: int) -> void:
	if _banned_turrets.has(t_type):
		_sfx.play("base_hit", -8.0)
		return
	var cfg := TurretData.get_config(t_type)
	var cost: int = int(cfg["base_cost"])
	if cash < cost:
		_sfx.play("base_hit", -6.0)
		_fx.spawn_floating_text(map_data["pads"][pad_idx], "NEED $%d" % cost, Color(0.96, 0.32, 0.25))
		return

	cash -= cost
	var pad_pos: Vector2 = map_data["pads"][pad_idx]
	var turret := Turret.new()
	turret.setup(
		t_type,
		pad_idx,
		pad_pos,
		_enemies_node,
		_projectiles_node,
		_fx,
		_decals,
		_sfx,
		Callable(self, "_add_camera_shake"),
		_turret_sprite_cache,
		_active_enemies
	)
	_turrets_node.add_child(turret)
	_terrain.occupied_pads[pad_idx] = turret

	_sfx.play("place")
	_fx.spawn_spark_hit(pad_pos, cfg["accent"], 8)
	_fx.spawn_floating_text(pad_pos + Vector2(0, -18), "-$%d" % cost, Color(0.96, 0.78, 0.34))

	var st: Dictionary = _save.get_stats()
	st["turrets_placed"] = int(st.get("turrets_placed", 0)) + 1
	if t_type == TurretData.TurretType.CRYO:
		st["cryo_builds_upgrades"] = int(st.get("cryo_builds_upgrades", 0)) + 1
	if not bool(st.get("all_seven_turrets_achieved", false)) and _has_all_seven_turret_types():
		st["all_seven_turrets_achieved"] = true
	_check_medals()

	# Keep placement active if Shift held and still affordable, else select newly built turret
	if not Input.is_key_pressed(KEY_SHIFT) or cash < cost:
		placing_type = null
		_select_turret(turret)

func _select_turret(t: Turret) -> void:
	drone_assign_aiming = false
	if selected_turret != null and is_instance_valid(selected_turret):
		selected_turret.selected = false
		selected_turret.queue_redraw()
	selected_turret = t
	if selected_turret != null and is_instance_valid(selected_turret):
		selected_turret.selected = true
		selected_turret.queue_redraw()
		_sfx.play("ui_click", -3.0)

func _on_turret_card_selected(t_type: TurretData.TurretType) -> void:
	if not game_started or game_over:
		return
	if _banned_turrets.has(t_type):
		_sfx.play("base_hit", -8.0)
		return
	_sfx.play("ui_click")
	airstrike_aiming = false
	_airstrike_preview_active = false
	drone_assign_aiming = false
	_preview_pad_index = -1
	if placing_type == t_type:
		placing_type = null
	else:
		placing_type = t_type
		_select_turret(null)
	_refresh_hud()

func _on_airstrike_requested() -> void:
	if not game_started or game_over or airstrike_cd > 0.0:
		return
	_sfx.play("ui_click")
	placing_type = null
	_preview_pad_index = -1
	drone_assign_aiming = false
	_select_turret(null)
	airstrike_aiming = not airstrike_aiming
	_airstrike_preview_active = false
	if airstrike_aiming and _is_touch_mode:
		_hud.show_wave_banner("HELLFIRE READY  •  TAP MAP TO AIM, TAP RETICLE TO STRIKE")
	_refresh_hud()

func _on_inspector_close_requested() -> void:
	_sfx.play("ui_click", -3.0)
	_select_turret(null)
	_refresh_hud()

func _on_title_easter_egg_tapped(tap_count: int) -> void:
	if game_started:
		return
	if tap_count == 3:
		_sfx.play("festive_chime", -11.0, 0.02, 0.0)
	elif tap_count == 4:
		_sfx.play("festive_chime", -6.0, 0.02, 0.0)
	elif tap_count >= 5:
		_on_secret_sector_requested("north_pole")

func _on_drone_hold_toggled() -> void:
	if selected_turret == null or not is_instance_valid(selected_turret):
		return
	if selected_turret.turret_type != TurretData.TurretType.DRONE:
		return
	selected_turret.toggle_drone_hold()
	_sfx.play("ui_click")
	_refresh_hud()

func _on_drone_assign_requested() -> void:
	if selected_turret == null or not is_instance_valid(selected_turret):
		return
	if not selected_turret.can_launch_drone():
		return
	_sfx.play("ui_click")
	placing_type = null
	airstrike_aiming = false
	drone_assign_aiming = not drone_assign_aiming
	if drone_assign_aiming and _is_touch_mode:
		_hud.show_wave_banner("HUNTER DRONE  •  TAP ANY HOSTILE TO LOCK TARGET")
	_refresh_hud()

func _trigger_airstrike(target_pos: Vector2) -> void:
	airstrike_aiming = false
	_airstrike_preview_active = false
	airstrike_cd = _get_airstrike_cooldown()

	var run_dir := Vector2(1.0, -0.25).normalized()
	_fx.spawn_airstrike_jets(target_pos, run_dir)
	_sfx.play("airstrike_jet", 1.5, 0.03, 0.0)
	if randf() < 0.80:
		_voice.play_category("airstrike", 1.5)
	else:
		_fx.spawn_floating_text(target_pos + Vector2(0, -28), "HELLFIRE INBOUND!", Color(1.0, 0.50, 0.24), 1.2, false)

	var st: Dictionary = _save.get_stats()
	st["airstrikes_called"] = int(st.get("airstrikes_called", 0)) + 1
	_check_medals()

	# Schedule 5 staggered carpet bombs along the flight vector
	for i in range(5):
		var offset_along := lerpf(-84.0, 84.0, float(i) / 4.0)
		var jitter := Vector2(randf_range(-16.0, 16.0), randf_range(-16.0, 16.0))
		pending_bombs.append({
			"pos": target_pos + run_dir * offset_along + jitter,
			"delay": 0.44 + float(i) * 0.09,
			"radius": 105.0,
			"damage": 265.0,
		})
	_refresh_hud()

func _update_pending_bombs(delta: float) -> void:
	for i in range(pending_bombs.size() - 1, -1, -1):
		var b := pending_bombs[i]
		b["delay"] = float(b["delay"]) - delta
		if float(b["delay"]) <= 0.0:
			var pos: Vector2 = b["pos"]
			var rad: float = float(b["radius"])
			var dmg: float = float(b["damage"])
			_fx.spawn_explosion(pos, rad * 0.72, true)
			spawn_shockwave(pos, 15.0, 190.0, 0.42, 0.018)
			_decals.add_crater(pos, 26.0)
			_sfx.play("explosion_big", 0.5, 0.14, 0.05)
			_add_camera_shake(10.5)

			for ei in range(_active_enemies.size() - 1, -1, -1):
				if ei >= _active_enemies.size():
					continue
				var e: Enemy = _active_enemies[ei]
				if not is_instance_valid(e) or not e.alive:
					continue
				var reach := rad + e.hit_radius
				var dist_sq := pos.distance_squared_to(e.position)
				if dist_sq <= reach * reach:
					var falloff := lerpf(1.0, 0.5, clampf(sqrt(dist_sq) / rad, 0.0, 1.0))
					e.take_damage(dmg * falloff, 0.9, null, 1.0, "airstrike")
			pending_bombs.remove_at(i)

func _on_next_wave_requested() -> void:
	if not game_started or game_over:
		return
	if current_wave_index >= waves.size() - 1:
		return
	if not waiting_for_next_wave and not active_spawners.is_empty():
		return
	var is_early := (current_wave_index >= 0 and _get_early_wave_bonus() > 0)
	_launch_next_wave(is_early)

func _launch_next_wave(early_call: bool) -> void:
	if current_wave_index >= waves.size() - 1:
		return
	if early_call:
		var early_bonus := _get_early_wave_bonus()
		if early_bonus > 0:
			cash += early_bonus
			_fx.spawn_floating_text(map_data["base_pos"] + Vector2(-40, -50), "EARLY +$%d" % early_bonus, Color(0.40, 0.95, 0.52))
			var st: Dictionary = _save.get_stats()
			st["early_waves_called"] = int(st.get("early_waves_called", 0)) + 1
			_check_medals()

	current_wave_index += 1
	waiting_for_next_wave = false
	inter_wave_timer = 0.0
	_unclaimed_wave_bonuses.append(current_wave_index)

	var wave_def: Dictionary = waves[current_wave_index]
	var groups: Array = wave_def["groups"]
	for g in groups:
		active_spawners.append({
			"type": g["type"],
			"remaining": int(g["count"]),
			"interval": float(g["interval"]),
			"timer": float(g["delay"]),
			"lane": int(g.get("lane", 0)),
			"spawned": 0,
			"wave_index": current_wave_index,
		})

	_sfx.play("wave_start", -1.5, 0.0)
	_hud.show_wave_banner("WAVE %02d / %02d  —  %s" % [current_wave_index + 1, waves.size(), String(wave_def["title"])])
	_refresh_hud()

func _get_early_wave_bonus() -> int:
	if current_wave_index < 0:
		return 0
	if waiting_for_next_wave:
		if inter_wave_timer <= 0.5:
			return 0
		return maxi(5, int(round(inter_wave_timer * 2.2)))
	if active_spawners.is_empty():
		return int(round(INTER_WAVE_TIME * 2.2))
	return 0

func _check_unclaimed_wave_bonuses() -> void:
	for i in range(_unclaimed_wave_bonuses.size() - 1, -1, -1):
		var w_idx: int = _unclaimed_wave_bonuses[i]
		var still_spawning := false
		for sp in active_spawners:
			if int(sp.get("wave_index", -1)) == w_idx:
				still_spawning = true
				break
		if still_spawning:
			continue
		var still_alive := false
		for e in _active_enemies:
			if is_instance_valid(e) and e.alive and int(e.get_meta("wave_index", -1)) == w_idx:
				still_alive = true
				break
		if not still_alive:
			var bonus: int = int(waves[w_idx]["bonus"])
			cash += bonus
			_fx.spawn_floating_text(map_data["base_pos"] + Vector2(-45, -40), "WAVE CLEAR +$%d" % bonus, Color(0.40, 0.94, 0.54))
			_unclaimed_wave_bonuses.remove_at(i)

func _update_spawners(delta: float) -> void:
	for i in range(active_spawners.size() - 1, -1, -1):
		var sp := active_spawners[i]
		sp["timer"] = float(sp["timer"]) - delta
		if float(sp["timer"]) <= 0.0:
			var lane_cfg: int = int(sp["lane"])
			var spawned_idx: int = int(sp["spawned"])
			var lane_idx: int = (spawned_idx if lane_cfg < 0 else lane_cfg)
			_spawn_enemy(sp["type"], lane_idx, int(sp.get("wave_index", current_wave_index)))
			sp["spawned"] = spawned_idx + 1
			sp["remaining"] = int(sp["remaining"]) - 1
			if int(sp["remaining"]) <= 0:
				active_spawners.remove_at(i)
			else:
				sp["timer"] = float(sp["interval"])

func _spawn_enemy(e_type: EnemyData.EnemyType, lane_idx: int = 0, wave_idx: int = -1) -> void:
	var cfg := EnemyData.get_config(e_type)
	var is_air: bool = bool(cfg["is_air"])
	var g_paths: Array = map_data["ground_paths"]
	var path: PackedVector2Array = map_data["air_path"] if is_air else g_paths[lane_idx % g_paths.size()]
	var eff_wave_idx: int = current_wave_index if wave_idx < 0 else wave_idx

	# Per-wave + per-sector HP escalation & gentle late-wave reward taper
	var wave_scale: float = WaveData.get_wave_hp_scale(eff_wave_idx, waves.size())
	var sector_hp_scale: float = float(map_data.get("hp_scale", 1.0))
	var hp_mult: float = float(diff_cfg["hp_mult"]) * wave_scale * sector_hp_scale
	var spd_mult: float = float(diff_cfg["speed_mult"]) * (1.20 if has_directive("bus_lane") else 1.0)
	var rew_mult: float = float(diff_cfg["reward_mult"]) * WaveData.get_wave_reward_scale(eff_wave_idx, waves.size())
	var dir_cfg: Dictionary = {"subsidy_armor": has_directive("subsidy_armor")}

	var enemy := Enemy.new()
	enemy.set_meta("wave_index", eff_wave_idx)
	enemy.setup(e_type, path, hp_mult, spd_mult, rew_mult, _fx, _is_festive_map(), _enemy_sprite_cache, dir_cfg, _decals)
	enemy.died.connect(_on_enemy_died)
	enemy.reached_base.connect(_on_enemy_reached_base)
	enemy.spawn_sub_unit.connect(_on_enemy_spawn_sub_unit)
	enemy.damaged.connect(_on_enemy_damaged)
	_enemies_node.add_child(enemy)
	_active_enemies.append(enemy)

func _on_enemy_spawn_sub_unit(sub_type: EnemyData.EnemyType, from_pos: Vector2) -> void:
	if game_over or not game_started:
		return
	var air_pts: PackedVector2Array = map_data["air_path"]
	var sub_path := PackedVector2Array()
	sub_path.append(from_pos)

	# Join the air corridor ahead of the launch truck so micro-drones fly cleanly toward HQ
	var best_idx: int = air_pts.size() - 1
	var best_d: float = INF
	for i in range(air_pts.size()):
		var d: float = from_pos.distance_to(air_pts[i])
		if d < best_d:
			best_d = d
			best_idx = i
	var start_idx: int = mini(air_pts.size() - 1, best_idx + 1)
	for i in range(start_idx, air_pts.size()):
		sub_path.append(air_pts[i])
	if sub_path.size() < 2:
		sub_path.append(map_data["base_pos"])

	var wave_scale: float = WaveData.get_wave_hp_scale(current_wave_index, waves.size())
	var sector_hp_scale: float = float(map_data.get("hp_scale", 1.0))
	var hp_mult: float = float(diff_cfg["hp_mult"]) * wave_scale * sector_hp_scale
	var spd_mult: float = float(diff_cfg["speed_mult"]) * (1.20 if has_directive("bus_lane") else 1.0)
	var rew_mult: float = float(diff_cfg["reward_mult"]) * WaveData.get_wave_reward_scale(current_wave_index, waves.size())
	var dir_cfg: Dictionary = {"subsidy_armor": has_directive("subsidy_armor")}

	var drone_enemy := Enemy.new()
	drone_enemy.setup(sub_type, sub_path, hp_mult, spd_mult, rew_mult, _fx, _is_festive_map(), _enemy_sprite_cache, dir_cfg)
	drone_enemy.died.connect(_on_enemy_died)
	drone_enemy.reached_base.connect(_on_enemy_reached_base)
	drone_enemy.damaged.connect(_on_enemy_damaged)
	_enemies_node.add_child(drone_enemy)
	_active_enemies.append(drone_enemy)

	_fx.spawn_spark_hit(from_pos, Color(1.0, 0.62, 0.20), 5)
	_sfx.play("uav_launch", -4.5, 0.10, 0.08)

func _on_enemy_damaged(amount: float, source_id: String) -> void:
	if amount > 0.0 and source_id != "":
		damage_by_source[source_id] = float(damage_by_source.get(source_id, 0.0)) + amount

func _remove_active_enemy(enemy: Enemy) -> void:
	var idx := _active_enemies.find(enemy)
	if idx != -1:
		var last := _active_enemies.size() - 1
		if idx != last:
			_active_enemies[idx] = _active_enemies[last]
		_active_enemies.pop_back()

func _on_enemy_died(enemy: Enemy, killer_turret: Node) -> void:
	_remove_active_enemy(enemy)
	cash += enemy.reward
	total_kills += 1
	var killer_id: String = ""
	var turret_promoted: bool = false
	if killer_turret != null and is_instance_valid(killer_turret) and killer_turret is Turret:
		var kt := killer_turret as Turret
		turret_promoted = kt.register_kill()
		killer_id = String(kt.config.get("id", ""))

	var is_boss := (enemy.enemy_type == EnemyData.EnemyType.JUGGERNAUT or enemy.enemy_type == EnemyData.EnemyType.SKY_FORTRESS)
	var is_heavy := is_boss or (enemy.enemy_type == EnemyData.EnemyType.TANK or enemy.enemy_type == EnemyData.EnemyType.APS_TANK or enemy.enemy_type == EnemyData.EnemyType.BOMBER)

	# Career stat tracking for Decorations
	var st: Dictionary = _save.get_stats()
	st["total_kills"] = int(st.get("total_kills", 0)) + 1
	if enemy.is_air:
		st["air_kills"] = int(st.get("air_kills", 0)) + 1
	if is_boss:
		st["boss_kills"] = int(st.get("boss_kills", 0)) + 1
	if enemy.enemy_type == EnemyData.EnemyType.APS_TANK:
		st["aps_kills"] = int(st.get("aps_kills", 0)) + 1
	elif enemy.enemy_type == EnemyData.EnemyType.FPV_DRONE:
		st["fpv_kills"] = int(st.get("fpv_kills", 0)) + 1
	if killer_id != "" and st.has("turret_kills"):
		var tk: Dictionary = st["turret_kills"]
		tk[killer_id] = int(tk.get(killer_id, 0)) + 1
	_medals_check_dirty = true
	var blast_r := 56.0 if is_boss else (36.0 if is_heavy else (18.0 if enemy.enemy_type == EnemyData.EnemyType.FPV_DRONE else 24.0))
	if _is_festive_map():
		_fx.spawn_festive_pop(enemy.position, blast_r)
		if enemy.reward > 0:
			_fx.spawn_floating_text(enemy.position + Vector2(0, -14), "+$%d" % enemy.reward, Color(1.0, 0.90, 0.36))
		if not enemy.is_air:
			_decals.add_gift_box(enemy.position, enemy.heading, float(enemy.config["scale"]))
		if is_boss:
			_sfx.play("festive_chime", -1.5, 0.04, 0.08)
			_add_camera_shake(5.5)
		else:
			_sfx.play("upgrade" if is_heavy else "explosion_small", -4.5, 0.16, 0.05)
	else:
		_fx.spawn_explosion(enemy.position, blast_r, is_heavy)
		if enemy.reward > 0:
			_fx.spawn_floating_text(enemy.position + Vector2(0, -14), "+$%d" % enemy.reward, Color(0.98, 0.86, 0.36))
		if not enemy.is_air:
			_decals.add_wreck(enemy.position, enemy.heading, float(enemy.config["scale"]))
		if is_heavy:
			_sfx.play("explosion_big", -1.5, 0.12, 0.06)
			_add_camera_shake(7.5 if is_boss else 4.2)
			if is_boss:
				spawn_shockwave(enemy.position, 20.0, 210.0, 0.48, 0.020)
		else:
			_sfx.play("explosion_small", -3.0, 0.14, 0.05)

	if turret_promoted:
		_voice.play_category("promotion", 2.0)
		_callout_cd = maxf(_callout_cd, 22.0)
	elif is_boss and randf() < 0.85:
		_voice.play_category("kill", 1.8)
		_callout_cd = randf_range(26.0, 42.0)
	elif _callout_cd <= 0.0 and (is_heavy or enemy.enemy_type == EnemyData.EnemyType.APC or enemy.enemy_type == EnemyData.EnemyType.UAV_CARRIER):
		_voice.play_category("kill", 2.5)
		_callout_cd = randf_range(34.0, 52.0)

	# Let 8 Hz HUD timer coalesce rapid multi-kill cash updates instead of rebuilding HUD on every single kill
	if not _use_enemy_sprite_cache:
		_refresh_hud()

func _on_enemy_reached_base(enemy: Enemy) -> void:
	_remove_active_enemy(enemy)
	lives = maxi(0, lives - enemy.lives_cost)
	_update_hq_integrity()
	_sfx.play("base_hit", 0.0, 0.04, 0.08)
	_fx.spawn_explosion(map_data["base_pos"], 38.0, true)
	_fx.spawn_floating_text(map_data["base_pos"] + Vector2(-20, -35), "-%d HQ" % enemy.lives_cost, Color(0.98, 0.28, 0.24))
	if lives > 0 and _leak_taunt_cd <= 0.0:
		_voice.play_category("leak_air" if enemy.is_air else "leak_ground", 2.0)
		_leak_taunt_cd = 6.0
	_add_camera_shake(8.0)

	if lives <= 0:
		_trigger_end_game(false)
	else:
		_refresh_hud()

func _count_alive_enemies() -> int:
	var count := 0
	for i in range(_active_enemies.size() - 1, -1, -1):
		var e: Enemy = _active_enemies[i]
		if is_instance_valid(e) and e.alive:
			count += 1
		else:
			var last := _active_enemies.size() - 1
			if i != last:
				_active_enemies[i] = _active_enemies[last]
			_active_enemies.pop_back()
	return count

func _get_total_turrets_sell_value() -> int:
	var total := 0
	for c in _turrets_node.get_children():
		if c is Turret and is_instance_valid(c):
			total += (c as Turret).get_sell_value()
	return total

func _trigger_end_game(victory: bool) -> void:
	game_over = true
	paused = false
	pause_menu_open = false
	Engine.time_scale = 1.0
	_sim_world.process_mode = Node.PROCESS_MODE_DISABLED
	_active_shockwaves.clear()
	if _shockwave_rect != null:
		_shockwave_rect.visible = false
	_music.set_paused_duck(false)
	_music.set_mode(MusicManager.Mode.SILENT)
	placing_type = null
	airstrike_aiming = false
	drone_assign_aiming = false
	_select_turret(null)

	var turrets_val: int = _get_total_turrets_sell_value()
	var cleared := waves.size() if victory else maxi(0, current_wave_index)
	var secret_evt: Dictionary = {} if bool(map_data.get("is_secret", false)) else SeasonalData.get_active_seasonal_event()

	_flush_play_time()
	var st: Dictionary = _save.get_stats()

	if victory:
		var eval_res := RankData.evaluate_victory(cash, turrets_val, lives, max_lives, map_data, waves, diff_cfg, INTER_WAVE_TIME, active_directives)
		if lives == max_lives:
			st["perfect_hq_wins"] = int(st.get("perfect_hq_wins", 0)) + 1
		if lives <= 3:
			st["close_call_wins"] = int(st.get("close_call_wins", 0)) + 1
		if cash >= 1000:
			st["rich_bank_wins"] = int(st.get("rich_bank_wins", 0)) + 1
		if active_directives.size() > 0:
			st["directive_wins"] = int(st.get("directive_wins", 0)) + 1
			st["max_directives_at_once"] = maxi(int(st.get("max_directives_at_once", 0)), active_directives.size())
		st["best_rank_ever"] = maxi(int(st.get("best_rank_ever", 0)), int(eval_res.get("rank_num", 0)))
		var is_new_best: bool = _save.record_sector_victory(String(map_data["id"]), int(difficulty), eval_res)
		_check_medals()
		_hud.set_sector_records(_save.get_all_sector_records())
		_music.play_victory_stinger()
		# Launch pompous celebratory fireworks over Command HQ behind the Victory screen!
		_fx.process_mode = Node.PROCESS_MODE_ALWAYS
		if _light_layer != null:
			_light_layer.process_mode = Node.PROCESS_MODE_ALWAYS
		var fw_count := 12 if (int(eval_res.get("rank_num", 1)) >= 35 or int(difficulty) >= int(WaveData.Difficulty.HARD)) else 7
		_fx.spawn_victory_fireworks(map_data["base_pos"], fw_count)
		_hud.show_end_screen(true, String(map_data["name"]), cleared, waves.size(), total_kills, String(diff_cfg["name"]), _get_next_sector_id() != "", eval_res, is_new_best, {}, damage_by_source)
	else:
		st["defeats"] = int(st.get("defeats", 0)) + 1
		_save.save()
		_check_medals()
		var eval_res := RankData.evaluate_defeat(cleared, waves.size(), cash, turrets_val)
		_music.play_defeat_stinger()
		_hud.show_end_screen(false, String(map_data["name"]), cleared, waves.size(), total_kills, String(diff_cfg["name"]), false, eval_res, false, secret_evt, damage_by_source)

func _on_upgrade_selected() -> void:
	if selected_turret == null or not is_instance_valid(selected_turret):
		return
	if not selected_turret.can_upgrade():
		return
	var cost := selected_turret.get_upgrade_cost()
	if cash < cost:
		_sfx.play("base_hit", -6.0)
		return
	cash -= cost
	selected_turret.apply_upgrade()
	_sfx.play("upgrade")
	_fx.spawn_floating_text(selected_turret.position + Vector2(0, -22), "LV %d!" % (selected_turret.level + 1), Color(0.42, 0.96, 0.56))
	var st: Dictionary = _save.get_stats()
	if selected_turret.turret_type == TurretData.TurretType.CRYO:
		st["cryo_builds_upgrades"] = int(st.get("cryo_builds_upgrades", 0)) + 1
	if not selected_turret.can_upgrade():
		st["max_level_upgrades"] = int(st.get("max_level_upgrades", 0)) + 1
		if randf() < 0.75:
			var uq := _voice.play_category("upgrade", 1.8)
			_fx.spawn_floating_text(selected_turret.position + Vector2(0, -40), uq, Color(0.98, 0.88, 0.34), 2.2, true)
	_check_medals()
	_refresh_hud()

func _on_cycle_target_mode() -> void:
	if selected_turret == null or not is_instance_valid(selected_turret):
		return
	selected_turret.cycle_target_mode()
	_sfx.play("ui_click")
	_refresh_hud()

func _on_sell_selected() -> void:
	if selected_turret == null or not is_instance_valid(selected_turret):
		return
	if has_directive("austerity"):
		_sfx.play("base_hit", -8.0)
		return
	var sold := selected_turret
	var refund := sold.get_sell_value()
	var pos := sold.position
	var pad_idx := sold.pad_index
	cash += refund
	_terrain.occupied_pads.erase(pad_idx)
	# Clear references from any in-flight projectiles/fire zones fired by the sold turret
	for p in _projectiles_node.get_children():
		if (p is Projectile or p is FireZone) and p.source_turret == sold:
			p.source_turret = null
	sold.cleanup_on_sell()
	drone_assign_aiming = false
	sold.queue_free()
	selected_turret = null
	_sfx.play("sell")
	_fx.spawn_floating_text(pos + Vector2(0, -16), "+$%d" % refund, Color(0.98, 0.84, 0.36))
	var st: Dictionary = _save.get_stats()
	st["turrets_sold"] = int(st.get("turrets_sold", 0)) + 1
	_check_medals()
	_refresh_hud()

func _on_speed_changed(spd: float) -> void:
	if pause_menu_open:
		return
	_sfx.play("ui_click")
	paused = false
	game_speed = spd
	_sim_world.process_mode = Node.PROCESS_MODE_INHERIT
	Engine.time_scale = game_speed
	_music.set_paused_duck(false)
	_refresh_hud()

func _on_pause_toggled() -> void:
	if not game_started or game_over or pause_menu_open:
		return
	_sfx.play("ui_click")
	paused = not paused
	if paused:
		Engine.time_scale = 1.0
		_sim_world.process_mode = Node.PROCESS_MODE_DISABLED
		_music.set_paused_duck(true)
	else:
		_sim_world.process_mode = Node.PROCESS_MODE_INHERIT
		Engine.time_scale = game_speed
		_music.set_paused_duck(false)
	_refresh_hud()

func _open_pause_menu() -> void:
	if not game_started or game_over:
		return
	_flush_play_time()
	_sfx.play("ui_click")
	pause_menu_open = true
	paused = true
	_panning = false
	Engine.time_scale = 1.0
	_sim_world.process_mode = Node.PROCESS_MODE_DISABLED
	_music.set_paused_duck(true)
	_hud.set_medals_data(_save.get_unlocked_medals(), _save.get_stats(), _save.get_all_sector_records())
	_hud.show_pause_menu(String(map_data["name"]), String(diff_cfg["name"]))
	_refresh_hud()

func _close_pause_menu() -> void:
	if not pause_menu_open:
		return
	_sfx.play("ui_click")
	pause_menu_open = false
	paused = false
	_sim_world.process_mode = Node.PROCESS_MODE_INHERIT
	Engine.time_scale = game_speed
	_music.set_paused_duck(false)
	_hud.hide_pause_menu()
	_refresh_hud()

func _on_pause_menu_requested() -> void:
	if not game_started or game_over:
		return
	if pause_menu_open:
		_close_pause_menu()
	else:
		_open_pause_menu()

func _on_pause_menu_resumed() -> void:
	_close_pause_menu()

func _apply_saved_audio_settings() -> void:
	var a := _save.get_audio_settings()
	var m_muted: bool = bool(a["master_muted"])
	var s_vol: float = float(a["sfx_volume"])
	var s_muted: bool = bool(a["sfx_muted"])
	var mu_vol: float = float(a["music_volume"])
	var mu_muted: bool = bool(a["music_muted"])
	_sfx.set_audio_state(s_vol, s_muted, m_muted)
	_voice.set_audio_state(s_vol, s_muted, m_muted)
	_music.set_audio_state(mu_vol, mu_muted, m_muted)
	_hud.set_audio_state(m_muted, s_vol, s_muted, mu_vol, mu_muted)

func _on_audio_settings_changed(master_muted: bool, sfx_vol: float, sfx_muted: bool, music_vol: float, music_muted: bool) -> void:
	_save.set_audio_settings(master_muted, sfx_vol, sfx_muted, music_vol, music_muted)
	_sfx.set_audio_state(sfx_vol, sfx_muted, master_muted)
	_voice.set_audio_state(sfx_vol, sfx_muted, master_muted)
	_music.set_audio_state(music_vol, music_muted, master_muted)
	_refresh_hud()

func is_high_graphics() -> bool:
	var mode: String = _save.get_graphics_quality() if _save != null else "auto"
	if mode == "high":
		return true
	if mode == "balanced":
		return false
	return not (OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web"))

func _apply_saved_graphics_settings() -> void:
	var mode: String = _save.get_graphics_quality()
	var resolved_high: bool = is_high_graphics()
	apply_graphics_quality(resolved_high)
	if _hud != null:
		_hud.set_graphics_quality(mode, resolved_high)

func _on_graphics_quality_changed(mode: String) -> void:
	_sfx.play("ui_click")
	_save.set_graphics_quality(mode)
	var resolved_high: bool = is_high_graphics()
	apply_graphics_quality(resolved_high)
	_hud.set_graphics_quality(mode, resolved_high)

func apply_graphics_quality(is_high: bool) -> void:
	_high_graphics = is_high
	if _light_layer != null:
		_light_layer.set_graphics_quality(is_high)
	if _fx != null:
		_fx.set_graphics_quality(is_high)
	if _decals != null:
		_decals.set_graphics_quality(is_high)
	if _terrain != null:
		_terrain.set_graphics_quality(is_high)
	if not is_high:
		_active_shockwaves.clear()
		if _shockwave_rect != null:
			_shockwave_rect.visible = false
	if _vignette_mat != null:
		_vignette_mat.set_shader_parameter("vignette_strength", 0.22 if is_high else 0.16)

func _sync_sector_visual_layers() -> void:
	var biome: String = String(map_data.get("biome", "alpine"))
	if _light_layer != null:
		_light_layer.set_sector(map_data)
	if _decals != null:
		_decals.set_biome(biome)
	if _fx != null:
		_fx.set_weather_biome(biome)
	_apply_biome_vignette(biome)

func _apply_biome_vignette(biome: String) -> void:
	if _vignette_mat == null:
		return
	var tint := Color(0.02, 0.03, 0.02, 1.0)
	if biome in ["tundra", "europa", "christmas"]:
		tint = Color(0.03, 0.07, 0.14, 1.0)
	elif biome in ["desert", "mars", "outback"]:
		tint = Color(0.14, 0.08, 0.03, 1.0)
	elif biome == "cyberpunk":
		tint = Color(0.08, 0.02, 0.14, 1.0)
	elif biome == "volcanic":
		tint = Color(0.14, 0.04, 0.02, 1.0)
	elif biome == "alien":
		tint = Color(0.09, 0.02, 0.12, 1.0)
	_vignette_mat.set_shader_parameter("tint_color", tint)

func _update_hq_integrity() -> void:
	var ratio: float = clampf(float(lives) / float(maxi(1, max_lives)), 0.0, 1.0)
	if _terrain != null:
		_terrain.set_hq_integrity(ratio)
	if _light_layer != null:
		_light_layer.set_hq_integrity(ratio)

func spawn_shockwave(world_pos: Vector2, start_r: float, end_r: float, duration: float, peak_strength: float) -> void:
	if not _high_graphics or not game_started or _shockwave_mat == null:
		return
	var entry := {
		"pos": world_pos,
		"r0": start_r,
		"r1": end_r,
		"age": 0.0,
		"life": maxf(0.08, duration),
		"strength": peak_strength,
	}
	if _active_shockwaves.size() >= 4:
		_active_shockwaves[0] = entry
	else:
		_active_shockwaves.append(entry)
	_upload_shockwaves()

func _update_shockwaves(delta: float) -> void:
	if _active_shockwaves.is_empty():
		if _shockwave_rect != null and _shockwave_rect.visible:
			_shockwave_rect.visible = false
		return
	for i in range(_active_shockwaves.size() - 1, -1, -1):
		var w := _active_shockwaves[i]
		w["age"] = float(w["age"]) + delta
		if float(w["age"]) >= float(w["life"]):
			_active_shockwaves.remove_at(i)
	_upload_shockwaves()

func _upload_shockwaves() -> void:
	if _shockwave_rect == null or _shockwave_mat == null:
		return
	if _active_shockwaves.is_empty() or not _high_graphics:
		_shockwave_rect.visible = false
		return
	var vp_size: Vector2 = get_viewport_rect().size
	if vp_size.x < 1.0 or vp_size.y < 1.0:
		_shockwave_rect.visible = false
		return
	var canvas_xform: Transform2D = get_viewport().get_canvas_transform()
	var zoom_x: float = maxf(0.1, canvas_xform.x.length())
	var packed: Array[Vector4] = []
	for i in range(4):
		if i < _active_shockwaves.size():
			var w: Dictionary = _active_shockwaves[i]
			var u: float = clampf(float(w["age"]) / float(w["life"]), 0.0, 1.0)
			var eased: float = 1.0 - pow(1.0 - u, 2.0)
			var world_r: float = lerpf(float(w["r0"]), float(w["r1"]), eased)
			var r_uv_x: float = (world_r * zoom_x) / vp_size.x
			var screen_pos: Vector2 = canvas_xform * Vector2(w["pos"])
			var uv: Vector2 = Vector2(screen_pos.x / vp_size.x, screen_pos.y / vp_size.y)
			var strength: float = float(w["strength"]) * pow(1.0 - u, 1.35)
			packed.append(Vector4(uv.x, uv.y, r_uv_x, strength))
		else:
			packed.append(Vector4.ZERO)
	_shockwave_mat.set_shader_parameter("viewport_size", vp_size)
	_shockwave_mat.set_shader_parameter("wave_count", _active_shockwaves.size())
	_shockwave_mat.set_shader_parameter("waves", packed)
	_shockwave_rect.visible = true

func _on_mute_toggled() -> void:
	var a := _save.get_audio_settings()
	var next_master: bool = not bool(a["master_muted"])
	_save.set_audio_settings(next_master, float(a["sfx_volume"]), bool(a["sfx_muted"]), float(a["music_volume"]), bool(a["music_muted"]))
	_apply_saved_audio_settings()
	if not next_master:
		_sfx.play("ui_click")
	_refresh_hud()

func _on_avatar_style_changed(style: String) -> void:
	_sfx.play("ui_click")
	_save.set_general_avatar(style)

func _on_reset_save_requested() -> void:
	_sfx.play("ui_click")
	_save.reset_campaign_progress()
	_hud.set_sector_records(_save.get_all_sector_records())
	_hud.set_medals_data(_save.get_unlocked_medals(), _save.get_stats(), _save.get_all_sector_records())

func _on_dossier_export_requested() -> void:
	_sfx.play("ui_click")
	_flush_play_time()
	var code: String = _save.export_dossier_code()
	_hud.show_exported_dossier(code)

func _on_dossier_import_requested(code: String) -> void:
	var res: Dictionary = _save.import_dossier_code(code)
	if bool(res.get("ok", false)):
		_sfx.play("upgrade", 1.35, 0.02, 0.05)
		_apply_saved_audio_settings()
		_apply_saved_graphics_settings()
		_hud.set_general_avatar(_save.get_general_avatar())
		_hud.set_sector_records(_save.get_all_sector_records())
		_hud.set_medals_data(_save.get_unlocked_medals(), _save.get_stats(), _save.get_all_sector_records())
		_hud.show_dossier_status("DOSSIER RESTORED: %d sectors cleared, %d medals unlocked!" % [int(res.get("sectors", 0)), int(res.get("medals", 0))], true)
	else:
		_sfx.play("ui_click")
		_hud.show_dossier_status("IMPORT FAILED: %s" % String(res.get("error", "Invalid code.")), false)

func _has_all_seven_turret_types() -> bool:
	var seen: Dictionary = {}
	for c in _turrets_node.get_children():
		if c is Turret and is_instance_valid(c):
			seen[int((c as Turret).turret_type)] = true
	return seen.size() >= TurretData.get_all_types().size()

func _flush_play_time() -> void:
	if _play_time_accum <= 0.0:
		return
	var st: Dictionary = _save.get_stats()
	st["play_time_sec"] = float(st.get("play_time_sec", 0.0)) + _play_time_accum
	_play_time_accum = 0.0
	_save.save()
	_check_medals()

func _check_medals() -> void:
	var newly := _save.evaluate_and_unlock_medals()
	if not newly.is_empty():
		_sfx.play("upgrade", 1.5, 0.02, 0.05)
		_hud.queue_medal_toasts(newly)
		_hud.set_medals_data(_save.get_unlocked_medals(), _save.get_stats(), _save.get_all_sector_records())

func _refresh_hud() -> void:
	if _hud == null:
		return
	var wave_display := maxi(0, current_wave_index + 1)
	_hud.update_top_bar(String(map_data["short_name"]), cash, lives, max_lives, wave_display, waves.size(), diff_cfg, paused, game_speed, _sfx.master_muted, active_directives.size())

	var all_launched := (current_wave_index >= waves.size() - 1)
	var can_call := (not all_launched) and (waiting_for_next_wave or active_spawners.is_empty())
	var early_bonus := _get_early_wave_bonus()
	_hud.update_dock(cash, placing_type, airstrike_cd, _get_airstrike_cooldown(), airstrike_aiming, can_call, current_wave_index + 2, early_bonus, all_launched, _airstrike_preview_active, _banned_turrets)
	if selected_turret != null and not is_instance_valid(selected_turret):
		selected_turret = null
	_hud.update_inspector(selected_turret, cash, drone_assign_aiming, has_directive("austerity"))

	if game_started and not game_over and (current_wave_index + 1) < waves.size():
		_hud.update_wave_preview(true, current_wave_index + 2, waves.size(), waves[current_wave_index + 1], has_directive("fog_of_committee"))
	else:
		_hud.update_wave_preview(false, 0, waves.size(), {}, false)
