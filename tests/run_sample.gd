## Plays the sample scene headless and checks what it shows.
##
##   godot --headless -s tests/run_sample.gd
extends SceneTree

var failures := 0


func _check(ok: bool, what: String) -> void:
	if ok:
		print("✓ ", what)
	else:
		failures += 1
		print("✗ ", what)


func _initialize() -> void:
	var scene: Control = load("res://addons/dialogue_forge/sample/demo.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var runner: DialogueForgeRunner = scene.get_node("DialogueForgeRunner")
	_check(load("res://addons/dialogue_forge/sample/demo.forge.json") is JSON, "a .forge.json loads as a JSON resource")
	_check(runner.dialogue != null and runner.project.get("name") == "Visual Novel Example", "the scene's runner has the demo project")
	_check(runner.current_line != null and runner.current_line.speaker == "Hero", "the first line is the Hero's")
	_check(scene._text.text.begins_with("Welcome, Hero!"), "the first line is on screen, interpolated")
	scene._continue.pressed.emit()
	await process_frame
	_check(scene._text.text.begins_with("Ah, a wanderer"), "Continue shows the Elder's line")
	_check(scene._choices.get_child_count() == 2 and not scene._continue.visible, "the Elder's line shows two choices and no Continue button")
	scene._choices.get_child(1).pressed.emit()
	await process_frame
	_check(scene._speaker.text == "Hero" and scene._text.text.begins_with("I work alone"), "picking the second choice plays the refusal")
	scene._continue.pressed.emit()
	scene._continue.pressed.emit()
	await process_frame
	_check(runner.is_ended and scene._text.text == "The end.", "the dialogue ends")
	scene._entries.select(1)
	scene._entries.item_selected.emit(1)
	await process_frame
	_check(runner.current_line != null and runner.current_line.speaker == "Guard", "the Combat entry starts at the Guard")
	_check(scene._log.text.contains("PlayMusic"), "the immediate PlayMusic trigger is logged")
	print("%d problem(s)" % failures)
	quit(1 if failures > 0 else 0)
