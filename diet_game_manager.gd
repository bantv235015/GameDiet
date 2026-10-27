# diet_game_manager.gd
extends Node
class_name DietGameManager

enum State { IDLE, WAITING_FIRST_ATTACK, FREE_ACTION, GAME_END }

signal state_synced(public_state: Dictionary)
signal status_message(msg: String)
signal game_over_summary(rankings: Array, loser_name: String)

const INITIAL_HAND_SIZE := 6

var state: State = State.IDLE
var is_authority: bool = true

var active_players: Array[DietPlayer] = []

var deck: Array = []              # Mảng bài bốc
var hit_queue: Array = []         # Queue chứa những lá chưa chặn
var beaten_stack: Array = []      # Stack chứa cặp {"attack": Dict, "defend": Dict} đã chặn
var round_value_map: Dictionary = {}
var discard_pile_data: Array = [] # Mảng bài bỏ

var trump_card: Dictionary = {}
var trump_kind: String = ""

var turn_starter_idx: int = 0
var defender_idx: int = 1
var defender_chose_be: bool = false
var defender_max_take_capacity: int = 0       # Số lá tối đa có thể gửi thêm khi người chặn chưa/đã chọn Bê
var win_order: Array[int] = []

var _bot_cooldown: float = 0.0
var _last_status_msg: String = ""

func _process(delta: float) -> void:
	if not is_authority:
		return
	if state == State.IDLE or state == State.GAME_END:
		return
	_bot_cooldown -= delta
	if _bot_cooldown <= 0.0:
		_bot_cooldown = 0.85
		_process_bots()

func setup(players_arr: Array[DietPlayer], authority: bool) -> void:
	active_players = players_arr
	is_authority = authority
	if not DietNetwork.game_packet_received.is_connected(_on_network_game_packet):
		DietNetwork.game_packet_received.connect(_on_network_game_packet)

# ================= KHỞI TẠO VÁN ĐẤU =================
func start_game() -> void:
	if not is_authority:
		return

	var player_count := active_players.size()
	if player_count < 3 or player_count > 6:
		push_error("Số lượng người chơi phải từ 3 đến 6!")
		return

	deck.clear()
	hit_queue.clear()
	beaten_stack.clear()
	round_value_map.clear()
	discard_pile_data.clear()
	win_order.clear()

	for k in ['D', 'C', 'B', 'A']:
		for v in [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]:
			deck.append({"value": v, "kind": k})
	deck.shuffle()

	for p in active_players:
		p.new_game()

	for _i in range(INITIAL_HAND_SIZE):
		for p in active_players:
			if not deck.is_empty():
				var d: Dictionary = deck.pop_back()
				var c: Card = preload("res://card.tscn").instantiate()
				p.add_child(c)
				c.setup(int(d.value), String(d.kind), p.is_local)
				p.my_cards.append(c)

	var random_idx := randi() % deck.size()
	trump_card = deck[random_idx]
	deck.remove_at(random_idx)
	deck.push_front(trump_card)
	trump_kind = String(trump_card.kind)

	for p in active_players:
		p.show_bai(trump_kind)

	var trump_eff_val := DietEval.effective_val(int(trump_card.value))
	turn_starter_idx = trump_eff_val % player_count
	defender_idx = _next_active_player_from(turn_starter_idx)

	_begin_new_round(turn_starter_idx, defender_idx, true)

func _begin_new_round(starter: int, defender: int, is_first_round: bool = false) -> void:
	hit_queue.clear()
	beaten_stack.clear()
	round_value_map.clear()
	defender_chose_be = false

	turn_starter_idx = starter
	defender_idx = defender
	# Số lượng lá bài tối đa mà người chặn có thể bị tấn công thêm trong lượt này
	defender_max_take_capacity = active_players[defender_idx].my_cards.size()

	for p in active_players:
		p.has_said_thoi = false

	state = State.WAITING_FIRST_ATTACK
	_bot_cooldown = 1.0

	var msg := "Vòng mới: %s tấn công ➔ %s chặn!" % [
		active_players[turn_starter_idx].player_name,
		active_players[defender_idx].player_name
	]
	if is_first_round:
		msg = "Lá chủ: %s (Value %d) ➔ %s đi trước, %s chặn!" % [
			DietEval.card_short_str(trump_card),
			DietEval.effective_val(int(trump_card.value)),
			active_players[turn_starter_idx].player_name,
			active_players[defender_idx].player_name
		]
	_notify_status(msg)
	_broadcast_state()

