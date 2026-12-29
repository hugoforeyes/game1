extends Node
## Owns the three user-facing settings exposed by the main-menu Settings panel.
##
## Settings are intentionally separate from SaveManager: they apply before a
## story run exists and persist independently in user://settings.cfg.

signal music_volume_changed(percent: int)
signal sfx_volume_changed(percent: int)
signal fullscreen_changed(enabled: bool)
signal language_changed(locale: String)

const CONFIG_PATH := "user://settings.cfg"
const DEFAULT_MUSIC_VOLUME := 80
const DEFAULT_SFX_VOLUME := 90
const DEFAULT_LANGUAGE := "en"
const SUPPORTED_LANGUAGES := ["en", "vi"]
const MUSIC_BUS_NAME := "Music"
const SFX_BUS_NAME := "SFX"
const WEB_FULLSCREEN_SYNC_TIMEOUT := 1.5

const UI_COPY: Dictionary = {
	"en": {
		"journal.main_tab": "Main",
		"journal.side_tab": "Side",
		"journal.done_tab": "Done",
		"journal.title": "QUEST JOURNAL",
		"journal.subtitle": "TRAVEL RECORD",
		"journal.categories": "CATEGORIES",
		"journal.list": "QUESTS",
		"journal.rewards": "REWARDS",
		"journal.empty": "No quests yet",
		"journal.page": "Page %d / %d",
		"journal.unknown": "Unknown",
		"journal.select": "No quest selected",
		"journal.main": "MAIN QUEST",
		"journal.side": "SIDE QUEST",
		"journal.hidden": "SECRET QUEST",
		"journal.quest": "QUEST",
		"journal.area": "Area: %s",
		"journal.complete": "COMPLETE",
		"journal.tracking": "TRACKING",
		"journal.track": "TRACK",
		"journal.no_goal": "No current objective.",
		"journal.item": "Item",
		"journal.hint": "Hint: %s",
		"journal.active": "In progress",
		"journal.inactive": "Not started",
		"journal.zone": "Area %02d",
		"journal.required": "Required: %s",
		"journal.delivered": "Delivered: %s",
		"journal.action_hint": "J · Open journal    F · %s",
		"journal.inspect": "Inspect item",
		"journal.discover": "Check your bag",
		"journal.search": "Search the area",
		"journal.listen": "Hear them out",
		"journal.ask": "Ask around",
		"journal.history": "JOURNEY",
		"journal.scroll": "PgUp / PgDn  ·  Scroll",
		"journal.outcome": "Outcome",
		"journal.choice": "You chose · %s",
		"journal.progress": "Progress",
		"menu.new_game": "NEW GAME",
		"menu.continue": "CONTINUE",
		"menu.settings": "SETTINGS",
		"settings.title": "SETTINGS",
		"settings.music": "MUSIC VOLUME",
		"settings.sfx": "SFX VOLUME",
		"settings.fullscreen": "FULLSCREEN",
		"settings.windowed": "WINDOWED",
		"settings.language": "LANGUAGE",
		"settings.english": "ENGLISH",
		"settings.vietnamese": "TIẾNG VIỆT",
		"settings.back": "BACK",
		"pause.title": "PAUSED",
		"pause.resume": "RESUME",
		"pause.save": "SAVE GAME",
		"pause.saved": "SAVED ✓",
		"pause.settings": "SETTINGS",
		"pause.quit": "MAIN MENU",
		"pause.quit_confirm": "PRESS AGAIN TO CONFIRM",
		"pause.hint": "ESC TO CLOSE",
		"menu.no_save": "- NO SAVE FOUND -",
		"menu.chapter_label": "CHAPTER",
		"menu.continue_failed": "- COULD NOT LOAD SAVE -",
		"menu.connecting": "Connecting to story server...",
		"menu.loading_save": "Loading saved journey...",
		"menu.server_error": "- COULD NOT REACH STORY SERVER -",
		"menu.hint": "ARROW KEYS TO SELECT · ENTER TO CONFIRM",
		"menu.loading_title": "NEW JOURNEY",
		"gacha.title": "CHOOSE YOUR WORLD",
		"gacha.searching_title": "THE GODDESS OF LIFE IS SEEKING WORLDS",
		"gacha.searching_sub": "Your soul awaits its rebirth...",
		"gacha.weaving": "Weaving world %d of %d...",
		"gacha.hint": "ARROW KEYS TO CHOOSE · ENTER TO REINCARNATE · ESC TO RETURN",
		"gacha.reincarnating": "The door is opening...",
		"gacha.error": "- THE GODDESS CANNOT REACH THE WORLDS -",
		"gacha.error_hint": "PRESS ESC TO RETURN",
		"gacha.loading_music": "Downloading world music...",
		"gacha.loading_data": "DOWNLOADING WORLD DATA",
		"gacha.st_items": "Fetching item icons...",
		"gacha.st_chapter_map": "Fetching chapter map illustration...",
		"gacha.st_world_map": "Fetching world map illustration...",
		"gacha.st_intro": "Fetching chapter intro...",
		"gacha.st_build": "Building world...",
		"gacha.st_zone": "Downloading %s...",
	},
	"vi": {
		"journal.main_tab": "Chính",
		"journal.side_tab": "Phụ",
		"journal.done_tab": "Xong",
		"journal.title": "NHẬT KÝ NHIỆM VỤ",
		"journal.subtitle": "HỒ SƠ HÀNH TRÌNH",
		"journal.categories": "DANH MỤC",
		"journal.list": "DANH SÁCH",
		"journal.rewards": "PHẦN THƯỞNG",
		"journal.empty": "Không có nhiệm vụ",
		"journal.page": "Trang %d / %d",
		"journal.unknown": "Không rõ",
		"journal.select": "Chưa chọn nhiệm vụ",
		"journal.main": "CHÍNH TUYẾN",
		"journal.side": "NHIỆM VỤ PHỤ",
		"journal.hidden": "NHIỆM VỤ ẨN",
		"journal.quest": "NHIỆM VỤ",
		"journal.area": "Khu vực: %s",
		"journal.complete": "ĐÃ HOÀN THÀNH",
		"journal.tracking": "ĐANG THEO DÕI",
		"journal.track": "THEO DÕI",
		"journal.no_goal": "Chưa có mục tiêu.",
		"journal.item": "Vật phẩm",
		"journal.hint": "Gợi ý: %s",
		"journal.active": "Đang thực hiện",
		"journal.inactive": "Chưa bắt đầu",
		"journal.zone": "Khu %02d",
		"journal.required": "Cần: %s",
		"journal.delivered": "Đã trao: %s",
		"journal.action_hint": "J · Mở nhật ký    F · %s",
		"journal.inspect": "Xem xét vật phẩm",
		"journal.discover": "Kiểm tra túi",
		"journal.search": "Tìm quanh đây",
		"journal.listen": "Lắng nghe",
		"journal.ask": "Hỏi thăm",
		"journal.history": "HÀNH TRÌNH",
		"journal.scroll": "PgUp / PgDn  ·  Cuộn",
		"journal.outcome": "Kết quả",
		"journal.choice": "Đã chọn · %s",
		"journal.progress": "Tiến độ",
		"menu.new_game": "TRÒ CHƠI MỚI",
		"menu.continue": "TIẾP TỤC",
		"menu.settings": "CÀI ĐẶT",
		"settings.title": "CÀI ĐẶT",
		"settings.music": "ÂM LƯỢNG NHẠC",
		"settings.sfx": "ÂM LƯỢNG HIỆU ỨNG",
		"settings.fullscreen": "TOÀN MÀN HÌNH",
		"settings.windowed": "CỬA SỔ",
		"settings.language": "NGÔN NGỮ",
		"settings.english": "ENGLISH",
		"settings.vietnamese": "TIẾNG VIỆT",
		"settings.back": "QUAY LẠI",
		"pause.title": "TẠM DỪNG",
		"pause.resume": "TIẾP TỤC",
		"pause.save": "LƯU HÀNH TRÌNH",
		"pause.saved": "ĐÃ LƯU ✓",
		"pause.settings": "CÀI ĐẶT",
		"pause.quit": "VỀ MENU CHÍNH",
		"pause.quit_confirm": "NHẤN LẦN NỮA ĐỂ XÁC NHẬN",
		"pause.hint": "ESC ĐỂ ĐÓNG",
		"menu.no_save": "- CHƯA CÓ BẢN LƯU -",
		"menu.chapter_label": "CHƯƠNG",
		"menu.continue_failed": "- KHÔNG THỂ TẢI BẢN LƯU -",
		"menu.connecting": "Đang kết nối máy chủ cốt truyện...",
		"menu.loading_save": "Đang tải hành trình đã lưu...",
		"menu.server_error": "- KHÔNG THỂ KẾT NỐI MÁY CHỦ -",
		"menu.hint": "PHÍM MŨI TÊN ĐỂ CHỌN · ENTER ĐỂ XÁC NHẬN",
		"menu.loading_title": "HÀNH TRÌNH MỚI",
		"gacha.title": "CHỌN THẾ GIỚI CHUYỂN SINH",
		"gacha.searching_title": "NỮ THẦN SỰ SỐNG ĐANG TÌM KIẾM THẾ GIỚI",
		"gacha.searching_sub": "Linh hồn bạn đang chờ được chuyển sinh...",
		"gacha.weaving": "Đang dệt nên thế giới thứ %d / %d...",
		"gacha.hint": "PHÍM MŨI TÊN ĐỂ CHỌN · ENTER ĐỂ CHUYỂN SINH · ESC QUAY LẠI",
		"gacha.reincarnating": "Cánh cửa đang mở ra...",
		"gacha.error": "- NỮ THẦN KHÔNG THỂ KẾT NỐI CÁC THẾ GIỚI -",
		"gacha.error_hint": "NHẤN ESC ĐỂ QUAY LẠI",
		"gacha.loading_music": "Đang tải âm nhạc thế giới...",
		"gacha.loading_data": "ĐANG TẢI DỮ LIỆU THẾ GIỚI",
		"gacha.st_items": "Đang tải biểu tượng vật phẩm...",
		"gacha.st_chapter_map": "Đang tải bản đồ chương...",
		"gacha.st_world_map": "Đang tải bản đồ thế giới...",
		"gacha.st_intro": "Đang tải màn mở chương...",
		"gacha.st_build": "Đang dựng thế giới...",
		"gacha.st_zone": "Đang tải khu vực %s...",
	},
}

