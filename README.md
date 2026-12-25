# Dialogue Forge for Godot

Play branching dialogue written in [Dialogue Forge](https://dialogueforge.org) in Godot 4. Write and test the dialogue in the browser editor, export a `.forge.json`, drop it into your project, and connect a few signals.

[![Tests](https://github.com/nikatopu/dialogue-forge-godot/actions/workflows/tests.yml/badge.svg)](https://github.com/nikatopu/dialogue-forge-godot/actions/workflows/tests.yml)
![Godot 4.3+](https://img.shields.io/badge/Godot-4.3%2B-478cbf?style=flat-square)
![MIT](https://img.shields.io/badge/license-MIT-6366f1?style=flat-square)

![The sample scene playing the demo project](docs/sample.png)

- **Plays everything the editor writes:**
  - lines, with speakers, emotions and portraits from the character library;
  - choices, with their conditions;
  - variables and `{interpolation}`;
  - quests;
  - jumps;
  - triggers, with their timing (`immediate`, `beforeNext`, `afterNext`).
- **Behaves like the other runtimes:** it follows the [Dialogue Forge runtime spec](https://github.com/nikatopu/dialogue-forge/blob/main/runtime-spec/README.md) and passes its 367 shared test cases, like the Unity package and the npm package.
- **No UI of its own:** it tells you what to show, and your game draws it. A sample scene with a plain UI is included.
- **Pure GDScript:** no C#, no GDExtension, no dependencies. Godot 4.3 and later.

## Install


Copy `addons/dialogue_forge` from this repository into your project's `addons` folder: [download the ZIP](https://github.com/nikatopu/dialogue-forge-godot/archive/refs/heads/main.zip) and keep only that folder. A listing in the Godot Asset Store is on the way.

Then turn it on in **Project → Project Settings → Plugins**. The plugin has nothing to set up, but turning it on registers the `DialogueForgeRunner` node.

## Quick start

1. In [Dialogue Forge](https://dialogueforge.org/editor), click **Export JSON**.
2. Put the `.forge.json` file anywhere in your project. Godot loads it as a JSON resource.
3. Add a **DialogueForgeRunner** node to your scene, and drop the file on its **Dialogue** property.
4. Connect the signals and start:

```gdscript
extends Control

@onready var dialogue: DialogueForgeRunner = $DialogueForgeRunner

func _ready() -> void:
	dialogue.line_shown.connect(_on_line)
	dialogue.trigger_fired.connect(_on_trigger)
	dialogue.dialogue_ended.connect(func(_end_id): hide())
	dialogue.start()          # or dialogue.start("Chapter 2"): a Start node's name

func _on_line(line: DialogueForgeRunner.Line, choices: Array) -> void:
	$Speaker.text = line.speaker
	$Text.text = line.text    # {variables} already filled in
	for choice: DialogueForgeRunner.Choice in choices:
		var button := Button.new()
		button.text = choice.text if choice.text != "" else "Continue"
		button.disabled = not choice.available   # its conditions fail
		button.pressed.connect(dialogue.choose.bind(choice.index))
		$Choices.add_child(button)
	# With no choices, call dialogue.advance() when the player clicks or presses a key.

func _on_trigger(event_name: String, params: Dictionary, _node_id: String, _mode: String) -> void:
	match event_name:
		"PlayMusic":
			$Music.stream = load("res://music/%s.ogg" % params["track"])
			$Music.play()
```

To try it first, open this repository as a project: the main scene, `addons/dialogue_forge/sample/demo.tscn`, plays the editor's demo project. Press **Space** to continue and **1** to **9** to choose.

To load a file in code instead:

```gdscript
var dialogue := DialogueForgeRunner.new()
add_child(dialogue)
dialogue.load_json(FileAccess.get_file_as_string("res://dialogue/intro.forge.json"))
```

## How it plays a graph

- **Lines:** a Character node is a line: the runner emits `line_shown` and waits. Call `advance()` to move on, or `choose(index)` when the line has choices.
- **Choices:**
  - Edges with option text are choices.
  - A Branch node always asks.
  - A line followed by a Branch shows the Branch's options as its own choices, so the player sees the question and the answers together.
  - Choices whose conditions fail are still listed, with `available = false`: show them locked or hide them. If no choice is available, the dialogue ends.
- **Edges without option text** are followed automatically: the first one whose conditions pass. That gives you if / else routing without visible choices.
- **Nodes the player doesn't see:** Start, Trigger, Set Variable, Custom and Jump nodes do their job, then play moves on.

All of this is defined in the [runtime spec](https://github.com/nikatopu/dialogue-forge/blob/main/runtime-spec/README.md).

## Signals

| Signal | When |
| --- | --- |
| `line_shown(line: Line, choices: Array)` | a line is ready. `choices` is empty when the player just moves on. |
| `choices_shown(node_id: String, choices: Array)` | the player has to choose, with no line (a Branch on its own) |
| `trigger_fired(event_name: String, params: Dictionary, node_id: String, mode: String)` | a Trigger node fires, at its timing |
| `variable_changed(variable_name: String, value, previous)` | a Set Variable node changes a variable |
| `quest_changed(quest: Dictionary, previous_stage: String)` | a Set Variable node moves a quest |
| `custom_action(node_id: String, label: String, attributes: Dictionary)` | a Custom action node is reached |
| `dialogue_ended(end_node_id: String)` | the dialogue is over. `""` when it ran out of edges rather than reaching an End node. |
| `event_emitted(event: Dictionary)` | every event above, as a Dictionary. Handy for logs. |

**`Line`** has these fields:
- `node_id`, `character_id`;
- `speaker`, `text`, `emotion`;
- `portrait`: a URL, data URL or path;
- `color`: `#rrggbb`;
- `vo_line_id`, `audio_file`;
- `attributes`.

**`Choice`** has `index`, `edge_id`, `text`, `available`, `target_id` and `metadata`.

## Methods

| Method | Does |
| --- | --- |
| `start(entry := "") -> bool` | Starts at a Start node (by name) or any node (by id). Empty: the first Start node. |
| `advance() -> bool` | Moves past a line with no choices |
| `choose(index: int) -> bool` | Picks a choice |
| `stop()` | Stops without firing waiting triggers |
| `get_variable(name)`, `set_variable(name, value) -> bool` | Reads or sets a variable by name. `set_variable(quest_name, stage_id)` moves a quest. |
| `get_variables() -> Dictionary` | Every variable by name |
| `get_quest(name) -> Dictionary` | `{id, name, stage, stage_name, status}`. `status` is `notStarted`, `active`, `succeeded` or `failed`. |
| `save_state() -> Dictionary`, `load_state(state)` | Save variables and quests with your game, and restore them |
| `reset()` | Every variable to its default, every quest to not started |
| `get_entry_points() -> Array` | The Start nodes: `{id, name, chapter_id}` |
| `load_json(text) -> bool`, `load_project(dict) -> bool` | Load an export in code |

When a call is refused (`advance()` while choices are on offer, a locked choice, an unknown entry), it returns `false`, changes nothing and logs the reason. The reason is also in `last_error`.

Variables keep their values from one `start()` to the next, so one runner can carry state through a whole game. Call `reset()` for a fresh start.

## Portraits

`line.portrait` is what the editor stores: an `https://` URL, a `data:image/…` URL (exports embed images kept in the browser), or a path you typed. The sample scene shows how to turn a data URL or a `res://` path into a texture. For your own art, the simplest way is to type `res://` paths into the character library in the editor.

## Tests

```bash
godot --headless --import
godot --headless -s tests/run_cases.gd    # the runtime spec's shared cases
godot --headless -s tests/run_sample.gd   # the sample scene
```

`tests/cases` is a copy of [`runtime-spec/cases`](https://github.com/nikatopu/dialogue-forge/tree/main/runtime-spec/cases) from the main repository. GitHub Actions runs both scripts on Godot 4.3 and 4.4.

## Links

- [Dialogue Forge editor](https://dialogueforge.org): free, in the browser
- [Guide: branching dialogue in Godot 4](https://dialogueforge.org/guides/godot)
- [Export format and JSON Schema](https://dialogueforge.org/how-to-use#export-format)
- [Runtime spec](https://github.com/nikatopu/dialogue-forge/blob/main/runtime-spec/README.md)
- [Dialogue Forge for Unity](https://github.com/nikatopu/dialogue-forge-unity) and [for the web](https://github.com/nikatopu/dialogue-forge/tree/main/packages/dialogue-forge) (npm: `dialogue-forge`)
- [Questions and showcase: GitHub Discussions](https://github.com/nikatopu/dialogue-forge/discussions)

## Licence

MIT. See [LICENSE](LICENSE). Dialogue Forge (dialogueforge.org) is made by Nikoloz Topuridze.
