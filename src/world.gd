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

## Standing move order: the tile (odd-q) the ship keeps travelling to, one hex
## per turn along the recomputed shortest path, until it arrives. null when no
## order is active.
var standing_order: Variant = null

## Move selection state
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
	
	# Add End Turn button to HUD (bottom of screen, out of the way of clicks)
	end_turn_button = Button.new()
	end_turn_button.text = "End Turn"
	end_turn_button.position = Vector2(10, 300)
	end_turn_button.size = Vector2(100, 30)
	end_turn_button.pressed.connect(_on_end_turn_pressed)
	$hud_CanvasLayer.add_child(end_turn_button)
	
	# Add Go To button next to End Turn. It sets a standing move order: the
	# ship travels to the chosen hex, one hex per turn, until it arrives.
	move_button = Button.new()
	move_button.text = "Go To"
	move_button.position = Vector2(115, 300)
	move_button.size = Vector2(60, 30)
	move_button.pressed.connect(_on_move_pressed)
	$hud_CanvasLayer.add_child(move_button)
	
	# Shows the active standing order and how far the destination still is.
	order_label = Label.new()
	order_label.position = Vector2(10, 335)
	order_label.size = Vector2(250, 20)
	$hud_CanvasLayer.add_child(order_label)
	_update_order_label()


func _process(_delta: float) -> void:
	# Keyboard movement removed; use Go To + tile click instead
	pass


func _execute_turn() -> void:
	# Step one hex toward the standing order, if there is one.
	if standing_order != null:
		var goal := HexCoords.tile_to_axial(standing_order)
		var path = Pathfinder.find_path(HexCoords.tile_to_axial(current_hex), goal, $GalaxyManager.is_passable_axial)
		if path == null:
			# Defensive only: the galaxy is static and the order was validated
			# when set, so the route can't have disappeared. Keep the order.
			print("No route to", standing_order, "- keeping the order")
		elif path.size() == 1:
			# Already at the destination (defensive): the order completes.
			standing_order = null
			_clear_highlight()
		else:
			current_hex = HexCoords.axial_to_tile(path[1])
			_update_player_position()
			_spend_jump_fuel()
			$GalaxyManager.mark_visited(current_hex)
			$GalaxyManager.update_sight(current_hex)
			print("Moved to", current_hex)
			if HexCoords.distance(HexCoords.tile_to_axial(current_hex), goal) == 0:
				# Arrived: the order completes and its highlight is cleared.
				standing_order = null
				_clear_highlight()
		_sync_move_ui()
	
	# Reset for next turn
	turn_manager.reset_for_turn()


func _on_end_turn_pressed() -> void:
	turn_manager.end_player_turn()


## The Go To / Cancel button. No order: "Go To", enter destination selection.
## Selecting: "Cancel", exit selection. Order active: "Cancel", clear the
## order, its highlight and the order label. To re-order: Cancel, then Go To.
func _on_move_pressed() -> void:
	if awaiting_move_target:
		awaiting_move_target = false
	elif standing_order != null:
		standing_order = null
		_clear_highlight()
	else:
		awaiting_move_target = true
		print("Select any hex as the travel destination")
	_sync_move_ui()


## Restores the button label and the order label from the current state.
func _sync_move_ui() -> void:
	move_button.text = "Cancel" if (awaiting_move_target or standing_order != null) else "Go To"
	_update_order_label()


## Refreshes the order label: the destination and remaining hex distance, or
## empty when no order is active.
func _update_order_label() -> void:
	if standing_order == null:
		order_label.text = ""
		return
	var remaining := HexCoords.distance(HexCoords.tile_to_axial(current_hex), HexCoords.tile_to_axial(standing_order))
	order_label.text = "Order: move to tile(%d,%d), %d hexes away" % [standing_order.x, standing_order.y, remaining]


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
	# Destination selection bypasses sight: any galaxy hex may be the target.
	if awaiting_move_target:
		_select_move_target(pos)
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


## Player clicked a hex while choosing the destination of a standing order.
## Any galaxy hex may be the destination, but it must be passable and
## reachable: off-galaxy hexes, asteroid fields and hexes with no route are
## rejected (the galaxy is static, so "no route" is permanent).
func _select_move_target(pos: Vector2i) -> void:
	if not _hex_exists(pos):
		print("Cannot order a move to empty space")
		_cancel_selection()
		return
	var gm := $GalaxyManager
	if not gm.is_passable_axial(HexCoords.tile_to_axial(pos)):
		print("Cannot order a move there — the hex is an asteroid field")
		_cancel_selection()
		return
	var path = Pathfinder.find_path(HexCoords.tile_to_axial(current_hex), HexCoords.tile_to_axial(pos), gm.is_passable_axial)
	if path == null:
		print("Cannot order a move there — no route around the asteroid fields")
		_cancel_selection()
		return
	# Valid destination — take the standing order.
	awaiting_move_target = false
	standing_order = pos
	_highlight_move_target(pos)
	_sync_move_ui()
	print("Order: move to tile(%d,%d), %d hexes away" % [pos.x, pos.y, path.size() - 1])


## Exit destination selection without setting an order.
func _cancel_selection() -> void:
	awaiting_move_target = false
	_sync_move_ui()


## Show the yellow highlight on the standing order's destination hex
func _highlight_move_target(pos: Vector2i) -> void:
	if map_shader == null:
		return
	var local_pos: Vector2 = hex_map_layer.map_to_local(pos)
	var global_pos: Vector2 = hex_map_layer.to_global(local_pos)
	map_shader.set_shader_parameter("move_target_world_pos", global_pos)
	map_shader.set_shader_parameter("has_move_target", true)


## Clear the destination highlight. It stays up for the whole life of the
## standing order and is only cleared on cancel or arrival.
func _clear_highlight() -> void:
	if map_shader != null:
		map_shader.set_shader_parameter("has_move_target", false)