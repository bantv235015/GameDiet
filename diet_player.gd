# diet_player.gd
extends Node2D
class_name DietPlayer

enum SeatPos { BOTTOM, RIGHT, TOP_RIGHT, TOP, TOP_LEFT, LEFT }

const OLD_SIZE := Vector2(1920.0, 1080.0)

var my_cards: Array = []          # Array[Card]
var is_bot: bool = false
var is_local: bool = false
var player_name: String = "Player"
var peer_id: int = 0
var seat_pos: SeatPos = SeatPos.BOTTOM
var is_finished: bool = false     # Đã hết bài và thắng
var finish_rank: int = 0          # Thứ hạng về đích (1, 2, 3...)
var has_said_thoi: bool = false   # Đã bấm "Thôi" trong lượt hiện tại
var has_custom_order: bool = false
var avatar_path: String = ""

const CARD_SPACING_BOTTOM := 60.0
const CARD_SPACING_OTHER := 18.0

@onready var avatar_sprite: Sprite2D = $Sprite2D if has_node("Sprite2D") else null
@onready var name_label: Label = $NameLabel if has_node("NameLabel") else null
@onready var tra_chanh: Sprite2D = $TraChanh

var _orig_saved: bool = false
var _avatar_orig_pos: Vector2 = Vector2.ZERO
var _label_orig_pos: Vector2 = Vector2.ZERO
var _label_orig_scale: Vector2 = Vector2.ONE
var _tra_chanh_orig_scale: Vector2 = Vector2.ONE
var _name_label_size_font: int = 14

# ===== HÀM TÍNH VỊ TRÍ & KÍCH THƯỚC THEO MÀN HÌNH MỚI =====
func get_new_size() -> Vector2:
	return get_viewport_rect().size

func calc_pos(pos: Vector2) -> Vector2:
	var new_size := get_new_size()
	return new_size * pos / OLD_SIZE

func calc_size(sz: Vector2) -> Vector2:
	var new_size := get_new_size()
	return new_size * sz / OLD_SIZE

func calc_num(sz: int) -> int:
	var new_size := get_new_size()
	return new_size.x * sz / OLD_SIZE.x

func _ready() -> void:
	_save_orig_nodes()
	resize_player_nodes()
	if not get_tree().root.size_changed.is_connected(resize_player_nodes):
		get_tree().root.size_changed.connect(resize_player_nodes)

func _tra_chanh_pos(seat_pos: SeatPos) -> Vector2:
	var x = 125
	var y = 15
	if (seat_pos == SeatPos.BOTTOM): 
		return Vector2(x, y)
	elif (seat_pos == SeatPos.RIGHT):
		tra_chanh.rotation_degrees = -90
		avatar_sprite.rotation_degrees = -90
		name_label.rotation_degrees = -90
		print(seat_pos)
		return Vector2(y, -x) 
	elif (seat_pos == SeatPos.TOP_RIGHT || seat_pos == SeatPos.TOP_LEFT || seat_pos == SeatPos.TOP): 
		tra_chanh.rotation_degrees = 180
		avatar_sprite.rotation_degrees = 180
		name_label.rotation_degrees = 0
		return Vector2(-x, -y) 
	elif (seat_pos == SeatPos.LEFT): 
		tra_chanh.rotation_degrees = 90
		avatar_sprite.rotation_degrees = 90
		name_label.rotation_degrees = 90
		return Vector2(-y, x)
	return Vector2(x, y)

func _save_orig_nodes() -> void:
	if _orig_saved:
		return
	_orig_saved = true
	if avatar_sprite:
		_avatar_orig_pos = avatar_sprite.position
	if name_label:
		_name_label_size_font = name_label.get_theme_font_size("font_size")
	if tra_chanh:
		_tra_chanh_orig_scale = tra_chanh.scale
func resize_player_nodes() -> void:
	_save_orig_nodes()
	if avatar_sprite:
		avatar_sprite.position = calc_pos(_avatar_orig_pos)
		if avatar_sprite.texture:
			var sz := avatar_sprite.texture.get_size()
			if sz.x > 0 and sz.y > 0:
				avatar_sprite.scale = calc_size(Vector2(200.0, 200.0)) / sz
	if tra_chanh:
		tra_chanh.scale = calc_size(_tra_chanh_orig_scale)
	if name_label:
		name_label.add_theme_font_size_override("font_size", calc_num(_name_label_size_font))

func set_avatar(path: String) -> void:
	avatar_path = path
	if not is_node_ready():
		await ready
	if avatar_sprite:
		var tex = UserProfile.get_avatar_texture(path)
		if tex:
			avatar_sprite.texture = tex
			# Chuẩn hóa kích thước hiển thị của Avatar theo tỷ lệ màn hình mới
			var sz = tex.get_size()
			if sz.x > 0 and sz.y > 0:
				avatar_sprite.scale = calc_size(Vector2(200.0, 200.0)) / sz

func _destroy_card_immediately(c: Node) -> void:
	if is_instance_valid(c):
		c.hide()
		if c.get_parent() == self:
			remove_child(c)
		c.queue_free()