# Hỗ trợ tìm Card theo Dictionary {"value", "kind"} hoặc theo index nguyên
func _resolve_cards_from_payload(p: DietPlayer, card_payload: Array) -> Array[Card]:
	var chosen_cards: Array[Card] = []
	var used_idx := {}
	for item in card_payload:
		if typeof(item) == TYPE_DICTIONARY:
			var v := int(item.get("value", 0))
			var k := String(item.get("kind", ""))
			for i in range(p.my_cards.size()):
				if not used_idx.has(i) and p.my_cards[i].value == v and p.my_cards[i].kind == k:
					used_idx[i] = true
					chosen_cards.append(p.my_cards[i])
					break
		else:
			var i := int(item)
			if i >= 0 and i < p.my_cards.size() and not used_idx.has(i):
				used_idx[i] = true
				chosen_cards.append(p.my_cards[i])
	return chosen_cards

# ================= CÁC HÀNH ĐỘNG TRONG LƯỢT =================

# 1. Đánh mở màn hoặc Gửi thêm bài (Hỗ trợ đánh 1 hoặc NHIỀU lá cùng lúc)
func action_attack_or_throw_in(player_idx: int, card_indices: Array) -> bool:
	if not is_authority:
		return false
	if state != State.WAITING_FIRST_ATTACK and state != State.FREE_ACTION:
		return false
	if player_idx == defender_idx or card_indices.is_empty():
		return false

	var p := active_players[player_idx]
	if p.is_finished:
		return false

	var chosen_cards: Array[Card] = _resolve_cards_from_payload(p, card_indices)
	if chosen_cards.is_empty():
		return false

	var defender := active_players[defender_idx]

	# KIỂM TRA ĐIỀU KIỆN HỢP LỆ CỦA CÁC LÁ BÀI ĐƯỢC CHỌN
	if state == State.WAITING_FIRST_ATTACK:
		if player_idx != turn_starter_idx:
			return false
		# Luật mở lượt: Nếu đánh nhiều lá cùng lúc thì TẤT CẢ phải có cùng giá trị (value)
		var first_val := DietEval.effective_val(chosen_cards[0].value)
		for c in chosen_cards:
			if DietEval.effective_val(c.value) != first_val:
				_notify_to_player(player_idx, "[!!] Lượt mở đầu chỉ được đánh nhiều lá nếu chúng CÙNG GIÁ TRỊ!")
				return false
		state = State.FREE_ACTION
	else:
		# Luật đánh gửi (FREE_ACTION): Có thể gửi nhiều lá khác giá trị nhau, miễn là MỌI lá đều thỏa can_hit(map)
		for c in chosen_cards:
			if not DietEval.can_hit(c, round_value_map):
				_notify_to_player(player_idx, "[!!] Lá %s không có giá trị trùng với các lá trên bàn!" % DietEval.card_short_str(c.to_dict()))
				return false

	# Chuyển đổi sang Dictionary trước khi xóa khỏi tay người đánh
	var played_dicts: Array[Dictionary] = []
	var card_names: Array[String] = []
	for c in chosen_cards:
		var d := c.to_dict()
		d["from_player"] = player_idx # <-- Gắn index người đánh để lá bài bay ra từ đúng vị trí người đó!
		played_dicts.append(d)
		card_names.append(DietEval.card_short_str(d))

	p.remove_multiple_cards(chosen_cards, trump_kind)
	defender_max_take_capacity -= played_dicts.size()

	# Xử lý việc đưa bài vào bàn hoặc đưa thẳng lên tay người chặn (nếu người chặn đã chọn Bê)
	if defender_chose_be:
		# Người chặn đã chọn BÊ -> Bài gửi thêm đi thẳng lên tay người chặn!
		for d in played_dicts:
			var new_c: Card = preload("res://card.tscn").instantiate()
			defender.add_child(new_c)
			new_c.setup(int(d.value), String(d.kind), defender.is_local)
			defender.my_cards.append(new_c)
		defender.show_bai(trump_kind)

		_notify_status("%s gửi thẳng %s lên tay %s (đã chọn Bê)!" % [
			p.player_name,
			", ".join(card_names),
			defender.player_name
		])
	else:
		# Người chặn chưa chọn Bê -> Đưa vào Queue chờ chặn và cập nhật Map
		for d in played_dicts:
			hit_queue.append(d)
			_register_card_to_map(d)

		# Reset trạng thái "Thôi" để mọi người có cơ hội gửi tiếp
		for attacker in active_players:
			attacker.has_said_thoi = false

		_notify_status("%s đánh/gửi [%s] cho %s!" % [
			p.player_name,
			", ".join(card_names),
			defender.player_name
		])

	_broadcast_state()
	if _check_defender_hand_status():
		return true
	_check_round_completion()
	return true

