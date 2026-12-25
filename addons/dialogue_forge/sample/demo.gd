extends Control
## Plays the Dialogue Forge demo project with a plain UI built in code.
## Swap in your own .forge.json: select the DialogueForgeRunner node and drop
## the file on its Dialogue property.
##
## Keys: Space or Enter to continue, 1–9 to pick a choice.

@onready var runner: DialogueForgeRunner = $DialogueForgeRunner

var _speaker: Label
var _emotion: Label
var _portrait: TextureRect
var _initials: Label
var _text: Label
var _choices: VBoxContainer
var _continue: Button
var _log: Label
var _entries: OptionButton
var _log_lines: PackedStringArray = []


func _ready() -> void:
	_build_ui()
	runner.line_shown.connect(_on_line)
	runner.choices_shown.connect(func(_node_id: String, choices: Array) -> void: _on_choices(choices))
	runner.trigger_fired.connect(func(event_name: String, params: Dictionary, _node_id: String, mode: String) -> void:
		_note("Trigger %s %s (%s)" % [event_name, JSON.stringify(params), mode]))
	runner.variable_changed.connect(func(variable_name: String, value: Variant, previous: Variant) -> void:
		_note("%s: %s → %s" % [variable_name, JSON.stringify(previous), JSON.stringify(value)]))
	runner.quest_changed.connect(func(quest: Dictionary, _previous: String) -> void:
		_note("Quest %s: %s (%s)" % [quest["name"], quest["stage_name"], quest["status"]]))
	runner.dialogue_ended.connect(_on_end)
	for e in runner.get_entry_points():
		_entries.add_item(e["name"] if e["name"] != "" else e["id"])
		_entries.set_item_metadata(_entries.item_count - 1, e["id"])
	_restart()


func _restart() -> void:
	_log_lines.clear()
	_log.text = ""
	_log.visible = false
	runner.reset()
	var id: String = _entries.get_item_metadata(_entries.selected) if _entries.item_count > 0 else ""
	runner.start(id)


func _on_line(line: DialogueForgeRunner.Line, choices: Array) -> void:
	_speaker.text = line.speaker if line.speaker != "" else " "
	_speaker.add_theme_color_override("font_color", Color.from_string(line.color, Color.WHITE) if line.color != "" else Color.WHITE)
	_emotion.text = line.emotion
	_text.text = line.text
	var texture := _load_portrait(line.portrait)
	_portrait.texture = texture
	_portrait.visible = texture != null
	_initials.visible = texture == null
	_initials.text = _initials_of(line.speaker)
	_show_choices(choices)


func _on_choices(choices: Array) -> void:
	_speaker.text = " "
	_emotion.text = ""
	_text.text = "Choose:"
	_portrait.visible = false
	_initials.visible = false
	_show_choices(choices)


func _on_end(_end_node_id: String) -> void:
	_speaker.text = " "
	_emotion.text = ""
	_text.text = "The end."
	_portrait.visible = false
	_initials.visible = false
	_clear_choices()
	_continue.text = "Play again"
	_continue.visible = true


func _show_choices(choices: Array) -> void:
	_clear_choices()
	_continue.text = "Continue"
	_continue.visible = choices.is_empty()
	for c: DialogueForgeRunner.Choice in choices:
		var b := Button.new()
		b.text = "%d. %s" % [c.index + 1, c.text if c.text != "" else "Continue"]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = not c.available
		b.tooltip_text = "" if c.available else "Locked: its conditions fail"
		b.pressed.connect(runner.choose.bind(c.index))
		_choices.add_child(b)
	if _continue.visible:
		_continue.grab_focus.call_deferred()
	elif _choices.get_child_count() > 0:
		for b in _choices.get_children():
			if not b.disabled:
				b.grab_focus.call_deferred()
				break


func _clear_choices() -> void:
	for child in _choices.get_children():
		_choices.remove_child(child)
		child.queue_free()


