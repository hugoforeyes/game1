extends Node2D
class_name VignettePlayer
## Runtime for the game's THIRD cinematic language: the vignette (hoạt cảnh).
##
## Where it sits between the two languages that already existed:
##
##   CutscenePlayer  — the world stops. Letterbox, dialogue box, Enter to advance,
##                     actors teleported to authored start tiles. For turning points.
##   VignettePlayer  — THIS. A short scripted beat performed in REAL TIME by the
##                     world's own bodies, exactly where they are standing. Speech
##                     appears in bubbles over their heads and times itself out; the
##                     player never presses a key and never loses control of their
##                     character. 4-15 seconds. For the gate that grinds open, the
##                     ambush that pours in, the witness who gasps one line and runs.
##   LiveActionDirector — an ongoing SITUATION with no script and no ending, looping
##                     until something resolves it.
##
## Actors are driven through the same `State.LIVE_ACTION` primitives the live-action
## director uses (begin_live_action / live_action_move_to / live_action_face_toward /
## end_live_action / return_home_to), so a vignette needs no new controller state and
## an actor caught mid-vignette by a real cutscene degrades the same way.
##
## BEING SEEN. A vignette can fire anywhere on the map, including well off screen —
## a secret door opening across the valley is the motivating case. `witness` decides
## how the player gets to watch:
##   in_place — the beat waits until the player is within `activation_radius_tiles`,
##              then plays with the camera never leaving them.
##   cutaway  — a camera travels to the anchor, the beat plays there, the camera
##              comes back. Movement is held for the trip (there is nothing to act on
##              while looking elsewhere) but nothing else pauses: no letterbox, no
##              dialogue box, no keypress, and the world keeps simulating.
##   auto     — the default, resolved at THIS firing: on screen → in_place,
##              off screen → cutaway. Authoring a fixed mode is for framing choices.

signal vignette_finished(vignette_id: String)
signal vignette_cancelled(vignette_id: String)
signal vignette_failed(vignette_id: String, reason: String)
## A valid performance was interrupted by transient world geometry (most often
## the player or another body standing in a route). Unlike `vignette_failed`,
## this must roll back and remain playable rather than retiring story content.
signal vignette_retry_requested(vignette_id: String, reason: String)

const SpeechBubbleScript := preload("res://scripts/npc/SpeechBubble.gd")

const DEFAULT_SPEED := 2.2              # tiles/sec
const ARRIVE_DISTANCE := 10.0           # px; also floored by one full frame step
const MOVE_TIMEOUT := 6.0               # a blocked walk must never hang the beat
const MAX_MOVE_TIMEOUT := 22.0
const SPAWN_FADE_SECONDS := 0.45
const DESPAWN_FADE_SECONDS := 0.5
const BUBBLE_OFFSET_Y := -48.0
const BUBBLE_SCALE := Vector2(2, 2)     # bubble art authored for 36px characters
const ON_SCREEN_MARGIN_TILES := 2.0     # how far inside the viewport counts as "seen"
const WATCHDOG_SECONDS := 26.0          # hard ceiling; a vignette is never long

var _config: Dictionary = {}
var _main: Node = null
var _player: Node2D = null
var _running := false
var _cancelled := false
var _failure_reason := ""
var _retry_reason := ""
var _cutaway_camera: Camera2D = null
var _player_camera: Camera2D = null
var _controlled: Dictionary = {}        # actor_id -> {"node": Node2D, "home": Vector2}
# Untyped on purpose: asynchronous cleanup can briefly retain an already-freed
# Object reference, which a typed Array rejects even for a safe erase/check.
var _bubbles: Array = []
var _emotes: Array = []
var _active_tweens: Array = []
var _suppressed_ambient_speech: Dictionary = {}  # actor_id -> Node
var _elapsed := 0.0
var _interaction_locked := false