# 2. Người chặn thực hiện Chặn 1 hoặc NHIỀU lá cùng lúc (Ghép cặp tối ưu nhất)
func action_defend_multi(player_idx: int, card_indices: Array) -> bool:
	if not is_authority or state != State.FREE_ACTION:
		return false
	if player_idx != defender_idx or defender_chose_be:
		return false
	if hit_queue.is_empty() or card_indices.is_empty():
		return false

	var defender := active_players[defender_idx]
	var chosen_def_cards: Array[Card] = _resolve_cards_from_payload(defender, card_indices)

	if chosen_def_cards.is_empty():
		return false

	if chosen_def_cards.size() > hit_queue.size():
		_notify_to_player(player_idx, "[!!] Bạn chọn %d lá chặn nhưng trên sàn chỉ có %d lá chưa diệt!" % [chosen_def_cards.size(), hit_queue.size()])
		return false

	# Sắp xếp các lá dùng để chặn từ yếu đến mạnh để tối ưu hóa việc ghép cặp
	var sorted_def := chosen_def_cards.duplicate()
	sorted_def.sort_custom(func(a, b):
		var a_trump = (a.kind == trump_kind)
		var b_trump = (b.kind == trump_kind)
		if a_trump != b_trump:
			return not a_trump
		return DietEval.effective_val(a.value) < DietEval.effective_val(b.value)
	)

	# Tìm lá bài mục tiêu TỐI ƯU NHẤT (cao nhất có thể chặn được) trong hit_queue cho từng lá chặn
	var matched_queue_indices: Array[int] = []
	var matched_pairs: Array[Dictionary] = [] # [{"def_card": Card, "atk_dict": Dict, "q_idx": int}]

	for def_card in sorted_def:
		var best_q_idx := -1
		var best_atk_score := -1

		for q_idx in range(hit_queue.size()):
			if matched_queue_indices.has(q_idx):
				continue
			var candidate_atk: Dictionary = hit_queue[q_idx]
			if DietEval.can_beat(def_card, candidate_atk, trump_kind):
				# Tính độ ưu tiên của lá mục tiêu: ưu tiên lá cao nhất có thể chặn được
				var atk_val := DietEval.effective_val(int(candidate_atk.get("value", 0)))
				var is_atk_trump := (String(candidate_atk.get("kind", "")) == trump_kind)
				var score := (100 if is_atk_trump else 0) + atk_val
				if score > best_atk_score:
					best_atk_score = score
					best_q_idx = q_idx

		# Nếu có 1 lá được chọn mà không thể chặn được lá nào còn lại trên sàn -> Từ chối toàn bộ
		if best_q_idx == -1:
			_notify_to_player(player_idx, "[!!] Lá %s không thể chặn được lá bài nào phù hợp trên sàn!" % DietEval.card_short_str(def_card.to_dict()))
			return false

		matched_queue_indices.append(best_q_idx)
		matched_pairs.append({
			"def_card": def_card,
			"def_dict": def_card.to_dict(),
			"atk_dict": hit_queue[best_q_idx],
			"q_idx": best_q_idx
		})

	# Tất cả các lá đều chặn hợp lệ -> Thực thi xóa khỏi hit_queue (xóa từ index lớn về nhỏ để không lệch mảng)
	var remove_q_indices := matched_queue_indices.duplicate()
	remove_q_indices.sort()
	remove_q_indices.reverse()
	for q_idx in remove_q_indices:
		hit_queue.remove_at(q_idx)

	# Xóa bài trên tay người chặn và đưa các cặp vào beaten_stack + round_value_map
	defender.remove_multiple_cards(chosen_def_cards, trump_kind)

	var log_pairs: Array[String] = []
	for item in matched_pairs:
		beaten_stack.append({
			"attack": item.atk_dict,
			"defend": item.def_dict
		})
		_register_card_to_map(item.def_dict)
		log_pairs.append("%s ➔ %s" % [
			DietEval.card_short_str(item.def_dict),
			DietEval.card_short_str(item.atk_dict)
		])

	# Mở lại quyền gửi bài cho tất cả người chơi vì trên sàn vừa có thêm lá chặn mới
	for attacker in active_players:
		attacker.has_said_thoi = false
		
	if defender.my_cards.is_empty():
		_notify_status("%s đã đánh hết bài trên tay (%s)! Các người chơi khác có thể gửi thêm bài hoặc bấm 'Thôi'." % [
			defender.player_name,
			" | ".join(log_pairs)
		])
	else:
		_notify_status("%s chặn: %s" % [defender.player_name, " | ".join(log_pairs)])
	_broadcast_state()
	if _check_defender_hand_status():
		return true
	_check_round_completion()
	return true

