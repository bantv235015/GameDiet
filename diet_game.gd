# diet_game.gd
extends Node2D

@onready var gm: DietGameManager = $DietGameManager
@onready var all_seat_nodes: Array[DietPlayer] = [
	$PlayersContainer/Player1,
	$PlayersContainer/Player2,
	$PlayersContainer/Player3,
	$PlayersContainer/Player4,
	$PlayersContainer/Player5,
	$PlayersContainer/Player6
]
@onready var deck_zone: Node2D = $DeckZone
@onready var deck_info_label: Label = $DeckZone/DeckInfoLabel
@onready var unbeaten_zone: Node2D = $UnbeatenZone
@onready var unbeaten_container: Node2D = $UnbeatenZone/CardsContainer
@onready var beaten_zone: Node2D = $BeatenZone
@onready var beaten_container: Node2D = $BeatenZone/CardsContainer
@onready var discard_pile: Node2D = $DiscardPile
@onready var discard_label: Label = $DiscardPile/DiscardLabel

@onready var status_label: Label = $UI/StatusLabel
@onready var btn_danh_gui: Button = $UI/BtnDanhGui
@onready var btn_chan: Button = $UI/BtnChan
@onready var btn_thoi: Button = $UI/BtnThoi
@onready var btn_be: Button = $UI/BtnBe

var active_players: Array[DietPlayer] = []
var _prev_queue_count: int = 0
var _prev_stack_count: int = 0

# Khoảng cách hẹp chỉ đủ nhìn rõ góc hiển thị giá trị và chất của lá bài
const COMPACT_OFFSET_X := 28.0
const PAIR_DEFEND_OFFSET := Vector2(18.0, 14.0)
const PAIR_GROUP_STEP_X := 46.0

func _ready() -> void:
	var is_host := true
	var my_id := 1

	if DietNetwork.is_online and multiplayer.has_multiplayer_peer():
		is_host = DietNetwork.is_host if DietNetwork.is_online else true
		my_id = DietNetwork.my_peer_id if DietNetwork.is_online else 1

	var player_count := 4
	if DietNetwork.is_online:
		# Online: KHÔNG tự động thêm Bot, có bao nhiêu người kết nối thì bấy nhiêu ghế (3..6)
		player_count = clampi(DietNetwork.lobby_slots.size(), 3, 6)
	else:
		# Offline: 1 người chơi + 3 Bot = 4 ghế
		player_count = 4

	active_players.clear()
	for i in range(all_seat_nodes.size()):
		if i < player_count:
			all_seat_nodes[i].visible = true
			active_players.append(all_seat_nodes[i])
		else:
			all_seat_nodes[i].visible = false

	gm.setup(active_players, is_host)
	gm.state_synced.connect(_on_state_synced)
	gm.status_message.connect(_on_status_message)

	if is_host:
		_configure_seats_on_host(my_id)
		_position_zones_and_seats()
		if DietNetwork.is_online:
			await get_tree().create_timer(0.6).timeout
		gm.start_game()
	else:
		_on_status_message("Đang chờ chủ phòng chia bài...")
		gm.notify_client_ready()

func _configure_seats_on_host(my_id: int) -> void:
	if DietNetwork.is_online and not DietNetwork.lobby_slots.is_empty():
		var slots = DietNetwork.lobby_slots
		for i in range(active_players.size()):
			var p := active_players[i]
			var s: Dictionary = slots[i]
			var pid := int(s.get("peer_id", 0))
			p.is_bot = false
			p.peer_id = pid
			p.is_local = (pid == my_id)
			p.player_name = String(s.get("name", "Player %d" % (i + 1)))
			p.set_avatar(String(s.get("avatar", "")))
	else:
		# Chế độ Offline: lấy Tên & Avatar của người dùng từ UserProfile, còn 3 Bot lấy ngẫu nhiên Avatar trong thư mục
		active_players[0].is_bot = false
		active_players[0].peer_id = 1
		active_players[0].is_local = true
		active_players[0].player_name = UserProfile.player_name
		active_players[0].set_avatar(UserProfile.avatar_path)

		var av_list = UserProfile.available_avatars
		for i in range(1, 4):
			active_players[i].is_bot = true
			active_players[i].peer_id = -(i + 1)
			active_players[i].is_local = false
			active_players[i].player_name = "Bot %d" % i
			if not av_list.is_empty():
				active_players[i].set_avatar(av_list[i % av_list.size()])
				
