@icon("res://addons/dialogue_forge/icon.svg")
class_name DialogueForgeRunner
extends Node
## Plays a Dialogue Forge export (.forge.json): lines, choices, conditions,
## variables, quests and triggers. It follows the Dialogue Forge runtime spec
## and passes its shared test cases, so it behaves like the other runtimes.
##
## Add it to a scene and set [member dialogue] to a .forge.json file (Godot
## loads it as a JSON resource), or load one in code with [method load_json].
## Connect to the signals, then call [method start]. Show each line, and call
## [method advance] when the player moves on, or [method choose] when they
## pick a choice.

const Logic := preload("res://addons/dialogue_forge/forge_logic.gd")

## After this many nodes without a line, choice or end, the graph is looping on itself.
const MAX_STEPS := 1000

## A line to show: who says what, and how.
class Line:
	extends RefCounted
	var node_id := ""
	## The speaker in the project's character library, or "" for an unassigned line.
	var character_id := ""
	var speaker := ""
	## The dialogue with {variables} filled in.
	var text := ""
	var emotion := ""
	## The line's own portrait, else the character's for this emotion, else its default. "" when none.
	var portrait := ""
	## The character's accent colour as "#rrggbb", or "" when it has none.
	var color := ""
	var vo_line_id := ""
	var audio_file := ""
	var attributes: Dictionary = {}


## One choice. Show [member text], or "Continue" when it's empty.
class Choice:
	extends RefCounted
	## Position in the list: pass it to choose().
	var index := 0
	var edge_id := ""
	var text := ""
	## False when its conditions fail. Show it locked, or hide it: it can't be chosen.
	var available := true
	var target_id := ""
	var metadata: Dictionary = {}


## A line is ready. [param choices] is empty when the player just moves on with advance().
signal line_shown(line: Line, choices: Array)
## The player has to choose, with no line shown (a Branch node on its own).
signal choices_shown(node_id: String, choices: Array)
## A Trigger node fired. [param mode] is "immediate", "beforeNext" or "afterNext".
signal trigger_fired(event_name: String, params: Dictionary, node_id: String, mode: String)
## A Set Variable node changed a variable.
signal variable_changed(variable_name: String, value: Variant, previous: Variant)
## A Set Variable node moved a quest. [param quest] is what get_quest() returns.
signal quest_changed(quest: Dictionary, previous_stage: String)
## A Custom action node was reached.
signal custom_action(node_id: String, label: String, attributes: Dictionary)
## The dialogue is over. [param end_node_id] is the End node's id, or "" when the story ran out of edges.
signal dialogue_ended(end_node_id: String)
## Every event above, in order, as a Dictionary (the shape of the runtime spec's test cases). Handy for logs.
signal event_emitted(event: Dictionary)

## The .forge.json to play. Setting it loads it.
@export var dialogue: JSON:
	set(value):
		dialogue = value
		if value != null:
			load_project(value.data)
## Where play starts: a Start node's name or any node's id. Empty: the first Start node.
@export var entry := ""
## Call start() when the node enters the scene tree.
@export var autostart := false

## The project being played, as parsed JSON.
var project: Dictionary = {}
## The line waiting for the player, or null.
var current_line: Line = null
## The choices on offer now, available or not.
var current_choices: Array = []
## True once the dialogue has ended.
var is_ended := false
## Why the last refused call was refused.
var last_error := ""
## Log refused calls with push_error(). The test harness turns it off.
var report_errors := true

var _nodes: Dictionary = {}
var _outgoing: Dictionary = {}
var _characters: Dictionary = {}
var _variables: Array = []
var _quests: Array = []
var _state: Dictionary = {}
var _pending: Array = []
var _armed: Array = []
var _current_node := ""
var _waiting := false


func _ready() -> void:
	if autostart and not project.is_empty():
		start(entry)


# ─── Loading ──────────────────────────────────────────────

## Loads a project from JSON text. Returns false if it isn't a Dialogue Forge export.
func load_json(text: String) -> bool:
	var data = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		_error("this isn't valid JSON.")
		return false
	return load_project(data)


