class_name World
extends Node2D

## Emitted when a clicked tile has a system. The HUD's SystemInfoPanel shows it.
signal system_selected(system: Dictionary)

## Emitted when the selected ship changes in the Fleet menu. The camera and
## the HUD follow the selected ship.
signal ship_selection_changed

@onready var hex_map: HexMap = $hex_map
@onready var move_button: Button = $hud_CanvasLayer/MoveButton
@onready var end_turn_button: Button = $hud_CanvasLayer/EndTurnButton
@onready var fleet_button: Button = $hud_CanvasLayer/FleetButton
@onready var fleet_menu: Control = $hud_CanvasLayer/FleetMenu
@onready var context_menu: Control = $hud_CanvasLayer/ContextMenu

## The fleet, in id order. Built in _ready from data/fleet.json (no RNG),
## so ship creation never touches the fuel dice stream. The structures
## support any number of ships.
var ships: Array[Ship] = []
## The ship the player is giving orders to. Ship 1 by default; only the
## Fleet menu changes it — clicking a tile or system never deselects it.
var selected_ship: Ship = null
## The last ship the player selected. The camera and fuel gauge keep
## following it; null until the first selection.
var focus_ship: Ship = null
## One scene node per ship, in the same order as ships.
var ship_nodes: Array[Node2D] = []

## The fleet roster is data, not code: read from this file (name, hex,
## fuel, and optional hull_type per ship). Editing the fleet never touches
## GDScript. Ship 2's hex (Alpha IV, a star system in seed 42) is five
## hexes from Ship 1, and Ship 2 is a scout, so the game starts showing one
## of each hull type.
const FLEET_DATA_PATH := "res://data/fleet.json"

## The hull_type-to-scene table: which scene each hull type draws as. The
## Ship only carries the hull_type key (scripts/ship.gd).
const HULL_SCENES := {
	&"cruiser": preload("res://src/ships/cruiser.tscn"),
	&"scout": preload("res://src/ships/scout.tscn"),
}

## Rolls the fuel-cost dice. Seeded from the galaxy seed in _ready, so the
## same galaxy and the same moves always cost the same fuel. Shared by every
## ship: ships roll in id order, two rolls per jump.
var fuel_rng := RandomNumberGenerator.new()

## Turn-based movement system
var turn_manager: TurnManager

## Order selection state
var awaiting_order_target := false
var order_label: Label = null


## The ship the single-ship proxies refer to: the selected ship, or the
## first ship when nothing is selected, so reads before any selection
## behave exactly as with the single ship.
func _proxy_ship() -> Ship:
	return selected_ship if selected_ship != null else ships[0]


# Standing-order proxies over the proxy ship: position, fuel and order. They
# keep the single-ship API (and everything reading it) working.
#
# var current_hex: the proxy ship's tile hex.
var current_hex:
	get: return _proxy_ship().hex
	set(value): _proxy_ship().hex = value


# var fuel: the proxy ship's fuel tank.
var fuel:
	get: return _proxy_ship().fuel
	set(value): _proxy_ship().fuel = value


# var standing_order: the proxy ship's destination, or null.
var standing_order:
	get: return _proxy_ship().standing_order
	set(value): _proxy_ship().standing_order = value


