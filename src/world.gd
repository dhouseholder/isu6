class_name World
extends Node2D

## Emitted when a clicked tile has a system. The HUD's SystemInfoPanel shows it.
signal system_selected(system: Dictionary)

## Emitted when the selected ship changes (Fleet menu or the Next Ship
## button). The camera and the HUD follow the selected ship.
signal ship_selection_changed

@onready var hex_map: HexMap = $hex_map
@onready var end_turn_button: Button = $hud_CanvasLayer/EndTurnButton
@onready var fleet_button: Button = $hud_CanvasLayer/FleetButton
@onready var next_ship_button: Button = $hud_CanvasLayer/NextShipButton
@onready var menu_button: Button = $hud_CanvasLayer/MenuButton
@onready var fleet_menu: Control = $hud_CanvasLayer/FleetMenu
@onready var game_menu: Control = $hud_CanvasLayer/GameMenu
@onready var settings_menu: Control = $hud_CanvasLayer/SettingsMenu
@onready var context_menu: Control = $hud_CanvasLayer/ContextMenu
@onready var components_panel: Control = $hud_CanvasLayer/ComponentsPanel
@onready var resource_bar: Control = $hud_CanvasLayer/ResourceStatusBar
@onready var tech_button: Button = $hud_CanvasLayer/TechButton
@onready var tech_tree_panel: Control = $hud_CanvasLayer/TechTreePanel

## The fleet, in id order. Built in _ready from data/fleet.json (no RNG).
## The structures support any number of ships.
var ships: Array[Ship] = []
## The ship the player is giving orders to. Ship 1 by default; only the
## Fleet menu and the Next Ship button change it — clicking a tile or
## system never deselects it.
var selected_ship: Ship = null
## The last ship the player selected. The camera and fuel gauge keep
## following it; null until the first selection.
var focus_ship: Ship = null
## One scene node per ship, in the same order as ships.
var ship_nodes: Array[Node2D] = []

## The fleet's global resource stores: Minerals, Radioactives, Food and
## Science collected at end of turn (world._harvest and _harvest_science).
## Uncapped, they start at 0 and show in the top status bar
## (ResourceStatusBar). Fuel is not stored here — each ship carries its own
## fuel in its tank. Saved with the game (see _save_dict / _load_save).
var store_minerals: int = 0
var store_radioactives: int = 0
var store_food: int = 0
var store_science: int = 0

## The technologies already researched (tech ids from data/techtree.json, as
## StringName). A researched tech is one-time: its Research button is disabled
## and researching it again is a no-op. Saved with the game (see _save_dict /
## _load_save); older saves carry none and start with an empty list.
var researched_techs: Array[StringName] = []

## Visual hop duration in seconds. Turn resolution is instant (ship data is
## authoritative right away); the ship node then glides to its new hex over
## this long. Purely visual: no RNG, no gameplay state.
const HOP_DURATION := 0.3
## How far behind the ship centre the engine trail emits, in px.
const TRAIL_BACK_OFFSET := 10.0
## One hop tween per ship node (keyed by the node); a new hop kills the
## previous tween so rapid End Turns retarget smoothly.
var _hop_tweens: Dictionary = {}

## Warp animation timing. A warp resolves in data at once (see _resolve_warps),
## but the focus ship's galaxy swap and node reposition wait for this sequence
## so the player sees the departure flash before the new galaxy appears: fade
## out with a ring at the departure hex, a beat of darkness, swap, then fade
## the node back in at the destination with a second ring. Purely visual: no
## RNG, no gameplay state.
const WARP_FADE_DURATION := 0.75
const WARP_PAUSE_DURATION := 0.6
## The arrival horn sounds this long into the dark beat (after the fade-out
## completes), not at its very start; the pause is split around the horn so
## the beat's total length is unchanged.
const WARP_HORN_DELAY := 0.25
## A ring's collapse or expansion time in seconds; slightly longer than the
## fade so the flash lingers a beat past the ship.
const WARP_RING_DURATION := 1.05
## A ring's radius in px at the edge of the tile (tiles are 48 px across, so
## the hex reaches 24 px from its center): the departure ring collapses from
## there down to zero, the arrival ring expands from zero up to there.
const WARP_RING_TILE_RADIUS := 24.0

## One pending warp animation per ship (keyed by the ship, mirroring
## _hop_tweens): {"tween": Tween, "galaxy_id": int, "tile": Vector2i} — the
## tween driving the sequence plus the swap it will land. A new warp resolving
## mid-animation completes the pending one by snapping first
## (_finish_warp_anim), so the previous jump lands before the new one starts.
var _warp_anims: Dictionary = {}

## The fleet roster is data, not code: read from this file (name, hex,
## components, and optional hull_type and galaxy per ship). Editing the fleet
## never touches GDScript. A var rather than a const so tests can point it
## at a fixture file under user://.
var fleet_data_path := "res://data/fleet.json"

## The save format version (see _save_dict / _load_save). Bumped when the
## saved layout changes in a way older saves cannot be read back from.
## Version 2 adds the deposit lists per galaxy (fuel, minerals, radioactives,
## food and science) and the fleet's global resource stores; version-1 saves
## still load (the new fields default: stores at 0, deposits as generated —
## science included, since nothing could have drained it yet).
const SAVE_VERSION := 2

## The highest galaxy id a warp can target: warp destinations are drawn from
## 0..WARP_MAX_GALAXY_ID, generated on demand (see ensure_galaxy).
const WARP_MAX_GALAXY_ID := 1023

## RNG for warp destinations (which galaxy, which tile). A var so tests can
## seed it for determinism — the same pattern as fleet_data_path.
var warp_rng := RandomNumberGenerator.new()

## The one hull scene every ship draws with: the hull type is data
## (data/hulls.json, read by HullCatalog), set on the node's Hull child by
## _make_ship_node() before it enters the tree. The Ship only carries the
## hull_type key (scripts/ship.gd).
const HULL_SCENE := preload("res://src/ships/ship.tscn")

## Turn-based movement system
var turn_manager: TurnManager

## The last idle ship the End Turn button selected in the current cycle;
## null means a fresh cycle. The button cycles through every idle ship
## (standing_order == null) once — in roster order, no wrap-around — then
## ends the turn, which resets the cycle.
var _idle_cycle_last: Ship = null

## The End Turn button's background: green while it reads "End Turn" (every
## idle ship has been cycled or ordered), the scene's amber while it reads
## "Next Idle Ship". The scene assigns one style to the normal, hover and pressed
## states, so the recolor assigns one duplicate to all three. The duplicate is
## per world instance: scene sub-resources are shared between instantiations
## of the same scene, so mutating the scene's style in place would leak the
## recolor into every other world (and into the base-color capture of the
## next one). The amber is not hardcoded — it is captured from the scene on
## the first refresh.
const END_TURN_GREEN := Color(0.2, 0.75, 0.3)
var _end_turn_base_color := Color(0, 0, 0, 0)
var _end_turn_style_ready := false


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

	# A saved game continues from its state (the title screen's Continue
	# button reads it into the SaveGame autoload first); a fresh game builds
	# the fleet from data/fleet.json.
	var savegame := _savegame()
	if not savegame.loaded_state.is_empty():
		_load_save(savegame.loaded_state)
		savegame.loaded_state = {}
	else:
		_build_fleet()
		# Ship 1 is selected by default, so the ship info panel shows from the
		# start without an explicit fleet-menu selection.
		# (Skipped if the roster file failed to load and the fleet is empty.)
		if not ships.is_empty():
			selected_ship = ships[0]
			focus_ship = ships[0]
	_refresh_ship_highlight()

	var info_panel = $hud_CanvasLayer/SystemInfoPanel
	hex_map.tile_clicked.connect(_on_tile_clicked)
	system_selected.connect(info_panel.show_system)
	$GalaxyManager.system_visited.connect(info_panel.refresh_if_showing)
	$GalaxyManager.sight_changed.connect(_on_sight_changed)
	$GalaxyManager.active_galaxy_changed.connect(_on_active_galaxy_changed)

	turn_manager.turn_ended.connect(_execute_turn)

	# The starting hexes count as visited in their own galaxy (mark_visited
	# is idempotent per hex), and the fleet's sight is the union of every
	# ship's radius. The active galaxy follows the focus ship (Ship 1 → 0)
	# before the first sight update.
	for s in ships:
		$GalaxyManager.mark_visited(s.hex, s.galaxy_id)
	if focus_ship != null:
		$GalaxyManager.set_active_galaxy(focus_ship.galaxy_id)
	_update_ship_nodes_visibility()
	$GalaxyManager.update_fleet_sight(_fleet_centers())

	# The Fleet and Next Ship buttons are anchored to the bottom-left
	# corner, the End Turn button to the bottom-right and the Menu button to
	# the top-right; wire their pressed signals here. The End Turn button
	# doubles as the idle-ship cycler (see _on_end_turn_button_pressed), so it
	# goes to the cycle handler, not the bare end-turn one.
	end_turn_button.pressed.connect(_on_end_turn_button_pressed)
	_update_end_turn_button()
	fleet_button.pressed.connect(_on_fleet_pressed)
	next_ship_button.pressed.connect(_on_next_ship_pressed)
	tech_button.pressed.connect(_on_tech_pressed)
	fleet_menu.ship_selected.connect(select_ship)
	ship_selection_changed.connect(_refresh_components_panel_if_open)
	context_menu.background_clicked.connect(_on_context_menu_background_clicked)
	# The main menu and the settings menu swap into each other: the game menu
	# opens from the Menu button, its Settings button trades it for the
	# settings menu, and closing the settings menu comes back here. The game
	# menu's Exit Game button saves and closes the game.
	menu_button.pressed.connect(_on_menu_pressed)
	game_menu.settings_pressed.connect(_on_settings_pressed)
	game_menu.exit_pressed.connect(_on_exit_game_pressed)
	settings_menu.closed.connect(_on_settings_menu_closed)

	# The camera starts centered on the fleet instead of panning in from the
	# origin.
	var camera := get_node_or_null("Camera2D") as Camera2D
	if camera != null and not ship_nodes.is_empty():
		camera.global_position = ship_nodes[0].global_position


