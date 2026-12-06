# context_menu.gd
# Context menu shown at a position chosen by the World (the centre of the
# tapped tile, shifted right). The World opens it for a clicked galaxy tile
# with a "Move Here (Ship N)" entry for the selected ship. Tapping outside
# the panel emits background_clicked at the tap position (so the World can
# move the menu to the tapped tile) and closes the menu; Esc closes it too.
# Hidden at rest, like the fleet menu.
extends Control

signal background_clicked(pos: Vector2)

@onready var backdrop: Control = $Backdrop
@onready var panel: PanelContainer = $Panel
@onready var rows: VBoxContainer = $Panel/Margin/VBox


func _ready() -> void:
	hide()
	backdrop.gui_input.connect(_on_backdrop_gui_input)


func _input(event: InputEvent) -> void:
	# _input (not _unhandled_input) so Esc closes this menu before the
	# info panels' _unhandled_input handlers see the same press.
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Shows the menu near screen_pos (window coordinates), one button row per
## entry. Entries are {"label": String, "callback": Callable}; the callback
## runs when its row is pressed, then the menu closes.
func open_at(screen_pos: Vector2, entries: Array) -> void:
	for child in rows.get_children():
		rows.remove_child(child)
		child.free()
	for entry in entries:
		var btn := Button.new()
		btn.text = str(entry.label)
		# 2x the default theme font size (16), which doubles the row's height
		# and widens it to fit the larger text.
		btn.add_theme_font_size_override(&"font_size", 32)
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_row_pressed.bind(entry.callback))
		rows.add_child(btn)
	show()
	# Place the panel at the tap point, clamped so it never pops up off
	# screen.
	var vp_size := get_viewport().get_visible_rect().size
	var panel_size := panel.get_combined_minimum_size()
	panel.position = Vector2(
		clampf(screen_pos.x, 0.0, vp_size.x - panel_size.x),
		clampf(screen_pos.y, 0.0, vp_size.y - panel_size.y)
	)


func _on_row_pressed(callback: Callable) -> void:
	close()
	callback.call()


## A tap on the empty backdrop: forward the position to the World (it may
## reopen the menu on the tapped tile, moving the menu in one tap) and
## close. Emulated events are ignored, so a physical tap fires once.
func _on_backdrop_gui_input(event: InputEvent) -> void:
	var pos: Vector2 = Vector2.ZERO
	if event is InputEventMouseButton:
		var m: InputEventMouseButton = event
		if not m.pressed or m.button_index != MOUSE_BUTTON_LEFT or m.device == InputEvent.DEVICE_ID_EMULATION:
			return
		pos = m.position
	elif event is InputEventScreenTouch:
		var t: InputEventScreenTouch = event
		if not t.pressed or t.device == InputEvent.DEVICE_ID_EMULATION:
			return
		pos = t.position
	else:
		return
	backdrop.accept_event()
	# Close first: the World may synchronously reopen the menu on the tapped
	# tile when the signal is handled.
	close()
	background_clicked.emit(pos)


func close() -> void:
	hide()
