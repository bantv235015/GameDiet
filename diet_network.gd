# diet_network.gd (Autoload: DietNetwork)
# Kết nối Hybrid: WebRTC DataChannel P2P trực tiếp (< 2ms trên LAN Wi-Fi) + WebSocket MQTT Signaling/Fallback
extends Node

signal lobby_updated()
signal game_packet_received(sender_id: int, packet: Dictionary)

const MIN_ONLINE_PLAYERS := 3
const MAX_PLAYERS := 6
const RELAY_WSS_URL := "wss://broker.emqx.io:8084/mqtt"

const ICE_SERVERS := {
	"iceServers": [
		{
			"urls": [
				"stun:stun.l.google.com:19302",
				"stun:stun1.l.google.com:19302",
				"stun:stun2.l.google.com:19302",
				"stun:stun.cloudflare.com:3478"
			]
		},
		{
			"urls": [
				"turn:openrelay.metered.ca:80",
				"turn:openrelay.metered.ca:443",
				"turn:openrelay.metered.ca:443?transport=tcp"
			],
			"username": "openrelayproject",
			"credential": "openrelayproject"
		}
	]
}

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

# Quản lý các kết nối P2P WebRTC: remote_peer_id -> { "conn": WebRTCPeerConnection, "channel": WebRTCDataChannel, "remote_set": bool, "pending_ice": Array }
var _rtc_peers: Dictionary = {}

func _process(delta: float) -> void:
	if _ws:
		_poll_ws(delta)

	if is_online and not _rtc_peers.is_empty():
		_poll_webrtc()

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

func is_p2p_connected(target_id: int = 1) -> bool:
	if not _rtc_peers.has(target_id):
		return false
	var ch: WebRTCDataChannel = _rtc_peers[target_id].get("channel")
	return ch != null and ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN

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
	if is_online and (_mqtt_subscribed or not _rtc_peers.is_empty()):
		send_to_all({"net_cmd": "peer_left", "left_id": my_peer_id})
	_close_all_webrtc_peers()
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

func force_leave(position: int) -> void:
	if is_host:
		var target_id = lobby_slots[position].peer_id
		_close_webrtc_peer(target_id)
		for i in range(lobby_slots.size() - 1, -1, -1):
			if int(lobby_slots[i].get("peer_id", 0)) == target_id:
				lobby_slots.remove_at(i)
		_broadcast_lobby()
		send_to_peer(target_id, {"net_cmd": "forced_leave"})

# ================= GIAO TIẾP GÓI TIN (ƯU TIÊN WEBRTC P2P -> FALLBACK MQTT) =================
# Gửi gói tin cho 1 người cụ thể (target_id = 1 là Host)
func send_to_peer(target_id: int, payload: Dictionary) -> void:
	payload["target_id"] = target_id
	payload["sender_id"] = my_peer_id
	# 1. Ưu tiên gửi trực tiếp qua kênh P2P WebRTC DataChannel nếu đã thông suốt
	if _send_via_webrtc(target_id, payload):
		return
	# 2. Nếu WebRTC đang bắt tay hoặc chưa mở -> gửi qua Topic MQTT riêng của target_id
	_publish_dict(payload, _get_room_topic() + "/peer_" + str(target_id))

# Gửi gói tin cho tất cả mọi người trong phòng
func send_to_all(payload: Dictionary) -> void:
	payload["target_id"] = 0
	payload["sender_id"] = my_peer_id
	if is_host:
		var any_fallback_needed := false
		for slot in lobby_slots:
			var pid := int(slot.get("peer_id", 0))
			if pid != 0 and pid != my_peer_id:
				if not _send_via_webrtc(pid, payload):
					any_fallback_needed = true
		if any_fallback_needed:
			_publish_dict(payload, _get_room_topic() + "/all")
	else:
		if not _send_via_webrtc(1, payload):
			_publish_dict(payload, _get_room_topic() + "/all")

# ================= QUẢN LÝ KẾT NỐI P2P WEBRTC DATACHANNEL =================
func _setup_webrtc_peer(remote_id: int, is_offerer: bool) -> bool:
	_close_webrtc_peer(remote_id)

	var conn := WebRTCPeerConnection.new()
	var err := conn.initialize(ICE_SERVERS)
	if err != OK:
		# Nếu chạy trên Editor máy tính chưa cài plugin webrtc-native thì tự động dùng MQTT
		return false

	# Tạo kênh truyền dữ liệu P2P đối xứng (negotiated = true) giúp giảm thời gian bắt tay
	var channel := conn.create_data_channel("diet_p2p", {"negotiated": true, "id": 1})
	if channel == null:
		return false

	conn.session_description_created.connect(_on_webrtc_sdp_created.bind(remote_id))
	conn.ice_candidate_created.connect(_on_webrtc_ice_created.bind(remote_id))

	_rtc_peers[remote_id] = {
		"conn": conn,
		"channel": channel,
		"remote_set": false,
		"pending_ice": []
	}

	if is_offerer:
		conn.create_offer()
	return true

