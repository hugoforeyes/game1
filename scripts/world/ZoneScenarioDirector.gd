extends Node
class_name ZoneScenarioDirector
## Runtime owner of a zone's per-quest PLAY SCRIPT (kịch bản chơi).
##
## The durable save datum is deliberately tiny: the ordered IDs of beats the
## player actually finished witnessing. Entity presentation is reconstructed in
## this node every time the zone is built. It is never written to NarrativeState,
## because NPC/object IDs may legitimately recur in another zone.

const VignettePlayerScript := preload("res://scripts/world/VignettePlayer.gd")

const EVALUATE_INTERVAL := 0.4
const DRAIN_RETRY_SECONDS := 0.25
const ABSENT_STATES := ["hidden", "dead", "inactive"]
const PRESENT_STATES := ["present", "open", "closed", "revealed"]

var _scenarios: Array = []
var _claimed_cutscenes: Dictionary = {}
var _claimed_live_actions: Dictionary = {}
var _legacy_initial_state: Dictionary = {}
var _entity_states: Dictionary = {
	"npc": {},
	"enemy": {},
	"object": {},
	"item": {},
}
var _activated_scenarios: Dictionary = {}
var _zone_id := ""
var _version := 1

var _main: Node = null
var _player: Node2D = null
var _characters_root: Node2D = null
var _live_action_director: Node = null

var _queue: Array[Dictionary] = []
var _in_progress: Dictionary = {}
var _active_vignette: Node = null
var _pending_live_action_starts: Array[Dictionary] = []
var _pending_live_action_ends: Array[Dictionary] = []
var _evaluate_timer := 0.0
var _zone_entered := false
var _drain_retry_pending := false


# ── setup / reconstruction ───────────────────────────────────────────────────


func setup(main: Node, player: Node2D, characters_root: Node2D, package_data: Dictionary) -> void:
	_main = main
	_player = player
	_characters_root = characters_root
	add_to_group("zone_scenario_director")
	var scenario_block: Dictionary = package_data.get("zone_scenario", {}) as Dictionary
	_version = int(scenario_block.get("version", 1))
	_zone_id = str(scenario_block.get("zone_id", ""))
	_scenarios = scenario_block.get("scenarios", []) as Array
	_legacy_initial_state = scenario_block.get("initial_state", {}) as Dictionary
	var claims: Dictionary = scenario_block.get("claims", {}) as Dictionary
	for cutscene_id in (claims.get("cutscenes", []) as Array):
		_claimed_cutscenes[str(cutscene_id)] = true
	for live_action_id in (claims.get("live_actions", []) as Array):
		_claimed_live_actions[str(live_action_id)] = true
	print("[ZoneScenario] zone=%s version=%d quests=%d beats=%d claims=%d/%d" % [
		_zone_id, _version, _scenarios.size(), _total_beats(),
		_claimed_cutscenes.size(), _claimed_live_actions.size(),
	])


## Called before Main spawns anything. Version 2 packages retain repaired initial
## states inside their owning scenario, so inactive side quests cannot mutate the
## zone. Version 1 falls back to the old flattened initial block.
func apply_persisted_world_state() -> void:
	_reset_local_states()
	_activated_scenarios.clear()
	var has_owned_initials := false
	if _version >= 2:
		for raw_scenario in _scenarios:
			if raw_scenario is Dictionary \
					and not ((raw_scenario as Dictionary).get("initial_state", []) as Array).is_empty():
				has_owned_initials = true
				break
	if has_owned_initials:
		for raw_scenario in _scenarios:
			if raw_scenario is Dictionary:
				_activate_scenario_initial(raw_scenario as Dictionary, false)
	else:
		_apply_legacy_initial_state(false)

	# Replay in actual completion order, not per-quest authoring order. Two quests
	# may interleave and touch the same door/NPC.
	for beat in _completed_beats_in_order():
		if not _completed_beat_has_effect(beat):
			continue
		_apply_world_changes(beat, "before", false)
		_apply_world_changes(beat, "after", false)


func _reset_local_states() -> void:
	_entity_states = {"npc": {}, "enemy": {}, "object": {}, "item": {}}


func _apply_legacy_initial_state(live: bool) -> void:
	for kind in _legacy_initial_state.keys():
		for raw_entry in (_legacy_initial_state[kind] as Array):
			if not (raw_entry is Dictionary):
				continue
			var entry := raw_entry as Dictionary
			var quest_id := str(entry.get("quest_id", ""))
			if not quest_id.is_empty() and not _quest_available(quest_id):
				continue
			var activation_key := "__legacy__%s:%s:%s" % [
				quest_id, str(kind), str(entry.get("id", "")),
			]
			if _activated_scenarios.has(activation_key):
				continue
			_activated_scenarios[activation_key] = true
			_write_entity_state(
				str(kind), str(entry.get("id", "")), str(entry.get("state", "")), live
			)


