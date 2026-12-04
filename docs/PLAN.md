---

# Plan: Multi-Ship "Fleet" control for ISU-6

## Goal
The player commands a fleet of ships (2 at start, data structures support N): a **Fleet** button opens a menu listing every ship (name, tile location, current order); selecting a ship targets it for orders; each ship has its own fuel tank (200); fog of war is the **union** of all ships' radius-3 sight; no two ships may share a tile, and a ship-occupied tile is impassable to pathfinding.

## Verified facts (no re-exploration needed)
- Baseline: **44/44 tests pass** (`.\tools\run_tests.ps1`), clean tree at `07524a4`.
- Coordinate math: `axial_to_tile(q,r) = (q, r + (q-(q&1))/2)`, inverse in `scripts/hex_coords.gd`.
  - Ship 1 start: tile **(10, 5)** = axial (10, 0) (the existing start).
  - Ship 2 start: tile **(12, 1)** = axial (12, −5) — star system "Alpha IV" in seed 42, 5 hexes from ship 1; **probe-verified passable in both seeds 42 and 43** (the only seeds that ever load the full world scene).
  - Both radius-3 discs are fully inside the radius-15 galaxy; union at start = **66** hexes visible (overlap 8) — probe-verified.
- Fuel determinism: one `RandomNumberGenerator` (`fuel_rng`, seed `hash("fuel:<galaxy_seed>")`), two rolls per jump in `_spend_jump_fuel`. Ships must never roll while idle and spawn/names must not consume RNG, or the fuel tests' exact values shift. Only ship 1 ever moves in existing tests → dice stream and all fuel test values stay unchanged.
- Tests reach into World internals: `world.current_hex`, `world.fuel`, `world.standing_order`, `world.move_button`, `world.order_label`, `world.awaiting_order_target`, `world._on_move_pressed()`, `world._on_tile_clicked(pos)`, `world._on_end_turn_pressed()`. The proxy-property design below exists to keep them working.
- `_test_world_click_opens_panel` calls `gm.update_sight(star_tile)` with a single tile — single-center `update_sight` must survive.
- `hex_map_layer.gd` emits `tile_clicked` on left click; the `Player` node is referenced only by `src/world.gd`, `src/camera_2d.gd`, and `src/world.tscn`. `src/fuel_bar.gd` reads `get_node("/root/World").fuel` every frame.
- `world.tscn` button row: EndTurnButton (20,−80)–(220,−20), MoveButton (230,−80)–(350,−20), all anchored bottom-left (`anchor_top=1.0, anchor_bottom=1.0`); FuelBar ProgressBar (120,120)–(360,220), `max_value=200`; `SystemInfoPanel` instance under `hud_CanvasLayer` (ext_resource **without** uid — follow that pattern for the new menu scene).
- CI runs the same suite headless on Godot 4.7.2 Linux; keep everything headless-safe (tests call methods directly, no real mouse needed). No CI change needed.

## Design

### Data model — new `scripts/ship.gd`
`class_name Ship extends RefCounted` — pure data, no scene, no RNG:
```gdscript
class_name Ship
extends RefCounted

var id: int
var name: String
## The ship's hex, in tile coordinates (the space the map layer and
## standing orders already use).
var hex: Vector2i
var fuel: int
## Standing order: the tile hex this ship is travelling to, or null.
var standing_order: Variant = null

func _init(p_id: int, p_name: String, p_hex: Vector2i, p_fuel: int = 200) -> void:
	id = p_id
	name = p_name
	hex = p_hex
	fuel = p_fuel
```

### World (`src/world.gd`) — the core refactor
- Remove `@onready var player: Node2D = $Player` and `_update_player_position()`; add:
  - `var ships: Array[Ship]` — filled in `_ready` from a fixed const roster (no RNG): ship 0 "Ship 1" at tile (10,5), ship 1 "Ship 2" at tile (12,1). Names are constants; never random.
  - `var selected_ship: Ship = null`
  - `var ship_nodes: Array[Node2D]` — one node per ship, instantiated in `_ready` from `preload("res://src/player.tscn")`, named `Ship0`/`Ship1`, added under World, positioned at the ship's hex. `player.tscn` itself is unchanged (it's the ship sprite scene).
  - `signal ship_selection_changed` — emitted by `select_ship()`; consumed by the camera and HUD.