func _on_continue_pressed() -> void:
	if runner.is_ended:
		_restart()
	else:
		runner.advance()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var key: Key = event.keycode
	if key == KEY_SPACE or key == KEY_ENTER or key == KEY_KP_ENTER:
		if _continue.visible:
			_on_continue_pressed()
			get_viewport().set_input_as_handled()
	elif key >= KEY_1 and key <= KEY_9:
		var i := key - KEY_1
		if i < runner.current_choices.size() and runner.current_choices[i].available:
			runner.choose(i)
			get_viewport().set_input_as_handled()


func _note(text: String) -> void:
	_log_lines.append(text)
	if _log_lines.size() > 6:
		_log_lines.remove_at(0)
	_log.text = "\n".join(_log_lines)
	_log.visible = true


## Portraits in exports are URLs, data URLs or paths. This sample shows data URLs and res:// paths.
func _load_portrait(portrait: String) -> Texture2D:
	if portrait.begins_with("res://") and ResourceLoader.exists(portrait):
		return load(portrait) as Texture2D
	if portrait.begins_with("data:image/") and portrait.contains(";base64,"):
		var bytes := Marshalls.base64_to_raw(portrait.get_slice(";base64,", 1))
		var image := Image.new()
		var mime := portrait.get_slice(";", 0)
		var err := ERR_FILE_UNRECOGNIZED
		if mime == "data:image/png":
			err = image.load_png_from_buffer(bytes)
		elif mime == "data:image/jpeg" or mime == "data:image/jpg":
			err = image.load_jpg_from_buffer(bytes)
		elif mime == "data:image/webp":
			err = image.load_webp_from_buffer(bytes)
		if err == OK:
			return ImageTexture.create_from_image(image)
	return null


func _initials_of(speaker: String) -> String:
	var out := ""
	for word in speaker.split(" ", false):
		if out.length() < 2:
			out += word.substr(0, 1).to_upper()
	return out if out != "" else "?"


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color("17161d")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(640, 0)
	var box := StyleBoxFlat.new()
	box.bg_color = Color("1f1d27")
	box.border_color = Color("2c2a36")
	box.set_border_width_all(1)
	box.set_corner_radius_all(12)
	box.set_content_margin_all(20)
	panel.add_theme_stylebox_override("panel", box)
	center.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel.add_child(col)

	var top := HBoxContainer.new()
	var title := Label.new()
	title.text = "Dialogue Forge demo"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.modulate = Color(1, 1, 1, 0.6)
	top.add_child(title)
	_entries = OptionButton.new()
	_entries.item_selected.connect(func(_i: int) -> void: _restart())
	top.add_child(_entries)
	col.add_child(top)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	_portrait = TextureRect.new()
	_portrait.custom_minimum_size = Vector2(56, 56)
	_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_portrait.visible = false
	head.add_child(_portrait)
	_initials = Label.new()
	_initials.custom_minimum_size = Vector2(56, 56)
	_initials.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_initials.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var circle := StyleBoxFlat.new()
	circle.bg_color = Color("2c2a36")
	circle.set_corner_radius_all(28)
	_initials.add_theme_stylebox_override("normal", circle)
	head.add_child(_initials)
	var names := VBoxContainer.new()
	_speaker = Label.new()
	_speaker.add_theme_font_size_override("font_size", 18)
	names.add_child(_speaker)
	_emotion = Label.new()
	_emotion.modulate = Color(1, 1, 1, 0.6)
	names.add_child(_emotion)
	head.add_child(names)
	col.add_child(head)

	_text = Label.new()
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.add_theme_font_size_override("font_size", 17)
	col.add_child(_text)

	_choices = VBoxContainer.new()
	_choices.add_theme_constant_override("separation", 8)
	col.add_child(_choices)

	_continue = Button.new()
	_continue.text = "Continue"
	_continue.pressed.connect(_on_continue_pressed)
	col.add_child(_continue)

	_log = Label.new()
	_log.modulate = Color(1, 1, 1, 0.55)
	_log.add_theme_font_size_override("font_size", 12)
	_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_log)
