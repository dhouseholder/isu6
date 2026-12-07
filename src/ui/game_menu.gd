# game_menu.gd
# Main menu, opened from the HUD's Menu button. Follows the fleet_menu
# pattern: hidden at rest, closes with its × button or Esc. The Settings
# button emits settings_pressed; world.gd swaps this menu for the settings
# menu (and reopens it when the settings menu closes), so only one of the
# two is ever visible.
extends Control

signal settings_pressed

@onready var close_button: Button = %CloseButton
@onready var settings_button: Button = %SettingsButton


func _ready() -> void:
	hide()
	close_button.pressed.connect(close)
	settings_button.pressed.connect(_on_settings_pressed)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func open() -> void:
	show()


func _on_settings_pressed() -> void:
	settings_pressed.emit()


func close() -> void:
	hide()
