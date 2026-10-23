# diet_network.gd (Autoload: DietNetwork)
# Hỗ trợ WebRTC Peer-to-Peer trên Web (GitHub Pages) & Desktop
extends Node

signal lobby_updated()

const MIN_ONLINE_PLAYERS := 3
const MAX_PLAYERS := 6

# Sử dụng Public WebSocket Relay & Google STUN hoàn toàn miễn phí cho P2P Signaling
const SIGNALING_WSS_URL := "wss://broker.emqx.io:8084/mqtt"
const ICE_SERVERS := [
	{"urls": ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]}
]

var is_host: bool = false
var is_online: bool = false
var lobby_id: String = ""
var my_peer_id: int = 1

# Danh sách thông tin các thành viên trong Lobby (Tối đa 6 người)
var lobby_slots: Array[Dictionary] = []

var rtc_mp: WebRTCMultiplayerPeer = null
var _ws_sig: WebSocketPeer = null
var _ws_connected: bool = false
var _mqtt_subscribed: bool = false
var _next_assigned_id: int = 2
var _pending_join_request: bool = false

func _process(_delta: float) -> void:
	if rtc_mp:
		rtc_mp.poll()
	if _ws_sig:
		_poll_signaling_ws()

# ================= KHỞI TẠO OFFLINE / HOST / JOIN P2P =================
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
	rtc_mp = WebRTCMultiplayerPeer.new()
	var err := rtc_mp.create_server()
	if err != OK:
		return err

	multiplayer.multiplayer_peer = rtc_mp
	is_host = true
	is_online = true
	my_peer_id = 1
	_next_assigned_id = 2
	lobby_id = UserProfile.generate_random_lobby_id()

	lobby_slots = [{
		"peer_id": 1,
		"name": UserProfile.player_name,
		"avatar": UserProfile.avatar_path,
		"ready": true,
		"is_host": true
	}]

	_connect_multiplayer_signals()
	_start_signaling_connection()
	lobby_updated.emit()
	return OK

func join_by_lobby_id(input_code: String) -> Error:
	leave()
	var clean_code := input_code.strip_edges().to_upper()
	if clean_code.is_empty():
		return ERR_INVALID_PARAMETER

	is_host = false
	is_online = true
	lobby_id = clean_code
	# Tạo peer_id tạm ngẫu nhiên từ 2..999999 cho Client
	my_peer_id = randi_range(2, 999999)

	rtc_mp = WebRTCMultiplayerPeer.new()
	var err := rtc_mp.create_client(my_peer_id)
	if err != OK:
		return err

	multiplayer.multiplayer_peer = rtc_mp
	_connect_multiplayer_signals()
	_pending_join_request = true
	_start_signaling_connection()
	return OK

func leave() -> void:
	_ws_sig = null
	_ws_connected = false
	_mqtt_subscribed = false
	_pending_join_request = false
	if multiplayer.has_multiplayer_peer():
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	rtc_mp = null
	is_host = false
	is_online = false
	lobby_slots.clear()

func _connect_multiplayer_signals() -> void:
	if not multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.connect(_on_peer_connected)
	if not multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	if not multiplayer.connected_to_server.is_connected(_on_connected_to_server):
		multiplayer.connected_to_server.connect(_on_connected_to_server)

# ================= KÊNH BẮT TAY WEBRTC P2P (MQTT OVER WSS) =================
func _start_signaling_connection() -> void:
	_ws_sig = WebSocketPeer.new()
	_ws_sig.supported_protocols = PackedStringArray(["mqtt"])
	_ws_connected = false
	_mqtt_subscribed = false
	_ws_sig.connect_to_url(SIGNALING_WSS_URL)

func _get_room_topic() -> String:
	return "godot_diet_p2p_2026/" + lobby_id

func _poll_signaling_ws() -> void:
	_ws_sig.poll()
	var state := _ws_sig.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _ws_connected:
			_ws_connected = true
			_send_mqtt_connect()
		while _ws_sig.get_available_packet_count() > 0:
			var pkt := _ws_sig.get_packet()
			_parse_mqtt_packet(pkt)
	elif state == WebSocketPeer.STATE_CLOSED:
		_ws_sig = null

func _send_mqtt_connect() -> void:
	var client_id := "gd_" + str(my_peer_id) + "_" + str(randi() % 9999)
	var cid_bytes := client_id.to_utf8_buffer()
	var var_hdr := PackedByteArray([0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x04, 0x02, 0x00, 0x3C])
	var payload := PackedByteArray([cid_bytes.size() >> 8, cid_bytes.size() & 0xFF]) + cid_bytes
	var rem_len := var_hdr.size() + payload.size()
	var pkt := PackedByteArray([0x10]) + _encode_mqtt_len(rem_len) + var_hdr + payload
	_ws_sig.send(pkt)

