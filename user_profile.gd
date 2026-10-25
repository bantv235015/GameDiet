# user_profile.gd (Autoload: UserProfile)
extends Node

const SAVE_PATH := "user://user_profile.cfg"
const AVATAR_DIR := "res://sprite/character_avatar"

var player_name: String = "Người chơi"
var avatar_path: String = ""
var available_avatars: Array[String] = []
var _avatar_cache: Dictionary = {}

func _ready() -> void:
	_scan_avatars()
	load_profile()

func _scan_avatars() -> void:
	available_avatars.clear()
	# 1. Dùng ResourceLoader.list_directory (Chuẩn cho bản Export Web trên Godot 4.4+)
	if ResourceLoader.has_method("list_directory"):
		var files: PackedStringArray = ResourceLoader.list_directory(AVATAR_DIR)
		for f in files:
			var ext := f.get_extension().to_lower()
			if ext in ["png", "jpg", "jpeg", "webp", "svg"]:
				var full_path := AVATAR_DIR + "/" + f
				if not available_avatars.has(full_path):
					available_avatars.append(full_path)

	# 2. Dự phòng bằng DirAccess khi chạy trong Editor
	if available_avatars.is_empty():
		var dir := DirAccess.open(AVATAR_DIR)
		if dir:
			dir.list_dir_begin()
			var file_name := dir.get_next()
			while file_name != "":
				if not dir.current_is_dir():
					var clean_name := file_name.replace(".import", "").replace(".remap", "")
					var ext := clean_name.get_extension().to_lower()
					if ext in ["png", "jpg", "jpeg", "webp", "svg"]:
						var full_path := AVATAR_DIR + "/" + clean_name
						if not available_avatars.has(full_path):
							available_avatars.append(full_path)
				file_name = dir.get_next()
			dir.list_dir_end()

	available_avatars.sort()
	if avatar_path.is_empty() and not available_avatars.is_empty():
		avatar_path = available_avatars[0]

func save_profile(new_name: String, new_avatar: String) -> void:
	if not new_name.strip_edges().is_empty():
		player_name = new_name.strip_edges()
	if not new_avatar.is_empty():
		avatar_path = new_avatar
	var cfg := ConfigFile.new()
	cfg.set_value("profile", "name", player_name)
	cfg.set_value("profile", "avatar", avatar_path)
	cfg.save(SAVE_PATH)

func load_profile() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		player_name = String(cfg.get_value("profile", "name", "Player_" + str(randi() % 900 + 100)))
		avatar_path = String(cfg.get_value("profile", "avatar", ""))
	else:
		player_name = "Player_" + str(randi() % 900 + 100)
	if (avatar_path.is_empty() or not ResourceLoader.exists(avatar_path)) and not available_avatars.is_empty():
		avatar_path = available_avatars[0]

func get_avatar_texture(path: String) -> Texture2D:
	if _avatar_cache.has(path):
		return _avatar_cache[path]
	if not path.is_empty() and ResourceLoader.exists(path):
		var tex: Texture2D = load(path)
		_avatar_cache[path] = tex
		return tex
	if not available_avatars.is_empty() and ResourceLoader.exists(available_avatars[0]):
		var fallback: Texture2D = load(available_avatars[0])
		_avatar_cache[path] = fallback
		return fallback
	return preload("res://icon.svg") if ResourceLoader.exists("res://icon.svg") else null

# Sinh mã phòng P2P ngẫu nhiên gồm 6 ký tự dễ nhập trên cả máy tính lẫn điện thoại
func generate_random_lobby_id() -> String:
	const CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	var code := ""
	for _i in range(6):
		code += CHARS[randi() % CHARS.length()]
	return code