func _ready() -> void:
	turn_manager = TurnManager.new()
	add_child(turn_manager)

	fuel_rng.seed = fuel_seed_for($GalaxyManager.galaxy_seed)
	_build_fleet()
	# Ship 1 is selected by default, so the ship info panel shows from the
	# start and Move To is enabled without an explicit fleet-menu selection.
	# (Skipped if the roster file failed to load and the fleet is empty.)
	if not ships.is_empty():
		selected_ship = ships[0]
		focus_ship = ships[0]

	var info_panel = $hud_CanvasLayer/SystemInfoPanel
	hex_map.tile_clicked.connect(_on_tile_clicked)
	system_selected.connect(info_panel.show_system)
	$GalaxyManager.system_visited.connect(info_panel.refresh_if_showing)
	$GalaxyManager.sight_changed.connect(_on_sight_changed)

	turn_manager.turn_ended.connect(_execute_turn)

	# The starting hexes count as visited (mark_visited is idempotent per
	# hex), and the fleet's sight is the union of every ship's radius.
	for s in ships:
		$GalaxyManager.mark_visited(s.hex)
	$GalaxyManager.update_fleet_sight(_fleet_centers())

	# The Move To and Fleet buttons are anchored to the bottom-left corner,
	# the End Turn button to the bottom-right corner; wire their pressed
	# signals here.
	end_turn_button.pressed.connect(_on_end_turn_pressed)
	move_button.pressed.connect(_on_move_pressed)
	fleet_button.pressed.connect(_on_fleet_pressed)
	fleet_menu.ship_selected.connect(select_ship)
	context_menu.background_clicked.connect(_on_context_menu_background_clicked)
	# Move To is a no-op until a ship is selected.
	_refresh_move_button()

	# The camera starts centered on the fleet instead of panning in from the
	# origin.
	var camera := get_node_or_null("Camera2D") as Camera2D
	if camera != null and not ship_nodes.is_empty():
		camera.global_position = ship_nodes[0].global_position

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


## Builds the roster from data/fleet.json and spawns one hull scene per
## ship, picked from HULL_SCENES by the ship's hull_type.
func _build_fleet() -> void:
	var roster := _load_fleet()
	for i in roster.size():
		var entry: Dictionary = roster[i]
		var hull_type: StringName = entry.get("hull_type", &"cruiser")
		ships.append(Ship.new(i, entry["name"], entry["hex"], entry.get("fuel", 200), hull_type))
		var node: Node2D = _hull_scene_for(hull_type).instantiate()
		node.name = "Ship%d" % i
		add_child(node)
		ship_nodes.append(node)
		_update_ship_position(ships[i])


## Reads the fleet roster from FLEET_DATA_PATH. Each JSON entry becomes
## {"name": String, "hex": Vector2i, "fuel": int, "hull_type": StringName},
## with fuel and hull_type defaulted when absent. Returns an empty roster
## (and an error) if the file is missing, unreadable, or its "ships" list
## is not a valid array — there is no built-in fallback, so a broken roster
## file starts the game with no ships.
func _load_fleet() -> Array:
	if not FileAccess.file_exists(FLEET_DATA_PATH):
		push_error("Fleet data not found at %s — starting with no ships" % FLEET_DATA_PATH)
		return []
	var file := FileAccess.open(FLEET_DATA_PATH, FileAccess.READ)
	if file == null:
		push_error("Fleet data could not be opened (%s) — starting with no ships" % FLEET_DATA_PATH)
		return []
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		push_error("Fleet data is not a JSON object — starting with no ships")
		return []
	var raw_ships: Variant = parsed.get("ships")
	if not raw_ships is Array or raw_ships.is_empty():
		push_error("Fleet data has no 'ships' array — starting with no ships")
		return []
	var roster: Array = []
	for raw in raw_ships:
		if not raw is Dictionary:
			push_error("Fleet data entry is not an object — starting with no ships")
			return []
		var entry: Dictionary = raw
		var hex_raw: Variant = entry.get("hex")
		if not hex_raw is Array or hex_raw.size() != 2:
			push_error("Fleet data entry has no valid 'hex' [x, y] — starting with no ships")
			return []
		roster.append({
			"name": str(entry.get("name", "Ship")),
			"hex": Vector2i(int(hex_raw[0]), int(hex_raw[1])),
			"fuel": int(entry.get("fuel", 200)),
			"hull_type": StringName(str(entry.get("hull_type", "cruiser"))),
		})
	return roster


## The hull scene for a hull_type; unknown types fall back to the cruiser.
func _hull_scene_for(hull_type: StringName) -> PackedScene:
	return HULL_SCENES.get(hull_type, HULL_SCENES[&"cruiser"])