func _send_mqtt_subscribe(topic: String) -> void:
	var t_bytes := topic.to_utf8_buffer()
	var body := PackedByteArray([0x00, 0x01, t_bytes.size() >> 8, t_bytes.size() & 0xFF]) + t_bytes + PackedByteArray([0x00])
	var pkt := PackedByteArray([0x82]) + _encode_mqtt_len(body.size()) + body
	_ws_sig.send(pkt)

func _send_signaling_msg(data: Dictionary) -> void:
	if not _ws_sig or _ws_sig.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	data["sender_id"] = my_peer_id
	var topic_bytes := _get_room_topic().to_utf8_buffer()
	var msg_bytes := JSON.stringify(data).to_utf8_buffer()
	var body := PackedByteArray([topic_bytes.size() >> 8, topic_bytes.size() & 0xFF]) + topic_bytes + msg_bytes
	var pkt := PackedByteArray([0x30]) + _encode_mqtt_len(body.size()) + body
	_ws_sig.send(pkt)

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
	if pkt_type == 2: # CONNACK -> Đăng ký lắng nghe Topic của Lobby ID
		_send_mqtt_subscribe(_get_room_topic())
	elif pkt_type == 9: # SUBACK -> Đã vào kênh phòng
		_mqtt_subscribed = true
		if _pending_join_request and not is_host:
			_pending_join_request = false
			# Báo cho Host biết có Client muốn kết nối P2P
			_send_signaling_msg({"type": "join_req", "target_id": 1})
	elif pkt_type == 3: # PUBLISH -> Nhận gói tin WebRTC SDP / ICE
		var idx := 1
		var mult := 1
		var rem_len := 0
		while idx < pkt.size():
			var b := pkt[idx]
			rem_len += (b & 127) * mult
			mult *= 128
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
				_handle_signaling_dict(parsed)

func _handle_signaling_dict(msg: Dictionary) -> void:
	var sender_id := int(msg.get("sender_id", 0))
	var target_id := int(msg.get("target_id", 0))
	if sender_id == my_peer_id or (target_id != 0 and target_id != my_peer_id):
		return

	var m_type := String(msg.get("type", ""))
	if m_type == "join_req" and is_host:
		if lobby_slots.size() >= MAX_PLAYERS:
			return
		var peer_conn := _create_rtc_peer_for(sender_id)
		peer_conn.create_offer()

	elif m_type == "offer" and not is_host:
		var peer_conn := _create_rtc_peer_for(1) # 1 luôn là Host
		peer_conn.set_remote_description("offer", String(msg.get("sdp", "")))

	elif m_type == "answer" and is_host:
		if rtc_mp.has_peer(sender_id):
			var peer_dict := rtc_mp.get_peer(sender_id)
			var conn: WebRTCPeerConnection = peer_dict["connection"]
			conn.set_remote_description("answer", String(msg.get("sdp", "")))

	elif m_type == "candidate":
		var peer_key := 1 if not is_host else sender_id
		if rtc_mp.has_peer(peer_key):
			var peer_dict := rtc_mp.get_peer(peer_key)
			var conn: WebRTCPeerConnection = peer_dict["connection"]
			conn.add_ice_candidate(
				String(msg.get("media", "")),
				int(msg.get("index", 0)),
				String(msg.get("name", ""))
			)

func _create_rtc_peer_for(remote_id: int) -> WebRTCPeerConnection:
	if rtc_mp.has_peer(remote_id):
		rtc_mp.remove_peer(remote_id)
	var conn := WebRTCPeerConnection.new()
	conn.initialize({"iceServers": ICE_SERVERS})
	conn.session_description_created.connect(func(type: String, sdp: String):
		conn.set_local_description(type, sdp)
		_send_signaling_msg({
			"type": type,
			"sdp": sdp,
			"target_id": remote_id
		})
	)
	conn.ice_candidate_created.connect(func(media: String, index: int, c_name: String):
		_send_signaling_msg({
			"type": "candidate",
			"media": media,
			"index": index,
			"name": c_name,
			"target_id": remote_id
		})
	)
	rtc_mp.add_peer(conn, remote_id)
	return conn

# ================= QUẢN LÝ LOBBY SAU KHI KẾT NỐI P2P THÀNH CÔNG =================
func _on_connected_to_server() -> void:
	_rpc_register_player.rpc_id(1, UserProfile.player_name, UserProfile.avatar_path)

func _on_peer_connected(id: int) -> void:
	if not is_host and id == 1:
		_rpc_register_player.rpc_id(1, UserProfile.player_name, UserProfile.avatar_path)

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
