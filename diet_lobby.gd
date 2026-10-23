# diet_lobby.gd
# Gắn script này vào Root Node (Control) của scene res://diet_lobby.tscn
extends Control

var lobby_id_label: Label
var action_btn: Button
var status_label: Label
var slot_cards: Array[Dictionary] = [] # Lưu tham chiếu UI của 6 vị trí

func _ready() -> void:
	_build_lobby_ui()
	DietNetwork.lobby_updated.connect(_refresh_lobby_ui)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	_refresh_lobby_ui()

func _build_lobby_ui() -> void:
	# Nền phòng chờ
	var bg := ColorRect.new()
	bg.color = Color(0.1, 0.22, 0.18, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	# 1. GÓC TRÊN BÊN TRÁI: ID CỦA LOBBY & NÚT COPY / RỜI PHÒNG
	var top_left := HBoxContainer.new()
	top_left.position = Vector2(28, 24)
	top_left.add_theme_constant_override("separation", 14)
	add_child(top_left)

	var btn_leave := Button.new()
	btn_leave.text = "⬅ Rời Lobby"
	btn_leave.custom_minimum_size = Vector2(110, 42)
	btn_leave.pressed.connect(_on_leave_pressed)
	top_left.add_child(btn_leave)

	lobby_id_label = Label.new()
	lobby_id_label.add_theme_font_size_override("font_size", 22)
	top_left.add_child(lobby_id_label)

	var btn_copy := Button.new()
	btn_copy.text = "📋 Copy ID"
	btn_copy.custom_minimum_size = Vector2(100, 42)
	btn_copy.pressed.connect(func():
		DisplayServer.clipboard_set(DietNetwork.lobby_id)
		status_label.text = "✅ Đã sao chép Lobby ID (%s) vào Clipboard!" % DietNetwork.lobby_id
	)
	top_left.add_child(btn_copy)

	# 2. GÓC TRÊN BÊN PHẢI: NÚT START (HOST) HOẶC SẴN SÀNG / HỦY SẴN SÀNG (THÀNH VIÊN)
	var vp_w := get_viewport_rect().size.x
	action_btn = Button.new()
	action_btn.custom_minimum_size = Vector2(210, 48)
	action_btn.position = Vector2(vp_w - 238, 22)
	action_btn.pressed.connect(_on_action_btn_pressed)
	add_child(action_btn)

	# 3. GIỮA MÀN HÌNH: 6 VỊ TRÍ NGƯỜI CHƠI (3 CỘT x 2 HÀNG)
	var center_box := VBoxContainer.new()
	center_box.position = Vector2(115, 115)
	center_box.custom_minimum_size = Vector2(920, 460)
	center_box.add_theme_constant_override("separation", 20)
	add_child(center_box)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 24)
	center_box.add_child(grid)

	slot_cards.clear()
	for i in range(6):
		var panel := PanelContainer.new()
		panel.custom_minimum_size = Vector2(288, 190)
		grid.add_child(panel)

		var vbox := VBoxContainer.new()
		vbox.alignment = BoxContainer.ALIGNMENT_CENTER
		vbox.add_theme_constant_override("separation", 10)
		panel.add_child(vbox)

		var avatar_rect := TextureRect.new()
		avatar_rect.custom_minimum_size = Vector2(76, 76)
		avatar_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		avatar_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		avatar_rect.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		vbox.add_child(avatar_rect)

		var name_lbl := Label.new()
		name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_lbl.add_theme_font_size_override("font_size", 18)
		vbox.add_child(name_lbl)

		var state_lbl := Label.new()
		state_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		state_lbl.add_theme_font_size_override("font_size", 15)
		vbox.add_child(state_lbl)

		slot_cards.append({
			"panel": panel,
			"avatar": avatar_rect,
			"name": name_lbl,
			"state": state_lbl
		})

	status_label = Label.new()
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.add_theme_font_size_override("font_size", 17)
	center_box.add_child(status_label)

func _refresh_lobby_ui() -> void:
	if lobby_id_label:
		lobby_id_label.text = "🔑 Lobby ID: %s" % DietNetwork.lobby_id

	var slots := DietNetwork.lobby_slots
	var my_id := multiplayer.get_unique_id() if multiplayer.has_multiplayer_peer() else 1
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
		var check := DietNetwork.can_host_start_match()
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
