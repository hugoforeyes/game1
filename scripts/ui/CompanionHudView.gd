extends CanvasLayer
## Companion call-buttons: a vertical column of circular portraits stacked
## directly ABOVE the pause/gear shortcut, one per NPC currently travelling with
## the player (companions first, protected escorts after). Clicking one opens a
## real conversation with that follower — the same select-flow ChatBox an NPC in
## the world uses. Hovering reveals a gold name plaque with a talk badge.
##
## Art: companion_hud_v1 (ornate gold ring with a sapphire crown, idle + lit).
## The ring is a donut, so the portrait is masked to a circle and drawn beneath.
## Every texture is optional — missing art degrades to a procedural gold disc.

const ChatBoxScene := preload("res://scenes/ui/ChatBox.tscn")

const ART_DIR := "res://assets/ui/companion_hud_v1/"
# Mirrors HudShortcutsView so the column lines up with the shortcut row exactly.
const SHORTCUT_BUTTON := 58.0
const SHORTCUT_MARGIN_RIGHT := 16.0
const SHORTCUT_MARGIN_BOTTOM := 14.0

const SIZE := 62.0            # ring outer diameter
const ITEM_GAP := 12.0        # vertical space between companion buttons
const COLUMN_BOTTOM_GAP := 18.0  # space above the shortcut row
const PORTRAIT_INSET := 9.0   # how far the portrait sits inside the gold band
const PLAQUE_HEIGHT := 30.0
const PLAQUE_GAP := 10.0

# Circular mask for the square portrait crop, with a soft antialiased edge.
# MULTIPLY into COLOR rather than overwriting it: COLOR arrives carrying the
# node's own color/modulate, and a ColorRect's TEXTURE is plain white — assigning
# the sample directly would paint every backing disc white.
const CIRCLE_SHADER_CODE := """
shader_type canvas_item;
void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	float r = length(UV - vec2(0.5));
	tex.a *= smoothstep(0.5, 0.46, r);
	COLOR *= tex;
}
"""

var _root: Control
var _buttons: Array[Dictionary] = []
var _shown_ids: Array[String] = []
var _circle_material: ShaderMaterial
var _hovered_id: String = ""


func _ready() -> void:
	layer = 44  # just above HudShortcutsView (43)
	add_to_group("companion_hud")
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	var shader := Shader.new()
	shader.code = CIRCLE_SHADER_CODE
	_circle_material = ShaderMaterial.new()
	_circle_material.shader = shader

	for signal_name in ["member_joined", "member_left", "escort_joined", "escort_left"]:
		if PartyManager.has_signal(signal_name):
			PartyManager.connect(signal_name, _on_party_changed)
	_rebuild()


func _on_party_changed(_npc_id: String) -> void:
	# Deferred: the roster mutates before the follower node exists.
	_rebuild.call_deferred()


func _process(_delta: float) -> void:
	# The column belongs to the exploration HUD — hide it behind any blocking
	# screen (dialogue, journal, battle, pause...), exactly like the shortcuts,
	# and while an off-screen vignette owns the camera.
	_root.visible = not GameManager.ui_blocking_input \
		and not WorldInteractionManager.is_scenario_locked()
	# Zone changes swap who is actually following; poll the cheap id list.
	if _current_follower_ids() != _shown_ids:
		_rebuild()


func _current_follower_ids() -> Array[String]:
	var zone_id := str(GameManager.get_scene_context().get("zone_id", ""))
	var ids: Array[String] = []
	for raw_id in PartyManager.follower_ids_for_zone(zone_id):
		var npc_id := str(raw_id)
		if NarrativeState.should_hide_actor(npc_id):
			continue
		ids.append(npc_id)
	return ids


# ── construction ──────────────────────────────────────────────────────────────


func _rebuild() -> void:
	for child in _root.get_children():
		child.queue_free()
	_buttons.clear()
	_hovered_id = ""
	_shown_ids = _current_follower_ids()

	var viewport := _root.get_viewport_rect().size
	# The shortcut row's top edge — the column grows upward from just above it.
	var row_top := viewport.y - SHORTCUT_MARGIN_BOTTOM - SHORTCUT_BUTTON - 14.0
	var x := viewport.x - SHORTCUT_MARGIN_RIGHT - SIZE

	for index in range(_shown_ids.size()):
		# Index 0 sits closest to the gear so existing buttons never shift when
		# another companion joins — the column only grows upward.
		var y := row_top - COLUMN_BOTTOM_GAP - SIZE - float(index) * (SIZE + ITEM_GAP)
		_root.add_child(_make_button(_shown_ids[index], Vector2(x, y)))