func new_game() -> void:
	for c in my_cards:
		_destroy_card_immediately(c)
	my_cards.clear()
	# Dọn sạch mọi node Card mồ côi (nếu có) còn sót lại trong Player
	for child in get_children():
		if child is Card:
			_destroy_card_immediately(child)
	is_finished = false
	finish_rank = 0
	has_said_thoi = false
	has_custom_order = false

func nhan_bai(card: Card) -> void:
	my_cards.append(card)
	card.reparent(self)
	_connect_card_drag_signals(card)

func _connect_card_drag_signals(c: Card) -> void:
	if not c.drag_started.is_connected(_on_card_drag_started):
		c.drag_started.connect(_on_card_drag_started)
	if not c.drag_moved.is_connected(_on_card_drag_moved):
		c.drag_moved.connect(_on_card_drag_moved)
	if not c.drag_ended.is_connected(_on_card_drag_ended):
		c.drag_ended.connect(_on_card_drag_ended)

func sap_xep(trump_kind: String = "") -> void:
	my_cards.sort_custom(func(a, b):
		var a_trump = (a.kind == trump_kind)
		var b_trump = (b.kind == trump_kind)
		if a_trump != b_trump:
			return not a_trump # Xếp bài thường bên trái, bài Chủ bên phải
		var av := DietEval.effective_val(a.value)
		var bv := DietEval.effective_val(b.value)
		if av != bv:
			return av < bv
		return a.kind < b.kind
	)

func get_base_pos() -> Vector2:
	#enum SeatPos { BOTTOM, RIGHT, TOP_RIGHT, TOP, TOP_LEFT, LEFT }
	var size = 100
	var raw_pos := Vector2.ZERO
	if (seat_pos == SeatPos.BOTTOM): 
		raw_pos = Vector2(0, (-2.5) * size)
	elif (seat_pos == SeatPos.RIGHT): 
		raw_pos = Vector2((-1) * size, 0)
	elif (seat_pos == SeatPos.TOP_RIGHT): 
		raw_pos = Vector2(size * -0.75, size * 0.75)
	elif (seat_pos == SeatPos.TOP): 
		raw_pos = Vector2(0, size)
	elif (seat_pos == SeatPos.TOP_LEFT): 
		raw_pos = Vector2(size * 0.75, size * 0.75)
	elif (seat_pos == SeatPos.LEFT): 
		raw_pos = Vector2(2.5 * size, 0)
	return calc_pos(raw_pos)

func show_bai(trump_kind: String = "", preserve_selection: bool = true, force_sort: bool = false) -> void:
	resize_player_nodes()
	if force_sort or not has_custom_order:
		sap_xep(trump_kind)

	var n := my_cards.size()
	if n == 0:
		return
	tra_chanh.position = calc_pos(_tra_chanh_pos(seat_pos))
	if (seat_pos == SeatPos.TOP_RIGHT || seat_pos == SeatPos.TOP || seat_pos == SeatPos.TOP_LEFT):
		name_label.position = tra_chanh.position * (-1)
	else: name_label.position = tra_chanh.position * (-2.5)
	var is_vertical := (seat_pos == SeatPos.LEFT or seat_pos == SeatPos.RIGHT)
	var raw_spacing := CARD_SPACING_BOTTOM if seat_pos == SeatPos.BOTTOM else CARD_SPACING_OTHER
	var spacing := calc_size(Vector2(0.0, raw_spacing)).y if is_vertical else calc_size(Vector2(raw_spacing, 0.0)).x
	var start_offset := -((n - 1) * spacing) / 2.0

	# Đếm số node không phải Card (như Sprite2D, NameLabel) để không đẩy Card xuống dưới chúng
	var non_card_count := 0
	for child in get_children():
		if not (child is Card):
			non_card_count += 1

	for i in range(n):
		var c: Card = my_cards[i]
		_connect_card_drag_signals(c)

		# Đặt thứ tự trong Scene Tree SAU Sprite2D và NameLabel
		var target_tree_idx := mini(non_card_count + i, get_child_count() - 1)
		move_child(c, target_tree_idx)

		c.set_face_up(is_local)
		c.interactable = is_local
		c.base_scale = calc_size(Vector2.ONE)
		# Cộng thêm 1 vào base_z_index để lá bài đầu tiên (i=0) luôn nằm TRÊN Avatar (vốn có z_index = 0)
		c.base_z_index = i + 1
		if not c.is_dragging and not c.is_hovered:
			c.z_index = c.base_z_index

		var new_base_pos := Vector2.ZERO
		if is_vertical:
			new_base_pos = Vector2(0, start_offset + i * spacing)
			c.base_rot_deg = 90.0
		else:
			new_base_pos = Vector2(start_offset + i * spacing, 0)
			var fan_angle := (i - (n - 1) / 2.0) * 1.2 if is_local else 0.0
			c.base_rot_deg = fan_angle

		# Nếu lá bài mới vừa được tạo (đang ở Vector2.ZERO) hoặc là bài của đối thủ -> Đặt thẳng vào vị trí chuẩn
		var is_newly_spawned := (c.base_pos == Vector2.ZERO and c.position == Vector2.ZERO)
		c.base_pos = new_base_pos + get_base_pos()

		if not preserve_selection:
			c.is_choose = false

		if not is_local or is_newly_spawned:
			var lift_vec := calc_pos(Vector2(0.0, Card.LIFT_Y)) if (c.is_choose and is_local) else Vector2.ZERO
			c.position = c.base_pos + lift_vec
			c.rotation_degrees = c.base_rot_deg
			c.scale = c.base_scale

	for c in my_cards:
		if c.is_dragging:
			move_child(c, get_child_count() - 1)
			c.z_index = 100

