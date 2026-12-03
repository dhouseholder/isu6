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
var pending_move: Variant = null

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
	
	# Add End Turn button to HUD (bottom of screen, out of the way of clicks)
	var end_turn_button = Button.new()
	end_turn_button.text = "End Turn"
	end_turn_button.position = Vector2(10, 300)
	end_turn_button.size = Vector2(100, 30)
	end_turn_button.pressed.connect(_on_end_turn_pressed)
	$hud_CanvasLayer.add_child(end_turn_button)


func _process(_delta: float) -> void:
	# Only accept movement input during input phase
	if not turn_manager.is_input_phase():
		return
	
	var move = Vector2i.ZERO

	# FLAT-TOP HEX MOVEMENT (axial q,r)
	# odd col
	if Input.is_action_just_pressed("move_northwest"):
		if current_hex.x % 2 != 0: move = Vector2i(-1, 0)
		else: move = Vector2i(-1, -1)
	elif Input.is_action_just_pressed("move_southwest"):
		if current_hex.x % 2 != 0: move = Vector2i(-1, 1)
		else: move = Vector2i(-1, 0)
	elif Input.is_action_just_pressed("move_northeast"):
		if current_hex.x % 2 != 0: move = Vector2i(1, 0)
		else: move = Vector2i(1, -1)
	elif Input.is_action_just_pressed("move_north"):
		move = Vector2i(0, -1)
	elif Input.is_action_just_pressed("move_southeast"):
		if current_hex.x % 2 != 0: move = Vector2i(1, 1)
		else: move = Vector2i(1, 0)
	elif Input.is_action_just_pressed("move_south"):
		move = Vector2i(0, 1)

	if move != Vector2i.ZERO:
		var target_hex = current_hex + move
		if _hex_exists(target_hex):
			# Queue the move instead of executing immediately
			pending_move = target_hex
			print("Queued move to", target_hex)


func _execute_turn() -> void:
	# Execute the pending movement
	if pending_move != null:
		current_hex = pending_move
		_update_player_position()
		_spend_jump_fuel()
		$GalaxyManager.mark_visited(current_hex)
		$GalaxyManager.update_sight(current_hex)
		print("Moved to", current_hex)
		pending_move = null
	
	# Reset for next turn
	turn_manager.reset_for_turn()


func _on_end_turn_pressed() -> void:
	turn_manager.end_player_turn()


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