## `characters_root` is accepted for symmetry with CutscenePlayer/LiveActionDirector
## but deliberately unused: every spawn goes through Main, which owns the parenting.
func play(config: Dictionary, main: Node, player: Node2D, _characters_root: Node2D) -> void:
	_config = config
	_main = main
	_player = player
	add_to_group("active_vignette_player")
	# Keep movement/game simulation live, but no prompt or modal may interrupt a
	# timed authored presentation and let its dialogue/action finish unseen.
	_set_world_interactions_locked(true)
	_run()


func is_running() -> bool:
	return _running


## Called when something with more authority takes the stage (a real cutscene, a
## battle, a zone change). The beat stops where it is; everyone still gets released.
func cancel() -> void:
	if not _running:
		return
	_cancelled = true
	_kill_active_tweens()


func _exit_tree() -> void:
	# Scene changes can free the player mid-cutaway; never leak either input lock
	# into the next zone.
	_kill_active_tweens()
	_clear_transient_visuals()
	_restore_ambient_speech()
	_set_player_movement_locked(false)
	_set_world_interactions_locked(false)


func _physics_process(delta: float) -> void:
	if _running:
		_elapsed += delta
		if _elapsed > WATCHDOG_SECONDS:
			_cancelled = true


# ── the run ───────────────────────────────────────────────────────────────────


func _run() -> void:
	_running = true
	var mode := _resolve_witness_mode()
	if mode == "cutaway":
		await _begin_cutaway()
	for raw in (_config.get("actions", []) as Array):
		if _cancelled or not _failure_reason.is_empty() or not _retry_reason.is_empty():
			break
		if raw is Dictionary:
			await _perform(raw as Dictionary)
	await _finish(mode, not _cancelled and _failure_reason.is_empty())


## `auto` is answered here, not by the author: only the live camera knows whether
## this particular firing is already on screen.
func _resolve_witness_mode() -> String:
	var declared := str(_config.get("witness", "auto"))
	if declared == "in_place" or declared == "cutaway":
		return declared
	return "in_place" if _anchor_on_screen() else "cutaway"


func _anchor_on_screen() -> bool:
	if _player == null or not is_instance_valid(_player):
		return true
	var camera: Camera2D = _player.get("camera") as Camera2D
	if camera == null:
		return true
	var half: Vector2 = (get_viewport().get_visible_rect().size * 0.5) / maxf(camera.zoom.x, 0.01)
	var margin := ON_SCREEN_MARGIN_TILES * float(GameManager.TILE_SIZE)
	var delta: Vector2 = (_anchor_position() - camera.get_screen_center_position()).abs()
	return delta.x <= maxf(half.x - margin, 0.0) and delta.y <= maxf(half.y - margin, 0.0)


func _anchor_position() -> Vector2:
	# Prefer the anchor ENTITY's live position — an NPC who has wandered a few tiles
	# since packaging is still the thing this beat is about. The authored tile is
	# the fallback (and the only answer for an anchor that is not on the map yet).
	var anchor: Dictionary = _config.get("anchor", {}) as Dictionary
	var anchor_id := str(anchor.get("id", ""))
	if not anchor_id.is_empty() and _main != null and _main.has_method("find_entity_global_position"):
		var kind := str(anchor.get("kind", "npc"))
		var found: Vector2 = _main.call("find_entity_global_position", kind, anchor_id)
		if found != Vector2.INF:
			return found
	return _tile_center(_read_tile(_config.get("anchor_tile", {}) as Dictionary))


# ── camera cutaway ────────────────────────────────────────────────────────────


