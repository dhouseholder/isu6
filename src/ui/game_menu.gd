# game_menu.gd
# Main menu, opened from the HUD's Menu button. Follows the fleet_menu
# pattern: hidden at rest, closes with its × button or Esc. The Settings
# button emits settings_pressed; the Exit Game button emits exit_pressed;
# world.gd swaps the settings menu in and out (and reopens this menu when it
# closes), and saves and quits on exit, so only one of the two menus is ever
# visible.
extends Control

signal settings_pressed
signal exit_pressed

@onready var close_button: Button = %CloseButton
@onready var settings_button: Button = %SettingsButton
@onready var exit_button: Button = %ExitButton


func _ready() -> void:
	hide()
	close_button.pressed.connect(close)
	settings_button.pressed.connect(_on_settings_pressed)
	exit_button.pressed.connect(_on_exit_pressed)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func open() -> void:
	show()


func _on_settings_pressed() -> void:
	settings_pressed.emit()


func _on_exit_pressed() -> void:
	exit_pressed.emit()


func close() -> void:
	hide()
