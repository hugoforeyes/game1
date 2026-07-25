extends Control
## AAA main menu — start_menu_v2 full-native-resolution redesign.
## A still anime key-visual background (OpenAiExtension art), engine-typeset
## Playfair title over a generated gold flourish, two ornate plaque buttons
## (New Game / Settings), rising ember motes like the chapter-intro slides,
## and an ornate loading overlay. All text is rendered by Godot so EN/VI stay
## crisp and precisely aligned.

const ART_DIR := "res://assets/ui/start_menu_v2/"
const SETTINGS_SCENE := preload("res://scenes/ui/SettingsPanel.tscn")
const MENU_SELECTION_SFX := preload("res://assets/audio/sfx/menu_selection_click.wav")
const MENU_CONFIRM_SFX := preload("res://assets/audio/sfx/menu_confirm.wav")

const GAME_TITLE := "ONE LIFE, ONE WORLD"
const VERSION_TEXT := "V0.1.0 ALPHA"

const BTN_SIZE := Vector2(400.0, 66.0)
const BTN_GAP := 24.0              # vertical space between the two plaques
const SOUL_CURSOR_SIZE := 38.0
const SOUL_CURSOR_OFFSET_X := -54.0

const COLOR_TITLE := Color(0.99, 0.88, 0.56, 1.0)
const COLOR_TITLE_GLOW := Color(1.0, 0.82, 0.42, 0.30)
const COLOR_BTN_IDLE := Color(0.85, 0.76, 0.55, 0.80)
const COLOR_BTN_LIT := Color(1.00, 0.94, 0.72, 1.00)
const COLOR_HINT := Color(0.86, 0.74, 0.48, 0.55)
const COLOR_VERSION := Color(0.80, 0.68, 0.44, 0.38)

var is_loading_new_game: bool = false
var is_loading_continue: bool = false
var flash_timer: float = 0.0
var _time: float = 0.0
var _entrance_done := false
var _has_save := false

var _bg: TextureRect
var _title_glow: Label
var _title_label: Label
var _flourish: TextureRect
var _menu_root: Control
var continue_button: Button
var new_game_button: Button
var settings_button: Button
var _continue_subtitle: Label
var _menu_buttons: Array[Button] = []
var _hint_label: Label
var _version_label: Label
var flash_label: Label
var settings_overlay: SettingsPanel
var _intro_fade: ColorRect
var _loading_overlay: Control
var _loading_label: Label
var _menu_selection_player: AudioStreamPlayer
var _focused_menu_button: Button

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_has_save = SaveManager.has_save()
	_build_ui()
	MusicManager.play_menu_music()
	_refresh_localized_copy()
	SettingsManager.language_changed.connect(_on_language_changed)
	settings_overlay.close_requested.connect(_on_settings_panel_closed)
	get_viewport().size_changed.connect(_layout)
	# A returning player lands on Continue; a fresh one on New Game.
	_menu_buttons[0].grab_focus()
	_refresh_menu_visuals(false)
	_play_entrance()

