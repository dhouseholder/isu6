# DESIGN.md Summary (sections 2–10)

Condensed from `docs/DESIGN.md` (the authoritative document). Read the full doc when you need details beyond this summary, especially sections 11–13 (known issues, roadmap, open questions) which are only referenced here.

## 2. Game flow
- Title screen (`src/title_screen.tscn`): title card fades in, then QUIT/START buttons; music plays.
- World (`src/world.tscn`): the exploration screen; no exit or end state, runs until the window closes. HUD includes the system info panel and fleet menu (section 8).
- Missing: pause menu, game-over/win screens, way back to title.

## 3. Core loop
1. **Look** — everything within each ship's sight radius (1 + SENSOR from its components, §5) is visible.
2. **Inspect** — click a visible hex to see its system in the info panel.
3. **Set an order** — pick a ship in the Fleet menu, click a hex, choose **Move Here (Ship)** from the tile context menu; the destination is highlighted yellow and the route the ship will travel is highlighted blue. Asteroid fields, hexes occupied by another ship, and routeless hexes are rejected.
4. **End turn** — the bottom-right button first cycles the idle ships (reads **Next Ship**, each press selects the next idle ship in roster order, one pass), then reads **End Turn** and advances the turn: each ship with a standing order moves up to its `speed()` tiles along its shortest path (id order); orders persist until arrival.
5. **Pay** — each tile moved burns the ship's engines' FUEL_PER_TILE (10 for both engine types) from its tank; no engines, no burn.
6. **Reveal** — the view follows the selected ship; hexes left behind stay remembered.

Proposed: the loop needs a reason to jump and a way to recover fuel (e.g. visiting a system refills the tank).

## 4. The galaxy
- **Shape:** hexagon of radius 15 around the centre, 721 hexes; axial coordinates, flat-top drawing (`scripts/hex_coords.gd`).
- **Generation** (`scripts/galaxy_generator.gd`): one integer seed (`GalaxyManager.galaxy_seed`, default 42) determines everything; hexes are generated in a fixed order so rolls are reproducible.
- **Multiple galaxies (§4.5):** two galaxies by default (`GalaxyManager.galaxy_count`, ids 0–1, shown as "Galaxy 1"/"Galaxy 2"), all sharing the radius-15 hexagon shape. Galaxy 0 uses the game seed unchanged (so the seed-42 golden snapshot is untouched); the others derive their seeds with `GalaxyGenerator.seed_for_galaxy(game_seed, galaxy_id)`. Systems are stamped with `galaxy_id`; the per-hex map graphics and the starfield are seeded from each galaxy's own seed.
- **Hex contents:** ~95% empty space; ~2.5% star systems; ~1.25% nebulae; ~1.25% asteroid fields. Measured: ~20–59 occupied hexes per galaxy (median 5%), set by `GalaxyGenerator.OCCUPIED_SHARE`. The "star-rich"/"dangerous frontier" regions barely vary and have no practical effect.
- **Star systems:** name = prefix (Alpha–Kappa) + suffix (Prime, Minor, Major, Secundus, Tertius, IV–VI) → 80 possible names, duplicates possible; planet type (Habitable, Desert, Gas giant, Ice world); danger 0–5 (unused); resources per planet type — Habitable: Water 70% (10–50) / Food 60% (5–25); Desert: Minerals 70% (15–40); Gas giant: Helium-3 80% (20–60); Ice world: Ice 70% (15–45); any type: Fuel 50% (5–20). Resources are shown but not collectible yet.

