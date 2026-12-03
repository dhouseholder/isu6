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

## Move selection state
var awaiting_move_target := false
var move_target_hex: Variant = null
var move_button: Button = null
var end_turn_button: Button = null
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
	
	# Set up map shader for move target highlighting
	map_shader = $hex_map_layer.material as ShaderMaterial
	
	# Add End Turn button to HUD (bottom of screen, out of the way of clicks)
	end_turn_button = Button.new()
	end_turn_button.text = "End Turn"
	end_turn_button.position = Vector2(10, 300)
	end_turn_button.size = Vector2(100, 30)
	end_turn_button.pressed.connect(_on_end_turn_pressed)
	$hud_CanvasLayer.add_child(end_turn_button)
	
	# Add Move button next to End Turn
	move_button = Button.new()
	move_button.text = "Move"
	move_button.position = Vector2(115, 300)
	move_button.size = Vector2(60, 30)
	move_button.pressed.connect(_on_move_pressed)
	$hud_CanvasLayer.add_child(move_button)


func _process(_delta: float) -> void:
	# Keyboard movement removed; use Move button + tile click instead
	pass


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
	
	# Clear any move target highlight
	_clear_move_target()
	
	# Reset for next turn
	turn_manager.reset_for_turn()


func _on_end_turn_pressed() -> void:
	turn_manager.end_player_turn()


func _on_move_pressed() -> void:
	# If already in move selection, cancel and clear highlight
	if awaiting_move_target:
		_clear_move_target()
		return
	
	# Enter move target selection mode
	awaiting_move_target = true
	move_button.text = "Cancel"
	print("Select an adjacent hex as move destination")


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
	# Check if we're selecting a move target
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


## Check if the tile is adjacent to the current hex (flat-top hex grid)
func _is_adjacent(to_hex: Vector2i) -> bool:
	# Adjacent hexes differ by exactly 1 in hex distance
	var distance := HexCoords.distance(HexCoords.tile_to_axial(current_hex), HexCoords.tile_to_axial(to_hex))
	return distance == 1


## Player clicked a hex while in move-target selection mode
func _select_move_target(pos: Vector2i) -> void:
	if not _hex_exists(pos):
		print("Cannot move to empty space")
		_clear_move_target()
		return
	
	if not _is_adjacent(pos):
		print("Cannot move there — too far; only adjacent hexes are allowed")
		_clear_move_target()
		return
	
	# Valid adjacent target — accept it
	move_target_hex = pos
	pending_move = pos
	awaiting_move_target = false
	move_button.text = "Move"
	_highlight_move_target(pos)
	print("Move target set to", pos)


## Show yellow highlight on the move target hex
func _highlight_move_target(pos: Vector2i) -> void:
	if map_shader == null:
		return
	var local_pos: Vector2 = hex_map_layer.map_to_local(pos)
	var global_pos: Vector2 = hex_map_layer.to_global(local_pos)
	map_shader.set_shader_parameter("move_target_world_pos", global_pos)
	map_shader.set_shader_parameter("has_move_target", true)


## Clear the move target highlight
func _clear_move_target() -> void:
	awaiting_move_target = false
	move_target_hex = null
	move_button.text = "Move"
	if map_shader != null:
		map_shader.set_shader_parameter("has_move_target", false)