# ── Construction ──────────────────────────────────────────────────────────────

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.015, 0.012, 0.05, 1.0)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)

	var bg_holder := Control.new()
	bg_holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg_holder.clip_contents = true
	bg_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg_holder)

	_bg = TextureRect.new()
	_bg.texture = _art("background.png")
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_SCALE
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg_holder.add_child(_bg)

	# Radial vignette keeps the frame edges cinematic and the center luminous.
	var vignette := TextureRect.new()
	vignette.texture = _make_vignette_texture()
	vignette.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(vignette)

	add_child(_make_embers(false))
	add_child(_make_embers(true))

	_title_glow = _make_title_label(COLOR_TITLE_GLOW)
	var glow_material := CanvasItemMaterial.new()
	glow_material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_title_glow.material = glow_material
	add_child(_title_glow)

	_title_label = _make_title_label(COLOR_TITLE)
	add_child(_title_label)

	_flourish = TextureRect.new()
	_flourish.texture = _art("title_flourish.png")
	_flourish.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_flourish.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_flourish.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_flourish)

	_menu_root = Control.new()
	_menu_root.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_menu_root)

	# Continue is only offered when a save exists — it leads the menu then, so a
	# returning player resumes with one press.
	_menu_buttons.clear()
	if _has_save:
		continue_button = _make_menu_button()
		continue_button.pressed.connect(_on_continue_pressed)
		_menu_root.add_child(continue_button)
		_menu_buttons.append(continue_button)

		# A small subtitle under Continue previews what will be resumed.
		_continue_subtitle = _make_caps_label(11, COLOR_HINT, 2)
		_continue_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_menu_root.add_child(_continue_subtitle)

	new_game_button = _make_menu_button()
	new_game_button.pressed.connect(_on_new_game_pressed)
	_menu_root.add_child(new_game_button)
	_menu_buttons.append(new_game_button)

	settings_button = _make_menu_button()
	settings_button.pressed.connect(_on_settings_pressed)
	_menu_root.add_child(settings_button)
	_menu_buttons.append(settings_button)

	# Vertical menu: arrows wrap around both ways across all visible entries.
	var count := _menu_buttons.size()
	for i in range(count):
		var button := _menu_buttons[i]
		var next_button := _menu_buttons[(i + 1) % count]
		var prev_button := _menu_buttons[(i - 1 + count) % count]
		button.focus_neighbor_bottom = button.get_path_to(next_button)
		button.focus_neighbor_top = button.get_path_to(prev_button)

	_menu_selection_player = AudioStreamPlayer.new()
	_menu_selection_player.name = "MenuSelectionPlayer"
	_menu_selection_player.stream = MENU_SELECTION_SFX
	_menu_selection_player.bus = SettingsManager.SFX_BUS_NAME
	add_child(_menu_selection_player)

	_hint_label = _make_caps_label(13, COLOR_HINT, 3)
	add_child(_hint_label)

	_version_label = _make_caps_label(12, COLOR_VERSION, 2)
	_version_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_child(_version_label)

	flash_label = UiKit.make_title("", 22, UiKit.COLOR_ACCENT)
	flash_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	flash_label.modulate.a = 0.0
	add_child(flash_label)

	var settings_layer := CanvasLayer.new()
	settings_layer.name = "SettingsLayer"
	settings_layer.layer = 46
	add_child(settings_layer)
	settings_overlay = SETTINGS_SCENE.instantiate() as SettingsPanel
	settings_overlay.name = "SettingsOverlay"
	settings_layer.add_child(settings_overlay)

	_intro_fade = ColorRect.new()
	_intro_fade.color = Color(0.008, 0.006, 0.03, 1.0)
	_intro_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_intro_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_intro_fade)

	_build_loading_overlay()

	_layout()

## Full-screen veil + status line shown while a save resumes (its network fetch
## + world build can take a moment). Bound to ChapterFlow.loading_status.
func _build_loading_overlay() -> void:
	var loading_layer := CanvasLayer.new()
	loading_layer.name = "LoadingLayer"
	loading_layer.layer = 48
	add_child(loading_layer)

	_loading_overlay = Control.new()
	_loading_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_loading_overlay.visible = false
	loading_layer.add_child(_loading_overlay)

	var veil := ColorRect.new()
	veil.color = Color(0.006, 0.006, 0.028, 0.92)
	veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_overlay.add_child(veil)

	_loading_label = UiKit.make_title("", 22, UiKit.COLOR_ACCENT)
	_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_loading_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_overlay.add_child(_loading_label)

func _art(file_name: String) -> Texture2D:
	var path := ART_DIR + file_name
	return load(path) as Texture2D if ResourceLoader.exists(path) else null