func _process(_delta: float) -> void:
	pass


## Builds the roster from data/fleet.json and spawns one ship node per
## ship, drawn with the ship's hull_type (data/hulls.json via HullCatalog).
func _build_fleet() -> void:
	var roster := _load_fleet()
	for i in roster.size():
		var entry: Dictionary = roster[i]
		var hull_type: StringName = entry.get("hull_type", &"cruiser")
		var ship := Ship.new(i, entry["name"], entry["hex"], 0, hull_type, entry.get("galaxy", 0), entry.get("components", {}))
		# Ships start full at their fuel tank capacity (a tankless ship at 0).
		ship.fuel = ship.fuel_capacity()
		ships.append(ship)
		var node: Node2D = _make_ship_node(hull_type)
		node.name = "Ship%d" % i
		# First child, so the trail draws behind the shadow and hull.
		node.add_child(_make_trail())
		add_child(node)
		ship_nodes.append(node)
		_update_ship_position(ships[i])


## Reads the fleet roster from fleet_data_path. Each JSON entry becomes
## {"name": String, "hex": Vector2i, "hull_type": StringName, "galaxy": int,
## "components": Dictionary}, with hull_type, galaxy and components defaulted
## when absent. A stray "fuel" key in the JSON is ignored (fuel comes from
## fuel tank components). Returns an empty roster (and an error) if
## the file is missing, unreadable, its "ships" list is not a valid array, or
## an entry names a galaxy that does not exist, carries a malformed "components"
## loadout, or has a non-integer/negative component count — there is no
## built-in fallback, so a broken roster file starts the game with no ships.
## A component type the catalog does not know is logged by name and skipped;
## the ship and the rest of its loadout are kept.
func _load_fleet() -> Array:
	if not FileAccess.file_exists(fleet_data_path):
		push_error("Fleet data not found at %s — starting with no ships" % fleet_data_path)
		return []
	var file := FileAccess.open(fleet_data_path, FileAccess.READ)
	if file == null:
		push_error("Fleet data could not be opened (%s) — starting with no ships" % fleet_data_path)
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
		var galaxy: int = int(entry.get("galaxy", 0))
		if galaxy < 0 or galaxy >= $GalaxyManager.galaxy_count:
			push_error("Fleet data entry has an out-of-range galaxy id %d — starting with no ships" % galaxy)
			return []
		var components_raw: Variant = _valid_components(entry)
		if components_raw == null:
			return []
		var components: Dictionary = components_raw
		roster.append({
			"name": str(entry.get("name", "Ship")),
			"hex": Vector2i(int(hex_raw[0]), int(hex_raw[1])),
			"hull_type": StringName(str(entry.get("hull_type", "cruiser"))),
			"galaxy": galaxy,
			"components": components,
		})
	return roster


## One roster entry's "components" loadout (type -> count). An absent key is
## an empty loadout. A non-object loadout, a count that is not a number, a
## fractional or negative count is an invalid entry: logs and returns null so
## the caller rejects the whole roster. A type the catalog does not know is
## logged by name and skipped, keeping the ship and the rest of the loadout.
func _valid_components(entry: Dictionary) -> Variant:
	var raw: Variant = entry.get("components", {})
	if not raw is Dictionary:
		push_error("Fleet data entry has a non-object 'components' — starting with no ships")
		return null
	var components: Dictionary = {}
	for type in raw:
		var count_raw: Variant = raw[type]
		if not (count_raw is int or count_raw is float):
			push_error("Fleet data entry fits component '%s' with a non-numeric count — starting with no ships" % type)
			return null
		var count: int = int(count_raw)
		if float(count_raw) != float(count):
			push_error("Fleet data entry fits component '%s' with a fractional count — starting with no ships" % type)
			return null
		if count < 0:
			push_error("Fleet data entry fits component '%s' with a negative count — starting with no ships" % type)
			return null
		if ComponentCatalog.stats_of(StringName(type)).is_empty():
			push_error("Fleet data entry fits unknown component '%s' — skipping it" % type)
			continue
		components[StringName(type)] = count
	return components


# ---------------------------------------------------------------- save / load

## Serializes the game state for the save file: the fleet (per ship: id,
## name, hex, galaxy, fuel, standing order, hull type, components loadout,
## queued warp and WAIT), the galaxy state (seed, count, the galaxies that
## exist, and their explored/visited hexes plus every system's remaining
## resource deposits — the galaxies themselves regenerate from the seed, so
## only the flags and the deposits need saving), the fleet's global resource
## stores, the researched technologies, the active galaxy, the selection and
## the End Turn idle cycle. Versioned so future layouts can migrate.
func _save_dict() -> Dictionary:
	var gm = $GalaxyManager
	var galaxy_records := {}
	for galaxy_id in gm.galaxies:
		var record := {"explored": [], "visited": [], "fuel": [], "minerals": [], "radioactives": [], "food": [], "science": []}
		var systems: Dictionary = gm.galaxies[galaxy_id]["systems"]
		for axial in systems:
			var system: Dictionary = systems[axial]
			if system.explored:
				record["explored"].append([axial.x, axial.y])
			if system.visited:
				record["visited"].append([axial.x, axial.y])
			# Every resource deposit the system still holds, by type.
			for res in system.get("resources", []):
				if res is Dictionary and record.has(res.get("type", "")):
					record[res.get("type", "")].append([axial.x, axial.y, int(res.get("amount", 0))])
		galaxy_records[str(galaxy_id)] = record
	var ship_records: Array = []
	for s in ships:
		ship_records.append({
			"id": s.id,
			"name": s.name,
			"hex": [s.hex.x, s.hex.y],
			"galaxy": s.galaxy_id,
			"fuel": s.fuel,
			"standing_order": [s.standing_order.x, s.standing_order.y] if s.standing_order != null else null,
			"hull_type": str(s.hull_type),
			"components": _string_keyed(s.components),
			"warping": s.warping,
			"waiting": s.waiting,
		})
	return {
		"version": SAVE_VERSION,
		"galaxy_seed": gm.galaxy_seed,
		"galaxy_count": gm.galaxy_count,
		"active_galaxy_id": gm.active_galaxy_id,
		"galaxies": galaxy_records,
		"stores": {"minerals": store_minerals, "radioactives": store_radioactives, "food": store_food, "science": store_science},
		"researched_techs": _string_list(researched_techs),
		"ships": ship_records,
		"selected_ship": ships.find(selected_ship),
		"focus_ship": ships.find(focus_ship),
		"idle_cycle_last": ships.find(_idle_cycle_last),
	}