# 3. Người tấn công bấm nút "Thôi"
func action_thoi(player_idx: int) -> bool:
	if not is_authority or state != State.FREE_ACTION:
		return false
	if player_idx == defender_idx:
		return false
	var p := active_players[player_idx]
	if p.is_finished or p.has_said_thoi:
		return false

	p.has_said_thoi = true
	_notify_status("%s chọn Thôi." % p.player_name)
	_broadcast_state()
	_check_round_completion()
	return true

# 4. Người chặn bấm nút "Bê"
func action_be(player_idx: int) -> bool:
	if not is_authority or state != State.FREE_ACTION:
		return false
	if player_idx != defender_idx or defender_chose_be:
		return false
	# Nếu người chặn đã hết bài trên tay thì đã thắng lượt này, không được bấm Bê
	if active_players[defender_idx].my_cards.is_empty():
		return false
	if hit_queue.is_empty() and beaten_stack.is_empty():
		return false

	defender_chose_be = true

	# QUAN TRỌNG: Reset toàn bộ cờ has_said_thoi về false khi người chặn chọn Bê
	for i in range(active_players.size()):
		if i != defender_idx:
			active_players[i].has_said_thoi = false

	_notify_status("%s đã chọn BÊ! Những người chơi khác hãy gửi thêm bài hoặc bấm 'Thôi' để kết thúc lượt." % active_players[defender_idx].player_name)
	_broadcast_state()
	_check_round_completion()
	return true

func _register_card_to_map(card_dict: Dictionary) -> void:
	var raw_v := int(card_dict.get("value", 0))
	var eff_v := DietEval.effective_val(raw_v)
	round_value_map[raw_v] = true
	round_value_map[eff_v] = true

# ================= KIỂM TRA KẾT THÚC LƯỢT & BỐC BÀI =================
func _all_attackers_done() -> bool:
	for i in range(active_players.size()):
		if i == defender_idx:
			continue
		var p := active_players[i]
		if p.is_finished or p.my_cards.is_empty():
			continue
		if not p.has_said_thoi:
			return false
	return true

func _check_round_completion() -> void:
	if state != State.FREE_ACTION:
		return
	var defender := active_players[defender_idx]

	# Trường hợp 1: Người chặn đã chọn BÊ -> BẮT BUỘC chờ tất cả người chơi khác bấm "Thôi" (hoặc hết bài trên tay)
	if defender_chose_be:
		if _all_attackers_done():
			_resolve_round_end(true)
		return

	# Trường hợp 2: Người chặn đã đánh HẾT SẠCH BÀI trên tay -> Người chặn đã thắng lượt này!
	if defender.my_cards.is_empty():
		if _all_attackers_done():
			_resolve_round_end(false)
		return

	# Trường hợp 3: Tất cả người tấn công đã chọn "Thôi" và Queue đã chặn hết -> Đưa vào Discard Pile
	if hit_queue.is_empty() and _all_attackers_done():
		_resolve_round_end(false)