func _make_title_label(color: Color) -> Label:
	var label := Label.new()
	label.text = GAME_TITLE
	var variation := FontVariation.new()
	variation.base_font = UiKit.title_font()
	variation.variation_opentype = {"wght": 640}
	variation.spacing_glyph = 2
	label.add_theme_font_override("font", variation)
	label.add_theme_font_size_override("font_size", 54)
	label.add_theme_color_override("font_color", color)
	if color.a >= 0.9:
		label.add_theme_color_override("font_shadow_color", Color(0.02, 0.01, 0.0, 0.85))
		label.add_theme_constant_override("shadow_offset_x", 0)
		label.add_theme_constant_override("shadow_offset_y", 3)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func _make_caps_label(font_size: int, color: Color, spacing: int) -> Label:
	var label := Label.new()
	var variation := FontVariation.new()
	variation.base_font = UiKit.body_semibold_font()
	variation.spacing_glyph = spacing
	label.add_theme_font_override("font", variation)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func _make_menu_button() -> Button:
	var button := Button.new()
	button.flat = true
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = BTN_SIZE
	button.size = BTN_SIZE
	var empty := StyleBoxEmpty.new()
	for style in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(style, empty)

	var tex_idle := TextureRect.new()
	tex_idle.texture = _art("button_idle.png")
	tex_idle.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_idle.stretch_mode = TextureRect.STRETCH_SCALE
	tex_idle.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex_idle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(tex_idle)

	var tex_selected := TextureRect.new()
	tex_selected.texture = _art("button_selected.png")
	tex_selected.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_selected.stretch_mode = TextureRect.STRETCH_SCALE
	tex_selected.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex_selected.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tex_selected.modulate.a = 0.0
	button.add_child(tex_selected)

	var label := _make_caps_label(20, COLOR_BTN_IDLE, 4)
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	button.add_child(label)

	var soul_cursor := _make_soul_cursor()
	soul_cursor.visible = false
	button.add_child(soul_cursor)

	button.set_meta("tex_selected", tex_selected)
	button.set_meta("label", label)
	button.set_meta("cursor", soul_cursor)
	button.pivot_offset = BTN_SIZE * 0.5
	button.focus_entered.connect(_on_menu_button_focused.bind(button))
	button.focus_exited.connect(_refresh_menu_visuals.bind(true))
	button.mouse_entered.connect(button.grab_focus)
	return button

func _make_soul_cursor() -> Control:
	var soul := Control.new()
	soul.name = "SoulCursor"
	soul.size = Vector2(SOUL_CURSOR_SIZE, SOUL_CURSOR_SIZE)
	soul.pivot_offset = soul.size * 0.5
	soul.mouse_filter = Control.MOUSE_FILTER_IGNORE
	soul.z_index = 3

	var additive := CanvasItemMaterial.new()
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

	var halo := TextureRect.new()
	halo.name = "Halo"
	halo.texture = _make_soul_glow_texture(
		Color(0.72, 0.96, 1.0, 0.65),
		Color(0.38, 0.84, 1.0, 0.22),
	)
	halo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	halo.size = Vector2(52, 52)
	halo.position = Vector2(-7, -7)
	halo.material = additive
	halo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	soul.add_child(halo)

	var core := TextureRect.new()
	core.name = "Core"
	core.texture = _make_soul_glow_texture(
		Color(1.0, 1.0, 1.0, 1.0),
		Color(0.48, 0.91, 1.0, 0.82),
	)
	core.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	core.size = Vector2(18, 18)
	core.position = Vector2(10, 10)
	core.material = additive.duplicate()
	core.mouse_filter = Control.MOUSE_FILTER_IGNORE
	soul.add_child(core)

	var trail := CPUParticles2D.new()
	trail.name = "Trail"
	trail.position = soul.size * 0.5
	trail.amount = 12
	trail.lifetime = 0.9
	trail.local_coords = false
	trail.direction = Vector2(-1, 0)
	trail.spread = 34.0
	trail.gravity = Vector2(-4, -5)
	trail.initial_velocity_min = 7.0
	trail.initial_velocity_max = 18.0
	trail.scale_amount_min = 0.7
	trail.scale_amount_max = 1.6
	trail.color = Color(0.62, 0.93, 1.0, 0.58)
	soul.add_child(trail)
	return soul

func _make_soul_glow_texture(inner: Color, middle: Color) -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([inner, middle, Color(middle.r, middle.g, middle.b, 0.0)])
	gradient.offsets = PackedFloat32Array([0.0, 0.32, 1.0])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(0.5, 0.0)
	texture.width = 128
	texture.height = 128
	return texture

# ── Layout (native viewport units) ────────────────────────────────────────────

