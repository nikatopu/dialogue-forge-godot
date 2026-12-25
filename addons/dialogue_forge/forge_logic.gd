## Value rules, conditions, interpolation and quests, as the Dialogue Forge
## runtime spec defines them (§5–§7). Static functions only; the runner
## preloads this script.
extends RefCounted

static var _decimal: RegEx
static var _token: RegEx

const QUEST_OPERATORS := [
	"questNotStarted", "questActive", "questSucceeded", "questFailed",
	"questAtStage", "questReachedStage", "questNotReachedStage",
]


# ─── Conversions (spec §5.1) ──────────────────────────────

static func is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT


static func is_text(v: Variant) -> bool:
	return typeof(v) == TYPE_STRING or typeof(v) == TYPE_STRING_NAME


static func is_list(v: Variant) -> bool:
	return typeof(v) == TYPE_ARRAY or typeof(v) == TYPE_PACKED_STRING_ARRAY


static func is_object(v: Variant) -> bool:
	return typeof(v) == TYPE_DICTIONARY


## Text as a number: decimal only, surrounding spaces ignored, "" is 0, anything else NaN.
static func parse_number(text: String) -> float:
	var t := text.strip_edges()
	if t == "":
		return 0.0
	if _decimal == null:
		_decimal = RegEx.create_from_string("^[+-]?(\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?$")
	if _decimal.search(t) == null:
		return NAN
	var negative := t.begins_with("-")
	if t.begins_with("+") or t.begins_with("-"):
		t = t.substr(1)
	if t.begins_with("."):
		t = "0" + t
	var n := t.to_float()
	return -n if negative else n


## A condition's value as a number: true 1, false 0, text by parse_number.
static func as_number(v: Variant) -> float:
	if is_number(v):
		return float(v)
	if typeof(v) == TYPE_BOOL:
		return 1.0 if v else 0.0
	if is_text(v):
		return parse_number(String(v))
	if v == null:
		return 0.0
	return NAN


## A variable's value as a number: numbers, and text that isn't blank. Anything else is NaN.
static func to_number(v: Variant) -> float:
	if is_number(v):
		return float(v)
	if is_text(v) and String(v).strip_edges() != "":
		return parse_number(String(v))
	return NAN


## Whole numbers without a decimal point; others in their shortest form.
static func format_number(f: float) -> String:
	if is_nan(f):
		return "NaN"
	if is_inf(f):
		return "Infinity" if f > 0 else "-Infinity"
	if f == floorf(f) and absf(f) < 1e15:
		return str(int(f))
	for decimals in range(1, 18):
		var s := String.num(f, decimals)
		if s.to_float() == f:
			return s
	return str(f)


## A value as text, the way conditions compare it.
static func to_text(v: Variant) -> String:
	match typeof(v):
		TYPE_STRING, TYPE_STRING_NAME:
			return String(v)
		TYPE_INT:
			return str(v)
		TYPE_FLOAT:
			return format_number(v)
		TYPE_BOOL:
			return "true" if v else "false"
		TYPE_NIL:
			return "null"
		TYPE_ARRAY, TYPE_PACKED_STRING_ARRAY:
			var parts := PackedStringArray()
			for item in v:
				parts.append("" if item == null else to_text(item))
			return ",".join(parts)
	return "[object Object]"


## `==` in a condition (spec §5.3).
static func loose_equals(a: Variant, b: Variant) -> bool:
	if a == null or b == null:
		return a == null and b == null
	if is_list(a) or is_object(a) or is_list(b) or is_object(b):
		return false
	if typeof(a) == TYPE_BOOL:
		return loose_equals(1.0 if a else 0.0, b)
	if typeof(b) == TYPE_BOOL:
		return loose_equals(a, 1.0 if b else 0.0)
	if is_number(a) and is_number(b):
		return float(a) == float(b)
	if is_text(a) and is_text(b):
		return String(a) == String(b)
	if (is_number(a) and is_text(b)) or (is_text(a) and is_number(b)):
		return as_number(a) == as_number(b)
	return false


