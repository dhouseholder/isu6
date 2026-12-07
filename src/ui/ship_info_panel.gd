# ship_info_panel.gd
# Pinned HUD panel (top left) showing the focus ship (the last ship
# selected): name, galaxy, tile coordinates, fuel gauge and current order,
# plus a Components button that opens the components screen, a Cancel Orders
# button that clears the focus ship's standing order, a Wait button that
# orders the ship to hold position (WAIT) and a Warp button (warp-drive ships
# only) that queues the ship to warp at end of turn.
# Persists after deselection, like the old fuel bar; it only hides before any
# ship has ever been selected. No close button, no Esc handling.
extends PanelContainer

@onready var name_label: Label = $Margin/VBox/Name
@onready var coords_label: Label = $Margin/VBox/Coords
@onready var fuel_bar: ProgressBar = $Margin/VBox/FuelBar
@onready var fuel_text: Label = $Margin/VBox/FuelBar/FuelText
@onready var order_label: Label = $Margin/VBox/Order
@onready var components_button: Button = $Margin/VBox/ComponentsButton
@onready var cancel_orders_button: Button = $Margin/VBox/CancelOrders
@onready var wait_button: Button = $Margin/VBox/WaitButton
@onready var warp_button: Button = $Margin/VBox/WarpButton


func _ready() -> void:
	cancel_orders_button.pressed.connect(_on_cancel_orders_pressed)
	wait_button.pressed.connect(_on_wait_pressed)
	warp_button.pressed.connect(_on_warp_pressed)
	components_button.pressed.connect(_on_components_pressed)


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
	# Exact units ("173 / 200") as a label over the bar; maxf keeps a
	# 0-capacity tank from dividing by zero.
	fuel_bar.max_value = maxf(1.0, float(world.focus_ship.fuel_capacity()))
	fuel_bar.value = world.focus_ship.fuel
	fuel_text.text = "%d / %d" % [world.focus_ship.fuel, world.focus_ship.fuel_capacity()]
	var order = world.focus_ship.standing_order
	if world.focus_ship.warping:
		order_label.text = "Warping..."
	elif world.focus_ship.waiting:
		order_label.text = "WAIT"
	else:
		order_label.text = "Travel to (%d, %d)" % [order.x, order.y] if order != null else "IDLE"
	# The wait button is disabled while the ship holds position (WAIT marks
	# the state) or is committed to warping.
	wait_button.disabled = world.focus_ship.warping or world.focus_ship.waiting
	# The warp button only exists for warp-drive ships and is disabled while
	# the ship is already queued.
	warp_button.visible = world.focus_ship.has_warp_drive()
	warp_button.disabled = world.focus_ship.warping


## Orders the focus ship to hold position: a WAIT order the ship keeps until
## a travel order replaces it or Cancel Orders clears it (the World resolves
## the idle-cycle skip).
func _on_wait_pressed() -> void:
	var world = get_node("/root/World")
	world.wait_focus_ship()


## Clears the focus ship's standing order (the World clears the highlight
## with it).
func _on_cancel_orders_pressed() -> void:
	var world = get_node("/root/World")
	world.cancel_focus_ship_order()


## Queues the focus ship to warp at end of turn (the World resolves it).
func _on_warp_pressed() -> void:
	var world = get_node("/root/World")
	world.warp_focus_ship()


## Opens the components screen for the focus ship (the World lists the
## loadout).
func _on_components_pressed() -> void:
	var world = get_node("/root/World")
	world.show_components_panel()