# Định vị bài của tôi, vùng Bài Đã Diệt, vùng Bài Chưa Diệt và các đối thủ
func _position_zones_and_seats() -> void:
	var vp := get_viewport_rect().size
	var center := vp / 2.0

	## 1. Đặt vị trí Vùng Bài Đã Diệt: ở phía BÊN PHẢI, BÊN TRÊN bài của tôi
	#beaten_zone.position = Vector2(center.x + 115.0, vp.y - 255.0)
#
	## 2. Đặt vị trí Vùng Bài Chưa Diệt: ở góc BÊN TRÁI, BÊN TRÊN của vùng Bài Đã Diệt
	#unbeaten_zone.position = Vector2(center.x - 165.0, vp.y - 345.0)
#
	## 3. Đặt vị trí Bài Bốc và Discard Pile cân đối bên trong bàn
	#deck_zone.position = Vector2(235.0, center.y - 80.0)
	#discard_pile.position = Vector2(vp.x - 235.0, center.y - 80.0)

	# 4. Sắp xếp ghế đối xứng quanh tâm bàn
	var my_idx := gm.get_local_player_idx()
	if my_idx < 0:
		my_idx = 0

	var n := active_players.size()
	var presets := _get_seat_presets(n, vp, center)

	for i in range(n):
		var rel := (i - my_idx + n) % n
		var p := active_players[i]
		p.position = presets[rel].pos
		p.seat_pos = presets[rel].seat_type
		p.show_bai(gm.trump_kind)
		
func _get_seat_presets(n: int, vp: Vector2, center: Vector2) -> Array:
	var margin_x := 100.0 # Cách lề trái & lề phải đúng 175px (đối xứng qua center.x)
	var margin_y := 100.0 # Cách lề trên & lề dưới đúng 135px (đối xứng qua center.y)

	var bottom := {"pos": Vector2(center.x, vp.y - margin_y), "seat_type": DietPlayer.SeatPos.BOTTOM}
	var right := {"pos": Vector2(vp.x - margin_x, center.y), "seat_type": DietPlayer.SeatPos.RIGHT}
	var top := {"pos": Vector2(center.x, margin_y), "seat_type": DietPlayer.SeatPos.TOP}
	var left := {"pos": Vector2(margin_x, center.y), "seat_type": DietPlayer.SeatPos.LEFT}
	var top_right := {"pos": Vector2(center.x + 250.0, margin_y + 10.0), "seat_type": DietPlayer.SeatPos.TOP_RIGHT}
	var top_left := {"pos": Vector2(center.x - 250.0, margin_y + 10.0), "seat_type": DietPlayer.SeatPos.TOP_LEFT}

	match n:
		3: return [bottom, right, left]
		4: return [bottom, right, top, left]
		5: return [bottom, right, top_right, top_left, left]
		6: return [bottom, right, top_right, top, top_left, left]
	return [bottom, right, top, left]
	
# ================= VẼ TRẠNG THÁI BÀN CHƠI =================
func _on_state_synced(pub: Dictionary) -> void:
	var server_player_count := int(pub.get("player_count", active_players.size()))
	update_active_seats_count(server_player_count)

	_position_zones_and_seats()
	_render_unbeaten_queue(pub.get("hit_queue", []))
	_render_beaten_stack(pub.get("beaten_stack", []))
	_render_deck_and_discard(pub)
	_update_player_badges_and_buttons(pub)
	
