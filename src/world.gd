extends Node2D

## Emitted when a clicked tile has a system. The HUD's SystemInfoPanel shows it.
signal system_selected(system: Dictionary)

@onready var player: Node2D = $Player
@onready var hex_map_layer: TileMapLayer = $hex_map_layer

var current_hex := Vector2i(10, 5)
var fuel := 200

## Rolls the fuel-cost dice. Seeded from the galaxy seed in _ready, so the same
## galaxy and the same moves always cost the same fuel.
var fuel_rng := RandomNumberGenerator.new()

## Turn-based movement system
var turn_manager: TurnManager

## Standing movement order: the tile the ship moves toward, one hex per turn,
## until it arrives. Null while no order is active.
var standing_order: Variant = null

## Destination selection state
var awaiting_move_target := false
var move_button: Button = null
var end_turn_button: Button = null
var order_label: Label = null
var map_shader: ShaderMaterial = null


func _ready() -> void:
	turn_manager = TurnManager.new()
	add_child(turn_manager)
	
	fuel_rng.seed = fuel_seed_for($GalaxyManager.galaxy_seed)
	_update_player_position()
	
	var info_panel = $hud_CanvasLayer/SystemInfoPanel
	hex_map_layer.tile_clicked.connect(_on_tile_clicked)
	system_selected.connect(info_panel.show_system)
	$GalaxyManager.system_visited.connect(info_panel.refresh_if_showing)
	$GalaxyManager.sight_changed.connect(_on_sight_changed)
	
	turn_manager.turn_ended.connect(_execute_turn)
	
	$GalaxyManager.mark_visited(current_hex)  # the starting hex counts as visited
	$GalaxyManager.update_sight(current_hex)
	
	# Set up map shader for destination highlighting
	map_shader = $hex_map_layer.material as ShaderMaterial
	if map_shader != null:
		map_shader.set_shader_parameter("has_move_target", false)
	
	# Add End Turn button to HUD (bottom of screen, out of the way of clicks)
	end_turn_button = Button.new()
	end_turn_button.text = "End Turn"
	end_turn_button.position = Vector2(10, 300)
	end_turn_button.size = Vector2(100, 30)
	end_turn_button.pressed.connect(_on_end_turn_pressed)
	$hud_CanvasLayer.add_child(end_turn_button)
	
	# Add the Go To / Cancel button next to End Turn. "Go To" enters destination
	# selection; while selecting or while an order is active it reads "Cancel".
	move_button = Button.new()
	move_button.text = "Go To"
	move_button.position = Vector2(115, 300)
	move_button.size = Vector2(60, 30)
	move_button.pressed.connect(_on_move_pressed)
	$hud_CanvasLayer.add_child(move_button)
	
	# Order label below the buttons: shows the active standing order
	order_label = Label.new()
	order_label.position = Vector2(10, 335)
	order_label.size = Vector2(400, 30)
	order_label.visible = false
	$hud_CanvasLayer.add_child(order_label)
	_update_order_label()


func _process(_delta: float) -> void:
	# Keyboard movement removed; use the Go To button + tile click instead
	pass


func _execute_turn() -> void:
	# Step the standing order, if any: one hex along the route to the
	# destination.
	if standing_order != null:
		_step_standing_order()
	
	# Reset for next turn
	turn_manager.reset_for_turn()


## One turn of the standing order: recompute the shortest path from the ship
## to the ordered destination and step one hex along it. The destination
## highlight persists for the life of the order.
func _step_standing_order() -> void:
	var gm := $GalaxyManager
	var start_axial := HexCoords.tile_to_axial(current_hex)
	var goal_axial := HexCoords.tile_to_axial(standing_order)
	var path = Pathfinder.find_path(start_axial, goal_axial, func(axial: Vector2i) -> bool: return gm.is_passable_axial(axial))
	if path == null:
		# Defensive only: order-time validation makes this unreachable.
		print("No route to the ordered destination; the order stays active")
		return
	if path.size() == 1:
		# The ship is already on the destination.
		_clear_standing_order()
		return
	current_hex = HexCoords.axial_to_tile(path[1])
	_update_player_position()
	_spend_jump_fuel()
	gm.mark_visited(current_hex)
	gm.update_sight(current_hex)
	print("Moved to", current_hex)
	if current_hex == standing_order:
		# Arrived: the order is done.
		_clear_standing_order()
		return
	_update_order_label()


func _on_end_turn_pressed() -> void:
	turn_manager.end_player_turn()


func _on_move_pressed() -> void:
	# Button state machine:
	#  - selecting    Cancel: exit destination selection
	#  - order active Cancel: clear the order
	#  - idle         Go To:  enter destination selection
	if awaiting_move_target:
		_end_destination_selection()
		return
	if standing_order != null:
		_clear_standing_order()
		print("Standing order cancelled")
		return
	_begin_destination_selection()