func _resolve_round_end(defender_took_cards: bool) -> void:
	var defender := active_players[defender_idx]

	if defender_took_cards:
		var collected: Array = []
		for pair in beaten_stack:
			collected.append(pair.attack)
			collected.append(pair.defend)
		for q_card in hit_queue:
			collected.append(q_card)

		for d in collected:
			var c: Card = preload("res://card.tscn").instantiate()
			defender.add_child(c)
			c.setup(int(d.value), String(d.kind), defender.is_local)
			defender.my_cards.append(c)
		defender.show_bai(trump_kind)
	else:
		for pair in beaten_stack:
			discard_pile_data.append(pair.attack)
			discard_pile_data.append(pair.defend)
		for q_card in hit_queue:
			discard_pile_data.append(q_card)

	hit_queue.clear()
	beaten_stack.clear()
	round_value_map.clear()
	defender_chose_be = false

	_replenish_hands_from(turn_starter_idx)
	_update_winners()
	if _check_game_over():
		return

	var next_starter := defender_idx if not defender_took_cards else _next_active_player_from(defender_idx)
	if active_players[next_starter].is_finished:
		next_starter = _next_active_player_from(next_starter)
	var next_defender := _next_active_player_from(next_starter)

	_begin_new_round(next_starter, next_defender, false)

func _replenish_hands_from(start_idx: int) -> void:
	var n := active_players.size()
	for offset in range(n):
		var idx := (start_idx + offset) % n
		var p := active_players[idx]
		if p.is_finished:
			continue
		while p.my_cards.size() < INITIAL_HAND_SIZE and not deck.is_empty():
			var d: Dictionary = deck.pop_back()
			var c: Card = preload("res://card.tscn").instantiate()
			p.add_child(c)
			c.setup(int(d.value), String(d.kind), p.is_local)
			p.my_cards.append(c)
		p.show_bai(trump_kind)

func _update_winners() -> void:
	if not deck.is_empty():
		return
	var n := active_players.size()
	for offset in range(n):
		var idx := (turn_starter_idx + offset) % n
		var p := active_players[idx]
		if not p.is_finished and p.my_cards.is_empty():
			p.is_finished = true
			win_order.append(idx)
			p.finish_rank = win_order.size()
			_notify_status("%s đã hết bài và về đích ở Hạng %d!" % [p.player_name, p.finish_rank])

func _check_game_over() -> bool:
	var remaining_indices: Array[int] = []
	for i in range(active_players.size()):
		if not active_players[i].is_finished:
			remaining_indices.append(i)

	if remaining_indices.size() <= 1:
		state = State.GAME_END
		var loser_name := "Không có"
		if remaining_indices.size() == 1:
			var loser_idx := remaining_indices[0]
			loser_name = active_players[loser_idx].player_name
		var rank_names: Array = []
		for idx in win_order:
			rank_names.append(active_players[idx].player_name)

		var summary := "KẾT THÚC! Thứ tự thắng: %s | Người thua: %s" % [
			", ".join(rank_names),
			loser_name
		]
		_notify_status(summary)
		_broadcast_state()
		game_over_summary.emit(rank_names, loser_name)

		# Tự động đưa toàn bộ người chơi trở về Lobby sau 3.5 giây
		_return_all_to_lobby_after_delay()
		return true
	return false

func _return_all_to_lobby_after_delay() -> void:
	await get_tree().create_timer(3.5).timeout
	DietNetwork.return_to_lobby()

func _next_active_player_from(idx: int) -> int:
	var n := active_players.size()
	for step in range(1, n + 1):
		var candidate := (idx + step) % n
		if not active_players[candidate].is_finished:
			return candidate
	return idx

