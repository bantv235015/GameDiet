# diet_eval.gd
class_name DietEval

# Quy đổi value 15 (lá 2 trong tên file sprite 15_A..15_D) về 2 (nhỏ nhất trong bài tây chuẩn 2..14)
static func effective_val(raw_value: int) -> int:
	return 2 if raw_value == 15 else raw_value

# Kiểm tra lá bài chặn (hit) có chặn được lá bài tấn công (beat) hay không
# hit, beat có thể là Card hoặc Dictionary {"value": int, "kind": String}
static func can_beat(hit, beat, trump_kind: String) -> bool:
	var hit_kind: String = hit.kind if hit is Card else String(hit.get("kind", ""))
	var beat_kind: String = beat.kind if beat is Card else String(beat.get("kind", ""))
	var hit_val: int = effective_val(hit.value if hit is Card else int(hit.get("value", 0)))
	var beat_val: int = effective_val(beat.value if beat is Card else int(beat.get("value", 0)))

	if hit_kind == beat_kind:
		return hit_val >= beat_val
	else:
		return hit_kind == trump_kind

# Kiểm tra người chơi có được phép gửi lá bài `hit` vào bàn hay không
# round_value_map: Dictionary lưu các giá trị bài đã xuất hiện trong lượt
static func can_hit(hit, round_value_map: Dictionary) -> bool:
	var hit_raw_val: int = hit.value if hit is Card else int(hit.get("value", 0))
	var hit_eff_val: int = effective_val(hit_raw_val)
	return round_value_map.has(hit_raw_val) or round_value_map.has(hit_eff_val)

static func kind_symbol(k: String) -> String:
	match k:
		'A': return "♥ Cơ"
		'B': return "♦ Rô"
		'C': return "♣ Chuồn"
		'D': return "♠ Bích"
	return "?"

static func card_short_str(d: Dictionary) -> String:
	var v := int(d.get("value", 0))
	var k := String(d.get("kind", ""))
	var v_str := str(v)
	match v:
		11: v_str = "J"
		12: v_str = "Q"
		13: v_str = "K"
		14: v_str = "A"
		15, 2: v_str = "2"
	var k_sym := "?"
	match k:
		'A': k_sym = "♥"
		'B': k_sym = "♦"
		'C': k_sym = "♣"
		'D': k_sym = "♠"
	return v_str + k_sym
