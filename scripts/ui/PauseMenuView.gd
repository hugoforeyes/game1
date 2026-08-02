extends CanvasLayer
## In-game pause menu (ESC or the HUD gear button): Resume / Save / Settings /
## Quit-to-main-menu. Follows the pause_v1 mockup — a narrow vertical navy-glass
## panel with gold filigree over a dimmed world. Reuses the shared SettingsPanel
## component for the settings screen; language changes made there re-import the
## current zone so the BE localization overlay applies immediately.

const SettingsPanelScene := preload("res://scenes/ui/SettingsPanel.tscn")

const PAUSE_DIR := "res://assets/ui/pause_v1/"
const VIEW_SIZE := Vector2(1024.0, 576.0)
const PANEL_SIZE := Vector2(360.0, 484.0)
# Matches the baked plate aspect (711x116) so corner filigree never distorts.
const BUTTON_SIZE := Vector2(288.0, 47.0)
const BUTTON_START_Y := 128.0
const BUTTON_GAP := 66.0
const SAVE_FLASH_SECONDS := 1.4

var _main: Node = null
var _open := false
var _root: Control
var _panel: Control
var _buttons: Array[Dictionary] = []
var _selected := 0
var _quit_armed := false
var _save_flash_tween: Tween = null
var _settings_panel: Control = null
var _language_at_settings_open := ""


func _ready() -> void:
	layer = 94
	add_to_group("pause_menu")
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)
	_build()


func setup(main: Node) -> void:
	_main = main


# ── open / close ──────────────────────────────────────────────────────────────


func open_menu() -> void:
	if _open or GameManager.ui_blocking_input \
			or WorldInteractionManager.is_scenario_locked():
		return
	if _main != null and _main.has_method("is_battle_active") and _main.is_battle_active():
		return
	_open = true
	_quit_armed = false
	_selected = 0
	GameManager.ui_blocking_input = true
	AudioManager.play("cloth", -3.0)
	AudioManager.play("ui_open")
	_refresh_copy()
	_refresh_selection()
	_root.visible = true
	_panel.pivot_offset = PANEL_SIZE * 0.5
	_panel.modulate.a = 0.0
	_panel.scale = Vector2(0.96, 0.96)
	var tween := create_tween().set_parallel(true)
	tween.tween_property(_panel, "modulate:a", 1.0, 0.16).set_ease(Tween.EASE_OUT)
	tween.tween_property(_panel, "scale", Vector2.ONE, 0.2) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func close_menu() -> void:
	if not _open:
		return
	_open = false
	_root.visible = false
	GameManager.ui_blocking_input = false
	AudioManager.play("ui_close")


# ── construction ──────────────────────────────────────────────────────────────


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.006, 0.012, 0.035, 0.82)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	_panel = Control.new()
	_panel.position = ((VIEW_SIZE - PANEL_SIZE) * 0.5).round()
	_panel.size = PANEL_SIZE
	_root.add_child(_panel)

	var frame := _panel_frame()
	_panel.add_child(frame)

	var title := UiKit.make_title("", 30, Color(0.99, 0.86, 0.55, 1.0))
	title.name = "Title"
	title.position = Vector2(0.0, 34.0)
	title.size = Vector2(PANEL_SIZE.x, 40.0)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_panel.add_child(title)

	var divider := _make_texture("divider.png", Rect2(80.0, 84.0, PANEL_SIZE.x - 160.0, 26.0))
	if divider != null:
		divider.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if divider == null:
		var hairline := ColorRect.new()
		hairline.color = Color(0.78, 0.60, 0.26, 0.55)
		hairline.position = Vector2(80.0, 96.0)
		hairline.size = Vector2(PANEL_SIZE.x - 160.0, 1.0)
		hairline.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_panel.add_child(hairline)
	else:
		_panel.add_child(divider)

	for index in range(4):
		_panel.add_child(_make_button(index))

	var hint := UiKit.make_label("", 11, Color(0.84, 0.75, 0.55, 0.78))
	hint.name = "Hint"
	hint.position = Vector2(0.0, PANEL_SIZE.y - 62.0)
	hint.size = Vector2(PANEL_SIZE.x, 18.0)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_panel.add_child(hint)


func _panel_frame() -> Control:
	var frame_path := PAUSE_DIR + "panel_frame.png"
	if ResourceLoader.exists(frame_path):
		return _ornate_frame(load(frame_path) as Texture2D, PANEL_SIZE, 0.16, 58.0)
	# Procedural fallback: navy glass + gold border, same family as SettingsPanel.
	var backing := Panel.new()
	backing.size = PANEL_SIZE
	backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.012, 0.025, 0.065, 0.96)
	style.border_color = Color(0.78, 0.60, 0.26, 0.9)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.55)
	style.shadow_size = 18
	backing.add_theme_stylebox_override("panel", style)
	return backing