## The loadout with String keys (StringName keys would not survive JSON).
func _string_keyed(components: Dictionary) -> Dictionary:
	var out := {}
	for type in components:
		out[str(type)] = components[type]
	return out


## An array of StringName (or any) items as plain Strings, for the save file
## (StringName keys and values do not survive JSON).
func _string_list(items: Array) -> Array:
	var out: Array = []
	for item in items:
		out.append(str(item))
	return out


## Writes the current state to the save file (SaveGame.save_path). A failed
## write is logged; the game keeps running.
func save_game() -> void:
	var savegame := _savegame()
	if not savegame.save_game(_save_dict()):
		push_error("Save failed: %s could not be written" % savegame.save_path)


## The SaveGame autoload node, fetched by path instead of by identifier: this
## script carries the World class_name the -s test harness references, and the
## harness compiles it before the engine registers the autoload singletons
## (the same reason the tests fetch Settings from the tree).
func _savegame() -> Node:
	return get_node("/root/SaveGame")


## Restores a saved state (the SaveGame autoload's loaded_state) into this
## world, replacing the fleet _build_fleet() would have created. The galaxies
## regenerate from the saved seed and count (the same seed always produces
## the same galaxies), the explored/visited flags and the remaining resource
## deposits are re-applied to the fresh systems, the fleet's global resource
## stores come back, and the fleet, selection, active galaxy and End Turn
## cycle are restored from the save. Called from _ready before the scene's
## own setup continues.
func _load_save(state: Dictionary) -> void:
	var gm = $GalaxyManager
	var saved_seed: int = int(state.get("galaxy_seed", gm.galaxy_seed))
	var saved_count: int = int(state.get("galaxy_count", gm.galaxy_count))
	# Regenerate only when the save's seed/count differ from the scene's
	# defaults (the common case: the game seed never changes, so the galaxies
	# the scene already generated are the right ones and the map's graphics
	# stay valid). The rare path rebuilds the map's graphics, which were
	# built from the scene's galaxies.
	if gm.galaxy_seed != saved_seed or gm.galaxy_count != saved_count:
		gm.galaxy_seed = saved_seed
		gm.galaxy_count = saved_count
		gm.generate_and_apply(saved_seed)
		hex_map._rebuild_graphics()
		hex_map._refresh_fog()
	# Galaxies beyond galaxy_count (warped to) regenerate on demand; re-apply
	# the explored/visited flags and the fuel deposits to every saved galaxy.
	var galaxy_records: Dictionary = state.get("galaxies", {})
	for galaxy_key in galaxy_records:
		var galaxy_id := int(galaxy_key)
		if not gm.ensure_galaxy(galaxy_id):
			continue
		var systems: Dictionary = gm.galaxies[galaxy_id]["systems"]
		for pair in galaxy_records[galaxy_key].get("explored", []):
			var axial := Vector2i(int(pair[0]), int(pair[1]))
			if systems.has(axial):
				systems[axial].explored = true
		for pair in galaxy_records[galaxy_key].get("visited", []):
			var axial := Vector2i(int(pair[0]), int(pair[1]))
			if systems.has(axial):
				systems[axial].visited = true
		# Deposits are finite and drain as they are harvested; the regenerated
		# systems carry the full generated amounts, so the save's remaining
		# amounts win. Fuel, minerals, radioactives, food and science each keep
		# their own list (version-1 saves carry only the fuel list). A saved
		# deposit the regenerated system does not carry is added, so its amount
		# is never lost.
		for type in ["fuel", "minerals", "radioactives", "food", "science"]:
			for entry in galaxy_records[galaxy_key].get(type, []):
				var axial := Vector2i(int(entry[0]), int(entry[1]))
				if not systems.has(axial):
					continue
				var system: Dictionary = systems[axial]
				var deposit: Dictionary = _resource_deposit(system, type)
				if deposit.is_empty():
					system.resources.append({"type": type, "amount": int(entry[2])})
				else:
					deposit["amount"] = int(entry[2])
	# The fleet, in save order.
	ships.clear()
	ship_nodes.clear()
	for record in state.get("ships", []):
		var ship := Ship.new(
				int(record["id"]), str(record["name"]),
				Vector2i(int(record["hex"][0]), int(record["hex"][1])),
				int(record["fuel"]), StringName(str(record["hull_type"])),
				int(record["galaxy"]), _load_components(record.get("components", {})))
		ship.warping = bool(record.get("warping", false))
		ship.waiting = bool(record.get("waiting", false))
		var order: Variant = record.get("standing_order")
		ship.standing_order = Vector2i(int(order[0]), int(order[1])) if order is Array else null
		ships.append(ship)
		var node: Node2D = _make_ship_node(ship.hull_type)
		node.name = "Ship%d" % ship.id
		# First child, so the trail draws behind the shadow and hull.
		node.add_child(_make_trail())
		add_child(node)
		ship_nodes.append(node)
		_update_ship_position(ship)
	# The selection, the active galaxy and the End Turn cycle.
	var sel_idx := int(state.get("selected_ship", -1))
	selected_ship = ships[sel_idx] if sel_idx >= 0 and sel_idx < ships.size() else (ships[0] if not ships.is_empty() else null)
	var focus_idx := int(state.get("focus_ship", -1))
	focus_ship = ships[focus_idx] if focus_idx >= 0 and focus_idx < ships.size() else selected_ship
	var idle_idx := int(state.get("idle_cycle_last", -1))
	_idle_cycle_last = ships[idle_idx] if idle_idx >= 0 and idle_idx < ships.size() else null
	var active := int(state.get("active_galaxy_id", 0))
	if gm.has_galaxy(active):
		gm.set_active_galaxy(active)
	# The fleet's global resource stores (version-2 saves; version-1 saves
	# carry none and start at 0).
	var stores: Dictionary = state.get("stores", {})
	store_minerals = int(stores.get("minerals", 0))
	store_radioactives = int(stores.get("radioactives", 0))
	store_food = int(stores.get("food", 0))
	store_science = int(stores.get("science", 0))
	# The researched technologies (additive: saves from before the tech tree
	# carry none and start with an empty list, which is correct — nothing could
	# have been researched yet).
	researched_techs.clear()
	for tech_id in state.get("researched_techs", []):
		researched_techs.append(StringName(str(tech_id)))
	_update_resource_bar()


## One saved loadout: type -> count, with String keys converted back to
## StringName (the Ship's documented key type). JSON parses every number as
## a float, so the counts are converted back to int (the Ship's stat() and
## has_warp_drive() only count int values).
func _load_components(raw: Variant) -> Dictionary:
	var components := {}
	if not raw is Dictionary:
		return components
	for type in raw:
		components[StringName(str(type))] = int(raw[type])
	return components


## One ship node: the generic hull scene with the hull id set on its Hull
## node, so ShipMesh builds the definition of that hull from the catalog
## (data/hulls.json). Unknown hull types fall back to the cruiser, as the
## old scene table did; the node is configured before it enters the tree,
## so its _ready paints the right hull.
func _make_ship_node(hull_type: StringName) -> Node2D:
	var id := hull_type if HullCatalog.has(hull_type) else &"cruiser"
	var node: Node2D = HULL_SCENE.instantiate()
	(node.get_node("Hull") as ShipMesh).hull_id = id
	return node


## Sets the selected ship the player is giving orders to (Fleet menu or the
## Next Ship button).
## A null selection keeps focus on the previous ship so the camera and
## fuel gauge do not jump to the first ship. Emits
## ship_selection_changed.
func select_ship(ship: Ship) -> void:
	if ship != null:
		focus_ship = ship
		# A warp animation mid-flight lands its ship (and its galaxy swap)
		# first, so the pending jump never fires after the selection has
		# moved on to another galaxy.
		_finish_pending_warp_anims()
		# The map follows the focus ship's galaxy; switching galaxies emits
		# active_galaxy_changed (before ship_selection_changed, so listeners
		# like the camera can snap to the new galaxy first).
		$GalaxyManager.set_active_galaxy(ship.galaxy_id)
	selected_ship = ship
	_refresh_ship_highlight()
	ship_selection_changed.emit()
	_refresh_order_display()
	_update_end_turn_button()


## Opens the fleet menu, listing every ship with its galaxy, position and
## order.
func _on_fleet_pressed() -> void:
	fleet_menu.refresh(ships, selected_ship, $GalaxyManager)