func _make_button(npc_id: String, position: Vector2) -> Control:
	var button := Control.new()
	button.position = position
	button.size = Vector2(SIZE, SIZE)
	button.pivot_offset = button.size * 0.5
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	# Portrait, masked to a circle, beneath the ring's hole.
	var portrait := _make_portrait(npc_id)
	if portrait != null:
		button.add_child(portrait)

	var ring_idle := _make_texture("ring_idle.png", Rect2(Vector2.ZERO, button.size))
	var ring_active := _make_texture("ring_active.png", Rect2(Vector2.ZERO, button.size))
	if ring_idle != null and ring_active != null:
		ring_idle.name = "RingIdle"
		ring_active.name = "RingActive"
		ring_active.visible = false
		button.add_child(ring_idle)
		button.add_child(ring_active)
	else:
		# Procedural fallback ring: gold circle over navy glass.
		var disc := Panel.new()
		disc.name = "RingFallback"
		disc.size = button.size
		disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
		disc.add_theme_stylebox_override("panel", _fallback_ring_style(false))
		button.add_child(disc)

	# Name plaque + talk badge, revealed on hover to the LEFT of the ring.
	var plaque := _make_plaque(npc_id)
	plaque.name = "Plaque"
	plaque.visible = false
	button.add_child(plaque)

	button.mouse_entered.connect(_on_button_hover.bind(npc_id, button, true))
	button.mouse_exited.connect(_on_button_hover.bind(npc_id, button, false))
	button.gui_input.connect(_on_button_gui_input.bind(npc_id, button))

	_buttons.append({"npc_id": npc_id, "root": button})
	return button


func _make_portrait(npc_id: String) -> Control:
	var texture := _portrait_texture(npc_id)
	var holder := Control.new()
	holder.name = "Portrait"
	holder.position = Vector2(PORTRAIT_INSET, PORTRAIT_INSET)
	holder.size = Vector2(SIZE - PORTRAIT_INSET * 2.0, SIZE - PORTRAIT_INSET * 2.0)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# Dark backing so a transparent/short portrait still reads as a filled disc.
	var backing := ColorRect.new()
	backing.color = Color(0.035, 0.055, 0.11, 1.0)
	backing.size = holder.size
	backing.material = _circle_material
	backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(backing)

	if texture != null:
		var face := TextureRect.new()
		face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		face.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		face.size = holder.size
		face.texture = texture
		face.material = _circle_material
		face.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(face)
	else:
		# No art yet: the follower's initial, centered.
		var initial := UiKit.make_title(_display_name(npc_id).substr(0, 1).to_upper(), 22,
			Color(0.99, 0.87, 0.55, 0.92))
		initial.size = holder.size
		initial.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		initial.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		holder.add_child(initial)
	return holder


## The follower's happy-face portrait, else the down-facing idle frame cropped
## out of their 4x4 overworld walk sheet.
func _portrait_texture(npc_id: String) -> Texture2D:
	var portrait: Texture2D = PartyManager.follower_portrait(npc_id)
	if portrait != null:
		return portrait
	var sheet: Texture2D = PartyManager.travelling_texture(npc_id)
	if sheet == null:
		return null
	var frame := minf(float(sheet.get_width()) / 4.0, float(sheet.get_height()) / 4.0)
	if frame <= 0.0:
		return null
	var atlas := AtlasTexture.new()
	atlas.atlas = sheet
	# Tighten onto the head/torso of the first idle frame rather than the feet.
	atlas.region = Rect2(frame * 0.18, 0.0, frame * 0.64, frame * 0.64)
	return atlas


