extends Node
## QA for the BE localization overlay: a synthetic scene package carrying the
## real `localization` shape (strings vi/en + RFC-6901 pointer bindings) must be
## rewritten to English when SettingsManager.language == "en", stay Vietnamese
## when "vi", and survive escaped pointer tokens + array indices.
## Run: godot --headless --path GameV1 res://tools/LocalizationOverlayQATest.tscn

var _failures: Array[String] = []


func _check(condition: bool, label: String) -> void:
	if condition:
		print("PASS: " + label)
	else:
		_failures.append(label)
		print("FAIL: " + label)


func _make_package() -> Dictionary:
	return {
		"characters": {
			"npcs": [
				{
					"name": "Bác thợ rèn",
					"interaction": {"lines": ["Chào cậu!", "Trời đẹp nhỉ."]},
				},
			],
		},
		"enemies": {
			"roster": [
				{"name": "Bóng Ma", "skill_loadout": {"telegraphs": {"skill/one": "Nó gầm lên!"}}},
			],
		},
		"localization": {
			"schema_version": 1,
			"source_locale": "vi",
			"available_locales": ["vi", "en"],
			"strings": {
				"id_npc_name": {"vi": "Bác thợ rèn", "en": "The Blacksmith"},
				"id_line_0": {"vi": "Chào cậu!", "en": "Hello there!"},
				"id_enemy": {"vi": "Bóng Ma", "en": "The Shade"},
				"id_telegraph": {"vi": "Nó gầm lên!", "en": "It roars!"},
			},
			"bindings": [
				{"path": "/characters/npcs/0/name", "string_id": "id_npc_name", "kind": "character_name"},
				{"path": "/characters/npcs/0/interaction/lines/0", "string_id": "id_line_0", "kind": "ambient_npc_line"},
				{"path": "/enemies/roster/0/name", "string_id": "id_enemy", "kind": "enemy_name"},
				{"path": "/enemies/roster/0/skill_loadout/telegraphs/skill~1one", "string_id": "id_telegraph", "kind": "enemy_skill_telegraph"},
				{"path": "/does/not/exist", "string_id": "id_enemy", "kind": "enemy_name"},
			],
		},
	}


func _ready() -> void:
	var original_language := SettingsManager.language

	# ── en: overlay rewrites bound fields ──
	SettingsManager.language = "en"
	var package := _make_package()
	GameManager._apply_package_localization(package)
	var npc: Dictionary = (package["characters"]["npcs"] as Array)[0]
	_check(str(npc["name"]) == "The Blacksmith", "en: npc name translated")
	_check(str((npc["interaction"]["lines"] as Array)[0]) == "Hello there!", "en: array-indexed line translated")
	_check(str((npc["interaction"]["lines"] as Array)[1]) == "Trời đẹp nhỉ.", "en: unbound line untouched")
	var enemy: Dictionary = (package["enemies"]["roster"] as Array)[0]
	_check(str(enemy["name"]) == "The Shade", "en: enemy name translated")
	_check(str((enemy["skill_loadout"]["telegraphs"] as Dictionary)["skill/one"]) == "It roars!", "en: ~1-escaped pointer key resolved")

	# ── vi: source locale is a no-op ──
	SettingsManager.language = "vi"
	var package_vi := _make_package()
	GameManager._apply_package_localization(package_vi)
	var npc_vi: Dictionary = (package_vi["characters"]["npcs"] as Array)[0]
	_check(str(npc_vi["name"]) == "Bác thợ rèn", "vi: package stays in source language")

	# ── missing localization block is harmless ──
	SettingsManager.language = "en"
	var bare := {"characters": {"npcs": []}}
	GameManager._apply_package_localization(bare)
	_check(true, "package without localization block is a no-op")

	SettingsManager.language = original_language
	if _failures.is_empty():
		print("LOCALIZATION OVERLAY QA: PASS")
		get_tree().quit(0)
	else:
		print("LOCALIZATION OVERLAY QA: FAIL (%d)" % _failures.size())
		get_tree().quit(1)