func _begin_cutaway() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var camera_settings: Dictionary = _config.get("camera", {}) as Dictionary
	_player_camera = _player.get("camera") as Camera2D
	_cutaway_camera = Camera2D.new()
	_cutaway_camera.position_smoothing_enabled = false
	if _player_camera != null:
		_cutaway_camera.global_position = _player_camera.get_screen_center_position()
		_cutaway_camera.limit_left = _player_camera.limit_left
		_cutaway_camera.limit_top = _player_camera.limit_top
		_cutaway_camera.limit_right = _player_camera.limit_right
		_cutaway_camera.limit_bottom = _player_camera.limit_bottom
		_cutaway_camera.zoom = _player_camera.zoom
	else:
		_cutaway_camera.global_position = _player.global_position
	add_child(_cutaway_camera)
	_cutaway_camera.make_current()
	# The player cannot act on what they cannot see; holding movement for the trip
	# is kinder than letting them walk blind into a wall. `ui_blocking_input` is
	# deliberately NOT touched — that flag means "a modal owns the screen" and
	# every other system reads it as such.
	_set_player_movement_locked(true)

	var travel := maxf(float(camera_settings.get("travel_seconds", 0.8)), 0.05)
	travel = minf(travel, 2.0)
	var tween := create_tween()
	tween.tween_property(_cutaway_camera, "global_position", _anchor_position(), travel) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await _await_tween(tween, travel + 0.1)
	var settle := clampf(float(camera_settings.get("settle_seconds", 0.35)), 0.0, 1.0)
	if settle > 0.0:
		await _wait_cancelable(settle)


func _end_cutaway() -> void:
	if _cutaway_camera == null or not is_instance_valid(_cutaway_camera):
		_set_player_movement_locked(false)
		return
	var camera_settings: Dictionary = _config.get("camera", {}) as Dictionary
	var back := clampf(float(camera_settings.get("return_seconds", 0.65)), 0.05, 2.0)
	if _player != null and is_instance_valid(_player):
		var tween := create_tween()
		tween.tween_property(_cutaway_camera, "global_position", _player.global_position, back) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		# Camera restoration must finish even after cancellation; a battle/cutscene
		# may take the stage as soon as this method returns.
		await _await_tween(tween, back + 0.1, false)
	if _player_camera != null and is_instance_valid(_player_camera):
		# Same restoration order CutscenePlayer uses: clear the inactive camera's
		# stale smoothing accumulator BEFORE it takes over, or it lerps in from
		# wherever it was last rendered.
		_player_camera.make_current()
		_player_camera.reset_smoothing()
		_player_camera.force_update_scroll()
	_cutaway_camera.queue_free()
	_cutaway_camera = null
	_set_player_movement_locked(false)


func _set_player_movement_locked(locked: bool) -> void:
	if _player != null and is_instance_valid(_player) and _player.has_method("set_movement_locked"):
		_player.call("set_movement_locked", locked)


func _set_world_interactions_locked(locked: bool) -> void:
	if _interaction_locked == locked:
		return
	_interaction_locked = locked
	if WorldInteractionManager.has_method("set_scenario_locked"):
		WorldInteractionManager.call("set_scenario_locked", str(get_instance_id()), locked)


# ── actions ───────────────────────────────────────────────────────────────────


func _perform(action: Dictionary) -> void:
	match str(action.get("type", "")):
		"wait":
			await _wait_cancelable(clampf(float(action.get("seconds", 0.8)), 0.0, 3.0))
		"say":
			await _do_say(action)
		"move":
			await _do_move(action)
		"face":
			_do_face(action)
		"emote":
			await _do_emote(action)
		"spawn":
			await _do_spawn(action)
		"despawn":
			await _do_despawn(action)
		"die":
			await _do_die(action)
		"object_state":
			_do_object_state(action)
		"shake":
			await _do_shake(action)
		"sfx":
			AudioManager.play(str(action.get("id", "")))


