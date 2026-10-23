# diet_network.gd (Autoload: DietNetwork)
extends Node

signal lobby_updated()

const PORT := 7001
const MIN_ONLINE_PLAYERS := 3
const MAX_PLAYERS := 6

var is_host: bool = false
var is_online: bool = false
var lobby_id: String = ""

# Danh sách thông tin các thành viên trong Lobby (Tối đa 6 người)
# Mỗi phần tử: {"peer_id": int, "name": String, "avatar": String, "ready": bool, "is_host": bool}
var lobby_slots: Array[Dictionary] = []

func start_offline() -> void:
	leave()
	is_online = false
	is_host = true
	lobby_id = "OFFLINE"
	lobby_slots = [{
		"peer_id": 1,
		"name": UserProfile.player_name,
		"avatar": UserProfile.avatar_path,
		"ready": true,
		"is_host": true
	}]

func host_game() -> Error:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_PLAYERS)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	is_host = true
	is_online = true
	lobby_id = UserProfile.encode_ip_to_lobby_id(UserProfile.get_local_lan_ip())

	lobby_slots = [{
		"peer_id": 1,
		"name": UserProfile.player_name,
		"avatar": UserProfile.avatar_path,
		"ready": true,
		"is_host": true
	}]

	if not multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.connect(_on_peer_connected)
	if not multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	lobby_updated.emit()
	return OK

func join_by_lobby_id(input_code: String) -> Error:
	leave()
	var target_ip := UserProfile.decode_lobby_id_to_ip(input_code)
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(target_ip, PORT)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	is_host = false
	is_online = true
	lobby_id = input_code.strip_edges().to_upper() if not input_code.strip_edges().is_empty() else "7F000001"

	if not multiplayer.connected_to_server.is_connected(_on_connected_to_server):
		multiplayer.connected_to_server.connect(_on_connected_to_server)
	if not multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	return OK

func leave() -> void:
	if multiplayer.has_multiplayer_peer():
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	is_host = false
	is_online = false
	lobby_slots.clear()

func _on_connected_to_server() -> void:
	# Ngay khi vào phòng, gửi Tên và Avatar của mình lên Host
	_rpc_register_player.rpc_id(1, UserProfile.player_name, UserProfile.avatar_path)

func _on_peer_connected(_id: int) -> void:
	pass # Chờ client gọi _rpc_register_player để nhận đủ tên và avatar

func _on_peer_disconnected(id: int) -> void:
	if is_host:
		for i in range(lobby_slots.size() - 1, -1, -1):
			if int(lobby_slots[i].get("peer_id", 0)) == id:
				lobby_slots.remove_at(i)
		_broadcast_lobby()

@rpc("any_peer", "call_remote", "reliable")
func _rpc_register_player(p_name: String, p_avatar: String) -> void:
	if not is_host:
		return
	var sender := multiplayer.get_remote_sender_id()
	for slot in lobby_slots:
		if int(slot.peer_id) == sender:
			slot.name = p_name
			slot.avatar = p_avatar
			_broadcast_lobby()
			return

	if lobby_slots.size() < MAX_PLAYERS:
		lobby_slots.append({
			"peer_id": sender,
			"name": p_name,
			"avatar": p_avatar,
			"ready": false,
			"is_host": false
		})
		_broadcast_lobby()

# Client bấm nút Sẵn sàng / Hủy sẵn sàng
func toggle_ready() -> void:
	if is_host:
		return
	_rpc_toggle_ready.rpc_id(1)

@rpc("any_peer", "call_remote", "reliable")
func _rpc_toggle_ready() -> void:
	if not is_host:
		return
	var sender := multiplayer.get_remote_sender_id()
	for slot in lobby_slots:
		if int(slot.peer_id) == sender:
			slot.ready = not bool(slot.ready)
			break
	_broadcast_lobby()

func _broadcast_lobby() -> void:
	lobby_updated.emit()
	if is_online and multiplayer.has_multiplayer_peer() and multiplayer.is_server():
		_rpc_sync_lobby.rpc(lobby_slots, lobby_id)

@rpc("authority", "call_remote", "reliable")
func _rpc_sync_lobby(slots: Array, host_lobby_id: String) -> void:
	lobby_slots.clear()
	for s in slots:
		if typeof(s) == TYPE_DICTIONARY:
			lobby_slots.append(s)
	if not host_lobby_id.is_empty():
		lobby_id = host_lobby_id
	lobby_updated.emit()

# Kiểm tra điều kiện để Host bắt đầu trận đấu (Đủ 3-6 người và tất cả thành viên đều đã Sẵn sàng)
func can_host_start_match() -> Dictionary:
	var count := lobby_slots.size()
	if count < MIN_ONLINE_PLAYERS:
		return {"ok": false, "reason": "⚠️ Cần tối thiểu 3 người chơi trong phòng! (Hiện có %d/6)" % count}
	for slot in lobby_slots:
		if not bool(slot.get("is_host", false)) and not bool(slot.get("ready", false)):
			return {"ok": false, "reason": "⚠️ Người chơi '%s' chưa bấm Sẵn sàng!" % String(slot.get("name", ""))}
	return {"ok": true, "reason": ""}

func request_start_match() -> void:
	if not is_host:
		return
	_rpc_enter_game.rpc()

@rpc("authority", "call_local", "reliable")
func _rpc_enter_game() -> void:
	get_tree().change_scene_to_file("res://diet_game.tscn")
