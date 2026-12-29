extends Node
## Drive a real run's quests through the production managers. This deliberately
## simulates world events. It cannot validate collision, NPC spawns or travel.

var _last_option := false
var _chapter := 0
var _zones: Dictionary = {}
var _completed := 0
var _failed := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 4:
		_fail("expected a run flow JSON file and first/last option")
		return
	var payload: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[2]))
	if not (payload is Dictionary) or not (payload.get("chapters") is Array):
		_fail("invalid run flow")
		return
	_last_option = args[3] == "last"
	# Keep active false. SaveManager must never write the player's progress.
	ChapterFlow.active = false
	ChapterFlow.flow = payload
	QuestManager.set_process(false)
	AnnouncementCenter.set_conversation_active(true)
	for index in range(ChapterFlow.chapters().size()):
		ChapterFlow.chapter_index = index
		_play_chapter(ChapterFlow.current_chapter())
	AnnouncementCenter.reset()
	if _completed == 0 or _failed > 0:
		_fail("%d completed, %d stalled" % [_completed, _failed])
		return
	print("[StoryReplay] %s option: %d quests completed" % [args[3], _completed])
	get_tree().quit()


func _fail(reason: String) -> void:
	push_error("[StoryReplay] FAIL " + reason)
	get_tree().quit(1)


func _play_chapter(chapter: Dictionary) -> void:
	_chapter = int(chapter.get("chapter", 0))
	_zones.clear()
	for zone in ChapterFlow.current_chapter_zones():
		_zones[zone.zone_id] = true
	ObjectInteractionManager.begin_chapter()
	QuestManager.current_zone_id = ""
	QuestManager.load_chapter_quests(chapter.get("quests", []))
	InventoryManager.load_chapter_catalog(chapter.get("items", {}), null)
	InventoryManager.grant_start_inventory(chapter.get("start_inventory", []))
	# The flow groups side quests separately. Replay them in narrative ID order.
	var quests := QuestManager.quests.duplicate()
	quests.sort_custom(func(a, b): return str(a.id).naturalnocasecmp_to(str(b.id)) < 0)
	for quest in quests:
		_play_quest(quest)


func _enter(zone_id: String) -> void:
	if not _zones.has(zone_id):
		print("[StoryReplay] WARNING chapter %d zone %s absent from package list, simulating entry" % [_chapter, zone_id])
		_zones[zone_id] = true
	QuestManager.notify_zone_entered(zone_id)


func _play_quest(quest: Dictionary) -> void:
	var id := str(quest.id)
	if QuestManager.quest_state_name(id) == "inactive":
		_enter(QuestManager._quest_start_zone(quest))
		var giver := QuestManager._quest_giver_npc(quest)
		if not giver.is_empty():
			QuestManager.notify_npc_talked(giver)
	# Bound the loop even when a broken grant or dependency stalls progression.
	for step in range(quest.objectives.size() * 4):
		var objective := QuestManager._current_objective(quest)
		if objective.is_empty():
			break
		var zone := str(objective.get("zone_id", ""))
		if QuestManager.current_zone_id != zone:
			_enter(zone)
			continue
		if not QuestManager.journal_action(quest).is_empty():
			if QuestManager.perform_journal_action(id, objective.id):
				continue
			break
		if not _world_event(id, objective):
			break
	if QuestManager.quest_state_name(id) == "completed":
		_completed += 1
	else:
		_failed += 1
		var current := QuestManager._current_objective(quest)
		print("[StoryReplay] stalled at chapter %d %s %s (%s) zone %s" % [
			_chapter, id, current.get("id", "inactive"), current.get("kind", "?"), QuestManager.current_zone_id])


func _world_event(id: String, objective: Dictionary) -> bool:
	var item := str(objective.get("item_id", ""))
	match objective.kind:
		"talk", "deliver":
			var npc := str(objective.get("target_npc_id", ""))
			if npc.is_empty():
				return false
			QuestManager.notify_npc_talked(npc)
		"choice":
			var options := objective.get("options", []) as Array
			return not options.is_empty() and QuestManager.resolve_quest_choice(
				id, str(options[-1 if _last_option else 0].id))
		"defeat":
			var enemy := str(objective.get("target_enemy_id", ""))
			if enemy.is_empty():
				return false
			GameManager.mark_enemy_defeated(enemy)
			QuestManager.notify_enemy_defeated(enemy)
		"collect", "interact":
			var rule := InventoryManager.objective_acquisition(id, objective)
			if rule.get("mode") == "npc_grant":
				QuestManager.notify_npc_talked(str(rule.get("source_entity_id", "")))
			elif not str(objective.get("target_object_id", "")).is_empty():
				return QuestManager.notify_object_objective(id, objective.id)
			elif InventoryManager.item_def(item).get("found_in", []).has(QuestManager.current_zone_id):
				InventoryManager.add_item(item, 1, true)
			else:
				return false
		_:
			return false
	return true
