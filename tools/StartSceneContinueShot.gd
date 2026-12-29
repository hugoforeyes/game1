extends Node
## Windowed screenshot of the main menu WITH a save present, to eyeball the
## Continue button + its subtitle. Backs up / restores any real save.
## Run: godot --path GameV1 res://tools/StartSceneContinueShot.tscn

const StartScene := preload("res://scenes/ui/StartScene.tscn")
const SAVE_PATH := "user://saves/progress.json"


func _ready() -> void:
	var had_save := FileAccess.file_exists(SAVE_PATH)
	var backup := ""
	if had_save:
		backup = FileAccess.open(SAVE_PATH, FileAccess.READ).get_as_text()

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://saves"))
	var writer := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	writer.store_string(JSON.stringify({"flow": {"chapter_number": 2}, "saved_at": "2026-07-23T14:32:00"}))
	writer.flush()
	writer = null

	var start: Node = StartScene.instantiate()
	add_child(start)
	# Let the entrance choreography settle before the shot.
	await get_tree().create_timer(2.6).timeout
	if DisplayServer.get_name() != "headless":
		get_viewport().get_texture().get_image().save_png("res://tools/start_continue_shot.png")
		print("screenshot saved to tools/start_continue_shot.png")

	if had_save:
		var restore := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		restore.store_string(backup)
		restore.flush()
	elif FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	get_tree().quit(0)
