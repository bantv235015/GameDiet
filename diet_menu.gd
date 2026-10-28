# diet_menu.gd
extends Control

const OLD_SIZE := Vector2(1920.0, 1080.0)

@onready var menu_bg2: Sprite2D = $MenuBg2 if has_node("MenuBg2") else null
@onready var main_margin: MarginContainer = $MarginContainer if has_node("MarginContainer") else null
@onready var title_margin: MarginContainer = $MarginContainer/VBoxContainer/MarginContainer
@onready var ip_input: LineEdit = $MarginContainer/VBoxContainer/HBoxContainer/IPInput
@onready var status: Label = $Status
@onready var title_label: Label = $MarginContainer/VBoxContainer/MarginContainer/TitleLabel
@onready var guide_label: Label = $GuideLabel
@onready var btn_offline: Button = $MarginContainer/VBoxContainer/BtnOffline
@onready var btn_host: Button = $MarginContainer/VBoxContainer/BtnHost
@onready var btn_join: Button = $MarginContainer/VBoxContainer/HBoxContainer/BtnJoin
@onready var btn_guide: Button = $BtnGuide
# UI Quản lý người dùng ở góc trên bên trái (Tự động khởi tạo)
var profile_panel: PanelContainer
var avatar_btn: TextureButton
var name_btn: Button
var name_edit: LineEdit
var avatar_popup: PanelContainer

var _orig_saved: bool = false
var _bg_orig_pos: Vector2 = Vector2.ZERO
var _bg_orig_scale: Vector2 = Vector2.ONE
var _margin_orig_pos: Vector2 = Vector2.ZERO
var _margin_orig_size: Vector2 = Vector2.ZERO
var _status_orig_size: Vector2 = Vector2.ZERO
var _status_orig_pos: Vector2 = Vector2.ZERO
var _guide_orig_size: Vector2 = Vector2.ZERO
var _guide_orig_pos: Vector2 = Vector2.ZERO
var _guide_btn_orig_size: Vector2 = Vector2.ZERO
var _guide_btn_orig_pos: Vector2 = Vector2.ZERO
var _title_margin_orig_bot: int = 0

# ===== HÀM TÍNH VỊ TRÍ & KÍCH THƯỚC THEO MÀN HÌNH MỚI =====
func get_new_size() -> Vector2:
	return get_viewport_rect().size

func calc_pos(pos: Vector2) -> Vector2:
	var new_size := get_new_size()
	return new_size * pos / OLD_SIZE

func calc_size(sz: Vector2) -> Vector2:
	var new_size := get_new_size()
	return new_size * sz / OLD_SIZE

func calc_num(num: int) -> int:
	var new_size := get_new_size()
	return new_size.x * num / OLD_SIZE.x

func resize_node_font(node, old_size) -> void:
	var new_size := get_new_size()
	var temp = new_size.x / OLD_SIZE.x
	node.add_theme_font_size_override("font_size", old_size * temp)
	return

func _ready() -> void:
	_save_orig_layout()
	if ip_input:
		ip_input.text = ""
		if not ip_input.gui_input.is_connected(_on_ip_input_gui_input):
			ip_input.gui_input.connect(_on_ip_input_gui_input)
	_build_top_left_profile_ui()
	_build_avatar_selector_popup()
	_refresh_profile_display()
	_resize_menu_nodes()
	if not get_tree().root.size_changed.is_connected(_resize_menu_nodes):
		get_tree().root.size_changed.connect(_resize_menu_nodes)

func _save_orig_layout() -> void:
	if _orig_saved:
		return
	_orig_saved = true
	if menu_bg2:
		_bg_orig_pos = menu_bg2.position
		_bg_orig_scale = menu_bg2.scale
	if main_margin:
		_margin_orig_pos = main_margin.position
		_margin_orig_size = main_margin.size
	if title_margin:
		_title_margin_orig_bot = title_margin.get_theme_constant("margin_bottom")
	if status:
		_status_orig_size = status.size
		_status_orig_pos = status.position
	if guide_label:
		_guide_orig_size = guide_label.size
		_guide_orig_pos = guide_label.position
	if btn_guide:
		_guide_btn_orig_size = btn_guide.size
		_guide_btn_orig_pos = btn_guide.position