## Sets the selected ship the player is giving orders to (Fleet menu).
## A null selection keeps focus on the previous ship so the camera and
## fuel gauge do not jump to the first ship. Emits
## ship_selection_changed.
func select_ship(ship: Ship) -> void:
	if ship != null:
		focus_ship = ship
	selected_ship = ship
	ship_selection_changed.emit()
	_refresh_move_button()
	_refresh_order_display()


## Opens the fleet menu, listing every ship with its position and order.
func _on_fleet_pressed() -> void:
	fleet_menu.refresh(ships, selected_ship)


func _execute_turn() -> void:
	# Resolve every order, in ship-id order: each ship with a standing order
	# moves one hex along its recomputed shortest path. The path is
	# recomputed per ship so a ship stalled behind a ship that just moved
	# proceeds next turn.
	var gm = $GalaxyManager
	for ship in ships:
		if ship.standing_order == null:
			continue
		var start_axial := HexCoords.tile_to_axial(ship.hex)
		var goal_axial := HexCoords.tile_to_axial(ship.standing_order)
		var path = Pathfinder.find_path(start_axial, goal_axial, func(a: Vector2i) -> bool: return _passable_for_ship(ship, a))
		if path != null and path.size() > 1:
			# Update the ship's facing once per turn, along this turn's hop
			# (computed before the move, while its position still is).
			var next_tile := HexCoords.axial_to_tile(path[1])
			_face_ship(ship, hex_map.center_of(next_tile) - hex_map.center_of(ship.hex))
			ship.hex = next_tile
			_update_ship_position(ship)
			_spend_jump_fuel(ship)
			gm.mark_visited(ship.hex)
			print("Moved to", ship.hex)
			if ship.hex == ship.standing_order:
				# Arrived: the order is done
				_clear_standing_order(ship)
			elif ship == selected_ship:
				_update_order_label()
		elif path != null:
			# Already at the destination (defensive: orders are validated at
			# order time, so this is not expected to happen)
			_clear_standing_order(ship)
		# path == null: the route is blocked right now (e.g. the goal hex is
		# occupied by another ship). The ship holds position and the order is
		# kept; the route is retried next turn.
	# Fleet sight is the union of every ship's radius; recompute once after
	# all moves.
	gm.update_fleet_sight(_fleet_centers())

	# Reset for next turn
	turn_manager.reset_for_turn()


func _on_end_turn_pressed() -> void:
	turn_manager.end_player_turn()


## The Move To / Cancel button drives the standing-order state machine for
## the selected ship:
## no order, not selecting: "Move To" (press to enter selection).
## Selecting: "Cancel" (press to abort the selection).
## Order active, not selecting: "Cancel" (press to clear the order).
## It is a no-op until a ship is selected (the button is disabled then).
func _on_move_pressed() -> void:
	if selected_ship == null:
		print("Select a ship in the Fleet menu first")
		return
	if awaiting_order_target:
		_exit_order_selection()
		return
	if standing_order != null:
		_clear_standing_order(selected_ship)
		return

	# Enter destination selection mode
	awaiting_order_target = true
	move_button.text = "Cancel"
	print("Select any hex as the travel destination")


func _update_ship_position(ship: Ship) -> void:
	var node := _ship_node(ship)
	if node == null:
		return
	node.global_position = hex_map.center_of(ship.hex)


## Points the ship's hull along `dir` (world space). Facing is updated once
## per turn, at turn resolution, and is kept as-is when a ship does not move.
func _face_ship(ship: Ship, dir: Vector2) -> void:
	var node := _ship_node(ship)
	if node == null:
		return
	var hull := node.get_node_or_null("Hull") as ShipMesh
	if hull != null:
		hull.face_direction(dir)