func _layout() -> void:
	var vp := get_viewport_rect().size
	var cx := vp.x * 0.5

	# The key visual is still: keep-aspect cover, centered. The art is authored
	# 16:9 like the viewport, so this is a 1:1 fill at the shipped resolution.
	if _bg.texture != null:
		var art := _bg.texture.get_size()
		var cover := maxf(vp.x / art.x, vp.y / art.y)
		_bg.size = art * cover
		_bg.position = ((vp - _bg.size) * 0.5).round()

	_title_label.size = Vector2(vp.x, 70)
	_title_label.position = Vector2(0, vp.y * 0.145)
	_title_glow.size = _title_label.size
	_title_glow.position = _title_label.position

	var flourish_size := Vector2(500, 50)
	if _flourish.texture != null:
		var aspect := float(_flourish.texture.get_height()) / float(_flourish.texture.get_width())
		flourish_size = Vector2(500, 500.0 * aspect)
	_flourish.size = flourish_size
	_flourish.position = Vector2(cx - flourish_size.x * 0.5, vp.y * 0.295)
	_flourish.pivot_offset = flourish_size * 0.5

	var count := _menu_buttons.size()
	var stack_height := BTN_SIZE.y * float(count) + BTN_GAP * float(maxi(count - 1, 0))
	# Keep the stack visually centered on the same axis regardless of how many
	# entries it has, so adding Continue doesn't shove the block off-balance.
	_menu_root.position = Vector2(cx - BTN_SIZE.x * 0.5, vp.y * 0.60 - stack_height * 0.5)
	_menu_root.size = Vector2(BTN_SIZE.x, stack_height)
	for i in range(count):
		var button := _menu_buttons[i]
		button.position = Vector2(0, float(i) * (BTN_SIZE.y + BTN_GAP))
		var soul_cursor := button.get_meta("cursor") as Control
		soul_cursor.position = Vector2(
			SOUL_CURSOR_OFFSET_X,
			(BTN_SIZE.y - SOUL_CURSOR_SIZE) * 0.5,
		)
	if _continue_subtitle != null and continue_button != null:
		_continue_subtitle.size = Vector2(BTN_SIZE.x, 16)
		_continue_subtitle.position = Vector2(0, continue_button.position.y + BTN_SIZE.y - 2.0)

	_hint_label.size = Vector2(vp.x, 20)
	_hint_label.position = Vector2(0, vp.y - 36)
	_version_label.size = Vector2(300, 18)
	_version_label.position = Vector2(20, vp.y - 34)

	flash_label.size = Vector2(vp.x, 34)
	flash_label.position = Vector2(0, vp.y * 0.845)

# ── Per-frame ambience ────────────────────────────────────────────────────────

func _process(delta: float) -> void:
	_time += delta

	_title_glow.modulate.a = 0.55 + 0.45 * sin(_time * 1.3)

	if _entrance_done:
		_hint_label.modulate.a = 0.62 + 0.38 * (sin(_time * 2.1) * 0.5 + 0.5)

	var focused := get_viewport().gui_get_focus_owner()
	if focused is Button and _menu_buttons.has(focused):
		var soul_cursor := focused.get_meta("cursor") as Control
		soul_cursor.position.x = SOUL_CURSOR_OFFSET_X + sin(_time * 4.2) * 3.5
		soul_cursor.modulate.a = 0.82 + 0.18 * sin(_time * 5.0)
		var pulse := 0.94 + 0.08 * (sin(_time * 5.0) * 0.5 + 0.5)
		soul_cursor.scale = Vector2(pulse, pulse)

	if flash_timer > 0.0:
		flash_timer = maxf(flash_timer - delta, 0.0)
		flash_label.modulate.a = minf(flash_timer * 3.0, 1.0)
	elif flash_label.modulate.a > 0.0:
		flash_label.modulate.a = maxf(flash_label.modulate.a - delta * 4.0, 0.0)

# ── Entrance choreography ────────────────────────────────────────────────────