## The Tech button (bottom left, above Next Ship): opens the tech tree, listing
## every technology with its cost, the fleet's current holdings of the cost's
## resources and a Research button (disabled while researched or unaffordable).
func _on_tech_pressed() -> void:
	tech_tree_panel.refresh(self)


## Opens the components screen for the focus ship: one row per installed
## component type with its count and catalog stats. The ship info panel's
## Components button calls this.
func show_components_panel() -> void:
	if focus_ship != null:
		components_panel.refresh(focus_ship)


## The components screen shows the focus ship's loadout: rebuild it when the
## selection changes while it is open, so it never lists the previous ship's
## components. A galaxy switch closes it first (see _on_active_galaxy_changed).
func _refresh_components_panel_if_open() -> void:
	if components_panel.visible and focus_ship != null:
		components_panel.refresh(focus_ship)


## The Next Ship button: selects the next ship in the roster, wrapping
## around to the first ship after the last. A no-op with fewer than two
## ships.
func _on_next_ship_pressed() -> void:
	if ships.size() < 2:
		return
	var idx := ships.find(selected_ship)
	select_ship(ships[(idx + 1) % ships.size()])


## The Menu button (top right): opens the main menu.
func _on_menu_pressed() -> void:
	game_menu.open()


## The main menu's Settings button: trades the main menu for the settings
## menu (only one of the two is ever visible).
func _on_settings_pressed() -> void:
	game_menu.close()
	settings_menu.open()


## The settings menu closed (× or Esc): back to the main menu.
func _on_settings_menu_closed() -> void:
	game_menu.open()


## The main menu's Exit Game button: saves the current state and closes the
## game.
func _on_exit_game_pressed() -> void:
	save_game()
	get_tree().quit()


func _execute_turn() -> void:
	# Resolve every order, in ship-id order: each ship with a standing order
	# moves up to its speed tiles along its recomputed shortest path. The path
	# is recomputed per ship so a ship stalled behind a ship that just moved
	# proceeds next turn.
	var gm = $GalaxyManager
	for ship in ships:
		if ship.standing_order == null:
			continue
		var start_axial := HexCoords.tile_to_axial(ship.hex)
		var goal_axial := HexCoords.tile_to_axial(ship.standing_order)
		var path = Pathfinder.find_path(start_axial, goal_axial, func(a: Vector2i) -> bool: return _passable_for_ship(ship, a))
		if path != null and path.size() > 1:
			# The move resolves in the data layer first; the visual glide
			# catches up after, flying the node through every hex of the hop.
			var steps: int = mini(ship.speed(), path.size() - 1)
			var hop_axials: Array = path.slice(1, steps + 1)
			ship.hex = HexCoords.axial_to_tile(path[steps])
			_animate_hop(ship, hop_axials)
			# Every hex of the move is visited, and the ship also reveals
			# what it flies past: the sight discs swept along the whole path
			# (start hex included) become explored.
			var swept_tiles: Array = []
			for i in range(steps + 1):
				var tile: Vector2i = HexCoords.axial_to_tile(path[i])
				swept_tiles.append(tile)
				gm.mark_visited(tile, ship.galaxy_id)
			gm.mark_swept(swept_tiles, ship.sight_radius(), ship.galaxy_id)
			_spend_move_fuel(ship, steps)
			print("Moved to", ship.hex)
			if ship.hex == ship.standing_order:
				# Arrived: the order is done
				_clear_standing_order(ship)
		elif path != null:
			# Already at the destination (defensive: orders are validated at
			# order time, so this is not expected to happen)
			_clear_standing_order(ship)
		# path == null: the route is blocked right now (e.g. the goal hex is
		# occupied by another ship). The ship holds position and the order is
		# kept; the route is retried next turn.
	# Queued warps resolve after every standing order: the jump picks its
	# destination now, so hexes freed by earlier moves are fair game.
	_resolve_warps()
	# Harvesting: every harvester-fitted ship standing on a tile whose system
	# holds resources drains part of them at the end of the turn — fuel into
	# its tank, minerals, radioactives and food into the fleet's global stores.
	# It runs after the moves and warps, so the harvest happens at each ship's
	# final hex.
	_harvest()
	# Science labs harvest next, at the same final hexes: every lab-fitted ship
	# standing on a star system with science left drains SCIENCE_PER_TURN of it
	# into the fleet's global science store.
	_harvest_science()
	# Fleet sight is the union of every ship's radius; recompute once after
	# all moves.
	gm.update_fleet_sight(_fleet_centers())

	# The blue route follows the selected ship's hex, so it shrinks as the
	# ship moves along its order.
	_refresh_order_display()
	# The ship highlight tracks the selected ship's hex as it moves.
	_refresh_ship_highlight()

	# Reset for next turn
	turn_manager.reset_for_turn()
	_update_end_turn_button()

	# The turn's outcome is the save point: the game state is persisted at the
	# end of every turn (the menu's Exit Game button saves again before
	# closing).
	save_game()


func _on_end_turn_pressed() -> void:
	turn_manager.end_player_turn()


## The ship info panel's "Warp" button: queue the focus ship to warp at end
## of turn to a random galaxy (0..WARP_MAX_GALAXY_ID, generated on demand).
## Only effective for ships fitted with a warp drive. The request clears any
## standing order — the ship is committed to leaving, and a queued warp
## counts as an order: it blocks new travel orders (_try_issue_order), is
## skipped by the idle cycle (_next_idle_ship), and is cleared by Cancel
## Orders (cancel_focus_ship_order). Resolution happens in _resolve_warps()
## at the end of the turn.
func warp_focus_ship() -> void:
	if focus_ship == null or not focus_ship.has_warp_drive() or focus_ship.warping:
		return
	focus_ship.warping = true
	# A ship committed to leaving is not holding position.
	focus_ship.waiting = false
	_clear_standing_order(focus_ship)
	print("Warp queued: %s warps at end of turn" % focus_ship.name)


## The ship info panel's "Wait" button: order the focus ship to hold position.
## A waiting ship is not idle: it counts as an order, keeps its hex through
## the turn (it has no standing order to resolve) and the End Turn idle cycle
## skips it (_next_idle_ship). The request clears any standing order — the
## ship's order is now WAIT. A new travel order replaces the wait, and Cancel
## Orders cancels it (cancel_focus_ship_order); a queued warp replaces it too
## (warp_focus_ship). No-op while the ship is warping or already waiting.
func wait_focus_ship() -> void:
	if focus_ship == null or focus_ship.warping or focus_ship.waiting:
		return
	focus_ship.waiting = true
	_clear_standing_order(focus_ship)
	print("Waiting: %s holds position" % focus_ship.name)


## Resolve every queued warp, in ship-id order: the ship jumps to a random
## galaxy id (0..WARP_MAX_GALAXY_ID, generated on demand) and lands on a
## random valid tile there — not an asteroid field, not occupied by another
## ship in that galaxy. A ship with no valid landing tile stays put
## (practically impossible: a galaxy holds 1951 hexes and only a handful of
## ships). A queued warp is an order: the warp is resolved here and the ship
## is idle again afterwards.
##
## All data (rng picks, galaxy_id/hex, mark_visited) lands at once; only the
## visuals are staged. A ship that was in the active galaxy flashes out at its
## departure hex and fades back in at its destination (_animate_warp), with the
## galaxy swap deferred to the dark beat in between — the focus ship therefore
## arrives in the new galaxy. Ships in other galaxies are hidden anyway: their
## node just snaps to the new hex.
func _resolve_warps() -> void:
	var gm = $GalaxyManager
	for ship in ships:
		if not ship.warping:
			continue
		ship.warping = false
		var old_galaxy_id := ship.galaxy_id
		var galaxy_id := warp_rng.randi_range(0, WARP_MAX_GALAXY_ID)
		if not gm.ensure_galaxy(galaxy_id):
			continue
		var tiles := _warp_tiles_in(galaxy_id)
		if tiles.is_empty():
			continue
		var tile: Vector2i = HexCoords.axial_to_tile(tiles[warp_rng.randi_range(0, tiles.size() - 1)])
		ship.galaxy_id = galaxy_id
		ship.hex = tile
		gm.mark_visited(tile, galaxy_id)
		print("Warped to %s (%d, %d)" % [gm.galaxy_name(galaxy_id), tile.x, tile.y])
		if old_galaxy_id == gm.active_galaxy_id:
			_animate_warp(ship, galaxy_id, tile)
		else:
			_update_ship_position(ship)