func _resize_menu_nodes() -> void:
	_save_orig_layout()
	if menu_bg2:
		menu_bg2.position = calc_pos(_bg_orig_pos)
		menu_bg2.scale = calc_size(_bg_orig_scale)
	if profile_panel:
		profile_panel.position = calc_pos(Vector2(40.0, 40.0))
		profile_panel.scale = calc_size(Vector2.ONE)
	if avatar_popup:
		avatar_popup.position = calc_pos(Vector2(20.0, 95.0))
		avatar_popup.scale = calc_size(Vector2.ONE)
	if status:
		status.size = calc_size(_status_orig_size)
		status.position = calc_pos(_status_orig_pos)
	if guide_label:
		guide_label.size = calc_size(_guide_orig_size)
		guide_label.position = calc_pos(_guide_orig_pos)
	if btn_guide:
		btn_guide.position = calc_pos(_guide_btn_orig_pos)
		btn_guide.size = calc_size(_guide_btn_orig_size)
	for node in [btn_offline, btn_host, btn_join, ip_input, status]:
		if node: resize_node_font(node, 80)
	if title_label: resize_node_font(title_label, 300)
	if guide_label: resize_node_font(guide_label, 60)
	if btn_guide: resize_node_font(btn_guide, 60)
	if title_margin:
		title_margin.add_theme_constant_override("margin_bottom", calc_num(_title_margin_orig_bot))
	if main_margin:
		main_margin.position = calc_pos(_margin_orig_pos)
		main_margin.set_size(calc_size(_margin_orig_size))

func _is_web_or_mobile_browser() -> bool:
	return OS.has_feature("web")

func _on_ip_input_gui_input(event: InputEvent) -> void:
	var is_tap = (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed) \
		or (event is InputEventScreenTouch and event.pressed)
	if is_tap and _is_web_or_mobile_browser():
		get_viewport().set_input_as_handled()
		var js_code := "window.prompt('Nhập mã Lobby ID (6 ký tự):', '%s');" % ip_input.text
		var res = JavaScriptBridge.eval(js_code)
		if res != null and typeof(res) == TYPE_STRING:
			ip_input.text = String(res).strip_edges().to_upper()
	elif is_tap:
		DisplayServer.virtual_keyboard_show(ip_input.text)

