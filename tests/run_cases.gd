## Runs the Dialogue Forge runtime spec's shared test cases (tests/cases) on
## this addon. From the repository folder:
##
##   godot --headless --import
##   godot --headless -s tests/run_cases.gd
##
## Exits with 1 if any case fails. The case format is described in the
## runtime spec, §11: https://github.com/nikatopu/dialogue-forge/blob/main/runtime-spec/README.md
extends SceneTree

const Runner := preload("res://addons/dialogue_forge/dialogue_forge_runner.gd")
const Logic := preload("res://addons/dialogue_forge/forge_logic.gd")
const CASES := "res://tests/cases"

var passed := 0
var failed := 0


func _init() -> void:
	var files := DirAccess.get_files_at(CASES)
	files.sort()
	for file in files:
		if not file.ends_with(".json"):
			continue
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CASES.path_join(file)))
		match file:
			"conditions.json":
				_run_conditions(file, data)
			"interpolation.json":
				for t in data["cases"]:
					var got := Logic.interpolate(t["text"], t["values"])
					_check(file, "interpolate %s" % JSON.stringify(t["text"]), got == t["expect"], "expected %s, got %s" % [JSON.stringify(t["expect"]), JSON.stringify(got)])
			"operations.json":
				for t in data["cases"]:
					var action: Dictionary = t["action"]
					var got = Logic.apply_operation(action["operation"], t["current"], action.has("value"), action.get("value"))
					_check(file, "%s %s %s" % [action["operation"], JSON.stringify(t["current"]), JSON.stringify(action.get("value"))], _equal(got, t["expect"]), "expected %s, got %s" % [JSON.stringify(t["expect"]), JSON.stringify(got)])
			_:
				for c in data["cases"]:
					var problem := _run_graph_case(c)
					_check(file, c["name"], problem == "", problem)
	print("%d of %d runtime cases pass" % [passed, passed + failed])
	quit(1 if failed > 0 else 0)


func _check(file: String, name: String, ok: bool, detail: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		print("✗ %s: %s\n    %s" % [file, name, detail])


func _run_conditions(file: String, data: Dictionary) -> void:
	var i := 0
	for t in data["conditions"]:
		var got := Logic.evaluate_condition(t["condition"], t["state"], t.get("quests", []))
		_check(file, "condition %d: %s %s %s" % [i, JSON.stringify(t["state"]), t["condition"]["operator"], JSON.stringify(t["condition"].get("value"))], got == t["expect"], "expected %s, got %s" % [t["expect"], got])
		i += 1
	i = 0
	for t in data["groups"]:
		var got := Logic.evaluate_group(t["group"], t["state"], [])
		_check(file, "group %d" % i, got == t["expect"], "expected %s, got %s" % [t["expect"], got])
		i += 1


func _run_graph_case(c: Dictionary) -> String:
	var project: Dictionary
	if c.has("project"):
		project = c["project"]
	else:
		project = JSON.parse_string(FileAccess.get_file_as_string(CASES.path_join(c["projectFile"]).simplify_path()))
	var events: Array = []
	var runner := Runner.new()
	runner.report_errors = false
	runner.event_emitted.connect(func(e: Dictionary) -> void: events.append(e))
	var problem := _play(runner, project, c, events)
	runner.free()
	return problem


func _play(runner, project: Dictionary, c: Dictionary, events: Array) -> String:
	if not runner.load_project(project):
		return "load_project() failed: " + runner.last_error
	var variables: Dictionary = c.get("variables", {})
	for key in variables:
		if not runner.set_variable(key, variables[key]):
			return "set_variable(\"%s\") was refused" % key
	var entry: String = c.get("start", "") if c.get("start") != null else ""
	var runs := int(c.get("runs", 1))
	for run in runs:
		var started: bool = runner.start(entry)
		if c.get("startRejected", false):
			return "" if not started else "start() should have been refused"
		if not started:
			return "start() failed: " + runner.last_error
		var i := 0
		for input in c["input"]:
			var is_continue: bool = typeof(input) == TYPE_STRING or (typeof(input) == TYPE_DICTIONARY and input.get("continue", false))
			var rejected: bool = typeof(input) == TYPE_DICTIONARY and input.get("rejected", false)
			var before := events.size()
			var ok: bool
			if is_continue:
				ok = runner.advance()
			else:
				ok = runner.choose(int(input if typeof(input) != TYPE_DICTIONARY else input["choose"]))
			if rejected and ok:
				return "input %d (%s) should have been refused" % [i, JSON.stringify(input)]
			if rejected and events.size() != before:
				return "input %d was refused but still emitted events" % i
			if not rejected and not ok:
				return "input %d (%s) failed: %s" % [i, JSON.stringify(input), runner.last_error]
			i += 1

	if c.get("expect") != null:
		var expect: Array = c["expect"]
		if events.size() != expect.size():
			var lines := PackedStringArray()
			for e in events:
				lines.append(JSON.stringify(e))
			return "expected %d events, got %d:\n      %s" % [expect.size(), events.size(), "\n      ".join(lines)]
		for i in events.size():
			if not _matches(expect[i], events[i]):
				return "event %d differs\n      expected %s\n      got      %s" % [i, JSON.stringify(expect[i]), JSON.stringify(events[i])]
	var want_vars: Dictionary = c.get("expectVariables", {})
	for name in want_vars:
		var got = runner.get_variable(name)
		if not _equal(got, want_vars[name]):
			return "variable %s is %s, expected %s" % [name, JSON.stringify(got), JSON.stringify(want_vars[name])]
	var want_quests: Dictionary = c.get("expectQuests", {})
	for name in want_quests:
		var q: Dictionary = runner.get_quest(name)
		if q.get("stage") != want_quests[name]:
			return "quest %s is at %s, expected %s" % [name, JSON.stringify(q.get("stage")), JSON.stringify(want_quests[name])]
	return ""


## Every key the expected value names must match; lists item by item; numbers by value.
func _matches(expected: Variant, actual: Variant) -> bool:
	if expected == null:
		return actual == null
	if Logic.is_number(expected):
		return Logic.is_number(actual) and absf(float(expected) - float(actual)) < 1e-9
	if typeof(expected) == TYPE_ARRAY:
		if typeof(actual) != TYPE_ARRAY or actual.size() != expected.size():
			return false
		for i in expected.size():
			if not _matches(expected[i], actual[i]):
				return false
		return true
	if typeof(expected) == TYPE_DICTIONARY:
		if typeof(actual) != TYPE_DICTIONARY:
			return false
		for k in expected:
			if not actual.has(k) or not _matches(expected[k], actual[k]):
				return false
		return true
	return typeof(expected) == typeof(actual) and expected == actual


## Deep equality, numbers by value.
func _equal(a: Variant, b: Variant) -> bool:
	if Logic.is_number(a) and Logic.is_number(b):
		return absf(float(a) - float(b)) < 1e-9 or (is_nan(float(a)) and is_nan(float(b)))
	if typeof(a) != typeof(b):
		return false
	if typeof(a) == TYPE_ARRAY:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not _equal(a[i], b[i]):
				return false
		return true
	if typeof(a) == TYPE_DICTIONARY:
		if a.size() != b.size():
			return false
		for k in a:
			if not b.has(k) or not _equal(a[k], b[k]):
				return false
		return true
	return a == b
