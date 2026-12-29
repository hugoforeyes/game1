extends Node
## Persistent worker for the live save/load E2E. It lives directly under the
## SceneTree root (NOT the current scene) so it survives the change_scene calls
## that loading a zone / continuing performs. Needs the SceneBuilder backend.
##
## Flow: load a real run into a zone (no intro slides, like a resume) -> set
## known state + move the player -> SaveManager.save() -> verify the file ->
## ChapterFlow.continue_saved_game() -> assert every value + the exact position
## came back. Backs up and restores any real save so it never clobbers one.

const SAVE_PATH := "user://saves/progress.json"

var _failures: Array[String] = []
var _had_real_save := false
var _real_save_backup := ""


func _check(condition: bool, label: String) -> void:
	if condition:
		print("PASS: " + label)
	else:
		_failures.append(label)
		print("FAIL: " + label)


func _ready() -> void:
	_run()


func _run() -> void:
	_backup_real_save()

	# ── Phase 1: load a real run straight into its first zone (no intro slides,
	# the same non-slide path a resume takes). ──
	var response: Dictionary = await ChapterFlow._http_get_json("/api/godot/runs/latest")
	if not bool(response.get("ok", false)) or (response.get("chapters", []) as Array).is_empty():
		print("SAVE/LOAD E2E: SKIPPED (no playable backend run)")
		_restore_real_save()
		get_tree().quit(0)
		return

	ChapterFlow.flow = response
	ChapterFlow.active = true
	ChapterFlow.chapter_index = 0
	ChapterFlow.zone_index = 0
	GameManager.reset_runtime_imports(true)
	GameManager.reset_combat_progress()
	QuestManager.reset()
	InventoryManager.reset()
	ObjectInteractionManager.reset()
	PartyManager.reset()
	NarrativeState.reset()
	CutsceneDirector.reset()
	MinimapManager.reset()
	AnnouncementCenter.reset()
	ChapterFlow._clear_zone_cache()

	var chapter: Dictionary = ChapterFlow.current_chapter()
	await ChapterFlow._load_chapter_content(chapter)
	var enter_error: int = await ChapterFlow.enter_current_zone()
	_check(enter_error == OK, "fresh zone entry succeeds")
	var main: Node = await _await_world_main()
	if main == null:
		_check(false, "world_main appears after fresh entry")
		_finish()
		return

	# ── Phase 2: distinct known state + a sub-tile-shifted position ──
	GameManager.player_level = 12
	GameManager.player_xp = 250
	GameManager.mark_enemy_defeated("qa_e2e_enemy")
	var player: Node2D = main.get("player")
	if player == null:
		_check(false, "fresh Main exposes a player")
		_finish()
		return
	var spawn_pos: Vector2 = player.global_position
	# Same tile (guaranteed walkable) but a distinct pixel offset, so a restored
	# position that matches this proves the save overrides the default spawn.
	var moved_pos := spawn_pos + Vector2(18.0, 0.0)
	player.global_position = moved_pos
	if player.has_method("face_direction"):
		player.face_direction("left")
	var saved_zone := str(GameManager.get_scene_context().get("zone_id", ""))
	SaveManager.save()

	# ── Phase 3: the save file is real and complete ──
	_check(FileAccess.file_exists(SAVE_PATH), "save file written to disk")
	var snapshot: Dictionary = SaveManager.peek()
	_check(snapshot.has("flow") and snapshot.has("player") and snapshot.has("progress"),
		"save carries flow + player + progress")
	_check(int((snapshot.get("progress", {}) as Dictionary).get("player_level", 0)) == 12,
		"saved level is 12")
	_check(absf(float((snapshot.get("player", {}) as Dictionary).get("x", 0.0)) - moved_pos.x) < 1.0,
		"saved x is the moved position")
	_check(str((snapshot.get("player", {}) as Dictionary).get("facing", "")) == "left",
		"saved facing is left")

	# ── Phase 4: the REAL continue path (resets + reloads + restores) ──
	var continue_error: int = await ChapterFlow.continue_saved_game()
	_check(continue_error == OK, "continue_saved_game returns OK")
	var main2: Node = await _await_world_main()
	if main2 == null:
		_check(false, "world_main appears after continue")
		_finish()
		return

	# ── Phase 5: state + exact position restored ──
	_check(GameManager.player_level == 12, "continue restores level 12")
	_check(GameManager.defeated_enemy_ids.has("qa_e2e_enemy"), "continue restores defeated enemy")
	_check(str(GameManager.get_scene_context().get("zone_id", "")) == saved_zone,
		"continue lands back in the saved zone")
	var player2: Node2D = main2.get("player")
	if player2 != null:
		_check(player2.global_position.distance_to(moved_pos) < 2.0,
			"continue restores the exact saved position")
		_check(player2.global_position.distance_to(spawn_pos) > 5.0,
			"restored position overrides the default spawn tile")
	_finish()


## Poll for the live world scene, giving a freshly changed scene a couple of
## frames to run _ready + build before returning it.
func _await_world_main() -> Node:
	for _i in range(600):
		var main: Node = get_tree().get_first_node_in_group("world_main")
		if main != null and is_instance_valid(main):
			await get_tree().process_frame
			await get_tree().process_frame
			return main
		await get_tree().create_timer(0.1).timeout
	return null


func _backup_real_save() -> void:
	_had_real_save = FileAccess.file_exists(SAVE_PATH)
	if _had_real_save:
		var reader := FileAccess.open(SAVE_PATH, FileAccess.READ)
		_real_save_backup = reader.get_as_text()


func _restore_real_save() -> void:
	if _had_real_save:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://saves"))
		var writer := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		writer.store_string(_real_save_backup)
		writer.flush()
	elif FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


func _finish() -> void:
	_restore_real_save()
	if _failures.is_empty():
		print("SAVE/LOAD E2E: PASS")
		get_tree().quit(0)
	else:
		print("SAVE/LOAD E2E: FAIL (%d)" % _failures.size())
		get_tree().quit(1)