## Every valid warp landing tile in `galaxy_id`: axial positions that are
## passable (not an asteroid field) and not occupied by another ship in that
## galaxy. Empty when the galaxy has none (see _resolve_warps()).
func _warp_tiles_in(galaxy_id: int) -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	var systems: Dictionary = $GalaxyManager.galaxies.get(galaxy_id, {}).get("systems", {})
	for axial: Vector2i in systems:
		if not $GalaxyManager.is_passable_axial(axial, galaxy_id):
			continue
		if _ship_occupying(axial, galaxy_id) != null:
			continue
		tiles.append(axial)
	return tiles


## The bottom-right button's handler. While an idle ship (standing_order ==
## null) other than the selected one remains unselected in the current cycle,
## the button reads "Next Idle Ship" and the press selects the next idle ship
## in roster order (the first idle ship on a fresh cycle) — one pass, no
## wrap-around, skipping the currently selected ship so a press never just
## re-selects it. Once every idle ship has been selected (or none are idle),
## the button reads "End Turn" and the press ends the turn and resets the
## cycle.
##
## The pass counts ships, not order state: issuing an order to a cycled ship
## just drops it from the idle set, and cancelling an order on an already
## cycled ship does not reopen the cycle. Manual selection (Fleet menu, the
## bottom-left Next Ship button) neither advances nor resets the cycle.
func _on_end_turn_button_pressed() -> void:
	var next := _next_idle_ship()
	if next != null:
		_idle_cycle_last = next
		select_ship(next)
		return
	_idle_cycle_last = null
	turn_manager.end_player_turn()


## The next idle ship the End Turn button should select: the first idle ship
## in roster order after _idle_cycle_last, or the first idle ship at all on a
## fresh cycle. The currently selected ship is skipped — a press never just
## re-selects the ship that is already selected. A queued warp or a WAIT
## counts as an order — a warping ship is committed to leaving and a waiting
## ship is holding position, so both are skipped. Null when the cycle has
## covered every idle ship (or none are idle) — the button then ends the turn.
func _next_idle_ship() -> Ship:
	var last_idx := -1
	if _idle_cycle_last != null:
		last_idx = ships.find(_idle_cycle_last)
	for i in range(last_idx + 1, ships.size()):
		if ships[i] == selected_ship:
			continue
		if ships[i].standing_order == null and not ships[i].warping and not ships[i].waiting:
			return ships[i]
	return null


## The End Turn button's label and background: "Next Idle Ship" while an
## unselected idle ship remains in the cycle (scene amber background), "End
## Turn" otherwise (green background). Refreshed whenever the idle set, the
## selection or the cycle changes.
func _update_end_turn_button() -> void:
	if end_turn_button == null:
		return
	var is_end_turn := _next_idle_ship() == null
	end_turn_button.text = "End Turn" if is_end_turn else "Next Idle Ship"
	if not _end_turn_style_ready:
		var scene_style: StyleBox = end_turn_button.get_theme_stylebox("normal")
		if scene_style is StyleBoxFlat:
			_end_turn_base_color = scene_style.bg_color
			var mine: StyleBoxFlat = scene_style.duplicate()
			end_turn_button.add_theme_stylebox_override("normal", mine)
			end_turn_button.add_theme_stylebox_override("hover", mine)
			end_turn_button.add_theme_stylebox_override("pressed", mine)
			_end_turn_style_ready = true
	if _end_turn_style_ready:
		var style: StyleBox = end_turn_button.get_theme_stylebox("normal")
		if style is StyleBoxFlat:
			style.bg_color = END_TURN_GREEN if is_end_turn else _end_turn_base_color


## The ship info panel's "Cancel Orders" button: clears the standing order
## of the ship the panel shows (the focus ship) and its destination
## highlight. A queued warp and a WAIT are orders too, so it also cancels the
## warp and the wait — the ship is idle again and the End Turn button flips
## back as needed. (The panel refreshes itself every frame, so the "Warping..."
## and "WAIT" lines clear automatically.)
func cancel_focus_ship_order() -> void:
	if focus_ship == null:
		return
	if focus_ship.warping:
		focus_ship.warping = false
		print("Warp cancelled: %s no longer warps at end of turn" % focus_ship.name)
		_update_end_turn_button()
	if focus_ship.waiting:
		focus_ship.waiting = false
		print("Wait cancelled: %s no longer holds position" % focus_ship.name)
		_update_end_turn_button()
	if focus_ship.standing_order != null:
		_clear_standing_order(focus_ship)


func _update_ship_position(ship: Ship) -> void:
	var node := _ship_node(ship)
	if node == null:
		return
	node.global_position = hex_map.center_of(ship.hex)


## Purely visual catch-up for a resolved move: glides the ship node through
## every hex of its hop (hop_axials: the axial steps, destination last),
## turning the hull along each leg, flaring the engine glow and re-aiming the
## particle trail per leg. The ship data has already moved on — this only
## moves the node. A new hop on the same ship kills the in-flight tween, so
## rapid End Turns retarget smoothly instead of queuing (the first leg starts
## from wherever the node currently is).
func _animate_hop(ship: Ship, hop_axials: Array) -> void:
	var node := _ship_node(ship)
	if node == null:
		return
	var hull := node.get_node_or_null("Hull") as ShipMesh
	var trail := node.get_node_or_null("Trail") as CPUParticles2D
	var old: Tween = _hop_tweens.get(node)
	if old != null:
		old.kill()
	if hop_axials.is_empty():
		return
	if node.visible:
		# The engines roar when an on-screen ship starts its hop; a ship
		# hopping in another galaxy is silent.
		$EngineSfx.play()
	var legs: int = hop_axials.size()
	var from: Vector2 = node.global_position
	var tween := create_tween()
	_hop_tweens[node] = tween
	for i in legs:
		var to: Vector2 = hex_map.center_of(HexCoords.axial_to_tile(hop_axials[i]))
		var dir := to - from
		# Motion profile: a single-tile hop keeps the ease-out glide. A
		# multi-tile hop eases into the first leg, flies straight through the
		# middle legs at cruise speed, and eases out into the final hex.
		# Timing matters: a quad ease-in leg from rest covers one hex in
		# HOP_DURATION and exits at twice its average speed, so a middle leg
		# covering one hex at that cruise speed gets half the duration —
		# equal durations would brake the ship ~50% at every intermediate
		# hex. The final leg eases out from that same cruise speed.
		var leg_duration := HOP_DURATION
		var trans := Tween.TransitionType.TRANS_QUAD
		var ease := Tween.EaseType.EASE_OUT
		if legs > 1:
			if i == 0:
				ease = Tween.EaseType.EASE_IN
			elif i < legs - 1:
				trans = Tween.TransitionType.TRANS_LINEAR
				leg_duration = HOP_DURATION / 2.0
		if dir != Vector2.ZERO:
			# Per-leg turn, flare and trail aim, fired when the leg starts.
			# Bound callables, not lambdas: a lambda would capture the loop
			# variable.
			if hull != null:
				tween.tween_callback(hull.turn_toward.bind(dir, leg_duration))
				tween.tween_callback(hull.play_thrust.bind(leg_duration))
			if trail != null:
				tween.tween_callback(_aim_trail.bind(trail, dir))
		tween.tween_property(node, "global_position", to, leg_duration)\
			.set_trans(trans).set_ease(ease)
		from = to
	tween.finished.connect(func() -> void:
		if trail != null and is_instance_valid(trail):
			trail.emitting = false
		_hop_tweens.erase(node))


## Points the engine trail backwards along a leg's direction and switches it
## on. Fired per leg via tween_callback when that leg starts.
func _aim_trail(trail: CPUParticles2D, dir: Vector2) -> void:
	if not is_instance_valid(trail):
		return
	# The root only translates (rotation lives on the Hull), so the
	# trail's local offset is already world-space-correct.
	var back := -dir.normalized()
	trail.position = back * TRAIL_BACK_OFFSET
	trail.direction = back
	trail.emitting = true