## Each jump to a neighbouring hex costs two dice minus one (1 to 11) fuel.
## Placing the fleet at its starts is free.
func _spend_jump_fuel(ship: Ship) -> void:
	var dice1 = fuel_rng.randi_range(1,6)
	var dice2 = fuel_rng.randi_range(1,6)
	ship.fuel -= dice1 + dice2 - 1


## Seed for the fuel dice: derived from the galaxy seed, but a different
## stream from the generator's, so fuel rolls never repeat galaxy rolls.
static func fuel_seed_for(galaxy_seed: int) -> int:
	return hash("fuel:%d" % galaxy_seed)


func _hex_exists(hex_coord: Vector2i) -> bool:
	return $GalaxyManager.get_system_at(hex_coord) != null


## A hex is walkable for `ship` if the galaxy allows it and no *other* ship
## is on it. The ship's own hex stays passable so an order to itself remains
## a harmless no-op, exactly as with the single ship today.
func _passable_for_ship(ship: Ship, axial: Vector2i) -> bool:
	if not $GalaxyManager.is_passable_axial(axial):
		return false
	for s in ships:
		if s != ship and HexCoords.tile_to_axial(s.hex) == axial:
			return false
	return true


## The ship standing on an axial hex, or null if none.
func _ship_occupying(axial: Vector2i) -> Ship:
	for s in ships:
		if HexCoords.tile_to_axial(s.hex) == axial:
			return s
	return null


## The node the camera follows: the focus ship (the last ship selected),
## or the first ship before any selection.
func get_focus_ship_node() -> Node2D:
	if ships.is_empty() or ship_nodes.is_empty():
		return null
	var idx := ships.find(focus_ship)
	return ship_nodes[idx if idx >= 0 else 0]


## Every ship's hex, in id order: the centers of the fleet's union sight.
func _fleet_centers() -> Array:
	var centers: Array = []
	for s in ships:
		centers.append(s.hex)
	return centers


func _ship_node(ship: Ship) -> Node2D:
	var idx := ships.find(ship)
	if idx < 0:
		return null
	return ship_nodes[idx]


## Only systems in the fleet's sight can be selected; remembered (seen) and
## unseen hexes ignore clicks. In order selection mode, clicks bypass the
## sight check: any galaxy hex may be the destination. A click in normal
## mode pops the context menu at the pointer with an order for the
## selected ship (the info panel still auto-opens for systems in sight).
func _on_tile_clicked(pos: Vector2i, screen_pos: Vector2 = Vector2.ZERO) -> void:
	# Check if we're selecting an order target
	if awaiting_order_target:
		_select_order_target(pos)
		return

	if selected_ship != null:
		context_menu.open_at(screen_pos, [
			{"label": "Move Here (%s)" % selected_ship.name, "callback": _on_move_here_pressed.bind(pos)},
		])

	if not $GalaxyManager.is_in_sight(pos):
		return
	var system = $GalaxyManager.get_system_at(pos)
	if system != null:
		print("Clicked:", system.name, "Type:", system.type)
		system_selected.emit(system)
		# Inspecting a system only opens the info panel: the current ship
		# stays selected, so its orders can always be issued or changed.


## The context menu's "Move Here (Ship N)" row: issue the standing order to
## the selected ship for the tapped tile.
func _on_move_here_pressed(pos: Vector2i) -> void:
	if selected_ship == null:
		return
	if _try_issue_order(selected_ship, pos):
		_refresh_move_button()


## The context menu's backdrop was tapped: if the tap lands on a galaxy hex
## the menu reopens there (moving the menu to the new tile in one tap);
## over empty space it simply stays closed.
func _on_context_menu_background_clicked(pos: Vector2) -> void:
	var canvas_pos: Vector2 = hex_map.get_canvas_transform().affine_inverse() * pos
	var tile := hex_map.tile_at_point(canvas_pos)
	if $GalaxyManager.get_system_at(tile) == null:
		return
	_on_tile_clicked(tile, pos)