func _do_say(action: Dictionary) -> void:
	var actor_id := str(action.get("actor", ""))
	var actor := _actor_node(actor_id)
	if actor == null:
		_fail_action("say actor '%s' is unavailable" % actor_id)
		return
	_suppress_ambient_speech(actor_id, actor)
	var seconds := clampf(float(action.get("seconds", 2.0)), 0.3, 5.0)
	var bubble: Node2D = SpeechBubbleScript.new()
	bubble.position = Vector2(0.0, BUBBLE_OFFSET_Y)
	bubble.scale = BUBBLE_SCALE
	actor.add_child(bubble)
	_bubbles.append(bubble)
	# Text arrives already in the player's language: GameManager applies the
	# package localization in place at import time.
	bubble.call("show_text", str(action.get("text", "")))
	bubble.set("target_alpha", 1.0)
	# `hold:false` lets the next action start while this bubble is still up —
	# two people talking over each other, or a shout during a charge.
	if not bool(action.get("hold", true)):
		_fade_bubble_later(bubble, seconds)
		return
	await _wait_cancelable(seconds)
	if not _cancelled:
		_fade_bubble_later(bubble, 0.0)


func _fade_bubble_later(bubble: Node2D, delay: float) -> void:
	if not is_instance_valid(bubble):
		return
	if delay > 0.0:
		await _wait_cancelable(delay)
	if _cancelled or not is_instance_valid(bubble):
		return
	bubble.set("target_alpha", 0.0)
	await _wait_cancelable(0.4)
	if not is_instance_valid(bubble):
		return
	_bubbles.erase(bubble)
	bubble.queue_free()


func _do_move(action: Dictionary) -> void:
	var actor_id := str(action.get("actor", ""))
	var actor := _actor_node(actor_id)
	if actor == null:
		_fail_action("move actor '%s' is unavailable" % actor_id)
		return
	var speed := float(action.get("speed_tiles_per_sec", DEFAULT_SPEED))
	var tile := _read_tile(action.get("to", {}) as Dictionary)
	# Actors keep living between authoring and firing. A wandering NPC may
	# already occupy the authored destination; that is successful blocking, not
	# an unreachable route that should retire the story beat.
	if _actor_is_on_tile(actor, tile):
		return
	if not _take_control(actor_id, actor, speed):
		_fail_action("move actor '%s' could not enter scripted control" % actor_id)
		return
	if actor.has_method("live_action_move_to"):
		if not bool(actor.call("live_action_move_to", tile)):
			_fail_action("move actor '%s' has no route to %s" % [actor_id, tile])
			return
	else:
		_fail_action("move actor '%s' cannot follow a scripted route" % actor_id)
		return
	if bool(action.get("wait", true)):
		var arrived := await _await_arrival(actor, _tile_center(tile), speed)
		if not arrived and not _cancelled:
			_request_retry("move actor '%s' was obstructed before %s" % [actor_id, tile])


func _do_face(action: Dictionary) -> void:
	var actor_id := str(action.get("actor", ""))
	var actor := _actor_node(actor_id)
	if actor == null or not actor.has_method("live_action_face_toward"):
		_fail_action("face actor '%s' is unavailable" % actor_id)
		return
	if actor.has_method("is_in_live_action") and bool(actor.call("is_in_live_action")) \
			and not _controlled.has(actor_id):
		_fail_action("face actor '%s' is owned by another presentation" % actor_id)
		return
	var toward_actor := str(action.get("toward_actor", ""))
	var target := Vector2.INF
	if not toward_actor.is_empty():
		var other := _actor_node(toward_actor)
		if other != null:
			target = other.global_position
	if target == Vector2.INF and action.has("toward_tile"):
		target = _tile_center(_read_tile(action.get("toward_tile", {}) as Dictionary))
	if target != Vector2.INF:
		actor.call("live_action_face_toward", target)


