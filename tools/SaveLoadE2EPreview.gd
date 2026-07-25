extends Node
## Launcher for the live save/load E2E. Spawns the worker as a direct child of
## the SceneTree root so it survives the scene changes the E2E triggers (this
## launcher node, being the current scene, is freed by the first change_scene).
## Run: godot --headless --path GameV1 res://tools/SaveLoadE2EPreview.tscn

func _ready() -> void:
	var worker := Node.new()
	worker.name = "SaveLoadE2EWorker"
	worker.set_script(load("res://tools/SaveLoadE2EWorker.gd"))
	get_tree().root.add_child.call_deferred(worker)