# Kiểm tra khi người chặn hết sạch bài trên tay trong lúc lượt đấu đang diễn ra
func _check_defender_hand_status() -> bool:
	if state != State.FREE_ACTION or defender_chose_be:
		return false

	var defender := active_players[defender_idx]
	if not defender.my_cards.is_empty():
		return false

	# TRƯỜNG HỢP 1: Vẫn còn bài chưa chặn trên bàn (hit_queue không rỗng)
	if not hit_queue.is_empty():
		if not deck.is_empty():
			# Còn bài bốc -> Bốc tiếp lên tay (tối đa INITIAL_HAND_SIZE = 6 lá) để chặn tiếp
			var drawn_count := 0
			while defender.my_cards.size() < INITIAL_HAND_SIZE and not deck.is_empty():
				var d: Dictionary = deck.pop_back()
				var c: Card = preload("res://card.tscn").instantiate()
				defender.add_child(c)
				c.setup(int(d.value), String(d.kind), defender.is_local)
				defender.my_cards.append(c)
				drawn_count += 1

			defender.show_bai(trump_kind)
			defender_max_take_capacity = defender.my_cards.size()
			_notify_status("%s đã hết bài trên tay và bốc thêm %d lá để tiếp tục chặn!" % [
				defender.player_name,
				drawn_count
			])
			_broadcast_state()
			return true
		#else:
			## Đã hết bài bốc trong nọc -> Người chặn thắng luôn!
			#_update_winners()
			#_resolve_round_end(false)
			#return true

	# TRƯỜNG HỢP 2: Đã chặn hết bài trên bàn (hit_queue rỗng) VÀ nọc cũng đã hết bài bốc
	#if deck.is_empty():
		#_update_winners()
		#_resolve_round_end(false)
		#return true

	return false
# ================= XỬ LÝ AI CỦA BOT =================
func _process_bots() -> void:
	if state == State.WAITING_FIRST_ATTACK:
		var starter := active_players[turn_starter_idx]
		if starter.is_bot and not starter.is_finished:
			var c := starter.bot_choose_initial_attack(trump_kind)
			if c != null:
				action_attack_or_throw_in(turn_starter_idx, [c.to_dict()])
		return

	if state == State.FREE_ACTION:
		var defender := active_players[defender_idx]
		if defender.is_bot and not defender_chose_be and not hit_queue.is_empty() and not defender.my_cards.is_empty():
			var def_card := defender.bot_choose_defense(hit_queue[0], trump_kind)
			if def_card != null:
				action_defend_multi(defender_idx, [def_card.to_dict()])
			else:
				action_be(defender_idx)
			return

		for i in range(active_players.size()):
			if i == defender_idx:
				continue
			var bot := active_players[i]
			if not bot.is_bot or bot.is_finished or bot.has_said_thoi:
				continue
			if defender_max_take_capacity > 0 or defender.my_cards.is_empty():
				var throw_card := bot.bot_choose_throw_in(round_value_map, trump_kind, deck.size())
				if throw_card != null:
					action_attack_or_throw_in(i, [throw_card.to_dict()])
					return
			action_thoi(i)
			return

# ================= ĐỒNG BỘ MẠNG QUA DIETNETWORK =================
func _on_network_game_packet(sender_id: int, msg: Dictionary) -> void:
	var action := String(msg.get("game_action", ""))
	match action:
		"status":
			if not is_authority:
				status_message.emit(String(msg.get("text", "")))
		"sync_client":
			if not is_authority:
				_rpc_sync_client(int(msg.get("my_idx", 0)), msg.get("hand_data", []), msg.get("pub", {}))
		"client_ready":
			if is_authority and state != State.IDLE:
				_broadcast_state()
		"req_attack_multi":
			if is_authority:
				var idx := _peer_to_idx(sender_id)
				if idx >= 0:
					action_attack_or_throw_in(idx, msg.get("card_indices", []))
		"req_defend_multi":
			if is_authority:
				var idx := _peer_to_idx(sender_id)
				if idx >= 0:
					action_defend_multi(idx, msg.get("card_indices", []))
		"req_thoi":
			if is_authority:
				var idx := _peer_to_idx(sender_id)
				if idx >= 0:
					action_thoi(idx)
		"req_be":
			if is_authority:
				var idx := _peer_to_idx(sender_id)
				if idx >= 0:
					action_be(idx)

