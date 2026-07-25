extends SceneTree
## Headless smoke test for the SFX system:
##   1. every AudioManager CATALOG entry resolves to a loadable AudioStream
##   2. every script touched by the audio integration still parses
## Run: godot --headless --path GameV1 -s tools/AudioCatalogSmokeTest.gd

const EDITED_SCRIPTS := [
	"res://autoloads/AudioManager.gd",
	"res://autoloads/SettingsManager.gd",
	"res://autoloads/MinimapManager.gd",
	"res://autoloads/QuestManager.gd",
	"res://autoloads/InventoryManager.gd",
	"res://scripts/player/Player.gd",
	"res://scripts/world/ItemPickup.gd",
	"res://scripts/world/Main.gd",
	"res://scripts/battle/BattleScene.gd",
	"res://scripts/battle/BattleCommandMenu.gd",
	"res://scripts/ui/ChatBox.gd",
	"res://scripts/ui/SettingsPanel.gd",
	"res://scripts/ui/StartScene.gd",
	"res://scripts/ui/WorldGachaScene.gd",
	"res://scripts/ui/AnnouncementView.gd",
	"res://scripts/ui/MoralChoiceView.gd",
	"res://scripts/ui/ObjectInteractionView.gd",
	"res://scripts/ui/QuestJournalView.gd",
	"res://scripts/ui/WorldMapView.gd",
	"res://scripts/ui/PartyJoinPopup.gd",
	"res://scripts/ui/ChapterCompleteView.gd",
	"res://scripts/ui/ChapterIntroSlides.gd",
	"res://scripts/ui/GameEndScene.gd",
	"res://scripts/cutscene/CutscenePlayer.gd",
]


func _initialize() -> void:
	var failures: Array[String] = []

	var manager_script: GDScript = load("res://autoloads/AudioManager.gd")
	if manager_script == null:
		print("FAIL: cannot load AudioManager.gd")
		quit(1)
		return

	var catalog: Dictionary = manager_script.get_script_constant_map().get("CATALOG", {})
	var sfx_dir: String = str(manager_script.get_script_constant_map().get("SFX_DIR", "res://assets/audio/sfx/"))
	if catalog.is_empty():
		failures.append("CATALOG is empty")

	var stream_count := 0
	for sound_name in catalog:
		var entry: Dictionary = catalog[sound_name]
		var files: Array = entry.get("files", []) as Array
		if files.is_empty():
			failures.append("%s: no files" % sound_name)
		for relative in files:
			var path := sfx_dir + str(relative)
			if not ResourceLoader.exists(path):
				failures.append("%s: missing %s" % [sound_name, path])
				continue
			var stream: AudioStream = load(path) as AudioStream
			if stream == null:
				failures.append("%s: %s is not an AudioStream" % [sound_name, path])
			elif stream.get_length() <= 0.0:
				failures.append("%s: %s has zero length" % [sound_name, path])
			else:
				stream_count += 1

	for script_path in EDITED_SCRIPTS:
		var script: GDScript = load(script_path)
		if script == null:
			failures.append("parse failure (load returned null): %s" % script_path)
		elif not script.can_instantiate():
			failures.append("script cannot instantiate (parse/compile error): %s" % script_path)

	print("Catalog entries: %d, streams verified: %d, scripts checked: %d" % [
		catalog.size(), stream_count, EDITED_SCRIPTS.size()])
	if failures.is_empty():
		print("AUDIO SMOKE TEST: PASS")
		quit(0)
	else:
		for failure in failures:
			print("FAIL: " + failure)
		print("AUDIO SMOKE TEST: FAIL (%d)" % failures.size())
		quit(1)