var music_volume_percent: int = DEFAULT_MUSIC_VOLUME
var sfx_volume_percent: int = DEFAULT_SFX_VOLUME
var fullscreen_enabled: bool = false
var language: String = DEFAULT_LANGUAGE
var _web_fullscreen_sync_active := false
var _web_fullscreen_target := false
var _web_fullscreen_elapsed := 0.0


func _ready() -> void:
	set_process(false)
	_ensure_music_bus()
	_ensure_sfx_bus()
	_load_settings()
	_apply_music_volume()
	_apply_sfx_volume()
	TranslationServer.set_locale(language)
	var viewport := get_viewport()
	if viewport != null and not viewport.size_changed.is_connected(_on_viewport_size_changed):
		viewport.size_changed.connect(_on_viewport_size_changed)
	_apply_fullscreen_preference.call_deferred()


func _process(delta: float) -> void:
	if not _web_fullscreen_sync_active:
		set_process(false)
		return
	_web_fullscreen_elapsed += delta
	var actual := is_fullscreen_active()
	if actual == _web_fullscreen_target or _web_fullscreen_elapsed >= WEB_FULLSCREEN_SYNC_TIMEOUT:
		_web_fullscreen_sync_active = false
		set_process(false)
		_commit_fullscreen_state(actual, true)