func _render_unbeaten_queue(queue_data: Array) -> void:
	for child in unbeaten_container.get_children():
		child.queue_free()

	for i in range(queue_data.size()):
		var d: Dictionary = queue_data[i]
		if d == null or typeof(d) != TYPE_DICTIONARY:
			continue
		var c: Card = preload("res://card.tscn").instantiate()
		unbeaten_container.add_child(c)
		c.setup(int(d.get("value", 3)), String(d.get("kind", "D")), true)
		c.interactable = false
		# Thu nhỏ bài khi đặt trên bàn (0.75x so với 1.0x trên tay)
		c.base_scale = Vector2(0.75, 0.75)
		c.scale = c.base_scale

		var target_pos := Vector2(i * COMPACT_OFFSET_X, 0)
		c.base_pos = target_pos
		c.base_z_index = i
		c.z_index = i

		if i >= _prev_queue_count:
			# Lấy đúng vị trí ghế của người chơi đã đánh/gửi lá bài này
			var from_idx := int(d.get("from_player", gm.turn_starter_idx))
			var spawn_global := unbeaten_container.global_position
			if from_idx >= 0 and from_idx < active_players.size():
				spawn_global = active_players[from_idx].global_position
			var delay := (i - _prev_queue_count) * 0.12
			c.play_slam_animation(spawn_global, target_pos, delay)
		else:
			c.position = target_pos

	_prev_queue_count = queue_data.size()
	
func _render_beaten_stack(stack_data: Array) -> void:
	for child in beaten_container.get_children():
		child.queue_free()

	var def_idx := gm.defender_idx
	var def_global := beaten_container.global_position
	if def_idx >= 0 and def_idx < active_players.size():
		def_global = active_players[def_idx].global_position

	for i in range(stack_data.size()):
		var pair: Dictionary = stack_data[i]
		if pair == null or typeof(pair) != TYPE_DICTIONARY:
			continue
		var atk: Dictionary = pair.get("attack", {})
		var def: Dictionary = pair.get("defend", {})
		var base_x := i * PAIR_GROUP_STEP_X

		var c_atk: Card = preload("res://card.tscn").instantiate()
		beaten_container.add_child(c_atk)
		c_atk.setup(int(atk.get("value", 3)), String(atk.get("kind", "D")), true)
		c_atk.interactable = false
		c_atk.base_scale = Vector2(0.75, 0.75)
		c_atk.scale = c_atk.base_scale
		c_atk.base_pos = Vector2(base_x, 0)
		c_atk.position = c_atk.base_pos
		c_atk.base_z_index = i * 2
		c_atk.z_index = i * 2

		var c_def: Card = preload("res://card.tscn").instantiate()
		beaten_container.add_child(c_def)
		c_def.setup(int(def.get("value", 3)), String(def.get("kind", "D")), true)
		c_def.interactable = false
		c_def.base_scale = Vector2(0.75, 0.75)
		c_def.scale = c_def.base_scale
		var def_target_pos := Vector2(base_x, 0) + PAIR_DEFEND_OFFSET
		c_def.base_pos = def_target_pos
		c_def.base_z_index = i * 2 + 1
		c_def.z_index = i * 2 + 1

		# Lá bài chặn bay từ đúng vị trí của Người Chặn ra bàn và thu nhỏ dần
		if i >= _prev_stack_count:
			var delay := (i - _prev_stack_count) * 0.12
			c_def.play_slam_animation(def_global, def_target_pos, delay)
		else:
			c_def.position = def_target_pos

	_prev_stack_count = stack_data.size()
	
