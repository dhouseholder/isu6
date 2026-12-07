# settings_menu.gd
# Settings menu, opened from the game menu's Settings button. Follows the
# fleet_menu pattern: hidden at rest, closes with its × button or Esc —
# world.gd reopens the game menu when it closes. The Music checkbox toggles
# the Settings autoload, which mutes or resumes every music player.
extends Control

signal closed

@onready var close_button: Button = %CloseButton
@onready var music_check: CheckBox = %MusicCheck


func _ready() -> void:
	hide()
	close_button.pressed.connect(close)
	music_check.toggled.connect(_on_music_toggled)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Shows the menu, syncing the checkbox from the saved setting first (with no
## signal, so loading the state never writes it back).
func open() -> void:
	music_check.set_pressed_no_signal(Settings.music_enabled)
	show()


func _on_music_toggled(pressed: bool) -> void:
	Settings.set_music_enabled(pressed)


func close() -> void:
	hide()
	closed.emit()
