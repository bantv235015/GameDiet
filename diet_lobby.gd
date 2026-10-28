# diet_lobby.gd
extends Control

const OLD_SIZE := Vector2(1920.0, 1080.0)

var bg_rect: ColorRect
var header_panel: PanelContainer
var center_box_node: VBoxContainer
var footer_panel: PanelContainer

var lobby_id_label: Label
var room_count_label: Label
var action_btn: Button
var status_label: Label
var slot_cards: Array[Dictionary] = []

func get_new_size() -> Vector2:
	return get_viewport_rect().size

func calc_pos(pos: Vector2) -> Vector2:
	return get_new_size() * pos / OLD_SIZE

func calc_size(sz: Vector2) -> Vector2:
	return get_new_size() * sz / OLD_SIZE

func _make_box(bg: Color, border: Color, bw: int = 2, radius: int = 4, shadow_size: int = 0, shadow_col: Color = Color(0, 0, 0, 0.5)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.shadow_size = shadow_size
	sb.shadow_color = shadow_col
	return sb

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
	if header_panel:
		header_panel.position = Vector2.ZERO
		header_panel.custom_minimum_size = Vector2(OLD_SIZE.x, 110.0)
		header_panel.scale = calc_size(Vector2.ONE)
	if center_box_node:
		center_box_node.position = calc_pos(Vector2(60.0, 150.0))
		center_box_node.scale = calc_size(Vector2.ONE)
	if footer_panel:
		footer_panel.position = calc_pos(Vector2(0.0, OLD_SIZE.y - 84.0))
		footer_panel.custom_minimum_size = Vector2(OLD_SIZE.x, 84.0)
		footer_panel.scale = calc_size(Vector2.ONE)

func _build_lobby_ui() -> void:
	# Nền xanh đen Cyberpunk
	bg_rect = ColorRect.new()
	bg_rect.color = Color("#05120d")
	bg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg_rect)

	# ================= 1. THANH HEADER TRÊN CÙNG =================
	header_panel = PanelContainer.new()
	var hdr_sb := _make_box(Color("#071912"), Color("#183d2c"), 2, 0)
	hdr_sb.content_margin_left = 36
	hdr_sb.content_margin_right = 36
	hdr_sb.content_margin_top = 14
	hdr_sb.content_margin_bottom = 14
	header_panel.add_theme_stylebox_override("panel", hdr_sb)
	add_child(header_panel)

	var hdr_hbox := HBoxContainer.new()
	hdr_hbox.add_theme_constant_override("separation", 32)
	header_panel.add_child(hdr_hbox)

	# Nút Rời Lobby (Đỏ hồng)
	var btn_leave := Button.new()
	btn_leave.text = "[→  RỜI LOBBY"
	btn_leave.custom_minimum_size = Vector2(220, 72)
	btn_leave.add_theme_font_size_override("font_size", 24)
	btn_leave.add_theme_color_override("font_color", Color("#ffffff"))
	btn_leave.add_theme_stylebox_override("normal", _make_box(Color("#d92648"), Color("#ff6b8b"), 2, 4))
	btn_leave.add_theme_stylebox_override("hover", _make_box(Color("#e11d48"), Color("#fda4af"), 2, 4))
	btn_leave.pressed.connect(_on_leave_pressed)
	hdr_hbox.add_child(btn_leave)

	# Nhãn Chế độ chơi
	#var mode_lbl := Label.new()
	#mode_lbl.text = "■  CHẾ ĐỘ: DIỆT ĐÊ\n    RANKED P2P"
	#mode_lbl.add_theme_font_size_override("font_size", 22)
	#mode_lbl.add_theme_color_override("font_color", Color("#34d399"))
	#hdr_hbox.add_child(mode_lbl)

	var spacer_left := Control.new()
	spacer_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_hbox.add_child(spacer_left)

	# Hộp hiển thị LOBBY ID & Nút COPY ID ở giữa
	var id_box := PanelContainer.new()
	var id_sb := _make_box(Color("#04100b"), Color("#1f4e39"), 2, 4)
	id_sb.content_margin_left = 24
	id_sb.content_margin_right = 18
	id_sb.content_margin_top = 10
	id_sb.content_margin_bottom = 10
	id_box.add_theme_stylebox_override("panel", id_sb)
	hdr_hbox.add_child(id_box)

	var id_hbox := HBoxContainer.new()
	id_hbox.add_theme_constant_override("separation", 24)
	id_box.add_child(id_hbox)

	var id_title := Label.new()
	id_title.text = "⌂ LOBBY\n    ID:"
	id_title.add_theme_font_size_override("font_size", 18)
	id_title.add_theme_color_override("font_color", Color("#34d399"))
	id_hbox.add_child(id_title)

	lobby_id_label = Label.new()
	lobby_id_label.add_theme_font_size_override("font_size", 42)
	lobby_id_label.add_theme_color_override("font_color", Color("#ffffff"))
	id_hbox.add_child(lobby_id_label)

	var btn_copy := Button.new()
	btn_copy.text = "⧉ COPY ID"
	btn_copy.custom_minimum_size = Vector2(150, 56)
	btn_copy.add_theme_font_size_override("font_size", 20)
	btn_copy.add_theme_color_override("font_color", Color("#6ee7b7"))
	btn_copy.add_theme_stylebox_override("normal", _make_box(Color("#0d3323"), Color("#2dd4bf"), 2, 4))
	btn_copy.add_theme_stylebox_override("hover", _make_box(Color("#144933"), Color("#6ee7b7"), 2, 4))
	btn_copy.pressed.connect(func():
		DisplayServer.clipboard_set(DietNetwork.lobby_id)
		status_label.text = "✓ Đã sao chép Lobby ID (%s) vào Clipboard!" % DietNetwork.lobby_id
	)
	id_hbox.add_child(btn_copy)

	var spacer_right := Control.new()
	spacer_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_hbox.add_child(spacer_right)

	# Trạng thái phòng & Nút BẮT ĐẦU TRẬN (Vàng kim)
	room_count_label = Label.new()
	room_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	room_count_label.add_theme_font_size_override("font_size", 20)
	room_count_label.add_theme_color_override("font_color", Color("#6ee7b7"))
	hdr_hbox.add_child(room_count_label)

	action_btn = Button.new()
	action_btn.custom_minimum_size = Vector2(360, 72)
	action_btn.add_theme_font_size_override("font_size", 26)
	action_btn.add_theme_color_override("font_color", Color("#111827"))
	action_btn.add_theme_stylebox_override("normal", _make_box(Color("#e5a926"), Color("#fde047"), 3, 4, 8, Color(0.9, 0.66, 0.15, 0.35)))
	action_btn.add_theme_stylebox_override("hover", _make_box(Color("#f59e0b"), Color("#fef08a"), 3, 4, 12, Color(0.95, 0.7, 0.2, 0.5)))
	action_btn.pressed.connect(_on_action_btn_pressed)
	hdr_hbox.add_child(action_btn)

	# ================= 2. LƯỚI 6 VỊ TRÍ NGƯỜI CHƠI (3 CỘT x 2 HÀNG) =================
	center_box_node = VBoxContainer.new()
	center_box_node.custom_minimum_size = Vector2(1800, 780)
	center_box_node.add_theme_constant_override("separation", 20)
	add_child(center_box_node)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 30)
	grid.add_theme_constant_override("v_separation", 28)
	center_box_node.add_child(grid)

	slot_cards.clear()
	for i in range(6):
		var panel := PanelContainer.new()
		panel.custom_minimum_size = Vector2(580, 360)
		grid.add_child(panel)

		var margin := MarginContainer.new()
		margin.add_theme_constant_override("margin_left", 24)
		margin.add_theme_constant_override("margin_right", 24)
		margin.add_theme_constant_override("margin_top", 18)
		margin.add_theme_constant_override("margin_bottom", 18)
		panel.add_child(margin)

		var vbox := VBoxContainer.new()
		vbox.add_theme_constant_override("separation", 12)
		margin.add_child(vbox)

		# Hàng trên của thẻ: [VỊ TRÍ 01] ... [18ms / CHỜ KẾT NỐI]
		var top_row := HBoxContainer.new()
		vbox.add_child(top_row)

		var pos_tag := PanelContainer.new()
		var pos_sb := _make_box(Color("#092118"), Color("#275942"), 1, 2)
		pos_sb.content_margin_left = 12
		pos_sb.content_margin_right = 12
		pos_sb.content_margin_top = 4
		pos_sb.content_margin_bottom = 4
		pos_tag.add_theme_stylebox_override("panel", pos_sb)
		top_row.add_child(pos_tag)

		var pos_lbl := Label.new()
		pos_lbl.text = "VỊ TRÍ 0%d" % (i + 1)
		pos_lbl.add_theme_font_size_override("font_size", 18)
		pos_lbl.add_theme_color_override("font_color", Color("#a7f3d0"))
		pos_tag.add_child(pos_lbl)

		var top_spacer := Control.new()
		top_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top_row.add_child(top_spacer)

		var ping_lbl := Label.new()
		ping_lbl.add_theme_font_size_override("font_size", 18)
		top_row.add_child(ping_lbl)
		
		var kick_button := Button.new()
		kick_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		kick_button.add_theme_font_size_override("font_size", 40)
		kick_button.custom_maximum_size = Vector2(40, 40)
		kick_button.add_theme_color_override("font_color", Color("#fb7185"))
		kick_button.text = "X %d" % i
		kick_button.pressed.connect(_on_kick_pressed.bind(kick_button.text))
		kick_button.visible = false
		top_row.add_child(kick_button)
		
		# Khung Avatar ở giữa
		var center_vbox := VBoxContainer.new()
		center_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
		center_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		center_vbox.add_theme_constant_override("separation", 10)
		vbox.add_child(center_vbox)

		var av_frame := PanelContainer.new()
		av_frame.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		center_vbox.add_child(av_frame)

		var avatar_rect := TextureRect.new()
		avatar_rect.custom_minimum_size = Vector2(128, 128)
		avatar_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		avatar_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		av_frame.add_child(avatar_rect)

		var empty_icon := Label.new()
		empty_icon.text = "♙"
		empty_icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_icon.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		empty_icon.custom_minimum_size = Vector2(100, 100)
		empty_icon.add_theme_font_size_override("font_size", 36)
		empty_icon.add_theme_color_override("font_color", Color("#10b981"))
		av_frame.add_child(empty_icon)

		var name_lbl := Label.new()
		name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_lbl.add_theme_font_size_override("font_size", 28)
		center_vbox.add_child(name_lbl)

		var sub_lbl := Label.new()
		sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub_lbl.add_theme_font_size_override("font_size", 18)
		center_vbox.add_child(sub_lbl)

		# Huy hiệu dưới cùng của thẻ
		var state_badge := PanelContainer.new()
		state_badge.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		vbox.add_child(state_badge)

		var state_lbl := Label.new()
		state_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		state_lbl.add_theme_font_size_override("font_size", 20)
		state_badge.add_child(state_lbl)

		slot_cards.append({
			"panel": panel,
			"ping": ping_lbl,
			"kick_button": kick_button,
			"av_frame": av_frame,
			"avatar": avatar_rect,
			"empty_icon": empty_icon,
			"name": name_lbl,
			"sub": sub_lbl,
			"state_badge": state_badge,
			"state": state_lbl
		})

	# ================= 3. THANH FOOTER DƯỚI ĐÁY =================
	footer_panel = PanelContainer.new()
	var ftr_sb := _make_box(Color("#061610"), Color("#163828"), 2, 0)
	ftr_sb.content_margin_left = 36
	ftr_sb.content_margin_right = 36
	footer_panel.add_theme_stylebox_override("panel", ftr_sb)
	add_child(footer_panel)

	var ftr_hbox := HBoxContainer.new()
	footer_panel.add_child(ftr_hbox)

	#var rules_lbl := Label.new()
	#rules_lbl.text = "🛡 LUẬT ĐẤU: TIÊU CHUẨN (3-6 NGƯỜI)    |    🪙 CƯỢC CƠ BẢN: 5,000 ĐIỂM"
	#rules_lbl.add_theme_font_size_override("font_size", 20)
	#rules_lbl.add_theme_color_override("font_color", Color("#eab308"))
	#ftr_hbox.add_child(rules_lbl)

	var ftr_spacer := Control.new()
	ftr_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ftr_hbox.add_child(ftr_spacer)

	status_label = Label.new()
	status_label.text = "ℹ Chủ phòng có thể nhấn 'BẮT ĐẦU TRẬN' khi có tối thiểu 3 người chơi sẵn sàng."
	status_label.add_theme_font_size_override("font_size", 20)
	status_label.add_theme_color_override("font_color", Color("#34d399"))
	ftr_hbox.add_child(status_label)

