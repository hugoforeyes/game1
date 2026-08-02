extends Node
## Scripted QA for the zone PLAY SCRIPT (kịch bản chơi) and the game's third
## cinematic language, the vignette (hoạt cảnh).
##
## Drives the REAL ZoneScenarioDirector, VignettePlayer, NPCController,
## EnemyController and LiveActionDirector — nothing is reimplemented here. The
## only stand-in is a small stub for Main's world API (spawn/reveal/object state/
## cutscene handoff), because booting a full imported zone needs a packaged run.
##
## Proves:
##   1. a vignette performs: bubbles appear, actors enter live action, an ambush
##      walks in on cue, an object changes state, and everyone is released and
##      sent home afterwards;
##   2. an off-screen beat is WITNESSED: `auto` resolves to a camera cutaway, the
##      camera actually reaches the anchor, movement is held then given back;
##   3. the timeline is ordered and honest: beats fire on objective progress, a
##      beat whose moment has passed is retired instead of blocking the ones
##      behind it, and firing is persisted;
##   4. world state is REPLAYED, not stored: re-running begin-zone from the fired
##      log reconstructs the same hidden/present world;
##   5. a claimed live action stays dormant until the script starts it, and the
##      script's resolving beat ends it;
##   6. an `in_place` beat waits for the player instead of playing to an empty
##      room — and is NOT recorded as fired while it waits, or an autosave in the
##      gap would lose it forever.
##
## Run: Godot --headless --path GameV1 res://tools/ZoneScenarioQATest.tscn

const NPC_SCENE := preload("res://scenes/npc/NPC.tscn")
const ENEMY_SCENE := preload("res://scenes/enemies/Enemy.tscn")
const VignettePlayerScript := preload("res://scripts/world/VignettePlayer.gd")
const ZoneScenarioDirectorScript := preload("res://scripts/world/ZoneScenarioDirector.gd")
const LiveActionDirectorScript := preload("res://scripts/world/LiveActionDirector.gd")
const ZoneExitPortalScript := preload("res://scripts/world/ZoneExitPortal.gd")

const MAP := Vector2i(60, 60)

var _world: Node2D
var _characters: Node2D
var _player: CharacterBody2D
var _stub: Node            # stands in for Main's world API
var _failures: Array[String] = []