func _make_plaque(npc_id: String) -> Control:
	var label_text := _display_name(npc_id)
	var font := UiKit.body_semibold_font()
	var text_width := 90.0
	if font != null:
		text_width = clampf(font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13).x, 60.0, 170.0)
	var badge_room := 26.0
	var plaque_width := text_width + 44.0 + badge_room

	var plaque := Control.new()
	plaque.size = Vector2(plaque_width, PLAQUE_HEIGHT)
	plaque.position = Vector2(-plaque_width - PLAQUE_GAP, (SIZE - PLAQUE_HEIGHT) * 0.5)
	plaque.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var backing := _make_texture("name_plaque.png", Rect2(Vector2.ZERO, plaque.size))
	if backing != null:
		plaque.add_child(backing)
	else:
		var panel := Panel.new()
		panel.size = plaque.size
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.020, 0.040, 0.09, 0.94)
		style.border_color = Color(0.78, 0.60, 0.26, 0.9)
		style.set_border_width_all(1)
		style.set_corner_radius_all(int(PLAQUE_HEIGHT * 0.5))
		panel.add_theme_stylebox_override("panel", style)
		plaque.add_child(panel)

	var name_label := UiKit.make_label_strong(label_text, 13, Color(0.99, 0.90, 0.66, 1.0))
	name_label.position = Vector2(18.0, 0.0)
	name_label.size = Vector2(text_width, PLAQUE_HEIGHT)
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.clip_text = true
	plaque.add_child(name_label)

	var badge := _make_texture("talk_badge.png",
		Rect2(Vector2(18.0 + text_width + 6.0, (PLAQUE_HEIGHT - 15.0) * 0.5), Vector2(17.0, 15.0)))
	if badge != null:
		badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		plaque.add_child(badge)
	return plaque


func _make_texture(file_name: String, rect: Rect2) -> TextureRect:
	var path := ART_DIR + file_name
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


func _fallback_ring_style(lit: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0)
	style.border_color = Color(1.0, 0.82, 0.38, 1.0) if lit else Color(0.78, 0.60, 0.26, 0.85)
	style.set_border_width_all(3 if lit else 2)
	style.set_corner_radius_all(int(SIZE * 0.5))
	if lit:
		style.shadow_color = Color(1.0, 0.68, 0.2, 0.35)
		style.shadow_size = 10
	return style


func _display_name(npc_id: String) -> String:
	var display := PartyManager.follower_name(npc_id).strip_edges()
	return display if not display.is_empty() else npc_id


# ── interaction ───────────────────────────────────────────────────────────────


func _on_button_hover(npc_id: String, button: Control, entered: bool) -> void:
	if not is_instance_valid(button):
		return
	if entered and _hovered_id != npc_id:
		AudioManager.play("ui_move")
	_hovered_id = npc_id if entered else ""

	var plaque := button.get_node_or_null("Plaque")
	if plaque != null:
		(plaque as Control).visible = entered
	var ring_idle := button.get_node_or_null("RingIdle")
	var ring_active := button.get_node_or_null("RingActive")
	if ring_idle != null and ring_active != null:
		(ring_idle as Control).visible = not entered
		(ring_active as Control).visible = entered
	var fallback := button.get_node_or_null("RingFallback")
	if fallback != null:
		(fallback as Panel).add_theme_stylebox_override("panel", _fallback_ring_style(entered))

	var tween := create_tween()
	tween.tween_property(button, "scale", Vector2(1.08, 1.08) if entered else Vector2.ONE, 0.14) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _on_button_gui_input(event: InputEvent, npc_id: String, button: Control) -> void:
	if not (event is InputEventMouseButton) or not event.is_pressed():
		return
	if (event as InputEventMouseButton).button_index != MOUSE_BUTTON_LEFT:
		return
	button.get_viewport().set_input_as_handled()
	open_conversation(npc_id)


## Open a full conversation with a follower, reusing the exact select-flow the
## world's NPCs use (story stage merged with the evergreen world tree). Public so
## QA can drive it without synthesizing mouse events.
func open_conversation(npc_id: String) -> void:
	if GameManager.ui_blocking_input or WorldInteractionManager.is_scenario_locked():
		return
	AudioManager.play("ui_select")
	var npc_data: Dictionary = PartyManager.npc_data_for(npc_id)
	if npc_data.is_empty():
		return

	var chatbox: Node = ChatBoxScene.instantiate()
	get_tree().root.add_child(chatbox)

	# Frame the pair like a world conversation when the follower is on-screen.
	var world_main: Node = get_tree().get_first_node_in_group("world_main")
	if world_main != null and chatbox.has_method("stage_camera_for_conversation"):
		var player: Node2D = world_main.get("player") as Node2D
		var follower: Node2D = null
		if world_main.has_method("_follower_for"):
			follower = world_main.call("_follower_for", npc_id) as Node2D
		if player != null and follower != null:
			chatbox.stage_camera_for_conversation(player, follower)

	var active_tree: Dictionary = DialogueAssembler.build_active_tree(npc_data)
	if not active_tree.is_empty():
		chatbox.open_tree(str(npc_data.get("name", _display_name(npc_id))), npc_data, active_tree)
	else:
		# Packages with no authored tree fall back to free chat, like NPCController.
		chatbox.open(str(npc_data.get("name", _display_name(npc_id))), npc_data, npc_id, "")
		QuestManager.notify_npc_talked(npc_id)