func _on_card_drag_started(dragged_card: Card) -> void:
	if not is_local:
		return
	move_child(dragged_card, my_cards.size() - 1)

func _on_card_drag_moved(dragged_card: Card) -> void:
	if not is_local or my_cards.size() <= 1:
		return
	var cur_idx := my_cards.find(dragged_card)
	if cur_idx < 0:
		return

	var n := my_cards.size()
	var spacing := calc_size(Vector2(CARD_SPACING_BOTTOM, 0.0)).x
	var start_offset := -((n - 1) * spacing) / 2.0

	# Tính slot index mới dựa trên tọa độ X cục bộ của lá bài đang kéo
	var target_idx := clampi(roundi((dragged_card.position.x - start_offset) / spacing), 0, n - 1)
	if target_idx != cur_idx:
		has_custom_order = true
		my_cards.remove_at(cur_idx)
		my_cards.insert(target_idx, dragged_card)
		show_bai("", true, false)

func _on_card_drag_ended(_dragged_card: Card) -> void:
	if not is_local:
		return
	show_bai("", true, false)

func update_info_label(role_tag: String = "", chose_be: bool = false) -> void:
	if not name_label:
		return
	var txt := "%s (%d lá)" % [player_name, my_cards.size()]
	if is_finished:
		txt = "%s - 🏅 Hạng %d" % [player_name, finish_rank]
	elif chose_be:
		txt += "\n[📥 ĐÃ CHỌN BÊ - Chờ gửi bài]"
	elif not role_tag.is_empty():
		txt += "\n[%s]" % role_tag
	elif has_said_thoi:
		txt += "\n[Đã Thôi]"
	name_label.text = txt

func sync_dummy_cards(count: int) -> void:
	if is_local:
		return
	# SỬA TẠI ĐÂY: Nếu số lá bài của đối thủ không đổi (ví dụ khi bấm Thôi) thì giữ nguyên, không xóa đi tạo lại
	if my_cards.size() == count:
		return

	for c in my_cards:
		_destroy_card_immediately(c)
	my_cards.clear()
	for child in get_children():
		if child is Card:
			_destroy_card_immediately(child)

	for i in range(count):
		var c: Card = preload("res://card.tscn").instantiate()
		add_child(c)
		c.setup(3, 'D', false)
		my_cards.append(c)
	show_bai("", false, false)

# Trong game Diệt mỗi thao tác chỉ đánh/chặn 1 lá bài
# Nếu người chơi lỡ tích chọn nhiều lá thì lấy lá đầu tiên được chọn
func get_single_chosen_card() -> Card:
	for c in my_cards:
		if c.is_choose:
			return c
	return null

func get_chosen_cards() -> Array[Card]:
	var res: Array[Card] = []
	for c in my_cards:
		if c.is_choose:
			res.append(c)
	return res

func remove_single_card(card: Card, trump_kind: String = "") -> void:
	my_cards.erase(card)
	_destroy_card_immediately(card)
	show_bai(trump_kind, false)

func remove_multiple_cards(cards: Array, trump_kind: String = "") -> void:
	for c in cards:
		my_cards.erase(c)
		_destroy_card_immediately(c)
	show_bai(trump_kind, false)

# ==================== AI CHO BOT ====================
# 1. Khi Bot là người mở màn lượt đánh: chọn lá nhỏ nhất (ưu tiên không phải Chủ)
func bot_choose_initial_attack(trump_kind: String) -> Card:
	if my_cards.is_empty():
		return null
	sap_xep(trump_kind)
	return my_cards[0]

# 2. Khi Bot là người Chặn: tìm lá nhỏ nhất chặn được target_card. Không có thì trả về null (để Bê)
func bot_choose_defense(target_card: Dictionary, trump_kind: String) -> Card:
	if my_cards.is_empty():
		return null
	sap_xep(trump_kind)
	for c in my_cards:
		if DietEval.can_beat(c, target_card, trump_kind):
			return c
	return null

# 3. Khi Bot là người Gửi bài: tìm lá có value nằm trong round_value_map (tránh gửi lá Chủ to khi bộ bài còn nhiều)
func bot_choose_throw_in(round_value_map: Dictionary, trump_kind: String, deck_remaining: int) -> Card:
	if my_cards.is_empty():
		return null
	sap_xep(trump_kind)
	for c in my_cards:
		if DietEval.can_hit(c, round_value_map):
			# Nếu còn bài bốc thì Bot giữ lại lá Chủ lớn (> 10) không gửi phí
			if deck_remaining > 0 and c.kind == trump_kind and DietEval.effective_val(c.value) > 10:
				continue
			return c
	return null
