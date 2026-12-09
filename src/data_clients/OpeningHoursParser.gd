class_name OpeningHoursParser
extends RefCounted

enum OpenState {
	OPEN,
	CLOSING_SOON,
	CLOSED,
	UNKNOWN,
}

const CLOSING_SOON_MINUTES: int = 30
const MINUTES_PER_DAY: int = 1440

const WEEKDAY_MAP: Dictionary = {
	"Mo": 0,
	"Tu": 1,
	"We": 2,
	"Th": 3,
	"Fr": 4,
	"Sa": 5,
	"Su": 6,
}


static func evaluate(
	expr: String,
	weekday_0_mon: int,
	minute_of_day: int,
	is_public_holiday: bool = false
) -> int:
	var trimmed: String = expr.strip_edges()
	if trimmed.is_empty():
		return OpenState.UNKNOWN
	if weekday_0_mon < 0 or weekday_0_mon > 6:
		return OpenState.UNKNOWN
	if minute_of_day < 0 or minute_of_day >= MINUTES_PER_DAY:
		return OpenState.UNKNOWN
	if trimmed == "24/7":
		return OpenState.OPEN

	var fallback_chains: PackedStringArray = trimmed.split("||", false)
	if fallback_chains.is_empty():
		return OpenState.UNKNOWN

	var saw_unknown: bool = false
	for chain_idx: int in range(fallback_chains.size()):
		var chain: String = fallback_chains[chain_idx].strip_edges()
		if chain.is_empty():
			continue
		var chain_state: int = _evaluate_chain(chain, weekday_0_mon, minute_of_day, is_public_holiday)
		if chain_state == OpenState.OPEN or chain_state == OpenState.CLOSING_SOON:
			return chain_state
		if chain_state == OpenState.UNKNOWN:
			saw_unknown = true

	if saw_unknown:
		return OpenState.UNKNOWN
	return OpenState.CLOSED


static func _evaluate_chain(
	chain: String,
	weekday_0_mon: int,
	minute_of_day: int,
	is_public_holiday: bool
) -> int:
	var rules: PackedStringArray = chain.split(";", false)
	if rules.is_empty():
		return OpenState.UNKNOWN

	var any_rule_matched: bool = false
	var current_state: int = OpenState.CLOSED

	for i: int in range(rules.size()):
		var rule: String = rules[i].strip_edges()
		if rule.is_empty():
			continue
		if rule == "24/7":
			any_rule_matched = true
			current_state = OpenState.OPEN
			continue

		var split_res: Dictionary = _split_rule_selectors(rule)
		var day_part: String = split_res["day_part"]
		var time_part: String = split_res["time_part"]

		var day_info: Dictionary = _parse_day_selector(day_part)
		if not day_info["valid"]:
			return OpenState.UNKNOWN

		var matches_today: bool = _day_matches(day_info, weekday_0_mon, is_public_holiday)
		var prev_day: int = (weekday_0_mon + 6) % 7
		var matches_prev_day: bool = _day_matches(day_info, prev_day, is_public_holiday)

		if time_part.is_empty():
			if matches_today:
				any_rule_matched = true
				current_state = OpenState.OPEN
			continue

		var time_lower: String = time_part.to_lower()
		if time_lower == "off" or time_lower == "closed":
			if matches_today:
				any_rule_matched = true
				current_state = OpenState.CLOSED
			continue
		if time_lower == "open":
			if matches_today:
				any_rule_matched = true
				current_state = OpenState.OPEN
			continue

		var spans: Array[Vector2i] = _parse_time_ranges(time_part)
		if spans.is_empty():
			return OpenState.UNKNOWN

		if not matches_today and not matches_prev_day:
			continue

		var rule_state: int = OpenState.CLOSED
		var rule_applies: bool = false

		for s_idx: int in range(spans.size()):
			var span: Vector2i = spans[s_idx]
			var start_min: int = span.x
			var end_min: int = span.y

			if start_min < end_min:
				if matches_today:
					rule_applies = true
					if minute_of_day >= start_min and minute_of_day < end_min:
						if start_min == 0 and end_min == MINUTES_PER_DAY:
							rule_state = OpenState.OPEN
						else:
							var rem: int = end_min - minute_of_day
							rule_state = OpenState.CLOSING_SOON if rem <= CLOSING_SOON_MINUTES else OpenState.OPEN
						break
			else:
				# Overnight span: [start_min, 1440) on selected day, [0, end_min) on following day.
				if matches_today:
					rule_applies = true
					if minute_of_day >= start_min:
						var rem_overnight: int = (MINUTES_PER_DAY - minute_of_day) + end_min
						rule_state = OpenState.CLOSING_SOON if rem_overnight <= CLOSING_SOON_MINUTES else OpenState.OPEN
						break
				if matches_prev_day:
					rule_applies = true
					if minute_of_day < end_min:
						var rem_morning: int = end_min - minute_of_day
						rule_state = OpenState.CLOSING_SOON if rem_morning <= CLOSING_SOON_MINUTES else OpenState.OPEN
						break

		if rule_applies:
			any_rule_matched = true
			current_state = rule_state

	if not any_rule_matched:
		return OpenState.CLOSED
	return current_state