func _activate_scenario_initial(scenario: Dictionary, live: bool) -> void:
	var quest_id := str(scenario.get("quest_id", ""))
	if not quest_id.is_empty() and not _quest_available(quest_id):
		return
	var activation_key := quest_id if not quest_id.is_empty() else "__zone__"
	if _activated_scenarios.has(activation_key):
		return
	_activated_scenarios[activation_key] = true
	for raw_entry in (scenario.get("initial_state", []) as Array):
		if raw_entry is Dictionary:
			var entry := raw_entry as Dictionary
			_write_entity_state(
				str(entry.get("kind", "")),
				str(entry.get("id", "")),
				str(entry.get("state", "")),
				live,
			)


func _activate_newly_started_scenarios() -> void:
	if _version < 2:
		# Version 1 can still carry quest_id on flattened entries.
		_apply_legacy_initial_state(true)
		return
	for raw_scenario in _scenarios:
		if raw_scenario is Dictionary:
			_activate_scenario_initial(raw_scenario as Dictionary, true)


func set_live_action_director(director: Node) -> void:
	_live_action_director = director
	_restore_completed_live_actions()


func _restore_completed_live_actions() -> void:
	if _live_action_director == null:
		return
	_pending_live_action_starts.clear()
	_pending_live_action_ends.clear()
	for beat in _completed_beats_in_order():
		if not _completed_beat_has_effect(beat):
			continue
		if str(beat.get("type", "")) != "live_action":
			continue
		var live_action_id := str(beat.get("live_action_id", ""))
		var ends_when: Dictionary = beat.get("ends_when", {}) as Dictionary
		if GameManager.is_live_action_ended(live_action_id) \
				or (not ends_when.is_empty() and _trigger_ready(ends_when, "", {})):
			_live_action_director.call("scenario_end", live_action_id)
			continue
		var started := bool(_live_action_director.call("scenario_start", live_action_id))
		if started and not ends_when.is_empty():
			_queue_live_action_end(live_action_id, ends_when)
		elif not started and not GameManager.is_live_action_ended(live_action_id):
			_pending_live_action_starts.append({
				"id": live_action_id,
				"when": ends_when,
			})


func claims_cutscene(cutscene_id: String) -> bool:
	return _claimed_cutscenes.has(cutscene_id)


func claims_live_action(live_action_id: String) -> bool:
	return _claimed_live_actions.has(live_action_id)


func scenario_entity_state(kind: String, entity_id: String) -> String:
	var states: Dictionary = _entity_states.get(kind, {}) as Dictionary
	return str(states.get(entity_id, ""))


func has_pending_playback() -> bool:
	if not _in_progress.is_empty() \
			or (_active_vignette != null and is_instance_valid(_active_vignette)):
		return true
	# A far `in_place` beat or a vignette waiting for an Ambient Live Action cast
	# is dormant gameplay state, not a presentation that should hold every choice,
	# announcement and ceremony hostage.
	for beat in _queue:
		if not GameManager.is_scenario_beat_fired(str(beat.get("id", ""))) \
				and _beat_may_start_now(beat):
			return true
	return false


func has_active_vignette() -> bool:
	return _active_vignette != null and is_instance_valid(_active_vignette)


func cancel_active_vignette() -> void:
	if has_active_vignette() and _active_vignette.has_method("cancel"):
		_active_vignette.call("cancel")


## Hidden reinforcements belonging to a started quest still count for zone-clear.
func pending_hostile_count() -> int:
	var ids: Dictionary = {}
	for raw_scenario in _scenarios:
		if not (raw_scenario is Dictionary):
			continue
		var scenario := raw_scenario as Dictionary
		var quest_id := str(scenario.get("quest_id", ""))
		if not quest_id.is_empty() and not _quest_available(quest_id):
			continue
		for raw_beat in (scenario.get("beats", []) as Array):
			if not (raw_beat is Dictionary):
				continue
			var beat := raw_beat as Dictionary
			var beat_id := str(beat.get("id", ""))
			if GameManager.is_scenario_beat_fired(beat_id) \
					or not _beat_obsolete_reason(beat).is_empty():
				continue
			# Only a reinforcement whose beat is already queued/running or whose
			# persistent trigger is due may postpone the current zone-clear
			# notification. Counting every future reinforcement deadlocks a
			# `zone_cleared` ambush behind the very event that should summon it,
			# and lets a later objective/choice suppress today's clear forever.
			if not _in_progress.has(beat_id) and not _is_queued(beat_id) \
					and not _beat_trigger_ready(beat, "", {}):
				continue
			for raw_change in (beat.get("world_changes", []) as Array):
				if not (raw_change is Dictionary):
					continue
				var change := raw_change as Dictionary
				if str(change.get("kind", "")) == "enemy" \
						and str(change.get("state", "")) in PRESENT_STATES:
					var enemy_id := str(change.get("id", ""))
					if not GameManager.defeated_enemy_ids.has(enemy_id) \
							and not GameManager.spared_enemy_ids.has(enemy_id):
						ids[enemy_id] = true
	return ids.size()


