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
## Standing order: the hex (tile coords) the ship is travelling to. The order
## persists across turns: each turn the ship moves one hex along the shortest
## path to it, until it arrives. null when there is no order.
var standing_order: Variant = null

## Order selection state
var awaiting_order_target := false
@onready var move_button: Button = $hud_CanvasLayer/MoveButton
@onready var end_turn_button: Button = $hud_CanvasLayer/EndTurnButton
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
	
	# Set up map shader for order destination highlighting. Start with the
	# highlight explicitly off: no order is active yet.
	map_shader = $hex_map_layer.material as ShaderMaterial
	map_shader.set_shader_parameter("has_move_target", false)
	map_shader.set_shader_parameter("move_target_world_pos", Vector2.ZERO)
	
	# The End Turn and Move To buttons are scene nodes anchored to the
	# bottom-left corner; wire their pressed signals here.
	end_turn_button.pressed.connect(_on_end_turn_pressed)
	move_button.pressed.connect(_on_move_pressed)
	
	# Label above the button row showing the active standing order. Anchored
	# to the bottom-left corner like the buttons, so it tracks the corner
	# instead of a fixed pixel position.
	order_label = Label.new()
	order_label.anchor_top = 1.0
	order_label.anchor_bottom = 1.0
	order_label.offset_left = 20.0
	order_label.offset_top = -130.0
	order_label.offset_right = 620.0
	order_label.offset_bottom = -88.0
	$hud_CanvasLayer.add_child(order_label)


func _process(_delta: float) -> void:
	# Keyboard movement removed; use the Move To button + tile click instead
	pass


func _execute_turn() -> void:
	# Execute the standing order: one hex along the recomputed shortest path.
	if standing_order != null:
		var gm = $GalaxyManager
		var goal_axial := HexCoords.tile_to_axial(standing_order)
		var path = Pathfinder.find_path(HexCoords.tile_to_axial(current_hex), goal_axial, func(a: Vector2i) -> bool: return gm.is_passable_axial(a))
		if path != null and path.size() > 1:
			current_hex = HexCoords.axial_to_tile(path[1])
			_update_player_position()
			_spend_jump_fuel()
			gm.mark_visited(current_hex)
			gm.update_sight(current_hex)
			print("Moved to", current_hex)
			if current_hex == standing_order:
				# Arrived: the order is done
				_clear_standing_order()
			else:
				_update_order_label()
		elif path != null:
			# Already at the destination (defensive: orders are validated at
			# order time, so this is not expected to happen)
			_clear_standing_order()
		# path == null: defensive only; order-time validation makes this
		# unreachable. The order is kept and the ship does not move.
	
	# Reset for next turn
	turn_manager.reset_for_turn()


func _on_end_turn_pressed() -> void:
	turn_manager.end_player_turn()


## The Move To / Cancel button drives the standing-order state machine:
## no order, not selecting: "Move To" (press to enter selection).
## Selecting: "Cancel" (press to abort the selection).
## Order active, not selecting: "Cancel" (press to clear the order).
func _on_move_pressed() -> void:
	if awaiting_order_target:
		_exit_order_selection()
		return
	if standing_order != null:
		_clear_standing_order()
		return
	
	# Enter destination selection mode
	awaiting_order_target = true
	move_button.text = "Cancel"
	print("Select any hex as the travel destination")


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
## unseen hexes ignore clicks. In order selection mode, clicks bypass the
## sight check: any galaxy hex may be the destination.
func _on_tile_clicked(pos: Vector2i) -> void:
	# Check if we're selecting an order target
	if awaiting_order_target:
		_select_order_target(pos)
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


## Player clicked a hex while in order-target selection mode. A destination
## is valid if it exists in the galaxy, is passable (not an asteroid field)
## and is reachable. Anything else is rejected and exits selection.
func _select_order_target(pos: Vector2i) -> void:
	if not _hex_exists(pos):
		print("Cannot order travel to empty space")
		_exit_order_selection()
		return
	
	var gm = $GalaxyManager
	var goal_axial := HexCoords.tile_to_axial(pos)
	if not gm.is_passable_axial(goal_axial):
		print("Cannot travel there — asteroid fields are impassable")
		_exit_order_selection()
		return
	
	var path = Pathfinder.find_path(HexCoords.tile_to_axial(current_hex), goal_axial, func(a: Vector2i) -> bool: return gm.is_passable_axial(a))
	if path == null:
		print("No route to", pos)
		_exit_order_selection()
		return
	
	# Valid destination — accept the standing order
	standing_order = pos
	_exit_order_selection()
	_highlight_order(pos)
	_update_order_label()
	print("Order: move to tile(%d, %d), %d hexes away" % [pos.x, pos.y, path.size() - 1])


## Exit selection mode, restoring the button label for the current state.
func _exit_order_selection() -> void:
	awaiting_order_target = false
	_refresh_move_button()


## Clear the active standing order (cancelled or arrived).
func _clear_standing_order() -> void:
	standing_order = null
	_clear_highlight()
	_update_order_label()
	_refresh_move_button()


## Button label for the state: "Cancel" while selecting or while an order is
## active, "Move To" otherwise.
func _refresh_move_button() -> void:
	move_button.text = "Cancel" if (awaiting_order_target or standing_order != null) else "Move To"


## Shows the active order and its remaining distance; empty when there is no
## order.
func _update_order_label() -> void:
	if standing_order == null:
		order_label.text = ""
		return
	var remaining := HexCoords.distance(HexCoords.tile_to_axial(current_hex), HexCoords.tile_to_axial(standing_order))
	order_label.text = "Order: travel to (%d, %d), %d hexes left" % [standing_order.x, standing_order.y, remaining]


## Show yellow highlight on the ordered destination hex. It stays up for the
## life of the order; see _clear_highlight().
func _highlight_order(pos: Vector2i) -> void:
	if map_shader == null:
		return
	var local_pos: Vector2 = hex_map_layer.map_to_local(pos)
	var global_pos: Vector2 = hex_map_layer.to_global(local_pos)
	map_shader.set_shader_parameter("move_target_world_pos", global_pos)
	map_shader.set_shader_parameter("has_move_target", true)


## Clear the destination highlight (leaves the order and its label alone).
func _clear_highlight() -> void:
	if map_shader != null:
		map_shader.set_shader_parameter("has_move_target", false)