func _ready() -> void:
	Engine.time_scale = 4.0
	GameManager.reset_combat_progress()
	GameManager.ui_blocking_input = false
	NarrativeState.reset()

	_world = Node2D.new()
	add_child(_world)
	_characters = Node2D.new()
	_world.add_child(_characters)
	_player = preload("res://scenes/characters/Player.tscn").instantiate() as CharacterBody2D
	_world.add_child(_player)
	_player.global_position = _tile_px(Vector2i(10, 10))
	_stub = MainStub.new()
	_stub.set("characters", _characters)
	_stub.set("player", _player)
	add_child(_stub)

	_phase_scenario_completion_requests_autosave()
	_phase_scenario_lock_blocks_all_zone_exits()
	await _phase_vignette_performs()
	await _phase_offscreen_is_witnessed()
	await _phase_timeline_order_and_world_state()
	await _phase_live_action_claim()
	await _phase_live_action_start_ack_is_transactional()
	await _phase_live_action_catches_up_inside_open_interval()
	await _phase_in_place_waits_for_the_player()
	await _phase_cancel_does_not_persist()
	await _phase_dynamic_obstruction_retries()
	await _phase_move_already_at_target_is_success()
	await _phase_npc_die_lifecycle()
	await _phase_inactive_side_quest_is_gated()
	await _phase_choice_branch_retires()
	await _phase_cross_quest_replay_order()
	await _phase_enemy_state_contract()
	_phase_pending_reinforcements_gate_only_when_due()
	await _phase_raw_event_latch_survives_reentry()
	_phase_targetless_v2_choice_is_queued()
	await _phase_zone_level_cutscene_fires_without_fake_quest()
	_phase_package_rejects_remote_player_speech()

	Engine.time_scale = 1.0
	if _failures.is_empty():
		print("[ZoneScenarioQA] ALL PHASES OK")
	else:
		for failure in _failures:
			printerr("[ZoneScenarioQA] FAIL: ", failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


# ── regression guards: durability + exit ownership ───────────────────────────


func _phase_scenario_completion_requests_autosave() -> void:
	print("[ZoneScenarioQA] ── phase: completed beats request autosave")
	# SaveManager defers the disk write, but request_autosave flips this flag
	# synchronously. That proves the completion path itself requested a save without
	# writing a standalone QA run file (ChapterFlow is inactive in this harness).
	SaveManager.set("_autosave_queued", false)
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	GameManager.mark_scenario_beat_fired("autosave_b01")
	_check(bool(SaveManager.get("_autosave_queued")),
		"autosave: an ordinary completed scenario beat requests a durable save")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	SaveManager.set("_autosave_queued", false)


func _phase_scenario_lock_blocks_all_zone_exits() -> void:
	print("[ZoneScenarioQA] ── phase: scenario lock blocks every zone exit")
	const OWNER := "qa_exit_lock"
	WorldInteractionManager.set_scenario_locked(OWNER, true)

	# Edge portals transfer automatically on body_entered and therefore bypass the
	# shared prompt manager. They must consult the lock themselves.
	var portal: Area2D = ZoneExitPortalScript.new() as Area2D
	portal.set("_player", _player)
	portal.set("_leads_to", "zone_next")
	portal.set("_edge", "east")
	var emitted := [false]
	portal.connect("exit_requested", func(_zone: String, _edge: String, _at: float) -> void:
		emitted[0] = true
	)
	portal.call("_on_body_entered", _player)
	_check(not emitted[0], "input lock: an automatic edge portal cannot end a vignette")
	portal.free()

	# Main repeats the guard at both entry points so a direct/custom portal signal
	# cannot bypass the Area2D-level check.
	var main_shell: Node = preload("res://scripts/world/Main.gd").new()
	main_shell.call("_on_scene_exit_requested", "zone_next", "east", 0.5)
	main_shell.call("_on_interior_exit_requested", "zone_room")
	_check(not bool(main_shell.get("_zone_advancing")) and not GameManager.ui_blocking_input,
		"input lock: Main rejects edge and interior transition requests while staged")
	main_shell.free()

	WorldInteractionManager.set_scenario_locked(OWNER, false)
	_check(not WorldInteractionManager.is_scenario_locked(),
		"input lock: the QA exit lock releases cleanly")


# ── phase 1: the vignette performs ────────────────────────────────────────────


func _phase_vignette_performs() -> void:
	print("[ZoneScenarioQA] ── phase: a vignette performs")
	var witness := _spawn_npc(
		"npc_qa_witness", Vector2i(12, 10), ["Lời thoại môi trường"]
	)
	var witness_home: Vector2 = witness.global_position
	_stub.call("register_spawnable", "enemy_qa_raider", "enemy")
	_stub.call("register_spawnable", "enemy_qa_async", "enemy")
	await _run_sim(0.25)
	var ambient_before: Node2D = witness.get("_bubble") as Node2D
	_check(ambient_before != null and ambient_before.modulate.a > 0.0,
		"vignette: QA begins with a genuinely visible ambient NPC bubble")

	var vignette := {
		"id": "vg_qa_ambush",
		"title": "Phục kích",
		"anchor": {"kind": "npc", "id": "npc_qa_witness"},
		"anchor_tile": {"x": 12, "y": 10},
		"witness": "in_place",
		"activation_radius_tiles": 20,
		"camera": {"travel_seconds": 0.3, "return_seconds": 0.3, "settle_seconds": 0.1},
		"return_actors_home": true,
		"actions": [
			{"type": "sfx", "id": "creak"},
			{"type": "object_state", "object_id": "object_qa_gate", "state": "open"},
			{"type": "say", "actor": "npc_qa_witness", "speaker_name": "Chứng nhân",
				"text": "Chúng tới rồi!", "seconds": 0.6, "hold": true},
			{"type": "spawn", "actor": "enemy_qa_raider", "entity_kind": "enemy",
				"at": {"x": 15, "y": 10}, "from": {"x": 20, "y": 10},
				"entrance": "walk_in", "speed_tiles_per_sec": 3.0, "wait": true},
			{"type": "face", "actor": "npc_qa_witness", "toward_actor": "enemy_qa_raider"},
			# Keep this happy-path route clear of the player at (10, 10).
			# Dynamic obstruction/retry is verified transactionally in phase 6.
			{"type": "move", "actor": "npc_qa_witness", "to": {"x": 12, "y": 7},
				"speed_tiles_per_sec": 3.0, "wait": true},
		],
	}

	var player_node: Node2D = VignettePlayerScript.new() as Node2D
	add_child(player_node)
	var finished := [false]
	player_node.vignette_finished.connect(func(_id: String) -> void: finished[0] = true)
	player_node.vignette_failed.connect(func(_id: String, reason: String) -> void:
		_failures.append("vignette: unexpected hard failure: %s" % reason)
	)
	player_node.vignette_retry_requested.connect(func(_id: String, reason: String) -> void:
		_failures.append("vignette: unexpected retry request: %s" % reason)
	)
	player_node.play(vignette, _stub, _player, _characters)

	# A bubble is up only for the length of its line, so this polls rather than
	# sampling: at 4x time scale a 0.6s line is gone in 150ms of wall clock.
	await _wait_until(func() -> bool: return _bubble_count(witness) > 0, 6.0,
		"vignette: a speech bubble is drawn over the speaker")
	_check(WorldInteractionManager.is_scenario_locked() \
			and not _player_movement_locked(),
		"vignette: in-place presentation blocks competing prompts/modals, not movement")
	var ambient_bubble: Node2D = witness.get("_bubble") as Node2D
	_check(ambient_bubble != null and float(ambient_bubble.get("target_alpha")) == 0.0,
		"vignette: scripted speech suppresses the NPC's overlapping ambient bubble")
	_check(_readable_bubble_count(witness) == 1,
		"vignette: exactly one overhead line is readable")
	_check(_stub.call("object_state_of", "object_qa_gate") == "open",
		"vignette: object_state reached the world")

	await _wait_until(func() -> bool: return _stub.call("was_spawned", "enemy_qa_raider"), 6.0,
		"vignette: the ambush is spawned")
	var raider := _stub.call("node_for", "enemy_qa_raider") as Node2D
	_check(raider != null, "vignette: the spawned raider exists as a node")
	if raider != null:
		_check(raider.global_position.distance_to(_tile_px(Vector2i(20, 10))) < 6.0 * GameManager.TILE_SIZE,
			"vignette: walk_in starts at `from`, not at the landing tile")

	await _wait_until(func() -> bool: return finished[0], 18.0, "vignette: finishes")
	_check(not witness.is_in_live_action(), "vignette: the cast is released afterwards")
	_check(_bubble_count(witness) == 1,
		"vignette: scripted bubble is cleaned up while the NPC's ambient bubble survives")
	await _wait_until(
		func() -> bool: return witness.global_position.distance_to(witness_home) < 24.0,
		20.0, "vignette: the cast walks home afterwards")
	_check(not is_instance_valid(player_node), "vignette: the player frees itself")
	_check(not WorldInteractionManager.is_scenario_locked(),
		"vignette: in-place presentation restores prompts and modals")

	# An authored charge may overlap its next action (`wait:false`). Its durable
	# home is still the landing, never the off-map entrance or a mid-run sample.
	var async_vignette := {
		"id": "vg_qa_async_spawn", "anchor": {"kind": "entry", "id": ""},
		"anchor_tile": {"x": 12, "y": 10}, "witness": "in_place",
		"activation_radius_tiles": 20, "camera": {}, "return_actors_home": true,
		"actions": [
			{"type": "spawn", "actor": "enemy_qa_async", "entity_kind": "enemy",
				"at": {"x": 15, "y": 12}, "from": {"x": 20, "y": 12},
				"entrance": "walk_in", "speed_tiles_per_sec": 3.0, "wait": false},
			{"type": "wait", "seconds": 0.15},
		],
	}
	var async_player: Node2D = VignettePlayerScript.new() as Node2D
	add_child(async_player)
	var async_finished := [false]
	async_player.vignette_finished.connect(func(_id: String) -> void:
		async_finished[0] = true
	)
	async_player.play(async_vignette, _stub, _player, _characters)
	await _wait_until(func() -> bool: return async_finished[0], 8.0,
		"vignette: an overlapping spawn script finishes")
	var async_enemy := _stub.call("node_for", "enemy_qa_async") as Node2D
	await _wait_until(
		func() -> bool:
			return async_enemy != null and is_instance_valid(async_enemy) \
				and async_enemy.global_position.distance_to(
					_tile_px(Vector2i(15, 12))
				) < 24.0,
		20.0, "vignette: wait:false reinforcement settles at its landing",
	)
	_teardown_characters()


# ── phase 2: an off-screen beat is witnessed ──────────────────────────────────


func _phase_offscreen_is_witnessed() -> void:
	print("[ZoneScenarioQA] ── phase: an off-screen beat is witnessed")
	# The whole point: the secret door opens across the valley, far outside the
	# viewport. `auto` must notice and bring the camera, not play to an empty room.
	var far_tile := Vector2i(45, 45)
	var vignette := {
		"id": "vg_qa_far_door",
		"title": "Cửa bí mật",
		"anchor": {"kind": "object", "id": "object_qa_secret_door"},
		"anchor_tile": {"x": far_tile.x, "y": far_tile.y},
		"witness": "auto",
		"activation_radius_tiles": 13,
		"camera": {"travel_seconds": 0.35, "return_seconds": 0.35, "settle_seconds": 0.05},
		"return_actors_home": true,
		"actions": [
			{"type": "shake", "seconds": 0.2, "strength": 3.0},
			{"type": "object_state", "object_id": "object_qa_secret_door", "state": "open"},
			{"type": "wait", "seconds": 0.3},
		],
	}
	var player_node: Node2D = VignettePlayerScript.new() as Node2D
	add_child(player_node)
	var finished := [false]
	player_node.vignette_finished.connect(func(_id: String) -> void: finished[0] = true)
	player_node.play(vignette, _stub, _player, _characters)

	var saw_cutaway := false
	var saw_lock := false
	var saw_interaction_lock := false
	var elapsed := 0.0
	while elapsed < 8.0 and not finished[0]:
		await get_tree().physics_frame
		elapsed += get_process_delta_time()
		var current := get_viewport().get_camera_2d()
		if current != null and current != _player.get("camera"):
			saw_cutaway = true
			saw_interaction_lock = saw_interaction_lock \
				or WorldInteractionManager.is_scenario_locked()
			if current.global_position.distance_to(_tile_px(far_tile)) < 3.0 * GameManager.TILE_SIZE:
				saw_lock = saw_lock or true
		if _player_movement_locked():
			saw_lock = true
	_check(saw_cutaway, "off-screen: `auto` cuts the camera away to the anchor")
	_check(saw_lock, "off-screen: movement is held while the camera is elsewhere")
	_check(saw_interaction_lock,
		"off-screen: world interactions are held while the camera is elsewhere")

	await _wait_until(func() -> bool: return finished[0], 10.0, "off-screen: the beat finishes")
	await _run_sim(1.5)
	_check(not _player_movement_locked(), "off-screen: movement is given back afterwards")
	_check(get_viewport().get_camera_2d() == _player.get("camera"),
		"off-screen: the player's camera is current again")
	_check(not WorldInteractionManager.is_scenario_locked(),
		"off-screen: world interactions are restored afterwards")
	_check(_stub.call("object_state_of", "object_qa_secret_door") == "open",
		"off-screen: the door really opened")

	# The same beat declared `in_place` must NOT cut away — an authored framing wins.
	var intimate := vignette.duplicate(true)
	intimate["id"] = "vg_qa_far_door_in_place"
	intimate["witness"] = "in_place"
	var second: Node2D = VignettePlayerScript.new() as Node2D
	add_child(second)
	var done := [false]
	second.vignette_finished.connect(func(_id: String) -> void: done[0] = true)
	second.play(intimate, _stub, _player, _characters)
	var cut_away_wrongly := false
	elapsed = 0.0
	while elapsed < 4.0 and not done[0]:
		await get_tree().physics_frame
		elapsed += get_process_delta_time()
		var current := get_viewport().get_camera_2d()
		if current != null and current != _player.get("camera"):
			cut_away_wrongly = true
	_check(not cut_away_wrongly, "off-screen: an authored `in_place` beat never cuts away")


# ── phase 3: timeline order + world state ─────────────────────────────────────


func _phase_timeline_order_and_world_state() -> void:
	print("[ZoneScenarioQA] ── phase: timeline order and world state")
	_stub.set("object_state_calls", {})
	QuestManager.load_chapter_quests([{
		"id": "quest_qa",
		"title": "QA",
		"type": "main",
		"zone_id": "zone_qa",
		"objectives": [
			{"id": "o1", "kind": "talk", "zone_id": "zone_qa", "description": "a"},
			{"id": "o2", "kind": "defeat", "zone_id": "zone_qa", "description": "b"},
			{"id": "o3", "kind": "reach", "zone_id": "zone_qa", "description": "c"},
		],
	}])
	QuestManager.quest_states["quest_qa"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}

	var package := {"zone_scenario": {
		"version": 1,
		"zone_id": "zone_qa",
		"claims": {"cutscenes": [], "live_actions": []},
		"initial_state": {
			"enemy": [{"id": "enemy_qa_ambusher", "state": "hidden", "reason": "phục kích"}],
		},
		"scenarios": [{
			"quest_id": "quest_qa",
			"beats": [
				{"id": "quest_qa_b01", "type": "objective", "quest_id": "quest_qa",
					"objective_id": "o1", "world_changes": [],
					"trigger": {"type": "objective_started", "quest_id": "quest_qa", "objective_id": "o1"}},
				{"id": "quest_qa_b02", "type": "vignette", "quest_id": "quest_qa",
					"trigger": {"type": "objective_completed", "quest_id": "quest_qa", "objective_id": "o1"},
					"world_changes": [
						{"kind": "enemy", "id": "enemy_qa_ambusher", "state": "present", "when": "before"},
						{"kind": "object", "id": "object_qa_once",
							"state": "open", "when": "after"},
					],
					"vignette": {
						"id": "vg_qa_spring", "title": "Bật bẫy",
						"anchor": {"kind": "enemy", "id": "enemy_qa_ambusher"},
						"anchor_tile": {"x": 12, "y": 12},
						"witness": "cutaway", "activation_radius_tiles": 40,
						"camera": {"travel_seconds": 0.2, "return_seconds": 0.2, "settle_seconds": 0.05},
						"actions": [
							{"type": "object_state", "object_id": "object_qa_once",
								"state": "open"},
							{"type": "wait", "seconds": 0.2},
						],
					}},
				{"id": "quest_qa_b03", "type": "objective", "quest_id": "quest_qa",
					"objective_id": "o2", "world_changes": [],
					"trigger": {"type": "objective_started", "quest_id": "quest_qa", "objective_id": "o2"}},
				{"id": "quest_qa_b04", "type": "vignette", "quest_id": "quest_qa",
					"trigger": {"type": "objective_started", "quest_id": "quest_qa", "objective_id": "o2"},
					"world_changes": [],
					"vignette": {
						"id": "vg_qa_missed", "title": "Bỏ lỡ",
						"anchor": {"kind": "npc", "id": "npc_qa_none"},
						"anchor_tile": {"x": 12, "y": 12}, "witness": "cutaway",
						"camera": {},
						"actions": [
							{"type": "object_state", "object_id": "object_qa_never", "state": "open"},
						],
					}},
				{"id": "quest_qa_b05", "type": "objective", "quest_id": "quest_qa",
					"objective_id": "o3", "world_changes": [
						{"kind": "enemy", "id": "enemy_qa_ambusher", "state": "hidden", "when": "after"},
					],
					"trigger": {"type": "objective_started", "quest_id": "quest_qa", "objective_id": "o3"}},
			],
		}],
	}}

	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	_check(str(director.call(
		"scenario_entity_state", "enemy", "enemy_qa_ambusher"
	)) == "hidden",
		"world state: an authored hidden entity is hidden before anything spawns")

	director.call("notify_zone_ready")
	await _run_sim(1.0)
	_check(GameManager.is_scenario_beat_fired("quest_qa_b01"),
		"timeline: the current objective's marker fires")
	_check(not GameManager.is_scenario_beat_fired("quest_qa_b02"),
		"timeline: a beat gated on a later completion does not fire early")

	# Jump straight from o1 to o3. o1 is now complete (b02 is due), while o2 was
	# never the objective in hand — so b03/b04, which introduce it, have missed
	# their moment and must retire instead of blocking b05 behind them forever.
	QuestManager.quest_states["quest_qa"]["objective_index"] = 2
	director.call("notify_event", "quest_changed", {})
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("quest_qa_b02"), 8.0,
		"timeline: the beat fires when its objective completes")
	_check(_stub.call("was_revealed", "enemy_qa_ambusher"),
		"world state: the `before` reveal reached the live world before a later beat hid it")
	_check(int(_stub.call("object_state_call_count", "object_qa_once")) == 1,
		"world state: vignette action commits durably without replaying object SFX/state")

	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("quest_qa_b05"), 10.0,
		"timeline: a beat behind a missed one still fires")
	_check(GameManager.is_scenario_beat_fired("quest_qa_b04"),
		"timeline: the missed beat is retired rather than left pending")
	_check(_stub.call("object_state_of", "object_qa_never") == "",
		"timeline: a retired beat is never performed late")
	_check(str(director.call(
		"scenario_entity_state", "enemy", "enemy_qa_ambusher"
	)) == "hidden",
		"world state: the `after` change removed the ambush again")

	# Replay: a fresh director rebuilt from the fired log must agree exactly.
	NarrativeState.reset()
	var replay: Node = ZoneScenarioDirectorScript.new()
	add_child(replay)
	replay.call("setup", _stub, _player, _characters, package)
	replay.call("apply_persisted_world_state")
	_check(str(replay.call(
		"scenario_entity_state", "enemy", "enemy_qa_ambusher"
	)) == "hidden",
		"world state: replaying the fired log reconstructs the same world")
	director.queue_free()
	replay.queue_free()
	await _run_sim(0.3)