func _refresh_lobby_ui() -> void:
	if lobby_id_label:
		lobby_id_label.text = DietNetwork.lobby_id

	var slots = DietNetwork.lobby_slots
	var my_id := DietNetwork.my_peer_id
	var my_ready := false

	if room_count_label:
		room_count_label.text = "TRẠNG THÁI PHÒNG\n%d / 6 NGƯỜI CHƠI" % slots.size()
	var is_host = DietNetwork.is_host
	if is_host:
		action_btn.text = "▶  BẮT ĐẦU TRẬN  [%d/6]" % slots.size()
	else:
		action_btn.text = "✕  HỦY SẴN SÀNG" if my_ready else "✓  SẴN SÀNG CHIẾN"
		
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

			# Khung ngoài vàng rực cho Host hoặc bản thân
			if pid == my_id:
				ui.panel.add_theme_stylebox_override("panel", _make_box(Color("#0a2319"), Color("#eab308"), 3, 4, 16, Color(0.92, 0.7, 0.03, 0.25)))
				ui.av_frame.add_theme_stylebox_override("panel", _make_box(Color("#1c1917"), Color("#eab308"), 3, 2))
			else:
				ui.panel.add_theme_stylebox_override("panel", _make_box(Color("#092017"), Color("#10b981"), 2, 4))
				ui.av_frame.add_theme_stylebox_override("panel", _make_box(Color("#061710"), Color("#10b981"), 2, 2))

			#ui.ping.text = "📶 12ms" if DietNetwork.is_p2p_connected(pid) or is_slot_host else "📶 Online"
			#ui.ping.add_theme_color_override("font_color", Color("#34d399"))

			ui.avatar.visible = true
			ui.empty_icon.visible = false
			ui.avatar.texture = UserProfile.get_avatar_texture(p_avatar)
			ui.name.text = p_name
			ui.name.add_theme_color_override("font_color", Color("#ffffff"))
			ui.sub.visible = false
			if is_host: ui.kick_button.visible = false
			ui.state.visible = true
			ui.ping.visible = false
			
			if is_slot_host:
				ui.state.text = "♛ HOST • CHỦ PHÒNG"
				ui.state.add_theme_color_override("font_color", Color("#fde047"))
				var b_sb := _make_box(Color("#1f1a08"), Color("#eab308"), 2, 3)
				b_sb.content_margin_left = 18; b_sb.content_margin_right = 18; b_sb.content_margin_top = 6; b_sb.content_margin_bottom = 6
				ui.state_badge.add_theme_stylebox_override("panel", b_sb)
			elif is_slot_ready:
				ui.state.text = "✓ ĐÃ SẴN SÀNG"
				ui.state.add_theme_color_override("font_color", Color("#4ade80"))
				var b_sb := _make_box(Color("#06291a"), Color("#22c55e"), 2, 3)
				b_sb.content_margin_left = 18; b_sb.content_margin_right = 18; b_sb.content_margin_top = 6; b_sb.content_margin_bottom = 6
				ui.state_badge.add_theme_stylebox_override("panel", b_sb)
				if is_host: ui.kick_button.visible = true
			else:
				ui.state.text = "X CHƯA SẴN SÀNG"
				ui.state.add_theme_color_override("font_color", Color("#fb7185"))
				var b_sb := _make_box(Color("#2b0b14"), Color("#f43f5e"), 2, 3)
				b_sb.content_margin_left = 18; b_sb.content_margin_right = 18; b_sb.content_margin_top = 6; b_sb.content_margin_bottom = 6
				ui.state_badge.add_theme_stylebox_override("panel", b_sb)
				if is_host: ui.kick_button.visible = true
		else:
			ui.panel.add_theme_stylebox_override("panel", _make_box(Color("#061710"), Color("#193d2c"), 2, 4))
			ui.av_frame.add_theme_stylebox_override("panel", _make_box(Color("#04110c"), Color("#1e4d37"), 2, 2))
			ui.ping.text = "CHỜ KẾT NỐI"
			ui.ping.visible = true
			if is_host: ui.kick_button.visible = false
			ui.state.visible = false
			ui.state.remove_theme_color_override("font_color")
			ui.state_badge.remove_theme_stylebox_override("panel")
			ui.ping.add_theme_color_override("font_color", Color("#2d6a4f"))
			ui.avatar.visible = false
			ui.empty_icon.visible = true
			ui.name.text = "Vị trí %d" % (i + 1)
			ui.name.add_theme_color_override("font_color", Color("#34d399"))
			ui.sub.visible = true
			ui.sub.text = "[ TRỐNG ]"
			ui.sub.add_theme_color_override("font_color", Color("#2d6a4f"))

			#ui.state.text = "+ MỜI NGƯỜI CHƠI"
			#ui.state.add_theme_color_override("font_color", Color("#34d399"))
			#var b_sb := _make_box(Color("#051811"), Color("#1b4332"), 1, 3)
			#b_sb.content_margin_left = 16; b_sb.content_margin_right = 16; b_sb.content_margin_top = 6; b_sb.content_margin_bottom = 6
			#ui.state_badge.add_theme_stylebox_override("panel", b_sb)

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

func _on_kick_pressed(text) -> void:
	var pos: int = int(text.split(" ")[1])
	DietNetwork.force_leave(pos)
	pass
