# diet_lobby.gd
# Gắn script này vào Root Node (Control) của scene res://diet_lobby.tscn
extends Control

const OLD_SIZE := Vector2(1920.0, 1080.0)

# Tọa độ chuẩn trên khung thiết kế 1920x1080
const TOP_LEFT_POS := Vector2(40.0, 36.0)
const ACTION_BTN_POS := Vector2(OLD_SIZE.x - 380.0, 36.0) # 1920 - 340 (width) - 40 (margin) = 1540
const CENTER_BOX_POS := Vector2(140.0, 160.0)             # Căn giữa ngang: (1920 - 1640) / 2 = 140

var bg_rect: ColorRect
var top_left_box: HBoxContainer
var center_box_node: VBoxContainer
var lobby_id_label: Label
var action_btn: Button
var status_label: Label
var slot_cards: Array[Dictionary] = [] # Lưu tham chiếu UI của 6 vị trí

# ===== HÀM TÍNH VỊ TRÍ & KÍCH THƯỚC THEO MÀN HÌNH MỚI =====
func get_new_size() -> Vector2:
	return get_viewport_rect().size

func calc_pos(pos: Vector2) -> Vector2:
	var new_size := get_new_size()
	return new_size * pos / OLD_SIZE

func calc_size(sz: Vector2) -> Vector2:
	var new_size := get_new_size()
	return new_size * sz / OLD_SIZE

func _ready() -> void:
	_build_lobby_ui()
	_resize_lobby_ui()
	if not get_tree().root.size_changed.is_connected(_resize_lobby_ui):
		get_tree().root.size_changed.connect(_resize_lobby_ui)
	DietNetwork.lobby_updated.connect(_refresh_lobby_ui)
	_refresh_lobby_ui()

func _resize_lobby_ui() -> void:
	if bg_rect:
		bg_rect.position = Vector2.ZERO
		bg_rect.size = get_new_size()
	if top_left_box:
		top_left_box.position = calc_pos(TOP_LEFT_POS)
		top_left_box.scale = calc_size(Vector2.ONE)
	if action_btn:
		action_btn.position = calc_pos(ACTION_BTN_POS)
		action_btn.scale = calc_size(Vector2.ONE)
	if center_box_node:
		center_box_node.position = calc_pos(CENTER_BOX_POS)
		center_box_node.scale = calc_size(Vector2.ONE)

func _build_lobby_ui() -> void:
	# Nền phòng chờ
	bg_rect = ColorRect.new()
	bg_rect.color = Color(0.1, 0.22, 0.18, 1.0)
	bg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg_rect)

	# 1. GÓC TRÊN BÊN TRÁI: ID CỦA LOBBY & NÚT COPY / RỜI PHÒNG
	top_left_box = HBoxContainer.new()
	top_left_box.position = calc_pos(TOP_LEFT_POS)
	top_left_box.scale = calc_size(Vector2.ONE)
	top_left_box.add_theme_constant_override("separation", 28)
	add_child(top_left_box)

	var btn_leave := Button.new()
	btn_leave.text = "⬅ Rời Lobby"
	btn_leave.add_theme_font_size_override("font_size", 32)
	btn_leave.custom_minimum_size = Vector2(240, 84)
	btn_leave.pressed.connect(_on_leave_pressed)
	top_left_box.add_child(btn_leave)

	lobby_id_label = Label.new()
	lobby_id_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lobby_id_label.add_theme_font_size_override("font_size", 38)
	top_left_box.add_child(lobby_id_label)

	var btn_copy := Button.new()
	btn_copy.text = "📋 Copy ID"
	btn_copy.add_theme_font_size_override("font_size", 32)
	btn_copy.custom_minimum_size = Vector2(220, 84)
	btn_copy.pressed.connect(func():
		DisplayServer.clipboard_set(DietNetwork.lobby_id)
		status_label.text = "✅ Đã sao chép Lobby ID (%s) vào Clipboard!" % DietNetwork.lobby_id
	)
	top_left_box.add_child(btn_copy)

	# 2. GÓC TRÊN BÊN PHẢI: NÚT START (HOST) HOẶC SẴN SÀNG / HỦY SẴN SÀNG (THÀNH VIÊN)
	action_btn = Button.new()
	action_btn.custom_minimum_size = Vector2(340, 84)
	action_btn.add_theme_font_size_override("font_size", 34)
	action_btn.position = calc_pos(ACTION_BTN_POS)
	action_btn.scale = calc_size(Vector2.ONE)
	action_btn.pressed.connect(_on_action_btn_pressed)
	add_child(action_btn)

	# 3. GIỮA MÀN HÌNH: 6 VỊ TRÍ NGƯỜI CHƠI (3 CỘT x 2 HÀNG: 3*520 + 2*40 = 1640px)
	center_box_node = VBoxContainer.new()
	center_box_node.position = calc_pos(CENTER_BOX_POS)
	center_box_node.custom_minimum_size = Vector2(1640, 860)
	center_box_node.scale = calc_size(Vector2.ONE)
	center_box_node.add_theme_constant_override("separation", 32)
	add_child(center_box_node)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 40)
	grid.add_theme_constant_override("v_separation", 36)
	center_box_node.add_child(grid)

	slot_cards.clear()
	for i in range(6):
		var panel := PanelContainer.new()
		panel.custom_minimum_size = Vector2(520, 360)
		grid.add_child(panel)

		var vbox := VBoxContainer.new()
		vbox.alignment = BoxContainer.ALIGNMENT_CENTER
		vbox.add_theme_constant_override("separation", 16)
		panel.add_child(vbox)

		var avatar_rect := TextureRect.new()
		avatar_rect.custom_minimum_size = Vector2(160, 160)
		avatar_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		avatar_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		avatar_rect.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		vbox.add_child(avatar_rect)

		var name_lbl := Label.new()
		name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_lbl.add_theme_font_size_override("font_size", 32)
		vbox.add_child(name_lbl)

		var state_lbl := Label.new()
		state_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		state_lbl.add_theme_font_size_override("font_size", 26)
		vbox.add_child(state_lbl)

		slot_cards.append({
			"panel": panel,
			"avatar": avatar_rect,
			"name": name_lbl,
			"state": state_lbl
		})

	status_label = Label.new()
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.add_theme_font_size_override("font_size", 28)
	center_box_node.add_child(status_label)

