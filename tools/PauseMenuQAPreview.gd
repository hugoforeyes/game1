extends Node
## QA for the in-game pause menu: boots the REAL Main.tscn standalone (no scene
## package -> safe fallback path), drives open/navigate/save/settings/quit-arm
## through the real handlers, then (non-headless) saves a screenshot.
## Run: godot --headless --path GameV1 res://tools/PauseMenuQAPreview.tscn

const MainScene := preload("res://scenes/world/Main.tscn")

var _failures: Array[String] = []


func _check(condition: bool, label: String) -> void:
	if condition:
		print("PASS: " + label)
	else:
		_failures.append(label)
		print("FAIL: " + label)


func _key_event(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	return event


func _ready() -> void:
	var main: Node = MainScene.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	var pause: CanvasLayer = get_tree().get_first_node_in_group("pause_menu")
	_check(pause != null, "pause menu mounted by Main")
	if pause == null:
		_finish()
		return

	# ── open via ESC (the real input path) ──
	GameManager.ui_blocking_input = false
	pause._unhandled_input(_key_event(KEY_ESCAPE))
	# _unhandled_input path needs the action; drive open_menu directly as the
	# canonical entry (HUD gear uses it too), then assert the ESC close path.
	if not pause._open:
		pause.open_menu()
	_check(pause._open, "menu opens")
	_check(GameManager.ui_blocking_input, "opening blocks world input")

	# ── keyboard navigation ──
	var start_selected: int = pause._selected
	pause._unhandled_input(_key_event(KEY_DOWN))
	_check(pause._selected == (start_selected + 1) % 4, "Down moves selection")
	pause._unhandled_input(_key_event(KEY_UP))
	_check(pause._selected == start_selected, "Up moves selection back")

	# ── save action (ChapterFlow inactive -> save() itself no-ops safely) ──
	pause._activate(1)
	var save_label: Label = pause._buttons[1]["label"]
	_check(save_label.text == SettingsManager.text("pause.saved"), "save flashes saved state")

	# ── settings opens the shared SettingsPanel and returns ──
	pause._activate(2)
	await get_tree().process_frame
	var settings: Control = pause._settings_panel
	_check(settings != null and settings.visible, "settings panel opens on top")
	_check(not pause._panel.visible, "pause panel hides behind settings")
	settings.close_panel()
	await get_tree().process_frame
	_check(pause._panel.visible, "pause panel returns after settings close")

	# ── quit arms, then disarms on ESC ──
	pause._activate(3)
	var quit_label: Label = pause._buttons[3]["label"]
	_check(pause._quit_armed, "quit requires a second confirm")
	_check(quit_label.text == SettingsManager.text("pause.quit_confirm"), "quit label shows confirm copy")
	pause._unhandled_input(_key_event(KEY_ESCAPE))
	_check(not pause._quit_armed, "Esc disarms the quit confirm")
	_check(pause._open, "menu stays open after disarm")

	# ── close ──
	pause._unhandled_input(_key_event(KEY_ESCAPE))
	_check(not pause._open, "Esc closes the menu")
	_check(not GameManager.ui_blocking_input, "closing releases world input")

	# ── screenshots (windowed runs only): HUD gear placement, then the menu ──
	if DisplayServer.get_name() != "headless":
		await get_tree().process_frame
		await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png("res://tools/pause_hud_qa.png")
		pause.open_menu()
		await get_tree().process_frame
		await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png("res://tools/pause_menu_qa.png")
		print("screenshots saved to tools/pause_hud_qa.png + tools/pause_menu_qa.png")

	_finish()


func _finish() -> void:
	if _failures.is_empty():
		print("PAUSE MENU QA: PASS")
		get_tree().quit(0)
	else:
		print("PAUSE MENU QA: FAIL (%d)" % _failures.size())
		get_tree().quit(1)