func should_defer_narrative_actor_state(actor_id: String) -> bool:
	## Choice outcomes are globally durable, but an after-choice vignette may need
	## to show the affected NPC flee or die first. Main asks this while handling
	## NarrativeState.narrative_changed; matching branch beats temporarily own the
	## actor until their scripted presentation/state beat completes.
	if actor_id.is_empty():
		return false
	for beat in _ordered_beats():
		if GameManager.is_scenario_beat_fired(str(beat.get("id", ""))):
			continue
		var trigger: Dictionary = beat.get("trigger", {}) as Dictionary
		if str(trigger.get("type", "")) != "quest_choice" \
				or not NarrativeState.choice_matches(trigger):
			continue
		for raw_change in (beat.get("world_changes", []) as Array):
			if raw_change is Dictionary and str((raw_change as Dictionary).get("id", "")) == actor_id:
				return true
		var vignette: Dictionary = beat.get("vignette", {}) as Dictionary
		var anchor: Dictionary = vignette.get("anchor", {}) as Dictionary
		if str(anchor.get("id", "")) == actor_id:
			return true
		for raw_action in (vignette.get("actions", []) as Array):
			if raw_action is Dictionary \
					and str((raw_action as Dictionary).get("actor", "")) == actor_id:
				return true
	return false


# ── evaluation ────────────────────────────────────────────────────────────────


func notify_zone_ready() -> void:
	_zone_entered = true
	_activate_newly_started_scenarios()
	_check_live_action_ends()
	_evaluate()


func notify_event(event_type: String, params: Dictionary = {}) -> void:
	_activate_newly_started_scenarios()
	_latch_matching_event_beats(event_type, params)
	# End an ambient situation before evaluating the newly unlocked authored
	# beat. This is the handoff point between the live-action language and a
	# vignette/cutscene that may use the exact same actors.
	_check_live_action_ends(event_type, params)
	_evaluate(event_type, params)


func _process(delta: float) -> void:
	if not _zone_entered:
		return
	_evaluate_timer -= delta
	if _evaluate_timer <= 0.0:
		_evaluate_timer = EVALUATE_INTERVAL
		_activate_newly_started_scenarios()
		_retry_pending_live_action_starts()
		_check_live_action_ends()
		_evaluate()


func _evaluate(event_type: String = "", params: Dictionary = {}) -> void:
	if not _zone_entered:
		return
	for raw_scenario in _scenarios:
		if not (raw_scenario is Dictionary):
			continue
		var scenario := raw_scenario as Dictionary
		var quest_id := str(scenario.get("quest_id", ""))
		# Every trigger belongs to its scenario's quest, including raw world
		# events such as npc_talked/object_interacted/zone_cleared. Without this
		# outer gate an inactive side quest can consume a coincidental event and
		# alter the zone before the player ever accepts it.
		if not quest_id.is_empty() and not _quest_available(quest_id):
			continue
		var blocked := false
		for raw_beat in (scenario.get("beats", []) as Array):
			if not (raw_beat is Dictionary):
				continue
			var beat := raw_beat as Dictionary
			var beat_id := str(beat.get("id", ""))
			if GameManager.is_scenario_beat_fired(beat_id):
				continue
			if _in_progress.has(beat_id):
				blocked = true
				continue
			var obsolete_reason := _beat_obsolete_reason(beat)
			if _is_queued(beat_id):
				if obsolete_reason.is_empty():
					blocked = true
					continue
				_remove_queued_beat(beat_id)
				# Preserve quest order: once removed, an obsolete later beat waits
				# for the earlier unresolved beat to settle before being consumed.
				if blocked:
					continue
			if not obsolete_reason.is_empty():
				_consume_obsolete_beat(beat, obsolete_reason)
				if _is_queued(beat_id):
					blocked = true
				continue
			if not _beat_trigger_ready(beat, event_type, params):
				blocked = true
				continue
			if blocked:
				continue
			var beat_type := str(beat.get("type", ""))
			if beat_type in ["objective", "state"]:
				_apply_world_changes(beat, "before", true)
				_apply_world_changes(beat, "after", true)
				GameManager.mark_scenario_beat_fired(beat_id)
				_flush_narrative_states()
				continue
			_enqueue(beat)
			blocked = true
	_drain()


func _trigger_ready(trigger: Dictionary, event_type: String, params: Dictionary) -> bool:
	var kind := str(trigger.get("type", ""))
	match kind:
		"zone_enter":
			var quest_id := str(trigger.get("quest_id", ""))
			return _zone_entered and (quest_id.is_empty() or _quest_available(quest_id))
		"objective_completed":
			return QuestManager.has_reached_story_ref("%s:%s" % [
				str(trigger.get("quest_id", "")), str(trigger.get("objective_id", "")),
			])
		"objective_started":
			return QuestManager.is_objective_active(
				str(trigger.get("quest_id", "")), str(trigger.get("objective_id", ""))
			)
		"quest_complete":
			return QuestManager.stage_unlocked({
				"type": "quest_complete", "quest_id": str(trigger.get("quest_id", "")),
			})
		"quest_choice":
			return NarrativeState.choice_matches(trigger)
		"npc_talked":
			return event_type == "npc_talked" \
				and str(params.get("npc_id", "")) == str(trigger.get("npc_id", ""))
		"enemy_defeated":
			return event_type == "enemy_defeated" \
				and str(params.get("enemy_id", "")) == str(trigger.get("enemy_id", ""))
		"item_obtained":
			return event_type == "item_obtained" \
				and str(params.get("item_id", "")) == str(trigger.get("item_id", ""))
		"object_interacted":
			return event_type == "object_interacted" \
				and str(params.get("object_id", "")) == str(trigger.get("object_id", ""))
		"zone_cleared":
			return event_type == "zone_cleared"
	return false