func _notify_status(msg: String) -> void:
	_last_status_msg = msg
	status_message.emit(msg)
	# Gộp chung vào gói _broadcast_state() ngay sau đó để tránh bão gói tin rời rạc

func _notify_to_player(player_idx: int, msg: String) -> void:
	var pid := active_players[player_idx].peer_id
	if pid == 1 or not DietNetwork.is_online:
		status_message.emit(msg)
	elif pid > 1:
		DietNetwork.send_to_peer(pid, {"net_cmd": "game_msg", "game_action": "status", "text": msg})

func notify_client_ready() -> void:
	if not is_authority and DietNetwork.is_online:
		DietNetwork.send_to_peer(1, {"net_cmd": "game_msg", "game_action": "client_ready"})

func _broadcast_state() -> void:
	var pub := {
		"state": state,
		"status_msg": _last_status_msg,
		"player_count": active_players.size(),
		"turn_starter_idx": turn_starter_idx,
		"defender_idx": defender_idx,
		"defender_chose_be": defender_chose_be,
		"trump_card": trump_card,
		"trump_kind": trump_kind,
		"deck_count": deck.size(),
		"discard_count": discard_pile_data.size(),
		"hit_queue": hit_queue.duplicate(true),
		"beaten_stack": beaten_stack.duplicate(true),
		"round_value_map": round_value_map.duplicate(true),
		"hand_counts": active_players.map(func(p): return p.my_cards.size()),
		"player_names": active_players.map(func(p): return p.player_name),
		"avatar_paths": active_players.map(func(p): return p.avatar_path),
		"peer_ids": active_players.map(func(p): return p.peer_id),
		"thoi_flags": active_players.map(func(p): return p.has_said_thoi),
		"finished_flags": active_players.map(func(p): return p.is_finished),
		"finish_ranks": active_players.map(func(p): return p.finish_rank),
	}
	state_synced.emit(pub)

	if DietNetwork.is_online and is_authority:
		for i in range(active_players.size()):
			var pid := active_players[i].peer_id
			if pid <= 1:
				continue
			var hand_data: Array = active_players[i].my_cards.map(func(c): return c.to_dict())
			DietNetwork.send_to_peer(pid, {
				"net_cmd": "game_msg",
				"game_action": "sync_client",
				"my_idx": i,
				"hand_data": hand_data,
				"pub": pub
			})