## For `toggle`: false, 0, NaN and "" don't count as true.
static func truthy(v: Variant) -> bool:
	match typeof(v):
		TYPE_BOOL:
			return v
		TYPE_INT:
			return v != 0
		TYPE_FLOAT:
			return v != 0.0 and not is_nan(v)
		TYPE_STRING, TYPE_STRING_NAME:
			return String(v) != ""
		TYPE_NIL:
			return false
	return true


static func _includes(haystack: String, needle: String) -> bool:
	return needle == "" or haystack.find(needle) >= 0


static func _list_has(list: Variant, item: String) -> bool:
	for x in list:
		if is_text(x) and String(x) == item:
			return true
	return false


# ─── Quests (spec §7) ─────────────────────────────────────

static func stage_index(quest: Dictionary, stage_id: Variant) -> int:
	if not is_text(stage_id) or String(stage_id) == "":
		return -1
	var stages: Array = quest.get("stages", [])
	for i in stages.size():
		if str(stages[i].get("id", "")) == String(stage_id):
			return i
	return -1


static func quest_status(quest: Dictionary, value: Variant) -> String:
	var i := stage_index(quest, value)
	if i < 0:
		return "notStarted"
	var outcome = quest["stages"][i].get("outcome", "")
	if outcome == "success":
		return "succeeded"
	if outcome == "failure":
		return "failed"
	return "active"


static func advance_stage(quest: Dictionary, value: Variant) -> String:
	var current := String(value) if is_text(value) else ""
	var stages: Array = quest.get("stages", [])
	var i := stage_index(quest, current)
	if i < 0:
		return str(stages[0].get("id", "")) if stages.size() > 0 else ""
	if str(stages[i].get("outcome", "")) != "":
		return current
	return str(stages[i + 1].get("id", "")) if i + 1 < stages.size() else current


static func apply_quest_action(quest: Dictionary, action: Dictionary, value: Variant) -> String:
	var current := String(value) if is_text(value) else ""
	var op = action.get("operation", "")
	if op == "advance":
		return advance_stage(quest, current)
	if op == "set":
		var v = action.get("value")
		var target := String(v) if is_text(v) else ""
		return target if target == "" or stage_index(quest, target) >= 0 else current
	return current


# ─── Conditions (spec §5.2, §5.5) ─────────────────────────

static func evaluate_condition(c: Dictionary, state: Dictionary, quests: Array) -> bool:
	var id := str(c.get("variableId", ""))
	var op := str(c.get("operator", ""))
	var value = c.get("value")
	var value2 = c.get("value2")
	var has_val := state.has(id)
	var val = state.get(id)

	if op in QUEST_OPERATORS:
		var quest: Dictionary = {}
		for q in quests:
			if q.get("id") == id:
				quest = q
				break
		if quest.is_empty():
			return false
		var status := quest_status(quest, val)
		match op:
			"questNotStarted":
				return status == "notStarted"
			"questActive":
				return status == "active"
			"questSucceeded":
				return status == "succeeded"
			"questFailed":
				return status == "failed"
			"questAtStage":
				return is_text(value) and String(value) != "" and is_text(val) and String(val) == String(value)
		var target := stage_index(quest, value)
		if target < 0:
			return false
		var reached := stage_index(quest, val) >= target
		return reached if op == "questReachedStage" else not reached

	if not has_val:
		return false
	var upper = value2 if value2 != null else value

	match op:
		"==":
			return loose_equals(val, value)
		"!=":
			return not loose_equals(val, value)
		">":
			return to_number(val) > as_number(value)
		">=":
			return to_number(val) >= as_number(value)
		"<":
			return to_number(val) < as_number(value)
		"<=":
			return to_number(val) <= as_number(value)
		"between":
			var n := to_number(val)
			return n >= as_number(value) and n <= as_number(upper)
		"notBetween":
			var n := to_number(val)
			return not is_nan(n) and not (n >= as_number(value) and n <= as_number(upper))
		"contains":
			return _includes(to_text(val), to_text(value))
		"notContains":
			return not _includes(to_text(val), to_text(value))
		"startsWith":
			return to_text(value) == "" or to_text(val).begins_with(to_text(value))
		"endsWith":
			return to_text(value) == "" or to_text(val).ends_with(to_text(value))
		"isEmpty":
			return to_text(val).length() == 0
		"isNotEmpty":
			return to_text(val).length() > 0
		"isTrue":
			return (typeof(val) == TYPE_BOOL and val == true) or (is_text(val) and String(val) == "true")
		"isFalse":
			return (typeof(val) == TYPE_BOOL and val == false) or (is_text(val) and String(val) == "false")
		"listContains":
			return is_list(val) and _list_has(val, to_text(value))
		"listNotContains":
			return is_list(val) and not _list_has(val, to_text(value))
		"listIsEmpty":
			return is_list(val) and val.size() == 0
		"listIsNotEmpty":
			return is_list(val) and val.size() > 0
		"lengthEquals":
			return is_list(val) and float(val.size()) == as_number(value)
		"lengthGreater":
			return is_list(val) and float(val.size()) > as_number(value)
		"lengthLess":
			return is_list(val) and float(val.size()) < as_number(value)
		"hasProperty":
			return is_object(val) and val.has(to_text(value))
		"notHasProperty":
			return not (is_object(val) and val.has(to_text(value)))
		"propertyEquals":
			var key := to_text(value)
			if not is_object(val) or not val.has(key):
				return false
			return to_text(val[key]) == to_text(value2 if value2 != null else "")
	return false


