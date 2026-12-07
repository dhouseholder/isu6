# fleet_menu.gd
# HUD menu listing the fleet: one row per ship with its name, galaxy, tile
# position and current order. Selecting a row emits ship_selected and closes
# the menu. Follows the system_info_panel pattern: hidden at rest, closes with
# its × button or Esc.
extends Control

signal ship_selected(ship: Ship)

@onready var rows: VBoxContainer = %Rows
@onready var close_button: Button = %CloseButton


func _ready() -> void:
	hide()
	close_button.pressed.connect(close)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Rebuilds one row per ship: name, galaxy, tile position, current order,
## Select button. `gm` (a GalaxyManager) provides the galaxy display names —
## the menu never reaches into the scene tree itself.
func refresh(ships: Array, selected: Ship, gm: Node) -> void:
	# Free the rows now (not queue_free): a reopened menu must not mix in
	# the previous build's rows until the frame ends.
	for child in rows.get_children():
		rows.remove_child(child)
		child.free()
	for ship in ships:
		var row := HBoxContainer.new()
		var info := Label.new()
		var order_text := "IDLE"
		if ship.warping:
			order_text = "Warping..."
		elif ship.waiting:
			order_text = "WAIT"
		elif ship.standing_order != null:
			order_text = "Travel to (%d, %d)" % [ship.standing_order.x, ship.standing_order.y]
		info.text = "%s  %s (%d, %d)  %s" % [
			ship.name, gm.galaxy_name(ship.galaxy_id), ship.hex.x, ship.hex.y, order_text,
		]
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var btn := Button.new()
		btn.text = "Select"
		btn.disabled = (ship == selected)
		btn.pressed.connect(_on_select_pressed.bind(ship))
		row.add_child(info)
		row.add_child(btn)
		rows.add_child(row)
	show()


func _on_select_pressed(ship: Ship) -> void:
	ship_selected.emit(ship)
	close()


func close() -> void:
	hide()