func text(key: String) -> String:
	var copy: Dictionary = UI_COPY.get(language, UI_COPY[DEFAULT_LANGUAGE]) as Dictionary
	return str(copy.get(key, (UI_COPY[DEFAULT_LANGUAGE] as Dictionary).get(key, key)))


func set_music_volume_percent(percent: int) -> void:
	var next_value := clampi(percent, 0, 100)
	if next_value == music_volume_percent:
		return
	music_volume_percent = next_value
	_apply_music_volume()
	_save_settings()
	music_volume_changed.emit(music_volume_percent)


func set_sfx_volume_percent(percent: int) -> void:
	var next_value := clampi(percent, 0, 100)
	if next_value == sfx_volume_percent:
		return
	sfx_volume_percent = next_value
	_apply_sfx_volume()
	_save_settings()
	sfx_volume_changed.emit(sfx_volume_percent)


func set_fullscreen(enabled: bool) -> void:
	if DisplayServer.get_name() == "headless":
		_commit_fullscreen_state(enabled, true)
		return
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_FULLSCREEN
		if enabled
		else DisplayServer.WINDOW_MODE_WINDOWED
	)
	if OS.get_name() == "Web":
		# Browser fullscreen resolves after its `fullscreenchange` callback. Poll
		# the real state without moving the DisplayServer request outside the
		# direct button gesture that browsers require.
		_web_fullscreen_target = enabled
		_web_fullscreen_elapsed = 0.0
		_web_fullscreen_sync_active = true
		set_process(true)
		return
	_commit_fullscreen_state(is_fullscreen_active(), true)