func _do_emote(action: Dictionary) -> void:
	var actor_id := str(action.get("actor", ""))
	var actor := _actor_node(actor_id)
	if actor == null:
		_fail_action("emote actor '%s' is unavailable" % actor_id)
		return
	var seconds := clampf(float(action.get("seconds", 0.9)), 0.1, 3.0)
	# The emote is drawn here rather than on the controller so it needs nothing
	# from the sprite sheet — every actor, NPC or enemy, can perform every emote.
	var label := Label.new()
	label.text = _emote_glyph(str(action.get("emote", "alert")))
	label.add_theme_font_size_override("font_size", 26)
	label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.62))
	label.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.02))
	label.add_theme_constant_override("outline_size", 5)
	label.z_index = 6
	label.position = Vector2(-8.0, -74.0)
	actor.add_child(label)
	_emotes.append(label)
	var tween := create_tween()
	_active_tweens.append(tween)
	tween.tween_property(label, "position:y", -88.0, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_interval(seconds)
	tween.tween_property(label, "modulate:a", 0.0, 0.25)
	_cleanup_emote_later(label, tween, seconds + 0.5)
	await _wait_cancelable(seconds)


func _emote_glyph(emote: String) -> String:
	match emote:
		"surprise", "alert": return "!"
		"question": return "?"
		"fear": return "!?"
		"anger": return "#"
		"sad": return "..."
		"relief": return "~"
		"determined": return "!!"
	return "!"


func _cleanup_emote_later(label: Label, tween: Tween, seconds: float) -> void:
	await _wait_cancelable(seconds)
	_active_tweens.erase(tween)
	if not is_instance_valid(label):
		return
	_emotes.erase(label)
	label.queue_free()


func _do_spawn(action: Dictionary) -> void:
	var actor_id := str(action.get("actor", ""))
	if _main == null or not _main.has_method("scenario_spawn_entity"):
		_fail_action("spawn world owner is unavailable")
		return
	var entrance := str(action.get("entrance", "walk_in"))
	var landing := _read_tile(action.get("at", {}) as Dictionary)
	var start_tile := landing
	if entrance == "walk_in" and action.has("from"):
		start_tile = _read_tile(action.get("from", {}) as Dictionary)
	var node: Node2D = _main.call(
		"scenario_spawn_entity", actor_id, str(action.get("entity_kind", "enemy")), start_tile
	) as Node2D
	if node == null:
		_fail_action("spawn actor '%s' could not materialize" % actor_id)
		return
	var speed := float(action.get("speed_tiles_per_sec", DEFAULT_SPEED))
	if not _take_control(
		actor_id,
		node,
		speed,
		_tile_center(landing),
	):
		_fail_action("spawn actor '%s' could not enter scripted control" % actor_id)
		return
	if entrance == "fade":
		node.modulate.a = 0.0
		var tween := create_tween()
		tween.tween_property(node, "modulate:a", 1.0, SPAWN_FADE_SECONDS)
		await _await_tween(tween, SPAWN_FADE_SECONDS + 0.1)
		return
	if entrance != "walk_in" or start_tile == landing:
		return
	if _actor_is_on_tile(node, landing):
		return
	if node.has_method("live_action_move_to"):
		if not bool(node.call("live_action_move_to", landing)):
			_fail_action("spawn actor '%s' has no route to %s" % [actor_id, landing])
			return
	else:
		_fail_action("spawn actor '%s' cannot perform walk_in" % actor_id)
		return
	var waits_for_arrival := bool(action.get("wait", true))
	if waits_for_arrival:
		var arrived := await _await_arrival(node, _tile_center(landing), speed)
		if not arrived and not _cancelled:
			_request_retry("spawn actor '%s' was obstructed before %s" % [actor_id, landing])
			return
	if waits_for_arrival and _controlled.has(actor_id) and is_instance_valid(node):
		var record: Dictionary = _controlled[actor_id] as Dictionary
		record["home"] = node.global_position
		_controlled[actor_id] = record


func _do_despawn(action: Dictionary) -> void:
	var actor_id := str(action.get("actor", ""))
	var actor := _actor_node(actor_id)
	if actor == null:
		_fail_action("despawn actor '%s' is unavailable" % actor_id)
		return
	var style := str(action.get("style", "fade"))
	if style == "walk_off" and action.has("to"):
		var speed := float(action.get("speed_tiles_per_sec", DEFAULT_SPEED))
		if not _take_control(actor_id, actor, speed):
			_fail_action("despawn actor '%s' could not enter scripted control" % actor_id)
			return
		var tile := _read_tile(action.get("to", {}) as Dictionary)
		if _actor_is_on_tile(actor, tile):
			pass
		elif actor.has_method("live_action_move_to"):
			if not bool(actor.call("live_action_move_to", tile)):
				_fail_action("despawn actor '%s' has no route to %s" % [actor_id, tile])
				return
		else:
			_fail_action("despawn actor '%s' cannot perform walk_off" % actor_id)
			return
		if not _actor_is_on_tile(actor, tile):
			var arrived := await _await_arrival(actor, _tile_center(tile), speed)
			if not arrived and not _cancelled:
				_request_retry("despawn actor '%s' was obstructed before %s" % [actor_id, tile])
				return
	if style != "instant" and is_instance_valid(actor):
		var tween := create_tween()
		tween.tween_property(actor, "modulate:a", 0.0, DESPAWN_FADE_SECONDS)
		await _await_tween(tween, DESPAWN_FADE_SECONDS + 0.1)
	if _cancelled:
		return
	_release(actor_id, false)
	# ZoneScenarioDirector commits the durable after-state only after the whole
	# vignette has finished. This action only handles the live body.
	if is_instance_valid(actor):
		actor.queue_free()


func _do_die(action: Dictionary) -> void:
	var actor_id := str(action.get("actor", ""))
	var actor := _actor_node(actor_id)
	if actor == null:
		_fail_action("die actor '%s' is unavailable" % actor_id)
		return
	AudioManager.play("battle_die")
	_release(actor_id, false)
	if is_instance_valid(actor) and actor.has_method("apply_actor_state"):
		actor.call("apply_actor_state", {"state": "inactive", "presentation": "inactive"})
	var seconds := clampf(float(action.get("seconds", 1.0)), 0.2, 3.0)
	var fall_visual: Node2D = actor
	var fall_rotation := 82.0
	var actor_npc_data: Variant = actor.get("npc_data")
	if actor_npc_data is Dictionary:
		var sprite_ref: Variant = actor.get("anim_sprite")
		if sprite_ref is Node2D and is_instance_valid(sprite_ref):
			fall_visual = sprite_ref as Node2D
			fall_rotation = 90.0
	var tween := create_tween()
	tween.tween_property(
		fall_visual, "rotation_degrees", fall_rotation, seconds * 0.7
	).set_trans(Tween.TRANS_BACK)
	tween.parallel().tween_property(
		fall_visual, "modulate", Color(0.55, 0.5, 0.5, 1.0), seconds
	)
	await _await_tween(tween, seconds + 0.1)
	if _cancelled:
		return
	if is_instance_valid(actor) and actor.has_method("apply_actor_state"):
		actor.call("apply_actor_state", {"state": "dead", "presentation": "corpse"})


func _do_object_state(action: Dictionary) -> void:
	if _main != null and _main.has_method("scenario_set_object_state"):
		_main.call("scenario_set_object_state",
			str(action.get("object_id", "")), str(action.get("state", "")))
	else:
		_fail_action("object_state world owner is unavailable")


func _do_shake(action: Dictionary) -> void:
	var camera: Camera2D = _cutaway_camera
	if camera == null and _player != null and is_instance_valid(_player):
		camera = _player.get("camera") as Camera2D
	var seconds := clampf(float(action.get("seconds", 0.45)), 0.05, 3.0)
	if camera == null:
		await _wait_cancelable(seconds)
		return
	var strength := float(action.get("strength", 4.0))
	var origin: Vector2 = camera.offset
	var tween := create_tween()
	var steps := int(maxf(seconds / 0.05, 1.0))
	for i in range(steps):
		var falloff := 1.0 - float(i) / float(steps)
		tween.tween_property(camera, "offset",
			origin + Vector2(randf_range(-strength, strength), randf_range(-strength, strength)) * falloff,
			0.05)
	tween.tween_property(camera, "offset", origin, 0.06)
	await _await_tween(tween, seconds + 0.2)
	if is_instance_valid(camera):
		camera.offset = origin


# ── actor plumbing ────────────────────────────────────────────────────────────


func _actor_node(actor_id: String) -> Node2D:
	if actor_id.is_empty():
		return null
	if actor_id == "player":
		return _player
	if _controlled.has(actor_id):
		var held: Node2D = (_controlled[actor_id] as Dictionary).get("node") as Node2D
		if is_instance_valid(held):
			return held
	if _main != null and _main.has_method("scenario_actor_node"):
		var node: Node2D = _main.call("scenario_actor_node", actor_id) as Node2D
		if node != null and is_instance_valid(node):
			return node
	return null


func _take_control(
	actor_id: String,
	node: Node2D,
	speed: float,
	home_override: Vector2 = Vector2.INF,
) -> bool:
	if actor_id == "player" or node == null or not is_instance_valid(node):
		return false
	if node.has_method("is_in_live_action") and bool(node.call("is_in_live_action")):
		# Ambient LiveActionDirector already owns this body. A vignette may not
		# steal it and later accidentally end the ongoing show.
		return _controlled.has(actor_id)
	if not _controlled.has(actor_id):
		var home := node.global_position
		if home_override != Vector2.INF:
			home = home_override
		elif node.has_method("get_return_home_destination"):
			home = node.call("get_return_home_destination") as Vector2
		_controlled[actor_id] = {
			"node": node,
			"home": home,
		}
	if node.has_method("begin_live_action"):
		node.call("begin_live_action", maxf(speed, 0.5))
	if node.has_method("is_in_live_action") and not bool(node.call("is_in_live_action")):
		_controlled.erase(actor_id)
		return false
	return true


func _release(actor_id: String, allow_return: bool = true) -> void:
	if not _controlled.has(actor_id):
		return
	var record: Dictionary = _controlled[actor_id] as Dictionary
	var node: Node2D = record.get("node") as Node2D
	_controlled.erase(actor_id)
	if node == null or not is_instance_valid(node):
		return
	if allow_return and bool(_config.get("return_actors_home", true)) \
			and node.has_method("return_home_to"):
		node.call("return_home_to", record.get("home", node.global_position))
	elif node.has_method("end_live_action"):
		node.call("end_live_action")


## Arrival needs to cover one whole per-frame step: under a scaled clock
## (Engine.time_scale, which the QA harness runs at 5x) a fixed pixel threshold is
## smaller than one step and the body oscillates across the point forever. Same
## gotcha the live-action director and EnemyController._return_home_step hit.
func _await_arrival(
	node: Node2D,
	target: Vector2,
	tiles_per_second: float = DEFAULT_SPEED,
) -> bool:
	var waited := 0.0
	var distance_tiles := node.global_position.distance_to(target) \
		/ float(GameManager.TILE_SIZE)
	var direct_seconds := distance_tiles / maxf(tiles_per_second, 0.5)
	var timeout := clampf(direct_seconds * 2.5 + 2.0, MOVE_TIMEOUT, MAX_MOVE_TIMEOUT)
	while waited < timeout:
		if _cancelled or node == null or not is_instance_valid(node):
			return false
		var step: float = maxf(ARRIVE_DISTANCE, maxf(tiles_per_second, 0.5)
				* float(GameManager.TILE_SIZE)
				* get_physics_process_delta_time())
		if node.global_position.distance_to(target) <= step:
			return true
		await get_tree().physics_frame
		waited += get_physics_process_delta_time()
	return false


func _wait_cancelable(seconds: float) -> void:
	var waited := 0.0
	var duration := maxf(seconds, 0.0)
	while waited < duration and not _cancelled:
		await get_tree().process_frame
		waited += get_process_delta_time()


func _await_tween(
	tween: Tween,
	max_seconds: float,
	cancelable: bool = true,
) -> void:
	if tween == null:
		return
	if not _active_tweens.has(tween):
		_active_tweens.append(tween)
	var waited := 0.0
	while waited < maxf(max_seconds, 0.0) and tween.is_valid():
		if cancelable and _cancelled:
			tween.kill()
			break
		await get_tree().process_frame
		waited += get_process_delta_time()
	_active_tweens.erase(tween)


func _kill_active_tweens() -> void:
	for tween in _active_tweens.duplicate():
		if tween is Tween and (tween as Tween).is_valid():
			(tween as Tween).kill()
	_active_tweens.clear()


func _clear_transient_visuals() -> void:
	for bubble in _bubbles:
		if is_instance_valid(bubble):
			bubble.queue_free()
	_bubbles.clear()
	for label in _emotes:
		if is_instance_valid(label):
			label.queue_free()
	_emotes.clear()


func _suppress_ambient_speech(actor_id: String, actor: Node) -> void:
	if actor_id.is_empty() or actor == null or not is_instance_valid(actor) \
			or _suppressed_ambient_speech.has(actor_id) \
			or not actor.has_method("set_scripted_speech_locked"):
		return
	_suppressed_ambient_speech[actor_id] = actor
	actor.call("set_scripted_speech_locked", str(get_instance_id()), true)


func _restore_ambient_speech() -> void:
	for actor_id in _suppressed_ambient_speech.keys():
		var actor_ref: Variant = _suppressed_ambient_speech[actor_id]
		if is_instance_valid(actor_ref) \
				and (actor_ref as Node).has_method("set_scripted_speech_locked"):
			(actor_ref as Node).call(
				"set_scripted_speech_locked", str(get_instance_id()), false
			)
	_suppressed_ambient_speech.clear()


func _fail_action(reason: String) -> void:
	if _cancelled or not _failure_reason.is_empty() or not _retry_reason.is_empty():
		return
	_failure_reason = reason
	_kill_active_tweens()


func _request_retry(reason: String) -> void:
	if _cancelled or not _failure_reason.is_empty() or not _retry_reason.is_empty():
		return
	_retry_reason = reason
	_kill_active_tweens()


func _finish(mode: String, completed: bool) -> void:
	_running = false
	_kill_active_tweens()
	_clear_transient_visuals()
	_restore_ambient_speech()
	for actor_id in _controlled.keys():
		_release(str(actor_id))
	if mode == "cutaway":
		await _end_cutaway()
	else:
		_set_player_movement_locked(false)
	_set_world_interactions_locked(false)
	if completed and _retry_reason.is_empty():
		vignette_finished.emit(str(_config.get("id", "")))
	elif not _retry_reason.is_empty():
		vignette_retry_requested.emit(str(_config.get("id", "")), _retry_reason)
	elif not _failure_reason.is_empty():
		vignette_failed.emit(str(_config.get("id", "")), _failure_reason)
	else:
		vignette_cancelled.emit(str(_config.get("id", "")))
	queue_free()


func _read_tile(data: Dictionary) -> Vector2i:
	return Vector2i(int(data.get("x", 0)), int(data.get("y", 0)))


func _tile_center(tile: Vector2i) -> Vector2:
	return Vector2(tile) * GameManager.TILE_SIZE + Vector2.ONE * (GameManager.TILE_SIZE * 0.5)


func _actor_is_on_tile(actor: Node2D, tile: Vector2i) -> bool:
	if actor == null or not is_instance_valid(actor):
		return false
	return Vector2i(
		floori(actor.global_position.x / float(GameManager.TILE_SIZE)),
		floori(actor.global_position.y / float(GameManager.TILE_SIZE)),
	) == tile