func _on_webrtc_sdp_created(type: String, sdp: String, remote_id: int) -> void:
	if not _rtc_peers.has(remote_id):
		return
	var peer_info: Dictionary = _rtc_peers[remote_id]
	var conn: WebRTCPeerConnection = peer_info.conn
	conn.set_local_description(type, sdp)

	# Gửi SDP Offer/Answer qua kênh Signaling MQTT
	_publish_dict({
		"net_cmd": "webrtc_sdp",
		"target_id": remote_id,
		"sdp_type": type,
		"sdp": sdp
	}, _get_room_topic() + "/peer_" + str(remote_id))

func _on_webrtc_ice_created(media: String, index: int, sdp_name: String, remote_id: int) -> void:
	if not _rtc_peers.has(remote_id):
		return
	# Gửi ICE Candidate (bao gồm cả IP LAN Wi-Fi nội bộ) qua kênh Signaling MQTT
	_publish_dict({
		"net_cmd": "webrtc_ice",
		"target_id": remote_id,
		"media": media,
		"index": index,
		"name": sdp_name
	}, _get_room_topic() + "/peer_" + str(remote_id))

func _handle_webrtc_signaling(sender_id: int, cmd: String, msg: Dictionary) -> void:
	if cmd == "webrtc_sdp":
		var sdp_type := String(msg.get("sdp_type", ""))
		var sdp := String(msg.get("sdp", ""))
		if sdp_type == "offer":
			# Chỉ tạo Peer mới nếu chưa tồn tại (tránh xóa nhầm pending_ice đã đến trước Offer)
			if not _rtc_peers.has(sender_id) or bool(_rtc_peers[sender_id].get("remote_set", false)):
				if not _setup_webrtc_peer(sender_id, false):
					return
		if not _rtc_peers.has(sender_id):
			return
		var peer_info: Dictionary = _rtc_peers[sender_id]
		var conn: WebRTCPeerConnection = peer_info.conn
		conn.set_remote_description(sdp_type, sdp)
		peer_info["remote_set"] = true

		# Nạp các ICE Candidate đã đến sớm trong lúc chờ SDP
		var pending: Array = peer_info.pending_ice
		for ice in pending:
			conn.add_ice_candidate(ice.media, ice.index, ice.name)
		pending.clear()

	elif cmd == "webrtc_ice":
		var media := String(msg.get("media", ""))
		var index := int(msg.get("index", 0))
		var sdp_name := String(msg.get("name", ""))
		if not _rtc_peers.has(sender_id):
			if not is_host:
				if not _setup_webrtc_peer(sender_id, false):
					return
			else:
				return
		var peer_info: Dictionary = _rtc_peers[sender_id]
		if bool(peer_info.remote_set):
			var conn: WebRTCPeerConnection = peer_info.conn
			conn.add_ice_candidate(media, index, sdp_name)
		else:
			peer_info.pending_ice.append({"media": media, "index": index, "name": sdp_name})

func _poll_webrtc() -> void:
	for remote_id in _rtc_peers.keys():
		var peer_info: Dictionary = _rtc_peers[remote_id]
		var conn: WebRTCPeerConnection = peer_info.conn
		var channel: WebRTCDataChannel = peer_info.channel
		if conn == null:
			continue

		conn.poll()
		var c_state := conn.get_connection_state()
		if c_state == WebRTCPeerConnection.STATE_FAILED or c_state == WebRTCPeerConnection.STATE_CLOSED:
			_close_webrtc_peer(remote_id)
			continue

		if channel and channel.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
			while channel.get_available_packet_count() > 0:
				var pkt_bytes := channel.get_packet()
				var json_str := pkt_bytes.get_string_from_utf8()
				var parsed = JSON.parse_string(json_str)
				if typeof(parsed) == TYPE_DICTIONARY:
					_handle_incoming_packet(parsed)