func _beat_trigger_ready(
	beat: Dictionary,
	event_type: String,
	params: Dictionary,
) -> bool:
	var beat_id := str(beat.get("id", ""))
	return GameManager.is_scenario_beat_trigger_latched(beat_id) \
		or _trigger_ready(beat.get("trigger", {}) as Dictionary, event_type, params)


func _latch_matching_event_beats(event_type: String, params: Dictionary) -> void:
	if not event_type in [
		"npc_talked", "enemy_defeated", "item_obtained",
		"object_interacted", "zone_cleared",
	]:
		return
	for raw_scenario in _scenarios:
		if not (raw_scenario is Dictionary):
			continue
		var scenario := raw_scenario as Dictionary
		var quest_id := str(scenario.get("quest_id", ""))
		if not quest_id.is_empty() and not _quest_available(quest_id):
			continue
		for raw_beat in (scenario.get("beats", []) as Array):
			if not (raw_beat is Dictionary):
				continue
			var beat := raw_beat as Dictionary
			var beat_id := str(beat.get("id", ""))
			if GameManager.is_scenario_beat_fired(beat_id):
				continue
			if _trigger_ready(beat.get("trigger", {}) as Dictionary, event_type, params):
				GameManager.latch_scenario_beat_trigger(beat_id)


func _beat_obsolete_reason(beat: Dictionary) -> String:
	var trigger: Dictionary = beat.get("trigger", {}) as Dictionary
	var kind := str(trigger.get("type", ""))
	if kind == "objective_started":
		var index := QuestManager.objective_index_of(
			str(trigger.get("quest_id", "")), str(trigger.get("objective_id", ""))
		)
		if index >= 0 and QuestManager.completed_objective_count(
				str(trigger.get("quest_id", ""))
			) > index:
			return "objective_passed"
	if kind == "quest_choice":
		var choice_key := str(trigger.get("choice_key", ""))
		if not choice_key.is_empty() and NarrativeState.choices.has(choice_key) \
				and not NarrativeState.choice_matches(trigger):
			return "branch_not_selected"
	if kind == "zone_enter":
		var quest_id := str(trigger.get("quest_id", ""))
		if not quest_id.is_empty() and QuestManager.quest_state_name(quest_id) == "completed":
			return "quest_already_complete"
	return ""


# ── firing ────────────────────────────────────────────────────────────────────


func _is_queued(beat_id: String) -> bool:
	for beat in _queue:
		if str(beat.get("id", "")) == beat_id:
			return true
	return false


func _remove_queued_beat(beat_id: String) -> void:
	for index in range(_queue.size() - 1, -1, -1):
		if str(_queue[index].get("id", "")) == beat_id:
			_queue.remove_at(index)


func _live_action_interval_is_open(beat: Dictionary) -> bool:
	var ends_when: Dictionary = beat.get("ends_when", {}) as Dictionary
	return ends_when.is_empty() or not _trigger_ready(ends_when, "", {})


func _consume_obsolete_beat(beat: Dictionary, reason: String) -> void:
	var beat_id := str(beat.get("id", ""))
	var beat_type := str(beat.get("type", ""))
	if reason == "branch_not_selected":
		GameManager.mark_scenario_beat_retired(beat_id)
		_flush_narrative_states()
		print("[ZoneScenario] retired beat=%s reason=%s" % [beat_id, reason])
		return
	if beat_type == "live_action" and reason == "objective_passed" \
			and _live_action_interval_is_open(beat):
		# The start objective auto-advanced before the zone finished mounting, but
		# the resolving milestone is still ahead: enter the situation now.
		_enqueue(beat)
		print("[ZoneScenario] catch-up live action beat=%s" % beat_id)
		return
	if beat_type == "live_action":
		var live_action_id := str(beat.get("live_action_id", ""))
		if _live_action_director != null and _live_action_director.has_method("scenario_end"):
			_live_action_director.call("scenario_end", live_action_id)

	# Pure state milestones are deterministic and may safely catch up. A cutscene
	# or vignette that was never witnessed is retired with no effect; replay must
	# never pretend the presentation happened.
	if beat_type in ["objective", "state"] or beat_type == "live_action":
		_apply_world_changes(beat, "before", true)
		_apply_world_changes(beat, "after", true)
		GameManager.mark_scenario_beat_fired(beat_id)
	else:
		GameManager.mark_scenario_beat_retired(beat_id)
	_flush_narrative_states()
	print("[ZoneScenario] retired beat=%s reason=%s" % [beat_id, reason])