## Loads a project from parsed JSON (a Dictionary). Returns false if it isn't a Dialogue Forge export.
func load_project(data: Dictionary) -> bool:
	if typeof(data.get("nodes")) != TYPE_ARRAY or typeof(data.get("edges")) != TYPE_ARRAY:
		_error("not an export. It needs \"nodes\" and \"edges\" arrays.")
		return false
	project = data
	_nodes.clear()
	_outgoing.clear()
	_characters.clear()
	for n in data["nodes"]:
		if typeof(n) == TYPE_DICTIONARY:
			_nodes[str(n.get("id", ""))] = n
	for e in data["edges"]:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var source := str(e.get("source", ""))
		if not _outgoing.has(source):
			_outgoing[source] = []
		_outgoing[source].append(e)
	for c in _array(data.get("characters")):
		_characters[str(c.get("id", ""))] = c
	_variables = _array(data.get("variables"))
	_quests = _array(data.get("quests"))
	_pending.clear()
	_armed.clear()
	_clear_step()
	reset()
	return true


## Start nodes in file order: each is {"id", "name", "chapter_id"}.
func get_entry_points() -> Array:
	var out := []
	for n in _array(project.get("nodes")):
		if n.get("type") == "start":
			var d := _dict(n.get("data"))
			out.append({"id": str(n.get("id", "")), "name": str(d.get("name", "")), "chapter_id": str(d.get("chapterId", ""))})
	return out


## The node start() uses with no entry: the first Start node; with none, the first node nothing leads to.
func get_default_entry() -> String:
	var nodes := _array(project.get("nodes"))
	for n in nodes:
		if n.get("type") == "start":
			return str(n.get("id", ""))
	var targets := {}
	for e in _array(project.get("edges")):
		targets[str(e.get("target", ""))] = true
	for n in nodes:
		if not targets.has(str(n.get("id", ""))):
			return str(n.get("id", ""))
	return str(nodes[0].get("id", "")) if nodes.size() > 0 else ""


# ─── Playing ──────────────────────────────────────────────

## True while a line or choice is waiting for the player.
func is_running() -> bool:
	return _waiting


## Starts at a Start node (by name) or any node (by id). Empty: get_default_entry().
## Variables keep their values: call reset() first for a fresh run. Returns false if the entry doesn't exist.
func start(entry_point := "") -> bool:
	if project.is_empty():
		_error("no project loaded.")
		return false
	var id := ""
	if entry_point == "":
		id = get_default_entry()
	elif _nodes.has(entry_point):
		id = entry_point
	else:
		for n in _array(project["nodes"]):
			if n.get("type") == "start" and str(_dict(n.get("data")).get("name", "")) == entry_point:
				id = str(n.get("id", ""))
				break
		if id == "":
			_error("no node or Start node called \"%s\"." % entry_point)
			return false
	_pending.clear()
	_armed.clear()
	_clear_step()
	return _run(id)


## Moves past a line that has no choices. Returns false (and changes nothing) when that isn't possible.
func advance() -> bool:
	if not _waiting or current_line == null or current_choices.size() > 0:
		_error("advance() needs a line with no choices. %s" % ("The dialogue has ended." if is_ended else "Call choose() instead."))
		return false
	var from := _current_node
	_leave_line()
	var exit := _auto_exit(from)
	return _run(str(exit.get("target", "")) if not exit.is_empty() else "")


## Picks a choice by index. Returns false (and changes nothing) for a locked or missing choice.
func choose(index: int) -> bool:
	if not _waiting or current_choices.is_empty():
		_error("there is no choice to make. %s" % ("The dialogue has ended." if is_ended else "Call advance() instead."))
		return false
	if index < 0 or index >= current_choices.size():
		_error("no choice %d: there are %d." % [index, current_choices.size()])
		return false
	var choice: Choice = current_choices[index]
	if not choice.available:
		_error("choice %d isn't available: its conditions fail." % index)
		return false
	if current_line != null:
		_leave_line()
	return _run(choice.target_id)


## Stops the dialogue without firing waiting triggers.
func stop() -> void:
	_pending.clear()
	_armed.clear()
	_clear_step()


# ─── Variables and quests ─────────────────────────────────