func _play_entrance() -> void:
	var fade := create_tween()
	fade.tween_property(_intro_fade, "color:a", 0.0, 1.0).set_trans(Tween.TRANS_SINE)
	fade.tween_callback(_intro_fade.hide)

	var entrance_setups := [
		[_title_label, 0.35, Vector2(0, -16)],
		[_title_glow, 0.35, Vector2(0, -16)],
		[_flourish, 0.6, Vector2.ZERO],
	]
	# Menu buttons rise in order, each staggered slightly after the last.
	for i in range(_menu_buttons.size()):
		entrance_setups.append([_menu_buttons[i], 0.85 + 0.15 * float(i), Vector2(0, 20)])
	if _continue_subtitle != null:
		entrance_setups.append([_continue_subtitle, 0.95, Vector2(0, 20)])
	entrance_setups.append([_hint_label, 1.35, Vector2.ZERO])
	entrance_setups.append([_version_label, 1.35, Vector2.ZERO])
	for setup in entrance_setups:
		var node := setup[0] as Control
		var delay := setup[1] as float
		var offset := setup[2] as Vector2
		var base_position := node.position
		node.modulate.a = 0.0
		node.position = base_position + offset
		var tween := create_tween().set_parallel(true)
		tween.tween_property(node, "modulate:a", 1.0, 0.7).set_delay(delay).set_trans(Tween.TRANS_SINE)
		if offset != Vector2.ZERO:
			tween.tween_property(node, "position", base_position, 0.8) \
				.set_delay(delay).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	# The flourish blooms outward from its gem.
	_flourish.scale = Vector2(0.55, 0.9)
	var bloom := create_tween()
	bloom.tween_property(_flourish, "scale", Vector2.ONE, 0.9) \
		.set_delay(0.6).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	var finish := create_tween()
	finish.tween_interval(2.2)
	finish.tween_callback(func() -> void: _entrance_done = true)

# ── Menu state ────────────────────────────────────────────────────────────────

func _on_menu_button_focused(button: Button) -> void:
	if _focused_menu_button != null and _focused_menu_button != button:
		_menu_selection_player.play()
	_focused_menu_button = button
	_refresh_menu_visuals(true)

