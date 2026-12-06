# ship_info_panel.gd
# Pinned HUD panel (top left) showing the focus ship (the last ship
# selected): name, galaxy, tile coordinates, fuel gauge, current order and
# installed components, plus a Cancel Orders button that clears the focus
# ship's standing order.
# Persists after deselection, like the old fuel bar; it only hides before any
# ship has ever been selected. No close button, no Esc handling.
extends PanelContainer

@onready var name_label: Label = $Margin/VBox/Name
@onready var coords_label: Label = $Margin/VBox/Coords
@onready var fuel_bar: ProgressBar = $Margin/VBox/FuelBar
@onready var order_label: Label = $Margin/VBox/Order
@onready var components_label: Label = $Margin/VBox/Components
@onready var cancel_orders_button: Button = $Margin/VBox/CancelOrders


func _ready() -> void:
	cancel_orders_button.pressed.connect(_on_cancel_orders_pressed)


## Shows the focus ship's data. Refreshed every frame so the panel tracks
## movement, fuel changes and orders without any signal wiring.
func _process(_delta) -> void:
	var world = get_node("/root/World")
	if world.focus_ship == null:
		visible = false
		return
	visible = true
	name_label.text = world.focus_ship.name
	var gm = world.get_node("GalaxyManager")
	coords_label.text = "%s  (%d, %d)" % [
		gm.galaxy_name(world.focus_ship.galaxy_id),
		world.focus_ship.hex.x, world.focus_ship.hex.y,
	]
	fuel_bar.max_value = 200.0
	fuel_bar.value = world.focus_ship.fuel
	var order = world.focus_ship.standing_order
	order_label.text = "Travel to (%d, %d)" % [order.x, order.y] if order != null else "IDLE"
	components_label.text = _components_line(world.focus_ship)


## The ship's loadout as one "type ×count" per installed component,
## comma-separated (only entries with a count of at least 1 are listed), or
## "Components: none" when it has nothing installed.
func _components_line(ship: Ship) -> String:
	var parts: PackedStringArray = []
	for type in ship.components:
		var count: int = ship.components[type]
		if count < 1:
			continue
		parts.append("%s ×%d" % [type, count])
	if parts.is_empty():
		return "Components: none"
	return "Components: " + ", ".join(parts)


## Clears the focus ship's standing order (the World clears the highlight
## with it).
func _on_cancel_orders_pressed() -> void:
	var world = get_node("/root/World")
	world.cancel_focus_ship_order()