func _render_deck_and_discard(pub: Dictionary) -> void:
	var deck_count := int(pub.get("deck_count", 0))
	var discard_count := int(pub.get("discard_count", 0))
	var t_kind := String(pub.get("trump_kind", ""))
	var t_card: Dictionary = pub.get("trump_card", {})

	if deck_info_label:
		var t_str := DietEval.card_short_str(t_card) if not t_card.is_empty() else "?"
		deck_info_label.text = "Chủ: %s (Lá đáy: %s)\nBài bốc còn: %d lá" % [
			DietEval.kind_symbol(t_kind),
			t_str,
			deck_count
		]
	if discard_label:
		discard_label.text = "Bài bỏ (Discard): %d lá" % discard_count

func _update_player_badges_and_buttons(pub: Dictionary) -> void:
	var starter := int(pub.get("turn_starter_idx", 0))
	var defender := int(pub.get("defender_idx", 0))
	var chose_be := bool(pub.get("defender_chose_be", false))
	var cur_state := int(pub.get("state", DietGameManager.State.IDLE))

	for i in range(active_players.size()):
		var role := ""
		if i == defender:
			role = "🛡️ NGƯỜI CHẶN"
		elif i == starter and cur_state == DietGameManager.State.WAITING_FIRST_ATTACK:
			role = "⚔️ MỞ LƯỢT"
		active_players[i].update_info_label(role, (i == defender and chose_be))
		active_players[i].modulate = Color(1.2, 1.15, 0.75) if i == defender else Color(1, 1, 1)

	var my_idx := gm.get_local_player_idx()
	var am_defender := (my_idx == defender)
	var is_playing := (cur_state == DietGameManager.State.WAITING_FIRST_ATTACK or cur_state == DietGameManager.State.FREE_ACTION)

	# ẨN HOÀN TOÀN NÚT BẤM KHÔNG THUỘC VAI TRÒ CỦA MÌNH
	if btn_danh_gui:
		btn_danh_gui.visible = not am_defender
		btn_danh_gui.disabled = not is_playing
	if btn_thoi:
		btn_thoi.visible = not am_defender
		btn_thoi.disabled = (cur_state != DietGameManager.State.FREE_ACTION)
	if btn_chan:
		btn_chan.visible = am_defender
		btn_chan.disabled = (cur_state != DietGameManager.State.FREE_ACTION) or chose_be or gm.hit_queue.is_empty()
	if btn_be:
		btn_be.visible = am_defender
		btn_be.disabled = (cur_state != DietGameManager.State.FREE_ACTION) or chose_be
		
func _on_status_message(msg: String) -> void:
	if status_label:
		status_label.text = msg
	print("[DIET] ", msg)
	
# Thêm hàm này vào diet_game.gd:
func update_active_seats_count(count: int) -> void:
	var target_count := clampi(count, 3, 6)
	if active_players.size() == target_count:
		return
	active_players.clear()
	for i in range(all_seat_nodes.size()):
		if i < target_count:
			all_seat_nodes[i].visible = true
			active_players.append(all_seat_nodes[i])
		else:
			all_seat_nodes[i].visible = false
	gm.active_players = active_players
# ================= SỰ KIỆN NÚT BẤM UI =================
func _on_btn_danh_gui_pressed() -> void:
	var my_idx := gm.get_local_player_idx()
	if my_idx < 0:
		return
	var chosen_list := active_players[my_idx].get_chosen_cards()
	if chosen_list.is_empty():
		_on_status_message("⚠️ Hãy click chọn ít nhất 1 lá bài trên tay để Đánh / Gửi!")
		return
	gm.client_attack_or_throw_in(chosen_list)

func _on_btn_chan_pressed() -> void:
	var my_idx := gm.get_local_player_idx()
	if my_idx < 0:
		return
	var chosen_list := active_players[my_idx].get_chosen_cards()
	if chosen_list.is_empty():
		_on_status_message("⚠️ Hãy click chọn 1 hoặc nhiều lá bài trên tay để Chặn các lá trong mục Chưa Diệt!")
		return
	gm.client_defend_multi(chosen_list)

func _on_btn_thoi_pressed() -> void:
	gm.client_thoi()

func _on_btn_be_pressed() -> void:
	gm.client_be()