# ===== DỰNG GIAO DIỆN QUẢN LÝ NGƯỜI DÙNG Ở GÓC TRÊN BÊN TRÁI =====
func _build_top_left_profile_ui() -> void:
	profile_panel = PanelContainer.new()
	profile_panel.position = calc_pos(Vector2(40, 40))
	profile_panel.scale = calc_size(Vector2.ONE)
	add_child(profile_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	profile_panel.add_child(margin)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	margin.add_child(hbox)

	# Nút Avatar (Bấm vào để mở bảng chọn Avatar)
	avatar_btn = TextureButton.new()
	avatar_btn.custom_minimum_size = Vector2(200, 200)
	avatar_btn.ignore_texture_size = true
	avatar_btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	avatar_btn.tooltip_text = "Bấm để đổi Avatar"
	avatar_btn.pressed.connect(_on_avatar_clicked)
	hbox.add_child(avatar_btn)

	var vbox_info := VBoxContainer.new()
	vbox_info.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_child(vbox_info)

	var hint_lbl := Label.new()
	hint_lbl.text = "Hồ sơ:"
	hint_lbl.add_theme_font_size_override("font_size", 50)
	hint_lbl.modulate = Color(0.8, 0.85, 0.8)
	vbox_info.add_child(hint_lbl)

	# Nút hiển thị Tên (Bấm vào để hiện ô sửa tên)
	name_btn = Button.new()
	name_btn.flat = true
	name_btn.add_theme_font_size_override("font_size", 50)
	name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_btn.pressed.connect(_on_name_clicked)
	vbox_info.add_child(name_btn)

	# Ô nhập tên (Ẩn mặc định, hiện ra khi bấm vào tên, nhấn Enter hoặc click ra ngoài tự lưu)
	name_edit = LineEdit.new()
	name_edit.custom_minimum_size = Vector2(200, 60)
	name_edit.add_theme_font_size_override("font_size", 50)
	name_edit.visible = false
	name_edit.text_submitted.connect(_on_name_submitted)
	name_edit.focus_exited.connect(_on_name_focus_exited)
	vbox_info.add_child(name_edit)

func _build_avatar_selector_popup() -> void:
	avatar_popup = PanelContainer.new()
	avatar_popup.visible = false
	avatar_popup.position = calc_pos(Vector2(40, 270))
	avatar_popup.scale = calc_size(Vector2.ONE)
	avatar_popup.z_index = 50
	add_child(avatar_popup)

	var popup_margin := MarginContainer.new()
	popup_margin.add_theme_constant_override("margin_left", 24)
	popup_margin.add_theme_constant_override("margin_right", 24)
	popup_margin.add_theme_constant_override("margin_top", 20)
	popup_margin.add_theme_constant_override("margin_bottom", 24)
	avatar_popup.add_child(popup_margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 20)
	popup_margin.add_child(vbox)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 20)
	vbox.add_child(header)

	var title := Label.new()
	title.text = "Chọn Avatar của bạn:"
	title.add_theme_font_size_override("font_size", 42)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title)

	var close_btn := Button.new()
	close_btn.text = " X "
	close_btn.custom_minimum_size = Vector2(72, 72)
	close_btn.add_theme_font_size_override("font_size", 40)
	close_btn.pressed.connect(func(): avatar_popup.visible = false)
	header.add_child(close_btn)

	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 24)
	vbox.add_child(grid)

	if UserProfile.available_avatars.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "Chưa có ảnh trong res://sprite/character_avatar"
		empty_lbl.add_theme_font_size_override("font_size", 32)
		vbox.add_child(empty_lbl)
	else:
		for path in UserProfile.available_avatars:
			var item_btn := TextureButton.new()
			item_btn.custom_minimum_size = Vector2(160, 160)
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
		name_btn.text = UserProfile.player_name
	if name_edit:
		name_edit.text = UserProfile.player_name

func _on_avatar_clicked() -> void:
	avatar_popup.visible = not avatar_popup.visible

func _on_name_clicked() -> void:
	if _is_web_or_mobile_browser():
		var js_code := "window.prompt('Nhập tên hiển thị của bạn:', '%s');" % UserProfile.player_name
		var res = JavaScriptBridge.eval(js_code)
		if res != null and typeof(res) == TYPE_STRING and not String(res).strip_edges().is_empty():
			_on_name_submitted(String(res))
		return

	name_btn.visible = false
	name_edit.visible = true
	name_edit.text = UserProfile.player_name
	name_edit.grab_focus()
	name_edit.select_all()
	DisplayServer.virtual_keyboard_show(name_edit.text)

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
	var err = DietNetwork.host_game()
	if err != OK:
		status.text = "Lỗi tạo Lobby: %d" % err
		return
	get_tree().change_scene_to_file("res://diet_lobby.tscn")

func _on_btn_join_pressed() -> void:
	var lobby_code := ip_input.text.strip_edges() if ip_input else ""
	if lobby_code.is_empty():
		status.text = "[!!] Vui lòng nhập Lobby ID (6 ký tự) từ chủ phòng!"
		return
	var err := DietNetwork.join_by_lobby_id(lobby_code)
	if err != OK:
		status.text = "Lỗi khởi tạo P2P: %d" % err
		return
	status.text = "Đang gia nhập phòng [%s]..." % lobby_code.to_upper()
	if not DietNetwork.lobby_updated.is_connected(_on_connected):
		DietNetwork.lobby_updated.connect(_on_connected, CONNECT_ONE_SHOT)

func _on_btn_guide_pressed() -> void:
	guide_label.visible = !guide_label.visible
	pass

func _on_connected() -> void:
	get_tree().change_scene_to_file("res://diet_lobby.tscn")

func _on_failed() -> void:
	status.text = "Không tìm thấy Lobby với ID này!"
