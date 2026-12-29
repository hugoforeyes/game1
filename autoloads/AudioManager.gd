extends Node
## Central sound-effect playback for the whole game.
##
## Every gameplay/UI system calls AudioManager.play("name") with a name from
## CATALOG. Each entry owns a pool of interchangeable variations; playback picks
## one at random (never the same twice in a row), humanizes pitch, and respects
## a per-name cooldown so rapid triggers (footsteps, typewriter blips, hover
## spam) never stack into noise. Streams are loaded lazily and cached.
##
## Music is intentionally separate (MusicManager); this node owns the "SFX"
## audio bus whose volume is a user setting in SettingsManager.

const SFX_BUS_NAME := "SFX"
const POOL_SIZE := 16
const SFX_DIR := "res://assets/audio/sfx/"

## name -> { files, volume_db (base attenuation), pitch (± random range),
##           cooldown (min seconds between plays) }
const CATALOG: Dictionary = {
	# ---- footsteps (surface-specific, see play_footstep) ----
	"foot_grass": {"files": ["foot/grass_0.wav", "foot/grass_1.wav", "foot/grass_2.wav", "foot/grass_3.wav", "foot/grass_4.wav"], "volume_db": -12.0, "pitch": 0.08, "cooldown": 0.1},
	"foot_wood": {"files": ["foot/wood_0.wav", "foot/wood_1.wav", "foot/wood_2.wav", "foot/wood_3.wav", "foot/wood_4.wav"], "volume_db": -12.0, "pitch": 0.08, "cooldown": 0.1},
	"foot_stone": {"files": ["foot/stone_0.wav", "foot/stone_1.wav", "foot/stone_2.wav", "foot/stone_3.wav", "foot/stone_4.wav"], "volume_db": -13.0, "pitch": 0.08, "cooldown": 0.1},
	"foot_soft": {"files": ["foot/soft_0.wav", "foot/soft_1.wav", "foot/soft_2.wav", "foot/soft_3.wav", "foot/soft_4.wav"], "volume_db": -13.0, "pitch": 0.08, "cooldown": 0.1},

	# ---- UI ----
	"ui_move": {"files": ["ui/move_0.wav", "ui/move_1.wav", "ui/move_2.wav"], "volume_db": -9.0, "pitch": 0.04, "cooldown": 0.04},
	"ui_blip": {"files": ["ui/blip_0.wav", "ui/blip_1.wav", "ui/blip_2.wav"], "volume_db": -16.0, "pitch": 0.1, "cooldown": 0.045},
	"ui_select": {"files": ["ui/select_0.wav", "ui/select_1.wav"], "volume_db": -7.0, "pitch": 0.03, "cooldown": 0.05},
	"ui_confirm": {"files": ["ui/confirm_0.wav", "ui/confirm_1.wav"], "volume_db": -7.0, "pitch": 0.02, "cooldown": 0.08},
	"ui_back": {"files": ["ui/back_0.wav", "ui/back_1.wav"], "volume_db": -8.0, "pitch": 0.03, "cooldown": 0.08},
	"ui_open": {"files": ["ui/open_0.wav", "ui/open_1.wav"], "volume_db": -8.0, "pitch": 0.02, "cooldown": 0.08},
	"ui_close": {"files": ["ui/close_0.wav", "ui/close_1.wav"], "volume_db": -8.0, "pitch": 0.02, "cooldown": 0.08},
	"ui_error": {"files": ["ui/error_0.wav", "ui/error_1.wav"], "volume_db": -9.0, "pitch": 0.0, "cooldown": 0.15},
	"ui_tab": {"files": ["ui/tab_0.wav", "ui/tab_1.wav"], "volume_db": -9.0, "pitch": 0.03, "cooldown": 0.06},
	"ui_sparkle": {"files": ["ui/sparkle_0.wav", "ui/sparkle_1.wav"], "volume_db": -7.0, "pitch": 0.04, "cooldown": 0.1},
	"ui_hint": {"files": ["ui/hint_0.wav"], "volume_db": -7.0, "pitch": 0.02, "cooldown": 0.2},
	"ui_notify": {"files": ["ui/notify_0.wav", "ui/notify_1.wav"], "volume_db": -10.0, "pitch": 0.0, "cooldown": 0.25},
	"ui_chime": {"files": ["ui/chime_0.wav", "ui/chime_1.wav"], "volume_db": -9.0, "pitch": 0.05, "cooldown": 0.1},

	# ---- books / paper (journal, maps, item detail) ----
	"book_open": {"files": ["book/open.wav"], "volume_db": -5.0, "pitch": 0.04, "cooldown": 0.1},
	"book_close": {"files": ["book/close.wav"], "volume_db": -5.0, "pitch": 0.04, "cooldown": 0.1},
	"book_flip": {"files": ["book/flip_0.wav", "book/flip_1.wav", "book/flip_2.wav"], "volume_db": -6.0, "pitch": 0.06, "cooldown": 0.06},
	"book_place": {"files": ["book/place_0.wav", "book/place_1.wav"], "volume_db": -6.0, "pitch": 0.05, "cooldown": 0.1},

	# ---- world / foley ----
	"pickup": {"files": ["world/pickup_0.wav", "world/pickup_1.wav"], "volume_db": -5.0, "pitch": 0.06, "cooldown": 0.08},
	"coins": {"files": ["world/coins_0.wav", "world/coins_1.wav"], "volume_db": -6.0, "pitch": 0.05, "cooldown": 0.1},
	"cloth": {"files": ["world/cloth_0.wav", "world/cloth_1.wav", "world/cloth_2.wav", "world/cloth_3.wav"], "volume_db": -6.0, "pitch": 0.07, "cooldown": 0.08},
	"creak": {"files": ["world/creak_0.wav", "world/creak_1.wav"], "volume_db": -8.0, "pitch": 0.06, "cooldown": 0.15},
	"door_open": {"files": ["world/door_open_0.wav", "world/door_open_1.wav"], "volume_db": -6.0, "pitch": 0.04, "cooldown": 0.2},
	"door_close": {"files": ["world/door_close_0.wav", "world/door_close_1.wav"], "volume_db": -7.0, "pitch": 0.04, "cooldown": 0.2},
	"latch": {"files": ["world/latch.wav"], "volume_db": -7.0, "pitch": 0.05, "cooldown": 0.15},
	"metal_click": {"files": ["world/metal_click.wav"], "volume_db": -8.0, "pitch": 0.05, "cooldown": 0.1},
	"bottle": {"files": ["world/bottle.wav"], "volume_db": -7.0, "pitch": 0.05, "cooldown": 0.1},
	"beads": {"files": ["world/beads.wav"], "volume_db": -8.0, "pitch": 0.05, "cooldown": 0.1},
	"bell": {"files": ["world/bell_0.wav", "world/bell_1.wav"], "volume_db": -12.0, "pitch": 0.02, "cooldown": 0.3},
	"travel": {"files": ["world/travel_0.wav", "world/travel_1.wav"], "volume_db": -10.0, "pitch": 0.04, "cooldown": 0.4},

	# ---- battle ----
	"battle_unsheathe": {"files": ["battle/unsheathe_0.wav", "battle/unsheathe_1.wav", "battle/unsheathe_2.wav"], "volume_db": -7.0, "pitch": 0.05, "cooldown": 0.15},
	"battle_swing": {"files": ["battle/swing_0.wav", "battle/swing_1.wav", "battle/swing_2.wav"], "volume_db": -6.0, "pitch": 0.07, "cooldown": 0.08},
	"battle_slice": {"files": ["battle/slice_0.wav", "battle/slice_1.wav"], "volume_db": -5.0, "pitch": 0.06, "cooldown": 0.08},
	"battle_hit": {"files": ["battle/hit_0.wav", "battle/hit_1.wav", "battle/hit_2.wav", "battle/hit_3.wav", "battle/hit_4.wav"], "volume_db": -4.0, "pitch": 0.07, "cooldown": 0.06},
	"battle_hit_heavy": {"files": ["battle/hit_heavy_0.wav", "battle/hit_heavy_1.wav", "battle/hit_heavy_2.wav"], "volume_db": -3.0, "pitch": 0.05, "cooldown": 0.1},
	"battle_hurt": {"files": ["battle/hurt_0.wav", "battle/hurt_1.wav", "battle/hurt_2.wav"], "volume_db": -5.0, "pitch": 0.06, "cooldown": 0.1},
	"battle_magic": {"files": ["battle/magic_0.wav", "battle/magic_1.wav"], "volume_db": -6.0, "pitch": 0.05, "cooldown": 0.12},
	"battle_zap": {"files": ["battle/zap_0.wav", "battle/zap_1.wav"], "volume_db": -9.0, "pitch": 0.06, "cooldown": 0.1},
	"battle_buff": {"files": ["battle/buff_0.wav", "battle/buff_1.wav"], "volume_db": -10.0, "pitch": 0.04, "cooldown": 0.15},
	"battle_heal": {"files": ["battle/heal_0.wav", "battle/heal_1.wav"], "volume_db": -8.0, "pitch": 0.03, "cooldown": 0.15},
	"battle_poison": {"files": ["battle/poison_0.wav", "battle/poison_1.wav", "battle/poison_2.wav"], "volume_db": -8.0, "pitch": 0.08, "cooldown": 0.12},
	"battle_growl": {"files": ["battle/growl_0.wav", "battle/growl_1.wav", "battle/growl_2.wav", "battle/growl_3.wav", "battle/growl_4.wav"], "volume_db": -9.0, "pitch": 0.1, "cooldown": 0.4},
	"battle_die": {"files": ["battle/die_0.wav", "battle/die_1.wav", "battle/die_2.wav", "battle/die_3.wav"], "volume_db": -7.0, "pitch": 0.06, "cooldown": 0.2},

	# ---- jingles / stingers ----
	"jingle_victory": {"files": ["jingle/victory_strings.wav"], "volume_db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_victory_perc": {"files": ["jingle/victory_perc.wav"], "volume_db": -6.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_level_up": {"files": ["jingle/level_up.wav"], "volume_db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_quest_complete": {"files": ["jingle/quest_complete.wav"], "volume_db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_objective": {"files": ["jingle/objective.wav"], "volume_db": -6.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_quest_new": {"files": ["jingle/quest_new.wav"], "volume_db": -5.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_companion": {"files": ["jingle/companion.wav"], "volume_db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_chapter": {"files": ["jingle/chapter.wav"], "volume_db": -4.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_chapter_perc": {"files": ["jingle/chapter_perc.wav"], "volume_db": -6.0, "pitch": 0.0, "cooldown": 0.5},
	"jingle_defeat": {"files": ["jingle/defeat.wav"], "volume_db": -7.0, "pitch": 0.0, "cooldown": 0.5},
}

var _pool: Array[AudioStreamPlayer] = []
var _pool_next := 0
var _stream_cache: Dictionary = {}
var _last_variation: Dictionary = {}
var _last_play_ms: Dictionary = {}


func _ready() -> void:
	_ensure_sfx_bus()
	for i in POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.bus = SFX_BUS_NAME
		add_child(player)
		_pool.append(player)


## Play a named catalog sound. `volume_offset_db` nudges the catalog base
## volume for one-off emphasis; `pitch_override > 0` replaces humanization.
func play(sound_name: String, volume_offset_db: float = 0.0, pitch_override: float = 0.0) -> void:
	var entry: Dictionary = CATALOG.get(sound_name, {})
	if entry.is_empty():
		push_warning("AudioManager: unknown sound '%s'" % sound_name)
		return

	var now := Time.get_ticks_msec()
	var cooldown_ms := int(float(entry.get("cooldown", 0.0)) * 1000.0)
	if cooldown_ms > 0 and _last_play_ms.has(sound_name):
		if now - int(_last_play_ms[sound_name]) < cooldown_ms:
			return
	_last_play_ms[sound_name] = now

	var stream := _pick_stream(sound_name, entry)
	if stream == null:
		return

	var player := _next_player()
	player.stream = stream
	player.volume_db = float(entry.get("volume_db", 0.0)) + volume_offset_db
	if pitch_override > 0.0:
		player.pitch_scale = pitch_override
	else:
		var spread := float(entry.get("pitch", 0.0))
		player.pitch_scale = 1.0 + randf_range(-spread, spread)
	player.play()


## Footstep helper: surface is "grass", "wood", "stone" or "soft".
## Running steps land slightly louder and brighter than walking ones.
func play_footstep(surface: String, running: bool) -> void:
	var sound_name := "foot_%s" % surface
	if not CATALOG.has(sound_name):
		sound_name = "foot_grass"
	var offset := 1.5 if running else 0.0
	play(sound_name, offset)


## Victory fanfare = strings + percussion layered into one richer stinger.
func play_victory() -> void:
	play("jingle_victory")
	play("jingle_victory_perc")


## Chapter-complete fanfare (same layering trick).
func play_chapter_fanfare() -> void:
	play("jingle_chapter")
	play("jingle_chapter_perc")


func _pick_stream(sound_name: String, entry: Dictionary) -> AudioStream:
	var files: Array = entry.get("files", []) as Array
	if files.is_empty():
		return null
	var index := 0
	if files.size() > 1:
		# Random, but never the same variation twice in a row.
		index = randi() % files.size()
		var last := int(_last_variation.get(sound_name, -1))
		if index == last:
			index = (index + 1 + randi() % (files.size() - 1)) % files.size()
	_last_variation[sound_name] = index
	return _load_stream(str(files[index]))


func _load_stream(relative_path: String) -> AudioStream:
	if _stream_cache.has(relative_path):
		return _stream_cache[relative_path] as AudioStream
	var full_path := SFX_DIR + relative_path
	if not ResourceLoader.exists(full_path):
		push_warning("AudioManager: missing stream %s" % full_path)
		_stream_cache[relative_path] = null
		return null
	var stream := load(full_path) as AudioStream
	_stream_cache[relative_path] = stream
	return stream


func _next_player() -> AudioStreamPlayer:
	# Prefer an idle player; otherwise steal round-robin (oldest voices first).
	for i in POOL_SIZE:
		var candidate := _pool[(_pool_next + i) % POOL_SIZE]
		if not candidate.playing:
			_pool_next = (_pool_next + i + 1) % POOL_SIZE
			return candidate
	var stolen := _pool[_pool_next]
	_pool_next = (_pool_next + 1) % POOL_SIZE
	return stolen


func _ensure_sfx_bus() -> int:
	var bus_index := AudioServer.get_bus_index(SFX_BUS_NAME)
	if bus_index >= 0:
		return bus_index
	AudioServer.add_bus()
	bus_index = AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus_index, SFX_BUS_NAME)
	return bus_index