## Local clone of UiKit.make_ornate_frame for a non-kit-dir texture: slices the
## frame into 9 regions, draws corners at a fixed design size, stretches rails
## and center (per-view duplication is this codebase's convention).
func _ornate_frame(texture: Texture2D, size: Vector2, corner_frac: float, corner_px: float) -> Control:
	var root := Control.new()
	root.size = size
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tw := float(texture.get_width())
	var th := float(texture.get_height())
	var margin := minf(tw, th) * corner_frac
	var corner := minf(corner_px, minf(size.x, size.y) * 0.42)
	var xs := [0.0, margin, tw - margin, tw]
	var ys := [0.0, margin, th - margin, th]
	var dx := [0.0, corner, size.x - corner, size.x]
	var dy := [0.0, corner, size.y - corner, size.y]
	for row in range(3):
		for col in range(3):
			var src := Rect2(xs[col], ys[row], xs[col + 1] - xs[col], ys[row + 1] - ys[row])
			var dst := Rect2(dx[col], dy[row], dx[col + 1] - dx[col], dy[row + 1] - dy[row])
			if dst.size.x <= 0.0 or dst.size.y <= 0.0:
				continue
			var atlas := AtlasTexture.new()
			atlas.atlas = texture
			atlas.region = src
			var piece := TextureRect.new()
			piece.texture = atlas
			piece.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			piece.stretch_mode = TextureRect.STRETCH_SCALE
			piece.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			piece.position = dst.position.round()
			piece.size = dst.size.round() + Vector2(0.5, 0.5)
			piece.mouse_filter = Control.MOUSE_FILTER_IGNORE
			root.add_child(piece)
	return root


func _make_button(index: int) -> Control:
	var button := Control.new()
	button.position = Vector2((PANEL_SIZE.x - BUTTON_SIZE.x) * 0.5, BUTTON_START_Y + BUTTON_GAP * float(index))
	button.size = BUTTON_SIZE
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	var idle := _make_texture("button_idle.png", Rect2(Vector2.ZERO, BUTTON_SIZE))
	var selected := _make_texture("button_selected.png", Rect2(Vector2.ZERO, BUTTON_SIZE))
	if idle == null or selected == null:
		idle = null
		selected = null
		var plate := Panel.new()
		plate.name = "PlateFallback"
		plate.size = BUTTON_SIZE
		plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
		plate.add_theme_stylebox_override("panel", _plate_style(false))
		button.add_child(plate)
	else:
		idle.name = "PlateIdle"
		selected.name = "PlateSelected"
		selected.visible = false
		button.add_child(idle)
		button.add_child(selected)

	var label := UiKit.make_label_strong("", 16, Color(0.91, 0.86, 0.72, 0.92))
	label.name = "Label"
	label.size = BUTTON_SIZE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(label)

	button.gui_input.connect(_on_button_gui_input.bind(index))
	button.mouse_entered.connect(func() -> void:
		if _open and _selected != index:
			_set_selected(index))
	_buttons.append({"root": button, "label": label})
	return button


func _plate_style(lit: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.020, 0.045, 0.10, 0.92) if not lit else Color(0.10, 0.12, 0.05, 0.95)
	style.border_color = Color(0.62, 0.48, 0.22, 0.75) if not lit else Color(1.0, 0.82, 0.38, 1.0)
	style.set_border_width_all(1 if not lit else 2)
	style.set_corner_radius_all(4)
	if lit:
		style.shadow_color = Color(1.0, 0.68, 0.2, 0.30)
		style.shadow_size = 9
	return style


func _make_texture(file_name: String, rect: Rect2) -> TextureRect:
	var path := PAUSE_DIR + file_name
	if not ResourceLoader.exists(path):
		return null
	var node := TextureRect.new()
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.stretch_mode = TextureRect.STRETCH_SCALE
	node.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	node.texture = load(path)
	node.position = rect.position
	node.size = rect.size
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return node


# ── copy / selection ──────────────────────────────────────────────────────────


func _refresh_copy() -> void:
	(_panel.get_node("Title") as Label).text = SettingsManager.text("pause.title")
	(_panel.get_node("Hint") as Label).text = SettingsManager.text("pause.hint")
	var keys := ["pause.resume", "pause.save", "pause.settings", "pause.quit"]
	for index in range(_buttons.size()):
		(_buttons[index]["label"] as Label).text = SettingsManager.text(keys[index])


func _set_selected(index: int) -> void:
	if index == _selected:
		return
	if _quit_armed:
		_disarm_quit()
	_selected = index
	AudioManager.play("ui_move")
	_refresh_selection()