## Visual staging of a resolved warp for a ship that was in the active galaxy
## (and so is on screen): fade out inside a collapsing blue ring at the
## departure hex, a beat of darkness during which the galaxy swap lands
## (_land_warp_swap), then reposition at the destination hex and fade back in
## inside a second ring. The ship data has already moved on — this only moves
## the node. A warp resolving mid-animation on the same ship snaps the
## pending one first, so rapid End Turns land the previous jump before the
## next one starts.
func _animate_warp(ship: Ship, galaxy_id: int, tile: Vector2i) -> void:
	var node := _ship_node(ship)
	if node == null:
		return
	if _warp_anims.has(ship):
		_finish_warp_anim(ship)
	# The horn sounds as the ship fades out at the departure hex.
	$WarpStartSfx.play()
	var tween := create_tween()
	_warp_anims[ship] = {"tween": tween, "galaxy_id": galaxy_id, "tile": tile}
	node.modulate.a = 1.0
	_spawn_warp_ring(node.global_position)
	tween.tween_property(node, "modulate:a", 0.0, WARP_FADE_DURATION)
	# The arrival horn sounds WARP_HORN_DELAY into the dark beat, before the
	# ship fades back in, so it swells through the beat instead of trailing
	# the animation. The pause is split around the horn so the beat keeps its
	# total length and the swap/fade-in stay on schedule.
	tween.tween_interval(WARP_HORN_DELAY)
	tween.tween_callback(_play_warp_end_sfx)
	tween.tween_interval(WARP_PAUSE_DURATION - WARP_HORN_DELAY)
	tween.tween_callback(_land_warp_swap.bind(ship))
	tween.tween_property(node, "modulate:a", 1.0, WARP_FADE_DURATION)
	tween.finished.connect(_on_warp_anim_finished.bind(ship, tween))


## Sounds the arrival horn. Fired WARP_HORN_DELAY into the dark beat of the
## warp animation, before the ship fades back in at its destination (see
## _animate_warp).
func _play_warp_end_sfx() -> void:
	$WarpEndSfx.play()


## The dark beat of a warp animation: reposition the (invisible) node at the
## destination hex, flash the arrival ring, then swap the active galaxy — the
## map swap is hidden behind the beat. Repositioning before the swap makes
## the camera's galaxy-switch snap land on the destination directly instead
## of the old departure hex.
func _land_warp_swap(ship: Ship) -> void:
	var entry: Dictionary = _warp_anims.get(ship, {})
	if entry.is_empty():
		return
	var node := _ship_node(ship)
	if node != null:
		node.global_position = hex_map.center_of(entry["tile"])
		_spawn_warp_ring(node.global_position, true)
	$GalaxyManager.set_active_galaxy(entry["galaxy_id"])


## Snap an in-flight warp animation to its destination: the node lands on the
## destination hex at full opacity and the galaxy swap fires at once. Used
## when a new warp resolves mid-animation (rapid End Turns) and when the
## selection changes the active galaxy out from under a pending animation,
## so a stale swap never fires after the player has moved on.
func _finish_warp_anim(ship: Ship) -> void:
	var entry: Dictionary = _warp_anims.get(ship, {})
	if entry.is_empty():
		return
	_warp_anims.erase(ship)
	var tween: Tween = entry.get("tween")
	if tween != null and tween.is_valid():
		tween.kill()
	var node := _ship_node(ship)
	if node != null:
		node.global_position = hex_map.center_of(entry["tile"])
		node.modulate.a = 1.0
	$GalaxyManager.set_active_galaxy(entry["galaxy_id"])


## Snap every in-flight warp animation (see _finish_warp_anim). Called before
## select_ship changes the active galaxy, so a pending warp swap never fires
## after the player has chosen a different galaxy.
func _finish_pending_warp_anims() -> void:
	for ship in _warp_anims.keys():
		_finish_warp_anim(ship)


## A warp animation ran to its end: drop it from _warp_anims (only if it is
## still the pending one — a newer animation may have replaced it) and make
## sure the node is fully visible again. The arrival horn already sounded at
## the dark beat (see _animate_warp / _play_warp_end_sfx).
func _on_warp_anim_finished(ship: Ship, tween: Tween) -> void:
	if _warp_anims.get(ship, {}).get("tween") == tween:
		_warp_anims.erase(ship)
	var node := _ship_node(ship)
	if node != null:
		node.modulate.a = 1.0


## One warp flash ring at `at`, freed when its tween finishes. The departure
## ring collapses: its radius shrinks from the tile's edges down to zero
## while its alpha falls. The arrival ring (expanding) reverses that: it
## expands from zero out to the tile's edges, also fading as it goes so it
## vanishes just as it reaches full size. Purely visual, self-contained
## (src/warp_ring.gd does the drawing); spawned at the departure and arrival
## hexes of a warp (see _animate_warp and _land_warp_swap).
func _spawn_warp_ring(at: Vector2, expanding := false) -> void:
	var from_radius := 0.0 if expanding else WARP_RING_TILE_RADIUS
	var to_radius := WARP_RING_TILE_RADIUS if expanding else 0.0
	var ring := WarpRing.new()
	ring.name = "WarpRing"
	ring.global_position = at
	ring.radius = from_radius
	add_child(ring)
	var tween := ring.create_tween()
	tween.set_parallel(true)
	tween.tween_property(ring, "radius", to_radius, WARP_RING_DURATION)
	tween.tween_property(ring, "alpha", 0.0, WARP_RING_DURATION)
	tween.finished.connect(ring.queue_free)


## The engine trail: a CPUParticles2D child of the ship root, added as the
## first child so it draws behind the shadow and hull. Global coordinates
## (local_coords = false) so particles stay where they were emitted instead
## of riding along with the ship; it only emits while the ship hops.
func _make_trail() -> CPUParticles2D:
	var trail := CPUParticles2D.new()
	trail.name = "Trail"
	trail.texture = _make_trail_texture()
	trail.local_coords = false
	trail.amount = 24
	trail.lifetime = 0.35
	trail.light_mask = 0
	# 4.7's CPUParticles2D sets emitter parameters directly — there is no
	# process material on 2D particles anymore. direction is a Vector2 in
	# the node's space (the ship root never rotates, so that is world
	# space); color_ramp is a plain Gradient sampled over each particle's
	# lifetime. Emission starts off; _animate_hop switches it on per hop.
	trail.direction = Vector2.UP
	trail.spread = 12.0
	trail.gravity = Vector2.ZERO
	trail.initial_velocity_min = 60.0
	trail.initial_velocity_max = 120.0
	# 1/3 scale: the particles were hex-sized blobs (64-128px) that read as
	# one big glow; at a third of that the trail is a thin streak.
	trail.scale_amount_min = 2.0 / 3.0
	trail.scale_amount_max = 4.0 / 3.0
	trail.emitting = false
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 0.85, 0.4, 0.9),  # gold at the nozzle
		Color(1.0, 0.5, 0.15, 0.55),  # orange as it cools
		Color(1.0, 0.3, 0.05, 0.0),  # gone
	])
	trail.color_ramp = grad
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	trail.material = m
	return trail


## A soft round particle: white with a squared falloff, tinted by the
## trail's color ramp.
func _make_trail_texture() -> ImageTexture:
	const SIZE := 32
	var img := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var c := (SIZE - 1) * 0.5
	for y in SIZE:
		for x in SIZE:
			var d := Vector2(x - c, y - c).length() / (SIZE * 0.5)
			var a := clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * a))
	return ImageTexture.create_from_image(img)


## Each tile a ship moves burns its engines' FUEL_PER_TILE (cruiser_engine 10,
## scout_engine 1); the tank never drops below 0. A ship with no engines burns
## no fuel. Placing the fleet at its starts is free.
func _spend_move_fuel(ship: Ship, tiles: int) -> void:
	ship.fuel = maxi(0, ship.fuel - ship.fuel_per_tile() * tiles)


## The resource types a harvester collects, in a fixed order: fuel into the
## ship's tank, the rest into the fleet's global stores. Science is not here —
## it is lab-only (science_lab, world._harvest_science).
const HARVEST_TYPES := ["fuel", "minerals", "radioactives", "food"]