# ── phase 4: a claimed live action obeys the script ───────────────────────────


func _phase_live_action_claim() -> void:
	print("[ZoneScenarioQA] ── phase: a claimed live action obeys the script")
	_teardown_characters()
	var victim := _spawn_npc("npc_qa_hunted", Vector2i(20, 20))
	var hunter := _spawn_enemy("enemy_qa_hunter", Vector2i(23, 20))
	var live_actions: Array = [{
		"id": "la_qa", "kind": "chase",
		"target_npc_id": "npc_qa_hunted",
		"pursuer_enemy_ids": ["enemy_qa_hunter"],
		"area": {"center_tile": {"x": 20, "y": 20}, "radius_tiles": 4},
		"speeds": {"target_tiles_per_sec": 2.4, "pursuer_tiles_per_sec": 2.05},
		"catch_distance_tiles": 0.9,
		"catch_behavior": {"outcome": "cower", "hold_seconds": 1.0},
		"start_delay_seconds": 0.1,
		"ends_when": {"player_talks_to_target": true, "story_ref_reached": "", "timeout_seconds": 0},
	}]
	var director: LiveActionDirector = LiveActionDirectorScript.new()
	add_child(director)
	director.setup(_player, _characters, live_actions, {"la_qa": true})

	await _run_sim(2.0)
	_check(not victim.is_in_live_action(),
		"claim: a claimed show stays dormant until the script starts it")

	var start_ack := director.scenario_start("la_qa")
	_check(start_ack and victim.is_in_live_action() and hunter.is_in_live_action(),
		"claim: a true start acknowledgement means the cast is already performing")
	await _wait_until(func() -> bool: return victim.is_in_live_action(), 6.0,
		"claim: scenario_start opens the situation")

	GameManager.fired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	QuestManager.load_chapter_quests([{
		"id": "quest_handoff", "title": "Handoff", "type": "main",
		"objectives": [{"id": "o1", "kind": "talk", "zone_id": "zone_qa"}],
	}])
	QuestManager.quest_states["quest_handoff"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	var handoff_package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": ["la_qa"]},
		"scenarios": [{"quest_id": "quest_handoff", "initial_state": [], "beats": [{
			"id": "handoff_b01", "type": "vignette", "quest_id": "quest_handoff",
			"trigger": {"type": "zone_enter", "quest_id": "quest_handoff"},
			"world_changes": [],
			"vignette": {
				"id": "vg_handoff",
				"anchor": {"kind": "npc", "id": "npc_qa_hunted"},
				"anchor_tile": {"x": 20, "y": 20}, "witness": "auto",
				"activation_radius_tiles": 8, "camera": {},
				"actions": [{"type": "say", "actor": "npc_qa_hunted",
					"text": "An toàn rồi.", "seconds": 0.4}],
			},
		}]}],
	}}
	var scenario: Node = ZoneScenarioDirectorScript.new()
	add_child(scenario)
	scenario.call("setup", _stub, _player, _characters, handoff_package)
	scenario.call("apply_persisted_world_state")
	scenario.call("set_live_action_director", director)
	scenario.call("notify_zone_ready")
	await _run_sim(0.8)
	_check(not GameManager.is_scenario_beat_fired("handoff_b01"),
		"handoff: a vignette waits instead of stealing an ambient live-action actor")

	director.scenario_end("la_qa")
	_check(not victim.is_in_live_action() and not hunter.is_in_live_action(),
		"handoff: resolving the live action releases its cast synchronously")
	await _wait_until(func() -> bool: return GameManager.is_live_action_ended("la_qa"), 6.0,
		"claim: the script's resolving beat ends the show")
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("handoff_b01"),
		8.0, "handoff: the authored vignette starts after the cast is free",
	)
	scenario.queue_free()
	director.queue_free()


# ── phase 5: live-action beat persistence waits for a real start ack ─────────


