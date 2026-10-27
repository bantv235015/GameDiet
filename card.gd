# card.gd
extends Node2D
class_name Card

signal drag_started(card: Card)
signal drag_moved(card: Card)
signal drag_ended(card: Card)

@export var value: int = 0     # 3..14 (A=14), 15 = heo (2)
@export var kind: String = ""  # 'A' ♥, 'B' ♦, 'C' ♣, 'D' ♠

const OLD_SIZE := Vector2(1920.0, 1080.0)

const CARD_FOLDER_PATH := "res://cards/"
const CARD_BACK_PATH := "res://cards/black_back_card.png"
const LIFT_Y := -30.0
const HOVER_LIFT_Y := -10.0
const DRAG_THRESHOLD := 18.0

static var _texture_cache: Dictionary = {}

var is_choose: bool = false
var is_face_up: bool = true
var interactable: bool = false

var base_pos: Vector2 = Vector2.ZERO
var base_rot_deg: float = 0.0
var base_scale: Vector2 = Vector2.ONE
var base_z_index: int = 0

# Trạng thái Balatro Feel
var is_hovered: bool = false
var is_pressing: bool = false
var is_dragging: bool = false
var is_animating_slam: bool = false

var _press_mouse_pos: Vector2 = Vector2.ZERO
var _drag_offset: Vector2 = Vector2.ZERO
var _prev_pos: Vector2 = Vector2.ZERO
var _velocity_x: float = 0.0
var _idle_phase: float = 0.0

@onready var sprite: Sprite2D = $Sprite2D if has_node("Sprite2D") else null
@onready var btn: Button = $Button if has_node("Button") else null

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
	_idle_phase = randf() * TAU
	if base_scale == Vector2.ONE:
		base_scale = calc_size(Vector2.ONE)
		scale = base_scale
	if btn:
		btn.flat = true
		btn.focus_mode = Control.FOCUS_NONE
		if not btn.gui_input.is_connected(_on_btn_gui_input):
			btn.gui_input.connect(_on_btn_gui_input)
	_refresh_visual()

func _process(delta: float) -> void:
	if is_animating_slam:
		return

	# Nếu là bài úp của đối thủ -> chỉ giữ cố định ở base_pos
	if not interactable or not is_face_up:
		position = position.lerp(base_pos, min(1.0, delta * 15.0))
		rotation_degrees = lerp(rotation_degrees, base_rot_deg, min(1.0, delta * 15.0))
		scale = scale.lerp(base_scale, min(1.0, delta * 15.0))
		if sprite:
			sprite.skew = lerp(sprite.skew, 0.0, min(1.0, delta * 15.0))
		return

	# 1. XỬ LÝ KHI ĐANG KÉO BÀI (DRAGGING)
	if is_dragging:
		var target_global := get_global_mouse_position() + _drag_offset
		var old_global_x := global_position.x
		global_position = global_position.lerp(target_global, min(1.0, delta * 28.0))

		# Quán tính lắc lư ngang theo tốc độ kéo chuột (Balatro Momentum Sway)
		var inst_vel = (global_position.x - old_global_x) / max(delta, 0.001)
		_velocity_x = lerp(_velocity_x, inst_vel, min(1.0, delta * 18.0))
		var target_rot := clampf(_velocity_x * 0.025, -22.0, 22.0)
		rotation_degrees = lerp(rotation_degrees, target_rot, min(1.0, delta * 18.0))

		scale = scale.lerp(base_scale * 1.18, min(1.0, delta * 18.0))
		if sprite:
			sprite.skew = lerp(sprite.skew, clampf(_velocity_x * 0.00015, -0.12, 0.12), min(1.0, delta * 15.0))
		drag_moved.emit(self)
		return

	# 2. XỬ LÝ KHI ĐỨNG YÊN / DI CHUỘT (HOVER) / CHỌN BÀI
	var target_pos := base_pos
	if is_choose:
		target_pos.y += calc_pos(Vector2(0.0, LIFT_Y)).y
	elif is_hovered:
		target_pos.y += calc_pos(Vector2(0.0, HOVER_LIFT_Y)).y

	# Nhịp thở nhẹ kiểu Balatro khi bài nằm trên tay
	var idle_bob := sin(Time.get_ticks_msec() * 0.0005 + _idle_phase) * calc_size(Vector2(0.0, 0.5)).y
	target_pos.y += idle_bob

	position = position.lerp(target_pos, min(1.0, delta * 18.0))

	var target_scale := base_scale * (1.12 if is_hovered else (1.05 if is_choose else 1.0))
	scale = scale.lerp(target_scale, min(1.0, delta * 18.0))

	if is_hovered:
		# Nghiêng 3D theo vị trí con trỏ chuột trên lá bài
		var local_m := get_local_mouse_position()
		var tilt_rot := clampf(local_m.x * 0.18, -8.0, 8.0)
		rotation_degrees = lerp(rotation_degrees, base_rot_deg + tilt_rot, min(1.0, delta * 16.0))
		if sprite:
			var target_skew := clampf(-local_m.x * local_m.y * 0.00015, -0.08, 0.08)
			sprite.skew = lerp(sprite.skew, target_skew, min(1.0, delta * 16.0))
	else:
		var idle_rot := cos(Time.get_ticks_msec() * 0.0025 + _idle_phase) * 0.8
		rotation_degrees = lerp(rotation_degrees, base_rot_deg + idle_rot, min(1.0, delta * 14.0))
		if sprite:
			sprite.skew = lerp(sprite.skew, 0.0, min(1.0, delta * 14.0))