## 5. Fleet and movement
- **Ships** (`src/world.gd`, `scripts/ship.gd`, `scripts/turn_manager.gd`, `scripts/pathfinding.gd`, `data/fleet.json`): each `Ship` has id, name, hex, `galaxy_id` (its hex and orders live in that galaxy), fuel, standing order, `hull_type` (StringName key picking its hull scene; unknown types fall back to cruiser), and a `components` loadout (type → count). Derived: `stat(name)` (catalog value × count per fitted type; unknown types/stats and non-positive counts contribute 0), `sight_radius()` = 1 + SENSOR, `speed()` = 1 + SPEED (base speed 1 even with no engines; 1 only when fuel ≤ 0), and `fuel_per_tile()` = FUEL_PER_TILE. The catalog (`data/components.json`, `scripts/component_catalog.gd`, cached) currently defines `sensor` (SENSOR 2, MASS 10), `cruiser_engine` (SPEED 1, FUEL_PER_TILE 10) and `scout_engine` (SPEED 2, FUEL_PER_TILE 10); MASS is catalogued but unwired. The starting roster is data in `data/fleet.json` (optional `components` per ship; an invalid loadout — non-object, non-numeric, fractional or negative count — rejects the whole roster; unknown types are logged and skipped); an invalid file logs an error and starts with no ships.
- **Start:** the fleet starts split across the two galaxies — ship 1 at map cell (10, 5) in galaxy 1 (sensor + cruiser engine: sight radius 3, speed 2), ship 2 at (12, 1) in galaxy 2 (scout engine: sight radius 1, speed 3), both visited; ship 2 is a scout so both hull types appear from the start.
- **Selection:** via the Fleet menu, the **Next Ship** button (wraps around) or the **End Turn** button's idle-ship cycling. Ship 1 is selected by default. With no ship selected no orders can be issued; the panel and camera keep following the last selected ship.
- **Standing orders:** set for the selected ship on any hex; persists across turns, up to `speed()` tiles per turn until arrival.
- **Hop animation:** turn resolution is instant; the ship node then glides to its new hex over 0.3 s (ease-out) with smooth turning (short way around), engine-glow flare and particle trail. Purely visual — no RNG, no gameplay state, determinism unaffected. Rapid End Turns retarget the glide.
- **Passability:** one ship per hex **per galaxy** (an occupied hex is impassable to ships of the same galaxy; ships in different galaxies never block each other; own hex passable); asteroid fields impassable; empty space, star systems and nebulae passable. A ship can't leave the galaxy, and there is no travel between galaxies at all (open question 14).
- **Pathfinding:** BFS per ship at the start of every turn (`Pathfinder.find_path`, all hops cost 1), in ship id order, so ships stalled behind movers proceed next turn. "No route" is permanent (static galaxy).
- **Rejected orders:** off-galaxy, asteroid, occupied, or routeless — rejected at order time with a message.
- **Fuel:** each tile moved burns the ship's engines' FUEL_PER_TILE (10 for both engine types) out of that ship's own tank; ships with no engines burn nothing.
- **Camera:** follows the last selected ship smoothly; mouse wheel zooms.

## 6. Fuel
- Starting fuel 200 per ship; placing the fleet at its starts is free.
- Move cost is fixed and data-driven: FUEL_PER_TILE (10) per tile moved → a full tank = 20 tiles of engine-powered movement. No engines → no burn.
- **Deterministic:** no RNG anywhere in the fuel chain; same moves = same costs in every galaxy and seed.
- **Speed:** `speed()` tiles per turn = base 1 (every ship, even with no engines and no fuel) + SPEED sum (cruiser_engine +1 → 2, scout_engine +2 → 3); fuel ≤ 0 leaves only the base speed.
- **HUD:** the ship info panel shows the focus ship's fuel gauge as a percentage of 200.
- Missing: at 0 fuel the ship just keeps moving at speed 1 (tank clamped at 0); no way to refuel.

## 7. Fog of war and knowledge
| State | Meaning | Map shows |
|---|---|---|
| Visible | within each ship's sight radius (1 + SENSOR, §5) of any ship **in that galaxy** now (union of that galaxy's ships' discs) | bright holo tint, full-strength graphics |
| Seen | in sight at some point | dimmed to ~half strength, graphics still shown |
| Unseen | never in sight | nearly black navy with faint outline |