static func _split_rule_selectors(rule: String) -> Dictionary:
	var n: int = rule.length()
	var split_idx: int = -1
	var i: int = 0
	while i < n:
		var ch: String = rule[i]
		if ch == " " or ch == "\t":
			var j: int = i + 1
			while j < n and (rule[j] == " " or rule[j] == "\t"):
				j += 1
			if j < n:
				var next_slice: String = rule.substr(j)
				if _starts_with_time_or_keyword(next_slice):
					split_idx = j
					break
		i += 1

	if split_idx == -1:
		if _starts_with_time_or_keyword(rule):
			return {"day_part": "", "time_part": rule}
		return {"day_part": rule, "time_part": ""}

	var day_part: String = rule.substr(0, split_idx).strip_edges()
	var time_part: String = rule.substr(split_idx).strip_edges()
	return {"day_part": day_part, "time_part": time_part}


static func _starts_with_time_or_keyword(s: String) -> bool:
	if s.is_empty():
		return false
	var c0: int = s.unicode_at(0)
	if c0 >= 48 and c0 <= 57:
		return true
	var lower: String = s.to_lower()
	if lower == "off" or lower == "closed" or lower == "open":
		return true
	if lower.begins_with("off ") or lower.begins_with("closed ") or lower.begins_with("open "):
		return true
	if lower.begins_with("sunrise") or lower.begins_with("sunset") or lower.begins_with("dawn") or lower.begins_with("dusk"):
		return true
	return false


static func _parse_day_selector(day_part: String) -> Dictionary:
	if day_part.is_empty():
		return {"valid": true, "all_days": true, "days": 0x7F, "ph": false}

	var tokens: PackedStringArray = day_part.split(",", false)
	if tokens.is_empty():
		return {"valid": false, "all_days": false, "days": 0, "ph": false}

	var days_mask: int = 0
	var ph: bool = false

	for i: int in range(tokens.size()):
		var tok: String = tokens[i].strip_edges()
		if tok.is_empty():
			return {"valid": false, "all_days": false, "days": 0, "ph": false}
		if tok == "PH":
			ph = true
			continue
		if tok == "SH":
			return {"valid": false, "all_days": false, "days": 0, "ph": false}

		if tok.contains("-"):
			var parts: PackedStringArray = tok.split("-", false)
			if parts.size() != 2:
				return {"valid": false, "all_days": false, "days": 0, "ph": false}
			var a: String = parts[0].strip_edges()
			var b: String = parts[1].strip_edges()
			if not WEEKDAY_MAP.has(a) or not WEEKDAY_MAP.has(b):
				return {"valid": false, "all_days": false, "days": 0, "ph": false}
			var start_d: int = int(WEEKDAY_MAP[a])
			var end_d: int = int(WEEKDAY_MAP[b])
			var d: int = start_d
			while true:
				days_mask |= (1 << d)
				if d == end_d:
					break
				d = (d + 1) % 7
		else:
			if not WEEKDAY_MAP.has(tok):
				return {"valid": false, "all_days": false, "days": 0, "ph": false}
			days_mask |= (1 << int(WEEKDAY_MAP[tok]))

	return {"valid": true, "all_days": false, "days": days_mask, "ph": ph}


static func _day_matches(day_info: Dictionary, weekday_0_mon: int, is_public_holiday: bool) -> bool:
	if day_info["all_days"]:
		return true
	var days_mask: int = int(day_info["days"])
	var ph: bool = bool(day_info["ph"])
	if (days_mask & (1 << weekday_0_mon)) != 0:
		return true
	if ph and is_public_holiday:
		return true
	return false


static func _parse_time_ranges(time_part: String) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var tokens: PackedStringArray = time_part.split(",", false)
	if tokens.is_empty():
		return result

	for i: int in range(tokens.size()):
		var tok: String = tokens[i].strip_edges()
		if tok.is_empty():
			return []
		var parts: PackedStringArray = tok.split("-", false)
		if parts.size() != 2:
			return []
		var start_min: int = _parse_hhmm(parts[0].strip_edges())
		var end_min: int = _parse_hhmm(parts[1].strip_edges())
		if start_min < 0 or end_min < 0:
			return []
		if start_min == end_min:
			return []
		result.append(Vector2i(start_min, end_min))

	return result


static func _parse_hhmm(s: String) -> int:
	var parts: PackedStringArray = s.split(":", false)
	if parts.size() != 2:
		return -1
	if not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return -1
	var hh: int = parts[0].to_int()
	var mm: int = parts[1].to_int()
	if hh < 0 or hh > 24 or mm < 0 or mm > 59:
		return -1
	if hh == 24 and mm != 0:
		return -1
	return hh * 60 + mm
