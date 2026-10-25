# diet_network.gd (Autoload: DietNetwork)
# Kết nối trực tiếp qua WebSocket Pub/Sub — Chạy mượt 100% trên cả Editor, Web GitHub Pages & Điện thoại 4G
extends Node

signal lobby_updated()
signal game_packet_received(sender_id: int, packet: Dictionary)

const MIN_ONLINE_PLAYERS := 3
const MAX_PLAYERS := 6
const RELAY_WSS_URL := "wss://broker.emqx.io:8084/mqtt"

var is_host: bool = false
var is_online: bool = false
var lobby_id: String = ""
var my_peer_id: int = 1

var lobby_slots: Array[Dictionary] = []

var _ws: WebSocketPeer = null
var _ws_connected: bool = false
var _mqtt_subscribed: bool = false
var _pending_join_request: bool = false
var _join_retry_timer: float = 0.0
var _joined_successfully: bool = false
var _keepalive_timer: float = 0.0

func _process(delta: float) -> void:
	if _ws:
		_poll_ws(delta)

	# Nếu là Client đang xin vào phòng mà chưa nhận được phản hồi từ Host -> Tự động hỏi lại sau mỗi 1.5s
	if is_online and not is_host and _mqtt_subscribed and not _joined_successfully:
		_join_retry_timer -= delta
		if _join_retry_timer <= 0.0:
			_join_retry_timer = 1.5
			send_to_peer(1, {
				"net_cmd": "register_player",
				"name": UserProfile.player_name,
				"avatar": UserProfile.avatar_path
			})

# ================= KHỞI TẠO OFFLINE / HOST / JOIN =================
func start_offline() -> void:
	leave()
	is_online = false
	is_host = true
	my_peer_id = 1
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
	is_host = true
	is_online = true
	_joined_successfully = true
	my_peer_id = 1
	lobby_id = UserProfile.generate_random_lobby_id()

	lobby_slots = [{
		"peer_id": 1,
		"name": UserProfile.player_name,
		"avatar": UserProfile.avatar_path,
		"ready": true,
		"is_host": true
	}]

	_start_ws_connection()
	lobby_updated.emit()
	return OK

func join_by_lobby_id(input_code: String) -> Error:
	leave()
	var clean_code := input_code.strip_edges().to_upper()
	if clean_code.is_empty():
		return ERR_INVALID_PARAMETER

	is_host = false
	is_online = true
	_joined_successfully = false
	lobby_id = clean_code
	my_peer_id = randi_range(2, 999999)

	_pending_join_request = true
	_join_retry_timer = 0.2
	_start_ws_connection()
	return OK

func leave() -> void:
	if is_online and _mqtt_subscribed:
		send_to_all({"net_cmd": "peer_left", "left_id": my_peer_id})
	if _ws:
		_ws.close()
	_ws = null
	_ws_connected = false
	_mqtt_subscribed = false
	_pending_join_request = false
	_joined_successfully = false
	is_host = false
	is_online = false
	lobby_slots.clear()

# ================= GIAO TIẾP GÓI TIN QUA WEBSOCKET =================
# Gửi gói tin cho 1 người cụ thể (target_id = 1 là Host)
func send_to_peer(target_id: int, payload: Dictionary) -> void:
	payload["target_id"] = target_id
	_publish_dict(payload)

# Gửi gói tin cho tất cả mọi người trong phòng
func send_to_all(payload: Dictionary) -> void:
	payload["target_id"] = 0
	_publish_dict(payload)

func _start_ws_connection() -> void:
	_ws = WebSocketPeer.new()
	_ws.supported_protocols = PackedStringArray(["mqtt"])
	_ws_connected = false
	_mqtt_subscribed = false
	_ws.connect_to_url(RELAY_WSS_URL)

func _get_room_topic() -> String:
	return "godot_diet_room_2026/" + lobby_id

func _poll_ws(delta: float) -> void:
	_ws.poll()
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _ws_connected:
			_ws_connected = true
			_send_mqtt_connect()
		_keepalive_timer += delta
		if _keepalive_timer >= 15.0:
			_keepalive_timer = 0.0
			_ws.send(PackedByteArray([0xC0, 0x00]))
		while _ws.get_available_packet_count() > 0:
			var pkt := _ws.get_packet()
			_parse_mqtt_packet(pkt)
	elif state == WebSocketPeer.STATE_CLOSED:
		if is_online:
			_start_ws_connection()

func _send_mqtt_connect() -> void:
	var client_id := "gd_" + str(my_peer_id) + "_" + str(randi() % 99999)
	var cid_bytes := client_id.to_utf8_buffer()
	var var_hdr := PackedByteArray([0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x04, 0x02, 0x00, 0x3C])
	var payload := PackedByteArray([cid_bytes.size() >> 8, cid_bytes.size() & 0xFF]) + cid_bytes
	var rem_len := var_hdr.size() + payload.size()
	var pkt := PackedByteArray([0x10]) + _encode_mqtt_len(rem_len) + var_hdr + payload
	_ws.send(pkt)

func _send_mqtt_subscribe(topic: String) -> void:
	var t_bytes := topic.to_utf8_buffer()
	var body := PackedByteArray([0x00, 0x01, t_bytes.size() >> 8, t_bytes.size() & 0xFF]) + t_bytes + PackedByteArray([0x00])
	var pkt := PackedByteArray([0x82]) + _encode_mqtt_len(body.size()) + body
	_ws.send(pkt)