- **Per galaxy:** each galaxy has its own fog — sight is the union of the discs of the ships stationed there; a galaxy with no ships has no visible hexes but keeps its explored memory. The *Explored*/*Visited* flags live on each galaxy's own systems, so moving in one galaxy never touches the other's map.
- **Per-ship radius:** each disc is drawn at that ship's `sight_radius()` (1 + SENSOR); a sensorless ship sees a radius-1 disc (own hex + six neighbours), and moving a ship uncovers only its own disc. `update_fleet_sight` takes a per-center radius, clamped to ≥ 1.
- Flags per system: *Explored* (seen) and *Visited* (ship was on the hex); shown in the info panel's status line, no map overlay.
- Fog colours/dimming are constants at the top of `src/hex_map.gd`.
- Proposed: nebulae could block or shorten sight.

## 8. Interface
- **Ship info panel** (top left, pinned): focus ship's name, galaxy and tile coordinates (one line, e.g. `Galaxy 2  (12, 1)`), fuel gauge, order (`Travel to (x, y)` or `IDLE`) and components line (`Components: sensor ×1` — one `type ×count` per fitted component, comma-separated — or `Components: none`). Hidden only before any ship has been selected.
- **End Turn button** (bottom right, 400×120, dark yellow): dual role — while an unselected idle ship (no standing order) remains it reads **Next Ship** and each press selects the next idle ship in roster order (one pass, no wrap-around); once every idle ship has been selected (or none are idle) it reads **End Turn** and advances the turn, resetting the cycle. Manual selection (Fleet menu, Next Ship button) neither advances nor resets the cycle.
- **Tile context menu** (`src/ui/context_menu.tscn`): click a hex → menu with **Move Here (Ship)**; destination highlighted yellow and the ship's route highlighted blue for the order's life. Tapping another hex reopens the menu there; empty space closes it.
- **Fleet button/menu** (bottom left): one row per ship (name, galaxy, position, order) with a Select button; selected row marked; closes on selection, × or Esc.
- **Next Ship button** (bottom left, above Fleet): cycles selection, wrapping around.
- **One galaxy on screen:** the map shows the focus ship's galaxy. Selecting a ship in another galaxy switches the map (systems, graphics, starfield), shows only that galaxy's ship nodes, snaps the camera onto the ship, and closes the system info panel and tile context menu. Each galaxy's fog is remembered independently. No galaxy picker or overview UI.
- **Layout:** HUD controls are scene nodes in `src/world.tscn`, corner-anchored; ship info panel top left, system info panel 560px wide top right.
- Clicking a tile or system never deselects the current ship; selection changes only via Fleet menu or Next Ship.
- **System info panel** (top right): opens on clicking a hex in sight (remembered/unseen do nothing); star systems show name, type, planet, danger /5, resources, status; closes with × or Esc, or automatically when the system leaves sight; status updates on arrival.
- Hover highlight on the hex under the mouse.

## 9. Art direction
- **Palette** (from `gfx/isu6.png`): deep navy `#003049`, red `#D62828`, orange `#F77F00`, gold `#FCBF49`. Map uses navy space and red outlines; orange/gold proposed for UI highlights.
- **Sprites:** old sheets (`stars.png`, `shrimp.png`, `background2.jpg`, `derelicts.png`, `planets.png`, `showstuff.png`) are unused, TileSet-only, or superseded by procedural art.
- **Audio:** placeholder tracks only (`audiocopper-dark-571483.mp3` title, `mmaudio-the-chase-begins-512528.mp3` world); no sound effects.
- **All media is placeholder** and none of it is meant to ship — the finished game needs all new artwork, SFX and music (ships, map icons, background, title art, UI theme, planet art, legend).
- **Procedural art (low-poly prototype, implemented):** everything is generated in code from the galaxy seed, so repeatable runs still hold:
  - **Holo-table map** (`src/hex_map.gd`, `HexMap`): Node2D drawn entirely in `_draw` — unlit, no TileMap/shader. Draws the 721 hexes, fog states, visited/order overlays, and one seeded procedural graphic per occupied hex (gold-core/orange-rim sphere for systems, violet blob for nebulae, grey chunks for asteroids). Per-hex variation seeded from the active galaxy's own seed + coordinates; the graphics live in a dedicated `system_graphics` container rebuilt on a galaxy switch, so switching never reorders the layers. Asteroid-chunk vertices are jittered inside their own angular slice (`HexMap.asteroid_chunk`), so every chunk is a simple polygon the renderer can triangulate.
  - **Hull types** (`src/ships/ship_mesh.gd` + subclasses): shared base builds a painted 128×128 albedo + per-facet normal map wrapped in a CanvasTexture (Godot 4.7 lights textured CanvasItems per pixel), additive engine glow, idle bob, smooth turn-based facing, `play_thrust` flare; subclasses fill `_facets` and `hull_outline()`. **Cruiser** (`cruiser_mesh.gd`): broad hull, wing strakes, bridge block, gold trim, red accents, three nozzles. **Scout** (`scout_mesh.gd`): ~30 px slim fast ship, sharp bow, dorsal fins, single nozzle, gold-tinged palette, dimmer glow. `world.gd` spawns scenes via its `HULL_SCENES` table from `hull_type`.
  - **Lighting:** DirectionalLight2D "sun" (top-left, warm, height 0.6) on light layer 2; only hulls receive it (`light_mask` 2) so the holo-table stays unlit.
  - **Drop shadow** (`src/ships/ship_shadow.gd`): shared node, dark silhouette copy offset away from the sun, reads silhouette from its sibling Hull node.
  - **Starfield** (`src/starfield_background.gd`): 512×512 seamless image generated from the active galaxy's own seed (regenerated on a galaxy switch, so each galaxy has its own) — a dark base sky plus nine mottle washes whose hues are any colour from the seed (darkness/saturation kept in the old navy-violet-teal band, washes always lighter than the base, from a second RNG stream so stars don't move), ~300 stars, all wrap-safe; `background.gdshader` clips it to the galaxy hexagon; Parallax2D parent scrolls at 1.15× camera speed.

## 10. Technical design
- Godot 4.7.2, GDScript, GL Compatibility renderer. Base resolution 1600×900 stretched with `canvas_items` (aspect expand, fractional); desktop window overridden to 1920×1080; handhelds locked landscape. UI sized 2× on top (default font 32 via `gui/theme/default_theme_scale=2`, doubled HUD sizes/margins).
- **Key scripts:** `scripts/galaxy_generator.gd` (one galaxy's data from a seed; `seed_for_galaxy` derives each galaxy's seed from the game seed), `scripts/hex_coords.gd` (hex math, `HEX_DIRS`, flat-top drawing), `scripts/ship.gd` (pure ship data incl. `galaxy_id`, `components` loadout, `stat()`/`sight_radius()`/`speed()`/`fuel_per_tile()`), `scripts/component_catalog.gd` (`ComponentCatalog`: loads/caches `data/components.json`, type → stats), `scripts/pathfinding.gd` (pure BFS, passability injected as callable), `scripts/turn_manager.gd` (turn phase, order queue/resolution), `src/logic/map_applier.gd` (`GalaxyManager`: generates and holds all galaxies (`galaxy_count`), active galaxy, per-galaxy visited/sight, `is_passable_axial`, `update_fleet_sight` with per-center radii), `src/hex_map.gd` (`HexMap` holo-table of the active galaxy), `src/ships/*` (hull base, cruiser, scout, shadow), `src/starfield_background.gd` (per-galaxy starfield), `src/world.gd` (fleet roster incl. `components` validation, orders, fuel, selection, galaxy switching, clicks, `HULL_SCENES`, hop animation, particle trail), `data/fleet.json` (starting roster incl. optional galaxy and `components` per ship), `data/components.json` (component catalog), `src/background.gdshader`, `src/ui/*` (system info panel, ship info panel incl. components line, fleet menu).
- **Determinism:** all run-affecting randomness comes from the galaxy seed, including generated art; BFS visits neighbours in fixed `HEX_DIRS` order so routes are deterministic.
- **Godot 4.7 notes:** `Mesh2D` and `LightingMaterial2D` are gone; 2D lighting uses normal/specular maps via `CanvasTexture` on textured CanvasItems; `DirectionalLight2D` with `height` 0 is parallel to the screen (why the sun sits at 0.6); per-item light control via `light_mask` vs `range_item_cull_mask`.
- **Tests (§10.2):** `tests/test_galaxy_generator.gd` runs headless and covers generation (golden snapshot for seed 42), coordinates, map, clicks, info panels, fixed deterministic fuel costs, fog (incl. per-ship sight discs), standing orders, fleet, the component catalog (loading/malformed entries, cache, unknown types, missing file) and ship loadouts (`stat()`, `sight_radius()`, `speed()`/`fuel_per_tile()` incl. base speed 1 and the empty-tank fallback, fleet `components` wiring/validation), multiple galaxies (per-galaxy seeds, per-galaxy fog, graphics/ship-node switch on galaxy change, `_load_fleet` galaxy validation), and pathfinding. Clicks are pushed in window coordinates (converted via the root window's final transform). Local runs use one Godot process per test via `tools/run_tests.ps1`; every test has a 30-second watchdog (raise per-test timeouts only via `TEST_TIMEOUTS` in the test file, with a comment); CI runs the full suite on every PR and push to master; a `SCRIPT ERROR` in the log fails the test even if exit code is 0.

## OPEN BUGS
- **Ships decelerate through every intermediate hex on a multi-tile move.** The hop animation is supposed to glide smoothly through the intermediate waypoints and decelerate only into the last tile of the turn (intended profile: ease-in on the first leg, linear on the middle legs, ease-out on the final leg), but in practice the ship visibly slows down into each hex it flies through. Suspected area: the per-leg tween setup in `_animate_hop` (`src/world.gd`) — the middle legs are not holding constant speed. Found on-device with debug APK v12 (1.011).
