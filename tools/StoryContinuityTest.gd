extends Node
## Offline integration checks against the same V2 objective, acquisition and
## chapter payload shapes used by the game. No real save file or network needed.

var failures := 0


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("[StoryContinuity] " + message)


func _ready() -> void:
	QuestManager.set_process(false)
	AnnouncementCenter.set_conversation_active(true)
	SettingsManager.language = "vi"
	ChapterFlow.flow = {"chapters": [
		{"chapter": 1, "zones": [{"zone_id": "z1", "name": "Ga Valen"}, {"zone_id": "z2", "name": "Chiến hào"}],
			"world_entity_ids": {"npc_guide": "world_npc_mira"}},
		{"chapter": 2, "world_entity_ids": {"npc_02": "world_npc_mira"}},
	]}
	_test_catalog_and_world_identity()
	await _test_story_actions()
	_test_physical_grants()
	_test_party_grant()
	AnnouncementCenter.reset()
	if failures == 0:
		print("[StoryContinuity] PASS")
	get_tree().quit(1 if failures else 0)


func _test_catalog_and_world_identity() -> void:
	var first := {"items": [
		{"id": "item_01", "name": "Thuốc"},
		{"id": "letter", "world_entity_id": "world_item_letter", "name": "Lá thư"},
	]}
	InventoryManager.load_chapter_catalog(first, null)
	_check(InventoryManager.icon_for({"icon_index": -1}) != null, "a runtime-only pickup still has a visible icon")
	var owned := [{"item_id": "letter", "count": 2}, {"item_id": "letter", "count": 2}]
	InventoryManager.grant_start_inventory(owned)
	_check(InventoryManager.count_of("letter") == 2, "duplicate starting rows must not stack")
	InventoryManager.remove_item("letter")
	InventoryManager.add_item("item_01", 2, true)
	NarrativeState.record_choice("ch1:a", "q", "o1", "a", {
		"relationships": [{"npc_id": "npc_guide", "delta": 2}], "dead_npcs": ["npc_02"],
	})
	var package := {"scene_context": {"zone_id": "z1"}, "object_interactions": {
		"contracts": [{"object_id": "chest", "archetype": "search", "one_shot": true,
			"grants": [{"item_id": "item_01", "count": 1}]}],
	}}
	ObjectInteractionManager.register_zone_contracts(package)
	ObjectInteractionManager.run_interaction("chest")
	ObjectInteractionManager.mark_instance_revealed("chest_1")
	var saved := JSON.parse_string(JSON.stringify(SaveManager._build_snapshot())) as Dictionary
	InventoryManager.reset()
	ObjectInteractionManager.reset()
	NarrativeState.reset()
	InventoryManager.load_chapter_catalog(first, null)
	SaveManager.apply_to_managers(saved)
	ObjectInteractionManager.register_zone_contracts(package)
	_check(ObjectInteractionManager.run_interaction("chest").status == "done", "single-use chest survives a reload")
	_check(ObjectInteractionManager.is_instance_revealed("chest_1"), "chest inspection survives a reload")
	ChapterFlow.chapter_index = 1
	ObjectInteractionManager.begin_chapter()
	InventoryManager.load_chapter_catalog({"items": [
		{"id": "item_01", "name": "Nhẫn"},
		{"id": "sealed_letter", "world_entity_id": "world_item_letter", "name": "Lá thư"},
	]}, null)
	_check(InventoryManager.count_of("sealed_letter") == 1, "carried item follows canonical ID")
	_check(InventoryManager.count_of("item_01") == 0, "different local item with a reused ID starts empty")
	_check(not ObjectInteractionManager.is_used("chest"), "same local chest ID remains usable in another chapter")
	_check(NarrativeState.actor_state_name("npc_02").is_empty(), "unrelated local NPC does not inherit a death")
	_check(NarrativeState.relationship_with("npc_02") == 2, "canonical relationship follows a returning NPC")
	ChapterFlow.chapter_index = 0
	InventoryManager.load_chapter_catalog(first, null)
	InventoryManager.grant_start_inventory(owned)
	_check(InventoryManager.count_of("letter") == 1, "no refill on revisit")
	_check(InventoryManager.count_of("item_01") == 3, "restore chapter-local inventory")
	InventoryManager.apply_save({"counts": {"letter": 3, "item_01": 4}})
	_check(InventoryManager.count_of("letter") == 3 and InventoryManager.count_of("item_01") == 4, "migrate legacy counts")