func _publish_dict(data: Dictionary) -> void:
	if not _ws or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	data["sender_id"] = my_peer_id
	var topic_bytes := _get_room_topic().to_utf8_buffer()
	var msg_bytes := JSON.stringify(data).to_utf8_buffer()
	var body := PackedByteArray([topic_bytes.size() >> 8, topic_bytes.size() & 0xFF]) + topic_bytes + msg_bytes
	var pkt := PackedByteArray([0x30]) + _encode_mqtt_len(body.size()) + body
	_ws.send(pkt)

func _encode_mqtt_len(length: int) -> PackedByteArray:
	var res := PackedByteArray()
	var x := length
	while true:
		var encoded_byte := x % 128
		x = x / 128
		if x > 0:
			encoded_byte = encoded_byte | 128
		res.append(encoded_byte)
		if x <= 0:
			break
	return res

func _parse_mqtt_packet(pkt: PackedByteArray) -> void:
	if pkt.size() < 2:
		return
	var pkt_type := (pkt[0] & 0xF0) >> 4
	if pkt_type == 2:
		_send_mqtt_subscribe(_get_room_topic())
	elif pkt_type == 9:
		_mqtt_subscribed = true
		if _pending_join_request and not is_host:
			_pending_join_request = false
			_join_retry_timer = 1.5
			send_to_peer(1, {
				"net_cmd": "register_player",
				"name": UserProfile.player_name,
				"avatar": UserProfile.avatar_path
			})
	elif pkt_type == 3:
		var idx := 1
		while idx < pkt.size():
			var b := pkt[idx]
			idx += 1
			if (b & 128) == 0:
				break
		if idx + 2 > pkt.size():
			return
		var topic_len := (pkt[idx] << 8) | pkt[idx + 1]
		var payload_start := idx + 2 + topic_len
		if payload_start <= pkt.size():
			var json_str := pkt.slice(payload_start).get_string_from_utf8()
			var parsed = JSON.parse_string(json_str)
			if typeof(parsed) == TYPE_DICTIONARY:
				_handle_incoming_packet(parsed)

func _handle_incoming_packet(msg: Dictionary) -> void:
	var sender_id := int(msg.get("sender_id", 0))
	var target_id := int(msg.get("target_id", 0))
	if sender_id == my_peer_id or (target_id != 0 and target_id != my_peer_id):
		return

	var cmd := String(msg.get("net_cmd", ""))
	match cmd:
		"register_player":
			if is_host:
				_register_player_on_host(sender_id, String(msg.get("name", "Player")), String(msg.get("avatar", "")))
		"sync_lobby":
			if not is_host:
				_joined_successfully = true
				lobby_slots.clear()
				for s in msg.get("slots", []):
					if typeof(s) == TYPE_DICTIONARY:
						lobby_slots.append(s)
				lobby_updated.emit()
		"toggle_ready":
			if is_host:
				for slot in lobby_slots:
					if int(slot.get("peer_id", 0)) == sender_id:
						slot.ready = not bool(slot.ready)
						break
				_broadcast_lobby()
		"peer_left":
			if is_host:
				var left_id := int(msg.get("left_id", 0))
				for i in range(lobby_slots.size() - 1, -1, -1):
					if int(lobby_slots[i].get("peer_id", 0)) == left_id:
						lobby_slots.remove_at(i)
				_broadcast_lobby()
		"enter_game":
			get_tree().change_scene_to_file("res://diet_game.tscn")
		"return_to_lobby":
			if not is_host:
				lobby_slots.clear()
				for s in msg.get("slots", []):
					if typeof(s) == TYPE_DICTIONARY:
						lobby_slots.append(s)
				lobby_updated.emit()
			get_tree().change_scene_to_file("res://diet_lobby.tscn")
		"game_msg":
			game_packet_received.emit(sender_id, msg)

func _register_player_on_host(sender: int, p_name: String, p_avatar: String) -> void:
	for slot in lobby_slots:
		if int(slot.get("peer_id", 0)) == sender:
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

func toggle_ready() -> void:
	if is_host:
		return
	send_to_peer(1, {"net_cmd": "toggle_ready"})

func _broadcast_lobby() -> void:
	lobby_updated.emit()
	if is_online and is_host:
		send_to_all({
			"net_cmd": "sync_lobby",
			"slots": lobby_slots
		})

func can_host_start_match() -> Dictionary:
	var count := lobby_slots.size()
	if count < MIN_ONLINE_PLAYERS:
		return {"ok": false, "reason": "[!!] Cần tối thiểu 3 người chơi trong phòng! (Hiện có %d/6)" % count}
	for slot in lobby_slots:
		if not bool(slot.get("is_host", false)) and not bool(slot.get("ready", false)):
			return {"ok": false, "reason": "[!!] Người chơi '%s' chưa bấm Sẵn sàng!" % String(slot.get("name", ""))}
	return {"ok": true, "reason": ""}

func request_start_match() -> void:
	if not is_host:
		return
	send_to_all({"net_cmd": "enter_game"})
	get_tree().change_scene_to_file("res://diet_game.tscn")

func return_to_lobby() -> void:
	if is_online:
		if is_host:
			for slot in lobby_slots:
				slot["ready"] = bool(slot.get("is_host", false))
			send_to_all({
				"net_cmd": "return_to_lobby",
				"slots": lobby_slots
			})
			get_tree().change_scene_to_file("res://diet_lobby.tscn")
	else:
		get_tree().change_scene_to_file("res://diet_lobby.tscn")