## All variables back to their defaults, all quests to not started.
func reset() -> void:
	_state = {}
	for v in _variables:
		_state[str(v.get("id", ""))] = _copy(v.get("defaultValue"))
	for q in _quests:
		_state[str(q.get("id", ""))] = ""


## A variable's value by name (or id). null when there's no such variable.
func get_variable(key: String) -> Variant:
	var v := _find(_variables, key)
	return _state.get(str(v["id"])) if not v.is_empty() else null


## Sets a variable by name (or id), or a quest's stage by quest name (or id) and stage id ("" for not started).
## Doesn't emit a signal: your game made the change. Returns false if there's no such variable or quest.
func set_variable(key: String, value: Variant) -> bool:
	var v := _find(_variables, key)
	if not v.is_empty():
		_state[str(v["id"])] = value
		return true
	var q := _find(_quests, key)
	if not q.is_empty() and Logic.is_text(value) and (String(value) == "" or Logic.stage_index(q, value) >= 0):
		_state[str(q["id"])] = String(value)
		return true
	return false


## Every variable by name.
func get_variables() -> Dictionary:
	var out := {}
	for v in _variables:
		out[str(v.get("name", ""))] = _state.get(str(v.get("id", "")))
	return out


## A quest by name (or id): {"id", "name", "stage", "stage_name", "status"}. Empty when there's no such quest.
## status is "notStarted", "active", "succeeded" or "failed".
func get_quest(key: String) -> Dictionary:
	var q := _find(_quests, key)
	return _quest_state(q) if not q.is_empty() else {}


## The raw state keyed by id. Save it with your game, and restore it with load_state().
func save_state() -> Dictionary:
	return _state.duplicate(true)


func load_state(state: Dictionary) -> void:
	reset()
	for id in state:
		if _state.has(id):
			_state[id] = _copy(state[id])


# ─── Traversal (spec §3) ──────────────────────────────────

func _run(start_id: String) -> bool:
	var id := start_id
	var steps := 0
	while true:
		steps += 1
		if steps > MAX_STEPS:
			stop()
			_error("passed %d nodes without a line or choice: the graph loops on itself near \"%s\"." % [MAX_STEPS, id])
			return false
		if id == "" or not _nodes.has(id):
			_finish("")
			return true
		var node: Dictionary = _nodes[id]
		var type := str(node.get("type", ""))
		var data := _dict(node.get("data"))

		if type == "character":
			_present_line(id, data)
			return true
		if type == "action":
			match str(data.get("actionType", "")):
				"end":
					_finish(id)
					return true
				"trigger":
					_trigger(id, data)
				"setVariable":
					_apply_action(data)
				"custom":
					_emit({"event": "action", "node": id, "label": str(data.get("label", "")), "attributes": _dict(data.get("attributes"))})
					custom_action.emit(id, str(data.get("label", "")), _dict(data.get("attributes")))
				"jump":
					var target := str(data.get("jumpTarget", "")) if data.get("jumpTarget") != null else ""
					if target != "" and _nodes.has(target):
						id = target
						continue

		if _is_choice_point(node):
			var choices := _choices_from(id)
			if not _any_available(choices):
				_finish("")
				return true
			_current_node = id
			current_line = null
			current_choices = choices
			_waiting = true
			_emit({"event": "choices", "node": id, "choices": _choices_dicts(choices)})
			choices_shown.emit(id, choices)
			return true
		var exit := _auto_exit(id)
		id = str(exit.get("target", "")) if not exit.is_empty() else ""
	return true


## Branch nodes always ask the player; other nodes ask when any outgoing edge has option text.
func _is_choice_point(node: Dictionary) -> bool:
	var out: Array = _outgoing.get(str(node.get("id", "")), [])
	if out.is_empty():
		return false
	if node.get("type") == "action" and _dict(node.get("data")).get("actionType") == "branch":
		return true
	for e in out:
		if _option_text(e).strip_edges() != "":
			return true
	return false


func _passes(edge: Dictionary) -> bool:
	var group = _dict(edge.get("data")).get("conditionGroup")
	return typeof(group) != TYPE_DICTIONARY or Logic.evaluate_group(group, _state, _quests)