func _test_story_actions() -> void:
	InventoryManager.reset()
	InventoryManager.load_chapter_catalog({"items": [
		{"id": "bag", "name": "Túi thư", "quest_ids": ["story", "other"], "acquisition": [
			{"mode": "npc_grant", "source_entity_id": "guide", "quest_id": "other", "objective_id": "intro"},
			{"mode": "npc_grant", "source_entity_id": "guide", "quest_id": "story", "objective_id": "intro"},
		]},
		{"id": "letter", "name": "Lá thư"}, {"id": "cloth", "name": "Băng sạch"},
		{"id": "medal", "name": "Huân chương", "role": "reward", "quest_id": "story",
			"acquisition": [{"mode": "quest_reward", "quest_id": "story", "count": 2}]},
	]}, null)
	var quest := {"id": "story", "type": "main", "title": "Lời hứa", "completion_text": "Đã tới bến.",
		"giver": {"mode": "npc", "npc_id": "guide", "zone_id": "z1", "zone_name": "Ga Valen"},
		"objectives": [
			{"id": "intro", "kind": "talk", "target_npc_id": "guide", "zone_id": "z1",
				"description": "Nhận thư", "journal_update": "Lời nhắn từ mẹ. ".repeat(30)},
			{"id": "choice", "kind": "choice", "zone_id": "z1", "choice_key": "chapter_1:story:choice",
				"options": [{"id": "a", "label": "Cứu Bren", "consequence_text": "Bren sống sót."},
					{"id": "b", "label": "Bỏ đi", "consequence_text": "Bren đã chết."}]},
			{"id": "skipped", "kind": "talk", "zone_id": "z1", "description": "Nhánh không chọn",
				"requires": {"type": "quest_choice", "choice_key": "chapter_1:story:choice", "option": "b"}},
			{"id": "discover", "kind": "collect", "zone_id": "z2", "item_id": "letter", "count": 1,
				"requires": {"type": "quest_choice", "objective_id": "choice", "option": "a"},
				"description": "Mở túi", "journal_update": "Tìm thấy thư.", "completion": {
					"acquisition": {"mode": "objective_grant", "hidden_source": true, "source_entity_id": "guide"}}},
			{"id": "search", "kind": "collect", "zone_id": "z2", "item_id": "cloth", "count": 2,
				"description": "Tìm băng", "completion": {"acquisition": {"mode": "object_search", "source_entity_id": "world_object"}}},
			{"id": "inspect", "kind": "interact", "zone_id": "z2", "item_id": "letter", "description": "Đọc thư"},
			{"id": "confession", "kind": "talk", "zone_id": "z2", "target_enemy_id": "kurt", "description": "Nghe lời thú nhận"},
			{"id": "deliver", "kind": "deliver", "zone_id": "z2", "item_id": "cloth", "count": 2, "target_npc_id": "nurse"},
		], "reward": {"xp": 0}}
	QuestManager.load_chapter_quests([quest])
	QuestManager.notify_zone_entered("z2")
	QuestManager.notify_npc_talked("guide")
	_check(QuestManager.quest_state_name("story") == "inactive", "same giver elsewhere cannot start the quest")
	QuestManager.notify_zone_entered("z1")
	QuestManager.notify_npc_talked("guide")
	_check(InventoryManager.count_of("bag") == 1, "grant only the current quest's rule")
	_check(QuestManager.resolve_quest_choice("story", "a"), "resolve real choice")
	_check(not QuestManager.has_reached_story_ref("story:skipped"), "skipped objective cannot trigger a scene")
	_check(not QuestManager.perform_journal_action("story", "discover"), "hidden item remains locked outside its zone")
	QuestManager.notify_zone_entered("z2")
	QuestManager.snapshot_current_chapter(1)
	QuestManager.load_chapter_quests([quest])
	QuestManager.restore_chapter_snapshot(1)
	QuestManager._toggle_journal()
	await get_tree().process_frame
	await get_tree().process_frame
	var view = QuestManager._journal_view
	var content := _history_text(view)
	_check(content.contains("Cứu Bren") and content.contains("Bren sống sót.") and content.contains("Lời nhắn từ mẹ."), "full earned history survives revisit")
	_check(not content.contains("Bren đã chết.") and not content.contains("Nhánh không chọn"), "unused branch is absent")
	_check(not content.contains("Tìm thấy thư.") and not content.contains("Tìm băng"), "no current aftermath or future spoilers")
	_check(view._detail_meta.text.contains("Chiến hào") and content.contains("0 / 1"), "target zone and ownership visible")
	_check(view._action_button.visible and view._action_label.text.contains("Kiểm tra túi"), "active action button")
	SettingsManager.language = "en"
	SettingsManager.language_changed.emit("en")
	_check(view._action_label.text.contains("Check your bag"), "English action label after changing languages")
	SettingsManager.language = "vi"
	SettingsManager.language_changed.emit("vi")
	await get_tree().process_frame
	await get_tree().process_frame
	var down := InputEventAction.new()
	down.action = "ui_page_down"
	down.pressed = true
	view.handle_input(down)
	_check(view._history_scroll.scroll_vertical > 0, "keyboard navigates full history")
	var press := InputEventKey.new()
	press.keycode = KEY_F
	press.pressed = true
	view.handle_input(press)
	_check(not QuestManager._journal_open and InventoryManager.count_of("letter") == 1, "F claims one hidden item and closes journal")
	_check(not QuestManager.perform_journal_action("story", "discover"), "stale journal action rejected")
	_check(QuestManager.perform_journal_action("story", "search") and InventoryManager.count_of("cloth") == 2, "unbound search grants authored count")
	_check(QuestManager.perform_journal_action("story", "inspect") and InventoryManager.count_of("letter") == 1, "inspect a held item without consuming it")
	_check(not QuestManager.perform_journal_action("story", "confession"), "enemy cannot confess before battle")
	GameManager.mark_enemy_spared("kurt")
	_check(QuestManager.perform_journal_action("story", "confession"), "enemy confession after sparing")
	InventoryManager.remove_item("cloth", 1)
	QuestManager.notify_npc_talked("nurse")
	_check(InventoryManager.count_of("cloth") == 1 and QuestManager.is_objective_active("story", "deliver"), "insufficient stack cannot be delivered")
	InventoryManager.add_item("cloth", 1, true)
	QuestManager.notify_npc_talked("nurse")
	_check(InventoryManager.count_of("cloth") == 0 and InventoryManager.count_of("medal") == 2, "full delivery and single reward")
	QuestManager._toggle_journal()
	_check(view.category_index == 2 and _history_text(view).contains("Đã tới bến."), "journal opens completion history with no active quests")
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = true
	mouse.position = view._close_button.get_global_rect().get_center()
	await get_tree().process_frame
	mouse.global_position = mouse.position
	get_viewport().push_input(mouse, true)
	_check(not QuestManager._journal_open, "clickable journal close button")
	var announcement := preload("res://scripts/ui/AnnouncementView.gd").new()
	_check(announcement._content_for("quest_complete", {"quest": quest}).subtitle == "Đã tới bến.", "authored ending in the completion ceremony")
	announcement.free()


