# user_profile.gd
# Đăng ký trong Project Settings -> Globals (Autoload) với tên: UserProfile
extends Node

const SAVE_PATH := "user://user_profile.cfg"
const AVATAR_DIR := "res://sprite/character_avatar"

var player_name: String = "Người chơi"
var avatar_path: String = ""
var available_avatars: Array[String] = []

func _ready() -> void:
	_scan_avatars()
	load_profile()

func _scan_avatars() -> void:
	available_avatars.clear()
	var dir := DirAccess.open(AVATAR_DIR)
	if dir:
		dir.list_dir_begin()
		var file_name := dir.get_next()
		while file_name != "":
			if not dir.current_is_dir():
				# Hỗ trợ cả khi chạy trong Editor lẫn khi đã Export (.import / .remap)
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
	if not path.is_empty() and ResourceLoader.exists(path):
		return load(path)
	if not available_avatars.is_empty() and ResourceLoader.exists(available_avatars[0]):
		return load(available_avatars[0])
	return preload("res://icon.svg") if ResourceLoader.exists("res://icon.svg") else null

# ===== MÃ HÓA ĐỊA CHỈ IP THÀNH LOBBY ID (6-8 KÝ TỰ HEX) =====
func get_local_lan_ip() -> String:
	for ip in IP.get_local_addresses():
		if ip.begins_with("192.168.") or ip.begins_with("10.") or ip.begins_with("172."):
			return ip
	return "127.0.0.1"

func encode_ip_to_lobby_id(ip: String) -> String:
	var parts := ip.split(".")
	if parts.size() != 4:
		return "LOCAL1"
	var hex_id := ""
	for p in parts:
		hex_id += "%02X" % clampi(int(p), 0, 255)
	return hex_id

func decode_lobby_id_to_ip(code: String) -> String:
	var clean := code.strip_edges().to_upper()
	if clean.is_empty() or clean == "LOCAL" or clean == "LOCAL1" or clean == "7F000001":
		return "127.0.0.1"
	# Nếu người dùng nhập thẳng IP (có dấu chấm) thì vẫn hỗ trợ
	if clean.contains("."):
		return clean
	if clean.length() == 8:
		var octets: Array[String] = []
		for i in range(4):
			var hex_pair := clean.substr(i * 2, 2)
			if not hex_pair.is_valid_hex_number():
				return "127.0.0.1"
			octets.append(str(hex_pair.hex_to_int()))
		return ".".join(octets)
	return "127.0.0.1"