func _enqueue(beat: Dictionary) -> void:
	var beat_id := str(beat.get("id", ""))
	if beat_id.is_empty() or _is_queued(beat_id) or _in_progress.has(beat_id):
		return
	_queue.append(beat)


func _schedule_drain_retry() -> void:
	if _drain_retry_pending or not is_inside_tree():
		return
	_drain_retry_pending = true
	get_tree().create_timer(DRAIN_RETRY_SECONDS).timeout.connect(func() -> void:
		_drain_retry_pending = false
		_drain()
	, CONNECT_ONE_SHOT)


func _drain() -> void:
	if _queue.is_empty():
		return
	if not _stage_is_free():
		_schedule_drain_retry()
		return
	# A far `in_place` beat in one quest must not starve a ready cutscene/vignette
	# from another quest. Per-quest order is already enforced by _evaluate.
	var ready_index := -1
	for index in range(_queue.size()):
		var candidate: Dictionary = _queue[index]
		if GameManager.is_scenario_beat_fired(str(candidate.get("id", ""))):
			ready_index = index
			break
		var obsolete_reason := _beat_obsolete_reason(candidate)
		if not obsolete_reason.is_empty() and not (
			str(candidate.get("type", "")) == "live_action"
			and obsolete_reason == "objective_passed"
			and _live_action_interval_is_open(candidate)
		):
			_queue.remove_at(index)
			_consume_obsolete_beat(candidate, obsolete_reason)
			_drain.call_deferred()
			_evaluate.call_deferred()
			return
		if _beat_may_start_now(candidate):
			ready_index = index
			break
	if ready_index < 0:
		_schedule_drain_retry()
		return
	var beat: Dictionary = _queue[ready_index]
	_queue.remove_at(ready_index)
	var beat_id := str(beat.get("id", ""))
	if GameManager.is_scenario_beat_fired(beat_id):
		_drain.call_deferred()
		return
	_in_progress[beat_id] = {"snapshot": _capture_beat_snapshot(beat)}
	_apply_world_changes(beat, "before", true, _vignette_spawn_ids(beat))
	match str(beat.get("type", "")):
		"vignette":
			_play_vignette(beat)
		"cutscene":
			_play_cutscene(beat)
		"live_action":
			_start_live_action(beat)
		_:
			_complete_beat(beat)


func _stage_is_free() -> bool:
	if _main != null and _main.has_method("is_battle_active") \
			and bool(_main.call("is_battle_active")):
		return false
	if GameManager.ui_blocking_input:
		return false
	if get_tree().get_first_node_in_group("active_cutscene_player") != null:
		return false
	if has_active_vignette():
		return false
	if _main != null and _main.has_method("has_pending_cutscene_playback") \
			and bool(_main.call("has_pending_cutscene_playback")):
		return false
	return true


func _beat_may_start_now(beat: Dictionary) -> bool:
	if str(beat.get("type", "")) != "vignette":
		return true
	if not _vignette_cast_is_free(beat):
		return false
	var vignette: Dictionary = beat.get("vignette", {}) as Dictionary
	if str(vignette.get("witness", "auto")) != "in_place":
		return true
	return _player_within(vignette)


func _vignette_cast_is_free(beat: Dictionary) -> bool:
	if _main == null or not _main.has_method("scenario_actor_node"):
		return true
	var vignette: Dictionary = beat.get("vignette", {}) as Dictionary
	var checked: Dictionary = {}
	for raw_action in (vignette.get("actions", []) as Array):
		if not (raw_action is Dictionary):
			continue
		var actor_id := str((raw_action as Dictionary).get("actor", ""))
		if actor_id.is_empty() or actor_id == "player" or checked.has(actor_id):
			continue
		checked[actor_id] = true
		var actor: Node = _main.call("scenario_actor_node", actor_id) as Node
		if actor != null and is_instance_valid(actor) \
				and actor.has_method("is_in_live_action") \
				and bool(actor.call("is_in_live_action")):
			return false
	return true


func _vignette_spawn_ids(beat: Dictionary) -> Dictionary:
	var ids: Dictionary = {}
	if str(beat.get("type", "")) != "vignette":
		return ids
	var vignette: Dictionary = beat.get("vignette", {}) as Dictionary
	for raw_action in (vignette.get("actions", []) as Array):
		if raw_action is Dictionary and str((raw_action as Dictionary).get("type", "")) == "spawn":
			ids[str((raw_action as Dictionary).get("actor", ""))] = true
	return ids


func _play_vignette(beat: Dictionary) -> void:
	var vignette: Dictionary = beat.get("vignette", {}) as Dictionary
	if vignette.is_empty() or _main == null:
		_fail_beat(beat, "missing vignette or world owner")
		return
	var player_node: Node2D = VignettePlayerScript.new() as Node2D
	_active_vignette = player_node
	_main.add_child(player_node)
	player_node.vignette_finished.connect(func(_id: String) -> void:
		_active_vignette = null
		_complete_beat(beat)
	)
	player_node.vignette_cancelled.connect(func(_id: String) -> void:
		_active_vignette = null
		_retry_beat(beat, "cancelled by a higher-priority gameplay state")
	)
	player_node.vignette_retry_requested.connect(func(_id: String, reason: String) -> void:
		_active_vignette = null
		_retry_beat(beat, reason)
	)
	player_node.vignette_failed.connect(func(_id: String, reason: String) -> void:
		_active_vignette = null
		_fail_beat(beat, "vignette action failed: %s" % reason)
	)
	print("[ZoneScenario] vignette beat=%s id=%s actions=%d" % [
		str(beat.get("id", "")), str(vignette.get("id", "")),
		(vignette.get("actions", []) as Array).size(),
	])
	player_node.play(vignette, _main, _player, _characters_root)