## Harvesting, at the end of every turn (after the moves and warps have
## resolved, so a ship harvests at its final hex): every ship fitted with a
## harvester standing on a tile whose system holds resources collects up to
## its HARVEST_PER_TURN sum (harvester 10) of each resource type present —
## fuel into its tank (clamped by the tank's free space), minerals,
## radioactives and food into the fleet's global stores (uncapped). The
## system loses exactly what was collected — the deposits are finite stocks:
## a partial deposit yields a partial fill, a full tank collects no more
## fuel, and a depleted deposit (0) yields nothing more. The system info
## panel shows the deposits' remaining amounts, refreshed here when it
## displays the harvested system. The harvest is deterministic, like the rest
## of the resource chain.
func _harvest() -> void:
	var gm = $GalaxyManager
	for ship in ships:
		var rate: int = ship.harvest_per_turn()
		if rate <= 0:
			continue
		var system = gm.get_system_at(ship.hex, ship.galaxy_id)
		if system == null:
			continue
		var harvested := false
		for type in HARVEST_TYPES:
			var deposit: Dictionary = _resource_deposit(system, type)
			if deposit.is_empty():
				continue
			var available: int = int(deposit.get("amount", 0))
			if available <= 0:
				continue
			# The take is capped by the deposit; fuel is capped further by
			# the tank's free space, the global stores are uncapped.
			var taken: int = mini(rate, available)
			if type == "fuel":
				taken = mini(taken, ship.fuel_capacity() - ship.fuel)
			if taken <= 0:
				continue
			deposit["amount"] = available - taken
			if type == "fuel":
				ship.fuel += taken
			else:
				_add_to_store(type, taken)
			harvested = true
			print("%s harvested %d %s at %s" % [ship.name, taken, type, ship.hex])
		if harvested:
			# The panel holds the system by reference; refresh it when it
			# shows this one, so its resources line reads the new amounts.
			$hud_CanvasLayer/SystemInfoPanel.refresh_if_showing(system)
	_update_resource_bar()


## Science harvesting, at the end of every turn (after the moves, warps and
## the harvester pass, so a ship harvests at its final hex): every ship
## fitted with a science lab standing on a star system with science left
## collects up to its SCIENCE_PER_TURN sum (science_lab 5) of the system's
## science deposit into the fleet's global science store (uncapped). Science
## is lab-only — the harvester's HARVEST_TYPES never includes it. The system
## loses exactly what was collected: a partial deposit (1-4 points) yields a
## partial take, and a system with 0 science — or no science deposit at all,
## like a nebula — yields nothing, so the lab stays silent there. The system
## info panel shows the deposit's remaining amount, refreshed here when it
## displays the harvested system. Deterministic, like the rest of the
## resource chain.
func _harvest_science() -> void:
	var gm = $GalaxyManager
	for ship in ships:
		var rate: int = ship.science_per_turn()
		if rate <= 0:
			continue
		var system = gm.get_system_at(ship.hex, ship.galaxy_id)
		if system == null:
			continue
		var deposit: Dictionary = _resource_deposit(system, "science")
		if deposit.is_empty():
			continue
		var available: int = int(deposit.get("amount", 0))
		if available <= 0:
			continue
		var taken: int = mini(rate, available)
		deposit["amount"] = available - taken
		_add_to_store("science", taken)
		print("%s harvested %d science at %s" % [ship.name, taken, ship.hex])
		# The panel holds the system by reference; refresh it when it shows
		# this one, so its resources line reads the new amount.
		$hud_CanvasLayer/SystemInfoPanel.refresh_if_showing(system)
	_update_resource_bar()


## Adds a harvested amount to the fleet's global store for one resource type.
func _add_to_store(type: String, amount: int) -> void:
	match type:
		"minerals":
			store_minerals += amount
		"radioactives":
			store_radioactives += amount
		"food":
			store_food += amount
		"science":
			store_science += amount


## Pushes the fleet's global stores into the top status bar.
func _update_resource_bar() -> void:
	resource_bar.set_stores(store_minerals, store_radioactives, store_food, store_science)


## Researches a technology (the tech tree's Research button): checks the tech's
## cost against the fleet's global stores, and — only if the fleet can pay —
## deducts the cost, marks the tech researched (one-time: researching it again
## is a no-op) and adds its granted component to Ship 1 (id 0), the fleet's
## flagship. Returns false and changes nothing if the tech is unknown, already
## researched, or unaffordable. On success it refreshes the status bar, refreshes
## the tech tree panel if it is open (so the row reads Researched and the
## holdings drop) and saves the game so the purchase persists immediately.
func research_tech(tech_id: StringName) -> bool:
	if researched_techs.has(tech_id):
		return false
	var techs: Dictionary = TechTree.techs()
	if not techs.has(tech_id):
		push_error("Unknown technology '%s' — nothing researched" % tech_id)
		return false
	var tech: Dictionary = techs[tech_id]
	var cost: Dictionary = tech.get("cost", {})
	if not _can_afford(cost):
		print("Cannot research %s: not enough resources" % tech.get("name", tech_id))
		return false
	_pay_cost(cost)
	researched_techs.append(tech_id)
	# Grant the component to Ship 1. The fleet loader stores StringName keys, so
	# the grant uses one too (Ship.has_warp_drive() and stat() read either).
	if not ships.is_empty():
		var flagship: Ship = ships[0]
		var grant: StringName = tech.get("grants_component", &"")
		if grant != &"":
			flagship.components[grant] = int(flagship.components.get(grant, 0)) + 1
	_update_resource_bar()
	# Refresh an open tech tree so the row and the holdings read the new state.
	# Deferred: the research is usually triggered by the tree's own Research
	# button, and refreshing synchronously would free that button inside its own
	# pressed signal.
	var panel := get_node_or_null("hud_CanvasLayer/TechTreePanel")
	if panel != null and panel.visible and panel.has_method("refresh"):
		panel.call_deferred("refresh", self)
	save_game()
	print("Researched %s" % tech.get("name", tech_id))
	return true


## Whether the fleet's stores cover every resource in a cost map. A resource
## with no store reads as 0 held, so a typo in a tech's cost is simply
## unaffordable rather than free.
func _can_afford(cost: Dictionary) -> bool:
	for resource in cost:
		if _store_amount(String(resource)) < int(cost[resource]):
			return false
	return true


## Deducts a cost map from the fleet's global stores (assumes _can_afford
## passed). An unknown resource type is warned about and not deducted.
func _pay_cost(cost: Dictionary) -> void:
	for resource in cost:
		var amount: int = int(cost[resource])
		match String(resource):
			"minerals":
				store_minerals -= amount
			"radioactives":
				store_radioactives -= amount
			"food":
				store_food -= amount
			"science":
				store_science -= amount
			_:
				push_warning("Research cost references unknown resource '%s' — not deducted" % resource)


## The fleet's current store of one resource type; 0 for a type with no store.
func _store_amount(type: String) -> int:
	match type:
		"minerals":
			return store_minerals
		"radioactives":
			return store_radioactives
		"food":
			return store_food
		"science":
			return store_science
	return 0


## The system's deposit of one resource type, returned by reference, or an
## empty Dictionary when the system carries no such resource.
func _resource_deposit(system: Dictionary, type: String) -> Dictionary:
	for res in system.get("resources", []):
		if res is Dictionary and res.get("type", "") == type:
			return res
	return {}


func _hex_exists(hex_coord: Vector2i, galaxy_id: int) -> bool:
	return $GalaxyManager.get_system_at(hex_coord, galaxy_id) != null


## A hex is walkable for `ship` if the ship's galaxy allows it and no *other*
## ship in the same galaxy is on it. The ship's own hex stays passable so an
## order to itself remains a harmless no-op, exactly as with the single ship.
func _passable_for_ship(ship: Ship, axial: Vector2i) -> bool:
	if not $GalaxyManager.is_passable_axial(axial, ship.galaxy_id):
		return false
	for s in ships:
		if s != ship and s.galaxy_id == ship.galaxy_id and HexCoords.tile_to_axial(s.hex) == axial:
			return false
	return true


## The ship standing on an axial hex in the given galaxy, or null if none.
func _ship_occupying(axial: Vector2i, galaxy_id: int) -> Ship:
	for s in ships:
		if s.galaxy_id == galaxy_id and HexCoords.tile_to_axial(s.hex) == axial:
			return s
	return null


## The node the camera follows: the focus ship (the last ship selected),
## or the first ship before any selection.
func get_focus_ship_node() -> Node2D:
	if ships.is_empty() or ship_nodes.is_empty():
		return null
	var idx := ships.find(focus_ship)
	return ship_nodes[idx if idx >= 0 else 0]