- **Proxy properties** (keep every existing test/legacy access working):
  ```gdscript
  func _proxy_ship() -> Ship:
      return selected_ship if selected_ship != null else ships[0]

  var current_hex:
      get: return _proxy_ship().hex
      set(value): _proxy_ship().hex = value
  var fuel:
      get: return _proxy_ship().fuel
      set(value): _proxy_ship().fuel = value
  var standing_order:
      get: return _proxy_ship().standing_order
      set(value): _proxy_ship().standing_order = value
  ```
  Fallback is `ships[0]` so reads before any selection behave exactly like today.
- **Selection:** `func select_ship(ship: Ship) -> void:` (null allowed) — sets `selected_ship`, emits `ship_selection_changed`, then calls `_refresh_move_button()` and `_refresh_order_display()`. Selection happens in the game only from the Fleet menu; clicking a system (info panel) calls `select_ship(null)`.
- **Turn resolution** — replace `_execute_turn()`'s single-ship block with a sequential loop in ship-id order; the path is recomputed per ship so a ship stalled behind a ship that just moved proceeds next turn:
  ```gdscript
  func _execute_turn() -> void:
      var gm = $GalaxyManager
      for ship in ships:
          if ship.standing_order == null:
              continue
          var start_axial := HexCoords.tile_to_axial(ship.hex)
          var goal_axial := HexCoords.tile_to_axial(ship.standing_order)
          var path = Pathfinder.find_path(start_axial, goal_axial,
              func(a: Vector2i) -> bool: return _passable_for_ship(ship, a))
          if path != null and path.size() > 1:
              ship.hex = HexCoords.axial_to_tile(path[1])
              _update_ship_position(ship)
              _spend_jump_fuel(ship)      # two rolls from the shared fuel_rng, in id order
              gm.mark_visited(ship.hex)
              if ship.hex == ship.standing_order:
                  _clear_standing_order(ship)
              elif ship == selected_ship:
                  _update_order_label()
          elif path != null:
              # already at the destination (defensive, as today)
              _clear_standing_order(ship)
      # Fleet sight is the union of every ship's radius; recompute once after all moves.
      var centers: Array = []
      for s in ships:
          centers.append(s.hex)
      gm.update_fleet_sight(centers)
      turn_manager.reset_for_turn()
  ```
  `_spend_jump_fuel(ship)` subtracts from `ship.fuel` (same two-dice-minus-one roll as today).
- **Fleet passability** (world-level wrapper; `map_applier` and `pathfinding.gd` stay untouched):
  ```gdscript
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
  ```
  `find_path` never checks the start hex, so a ship never needs to "leave through" its own blocked spot. If a ship's goal gets occupied by another ship mid-travel, `find_path` returns null that turn: the ship holds position and the order is kept — the invariant (one ship per tile) is preserved.
- **Order-time validation** — `_select_order_target(pos)` gains one check between passability and reachability (and uses the per-ship wrapper for the reachability path):
  ```gdscript
  if _ship_occupying(goal_axial) != null:
      print("Cannot travel there — another ship is on that hex")
      _exit_order_selection()
      return
  ```
  with `func _ship_occupying(axial: Vector2i) -> Ship:` returning the ship on that hex or null.
- **Orders are per selected ship.** The state machine (`_on_move_pressed`, `awaiting_order_target`, highlight, label) is unchanged in shape — it now reads/writes the selected ship via the proxies. Add at the top of `_on_move_pressed`:
  ```gdscript
  if selected_ship == null:
      print("Select a ship in the Fleet menu first")
      return
  ```
  and `_refresh_move_button()` also sets `move_button.disabled = selected_ship == null` (button starts disabled; re-enabled on selection).