## The info panel only shows systems in sight: close it when its system
## drops out of view.
func _on_sight_changed() -> void:
	var info_panel = $hud_CanvasLayer/SystemInfoPanel
	if info_panel.visible and not info_panel.system.is_empty():
		if $GalaxyManager.fog_at_axial(info_panel.system.position) != $GalaxyManager.Fog.VISIBLE:
			info_panel.close()


## The selected ship clicked a hex while in order-target selection mode:
## try to issue the order, then exit selection either way.
func _select_order_target(pos: Vector2i) -> void:
	_try_issue_order(_proxy_ship(), pos)
	_exit_order_selection()


## Validates a standing-order destination for `ship` and, if valid, sets
## the order and refreshes the HUD (label and yellow highlight, when this
## is the selected ship). A destination is valid if it exists in the galaxy,
## is passable (not an asteroid field), is not occupied by another ship, and
## is reachable for the ship. Returns false (printing the reason) otherwise.
## Shared by the Move To button selection and the tile context menu.
func _try_issue_order(ship: Ship, pos: Vector2i) -> bool:
	if not _hex_exists(pos):
		print("Cannot order travel to empty space")
		return false

	var gm = $GalaxyManager
	var goal_axial := HexCoords.tile_to_axial(pos)
	if not gm.is_passable_axial(goal_axial):
		print("Cannot travel there — asteroid fields are impassable")
		return false

	if _ship_occupying(goal_axial) != null:
		print("Cannot travel there — another ship is on that hex")
		return false

	var path = Pathfinder.find_path(HexCoords.tile_to_axial(ship.hex), goal_axial, func(a: Vector2i) -> bool: return _passable_for_ship(ship, a))
	if path == null:
		print("No route to", pos)
		return false

	# Valid destination — set the standing order
	ship.standing_order = pos
	if ship == selected_ship:
		_highlight_order(pos)
		_update_order_label()
	print("Order: move to tile(%d, %d), %d hexes away" % [pos.x, pos.y, path.size() - 1])
	return true


## Exit selection mode, restoring the button label for the current state.
func _exit_order_selection() -> void:
	awaiting_order_target = false
	_refresh_move_button()


## Clear the active standing order of `ship` (cancelled or arrived). The HUD
## (label, highlight, button) tracks the selected ship, so it is refreshed
## only when `ship` is the one selected.
func _clear_standing_order(ship: Ship) -> void:
	ship.standing_order = null
	if ship == selected_ship:
		_refresh_order_display()
		_refresh_move_button()


## Button label for the state: "Cancel" while selecting or while the
## selected ship has an order, "Move To" otherwise. The button is disabled
## until a ship is selected.
func _refresh_move_button() -> void:
	move_button.text = "Cancel" if (awaiting_order_target or standing_order != null) else "Move To"
	move_button.disabled = selected_ship == null


## The label and the yellow destination highlight show the selected ship's
## order; both clear when there is no selection or no order.
func _refresh_order_display() -> void:
	if selected_ship == null or selected_ship.standing_order == null:
		_clear_highlight()
		order_label.text = ""
		return
	_highlight_order(selected_ship.standing_order)
	_update_order_label()


## Shows the selected ship's order and its remaining distance; empty when
## there is no selected ship with an order.
func _update_order_label() -> void:
	if selected_ship == null or selected_ship.standing_order == null:
		order_label.text = ""
		return
	var remaining := HexCoords.distance(HexCoords.tile_to_axial(selected_ship.hex), HexCoords.tile_to_axial(selected_ship.standing_order))
	order_label.text = "Order: travel to (%d, %d), %d hexes left" % [selected_ship.standing_order.x, selected_ship.standing_order.y, remaining]


## Show yellow highlight on the ordered destination hex. It stays up for the
## life of the order; see _clear_highlight().
func _highlight_order(pos: Vector2i) -> void:
	hex_map.set_order_target(pos)


## Clear the destination highlight (leaves the order and its label alone).
func _clear_highlight() -> void:
	hex_map.set_order_target(null)