func _auto_exit(node_id: String) -> Dictionary:
	for e in _outgoing.get(node_id, []):
		if _passes(e):
			return e
	return {}


func _choices_from(node_id: String) -> Array:
	var values := _interpolation_values()
	var out := []
	var i := 0
	for e in _outgoing.get(node_id, []):
		var c := Choice.new()
		c.index = i
		c.edge_id = str(e.get("id", ""))
		c.text = Logic.interpolate(_option_text(e), values)
		c.available = _passes(e)
		c.target_id = str(e.get("target", ""))
		c.metadata = _dict(_dict(e.get("data")).get("metadata"))
		out.append(c)
		i += 1
	return out


func _present_line(node_id: String, d: Dictionary) -> void:
	var waiting := _pending
	_pending = []
	for t in waiting:
		if t["mode"] == "beforeNext":
			_fire(t)
		else:
			_armed.append(t)

	var line := Line.new()
	line.node_id = node_id
	line.character_id = _text(d.get("characterId"))
	var character: Dictionary = _characters.get(line.character_id, {}) if line.character_id != "" else {}
	line.speaker = String(character["name"]) if Logic.is_text(character.get("name")) else _text(d.get("name"))
	line.text = Logic.interpolate(_text(d.get("dialogue")), _interpolation_values())
	line.emotion = _text(d.get("emotion"))
	line.portrait = _resolve_portrait(character, _text(d.get("portrait")), line.emotion)
	line.color = _text(character.get("color")) if not character.is_empty() else ""
	line.vo_line_id = _text(d.get("voLineId"))
	line.audio_file = _text(d.get("audioFile"))
	line.attributes = _dict(d.get("attributes"))

	var choices := []
	if _is_choice_point(_nodes[node_id]):
		choices = _choices_from(node_id)
		if not _any_available(choices):
			choices = []
	else:
		var exit := _auto_exit(node_id)
		var next: Dictionary = _nodes.get(str(exit.get("target", "")), {}) if not exit.is_empty() else {}
		if next.get("type") == "action" and _dict(next.get("data")).get("actionType") == "branch":
			var options := _choices_from(str(next.get("id", "")))
			if _any_available(options):
				choices = options

	_current_node = node_id
	current_line = line
	current_choices = choices
	_waiting = true
	_emit({
		"event": "line", "node": node_id, "speaker": line.speaker, "text": line.text, "emotion": line.emotion,
		"portrait": line.portrait, "color": line.color if line.color != "" else null,
		"characterId": line.character_id if line.character_id != "" else null,
		"voLineId": line.vo_line_id, "audioFile": line.audio_file, "attributes": line.attributes,
		"choices": _choices_dicts(choices),
	})
	line_shown.emit(line, choices)


func _leave_line() -> void:
	var armed := _armed
	_armed = []
	for t in armed:
		_fire(t)


func _trigger(node_id: String, d: Dictionary) -> void:
	var event_name := _text(d.get("event"))
	if event_name.strip_edges() == "":
		event_name = _text(d.get("label"))
	var mode := _text(d.get("executionMode"))
	if mode != "beforeNext" and mode != "afterNext":
		mode = "immediate"
	var params := {}
	var raw := _dict(d.get("params"))
	for k in raw:
		params[str(k)] = str(raw[k])
	var t := {"node": node_id, "name": event_name, "params": params, "mode": mode}
	if mode == "immediate":
		_fire(t)
	else:
		_pending.append(t)


func _fire(t: Dictionary) -> void:
	_emit({"event": "trigger", "node": t["node"], "name": t["name"], "params": t["params"], "mode": t["mode"]})
	trigger_fired.emit(t["name"], t["params"], t["node"], t["mode"])


func _finish(node_id: String) -> void:
	var waiting := _armed + _pending
	_armed = []
	_pending = []
	for t in waiting:
		_fire(t)
	_current_node = node_id
	current_line = null
	current_choices = []
	_waiting = false
	is_ended = true
	_emit({"event": "end", "node": node_id if node_id != "" else null})
	dialogue_ended.emit(node_id)