- **Order label + yellow highlight track the selected ship** (single shader param `has_move_target`/`move_target_world_pos`). Add:
  ```gdscript
  ## The label and the yellow destination highlight show the selected ship's
  ## order; both clear when there is no selection or no order.
  func _refresh_order_display() -> void:
      if selected_ship == null or selected_ship.standing_order == null:
          _clear_highlight()
          order_label.text = ""
          return
      _highlight_order(selected_ship.standing_order)
      _update_order_label()
  ```
  `_clear_standing_order(ship)` (now takes the ship) refreshes the display only when that ship is the selected one.
- **Click handling** — in `_on_tile_clicked(pos)`, in the non-order-selection branch, after a system is found and `system_selected` is emitted, call `select_ship(null)` (selecting a system deselects the current ship).
- **Initial state** in `_ready`: build roster, spawn nodes, then
  ```gdscript
  for s in ships:
      $GalaxyManager.mark_visited(s.hex)
  gm.update_fleet_sight(centers)
  ```
  (two distinct hexes → both marked; `mark_visited` is idempotent per hex).
- **Camera hook:**
  ```gdscript
  ## The node the camera follows: the selected ship, or the first ship when
  ## nothing is selected.
  func get_focus_ship_node() -> Node2D:
      if ships.is_empty() or ship_nodes.is_empty():
          return null
      var idx := ships.find(selected_ship)
      return ship_nodes[idx if idx >= 0 else 0]
  ```

### Map applier (`src/logic/map_applier.gd`) — union sight
Add `update_fleet_sight(center_tiles: Array)` — same shape as `update_sight` but the visible set is the union of radius-3 discs around every center, `sight_changed` emitted once:
```gdscript
## Recomputes what the fleet can see: hexes within SIGHT_RADIUS of any of the
## given map cells. Emits sight_changed once.
func update_fleet_sight(center_tiles: Array) -> void:
    var systems: Dictionary = galaxy_data["systems"]
    var changed := _visible_axials.keys()
    _visible_axials = {}
    for tile in center_tiles:
        for axial in HexCoords.cells_around(HexCoords.tile_to_axial(tile), SIGHT_RADIUS):
            if systems.has(axial):
                _visible_axials[axial] = true
                systems[axial].explored = true
                changed.append(axial)
    for axial in changed:
        _write_cell_state(axial)
    cell_state_texture.update(cell_state_image)
    sight_changed.emit()
```
Keep `update_sight(center_tile)` as a one-line wrapper: `update_fleet_sight([center_tile])` (a test calls it directly). `is_in_sight`, `fog_at_axial`, `is_passable_axial`, `mark_visited` are unchanged.

### Fleet menu — new `src/ui/fleet_menu.gd` + `src/ui/fleet_menu.tscn`
Follows the `system_info_panel` pattern (PanelContainer, hidden in `_ready`, close button + Esc via `_unhandled_input`/`ui_cancel` + `get_viewport().set_input_as_handled()`, `unique_name_in_owner` nodes).
- **Scene:** root `Control` full-rect (`anchor_* = 1.0/0.0`, `mouse_filter = MOUSE_FILTER_STOP` — blocks map clicks while open), initially hidden, containing a centered `PanelContainer` with: a header row (title label "Fleet" + `CloseButton` "×"), a `VBoxContainer` named **Rows** (unique name), rows built in code.
- **Script API:**
  ```gdscript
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

  ## Rebuilds one row per ship: name, tile position, current order, Select button.
  func refresh(ships: Array, selected: Ship) -> void:
      for child in rows.get_children():
          child.queue_free()
      for ship in ships:
          var row := HBoxContainer.new()
          var info := Label.new()
          var order_text := "—"
          if ship.standing_order != null:
              order_text = "to (%d, %d)" % [ship.standing_order.x, ship.standing_order.y]
          info.text = "%s  (%d, %d)  %s" % [ship.name, ship.hex.x, ship.hex.y, order_text]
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
  ```