## One galaxy on screen at a time: a ship node is drawn only while its ship's
## galaxy is the active one. Called at startup and whenever the active galaxy
## changes. Hop tweens of hidden ships keep running (they are visual only);
## the node is simply not drawn.
func _update_ship_nodes_visibility() -> void:
	var active: int = $GalaxyManager.active_galaxy_id
	for i in ships.size():
		ship_nodes[i].visible = ships[i].galaxy_id == active


## Every ship's hex, in id order: the centers of the fleet's union sight.
## Each center carries the ship's own galaxy id and its sensor-derived sight
## radius, so each galaxy's fog is the union of the sight of the ships in it.
func _fleet_centers() -> Array:
	var centers: Array = []
	for s in ships:
		centers.append({"galaxy_id": s.galaxy_id, "tile": s.hex, "radius": s.sight_radius()})
	return centers


func _ship_node(ship: Ship) -> Node2D:
	var idx := ships.find(ship)
	if idx < 0:
		return null
	return ship_nodes[idx]


## Only systems in the fleet's sight can be selected; remembered (seen) and
## unseen hexes ignore clicks. A click pops the context menu anchored to the
## clicked tile's centre, shifted 40 px to the right, with an order for the
## selected ship (the info panel still auto-opens for systems in sight).
func _on_tile_clicked(pos: Vector2i, _screen_pos: Vector2 = Vector2.ZERO) -> void:
	if selected_ship != null:
		# The tile's centre in the same screen space open_at positions the
		# panel in: the forward direction of the transform hex_map uses to
		# pick a tile from an event position.
		var tile_screen: Vector2 = hex_map.get_canvas_transform() * hex_map.center_of(pos)
		context_menu.open_at(tile_screen + Vector2(40.0, 0.0), [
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
		_refresh_order_display()


## The context menu's backdrop was tapped: if the tap lands on a galaxy hex
## the menu reopens there (moving the menu to the new tile in one tap);
## over empty space it simply stays closed.
func _on_context_menu_background_clicked(pos: Vector2) -> void:
	# While the menu is open its full-screen backdrop covers the HUD corner
	# buttons, so a tap on them never reaches the button itself. Those taps
	# must not fall through to the tiles behind the buttons either: a tap on
	# the Fleet button opens the fleet menu, a tap on Next Ship cycles the
	# selection, a tap on the Tech button opens the tech tree, a tap on the Menu
	# button opens the main menu, and a tap on End Turn is ignored.
	if fleet_button.get_global_rect().has_point(pos):
		_on_fleet_pressed()
		return
	if next_ship_button.get_global_rect().has_point(pos):
		_on_next_ship_pressed()
		return
	if tech_button.get_global_rect().has_point(pos):
		_on_tech_pressed()
		return
	if menu_button.get_global_rect().has_point(pos):
		_on_menu_pressed()
		return
	if end_turn_button.get_global_rect().has_point(pos):
		return
	var canvas_pos: Vector2 = hex_map.get_canvas_transform().affine_inverse() * pos
	var tile := hex_map.tile_at_point(canvas_pos)
	if $GalaxyManager.get_system_at(tile) == null:
		return
	_on_tile_clicked(tile, pos)


## The info panel only shows systems in sight: close it when its system
## drops out of view, or when the active galaxy switches away from it.
func _on_sight_changed() -> void:
	var info_panel = $hud_CanvasLayer/SystemInfoPanel
	if info_panel.visible and not info_panel.system.is_empty():
		var sys = info_panel.system
		if sys.galaxy_id != $GalaxyManager.active_galaxy_id or \
				$GalaxyManager.fog_at_axial(sys.position, sys.galaxy_id) != $GalaxyManager.Fog.VISIBLE:
			info_panel.close()


## The active galaxy changed (the focus ship moved to another galaxy): close
## the panels that could only show the old galaxy's content, show only the
## new galaxy's ship nodes and refresh the order highlight for the new focus
## ship.
func _on_active_galaxy_changed(_galaxy_id: int) -> void:
	var info_panel = $hud_CanvasLayer/SystemInfoPanel
	if info_panel.visible:
		info_panel.close()
	if components_panel.visible:
		components_panel.close()
	context_menu.close()
	_update_ship_nodes_visibility()
	_refresh_order_display()


## Validates a standing-order destination for `ship` and, if valid, sets
## the order and refreshes the HUD (yellow highlight, when this is the
## selected ship). A destination is valid if the ship's galaxy has it, it is
## passable (not an asteroid field), is not occupied by another ship in the
## same galaxy, and is reachable for the ship. Returns false (printing the
## reason) otherwise.
## Shared by the tile context menu.
func _try_issue_order(ship: Ship, pos: Vector2i) -> bool:
	var gm = $GalaxyManager
	if ship.warping:
		print("Cannot order travel — the ship is warping at end of turn")
		return false
	if ship.galaxy_id != gm.active_galaxy_id:
		print("Cannot order travel — the clicked map belongs to another galaxy")
		return false

	if not _hex_exists(pos, ship.galaxy_id):
		print("Cannot order travel to empty space")
		return false

	var goal_axial := HexCoords.tile_to_axial(pos)
	if not gm.is_passable_axial(goal_axial, ship.galaxy_id):
		print("Cannot travel there — asteroid fields are impassable")
		return false

	if _ship_occupying(goal_axial, ship.galaxy_id) != null:
		print("Cannot travel there — another ship is on that hex")
		return false

	var path = Pathfinder.find_path(HexCoords.tile_to_axial(ship.hex), goal_axial, func(a: Vector2i) -> bool: return _passable_for_ship(ship, a))
	if path == null:
		print("No route to", pos)
		return false

	# Valid destination — set the standing order. A new order replaces a WAIT:
	# the ship is travelling again, not holding position.
	ship.standing_order = pos
	ship.waiting = false
	if ship == selected_ship:
		_highlight_order(ship)
	print("Order: move to tile(%d, %d), %d hexes away" % [pos.x, pos.y, path.size() - 1])
	_update_end_turn_button()
	return true


## Clear the active standing order of `ship` (cancelled or arrived). The
## destination highlight tracks the selected ship, so it is refreshed only
## when `ship` is the one selected.
func _clear_standing_order(ship: Ship) -> void:
	ship.standing_order = null
	if ship == selected_ship:
		_refresh_order_display()
	_update_end_turn_button()


## The highlight marks the selected ship's current hex (a green fill; star
## system hexes keep their always-on dark purple outline instead). Refreshed
## whenever the selection changes or a turn resolves (the ship may have
## moved); cleared when nothing is selected.
func _refresh_ship_highlight() -> void:
	hex_map.set_ship_tile(selected_ship.hex if selected_ship != null else null)


## The blue route and the yellow destination show the selected ship's order;
## they clear when there is no selection or no order.
func _refresh_order_display() -> void:
	if selected_ship == null or selected_ship.standing_order == null:
		_clear_highlight()
		return
	_highlight_order(selected_ship)


## Show the selected ship's ordered route: the yellow destination hex plus a
## blue highlight over every tile the ship will travel through, starting at
## its own hex and stopping before the destination. The route is recomputed
## from the ship's current hex, so it shortens as the ship moves; when no
## route is currently possible the blue path clears but the yellow
## destination stays. See _clear_highlight().
func _highlight_order(ship: Ship) -> void:
	hex_map.set_order_target(ship.standing_order)
	hex_map.set_order_path(_route_tiles_for(ship))


## The tiles from `ship`'s hex to its standing-order destination, inclusive
## of the ship's own hex and exclusive of the destination (the yellow
## highlight already marks that hex). Empty when the ship has no order or no
## route is currently possible (e.g. a blocked corridor).
func _route_tiles_for(ship: Ship) -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	if ship.standing_order == null:
		return tiles
	var path = Pathfinder.find_path(HexCoords.tile_to_axial(ship.hex), HexCoords.tile_to_axial(ship.standing_order), func(a: Vector2i) -> bool: return _passable_for_ship(ship, a))
	if path == null or path.size() < 2:
		return tiles
	for i in range(path.size() - 1):
		tiles.append(HexCoords.axial_to_tile(path[i]))
	return tiles


## Clear the destination highlight and the blue route (leaves the order
## itself alone).
func _clear_highlight() -> void:
	hex_map.set_order_target(null)
	hex_map.set_order_path(null)