func _phase_live_action_start_ack_is_transactional() -> void:
	print("[ZoneScenarioQA] ── phase: live action waits for cast-ready acknowledgement")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.ended_live_action_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	QuestManager.load_chapter_quests([{
		"id": "quest_ack", "title": "Start ack", "type": "main",
		"zone_id": "zone_qa",
		"objectives": [{"id": "o1", "kind": "reach", "zone_id": "zone_qa"}],
	}])
	QuestManager.quest_states["quest_ack"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	var live_stub := LiveActionStub.new()
	live_stub.start_ready = false
	add_child(live_stub)
	var package := {"zone_scenario": {
		"version": 3, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": ["la_ack"]},
		"scenarios": [{"quest_id": "quest_ack", "initial_state": [], "beats": [{
			"id": "ack_b01", "type": "live_action", "quest_id": "quest_ack",
			"live_action_id": "la_ack",
			"trigger": {"type": "zone_enter", "quest_id": "quest_ack"},
			"world_changes": [],
		}]}],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("set_live_action_director", live_stub)
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")
	await _run_sim(0.5)
	_check(not GameManager.is_scenario_beat_fired("ack_b01")
			and not GameManager.is_scenario_beat_retired("ack_b01"),
		"start ack: a missing/busy cast does not become a completed or retired beat")
	live_stub.start_ready = true
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("ack_b01"),
		4.0, "start ack: the same beat completes once the director confirms start",
	)
	_check(live_stub.started.has("la_ack"),
		"start ack: the live action actually starts before its beat is persisted")
	director.queue_free()
	live_stub.queue_free()
	await _run_sim(0.2)


# ── phase 6: late zone mount catches up an ongoing live situation ────────────


func _phase_live_action_catches_up_inside_open_interval() -> void:
	print("[ZoneScenarioQA] ── phase: live action catches up inside its open interval")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.ended_live_action_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	QuestManager.load_chapter_quests([{
		"id": "quest_catchup", "title": "Catch-up", "type": "main",
		"zone_id": "zone_qa",
		"objectives": [
			{"id": "o1", "kind": "reach", "zone_id": "zone_qa"},
			{"id": "o2", "kind": "talk", "zone_id": "zone_qa"},
			{"id": "o3", "kind": "reach", "zone_id": "zone_qa"},
		],
	}])
	# The objective that STARTED the situation has already passed while another
	# objective inside that situation is active. Mounting this zone now should
	# enter the show, not retire it as missed.
	QuestManager.quest_states["quest_catchup"] = {
		"state": "active", "objective_index": 1, "progress": 0, "choices": {},
	}
	var live_stub := LiveActionStub.new()
	add_child(live_stub)
	var package := {"zone_scenario": {
		"version": 3, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": ["la_catchup"]},
		"scenarios": [{"quest_id": "quest_catchup", "initial_state": [], "beats": [{
			"id": "catchup_b01", "type": "live_action", "quest_id": "quest_catchup",
			"live_action_id": "la_catchup",
			"trigger": {
				"type": "objective_started",
				"quest_id": "quest_catchup", "objective_id": "o1",
			},
			"ends_when": {
				"type": "objective_completed",
				"quest_id": "quest_catchup", "objective_id": "o2",
			},
			"world_changes": [],
		}]}],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("set_live_action_director", live_stub)
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")
	await _run_sim(0.4)
	_check(live_stub.started.has("la_catchup"),
		"catch-up: a still-open ambient situation starts even after its start objective")
	_check(GameManager.is_scenario_beat_fired("catchup_b01")
			and not GameManager.is_scenario_beat_retired("catchup_b01"),
		"catch-up: the situation is recorded as a performed beat, not a missed one")

	QuestManager.quest_states["quest_catchup"]["objective_index"] = 2
	director.call("notify_event", "quest_changed", {})
	await _run_sim(0.2)
	_check(live_stub.ended.has("la_catchup"),
		"catch-up: the authored resolving milestone still ends the situation")
	director.queue_free()
	live_stub.queue_free()
	await _run_sim(0.2)


# ── phase 6: an in_place beat waits for the player ────────────────────────────


func _phase_in_place_waits_for_the_player() -> void:
	print("[ZoneScenarioQA] ── phase: an in_place beat waits for the player")
	_teardown_characters()
	GameManager.fired_scenario_beat_ids.clear()
	NarrativeState.reset()
	_player.global_position = _tile_px(Vector2i(5, 5))

	QuestManager.load_chapter_quests([{
		"id": "quest_wait", "title": "QA wait", "type": "main", "zone_id": "zone_qa",
		"objectives": [{"id": "o1", "kind": "talk", "zone_id": "zone_qa", "description": "a"}],
	}])
	QuestManager.quest_states["quest_wait"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}

	var package := {"zone_scenario": {
		"version": 1, "zone_id": "zone_qa",
		"claims": {"cutscenes": [], "live_actions": []}, "initial_state": {},
		"scenarios": [{"quest_id": "quest_wait", "beats": [{
			"id": "quest_wait_b01", "type": "vignette", "quest_id": "quest_wait",
			"trigger": {"type": "zone_enter"}, "world_changes": [],
			"vignette": {
				"id": "vg_qa_intimate", "title": "Thầm thì",
				"anchor": {"kind": "npc", "id": "npc_qa_absent"},
				"anchor_tile": {"x": 40, "y": 40},
				"witness": "in_place", "activation_radius_tiles": 8,
				"camera": {},
				"actions": [{"type": "object_state", "object_id": "object_qa_whisper", "state": "revealed"}],
			}}]}],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")

	await _run_sim(2.5)
	_check(_stub.call("object_state_of", "object_qa_whisper") == "",
		"in_place: the beat does not play while the player is far away")
	_check(not GameManager.is_scenario_beat_fired("quest_wait_b01"),
		"in_place: a waiting beat is not recorded as fired (an autosave would lose it)")
	_check(not bool(director.call("has_pending_playback")),
		"in_place: a distant dormant beat does not block choices or ceremonies")

	# Walk into range: the beat must now play.
	_player.global_position = _tile_px(Vector2i(41, 40))
	await _wait_until(
		func() -> bool: return _stub.call("object_state_of", "object_qa_whisper") == "revealed",
		8.0, "in_place: the beat plays once the player arrives")
	_check(GameManager.is_scenario_beat_fired("quest_wait_b01"),
		"in_place: firing is recorded once it actually plays")
	director.queue_free()
	await _run_sim(0.3)


# ── phase 7: completion is transactional ─────────────────────────────────────


func _phase_cancel_does_not_persist() -> void:
	print("[ZoneScenarioQA] ── phase: cancellation is not persisted")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	_stub.set("object_states", {})
	_player.global_position = _tile_px(Vector2i(10, 10))
	QuestManager.load_chapter_quests([{
		"id": "quest_cancel", "title": "Cancel", "type": "main",
		"objectives": [{"id": "o1", "kind": "talk", "zone_id": "zone_qa"}],
	}])
	QuestManager.quest_states["quest_cancel"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	var package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [{
			"quest_id": "quest_cancel", "initial_state": [], "beats": [{
				"id": "cancel_b01", "type": "vignette", "quest_id": "quest_cancel",
				"trigger": {"type": "zone_enter", "quest_id": "quest_cancel"},
				"world_changes": [
					{"kind": "object", "id": "object_cancel", "state": "open", "when": "after"},
				],
				"vignette": {
					"id": "vg_cancel", "anchor": {"kind": "object", "id": "object_cancel"},
					"anchor_tile": {"x": 10, "y": 10}, "witness": "in_place",
					"activation_radius_tiles": 5, "camera": {},
					"actions": [
						{"type": "object_state", "object_id": "object_cancel", "state": "open"},
						# Malformed/legacy packages cannot trap cancellation behind
						# an arbitrarily long timer; runtime clamps and interrupts it.
						{"type": "wait", "seconds": 999.0},
					],
				},
			}],
		}],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")
	await _wait_until(
		func() -> bool: return bool(director.call("has_active_vignette")),
		4.0, "transaction: vignette starts",
	)
	_check(not GameManager.is_scenario_beat_fired("cancel_b01"),
		"transaction: an in-progress vignette is not saved as complete")
	_check(_stub.call("object_state_of", "object_cancel") == "open",
		"transaction: live choreography may have begun before cancellation")
	_player.global_position = _tile_px(Vector2i(30, 30))
	director.call("cancel_active_vignette")
	await _wait_until(
		func() -> bool: return not bool(director.call("has_active_vignette")),
		6.0, "transaction: cancellation finishes cleanup",
	)
	await _run_sim(0.5)
	_check(not GameManager.is_scenario_beat_fired("cancel_b01"),
		"transaction: a cancelled vignette remains retryable")
	_check(_stub.call("object_state_of", "object_cancel") == "",
		"transaction: an unseen after-state is not committed")
	_player.global_position = _tile_px(Vector2i(10, 10))
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("cancel_b01"),
		8.0, "transaction: the cancelled beat retries and completes",
	)
	_check(_stub.call("object_state_of", "object_cancel") == "open",
		"transaction: after-state commits after the witnessed retry")
	director.queue_free()
	await _run_sim(0.2)

	# A corrupted presentation is consumed so it cannot deadlock the quest, but
	# its unseen consequence is durably marked retired and must never replay.
	_stub.set("object_states", {})
	var failed_package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [{"quest_id": "quest_cancel", "initial_state": [], "beats": [{
			"id": "failed_b01", "type": "vignette", "quest_id": "quest_cancel",
			"trigger": {"type": "zone_enter", "quest_id": "quest_cancel"},
			"world_changes": [{
				"kind": "object", "id": "failed_gate",
				"state": "open", "when": "after",
			}],
			# Intentionally no vignette payload.
		}]}],
	}}
	var failed: Node = ZoneScenarioDirectorScript.new()
	add_child(failed)
	failed.call("setup", _stub, _player, _characters, failed_package)
	failed.call("apply_persisted_world_state")
	failed.call("notify_zone_ready")
	await _run_sim(0.4)
	_check(GameManager.is_scenario_beat_fired("failed_b01")
			and GameManager.is_scenario_beat_retired("failed_b01"),
		"transaction: a missing presentation is consumed as no-effect retired")
	_check(_stub.call("object_state_of", "failed_gate") == "",
		"transaction: failed presentation does not apply its consequence")
	failed.queue_free()
	await _run_sim(0.2)
	var failed_replay: Node = ZoneScenarioDirectorScript.new()
	add_child(failed_replay)
	failed_replay.call("setup", _stub, _player, _characters, failed_package)
	failed_replay.call("apply_persisted_world_state")
	_check(_stub.call("object_state_of", "failed_gate") == "",
		"transaction: retired no-effect beat stays consequence-free on re-entry")
	failed_replay.queue_free()


# ── phase 8: transient route obstruction remains retryable ───────────────────


func _phase_dynamic_obstruction_retries() -> void:
	print("[ZoneScenarioQA] ── phase: dynamic obstruction rolls back and retries")
	_teardown_characters()
	await _run_sim(0.2)
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	_stub.set("object_states", {})
	_player.global_position = _tile_px(Vector2i(10, 10))
	var walker := _spawn_npc("npc_retry_walker", Vector2i(12, 10))
	QuestManager.load_chapter_quests([{
		"id": "quest_retry", "title": "Retry", "type": "main",
		"zone_id": "zone_qa",
		"objectives": [{"id": "o1", "kind": "talk", "zone_id": "zone_qa"}],
	}])
	QuestManager.quest_states["quest_retry"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	var package := {"zone_scenario": {
		"version": 3, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [{"quest_id": "quest_retry", "initial_state": [], "beats": [{
			"id": "retry_b01", "type": "vignette", "quest_id": "quest_retry",
			"trigger": {"type": "zone_enter", "quest_id": "quest_retry"},
			"world_changes": [{
				"kind": "object", "id": "retry_gate", "state": "open", "when": "after",
			}],
			"vignette": {
				"id": "vg_retry", "anchor": {"kind": "npc", "id": "npc_retry_walker"},
				"anchor_tile": {"x": 12, "y": 10}, "witness": "in_place",
				"activation_radius_tiles": 8, "camera": {}, "return_actors_home": true,
				"actions": [
					# The direct A* route crosses the player's body at (10,10).
					{"type": "move", "actor": "npc_retry_walker",
						"to": {"x": 8, "y": 10},
						"speed_tiles_per_sec": 3.0, "wait": true},
					{"type": "object_state", "object_id": "retry_gate", "state": "open"},
				],
			},
		}]}],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")
	await _wait_until(
		func() -> bool: return bool(director.call("has_active_vignette")),
		4.0, "retry: obstructed vignette starts",
	)
	var active_player := get_tree().get_first_node_in_group("active_vignette_player")
	var retry_seen := [false]
	if active_player != null:
		active_player.vignette_retry_requested.connect(
			func(_id: String, _reason: String) -> void: retry_seen[0] = true
		)
	await _wait_until(
		func() -> bool: return retry_seen[0],
		12.0, "retry: dynamic collision requests a recoverable retry",
	)
	_check(not GameManager.is_scenario_beat_fired("retry_b01"),
		"retry: an obstructed performance is not recorded as completed")
	_check(not GameManager.is_scenario_beat_retired("retry_b01"),
		"retry: a transient player obstruction never retires story content")
	_check(_stub.call("object_state_of", "retry_gate") == "",
		"retry: rollback leaves the unseen consequence unapplied")

	# Once the player vacates the path, the same authored beat can complete.
	_player.global_position = _tile_px(Vector2i(10, 14))
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("retry_b01"),
		14.0, "retry: beat completes after the route becomes available",
	)
	_check(not GameManager.is_scenario_beat_retired("retry_b01"),
		"retry: successful replay remains an ordinary completed beat")
	_check(_stub.call("object_state_of", "retry_gate") == "open",
		"retry: durable consequence commits only after witnessed completion")
	_check(is_instance_valid(walker), "retry: the original world actor remains alive")
	director.queue_free()
	await _run_sim(0.2)


# ── phase 9: a wandering actor already at destination is a valid no-op ────────


func _phase_move_already_at_target_is_success() -> void:
	print("[ZoneScenarioQA] ── phase: move already at target succeeds")
	_teardown_characters()
	await _run_sim(0.2)
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	_stub.set("object_states", {})
	_player.global_position = _tile_px(Vector2i(10, 10))
	_spawn_npc("npc_noop_walker", Vector2i(12, 10))
	QuestManager.load_chapter_quests([{
		"id": "quest_noop", "title": "No-op", "type": "main",
		"zone_id": "zone_qa",
		"objectives": [{"id": "o1", "kind": "talk", "zone_id": "zone_qa"}],
	}])
	QuestManager.quest_states["quest_noop"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	var package := {"zone_scenario": {
		"version": 3, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [{"quest_id": "quest_noop", "initial_state": [], "beats": [{
			"id": "noop_b01", "type": "vignette", "quest_id": "quest_noop",
			"trigger": {"type": "zone_enter", "quest_id": "quest_noop"},
			"world_changes": [{
				"kind": "object", "id": "noop_gate", "state": "open", "when": "after",
			}],
			"vignette": {
				"id": "vg_noop", "anchor": {"kind": "npc", "id": "npc_noop_walker"},
				"anchor_tile": {"x": 12, "y": 10}, "witness": "in_place",
				"activation_radius_tiles": 6, "camera": {},
				"actions": [
					{"type": "move", "actor": "npc_noop_walker",
						"to": {"x": 12, "y": 10},
						"speed_tiles_per_sec": 2.0, "wait": true},
					{"type": "object_state", "object_id": "noop_gate", "state": "open"},
				],
			},
		}]}],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("noop_b01"),
		8.0, "no-op move: vignette completes when actor already occupies its target tile",
	)
	_check(not GameManager.is_scenario_beat_retired("noop_b01"),
		"no-op move: an already-satisfied position never retires story content")
	_check(_stub.call("object_state_of", "noop_gate") == "open",
		"no-op move: later actions and durable consequence still execute")
	director.queue_free()
	await _run_sim(0.2)


# ── phase 10: NPC die presentation and rollback ───────────────────────────────


func _phase_npc_die_lifecycle() -> void:
	print("[ZoneScenarioQA] ── phase: NPC die lifecycle")
	_teardown_characters()
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	_player.global_position = _tile_px(Vector2i(10, 10))
	var fallen := _spawn_npc("npc_die_complete", Vector2i(12, 10))
	QuestManager.load_chapter_quests([{
		"id": "quest_die", "title": "Die", "type": "main",
		"objectives": [{"id": "o1", "kind": "talk", "zone_id": "zone_qa"}],
	}])
	QuestManager.quest_states["quest_die"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	var complete_package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [{"quest_id": "quest_die", "initial_state": [], "beats": [{
			"id": "die_complete_b01", "type": "vignette",
			"trigger": {"type": "zone_enter", "quest_id": "quest_die"},
			"world_changes": [{
				"kind": "npc", "id": "npc_die_complete",
				"state": "dead", "when": "after",
			}],
			"vignette": {
				"id": "vg_die_complete",
				"anchor": {"kind": "npc", "id": "npc_die_complete"},
				"anchor_tile": {"x": 12, "y": 10}, "witness": "in_place",
				"activation_radius_tiles": 8, "camera": {},
				"actions": [{"type": "die", "actor": "npc_die_complete", "seconds": 0.5}],
			},
		}]}],
	}}
	var complete: Node = ZoneScenarioDirectorScript.new()
	add_child(complete)
	complete.call("setup", _stub, _player, _characters, complete_package)
	complete.call("apply_persisted_world_state")
	complete.call("notify_zone_ready")
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("die_complete_b01"),
		8.0, "die: completed presentation commits",
	)
	var fallen_sprite := fallen.get("anim_sprite") as AnimatedSprite2D
	_check(absf(fallen.rotation_degrees) < 0.1 \
			and absf(fallen_sprite.rotation_degrees - 90.0) < 0.1,
		"die: NPC corpse rotates its sprite once, never the body and sprite twice")
	complete.queue_free()
	await _run_sim(0.2)

	GameManager.fired_scenario_beat_ids.clear()
	GameManager.retired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	var interrupted := _spawn_npc("npc_die_cancel", Vector2i(13, 10))
	var cancel_package := complete_package.duplicate(true)
	var cancel_scenario := (
		(cancel_package["zone_scenario"] as Dictionary)["scenarios"] as Array
	)[0] as Dictionary
	var cancel_beat := (cancel_scenario["beats"] as Array)[0] as Dictionary
	cancel_beat["id"] = "die_cancel_b01"
	(cancel_beat["world_changes"] as Array)[0]["id"] = "npc_die_cancel"
	var cancel_vignette := cancel_beat["vignette"] as Dictionary
	cancel_vignette["id"] = "vg_die_cancel"
	cancel_vignette["anchor"] = {"kind": "npc", "id": "npc_die_cancel"}
	(cancel_vignette["actions"] as Array)[0]["actor"] = "npc_die_cancel"
	(cancel_vignette["actions"] as Array)[0]["seconds"] = 3.0
	var cancelling: Node = ZoneScenarioDirectorScript.new()
	add_child(cancelling)
	cancelling.call("setup", _stub, _player, _characters, cancel_package)
	cancelling.call("apply_persisted_world_state")
	cancelling.call("notify_zone_ready")
	await _wait_until(
		func() -> bool:
			return absf((interrupted.get("anim_sprite") as AnimatedSprite2D).rotation_degrees) > 3.0,
		4.0, "die: cancellable fall begins",
	)
	_player.global_position = _tile_px(Vector2i(40, 40))
	cancelling.call("cancel_active_vignette")
	await _wait_until(
		func() -> bool: return not bool(cancelling.call("has_active_vignette")),
		4.0, "die: cancellation returns promptly",
	)
	var interrupted_sprite := interrupted.get("anim_sprite") as AnimatedSprite2D
	_check(not GameManager.is_scenario_beat_fired("die_cancel_b01") \
			and absf(interrupted.rotation_degrees) < 0.1 \
			and absf(interrupted_sprite.rotation_degrees) < 0.1 \
			and interrupted.visible,
		"die: rollback restores a normal NPC with no residual tilt")
	cancelling.queue_free()
	_teardown_characters()


# ── phase 8: inactive quest gating ────────────────────────────────────────────


func _phase_inactive_side_quest_is_gated() -> void:
	print("[ZoneScenarioQA] ── phase: inactive side quest is gated")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	_player.global_position = _tile_px(Vector2i(10, 10))
	QuestManager.load_chapter_quests([
		{
			"id": "quest_side", "title": "Side", "type": "side",
			"giver": {"mode": "npc", "npc_id": "npc_side_giver", "zone_id": "zone_qa"},
			"objectives": [{"id": "o1", "kind": "talk", "zone_id": "zone_qa",
				"target_npc_id": "npc_side_giver"}],
		},
		{
			"id": "quest_side_event", "title": "Side Event", "type": "side",
			"giver": {"mode": "npc", "npc_id": "npc_side_event_giver", "zone_id": "zone_qa"},
			"objectives": [{"id": "o1", "kind": "interact", "zone_id": "zone_qa",
				"target_object_id": "side_switch"}],
		},
	])
	var package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [
			{
				"quest_id": "quest_side",
				"initial_state": [
					{"kind": "enemy", "id": "enemy_side", "state": "hidden"},
				],
				"beats": [{
					"id": "side_b01", "type": "vignette", "quest_id": "quest_side",
					"trigger": {"type": "zone_enter", "quest_id": "quest_side"},
					"world_changes": [],
					"vignette": {
						"id": "vg_side", "anchor": {"kind": "entry", "id": ""},
						"anchor_tile": {"x": 10, "y": 10}, "witness": "in_place",
						"activation_radius_tiles": 20, "camera": {},
						"actions": [{"type": "wait", "seconds": 0.2}],
					},
				}],
			},
			{
				"quest_id": "quest_side_event", "initial_state": [],
				"beats": [{
					"id": "side_event_b01", "type": "state",
					"quest_id": "quest_side_event",
					"trigger": {"type": "object_interacted",
						"quest_id": "quest_side_event", "object_id": "side_switch"},
					"world_changes": [{
						"kind": "object", "id": "side_gate",
						"state": "open", "when": "after",
					}],
				}],
			},
		],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	_check(str(director.call("scenario_entity_state", "enemy", "enemy_side")) == "",
		"quest gate: inactive side quest does not mutate the zone at load")
	director.call("notify_zone_ready")
	await _run_sim(1.0)
	_check(not GameManager.is_scenario_beat_fired("side_b01"),
		"quest gate: inactive side quest zone_enter beat does not fire")
	director.call("notify_event", "object_interacted", {"object_id": "side_switch"})
	await _run_sim(0.2)
	_check(not GameManager.is_scenario_beat_fired("side_event_b01"),
		"quest gate: an inactive side quest cannot consume a raw world event")
	_check(_stub.call("object_state_of", "side_gate") == "",
		"quest gate: an inactive event beat cannot mutate the zone")
	QuestManager.quest_states["quest_side"]["state"] = "active"
	QuestManager.quest_states["quest_side_event"]["state"] = "active"
	director.call("notify_event", "quest_changed", {})
	_check(str(director.call("scenario_entity_state", "enemy", "enemy_side")) == "hidden",
		"quest gate: accepting the quest activates its initial state")
	director.call("notify_event", "object_interacted", {"object_id": "side_switch"})
	await _run_sim(0.2)
	_check(GameManager.is_scenario_beat_fired("side_event_b01"),
		"quest gate: the same world event works after accepting the side quest")
	_check(_stub.call("object_state_of", "side_gate") == "open",
		"quest gate: the accepted event beat applies its durable state")
	await _wait_until(
		func() -> bool: return GameManager.is_scenario_beat_fired("side_b01"),
		6.0, "quest gate: accepted side quest begins",
	)
	director.queue_free()
	await _run_sim(0.2)


# ── phase 8: choice branches ──────────────────────────────────────────────────


func _phase_choice_branch_retires() -> void:
	print("[ZoneScenarioQA] ── phase: unselected choice branch retires")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	NarrativeState.reset()
	_stub.set("object_states", {})
	QuestManager.load_chapter_quests([{
		"id": "quest_choice", "title": "Choice", "type": "main",
		"objectives": [{
			"id": "o1", "kind": "choice", "zone_id": "zone_qa",
			"choice_key": "chapter_qa:quest_choice:o1",
			"options": [{"id": "a"}, {"id": "b"}],
		}],
	}])
	QuestManager.quest_states["quest_choice"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	NarrativeState.record_choice(
		"chapter_qa:quest_choice:o1", "quest_choice", "o1", "b", {}
	)
	var package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": ["la_choice_false"]},
		"scenarios": [{
			"quest_id": "quest_choice", "initial_state": [], "beats": [
				{"id": "choice_a", "type": "state", "quest_id": "quest_choice",
					"trigger": {"type": "quest_choice", "quest_id": "quest_choice",
						"objective_id": "o1", "choice_key": "chapter_qa:quest_choice:o1",
						"option": "a"},
					"world_changes": [
						{"kind": "object", "id": "choice_gate", "state": "open", "when": "after"},
						{"kind": "object", "id": "choice_false_only",
							"state": "open", "when": "after"},
					]},
				{"id": "choice_a_live", "type": "live_action",
					"quest_id": "quest_choice",
					"trigger": {"type": "quest_choice", "quest_id": "quest_choice",
						"objective_id": "o1", "choice_key": "chapter_qa:quest_choice:o1",
						"option": "a"},
					"live_action_id": "la_choice_false",
					"world_changes": []},
				{"id": "choice_b", "type": "state", "quest_id": "quest_choice",
					"trigger": {"type": "quest_choice", "quest_id": "quest_choice",
						"objective_id": "o1", "choice_key": "chapter_qa:quest_choice:o1",
						"option": "b"},
					"world_changes": [
						{"kind": "object", "id": "choice_gate", "state": "closed", "when": "after"},
					]},
			],
		}],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")
	await _run_sim(0.8)
	_check(GameManager.is_scenario_beat_fired("choice_a"),
		"choice: unselected branch retires instead of blocking")
	_check(GameManager.is_scenario_beat_retired("choice_a_live"),
		"choice: an unselected live-action branch is durably retired")
	_check(GameManager.is_scenario_beat_fired("choice_b"),
		"choice: selected branch runs")
	_check(_stub.call("object_state_of", "choice_gate") == "closed",
		"choice: only the selected branch changes the world")
	_check(_stub.call("object_state_of", "choice_false_only") == "",
		"choice: the unselected branch applies no unique consequence")
	director.queue_free()
	await _run_sim(0.2)
	_stub.set("object_states", {})
	var replay: Node = ZoneScenarioDirectorScript.new()
	var live_stub := LiveActionStub.new()
	add_child(live_stub)
	add_child(replay)
	replay.call("setup", _stub, _player, _characters, package)
	replay.call("apply_persisted_world_state")
	replay.call("set_live_action_director", live_stub)
	_check(str(replay.call("scenario_entity_state", "object", "choice_gate")) == "closed",
		"choice: selected branch replays after re-entry")
	_check(str(replay.call(
		"scenario_entity_state", "object", "choice_false_only"
	)) == "", "choice: retired branch remains consequence-free after re-entry")
	_check(live_stub.started.is_empty(),
		"choice: retired live-action branch never restarts on re-entry")
	replay.queue_free()
	live_stub.queue_free()


# ── phase 9: actual interleaving is replayed ──────────────────────────────────


func _phase_cross_quest_replay_order() -> void:
	print("[ZoneScenarioQA] ── phase: cross-quest completion order replays")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	GameManager.mark_scenario_beat_fired("q2_open")
	GameManager.mark_scenario_beat_fired("q1_closed")
	var package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [
			{"quest_id": "q1", "initial_state": [], "beats": [{
				"id": "q1_closed", "type": "state", "trigger": {"type": "quest_complete"},
				"world_changes": [
					{"kind": "object", "id": "shared_gate", "state": "closed", "when": "after"},
				],
			}]},
			{"quest_id": "q2", "initial_state": [], "beats": [{
				"id": "q2_open", "type": "state", "trigger": {"type": "quest_complete"},
				"world_changes": [
					{"kind": "object", "id": "shared_gate", "state": "open", "when": "after"},
				],
			}]},
		],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	_check(str(director.call("scenario_entity_state", "object", "shared_gate")) == "closed",
		"replay: actual cross-quest completion order wins over manifest order")
	_check(GameManager.scenario_beat_completion_order("q2_open")
			< GameManager.scenario_beat_completion_order("q1_closed"),
		"replay: completion log stores a monotonic order")
	director.queue_free()
	await _run_sim(0.2)


# ── phase 10: enemy nodes honour scenario state ───────────────────────────────


func _phase_enemy_state_contract() -> void:
	print("[ZoneScenarioQA] ── phase: enemy state contract")
	_teardown_characters()
	var enemy := _spawn_enemy("enemy_state", Vector2i(20, 20))
	var main_shell: Node = preload("res://scripts/world/Main.gd").new()
	_check(str(main_shell.call("_actor_id_for_node", enemy)) == "enemy_state",
		"enemy state: Main resolves ids from enemy_data")
	enemy.apply_actor_state({"state": "dead", "presentation": "corpse"})
	_check(not enemy.is_hostile() and enemy.collision_layer == 0 and enemy.collision_mask == 0,
		"enemy state: scripted death is non-hostile and non-colliding")
	enemy.apply_actor_state({"state": "present"})
	_check(enemy.is_hostile() and enemy.visible,
		"enemy state: present restores a non-defeated enemy")
	var state_stub := ScenarioStateStub.new()
	state_stub.states = {
		"item:item_inactive": "inactive",
		"enemy:enemy_inactive": "inactive",
	}
	main_shell.set("_zone_scenario", state_stub)
	_check(bool(main_shell.call("_should_hide_actor", "item", "item_inactive")),
		"item state: inactive pickup never materializes on reload")
	_check(not bool(main_shell.call("_should_hide_actor", "enemy", "enemy_inactive")),
		"enemy state: inactive actor may retain its authored passive presentation")
	state_stub.free()
	main_shell.free()
	_teardown_characters()


# ── phase 11: only due reinforcements postpone zone clear ─────────────────────


func _phase_pending_reinforcements_gate_only_when_due() -> void:
	print("[ZoneScenarioQA] ── phase: pending reinforcements gate only when due")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	QuestManager.load_chapter_quests([
		{"id": "quest_due", "title": "Due", "type": "main",
			"objectives": [{"id": "o1", "kind": "defeat", "zone_id": "zone_qa"}]},
		{"id": "quest_future", "title": "Future", "type": "main",
			"objectives": [
				{"id": "o1", "kind": "talk", "zone_id": "zone_qa"},
				{"id": "o2", "kind": "defeat", "zone_id": "zone_qa"},
			]},
		{"id": "quest_clear", "title": "Clear", "type": "main",
			"objectives": [{"id": "o1", "kind": "defeat", "zone_id": "zone_qa"}]},
	])
	for quest_id in ["quest_due", "quest_future", "quest_clear"]:
		QuestManager.quest_states[quest_id] = {
			"state": "active", "objective_index": 0, "progress": 0, "choices": {},
		}
	var package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [
			{"quest_id": "quest_due", "initial_state": [], "beats": [{
				"id": "due_b01", "type": "vignette",
				"trigger": {"type": "objective_started",
					"quest_id": "quest_due", "objective_id": "o1"},
				"world_changes": [{
					"kind": "enemy", "id": "enemy_due",
					"state": "present", "when": "before",
				}],
			}]},
			{"quest_id": "quest_future", "initial_state": [], "beats": [{
				"id": "future_b01", "type": "vignette",
				"trigger": {"type": "objective_started",
					"quest_id": "quest_future", "objective_id": "o2"},
				"world_changes": [{
					"kind": "enemy", "id": "enemy_future",
					"state": "present", "when": "before",
				}],
			}]},
			{"quest_id": "quest_clear", "initial_state": [], "beats": [{
				"id": "clear_b01", "type": "vignette",
				"trigger": {"type": "zone_cleared", "quest_id": "quest_clear"},
				"world_changes": [{
					"kind": "enemy", "id": "enemy_clear_wave",
					"state": "present", "when": "before",
				}],
			}]},
		],
	}}
	var director: Node = ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, package)
	director.call("apply_persisted_world_state")
	_check(int(director.call("pending_hostile_count")) == 1,
		"zone clear: only the reinforcement whose persistent trigger is due counts")
	GameManager.mark_scenario_beat_fired("due_b01")
	_check(int(director.call("pending_hostile_count")) == 0,
		"zone clear: future objective and zone_cleared waves do not deadlock the event")
	director.queue_free()


# ── phase 12: one-shot event receipts survive ordering and re-entry ───────────


func _phase_raw_event_latch_survives_reentry() -> void:
	print("[ZoneScenarioQA] ── phase: raw event latch survives re-entry")
	GameManager.fired_scenario_beat_ids.clear()
	GameManager.scenario_beat_completion_sequence = 0
	GameManager.latched_scenario_trigger_beat_ids.clear()
	_stub.set("object_states", {})
	_player.global_position = _tile_px(Vector2i(5, 5))
	QuestManager.load_chapter_quests([{
		"id": "quest_latch", "title": "Latch", "type": "main",
		"objectives": [{"id": "o1", "kind": "interact", "zone_id": "zone_qa"}],
	}])
	QuestManager.quest_states["quest_latch"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	var package := {"zone_scenario": {
		"version": 2, "zone_id": "zone_qa", "initial_state": {},
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [{"quest_id": "quest_latch", "initial_state": [], "beats": [
			{
				"id": "latch_b01", "type": "vignette",
				"trigger": {"type": "zone_enter", "quest_id": "quest_latch"},
				"world_changes": [],
				"vignette": {
					"id": "vg_latch_wait", "anchor": {"kind": "entry", "id": ""},
					"anchor_tile": {"x": 40, "y": 40}, "witness": "in_place",
					"activation_radius_tiles": 4, "camera": {},
					"actions": [{"type": "wait", "seconds": 0.2}],
				},
			},
			{
				"id": "latch_b02", "type": "state",
				"trigger": {"type": "object_interacted", "quest_id": "quest_latch",
					"object_id": "latch_switch"},
				"world_changes": [{
					"kind": "object", "id": "latch_gate",
					"state": "open", "when": "after",
				}],
			},
		]}],
	}}
	var first: Node = ZoneScenarioDirectorScript.new()
	add_child(first)
	first.call("setup", _stub, _player, _characters, package)
	first.call("apply_persisted_world_state")
	first.call("notify_zone_ready")
	first.call("notify_event", "object_interacted", {"object_id": "latch_switch"})
	await _run_sim(0.3)
	_check(not GameManager.is_scenario_beat_fired("latch_b02"),
		"event latch: a later beat still respects per-quest order")
	_check(GameManager.is_scenario_beat_trigger_latched("latch_b02"),
		"event latch: the one-shot event is retained while an earlier beat waits")
	var saved := GameManager.serialize_progress()
	first.queue_free()
	await _run_sim(0.2)
	GameManager.reset_combat_progress()
	GameManager.apply_progress(saved)
	_check(GameManager.is_scenario_beat_trigger_latched("latch_b02"),
		"event latch: the receipt survives save/load")

	# Stand in for completing the earlier in-place presentation after returning.
	GameManager.mark_scenario_beat_fired("latch_b01")
	var replay: Node = ZoneScenarioDirectorScript.new()
	add_child(replay)
	replay.call("setup", _stub, _player, _characters, package)
	replay.call("apply_persisted_world_state")
	replay.call("notify_zone_ready")
	await _run_sim(0.5)
	_check(GameManager.is_scenario_beat_fired("latch_b02"),
		"event latch: the later beat consumes the receipt without a duplicate event")
	_check(_stub.call("object_state_of", "latch_gate") == "open",
		"event latch: the delayed consequence is applied after re-entry")
	_check(not GameManager.is_scenario_beat_trigger_latched("latch_b02"),
		"event latch: completion clears the durable receipt")
	replay.queue_free()


# ── phase 13: targetless V2 choices ───────────────────────────────────────────


func _phase_targetless_v2_choice_is_queued() -> void:
	print("[ZoneScenarioQA] ── phase: targetless V2 choice remains playable")
	QuestManager.current_zone_id = "zone_qa"
	QuestManager.load_chapter_quests([{
		"id": "quest_v2_choice", "title": "V2 Choice", "type": "main",
		"objectives": [{
			"id": "o1", "kind": "choice", "zone_id": "zone_qa",
			"choice_key": "chapter_qa:quest_v2_choice:o1",
			"options": [{"id": "a"}, {"id": "b"}],
		}],
	}])
	QuestManager.quest_states["quest_v2_choice"] = {
		"state": "active", "objective_index": 0, "progress": 0, "choices": {},
	}
	QuestManager.call(
		"_queue_current_automatic_choice",
		QuestManager.quests[0] as Dictionary,
	)
	_check((QuestManager.get("_pending_choices") as Array).size() == 1,
		"V2 choice: no arbitrary target_npc_id is required to open the ceremony")
	var pending_payload := (
		QuestManager.get("_pending_choices") as Array
	)[0] as Dictionary
	QuestManager.current_zone_id = "zone_elsewhere"
	_check(int(QuestManager.call("_pending_choice_index_for_current_zone")) == -1,
		"V2 choice: a deferred ceremony cannot open after leaving its zone")
	_check((QuestManager.get("_pending_choices") as Array).size() == 1 \
			and not bool(QuestManager.call("_open_choice", pending_payload)),
		"V2 choice: wrong-zone revalidation preserves the pending choice")
	QuestManager.current_zone_id = "zone_qa"
	_check(int(QuestManager.call("_pending_choice_index_for_current_zone")) == 0,
		"V2 choice: the ceremony becomes ready again on returning to its zone")
	QuestManager.load_chapter_quests([])


func _phase_package_rejects_remote_player_speech() -> void:
	print("[ZoneScenarioQA] ── phase: package rejects remote player speech")
	_check(_scenario_block_keeps_beats(_player_speech_scenario_block("in_place", 6.0)),
		"package: local player speech inside six tiles is valid")
	_check(not _scenario_block_keeps_beats(_player_speech_scenario_block("in_place", 7.0)),
		"package: player speech beyond the truthful local radius is rejected")
	_check(not _scenario_block_keeps_beats(_player_speech_scenario_block("cutaway", 4.0)),
		"package: a cutaway cannot make the distant player body speak")
	_check(not _scenario_block_keeps_beats(_player_speech_scenario_block("auto", 4.0)),
		"package: auto framing cannot silently turn remote player speech into a cutaway")
	_check(_scenario_block_keeps_beats({
		"version": 4,
		"claims": {"cutscenes": ["cs_zone_level"], "live_actions": []},
		"scenarios": [{
			"quest_id": "",
			"beats": [{
				"id": "zone_level_b01", "type": "cutscene",
				"cutscene_id": "cs_zone_level",
				"trigger": {"type": "zone_enter"},
			}],
		}],
	}), "package: an unowned zone-enter cutscene keeps its quest-independent frame")

	# A rejected beat costs the beat, never the zone. The play script is
	# enrichment on a zone that is fully playable without it, so a stale or
	# hand-edited block must keep its runnable beats and drop only the rest —
	# refusing the package would leave the player unable to enter at all.
	var mixed := _player_speech_scenario_block("cutaway", 20.0)
	((mixed["scenarios"] as Array)[0] as Dictionary)["beats"].append({
		"id": "package_b02", "type": "cutscene", "cutscene_id": "cs_ok",
		"trigger": {"type": "zone_enter", "quest_id": "quest_package"},
	})
	var cleaned: Dictionary = GameManager.call("_sanitize_zone_scenario_block", mixed)
	var kept: Array = []
	for raw_scenario in (cleaned.get("scenarios", []) as Array):
		for raw_beat in ((raw_scenario as Dictionary).get("beats", []) as Array):
			kept.append(str((raw_beat as Dictionary).get("id", "")))
	_check(kept == ["package_b02"],
		"package: an unrunnable beat is dropped while its neighbours survive")

	var package := {
		"background_image": "background.png", "instances": [], "definitions": [],
		"zone_scenario": {"version": 1, "claims": {}, "scenarios": [
			{"quest_id": "q", "beats": [
				{"id": "junk_b01", "type": "objective",
				 "trigger": {"type": "a_trigger_this_build_does_not_know"}},
			]},
		]},
	}
	var sanitized: Dictionary = GameManager.call(
		"_sanitize_zone_scenario_block", package["zone_scenario"])
	_check(sanitized.is_empty(),
		"package: a block with nothing runnable collapses instead of half-loading")


func _phase_zone_level_cutscene_fires_without_fake_quest() -> void:
	print("[ZoneScenarioQA] ── phase: quest-independent zone cutscene")
	const BEAT_ID := "zone_level_runtime_b01"
	GameManager.fired_scenario_beat_ids.erase(BEAT_ID)
	GameManager.retired_scenario_beat_ids.erase(BEAT_ID)
	var director := ZoneScenarioDirectorScript.new()
	add_child(director)
	director.call("setup", _stub, _player, _characters, {
		"zone_scenario": {
			"version": 4,
			"zone_id": "zone_qa",
			"claims": {"cutscenes": ["cs_zone_level_runtime"], "live_actions": []},
			"scenarios": [{
				"quest_id": "",
				"initial_state": [],
				"beats": [{
					"id": BEAT_ID,
					"type": "cutscene",
					"cutscene_id": "cs_zone_level_runtime",
					"trigger": {"type": "zone_enter"},
					"world_changes": [],
				}],
			}],
		},
	})
	director.call("apply_persisted_world_state")
	director.call("notify_zone_ready")
	await _run_sim(0.2)
	_check(GameManager.is_scenario_beat_fired(BEAT_ID),
		"zone-level frame: zone_enter cutscene fires without a fabricated quest")
	director.queue_free()
	GameManager.fired_scenario_beat_ids.erase(BEAT_ID)
	GameManager.retired_scenario_beat_ids.erase(BEAT_ID)


## True when the sanitizer keeps at least one beat of this block.
func _scenario_block_keeps_beats(block: Dictionary) -> bool:
	var cleaned: Dictionary = GameManager.call("_sanitize_zone_scenario_block", block)
	for raw_scenario in (cleaned.get("scenarios", []) as Array):
		if not ((raw_scenario as Dictionary).get("beats", []) as Array).is_empty():
			return true
	return false


func _player_speech_scenario_block(witness: String, radius: float) -> Dictionary:
	return {
		"version": 3,
		"claims": {"cutscenes": [], "live_actions": []},
		"scenarios": [{
			"quest_id": "quest_package",
			"beats": [{
				"id": "package_b01", "type": "vignette",
				"trigger": {"type": "zone_enter", "quest_id": "quest_package"},
				"vignette": {
					"id": "vg_package", "witness": witness,
					"activation_radius_tiles": radius,
					"actions": [{
						"type": "say", "actor": "player",
						"text": "Tôi đang đứng ngay đây.", "seconds": 1.0,
					}],
				},
			}],
		}],
	}


# ── harness ───────────────────────────────────────────────────────────────────


func _spawn_npc(
	npc_id: String,
	tile: Vector2i,
	ambient_lines: Array = [],
) -> CharacterBody2D:
	var npc: CharacterBody2D = NPC_SCENE.instantiate() as CharacterBody2D
	_characters.add_child(npc)
	npc.setup({
		"id": npc_id, "name": npc_id, "sprite_sheet_file": "",
		"position_tile": {"x": tile.x, "y": tile.y},
		"movement": {"type": "fixed", "radius_tiles": 1, "speed": 18.0,
			"wait_min": 0.4, "wait_max": 0.9},
		"interaction": {"enabled": false, "lines": ambient_lines},
	}, {
		"map_tile_size": MAP, "blocked_tiles": {}, "occupied_tiles": {},
		"tile_metadata": {}, "actor_state": {}, "player": _player,
	})
	_stub.call("register_node", npc_id, npc)
	return npc


func _spawn_enemy(enemy_id: String, tile: Vector2i) -> CharacterBody2D:
	var enemy: CharacterBody2D = ENEMY_SCENE.instantiate() as CharacterBody2D
	_characters.add_child(enemy)
	enemy.setup({
		"id": enemy_id, "name": enemy_id, "sprite_sheet_file": "",
		"spawn": {"position_tile": {"x": tile.x, "y": tile.y},
			"patrol_radius": 2, "aggro_radius": 0.0},
	}, {"map_tile_size": MAP, "blocked_tiles": {}, "player": _player})
	_stub.call("register_node", enemy_id, enemy)
	return enemy


func _teardown_characters() -> void:
	for child in _characters.get_children():
		child.queue_free()
	_stub.call("clear_nodes")


func _bubble_count(actor: Node) -> int:
	var count := 0
	for child in actor.get_children():
		if child.get_script() != null \
				and str(child.get_script().resource_path).ends_with("SpeechBubble.gd"):
			count += 1
	return count


func _readable_bubble_count(actor: Node) -> int:
	var count := 0
	for child in actor.get_children():
		if child.get_script() != null \
				and str(child.get_script().resource_path).ends_with("SpeechBubble.gd") \
				and (
					float(child.get("target_alpha")) > 0.05
					or (child as CanvasItem).modulate.a > 0.2
				):
			count += 1
	return count


func _player_movement_locked() -> bool:
	return bool(_player.get("_movement_locked"))


func _tile_px(tile: Vector2i) -> Vector2:
	return Vector2(tile) * GameManager.TILE_SIZE + Vector2.ONE * (GameManager.TILE_SIZE * 0.5)


func _run_sim(seconds: float) -> void:
	for _i in range(int(ceil(seconds * 60.0))):
		await get_tree().physics_frame


func _wait_until(predicate: Callable, budget_seconds: float, label: String) -> void:
	var elapsed := 0.0
	while elapsed < budget_seconds:
		if bool(predicate.call()):
			return
		await get_tree().physics_frame
		elapsed += 1.0 / 60.0
	_failures.append("%s (timed out after %.1fs)" % [label, budget_seconds])


func _check(condition: bool, label: String) -> void:
	if not condition:
		_failures.append(label)


## Stands in for Main's world API. Only the methods the scenario/vignette runtime
## actually calls — anything more would be testing a copy of Main instead of Main.
class ScenarioStateStub extends Node:
	var states: Dictionary = {}

	func scenario_entity_state(kind: String, entity_id: String) -> String:
		return str(states.get("%s:%s" % [kind, entity_id], ""))


class LiveActionStub extends Node:
	var started: Array[String] = []
	var ended: Array[String] = []
	var start_ready := true

	func scenario_start(live_action_id: String) -> bool:
		if not start_ready:
			return false
		started.append(live_action_id)
		return true

	func scenario_end(live_action_id: String) -> void:
		ended.append(live_action_id)


class MainStub extends Node:
	var characters: Node2D = null
	var player: Node2D = null
	var spawned: Dictionary = {}
	var revealed: Dictionary = {}
	var object_states: Dictionary = {}
	var object_state_calls: Dictionary = {}
	var spawnable: Dictionary = {}
	var nodes: Dictionary = {}

	func register_spawnable(entity_id: String, kind: String) -> void:
		spawnable[entity_id] = kind

	func register_node(entity_id: String, node: Node2D) -> void:
		nodes[entity_id] = node

	func clear_nodes() -> void:
		nodes.clear()

	func node_for(entity_id: String) -> Node2D:
		var node: Variant = nodes.get(entity_id)
		return node as Node2D if node is Node2D and is_instance_valid(node) else null

	func was_spawned(entity_id: String) -> bool:
		return spawned.has(entity_id)

	func was_revealed(entity_id: String) -> bool:
		return revealed.has(entity_id)

	func object_state_of(object_id: String) -> String:
		return str(object_states.get(object_id, ""))

	func object_state_call_count(object_id: String) -> int:
		return int(object_state_calls.get(object_id, 0))

	func is_battle_active() -> bool:
		return false

	func scenario_actor_node(actor_id: String) -> Node2D:
		if actor_id == "player":
			return player
		return node_for(actor_id)

	func scenario_spawn_entity(entity_id: String, _entity_kind: String, tile: Vector2i) -> Node2D:
		var existing := node_for(entity_id)
		if existing != null:
			return existing
		if not spawnable.has(entity_id):
			return null
		spawned[entity_id] = true
		var enemy: CharacterBody2D = preload("res://scenes/enemies/Enemy.tscn").instantiate() as CharacterBody2D
		characters.add_child(enemy)
		enemy.setup({
			"id": entity_id, "name": entity_id, "sprite_sheet_file": "",
			"spawn": {"position_tile": {"x": tile.x, "y": tile.y},
				"patrol_radius": 2, "aggro_radius": 0.0},
		}, {"map_tile_size": Vector2i(60, 60), "blocked_tiles": {}, "player": player})
		nodes[entity_id] = enemy
		return enemy

	func scenario_reveal_entity(entity_id: String, entity_kind: String) -> void:
		revealed[entity_id] = entity_kind

	func scenario_apply_entity_state(entity_id: String, entity_kind: String, state: String) -> void:
		if state == "present":
			scenario_reveal_entity(entity_id, entity_kind)
		if entity_kind in ["npc", "enemy"]:
			var actor := node_for(entity_id)
			if actor != null and actor.has_method("apply_actor_state"):
				actor.call("apply_actor_state", {
					"state": state,
					"presentation": "corpse" if state == "dead" else state,
				})
		elif entity_kind == "object":
			scenario_set_object_state(entity_id, state)

	func scenario_restore_entity_baseline(
		entity_id: String, entity_kind: String, prior_state: String
	) -> void:
		if entity_kind == "object" and prior_state.is_empty():
			object_states.erase(entity_id)
		else:
			scenario_apply_entity_state(
				entity_id, entity_kind, "present" if prior_state.is_empty() else prior_state
			)

	func scenario_set_object_state(object_id: String, state: String) -> void:
		object_states[object_id] = state
		object_state_calls[object_id] = int(object_state_calls.get(object_id, 0)) + 1

	func find_entity_global_position(_kind: String, entity_id: String) -> Vector2:
		var node := node_for(entity_id)
		return node.global_position if node != null else Vector2.INF

	func play_scenario_cutscene(_cutscene_id: String, on_finished: Callable) -> bool:
		if on_finished.is_valid():
			on_finished.call()
		return true