func _retry_beat(beat: Dictionary, reason: String) -> void:
	var beat_id := str(beat.get("id", ""))
	_rollback_beat(beat)
	_in_progress.erase(beat_id)
	print("[ZoneScenario] presentation interrupted; will retry beat=%s reason=%s" % [
		beat_id, reason,
	])
	# The beat remains unfired and unretired. Re-evaluation also re-checks stage,
	# proximity and cast ownership, so a battle/cutscene or distant player keeps
	# it dormant until retrying is genuinely safe.
	# Retry on the bounded evaluator cadence. A deferred immediate retry forms a
	# self-scheduling loop when a claimed Live Action is waiting for its cast and
	# can flood a frame/log without giving the missing node time to mount.
	if _evaluate_timer <= 0.0 or _evaluate_timer > DRAIN_RETRY_SECONDS:
		_evaluate_timer = DRAIN_RETRY_SECONDS


func _player_within(vignette: Dictionary) -> bool:
	if _player == null or not is_instance_valid(_player):
		return true
	var anchor_position := Vector2.INF
	var anchor: Dictionary = vignette.get("anchor", {}) as Dictionary
	var anchor_id := str(anchor.get("id", ""))
	if not anchor_id.is_empty() and _main != null \
			and _main.has_method("find_entity_global_position"):
		anchor_position = _main.call(
			"find_entity_global_position", str(anchor.get("kind", "npc")), anchor_id
		)
	if anchor_position == Vector2.INF:
		var tile: Dictionary = vignette.get("anchor_tile", {}) as Dictionary
		anchor_position = Vector2(float(tile.get("x", 0)), float(tile.get("y", 0))) \
			* GameManager.TILE_SIZE + Vector2.ONE * (GameManager.TILE_SIZE * 0.5)
	var radius := float(vignette.get("activation_radius_tiles", 13)) * float(GameManager.TILE_SIZE)
	return _player.global_position.distance_to(anchor_position) <= radius


func _play_cutscene(beat: Dictionary) -> void:
	var cutscene_id := str(beat.get("cutscene_id", ""))
	if _main == null or not _main.has_method("play_scenario_cutscene"):
		_fail_beat(beat, "world cannot play scheduled cutscene")
		return
	print("[ZoneScenario] cutscene beat=%s id=%s" % [str(beat.get("id", "")), cutscene_id])
	var started: bool = bool(_main.call(
		"play_scenario_cutscene",
		cutscene_id,
		func() -> void: _complete_beat(beat),
	))
	if not started:
		_fail_beat(beat, "scheduled cutscene is missing/already consumed")


func _start_live_action(beat: Dictionary) -> void:
	var live_action_id := str(beat.get("live_action_id", ""))
	if _live_action_director == null \
			or not _live_action_director.has_method("scenario_start"):
		_fail_beat(beat, "live-action director unavailable")
		return
	var started := bool(_live_action_director.call("scenario_start", live_action_id))
	if not started and not GameManager.is_live_action_ended(live_action_id):
		# A false return is not success: the director has not yet acquired the
		# authored cast. Roll back the beat's before-state and retry after the
		# bodies mount/become free; never persist a show the player did not see.
		_retry_beat(beat, "claimed live-action cast is not ready")
		return
	var ends_when: Dictionary = beat.get("ends_when", {}) as Dictionary
	if not ends_when.is_empty() and not GameManager.is_live_action_ended(live_action_id):
		_queue_live_action_end(live_action_id, ends_when)
	_complete_beat(beat)


func _queue_live_action_end(live_action_id: String, ends_when: Dictionary) -> void:
	for entry in _pending_live_action_ends:
		if str(entry.get("id", "")) == live_action_id:
			return
	_pending_live_action_ends.append({"id": live_action_id, "when": ends_when})


func _retry_pending_live_action_starts() -> void:
	if _pending_live_action_starts.is_empty() or _live_action_director == null:
		return
	var remaining: Array[Dictionary] = []
	for entry in _pending_live_action_starts:
		var live_action_id := str(entry.get("id", ""))
		var ends_when: Dictionary = entry.get("when", {}) as Dictionary
		if GameManager.is_live_action_ended(live_action_id):
			continue
		# The resolving milestone may have landed before the delayed cast became
		# available. Retire the held show instead of flashing it after resolution.
		if not ends_when.is_empty() and _trigger_ready(ends_when, "", {}):
			_live_action_director.call("scenario_end", live_action_id)
			continue
		var started := bool(_live_action_director.call("scenario_start", live_action_id))
		if started:
			if not ends_when.is_empty():
				_queue_live_action_end(live_action_id, ends_when)
		else:
			remaining.append(entry)
	_pending_live_action_starts = remaining