func _refresh_selection() -> void:
	for index in range(_buttons.size()):
		var button := _buttons[index]["root"] as Control
		var lit := index == _selected
		var idle := button.get_node_or_null("PlateIdle")
		var selected := button.get_node_or_null("PlateSelected")
		if idle != null and selected != null:
			(idle as Control).visible = not lit
			(selected as Control).visible = lit
			# The two baked plates are near-twins; a warm boost vs a cool dim
			# makes the cursor unmistakable at a glance.
			(selected as CanvasItem).modulate = Color(1.32, 1.22, 0.94, 1.0)
			(idle as CanvasItem).modulate = Color(0.78, 0.80, 0.86, 0.92)
		var fallback := button.get_node_or_null("PlateFallback")
		if fallback != null:
			(fallback as Panel).add_theme_stylebox_override("panel", _plate_style(lit))
		(_buttons[index]["label"] as Label).add_theme_color_override(
			"font_color",
			Color(1.0, 0.91, 0.64, 1.0) if lit else Color(0.82, 0.78, 0.68, 0.78),
		)


# ── input ─────────────────────────────────────────────────────────────────────


func _unhandled_input(event: InputEvent) -> void:
	if _settings_panel != null and is_instance_valid(_settings_panel) and _settings_panel.visible:
		return  # SettingsPanel owns input while it is on stage
	if not _open:
		if event.is_action_pressed("ui_cancel"):
			if GameManager.ui_blocking_input:
				return
			if _main != null and _main.has_method("is_battle_active") and _main.is_battle_active():
				return
			open_menu()
			get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("ui_cancel"):
		if _quit_armed:
			_disarm_quit()
		else:
			close_menu()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		_set_selected((_selected + 1) % _buttons.size())
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up"):
		_set_selected((_selected - 1 + _buttons.size()) % _buttons.size())
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		_activate(_selected)
		get_viewport().set_input_as_handled()


func _on_button_gui_input(event: InputEvent, index: int) -> void:
	if not _open:
		return
	if event is InputEventMouseButton and event.is_pressed() \
			and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		if _selected != index:
			_set_selected(index)
		_activate(index)
		(_buttons[index]["root"] as Control).get_viewport().set_input_as_handled()


# ── actions ───────────────────────────────────────────────────────────────────


func _activate(index: int) -> void:
	match index:
		0:
			AudioManager.play("ui_select")
			close_menu()
		1:
			_save_game()
		2:
			AudioManager.play("ui_select")
			_open_settings()
		3:
			_quit_to_menu()


func _save_game() -> void:
	SaveManager.save()
	AudioManager.play("ui_confirm")
	AudioManager.play("book_place")
	var label := _buttons[1]["label"] as Label
	if _save_flash_tween != null and _save_flash_tween.is_valid():
		_save_flash_tween.kill()
	label.text = SettingsManager.text("pause.saved")
	label.add_theme_color_override("font_color", Color(0.62, 0.95, 0.62, 1.0))
	_save_flash_tween = create_tween()
	_save_flash_tween.tween_interval(SAVE_FLASH_SECONDS)
	_save_flash_tween.tween_callback(func() -> void:
		label.text = SettingsManager.text("pause.save")
		_refresh_selection())


func _open_settings() -> void:
	if _settings_panel == null or not is_instance_valid(_settings_panel):
		_settings_panel = SettingsPanelScene.instantiate()
		add_child(_settings_panel)
		_settings_panel.close_requested.connect(_on_settings_closed)
	_language_at_settings_open = SettingsManager.language
	_panel.visible = false
	_settings_panel.open_panel()


func _on_settings_closed() -> void:
	_panel.visible = true
	_refresh_copy()
	if SettingsManager.language == _language_at_settings_open:
		return
	# The language changed: re-import the current zone so the BE localization
	# overlay rewrites NPC/dialogue/object text in the new locale.
	if ChapterFlow.active:
		close_menu()
		ChapterFlow.enter_current_zone()


func _quit_to_menu() -> void:
	if not _quit_armed:
		_quit_armed = true
		AudioManager.play("ui_confirm")
		(_buttons[3]["label"] as Label).text = SettingsManager.text("pause.quit_confirm")
		(_buttons[3]["label"] as Label).add_theme_font_size_override("font_size", 12)
		return
	# Progress is preserved: one explicit save on the way out.
	SaveManager.save()
	AudioManager.play("ui_back")
	AudioManager.play("travel")
	MusicManager.fade_out(0.4)
	GameManager.ui_blocking_input = false
	get_tree().change_scene_to_file("res://scenes/ui/StartScene.tscn")


func _disarm_quit() -> void:
	_quit_armed = false
	AudioManager.play("ui_back")
	var label := _buttons[3]["label"] as Label
	label.text = SettingsManager.text("pause.quit")
	label.add_theme_font_size_override("font_size", 16)