### HUD wiring in `world.gd` / `src/world.tscn`
- `world.tscn`:
  - **Delete the `Player` node** (and its ext_resource if unused elsewhere — `player.tscn` is still referenced by the new preload in `world.gd`).
  - Add `FleetButton` (Button, `text = "Fleet"`) under `hud_CanvasLayer`: same anchoring as the row (`anchors_preset = 2`, `anchor_top/bottom = 1.0`, `grow_vertical = 0`), offsets (360,−80)–(480,−20).
  - Add `FleetMenu` under `hud_CanvasLayer` as an instanced `res://src/ui/fleet_menu.tscn` (ext_resource without uid, like `SystemInfoPanel`).
  - `world.gd` adds `@onready var fleet_button` / `@onready var fleet_menu`, wires `fleet_button.pressed → _on_fleet_pressed`, `fleet_menu.ship_selected → select_ship`, and in `_ready`: `fleet_menu.refresh(ships, selected_ship)` is not needed (menu is hidden), but `_on_fleet_pressed()` refreshes on open:
    ```gdscript
    func _on_fleet_pressed() -> void:
        fleet_menu.refresh(ships, selected_ship)
    ```
- **Fuel gauge (`src/fuel_bar.gd`):** shows the selected ship's tank; hidden when none:
  ```gdscript
  extends ProgressBar

  func _process(_delta):
      var world = get_node("/root/World")
      if world.selected_ship != null:
          visible = true
          max_value = 200.0
          value = world.selected_ship.fuel
      else:
          visible = false
  ```
  (The `world.fuel` proxy still exists, so nothing else reading it breaks.)
- **Camera (`src/camera_2d.gd`):** follow the focus ship instead of the `Player` node:
  ```gdscript
  extends Camera2D

  @export var camera_speed := 8.0
  var _target: Node2D

  func _ready() -> void:
      var world := get_parent()
      if world.has_method("ship_selection_changed"):  # (connect the signal)
          world.ship_selection_changed.connect(_on_selection_changed)

  func _on_selection_changed() -> void:
      _target = get_parent().get_focus_ship_node()

  func _process(delta):
      # World's _ready runs after the camera's, so re-fetch until we have a target.
      if _target == null or not is_instance_valid(_target):
          _target = get_parent().get_focus_ship_node()
          if _target == null:
              return
      global_position = global_position.lerp(_target.global_position, delta * camera_speed)

  func _input(event):
      if event.is_action_pressed("zoom_in"):
          zoom *= 0.9
      elif event.is_action_pressed("zoom_out"):
          zoom *= 1.1
  ```
  Optional polish: in `world._ready`, after spawning ship nodes, set `$Camera2D`'s `global_position` to `ship_nodes[0]`'s position so the run starts centered on the fleet instead of panning in from the origin.

## Implementation order (for the build agent)
1. `scripts/ship.gd` (new).
2. `src/logic/map_applier.gd`: add `update_fleet_sight`, wrap `update_sight`.
3. `src/world.gd`: full refactor per the design (roster, ship nodes, proxies, passability wrapper, turn loop, selection API, order display, click deselection, fleet wiring).
4. `src/ui/fleet_menu.gd` + `src/ui/fleet_menu.tscn` (new).
5. `src/world.tscn`: remove `Player`; add `FleetButton` + `FleetMenu`.
6. `src/camera_2d.gd`, `src/fuel_bar.gd` updates.
7. **Smoke check:** `d:\.godot\bin\Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/test_galaxy_generator.gd -- --list` (script loads) — then fix any load/runtime errors before touching tests.
8. **Update the existing tests that the change breaks** (behavioral, not cosmetic):
   - Every test that drives orders/moves through `_on_move_pressed` or `_press_move` needs a selection first, since Move To is a no-op without one: set `world.selected_ship = world.ships[0]` right after instantiating the world in `_test_standing_order_travels_distant_hex`, `_test_order_rejected_on_asteroid_field`, `_test_order_rejected_when_no_route`, `_test_move_button_cancels`, `_test_panel_updates_on_visit`, `_test_world_visited_outline_synced`, `_test_sight_gates_clicks`, `_test_sight_closes_panel`, `_test_sight_fog_on_map`, and `_fuel_history` (covers both fuel tests).
   - `_test_sight_initial`: expected fog is now the **union** of the discs around both ships' starts (both from `world.ships`); visible count becomes **66** (37 + 37 − 8).
   - `_test_sight_remembers`: add ship 2's start disc to the `seen_before` predicate (visible stays "near now", since only ship 1 moved).
   - `_test_world_marks_visited`: visited counts go 1→**2** at start, 2→**3** after the move.
   - All other existing tests should pass unchanged (fuel values included — dice stream is identical since only ship 1 moves).