func _begin_destination_selection() -> void:
	awaiting_move_target = true
	move_button.text = "Cancel"
	print("Select a destination hex: the ship will move one hex per turn until it arrives")


func _end_destination_selection() -> void:
	awaiting_move_target = false
	_sync_move_button()
	print("Destination selection cancelled")


## Keep the button label in sync with the state machine.
func _sync_move_button() -> void:
	move_button.text = "Cancel" if (awaiting_move_target or standing_order != null) else "Go To"


func _clear_standing_order() -> void:
	standing_order = null
	_clear_move_highlight()
	_update_order_label()
	_sync_move_button()


func _update_player_position() -> void:
	var local_pos: Vector2 = hex_map_layer.map_to_local(current_hex)
	var global_pos: Vector2 = hex_map_layer.to_global(local_pos)
	player.global_position = global_pos


## Each jump to a neighbouring hex costs two dice minus one (1 to 11) fuel.
## Placing the player at the start is free.
func _spend_jump_fuel() -> void:
	var dice1 = fuel_rng.randi_range(1,6)
	var dice2 = fuel_rng.randi_range(1,6)
	fuel -= dice1 + dice2 - 1


## Seed for the fuel dice: derived from the galaxy seed, but a different
## stream from the generator's, so fuel rolls never repeat galaxy rolls.
static func fuel_seed_for(galaxy_seed: int) -> int:
	return hash("fuel:%d" % galaxy_seed)


func _hex_exists(hex_coord: Vector2i) -> bool:
	var source_id := hex_map_layer.get_cell_source_id(hex_coord)
	return source_id != -1


## Only systems in the player's sight can be selected; remembered (seen) and
## unseen hexes ignore clicks.
func _on_tile_clicked(pos: Vector2i) -> void:
	# Check if we're selecting a move destination
	if awaiting_move_target:
		_select_move_destination(pos)
		return
	if not $GalaxyManager.is_in_sight(pos):
		return
	var system = $GalaxyManager.get_system_at(pos)
	if system != null:
		print("Clicked:", system.name, "Type:", system.type)
		system_selected.emit(system)


## The info panel only shows systems in sight: close it when its system
## drops out of view.
func _on_sight_changed() -> void:
	var info_panel = $hud_CanvasLayer/SystemInfoPanel
	if info_panel.visible and not info_panel.system.is_empty():
		if $GalaxyManager.fog_at_axial(info_panel.system.position) != $GalaxyManager.Fog.VISIBLE:
			info_panel.close()


## Player clicked a hex while selecting a standing-order destination.
func _select_move_destination(pos: Vector2i) -> void:
	var gm := $GalaxyManager
	if not _hex_exists(pos):
		print("Cannot move there — that hex is not in the galaxy")
		_end_destination_selection()
		return
	if not gm.is_passable_axial(HexCoords.tile_to_axial(pos)):
		print("Cannot move there — asteroid fields are impassable")
		_end_destination_selection()
		return
	var start_axial := HexCoords.tile_to_axial(current_hex)
	var goal_axial := HexCoords.tile_to_axial(pos)
	var path = Pathfinder.find_path(start_axial, goal_axial, func(axial: Vector2i) -> bool: return gm.is_passable_axial(axial))
	if path == null:
		print("Cannot move there — no route to that hex")
		_end_destination_selection()
		return
	
	# Valid destination — set the standing order
	standing_order = pos
	awaiting_move_target = false
	_sync_move_button()
	_highlight_move_target(pos)
	_update_order_label()
	print("Order: move to tile(%d,%d), %d hexes away" % [pos.x, pos.y, HexCoords.distance(start_axial, goal_axial)])


## Show yellow highlight on the destination hex (persists while the order is
## active).
func _highlight_move_target(pos: Vector2i) -> void:
	if map_shader == null:
		return
	var local_pos: Vector2 = hex_map_layer.map_to_local(pos)
	var global_pos: Vector2 = hex_map_layer.to_global(local_pos)
	map_shader.set_shader_parameter("move_target_world_pos", global_pos)
	map_shader.set_shader_parameter("has_move_target", true)


## Clear the destination highlight.
func _clear_move_highlight() -> void:
	if map_shader != null:
		map_shader.set_shader_parameter("has_move_target", false)


## Keep the order label in sync with the active order.
func _update_order_label() -> void:
	if order_label == null:
		return
	if standing_order == null:
		order_label.visible = false
		order_label.text = ""
		return
	var order: Vector2i = standing_order
	var remaining := HexCoords.distance(HexCoords.tile_to_axial(current_hex), HexCoords.tile_to_axial(order))
	order_label.visible = true
	order_label.text = "Order: move to tile(%d, %d) — %d hexes away" % [order.x, order.y, remaining]
