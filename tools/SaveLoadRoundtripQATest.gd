extends Node
## Headless QA for the save/load data + position mechanism (no backend needed):
##   1. a snapshot round-trips every manager's state through reset -> apply
##   2. the pending player-position restore is zone-gated and consumed once
##   3. Main.capture_player_state <-> _apply_pending_player_restore round-trips
##   4. StartScene shows CONTINUE only when a save file exists
## Run: godot --headless --path GameV1 res://tools/SaveLoadRoundtripQATest.tscn

const MainScene := preload("res://scenes/world/Main.tscn")
const StartScene := preload("res://scenes/ui/StartScene.tscn")
const SAVE_PATH := "user://saves/progress.json"

var _failures: Array[String] = []


func _check(condition: bool, label: String) -> void:
	if condition:
		print("PASS: " + label)
	else:
		_failures.append(label)
		print("FAIL: " + label)


func _ready() -> void:
	_test_snapshot_roundtrip()
	_test_position_gating()
	await _test_main_capture_restore()
	await _test_startscene_continue_visibility()

	if _failures.is_empty():
		print("SAVE/LOAD ROUNDTRIP QA: PASS")
		get_tree().quit(0)
	else:
		print("SAVE/LOAD ROUNDTRIP QA: FAIL (%d)" % _failures.size())
		get_tree().quit(1)


# ── 1. manager snapshot round-trip ──────────────────────────────────────────
func _test_snapshot_roundtrip() -> void:
	GameManager.player_level = 9
	GameManager.player_xp = 123
	GameManager.player_hp = 55
	GameManager.defeated_enemy_ids = {"enemy_alpha": true}
	GameManager.collected_item_pickup_ids = {"zoneA:sword:0": true}

	var snapshot := {
		"version": 1,
		"progress": GameManager.serialize_progress(),
		"player": {"zone_id": "zoneA", "x": 812.0, "y": 640.0, "facing": "left"},
	}

	GameManager.reset_combat_progress()
	_check(GameManager.player_level == 1, "reset clears level to 1")
	_check(GameManager.pending_player_restore.is_empty(), "reset clears pending restore")

	SaveManager.apply_to_managers(snapshot)
	_check(GameManager.player_level == 9, "apply restores level")
	_check(GameManager.player_xp == 123, "apply restores xp")
	_check(GameManager.player_hp == 55, "apply restores hp")
	_check(GameManager.defeated_enemy_ids.has("enemy_alpha"), "apply restores defeated enemies")
	_check(GameManager.collected_item_pickup_ids.has("zoneA:sword:0"), "apply restores collected pickups")
	_check(str(GameManager.pending_player_restore.get("facing", "")) == "left", "apply stages pending position")


# ── 2. pending position is zone-gated + consumed once ───────────────────────
func _test_position_gating() -> void:
	GameManager.pending_player_restore = {"zone_id": "zoneA", "x": 100.0, "y": 200.0, "facing": "up"}
	_check(GameManager.take_player_restore_for_zone("zoneB").is_empty(), "wrong zone yields no restore")
	_check(not GameManager.pending_player_restore.is_empty(), "wrong-zone probe does not consume")
	var restore := GameManager.take_player_restore_for_zone("zoneA")
	_check(int(restore.get("x", 0)) == 100, "matching zone returns the restore")
	_check(GameManager.take_player_restore_for_zone("zoneA").is_empty(), "restore is consumed once")


# ── 3. Main capture <-> apply round-trip on a real player node ──────────────
func _test_main_capture_restore() -> void:
	var main: Node = MainScene.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	# Standalone Main (no package) has an empty scene-context zone_id; match it.
	GameManager.pending_player_restore = {"zone_id": "", "x": 999.0, "y": 888.0, "facing": "up"}
	main._apply_pending_player_restore({"blocked_tiles": {}})
	var player: Node2D = main.get("player")
	_check(player != null, "Main exposes a player node")
	if player != null:
		_check(player.global_position.is_equal_approx(Vector2(999.0, 888.0)), "restore moves the player to the saved tile")
		var captured: Dictionary = main.capture_player_state()
		_check(int(captured.get("x", 0)) == 999, "capture reports the live x")
		_check(str(captured.get("facing", "")) == "up", "capture reports the live facing")
	main.queue_free()
	await get_tree().process_frame


# ── 4. StartScene shows CONTINUE only with a save present ───────────────────
func _test_startscene_continue_visibility() -> void:
	# Preserve any real save so this test never clobbers it.
	var had_save := FileAccess.file_exists(SAVE_PATH)
	var backup := ""
	if had_save:
		var reader := FileAccess.open(SAVE_PATH, FileAccess.READ)
		backup = reader.get_as_text()

	# With a save present, CONTINUE leads the menu.
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://saves"))
	var writer := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	writer.store_string(JSON.stringify({"flow": {"chapter_number": 2}, "saved_at": "2026-07-23T10:00:00"}))
	writer.flush()
	writer = null

	var start_with: Node = StartScene.instantiate()
	add_child(start_with)
	await get_tree().process_frame
	_check(start_with.get("continue_button") != null, "CONTINUE button exists with a save")
	var buttons_with: Array = start_with.get("_menu_buttons")
	_check(buttons_with.size() == 3, "menu has 3 entries with a save")
	_check(buttons_with[0] == start_with.get("continue_button"), "CONTINUE leads the menu")
	start_with.queue_free()
	await get_tree().process_frame

	# Without a save, only New Game + Settings remain.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	var start_without: Node = StartScene.instantiate()
	add_child(start_without)
	await get_tree().process_frame
	_check(start_without.get("continue_button") == null, "no CONTINUE button without a save")
	var buttons_without: Array = start_without.get("_menu_buttons")
	_check(buttons_without.size() == 2, "menu has 2 entries without a save")
	start_without.queue_free()
	await get_tree().process_frame

	# Restore the player's real save (or leave none).
	if had_save:
		var restore_writer := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		restore_writer.store_string(backup)
		restore_writer.flush()
