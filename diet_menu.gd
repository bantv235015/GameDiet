# diet_menu.gd
extends Control

@onready var ip_input: LineEdit = $VBoxContainer/IPInput
@onready var status: Label = $VBoxContainer/Status

# UI Quản lý người dùng ở góc trên bên trái (Tự động khởi tạo)
var avatar_btn: TextureButton
var name_btn: Button
var name_edit: LineEdit
var avatar_popup: PanelContainer

func _ready() -> void:
	if ip_input:
		ip_input.placeholder_text = "Nhập Lobby ID (Để trống = Local)"
		ip_input.text = ""
	_build_top_left_profile_ui()
	_build_avatar_selector_popup()
	_refresh_profile_display()

# ===== DỰNG GIAO DIỆN QUẢN LÝ NGƯỜI DÙNG Ở GÓC TRÊN BÊN TRÁI =====
func _build_top_left_profile_ui() -> void:
	var panel := PanelContainer.new()
	panel.position = Vector2(20, 20)
	add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	margin.add_child(hbox)

	# Nút Avatar (Bấm vào để mở bảng chọn Avatar)
	avatar_btn = TextureButton.new()
	avatar_btn.custom_minimum_size = Vector2(56, 56)
	avatar_btn.ignore_texture_size = true
	avatar_btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	avatar_btn.tooltip_text = "Bấm để đổi Avatar"
	avatar_btn.pressed.connect(_on_avatar_clicked)
	hbox.add_child(avatar_btn)

	var vbox_info := VBoxContainer.new()
	vbox_info.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_child(vbox_info)

	var hint_lbl := Label.new()
	hint_lbl.text = "Hồ sơ người chơi (Bấm tên để sửa):"
	hint_lbl.add_theme_font_size_override("font_size", 11)
	hint_lbl.modulate = Color(0.8, 0.85, 0.8)
	vbox_info.add_child(hint_lbl)

	# Nút hiển thị Tên (Bấm vào để hiện ô sửa tên)
	name_btn = Button.new()
	name_btn.flat = true
	name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_btn.pressed.connect(_on_name_clicked)
	vbox_info.add_child(name_btn)

	# Ô nhập tên (Ẩn mặc định, hiện ra khi bấm vào tên, nhấn Enter hoặc click ra ngoài tự lưu)
	name_edit = LineEdit.new()
	name_edit.custom_minimum_size = Vector2(170, 30)
	name_edit.visible = false
	name_edit.text_submitted.connect(_on_name_submitted)
	name_edit.focus_exited.connect(_on_name_focus_exited)
	vbox_info.add_child(name_edit)

func _build_avatar_selector_popup() -> void:
	avatar_popup = PanelContainer.new()
	avatar_popup.visible = false
	avatar_popup.position = Vector2(20, 95)
	avatar_popup.z_index = 50
	add_child(avatar_popup)

	var vbox := VBoxContainer.new()
	avatar_popup.add_child(vbox)

	var header := HBoxContainer.new()
	vbox.add_child(header)

	var title := Label.new()
	title.text = "Chọn Avatar của bạn:"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "✖"
	close_btn.pressed.connect(func(): avatar_popup.visible = false)
	header.add_child(close_btn)

	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	vbox.add_child(grid)

	if UserProfile.available_avatars.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "Chưa có ảnh trong res://sprite/character_avatar"
		vbox.add_child(empty_lbl)
	else:
		for path in UserProfile.available_avatars:
			var item_btn := TextureButton.new()
			item_btn.custom_minimum_size = Vector2(64, 64)
			item_btn.ignore_texture_size = true
			item_btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
			item_btn.texture_normal = UserProfile.get_avatar_texture(path)
			item_btn.pressed.connect(func():
				UserProfile.save_profile(UserProfile.player_name, path)
				_refresh_profile_display()
				avatar_popup.visible = false
			)
			grid.add_child(item_btn)

func _refresh_profile_display() -> void:
	if avatar_btn:
		avatar_btn.texture_normal = UserProfile.get_avatar_texture(UserProfile.avatar_path)
	if name_btn:
		name_btn.text = "✏️ " + UserProfile.player_name
	if name_edit:
		name_edit.text = UserProfile.player_name

func _on_avatar_clicked() -> void:
	avatar_popup.visible = not avatar_popup.visible

func _on_name_clicked() -> void:
	name_btn.visible = false
	name_edit.visible = true
	name_edit.text = UserProfile.player_name
	name_edit.grab_focus()
	name_edit.select_all()

func _on_name_submitted(new_text: String) -> void:
	UserProfile.save_profile(new_text, UserProfile.avatar_path)
	name_edit.visible = false
	name_btn.visible = true
	_refresh_profile_display()

func _on_name_focus_exited() -> void:
	if name_edit.visible:
		_on_name_submitted(name_edit.text)

# ===== CÁC NÚT CHẾ ĐỘ CHƠI =====
func _on_btn_offline_pressed() -> void:
	DietNetwork.start_offline()
	get_tree().change_scene_to_file("res://diet_game.tscn")

func _on_btn_host_pressed() -> void:
	var err := DietNetwork.host_game()
	if err != OK:
		status.text = "Lỗi tạo Lobby: %d" % err
		return
	get_tree().change_scene_to_file("res://diet_lobby.tscn")

func _on_btn_join_pressed() -> void:
	var lobby_code := ip_input.text.strip_edges() if ip_input else ""
	var err := DietNetwork.join_by_lobby_id(lobby_code)
	if err != OK:
		status.text = "Lỗi tìm Lobby: %d" % err
		return
	status.text = "Đang kết nối vào Lobby..."
	if not multiplayer.connected_to_server.is_connected(_on_connected):
		multiplayer.connected_to_server.connect(_on_connected, CONNECT_ONE_SHOT)
	if not multiplayer.connection_failed.is_connected(_on_failed):
		multiplayer.connection_failed.connect(_on_failed, CONNECT_ONE_SHOT)

func _on_connected() -> void:
	get_tree().change_scene_to_file("res://diet_lobby.tscn")

func _on_failed() -> void:
	status.text = "❌ Không tìm thấy Lobby với ID này!"