func _rpc_sync_client(my_idx: int, hand_data: Array, pub: Dictionary) -> void:
	var server_p_count := int(pub.get("player_count", active_players.size()))
	var parent_game := get_parent()
	if parent_game and parent_game.has_method("update_active_seats_count"):
		parent_game.update_active_seats_count(server_p_count)

	state = int(pub.get("state", State.IDLE))
	var s_msg := String(pub.get("status_msg", ""))
	if not s_msg.is_empty():
		status_message.emit(s_msg)

	turn_starter_idx = int(pub.get("turn_starter_idx", 0))
	defender_idx = int(pub.get("defender_idx", 0))
	defender_chose_be = bool(pub.get("defender_chose_be", false))
	trump_card = pub.get("trump_card", {})
	trump_kind = String(pub.get("trump_kind", ""))
	hit_queue.clear()
	hit_queue.append_array(pub.get("hit_queue", []))
	beaten_stack.clear()
	beaten_stack.append_array(pub.get("beaten_stack", []))
	round_value_map = pub.get("round_value_map", {})

	var names: Array = pub.get("player_names", [])
	var avatars: Array = pub.get("avatar_paths", [])
	var pids: Array = pub.get("peer_ids", [])
	var counts: Array = pub.get("hand_counts", [])
	var thois: Array = pub.get("thoi_flags", [])
	var fin_flags: Array = pub.get("finished_flags", [])
	var fin_ranks: Array = pub.get("finish_ranks", [])

	for i in range(active_players.size()):
		if i >= names.size():
			break
		var p := active_players[i]
		p.player_name = String(names[i])
		if i < avatars.size():
			p.set_avatar(String(avatars[i]))
		p.peer_id = int(pids[i])
		p.has_said_thoi = bool(thois[i])
		p.is_finished = bool(fin_flags[i])
		p.finish_rank = int(fin_ranks[i])
		p.is_local = (i == my_idx)
		if i != my_idx:
			p.sync_dummy_cards(int(counts[i]))

	if my_idx >= 0 and my_idx < active_players.size():
		var me := active_players[my_idx]
		me.is_local = true

		# Kiểm tra xem bài trên tay của mình có thay đổi so với dữ liệu server gửi về hay không
		var current_keys: Array[String] = []
		for c in me.my_cards:
			if is_instance_valid(c):
				current_keys.append("%d_%s" % [c.value, c.kind])
		current_keys.sort()

		var incoming_keys: Array[String] = []
		for d in hand_data:
			if d != null and typeof(d) == TYPE_DICTIONARY:
				incoming_keys.append("%d_%s" % [int(d.get("value", 3)), String(d.get("kind", "D"))])
		incoming_keys.sort()

		# CHỈ xóa và tạo lại node Card khi bài trên tay thực sự thay đổi (đánh bài hoặc bốc bài)
		if current_keys != incoming_keys:
			var chosen_keys := {}
			for c in me.my_cards:
				if is_instance_valid(c) and c.is_choose:
					chosen_keys["%d_%s" % [c.value, c.kind]] = true

			for c in me.my_cards:
				if is_instance_valid(c):
					c.hide()
					if c.get_parent() == me:
						me.remove_child(c)
					c.queue_free()
			me.my_cards.clear()

			for d in hand_data:
				if d != null and typeof(d) == TYPE_DICTIONARY:
					var v := int(d.get("value", 3))
					var k := String(d.get("kind", "D"))
					var c: Card = preload("res://card.tscn").instantiate()
					me.add_child(c)
					c.setup(v, k, true)
					c.interactable = true
					if chosen_keys.has("%d_%s" % [v, k]):
						c.is_choose = true
					me.my_cards.append(c)

		me.show_bai(trump_kind, true)

	state_synced.emit(pub)

# ===== CÁC HÀM CLIENT GỬI YÊU CẦU LÊN HOST =====
func client_attack_or_throw_in(cards: Array) -> void:
	var my_idx := get_local_player_idx()
	if my_idx < 0 or cards.is_empty():
		return
	var card_dicts: Array = []
	for c in cards:
		if c is Card:
			card_dicts.append(c.to_dict())
		elif typeof(c) == TYPE_DICTIONARY:
			card_dicts.append(c)
	if card_dicts.is_empty():
		return
	if is_authority:
		action_attack_or_throw_in(my_idx, card_dicts)
	else:
		DietNetwork.send_to_peer(1, {"net_cmd": "game_msg", "game_action": "req_attack_multi", "card_indices": card_dicts})

func client_defend_multi(cards: Array) -> void:
	var my_idx := get_local_player_idx()
	if my_idx < 0 or cards.is_empty():
		return
	var card_dicts: Array = []
	for c in cards:
		if c is Card:
			card_dicts.append(c.to_dict())
		elif typeof(c) == TYPE_DICTIONARY:
			card_dicts.append(c)
	if card_dicts.is_empty():
		return
	if is_authority:
		action_defend_multi(my_idx, card_dicts)
	else:
		DietNetwork.send_to_peer(1, {"net_cmd": "game_msg", "game_action": "req_defend_multi", "card_indices": card_dicts})

func client_thoi() -> void:
	var my_idx := get_local_player_idx()
	if my_idx < 0:
		return
	if is_authority:
		action_thoi(my_idx)
	else:
		DietNetwork.send_to_peer(1, {"net_cmd": "game_msg", "game_action": "req_thoi"})

func client_be() -> void:
	var my_idx := get_local_player_idx()
	if my_idx < 0:
		return
	if is_authority:
		action_be(my_idx)
	else:
		DietNetwork.send_to_peer(1, {"net_cmd": "game_msg", "game_action": "req_be"})

func _peer_to_idx(pid: int) -> int:
	for i in range(active_players.size()):
		if active_players[i].peer_id == pid:
			return i
	return -1

func get_local_player_idx() -> int:
	if not DietNetwork.is_online:
		return 0
	return _peer_to_idx(DietNetwork.my_peer_id)