func _check_live_action_ends(
	event_type: String = "",
	params: Dictionary = {},
) -> void:
	if _pending_live_action_ends.is_empty():
		return
	var remaining: Array[Dictionary] = []
	for entry in _pending_live_action_ends:
		if _trigger_ready(entry["when"] as Dictionary, event_type, params):
			if _live_action_director != null and _live_action_director.has_method("scenario_end"):
				_live_action_director.call("scenario_end", str(entry["id"]))
		else:
			remaining.append(entry)
	_pending_live_action_ends = remaining


func _complete_beat(beat: Dictionary) -> void:
	var beat_id := str(beat.get("id", ""))
	if not _in_progress.has(beat_id):
		return
	var performed_states := (
		_vignette_performed_state_keys(beat)
		if str(beat.get("type", "")) == "vignette"
		else {}
	)
	# Vignette actions already materialized these exact states on screen. Commit
	# them to the local replay overlay without replaying SFX, collision rebuilds
	# or actor transitions a second time at the final frame.
	_apply_world_changes(beat, "after", true, {}, performed_states)
	_in_progress.erase(beat_id)
	GameManager.mark_scenario_beat_fired(beat_id)
	_flush_narrative_states()
	print("[ZoneScenario] completed beat=%s" % beat_id)
	_drain.call_deferred()
	_evaluate.call_deferred()


func _fail_beat(beat: Dictionary, reason: String) -> void:
	# Packaging validates references, so reaching this branch means corrupted or
	# legacy data. Retire without applying the unseen consequence; never deadlock
	# the entire quest behind a missing presentation asset.
	var beat_id := str(beat.get("id", ""))
	_rollback_beat(beat)
	_in_progress.erase(beat_id)
	GameManager.mark_scenario_beat_retired(beat_id)
	_flush_narrative_states()
	printerr("[ZoneScenario] retired failed beat=%s: %s" % [beat_id, reason])
	_drain.call_deferred()
	_evaluate.call_deferred()


func _capture_beat_snapshot(beat: Dictionary) -> Array[Dictionary]:
	var touched: Dictionary = {}
	for raw_change in (beat.get("world_changes", []) as Array):
		if raw_change is Dictionary:
			var change := raw_change as Dictionary
			var kind := str(change.get("kind", ""))
			var entity_id := str(change.get("id", ""))
			if _entity_states.has(kind) and not entity_id.is_empty():
				touched["%s:%s" % [kind, entity_id]] = {"kind": kind, "id": entity_id}
	var vignette: Dictionary = beat.get("vignette", {}) as Dictionary
	for raw_action in (vignette.get("actions", []) as Array):
		if not (raw_action is Dictionary):
			continue
		var action := raw_action as Dictionary
		var action_type := str(action.get("type", ""))
		var entity_id := str(action.get("actor", ""))
		var kind := str(action.get("entity_kind", ""))
		if action_type == "object_state":
			kind = "object"
			entity_id = str(action.get("object_id", ""))
		elif action_type in ["despawn", "die"]:
			kind = _kind_for_entity_in_beat(entity_id, beat)
		if action_type in ["spawn", "despawn", "die", "object_state"] \
				and _entity_states.has(kind) and not entity_id.is_empty():
			touched["%s:%s" % [kind, entity_id]] = {"kind": kind, "id": entity_id}
	var snapshot: Array[Dictionary] = []
	for entry in touched.values():
		var item := (entry as Dictionary).duplicate()
		var states: Dictionary = _entity_states[item["kind"]] as Dictionary
		item["had_state"] = states.has(item["id"])
		item["state"] = str(states.get(item["id"], ""))
		snapshot.append(item)
	return snapshot


func _kind_for_entity_in_beat(entity_id: String, beat: Dictionary) -> String:
	for raw_change in (beat.get("world_changes", []) as Array):
		if raw_change is Dictionary and str((raw_change as Dictionary).get("id", "")) == entity_id:
			return str((raw_change as Dictionary).get("kind", ""))
	for kind in _entity_states.keys():
		if (_entity_states[kind] as Dictionary).has(entity_id):
			return str(kind)
	return ""


func _rollback_beat(beat: Dictionary) -> void:
	var record: Dictionary = _in_progress.get(str(beat.get("id", "")), {}) as Dictionary
	for raw_entry in (record.get("snapshot", []) as Array):
		if not (raw_entry is Dictionary):
			continue
		var entry := raw_entry as Dictionary
		var kind := str(entry.get("kind", ""))
		var entity_id := str(entry.get("id", ""))
		if not _entity_states.has(kind):
			continue
		var states: Dictionary = _entity_states[kind] as Dictionary
		if bool(entry.get("had_state", false)):
			states[entity_id] = str(entry.get("state", ""))
		else:
			states.erase(entity_id)
		_entity_states[kind] = states
		if _main != null and _main.has_method("scenario_restore_entity_baseline"):
			_main.call(
				"scenario_restore_entity_baseline",
				entity_id,
				kind,
				str(entry.get("state", "")) if bool(entry.get("had_state", false)) else "",
			)