func _history_text(view: Control) -> String:
	var lines: PackedStringArray = []
	var bottom := 0.0
	for node in view._objectives_host.get_children():
		if node is Label:
			_check(node.position.y >= bottom, "history labels must not overlap")
			lines.append(node.text)
			bottom = node.position.y + node.size.y
	return "\n".join(lines)


func _test_physical_grants() -> void:
	ObjectInteractionManager.begin_chapter()
	ObjectInteractionManager.register_zone_contracts({"scene_context": {"zone_id": "z2"}, "object_interactions": {
		"object_sourced_item_ids": ["cloth"], "contracts": [{"object_id": "crate", "archetype": "search",
			"grants": [{"item_id": "cloth"}], "completes": [{"quest_id": "q", "objective_id": "o1"}]}]}})
	var quest := {"id": "q", "objectives": [{"id": "o1", "kind": "collect", "zone_id": "z2", "item_id": "cloth",
		"count": 2, "completion": {"acquisition": {"mode": "object_search", "source_entity_id": "world_object"}}}]}
	QuestManager.load_chapter_quests([quest])
	QuestManager.notify_zone_entered("z2")
	_check(not QuestManager.perform_journal_action("q", "o1"), "a bound physical chest cannot be bypassed")
	ObjectInteractionManager.run_interaction("crate")
	_check(QuestManager.is_objective_active("q", "o1"), "partial chest stack is insufficient")
	ObjectInteractionManager.run_interaction("crate")
	_check(QuestManager.quest_state_name("q") == "completed", "collect satisfied by two physical grants")


func _test_party_grant() -> void:
	InventoryManager.load_chapter_catalog({"items": [{"id": "flower", "quest_id": "p", "acquisition": [
		{"mode": "npc_grant", "source_entity_id": "mira", "quest_id": "p", "objective_id": "get", "zone_id": "z1"},
	]}]}, null)
	PartyManager.active_members["mira"] = true
	QuestManager.load_chapter_quests([{"id": "p", "objectives": [
		{"id": "get", "kind": "collect", "item_id": "flower", "zone_id": "z1"},
		{"id": "talk", "kind": "talk", "target_npc_id": "witness", "zone_id": "z1"},
	]}])
	QuestManager.notify_zone_entered("z1")
	_check(QuestManager.is_objective_active("p", "talk") and InventoryManager.count_of("flower") == 1, "synchronous companion grant cannot skip the next objective")