func _on_mouse_entered() -> void:
	if not interactable or not is_face_up or is_dragging:
		return
	is_hovered = true
	z_index = base_z_index + 30
	# Hiệu ứng nảy nhẹ (Pop) ngay khoảnh khắc chuột chạm vào bài
	scale = base_scale * 1.16

func _on_mouse_exited() -> void:
	is_hovered = false
	if not is_dragging:
		z_index = base_z_index

func _on_btn_gui_input(event: InputEvent) -> void:
	if not interactable or not is_face_up:
		return

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			is_pressing = true
			_press_mouse_pos = get_global_mouse_position()
			_drag_offset = global_position - _press_mouse_pos
		else:
			if is_dragging:
				is_dragging = false
				is_pressing = false
				z_index = base_z_index
				drag_ended.emit(self)
			elif is_pressing:
				is_pressing = false
				set_choose(not is_choose)

	elif event is InputEventMouseMotion and is_pressing and not is_dragging:
		var scaled_drag_threshold := calc_size(Vector2(DRAG_THRESHOLD, 0.0)).x
		if get_global_mouse_position().distance_to(_press_mouse_pos) >= scaled_drag_threshold:
			is_dragging = true
			z_index = 100 # Nổi lên trên tất cả lá bài khác khi kéo
			drag_started.emit(self)

# Hiệu ứng đánh bài bay xuống bàn kiểu Balatro (Slam onto table)
func play_slam_animation(from_global_pos: Vector2, target_local_pos: Vector2, delay: float = 0.0) -> void:
	is_animating_slam = true
	base_pos = target_local_pos

	# Bắt đầu từ đúng tọa độ toàn cục của người chơi vừa đánh lá bài đó
	global_position = from_global_pos
	var start_local_pos := position

	# Khi còn ở trên tay người chơi thì lá bài to (1.15x), khi bay ra bàn thì thu nhỏ dần về base_scale (ví dụ 0.78x)
	var final_scale := base_scale
	scale = calc_size(Vector2(1.15, 1.15))
	var random_tilt := randf_range(-4.5, 4.5)
	rotation_degrees = randf_range(-18.0, 18.0)

	var duration := 0.52 # Chậm lại vừa đủ để mắt thường quan sát rõ đường bay từ người đánh ra bàn
	var tw := create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
		tw.tween_callback(func(): position = start_local_pos)

	tw.set_parallel(true)
	# Đường bay mượt mà (TRANS_CUBIC + EASE_OUT) từ vị trí người chơi tới ô trên bàn
	tw.tween_property(self, "position", target_local_pos, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	# Thu nhỏ lá bài dần khi hạ xuống mặt bàn
	tw.tween_property(self, "scale", final_scale, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(self, "rotation_degrees", random_tilt, duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	tw.chain().tween_callback(func():
		base_rot_deg = random_tilt
		is_animating_slam = false
	)

func setup(v: int, k: String, face_up: bool = true) -> void:
	value = v
	kind = k
	is_face_up = face_up
	_refresh_visual()

func set_face_up(face_up: bool) -> void:
	is_face_up = face_up
	_refresh_visual()

func get_score() -> int:
	return value * 4 + suit_rank(kind)

func get_diet_value() -> int:
	return 2 if value == 15 else value

static func suit_rank(k: String) -> int:
	match k:
		'D': return 0
		'C': return 1
		'B': return 2
		'A': return 3
	return 0

static func _get_cached_tex(path: String) -> Texture2D:
	if _texture_cache.has(path):
		return _texture_cache[path]
	if ResourceLoader.exists(path):
		var tex: Texture2D = load(path)
		_texture_cache[path] = tex
		return tex
	return null

func _refresh_visual() -> void:
	if not is_node_ready():
		await ready
	if not sprite:
		return
	if is_face_up and (value <= 0 or kind.is_empty()):
		return

	if not is_face_up:
		var back_tex := _get_cached_tex(CARD_BACK_PATH)
		if back_tex == null:
			back_tex = _get_cached_tex("res://black_back_card.png")
		if back_tex:
			sprite.texture = back_tex
		$Panel.scale = Vector2(0.64, 0.64)
		$Sprite2D.position = 0.8 * Vector2(71, 94)
		return
	var texture_path := "%s%d_%s.png" % [CARD_FOLDER_PATH, value, kind]
	var tex := _get_cached_tex(texture_path)
	if tex == null:
		var root_path := "res://%d_%s.png" % [value, kind]
		tex = _get_cached_tex(root_path)
	if tex:
		sprite.texture = tex
	else:
		push_warning("Không tìm thấy sprite lá bài: " + texture_path)
		
func set_choose(c: bool) -> void:
	if is_choose == c:
		return
	is_choose = c
	scale = base_scale * 1.18 # Nảy nhẹ khi click chọn

func to_dict() -> Dictionary:
	return {"value": value, "kind": kind}

static func from_dict(d: Dictionary) -> Card:
	var c: Card = preload("res://card.tscn").instantiate()
	c.setup(int(d.value), String(d.kind))
	return c