# ── local world state ─────────────────────────────────────────────────────────


func _apply_world_changes(
	beat: Dictionary,
	phase: String,
	live: bool,
	deferred_reveals: Dictionary = {},
	silent_state_keys: Dictionary = {},
) -> void:
	for raw in (beat.get("world_changes", []) as Array):
		if not (raw is Dictionary):
			continue
		var change := raw as Dictionary
		if str(change.get("when", "after")) != phase:
			continue
		var entity_id := str(change.get("id", ""))
		var materialize := not (
			phase == "before"
			and str(change.get("state", "")) in PRESENT_STATES
			and deferred_reveals.has(entity_id)
		)
		_write_entity_state(
			str(change.get("kind", "")),
			entity_id,
			str(change.get("state", "")),
			live and materialize and not silent_state_keys.has(_state_change_key(
				str(change.get("kind", "")),
				entity_id,
				str(change.get("state", "")),
			)),
		)


func _state_change_key(kind: String, entity_id: String, state: String) -> String:
	return "%s:%s:%s" % [kind, entity_id, state]


func _vignette_performed_state_keys(beat: Dictionary) -> Dictionary:
	var keys: Dictionary = {}
	var vignette: Dictionary = beat.get("vignette", {}) as Dictionary
	for raw_action in (vignette.get("actions", []) as Array):
		if not (raw_action is Dictionary):
			continue
		var action := raw_action as Dictionary
		var action_type := str(action.get("type", ""))
		var kind := ""
		var entity_id := ""
		var state := ""
		match action_type:
			"spawn":
				kind = str(action.get("entity_kind", ""))
				entity_id = str(action.get("actor", ""))
				state = "present"
			"despawn":
				entity_id = str(action.get("actor", ""))
				kind = _kind_for_entity_in_beat(entity_id, beat)
				state = "hidden"
			"die":
				entity_id = str(action.get("actor", ""))
				kind = _kind_for_entity_in_beat(entity_id, beat)
				state = "dead"
			"object_state":
				kind = "object"
				entity_id = str(action.get("object_id", ""))
				state = str(action.get("state", ""))
		if not kind.is_empty() and not entity_id.is_empty() and not state.is_empty():
			keys[_state_change_key(kind, entity_id, state)] = true
	return keys


func _write_entity_state(kind: String, entity_id: String, state: String, live: bool) -> void:
	if entity_id.is_empty() or not _entity_states.has(kind):
		return
	if not state in ["present", "hidden", "dead", "inactive", "open", "closed", "broken", "revealed"]:
		return
	var states: Dictionary = _entity_states[kind] as Dictionary
	states[entity_id] = state
	_entity_states[kind] = states
	if live and _main != null and _main.has_method("scenario_apply_entity_state"):
		_main.call("scenario_apply_entity_state", entity_id, kind, state)
		print("[ZoneScenario] world %s '%s' -> %s" % [kind, entity_id, state])


func _flush_narrative_states() -> void:
	if _main != null and _main.has_method("scenario_flush_narrative_states"):
		_main.call("scenario_flush_narrative_states")


# ── helpers ───────────────────────────────────────────────────────────────────


func _ordered_beats() -> Array[Dictionary]:
	var beats: Array[Dictionary] = []
	for raw_scenario in _scenarios:
		if not (raw_scenario is Dictionary):
			continue
		for beat in ((raw_scenario as Dictionary).get("beats", []) as Array):
			if beat is Dictionary:
				beats.append(beat as Dictionary)
	return beats


func _quest_available(quest_id: String) -> bool:
	return QuestManager.is_quest_started(quest_id) \
		or QuestManager.will_start_on_zone_entry(quest_id, _zone_id)


func _completed_beats_in_order() -> Array[Dictionary]:
	var beats: Array[Dictionary] = []
	for beat in _ordered_beats():
		if GameManager.is_scenario_beat_fired(str(beat.get("id", ""))):
			beats.append(beat)
	beats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_order := GameManager.scenario_beat_completion_order(str(a.get("id", "")))
		var b_order := GameManager.scenario_beat_completion_order(str(b.get("id", "")))
		if a_order > 0 and b_order > 0:
			return a_order < b_order
		if a_order != b_order:
			return a_order > 0
		# Both are legacy boolean entries; retain their packaged author order.
		return _ordered_beats().find(a) < _ordered_beats().find(b)
	)
	return beats


func _completed_beat_has_effect(beat: Dictionary) -> bool:
	var beat_id := str(beat.get("id", ""))
	if GameManager.is_scenario_beat_retired(beat_id):
		return false
	var trigger: Dictionary = beat.get("trigger", {}) as Dictionary
	# Migration safety for saves created before retired dispositions existed:
	# an unselected authoritative branch is always consequence-free.
	return str(trigger.get("type", "")) != "quest_choice" \
		or NarrativeState.choice_matches(trigger)


func _total_beats() -> int:
	return _ordered_beats().size()