9. **Write new tests for the fleet feature** (after the feature works — design at implementation time; suggested coverage: two ships start on distinct passable hexes and both starts are visited; fleet menu opens/lists ships/closes on Esc and on selection; selecting a ship re-targets orders; fuel gauge shows the selected ship and hides with none selected; order label + highlight track the selected ship; ordering to another ship's hex is rejected; `_passable_for_ship` blocks other ships' hexes but not the ship's own; a ship's trip executes over multiple turns).
10. **Run the full suite:** `.\tools\run_tests.ps1` — iterate until all tests pass (44 existing + the new ones), exit code 0.

## Docs — `docs/DESIGN.md`
Follow the existing "implemented, taken from the code / Proposed" voice (short declarative sentences). Update:
- **1.2 Current state:** add "controlling a fleet of ships (two at start) — select a ship, give it orders; each has its own fuel tank."
- **2 Game flow:** the World screen now includes the fleet menu (no new screen state worth a diagram change beyond a mention).
- **3 Core loop:** steps 3–4 now say the player selects a ship (Fleet menu) and orders *that* ship; fog is the union of all ships' sight.
- **5 Player and movement → rename to cover the fleet:** two ships start at (10, 5) and (12, 1) (axial (10, 0) and (12, −5)); per-ship standing orders; **one ship per hex — a ship's hex is impassable to the other ships, and orders to an occupied hex are rejected**; routes recompute per ship in id order each turn.
- **6 Fuel:** 200 per ship; the HUD bar shows the selected ship's tank and hides with no selection; seeded dice per jump unchanged.
- **7 Fog of war:** "within 3 hexes of the ship now" → "within 3 hexes of **any ship** now" (Visible = union); visited = a ship has been on the hex.
- **8 Interface:** Fleet button (third in the bottom-left row) and the Fleet menu (list of ships with position and order, Select, ×/Esc); Move To is disabled until a ship is selected; the order label and yellow highlight show the selected ship's order; clicking a system deselects the ship.
- **10.1 Scripts table:** add `scripts/ship.gd` (`Ship`: a ship's position, fuel and standing order) and `src/ui/fleet_menu.gd` (fleet menu); note `GalaxyManager.update_fleet_sight` computes the fleet's union sight.
- **13 Open questions:** add a question for how a fleet grows (acquisition mechanics are out of scope for this round; the data structures already support more than two ships).

## Commits
Project style: `type: summary` — e.g. `feature: fleet of ships with per-ship orders`, `test: fleet coverage`, `docs: fleet in design doc`. One commit per area is fine.

## Assumptions needing sign-off
1. **Clicking a system deselects the current ship** → fuel gauge hides (interpretation of "gauge hidden when no ship selected").
2. **Move To is disabled until a ship is selected** (no default selection at start; gauge also starts hidden).
3. **Order label + yellow highlight track the selected ship only** (single shader parameter); they clear when nothing is selected.
4. **Turn resolution is sequential in ship-id order** (ship 1 first); a ship blocked by a ship that just moved moves on the next turn.
5. **Ship 2 spawns at tile (12, 1) / axial (12, −5)** (verified passable in seeds 42 and 43).
6. Fixed roster of two ships, named by a const (suggested "Ship 1"/"Ship 2"); no acquisition this round.

---

If you'd like, I can save this plan to `C:\Users\Shadow\.opencode\plan` for the build agent — just say so.a