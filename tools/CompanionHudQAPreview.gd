extends Node
## QA for the companion talk-buttons HUD: boots the REAL Main.tscn standalone,
## seeds PartyManager with two followers, and asserts the column builds, tracks
## joins/leaves, hides behind blocking UI, and opens a real ChatBox on click.
## Run: godot --headless --path GameV1 res://tools/CompanionHudQAPreview.tscn

const MainScene := preload("res://scenes/world/Main.tscn")

var _failures: Array[String] = []


func _check(condition: bool, label: String) -> void:
	if condition:
		print("PASS: " + label)
	else:
		_failures.append(label)
		print("FAIL: " + label)


func _seed_party() -> void:
	# Minimal roster shaped like public_party's companions, with a dialogue tree
	# so the click path exercises the real select-flow (not the LLM fallback).
	PartyManager.companions = {
		"npc_lyra": {"id": "npc_lyra", "name": "Lyra", "role": "Cung thủ"},
		"npc_bren": {"id": "npc_bren", "name": "Bren", "role": "Hiệp sĩ"},
	}
	PartyManager.active_members = {"npc_lyra": true, "npc_bren": true}
	for npc_id in ["npc_lyra", "npc_bren"]:
		PartyManager.cache_npc_data(npc_id, {
			"id": npc_id,
			"name": PartyManager.companion_name(npc_id),
			"world_dialogue": {
				"nodes": [{
					"id": "root",
					"npc_line": "Ta vẫn đi cùng ngươi.",
					"options": [{"player_text": "Tốt.", "goto": "__end__"}],
				}],
			},
		})


func _ready() -> void:
	_seed_party()

	var main: Node = MainScene.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	var hud: CanvasLayer = get_tree().get_first_node_in_group("companion_hud")
	_check(hud != null, "companion HUD mounted by Main")
	if hud == null:
		_finish()
		return

	# ── one button per follower ──
	var buttons: Array = hud.get("_buttons")
	_check(buttons.size() == 2, "one button per follower (got %d)" % buttons.size())

	# ── stacked above the shortcut row, right-aligned, growing upward ──
	if buttons.size() == 2:
		var first: Control = buttons[0]["root"]
		var second: Control = buttons[1]["root"]
		var viewport := (hud.get("_root") as Control).get_viewport_rect().size
		var row_top := viewport.y - 14.0 - 58.0 - 14.0
		_check(first.position.y + 62.0 <= row_top, "column sits above the shortcut row")
		_check(second.position.y < first.position.y, "column grows upward")
		_check(is_equal_approx(first.position.x, second.position.x), "column is right-aligned")
		_check(is_equal_approx(first.position.x + 62.0, viewport.x - 16.0),
			"column right edge matches the gear button")

	# ── hover reveals the name plaque ──
	if buttons.size() > 0:
		var button: Control = buttons[0]["root"]
		var plaque: Control = button.get_node_or_null("Plaque")
		_check(plaque != null and not plaque.visible, "plaque hidden until hover")
		hud._on_button_hover(str(buttons[0]["npc_id"]), button, true)
		_check(plaque != null and plaque.visible, "hover reveals the name plaque")
		hud._on_button_hover(str(buttons[0]["npc_id"]), button, false)
		_check(plaque != null and not plaque.visible, "plaque hides again on exit")

	# ── clicking opens a real conversation ──
	GameManager.ui_blocking_input = false
	hud.open_conversation("npc_lyra")
	await get_tree().process_frame
	var chatbox := _find_chatbox()
	_check(chatbox != null, "clicking a companion opens a ChatBox")
	if chatbox != null:
		chatbox.queue_free()
		await get_tree().process_frame
	GameManager.ui_blocking_input = false

	# ── the column follows the roster ──
	PartyManager.active_members.erase("npc_bren")
	hud._rebuild()
	_check((hud.get("_buttons") as Array).size() == 1, "a leaving companion drops its button")
	PartyManager.active_members["npc_bren"] = true
	hud._rebuild()
	_check((hud.get("_buttons") as Array).size() == 2, "a joining companion adds its button")

	# ── hidden behind blocking UI ──
	GameManager.ui_blocking_input = true
	await get_tree().process_frame
	_check(not (hud.get("_root") as Control).visible, "column hides behind blocking UI")
	GameManager.ui_blocking_input = false
	await get_tree().process_frame
	_check((hud.get("_root") as Control).visible, "column returns once input is free")

	# ── screenshot (windowed only) ──
	if DisplayServer.get_name() != "headless":
		var buttons_now: Array = hud.get("_buttons")
		if buttons_now.size() > 0:
			hud._on_button_hover(str(buttons_now[1]["npc_id"]), buttons_now[1]["root"], true)
		await get_tree().process_frame
		await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png("res://tools/companion_hud_qa.png")
		print("screenshot saved to tools/companion_hud_qa.png")

	_finish()


func _find_chatbox() -> Node:
	for child in get_tree().root.get_children():
		if child.get_script() != null and str(child.get_script().resource_path).ends_with("ChatBox.gd"):
			return child
	return null


func _finish() -> void:
	if _failures.is_empty():
		print("COMPANION HUD QA: PASS")
		get_tree().quit(0)
	else:
		print("COMPANION HUD QA: FAIL (%d)" % _failures.size())
		get_tree().quit(1)