static func evaluate_group(group: Dictionary, state: Dictionary, quests: Array) -> bool:
	var items: Array = group.get("conditions", []) if typeof(group.get("conditions")) == TYPE_ARRAY else []
	var all: bool = group.get("logic", "") == "AND"
	for item in items:
		var ok: bool
		if typeof(item) == TYPE_DICTIONARY and item.has("logic"):
			ok = evaluate_group(item, state, quests)
		elif typeof(item) == TYPE_DICTIONARY:
			ok = evaluate_condition(item, state, quests)
		else:
			ok = false
		if all and not ok:
			return false
		if not all and ok:
			return true
	return all


# ─── Set Variable operations (spec §5.4) ──────────────────

static func apply_operation(op: String, current: Variant, has_value: bool, value: Variant) -> Variant:
	match op:
		"set":
			return value if has_value else current
		"add":
			return as_number(current) + as_number(value if has_value else 0)
		"subtract":
			return as_number(current) - as_number(value if has_value else 0)
		"multiply":
			return as_number(current) * as_number(value if has_value else 1)
		"divide":
			var d := as_number(value if has_value else 1)
			return as_number(current) / d if d != 0.0 else current
		"toggle":
			return not truthy(current)
	return current


# ─── Interpolation (spec §6) ──────────────────────────────

static func interpolate(text: String, values: Dictionary) -> String:
	if text.find("{") < 0:
		return text
	if _token == null:
		_token = RegEx.create_from_string("\\{([a-zA-Z_][a-zA-Z0-9_.]*)\\}")
	var out := ""
	var last := 0
	for m in _token.search_all(text):
		out += text.substr(last, m.get_start() - last)
		out += _resolve_token(m.get_string(0), m.get_string(1), values)
		last = m.get_end()
	return out + text.substr(last)


static func _resolve_token(raw: String, path: String, values: Dictionary) -> String:
	var parts := path.split(".")
	if not values.has(parts[0]):
		return raw
	var current = values[parts[0]]
	for i in range(1, parts.size()):
		var key := parts[i]
		if is_object(current):
			if not current.has(key):
				return raw
			current = current[key]
		elif is_list(current):
			if key == "length":
				current = current.size()
			elif key.is_valid_int() and int(key) >= 0 and int(key) < current.size():
				current = current[int(key)]
			else:
				return raw
		else:
			return raw
	if current == null:
		return ""
	if is_list(current):
		return str(current.size())
	if is_object(current):
		return "[object]"
	return to_text(current)