func refresh_fullscreen_state() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var actual := is_fullscreen_active()
	if _web_fullscreen_sync_active and actual == _web_fullscreen_target:
		_web_fullscreen_sync_active = false
		set_process(false)
	if actual == fullscreen_enabled:
		return
	_commit_fullscreen_state(actual)


func is_fullscreen_active() -> bool:
	var mode := DisplayServer.window_get_mode()
	return mode in [
		DisplayServer.WINDOW_MODE_FULLSCREEN,
		DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN,
	]


func set_language(locale: String) -> void:
	var next_locale := locale.to_lower()
	if not SUPPORTED_LANGUAGES.has(next_locale):
		next_locale = DEFAULT_LANGUAGE
	if next_locale == language:
		return
	language = next_locale
	TranslationServer.set_locale(language)
	_save_settings()
	language_changed.emit(language)


func _ensure_music_bus() -> int:
	var bus_index := AudioServer.get_bus_index(MUSIC_BUS_NAME)
	if bus_index >= 0:
		return bus_index
	AudioServer.add_bus()
	bus_index = AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus_index, MUSIC_BUS_NAME)
	return bus_index


func _apply_music_volume() -> void:
	var bus_index := _ensure_music_bus()
	var linear := float(music_volume_percent) / 100.0
	AudioServer.set_bus_mute(bus_index, music_volume_percent <= 0)
	AudioServer.set_bus_volume_db(bus_index, linear_to_db(maxf(linear, 0.0001)))


func _ensure_sfx_bus() -> int:
	var bus_index := AudioServer.get_bus_index(SFX_BUS_NAME)
	if bus_index >= 0:
		return bus_index
	AudioServer.add_bus()
	bus_index = AudioServer.bus_count - 1
	AudioServer.set_bus_name(bus_index, SFX_BUS_NAME)
	return bus_index


func _apply_sfx_volume() -> void:
	var bus_index := _ensure_sfx_bus()
	var linear := float(sfx_volume_percent) / 100.0
	AudioServer.set_bus_mute(bus_index, sfx_volume_percent <= 0)
	AudioServer.set_bus_volume_db(bus_index, linear_to_db(maxf(linear, 0.0001)))


func _apply_fullscreen_preference() -> void:
	if DisplayServer.get_name() == "headless":
		return
	# Browsers only allow fullscreen from a direct user gesture. Reflect the real
	# browser state at startup; the Settings button applies it on click.
	if OS.get_name() == "Web":
		fullscreen_enabled = is_fullscreen_active()
		return
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_FULLSCREEN
		if fullscreen_enabled
		else DisplayServer.WINDOW_MODE_WINDOWED
	)
	fullscreen_enabled = is_fullscreen_active()


func _on_viewport_size_changed() -> void:
	# Covers browser `fullscreenchange` (including Esc-to-exit) and native window
	# mode changes initiated outside the Settings panel.
	refresh_fullscreen_state.call_deferred()


func _commit_fullscreen_state(enabled: bool, force_emit: bool = false) -> void:
	var changed := fullscreen_enabled != enabled
	fullscreen_enabled = enabled
	_save_settings()
	if changed or force_emit:
		fullscreen_changed.emit(fullscreen_enabled)


func _load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(_settings_path()) != OK:
		return
	music_volume_percent = clampi(
		int(config.get_value("audio", "music_volume", DEFAULT_MUSIC_VOLUME)),
		0,
		100,
	)
	sfx_volume_percent = clampi(
		int(config.get_value("audio", "sfx_volume", DEFAULT_SFX_VOLUME)),
		0,
		100,
	)
	fullscreen_enabled = bool(config.get_value("display", "fullscreen", false))
	var saved_language := str(config.get_value("localization", "language", DEFAULT_LANGUAGE)).to_lower()
	language = saved_language if SUPPORTED_LANGUAGES.has(saved_language) else DEFAULT_LANGUAGE


func _save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value("audio", "music_volume", music_volume_percent)
	config.set_value("audio", "sfx_volume", sfx_volume_percent)
	config.set_value("display", "fullscreen", fullscreen_enabled)
	config.set_value("localization", "language", language)
	var error := config.save(_settings_path())
	if error != OK:
		push_warning("Could not save settings: %s" % error_string(error))


func _settings_path() -> String:
	var override := OS.get_environment("GAMEV1_SETTINGS_CONFIG_PATH").strip_edges()
	return override if not override.is_empty() else CONFIG_PATH