func _apply_action(d: Dictionary) -> void:
	var action := _dict(d.get("variableAction"))
	var id := _text(action.get("variableId"))
	if id == "" or not _state.has(id):
		return
	var previous = _state[id]
	var quest := _find_by_id(_quests, id)
	if not quest.is_empty():
		var next_stage := Logic.apply_quest_action(quest, action, previous)
		if next_stage == previous:
			return
		_state[id] = next_stage
		var qs := _quest_state(quest)
		var prev_stage := String(previous) if Logic.is_text(previous) else ""
		_emit({"event": "quest", "name": qs["name"], "stage": qs["stage"], "stageName": qs["stage_name"], "status": qs["status"], "previous": prev_stage})
		quest_changed.emit(qs, prev_stage)
		return
	var has_value := action.has("value") and action["value"] != null
	var next = Logic.apply_operation(_text(action.get("operation")), previous, has_value, action.get("value"))
	if _unchanged(previous, next):
		return
	_state[id] = next
	var v := _find_by_id(_variables, id)
	var var_name := str(v.get("name", ""))
	_emit({"event": "variable", "name": var_name, "value": next, "previous": previous})
	variable_changed.emit(var_name, next, previous)


# ─── Helpers ──────────────────────────────────────────────

func _error(message: String) -> void:
	last_error = message
	if report_errors:
		push_error("Dialogue Forge: " + message)


func _emit(e: Dictionary) -> void:
	event_emitted.emit(e)


func _clear_step() -> void:
	current_line = null
	current_choices = []
	_current_node = ""
	_waiting = false
	is_ended = false


func _interpolation_values() -> Dictionary:
	var out := {}
	for v in _variables:
		var id := str(v.get("id", ""))
		out[str(v.get("name", ""))] = _state[id] if _state.has(id) else v.get("defaultValue")
	return out


func _quest_state(q: Dictionary) -> Dictionary:
	var stage = _state.get(str(q.get("id", "")), "")
	stage = String(stage) if Logic.is_text(stage) else ""
	var stage_name := ""
	var i := Logic.stage_index(q, stage)
	if i >= 0:
		stage_name = str(q["stages"][i].get("name", ""))
	return {"id": str(q.get("id", "")), "name": str(q.get("name", "")), "stage": stage, "stage_name": stage_name, "status": Logic.quest_status(q, stage)}


func _resolve_portrait(character: Dictionary, own: String, emotion: String) -> String:
	var override := own.strip_edges()
	if override != "":
		return override
	if character.is_empty():
		return ""
	var by_emotion := _text(_dict(character.get("emotionPortraits")).get(emotion.strip_edges().to_lower()))
	return by_emotion if by_emotion != "" else _text(character.get("portrait"))


func _choices_dicts(choices: Array) -> Array:
	var out := []
	for c in choices:
		out.append({"text": c.text, "available": c.available, "edge": c.edge_id, "target": c.target_id})
	return out


func _any_available(choices: Array) -> bool:
	for c in choices:
		if c.available:
			return true
	return false


func _option_text(edge: Dictionary) -> String:
	return _text(_dict(edge.get("data")).get("optionText"))


func _find(list: Array, key: String) -> Dictionary:
	for x in list:
		if str(x.get("name", "")) == key:
			return x
	return _find_by_id(list, key)


func _find_by_id(list: Array, id: String) -> Dictionary:
	for x in list:
		if str(x.get("id", "")) == id:
			return x
	return {}


func _unchanged(a: Variant, b: Variant) -> bool:
	if Logic.is_number(a) and Logic.is_number(b):
		return float(a) == float(b) or (is_nan(float(a)) and is_nan(float(b)))
	if typeof(a) != typeof(b):
		return false
	return a == b


static func _text(v: Variant) -> String:
	return String(v) if Logic.is_text(v) else ""


static func _dict(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}


static func _array(v: Variant) -> Array:
	var out := []
	if typeof(v) == TYPE_ARRAY:
		for x in v:
			if typeof(x) == TYPE_DICTIONARY:
				out.append(x)
	return out


static func _copy(v: Variant) -> Variant:
	if typeof(v) == TYPE_ARRAY or typeof(v) == TYPE_DICTIONARY:
		return v.duplicate(true)
	return v