func _refresh_lobby_ui() -> void:
	if lobby_id_label:
		lobby_id_label.text = "🔑 Lobby ID: %s" % DietNetwork.lobby_id

	var slots = DietNetwork.lobby_slots
	var my_id := DietNetwork.my_peer_id
	var my_ready := false

	for i in range(6):
		var ui := slot_cards[i]
		if i < slots.size():
			var data: Dictionary = slots[i]
			var p_name := String(data.get("name", "Player"))
			var p_avatar := String(data.get("avatar", ""))
			var is_slot_host := bool(data.get("is_host", false))
			var is_slot_ready := bool(data.get("ready", false))
			var pid := int(data.get("peer_id", 0))

			if pid == my_id:
				my_ready = is_slot_ready
				p_name += " (Bạn)"

			ui.avatar.visible = true
			ui.avatar.texture = UserProfile.get_avatar_texture(p_avatar)
			ui.name.text = p_name

			if is_slot_host:
				ui.state.text = "👑 Host"
				ui.state.modulate = Color(1.0, 0.85, 0.25)
			elif is_slot_ready:
				ui.state.text = "✅ Sẵn sàng"
				ui.state.modulate = Color(0.35, 1.0, 0.45)
			else:
				ui.state.text = "⏳ Chưa sẵn sàng"
				ui.state.modulate = Color(1.0, 0.55, 0.45)
		else:
			ui.avatar.visible = false
			ui.name.text = "Vị trí %d" % (i + 1)
			ui.state.text = "[ Trống ]"
			ui.state.modulate = Color(0.6, 0.65, 0.6)

	if DietNetwork.is_host:
		action_btn.text = "▶ START (%d/6)" % slots.size()
	else:
		action_btn.text = "Hủy Sẵn Sàng" if my_ready else "✋ Sẵn Sàng"

func _on_action_btn_pressed() -> void:
	if DietNetwork.is_host:
		var check = DietNetwork.can_host_start_match()
		if not bool(check.ok):
			status_label.text = String(check.reason)
			return
		DietNetwork.request_start_match()
	else:
		DietNetwork.toggle_ready()

func _on_leave_pressed() -> void:
	DietNetwork.leave()
	get_tree().change_scene_to_file("res://diet_menu.tscn")

func _on_server_disconnected() -> void:
	DietNetwork.leave()
	get_tree().change_scene_to_file("res://diet_menu.tscn")