func _refresh_menu_visuals(animated: bool = true) -> void:
	for button in _menu_buttons:
		var active: bool = button.has_focus()
		var tex_selected := button.get_meta("tex_selected") as TextureRect
		var label := button.get_meta("label") as Label
		var soul_cursor := button.get_meta("cursor") as Control
		soul_cursor.visible = active
		var target_alpha := 1.0 if active else 0.0
		var target_color := COLOR_BTN_LIT if active else COLOR_BTN_IDLE
		var target_scale := Vector2(1.03, 1.03) if active else Vector2.ONE
		if animated:
			var tween := create_tween().set_parallel(true)
			tween.tween_property(tex_selected, "modulate:a", target_alpha, 0.16).set_trans(Tween.TRANS_SINE)
			tween.tween_property(label, "theme_override_colors/font_color", target_color, 0.16)
			tween.tween_property(button, "scale", target_scale, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		else:
			tex_selected.modulate.a = target_alpha
			label.add_theme_color_override("font_color", target_color)
			button.scale = target_scale

func _play_menu_confirmation() -> void:
	# Keep this one-shot on the SceneTree root so changing scenes cannot cut it off.
	var player := AudioStreamPlayer.new()
	player.name = "MenuConfirmPlayer"
	player.stream = MENU_CONFIRM_SFX
	player.bus = SettingsManager.SFX_BUS_NAME
	get_tree().root.add_child(player)
	player.finished.connect(player.queue_free)
	player.play()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and settings_overlay.visible:
		settings_overlay.close_panel()
		get_viewport().set_input_as_handled()

# ── Actions ───────────────────────────────────────────────────────────────────

func _on_continue_pressed() -> void:
	if is_loading_new_game or is_loading_continue:
		return
	is_loading_continue = true
	_play_menu_confirmation()
	_show_loading_overlay(SettingsManager.text("menu.loading_save"))
	# Stream the resume's progress into the overlay's status line.
	if not ChapterFlow.loading_status.is_connected(_on_continue_loading_status):
		ChapterFlow.loading_status.connect(_on_continue_loading_status)
	var result: Error = await ChapterFlow.continue_saved_game()
	if result == OK:
		return  # continue_saved_game already swapped in the saved zone's Main scene
	# Resume failed (stale/unreachable save) — recover to the menu with a message.
	if ChapterFlow.loading_status.is_connected(_on_continue_loading_status):
		ChapterFlow.loading_status.disconnect(_on_continue_loading_status)
	_hide_loading_overlay()
	is_loading_continue = false
	_show_flash(SettingsManager.text("menu.continue_failed"))

func _on_continue_loading_status(message: String) -> void:
	if _loading_label != null:
		_loading_label.text = message

func _show_loading_overlay(message: String) -> void:
	if _loading_overlay == null:
		return
	_loading_label.text = message
	_loading_overlay.visible = true
	_loading_overlay.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(_loading_overlay, "modulate:a", 1.0, 0.25)

func _hide_loading_overlay() -> void:
	if _loading_overlay != null:
		_loading_overlay.visible = false

func _on_new_game_pressed() -> void:
	if is_loading_new_game or is_loading_continue:
		return
	_play_menu_confirmation()
	# The world-gacha (reincarnation) scene owns the whole new-game flow now:
	# candidate fetch, the goddess searching state, world choice, and loading.
	print("[StartScene] New Game pressed — entering the reincarnation sanctuary")
	is_loading_new_game = true
	get_tree().change_scene_to_file("res://scenes/ui/WorldGachaScene.tscn")

func _on_settings_pressed() -> void:
	if is_loading_new_game or is_loading_continue:
		return
	_play_menu_confirmation()
	settings_overlay.open_panel()

func _on_settings_panel_closed() -> void:
	settings_button.grab_focus()

func _show_flash(message: String) -> void:
	flash_label.text = message
	flash_label.modulate.a = 1.0
	flash_timer = 1.8

# ── Localization ─────────────────────────────────────────────────────────────

func _refresh_localized_copy() -> void:
	if continue_button != null:
		(continue_button.get_meta("label") as Label).text = SettingsManager.text("menu.continue")
	if _continue_subtitle != null:
		_continue_subtitle.text = _continue_subtitle_text()
	(new_game_button.get_meta("label") as Label).text = SettingsManager.text("menu.new_game")
	(settings_button.get_meta("label") as Label).text = SettingsManager.text("menu.settings")
	_hint_label.text = SettingsManager.text("menu.hint")
	_version_label.text = VERSION_TEXT


## Human-readable preview of the pending resume — chapter + when it was saved.
func _continue_subtitle_text() -> String:
	var snapshot: Dictionary = SaveManager.peek()
	if snapshot.is_empty():
		return ""
	var parts: Array[String] = []
	var flow_data: Dictionary = snapshot.get("flow", {}) as Dictionary
	var chapter_num := int(flow_data.get("chapter_number", 0))
	if chapter_num > 0:
		parts.append("%s %d" % [SettingsManager.text("menu.chapter_label"), chapter_num])
	var saved_at := str(snapshot.get("saved_at", ""))
	if saved_at.length() >= 16:
		# "2026-07-23T14:05:33" -> "2026-07-23 14:05"
		parts.append(saved_at.substr(0, 16).replace("T", " "))
	return "  ·  ".join(parts)

func _on_language_changed(_locale: String) -> void:
	_refresh_localized_copy()

# ── Ambient builders ─────────────────────────────────────────────────────────

## Rising light motes, native-resolution tuning of the intro slides' embers.
## far=false: bright gold foreground sparks; far=true: faint cyan drift layer.
func _make_embers(far: bool) -> CPUParticles2D:
	var embers := CPUParticles2D.new()
	var vp := get_viewport_rect().size
	embers.position = Vector2(vp.x * 0.5, vp.y + 12.0)
	embers.amount = 18 if far else 30
	embers.lifetime = 11.0 if far else 8.0
	embers.preprocess = 10.0
	embers.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	embers.emission_rect_extents = Vector2(vp.x * 0.55, 6.0)
	embers.direction = Vector2(0, -1)
	embers.spread = 16.0
	embers.gravity = Vector2(0, -14.0)
	embers.initial_velocity_min = 16.0 if far else 30.0
	embers.initial_velocity_max = 34.0 if far else 74.0
	embers.scale_amount_min = 1.2 if far else 1.5
	embers.scale_amount_max = 2.4 if far else 3.4
	embers.color = Color(0.62, 0.88, 0.95, 0.20) if far else Color(1.0, 0.80, 0.44, 0.55)
	return embers

## Soft radial vignette rendered once into a texture (dark corners, clear center).
func _make_vignette_texture() -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([
		Color(0, 0, 0, 0.0), Color(0.01, 0.008, 0.04, 0.05), Color(0.01, 0.008, 0.04, 0.42),
	])
	gradient.offsets = PackedFloat32Array([0.0, 0.62, 1.0])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(0.5, -0.12)
	texture.width = 512
	texture.height = 288
	return texture