func _send_via_webrtc(target_id: int, payload: Dictionary) -> bool:
	if not _rtc_peers.has(target_id):
		return false
	var peer_info: Dictionary = _rtc_peers[target_id]
	var channel: WebRTCDataChannel = peer_info.channel
	if channel == null or channel.get_ready_state() != WebRTCDataChannel.STATE_OPEN:
		return false
	var msg_bytes := JSON.stringify(payload).to_utf8_buffer()
	var err := channel.put_packet(msg_bytes)
	return err == OK

func _close_webrtc_peer(remote_id: int) -> void:
	if not _rtc_peers.has(remote_id):
		return
	var peer_info: Dictionary = _rtc_peers[remote_id]
	var channel: WebRTCDataChannel = peer_info.get("channel")
	var conn: WebRTCPeerConnection = peer_info.get("conn")
	if channel:
		channel.close()
	if conn:
		conn.close()
	_rtc_peers.erase(remote_id)

func _close_all_webrtc_peers() -> void:
	for remote_id in _rtc_peers.keys():
		_close_webrtc_peer(remote_id)
	_rtc_peers.clear()

# ================= KÊNH SIGNALING & FALLBACK WEBSOCKET MQTT =================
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

func _send_mqtt_subscribe(topic: String, packet_id: int = 1) -> void:
	var t_bytes := topic.to_utf8_buffer()
	var body := PackedByteArray([
		(packet_id >> 8) & 0xFF,
		packet_id & 0xFF,
		t_bytes.size() >> 8,
		t_bytes.size() & 0xFF
	]) + t_bytes + PackedByteArray([0x00])
	var pkt := PackedByteArray([0x82]) + _encode_mqtt_len(body.size()) + body
	_ws.send(pkt)

func _publish_dict(data: Dictionary, custom_topic: String = "") -> void:
	if not _ws or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	data["sender_id"] = my_peer_id
	var topic_str := custom_topic if not custom_topic.is_empty() else (_get_room_topic() + "/all")
	var topic_bytes := topic_str.to_utf8_buffer()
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
	var offset := 0
	while offset + 2 <= pkt.size():
		var pkt_type := (pkt[offset] & 0xF0) >> 4
		var idx := offset + 1
		var rem_len := 0
		var multiplier := 1

		while idx < pkt.size():
			var b := pkt[idx]
			rem_len += (b & 127) * multiplier
			multiplier *= 128
			idx += 1
			if (b & 128) == 0:
				break

		var packet_end := idx + rem_len
		if packet_end > pkt.size():
			break

		if pkt_type == 2:
			# Tách riêng 2 Topic: Kênh chung của phòng (/all) và Kênh cá nhân (/peer_<id>)
			_send_mqtt_subscribe(_get_room_topic() + "/all", 1)
			_send_mqtt_subscribe(_get_room_topic() + "/peer_" + str(my_peer_id), 2)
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
			if idx + 2 <= packet_end:
				var topic_len := (pkt[idx] << 8) | pkt[idx + 1]
				var payload_start := idx + 2 + topic_len
				if payload_start <= packet_end:
					var json_str := pkt.slice(payload_start, packet_end).get_string_from_utf8()
					var parsed = JSON.parse_string(json_str)
					if typeof(parsed) == TYPE_DICTIONARY:
						_handle_incoming_packet(parsed)

		offset = packet_end

func _handle_incoming_packet(msg: Dictionary) -> void:
	var sender_id := int(msg.get("sender_id", 0))
	var target_id := int(msg.get("target_id", 0))
	if sender_id == my_peer_id or (target_id != 0 and target_id != my_peer_id):
		return

	var cmd := String(msg.get("net_cmd", ""))
	if cmd == "webrtc_sdp" or cmd == "webrtc_ice":
		_handle_webrtc_signaling(sender_id, cmd, msg)
		return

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
				_close_webrtc_peer(left_id)
				for i in range(lobby_slots.size() - 1, -1, -1):
					if int(lobby_slots[i].get("peer_id", 0)) == left_id:
						lobby_slots.remove_at(i)
				_broadcast_lobby()
		"enter_game":
			get_tree().change_scene_to_file("res://diet_game.tscn")
		"forced_leave":
			get_tree().change_scene_to_file("res://diet_menu.tscn")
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
			if not _rtc_peers.has(sender):
				_setup_webrtc_peer(sender, true)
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
		# Khởi tạo kết nối P2P WebRTC trực tiếp tới Client vừa vào phòng
		_setup_webrtc_peer(sender, true)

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
		get_tree().change_scene_to_file("res://diet_menu.tscn")
