# ISU-6 ("Space Avatar") — Game Design Document

| | |
|---|---|
| **Working title** | ISU-6, also called *Space Avatar* (the title card art still reads "SPACE SHRIMP" until it is redone) |
| **Studio** | Vengde Soft |
| **Status** | Tech demo: exploration prototype, not yet a full game loop |
| **Engine** | Godot 4.7.2 (GL Compatibility renderer) |
| **Platform** | PC (Windows configured), Android (export presets) |
| **Document date** | 2026-12-04 |

**How to read this document.** Each section says what is **implemented** today, taken from the code. Anything marked **Proposed** is a design suggestion, not a decision. Section 11 lists known issues, and section 13 lists the open questions that need a decision before the game can be called complete.

---

## 1. Overview

### 1.1 Concept
The player pilots a small low-poly cruiser across a procedurally generated hex-grid galaxy. Most of the galaxy is empty space. The player can only see a few hexes around the ship, and every move costs fuel, so exploring is a series of choices about where to spend a limited budget.

### 1.2 Current state
The demo supports:
- starting a game from a title screen
- moving around one of **two 721-hex galaxies**, both generated from the one game seed (section 4.5)
- **controlling a fleet of ships** (two at start) — select a ship, give it orders; each has its own fuel tank; the fleet starts split across the two galaxies
- **turn-based movement** — set a standing order for any hex; each turn the ship moves one hex along the shortest route to it
- spending fuel on each move
- uncovering the map through fog of war
- inspecting nearby systems in an info panel

There is no goal, no way to fail, and no use for the resources systems carry yet.

### 1.3 Design pillars (Proposed)
1. **Exploration under scarcity.** Movement costs fuel, and each ship sees only a few hexes ahead (its sensors set the radius). Every move is a decision.
2. **Repeatable runs.** A seed determines everything: the galaxy, the system contents and fuel costs. Two players with the same seed face the same run.
3. **A readable map.** The hex map always shows what you know: what is in sight, what you remember, and where you've been.

---

## 2. Game flow

**Implemented:**

```
Title screen ──START──▶ World (exploration)
      └──────QUIT──▶ exit
```

- **Title screen** (`src/title_screen.tscn`):
  - The title card ("ISU-6 Tech Demo aka SPACE SHRIMP") fades in.
  - Then "Choose your fate:" appears with **QUIT** and **START** buttons, fading in one after another.
  - A music track plays.
- **World** (`src/world.tscn`): the exploration screen. It has no exit or end state; the run continues until the window is closed. Its HUD includes the system info panel and the fleet menu (section 8).

**Missing:** pause menu, game-over screen, win screen, and a way back to the title.

---

## 3. Core loop

**Implemented:**

1. **Look.** Everything within each ship's sight radius (1 + SENSOR from its components, section 5) is visible.
2. **Inspect.** Click a visible hex to see its system in the info panel.
3. **Set an order.** Pick a ship in the **Fleet** menu, then click any hex in the galaxy: the tile context menu offers **Move Here (Ship)**, which sets that hex as the ship's standing-order destination. The destination is highlighted in yellow, and the tiles the ship will travel through are highlighted in blue along its route. Asteroid fields, hexes occupied by another ship, and hexes with no route are rejected.
4. **End turn.** The bottom-right button doubles as the idle-ship cycler: while any ship is idle (no standing order) and has not yet been selected in the current cycle, it reads **Next Ship** and each press selects the next idle ship in roster order (first press: the first idle ship) — one pass, no wrap-around. Once every idle ship has been selected one time (or none are idle), it reads **End Turn**, and pressing it advances the turn and resets the cycle. Each ship with a standing order moves up to its speed tiles along its own shortest path to its ordered destination, in id order, and each order carries on until that ship arrives.
5. **Pay.** Each tile moved burns the ship's engines' fuel cost (10 per tile for both engine types) from its tank; a ship with no engines burns nothing.
6. **Reveal.** The view follows the selected ship; hexes left behind stay remembered on the map.

**Proposed:** the loop needs a reason to jump and a way to recover fuel. For example, a star system's fuel resource could refill the tank when visited, which turns exploration into a route-planning puzzle between fuel stops. See section 13.

---

## 4. The galaxy

### 4.1 Shape and coordinates
- A hexagon of radius 15 hexes around the centre, **721 hexes** in total.
- The generator works in axial hex coordinates. The map is drawn from those coordinates as flat-top hexes (section 9.5). `scripts/hex_coords.gd` holds all hex math.

### 4.2 Generation
`scripts/galaxy_generator.gd` (`GalaxyGenerator`):
- **Seed:** a single integer seed determines the whole galaxy. It's set on the `GalaxyManager` node (`galaxy_seed`, default **42**).
- **Visiting order:** hexes are generated in a fixed order. That order fixes which random rolls each hex gets, so the same seed always gives the same galaxy.

### 4.3 What's in a hex

| Type | Share of hexes | Contents |
|---|---|---|
| Empty space | ~95% | nothing |
| Star system | ~2.5% | name, planet type, resources, danger level |
| Nebula | ~1.25% | no contents yet |
| Asteroid field | ~1.25% | no contents yet |

- **Measured density:** over 500 seeds, each galaxy has about 20–59 occupied hexes, a median of 5%. `GalaxyGenerator.OCCUPIED_SHARE` sets the density.
- **Regions:** the generator has "star-rich" and "dangerous frontier" regions meant to cluster systems. The noise that defines them barely varies across the galaxy, so nearly every hex counts as a "mixed" region. In practice regions have no effect.

### 4.4 Star systems
- **Name:** a prefix and a suffix. The prefixes are Alpha through Kappa, and the suffixes are Prime, Minor, Major, Secundus, Tertius, IV, V and VI. That makes 80 possible names, and duplicates can occur.
- **Planet type:** one of Habitable, Desert, Gas giant or Ice world.
- **Danger level:** 0 to 5. Nothing uses it yet.
- **Resources,** depending on the planet type:

| Planet type | Resource | Chance | Amount |
|---|---|---|---|
| Habitable | Water | 70% | 10–50 |
| Habitable | Food | 60% | 5–25 |
| Desert | Minerals | 70% | 15–40 |
| Gas giant | Helium-3 | 80% | 20–60 |
| Ice world | Ice | 70% | 15–45 |
| Any | Fuel | 50% | 5–20 |

Resources are generated and shown in the info panel, but the player can't collect or use them yet.

### 4.5 Multiple galaxies
The game generates **two galaxies** by default (`GalaxyManager.galaxy_count`, ids 0 and 1; display names are 1-based, "Galaxy 1" and "Galaxy 2"). All galaxies share the same shape and radius (§4.1): the radius-15 hexagon of 721 hexes.

One game seed determines everything:
- **Galaxy 0** uses the game seed unchanged, so its generation — and the seed-42 golden snapshot — are exactly what they were before galaxies existed.
- Every other galaxy derives its own seed with `GalaxyGenerator.seed_for_galaxy(game_seed, galaxy_id)` (a hash of the game seed and the galaxy id), so each galaxy's systems and contents are reproducible from the one seed.

Each system is stamped with its `galaxy_id`, and the per-hex system graphics are seeded from the active galaxy's own seed (section 9.5), so the same seed always draws the same art in every galaxy. The active galaxy follows the focus ship (section 8), and fog of war is per galaxy (section 7).

---

## 5. Fleet and movement

**Implemented** (`src/world.gd`, `scripts/ship.gd`, `scripts/turn_manager.gd`, `scripts/pathfinding.gd`, `data/fleet.json`):
- **Ships:** each ship is a `Ship` (id, name, hex, `galaxy_id`, fuel, standing order, hull type and loadout in `scripts/ship.gd`) drawn as a procedural low-poly hull (section 9.5). A ship's `hex` and `standing_order` are tile coordinates **within its own galaxy**; every query about the ship is resolved against that galaxy. The `hull_type` is a `StringName` key that determines the ship's graphic: the world owns the hull_type-to-scene table and spawns the matching scene node per ship, falling back to the cruiser for an unknown type. The starting roster (names, hexes, fuel, hull types, galaxies and loadouts) is data, not code: it lives in `data/fleet.json`, and the world reads and validates it at startup — a missing or invalid file logs an error and the game starts with no ships.
- **Components:** each ship's `components` is a loadout — component type → how many are installed (e.g. `{"sensor": 1}`; an empty dictionary means nothing is fitted). What a type is worth comes from the catalog (`data/components.json`, loaded by `ComponentCatalog` in `scripts/component_catalog.gd`), currently `sensor` (SENSOR 2, MASS 10), `cruiser_engine` (SPEED 1, FUEL_PER_TILE 10) and `scout_engine` (SPEED 2, FUEL_PER_TILE 10). Derived values live on `Ship`: `stat(name)` totals the catalog value of each fitted type times its count (types the catalog doesn't know, stats they don't carry, and counts that are not a positive integer all contribute 0), `sight_radius()` returns 1 + SENSOR — one hex of own presence plus the ship's sensors (section 7) — `speed()` returns 1 + SPEED (a base speed of 1 for every ship, even with no engines; an empty tank leaves only the base speed), and `fuel_per_tile()` returns FUEL_PER_TILE (section 6). `fleet.json` may set `components` per ship; an invalid loadout (not an object, or a non-numeric, fractional or negative count) rejects the whole roster like an invalid galaxy does, while an unknown component type is logged and skipped, keeping the ship. MASS is catalogued but not wired to anything yet (section 13).
- **Start:** the fleet starts split across the two galaxies, with the two ships defined in `data/fleet.json`: ship 1 on map cell (10, 5) (axial (10, 0)) in galaxy 1, and ship 2 on map cell (12, 1) (axial (12, −5)) in galaxy 2. Both starts count as visited in their own galaxy. Ship 2 is a scout, so the game starts showing one of each hull type. Ship 1 fits one sensor and one cruiser engine (sight radius 3, speed 2); ship 2 fits one scout engine (sight radius 1, speed 3).
- **Selection:** the player selects which ship to give orders to in the **Fleet** menu or with the **Next Ship** button (section 8). **Ship 1 is selected by default**, so the ship info panel shows from the start. With no ship selected (e.g. after inspecting a system) no orders can be issued; the ship info panel and the camera keep following the last selected ship.
- **Standing orders:** orders are per ship. Instead of one adjacent move per turn, the player sets a standing order for the selected ship: click any hex in the galaxy and choose **Move Here (Ship)** from the tile context menu. The order persists across turns — on each turn the ship moves up to its `speed()` tiles along the shortest path to its destination, until it arrives and the order completes.
- **Hop animation:** turn resolution is instant — ship data, fuel, fog and HUD update the moment End Turn is pressed — and the ship node then glides through every hex of its move as a purely visual catch-up. A single-tile hop keeps the 0.3 s ease-out glide; a multi-tile hop eases into the first leg, flies straight through the intermediate hexes at a constant cruise speed (never braking at a waypoint), and eases out into the final hex, with the legs timed so the ship never visibly slows mid-move. While gliding, the hull turns smoothly along the hop (short way around, never a long spin), the engine glow flares, and a particle trail streams from the stern. Rapid End Turns retarget the glide instead of queuing. The animation touches no RNG and no gameplay state, so determinism and the test suite are unaffected.
- **One ship per hex, per galaxy:** a hex occupied by another ship **in the same galaxy** is impassable to the player's ships, so two ships can never share a hex, and an order to an occupied hex is rejected. Ships in different galaxies never block each other. A ship's own hex stays passable to itself.
- **Pathfinding:** each ship's route is recomputed at the start of every turn by breadth-first search (`Pathfinder.find_path` in `scripts/pathfinding.gd`), all hops cost 1, in ship id order. Routes are recomputed per ship, so a ship stalled behind a ship that just moved proceeds the following turn. Asteroid fields are impassable, so routes go around them; empty space, star systems and nebulae are passable.
- **Rejected orders:** a destination that is off the galaxy, an asteroid field, occupied by another ship, or has no route is rejected at order time with a message. The galaxy is static, so "no route" is permanent.
- **Fuel:** each tile moved burns the ship's engines' FUEL_PER_TILE (10 for both engine types) out of that ship's own tank; a ship with no engines burns nothing (section 6).
- **Limits:** a ship can only move onto passable galaxy hexes, so it can't leave the galaxy — and there is no travel between galaxies at all: no gates, wormholes or cross-galaxy orders (section 13). The map always shows the focus ship's galaxy (section 8).
- **Camera:** follows the last selected ship smoothly (the first ship before any selection). Deselecting a ship does not move the camera; it keeps the focus until a different ship is selected in the fleet menu. The mouse wheel zooms.

---

## 6. Fuel

**Implemented:**
- **Starting fuel:** 200 per ship. Placing the fleet at its starts is free.
- **Move cost:** fixed and data-driven — each tile moved burns the ship's engines' FUEL_PER_TILE (10 for both cruiser_engine and scout_engine). A ship with no engines burns no fuel. A full tank covers 20 tiles of engine-powered movement.
- **Deterministic:** fuel costs are pure data — no RNG anywhere in the fuel chain. The same moves always cost the same fuel, in every galaxy and every seed.
- **Speed:** each ship moves `speed()` tiles per turn: a base speed of 1 — every ship, even with no engines and no fuel — plus the SPEED sum of its fitted engines (cruiser_engine +1 → 2, scout_engine +2 → 3).
- **HUD:** the ship info panel (section 8) in the top-left corner shows the focus ship's fuel left on a gauge as a percentage of its 200, alongside the ship's name, galaxy and tile coordinates and current order; it is hidden only before any ship has ever been selected (Ship 1 is selected by default).

**Missing:**
- **Empty tank:** at 0 fuel the ship keeps moving at the base speed of 1 (the tank never goes negative), but nothing else happens.
- **Refuelling:** there's no way to refuel.

---

## 7. Fog of war and knowledge

**Implemented** (`src/logic/map_applier.gd`, `src/hex_map.gd`):

| State | Meaning | Map shows |
|---|---|---|
| Visible | within each ship's sight radius — 1 + its SENSOR sum (section 5) — of any ship **in that galaxy** now (the union of that galaxy's ships' discs) | bright holo tint, with the system graphic at full strength |
| Seen | in sight at some point, remembered | dimmed to about half strength, with the system graphic still shown |
| Unseen | never in sight | nearly black navy with a faint outline, so the galaxy's shape shows |

- **Per galaxy:** each galaxy has its own fog. Sight in a galaxy is the union of the discs of the ships stationed there; a galaxy with no ships has no visible hexes but keeps its explored memory. The *explored* and *visited* flags live on each galaxy's own systems, so moving in one galaxy never touches the other's map — switching galaxies shows each galaxy's remembered areas intact.
- **Per-ship radius:** each ship's disc is drawn at its own `sight_radius()` (section 5): one hex of own presence plus its sensors. A sensor-equipped ship sees farther than a sensorless one — a ship with no sensors sees a radius-1 disc, its own hex and six neighbours — and moving a ship uncovers only its own disc. `GalaxyManager.update_fleet_sight` takes a per-center radius and clamps it to at least 1.
- **Flags:** each system has two. *Explored* means the system has been seen. *Visited* means a ship has been on its hex. Both are shown in the system info panel's status line (`Explored, visited`); the map itself draws no visited overlay.
- **Tuning:** the fog's colours and dimming are constants at the top of `src/hex_map.gd`.

**Proposed:** nebulae could block or shorten sight. That would give nebulae a gameplay role (section 13).

---

## 8. Interface

**Implemented:**
- **Ship info panel** (top left, `src/ui/ship_info_panel.tscn`): the focus ship's (the last selected ship's) name, galaxy and tile coordinates (one line, e.g. **`Galaxy 2  (12, 1)`**), fuel gauge (a percentage of 200), current order, shown as **`Travel to (x, y)`** or **`IDLE`**, and its loadout as **`Components: sensor ×1`** (one `type ×count` per fitted component, comma-separated, counts ≥ 1 only) or **`Components: none`**. It is pinned — no close button, no Esc. It is hidden only before any ship has been selected (Ship 1 is selected by default, so it shows from the start).
- **End Turn button** (bottom right, 400×120 with a dark yellow background): dual role. While any idle ship (no standing order) remains unselected in the current cycle it reads **Next Ship**, and each press selects the next idle ship in roster order (first press: the first idle ship) — one pass, no wrap-around; the pass counts ships, not order state, so issuing an order drops that ship from the idle set and cancelling an order on an already-cycled ship does not reopen the cycle. Once every idle ship has been selected one time — or none are idle — it reads **End Turn**, and the press advances the turn and resets the cycle. Manual selection (Fleet menu or the bottom-left Next Ship button) neither advances nor resets the cycle.
- **Tile context menu** (`src/ui/context_menu.tscn`): clicking any galaxy hex pops a small menu at the pointer with a **Move Here (Ship)** row, which sets the clicked hex as the selected ship's standing order (same validation and yellow destination highlight as any other order). The ordered destination is highlighted in yellow for the life of the order, and the tiles the ship will travel through (from its own hex, stopping before the destination) are highlighted in blue alongside it; both follow the selected ship and shrink as it moves. Tapping the backdrop over another hex reopens the menu there; over empty space it closes.
- **Fleet button** (bottom left) and the **Fleet menu** (`src/ui/fleet_menu.tscn`): the menu lists one row per ship with its name, galaxy, tile position and current order (e.g. **`Ship 2  Galaxy 2 (12, 1)  IDLE`**), each with a **Select** button; the selected ship's row is marked. Selecting a row makes that ship the one the player orders and closes the menu; it also closes with its × button or Esc. The **Fleet** button reopens it.
- **Next Ship button** (bottom left, above the Fleet button): selects the next ship in the roster, wrapping around to the first ship after the last, so the player can cycle through the fleet without opening the menu.
- **One galaxy on screen:** the map shows the focus ship's galaxy. Selecting a ship in another galaxy (Fleet menu, Next Ship or the End Turn button's idle-ship cycling) switches the map to that galaxy — a different set of systems and graphics, a different starfield — shows only that galaxy's ship nodes, snaps the camera onto the ship, and closes the system info panel and the tile context menu, which could only show the old galaxy's content. Each galaxy's fog is remembered independently (section 7), so switching back shows the areas it had uncovered. There is no galaxy picker or overview UI.
- **HUD layout:** the End Turn button (400×120, dark yellow background) sits in the bottom-right corner. The Fleet button (240×120) sits in the bottom-left corner, with the Next Ship button (240×120) directly above it. All are scene nodes in `src/world.tscn`, anchored to their corners so they stay pinned at any window size. The ship info panel sits in the top left, and the system info panel is 560px wide in the top right.
- **Clicking a tile or system never deselects the current ship**: inspecting a system only opens the system info panel, and the selected ship's orders can always be issued or changed. Ship selection changes only through the Fleet menu, the Next Ship button, or the End Turn button's idle-ship cycling.
- **System info panel** (top right, 560px wide, `src/ui/system_info_panel.tscn`):
  - Opens when the player clicks a hex **in sight**. Clicking a remembered or unseen hex does nothing.
  - A star system shows its name, type, planet, danger (out of 5), resources and status. Other types show only their type and status.
  - Closes with its × button or Esc, and closes automatically when its system leaves sight.
  - Updates its status line when the ship arrives on the shown hex.
- **Hover highlight:** the hex under the mouse is highlighted.

---

## 9. Art direction

### 9.1 Palette
From `gfx/isu6.png`:

| Colour | Hex |
|---|---|
| Deep navy | `#003049` |
| Red | `#D62828` |
| Orange | `#F77F00` |
| Gold | `#FCBF49` |

The map already uses navy space and red hex outlines. Proposed: use orange and gold for UI highlights and important information.

### 9.2 Sprites

| Sheet | Contents | Used for |
|---|---|---|
| `stars.png` | black hole, stars of several colours and sizes | no longer placed on the map (the hex map draws its own graphics, section 9.5) |
| `shrimp.png` | the old ship sprite | no longer used (replaced by the procedural cruiser, section 9.5) |
| `derelicts.png` | stations, satellites, debris, asteroid clusters | in the TileSet; not placed on the map |
| `planets.png` | rocky, lava, ice, earth-like and gas-giant planets, purple clouds | not used yet |
| `showstuff.png` | 1024×1024 sheet | in the TileSet; not placed on the map |
| `background2.jpg` | deep-space background | no longer used (replaced by the procedural starfield, section 9.5) |

- **Mismatched icons (resolved):** the old icon sprites no longer appear on the map; the low-poly prototype draws a distinct procedural graphic per system type (section 9.5). The `stars.png` sheet is unreferenced.

### 9.3 Audio
- **Title screen:** `audiocopper-dark-571483.mp3`.
- **World:** `mmaudio-the-chase-begins-512528.mp3`.
- No sound effects yet. All music is placeholder, and the finished game needs new music and sound effects (section 9.4).

### 9.4 Media status: all placeholder, to be replaced
All current media is **royalty-free placeholder material**, used to build and test the demo. The prototype's procedural art (section 9.5) is placeholder in the same spirit: it is generated in code, but it is not final art. The finished game needs **all new artwork, sound effects and music**. None of the current files or generated art are meant to ship.

What has to be replaced:

| Area | Current placeholder | Needed |
|---|---|---|
| Ship | the procedural cruiser (section 9.5) | player ship art (and any animation) |
| Map icons | the hex map's procedural graphics (section 9.5) | an icon or graphic for each hex type: star system, nebula, asteroid field, and any new types such as derelicts |
| Background | the procedural starfield (section 9.5) | space background for the galaxy |
| Other sheets | `derelicts.png`, `planets.png`, `showstuff.png`, `heic1411a.jpg` | as needed by new features (e.g. planet art in the info panel) |
| Title screen | `ISU-6-Tech-Demo-aka-SPACE-SHRI-7-30-2026.jpg` | title art and logo |
| UI | Godot's default theme | a theme in the project palette (section 9.1) for the HUD, info panel and menus |
| Music | `audiocopper-dark-571483.mp3`, `mmaudio-the-chase-begins-512528.mp3` | title and exploration music |
| Sound effects | none | jumps, clicks, panel open and close, low fuel, game over |

The title card currently reads *"Property of Vengde Soft — Not for Distribution"*.

### 9.5 Procedural art (low-poly prototype)

**Implemented** (`src/hex_map.gd`, `src/ships/ship_mesh.gd`, `src/ships/cruiser_mesh.gd`, `src/ships/scout_mesh.gd`, `src/ships/ship_shadow.gd`, `src/starfield_background.gd`): the prototype replaced the TileMap and the image assets with art generated in code, all derived from the galaxy seed so the repeatable-runs pillar still holds.

- **Holo-table map** (`src/hex_map.gd`, `HexMap`): the map is a Node2D drawn entirely in `_draw` — no TileMap, no map shader, and unlit. It draws the 721 hexes, the fog states (section 7), the visited and order-target overlays, and one procedural graphic per occupied hex: a gold-core, orange-rimmed sphere for star systems, a violet blob for nebulae, and grey chunks for asteroid fields. Per-hex colour and shape variation is seeded from the **active galaxy's own seed** (galaxy 0's is the game seed) plus the hex's coordinates, so the same seed draws the same map. Asteroid chunks place every vertex inside its own angular slice of the circle (`HexMap.asteroid_chunk`), so the vertices are always angularly ordered and the chunk is a simple polygon: Godot triangulates with ear clipping, which refuses self-intersecting input ("Invalid polygon data, triangulation failed") and would silently drop the chunk. The graphics live in a dedicated `system_graphics` container that is rebuilt on a galaxy switch (seeded from the new galaxy's seed), so switching can never reorder the map's layers.
- **Hull types** (`src/ships/ship_mesh.gd`, `ShipMesh`): one shared base class and one subclass + scene per hull type. Each hull is a Sprite2D built at `_ready`. The base owns the paint pipeline — two procedurally painted 128×128 images (an albedo and a per-facet normal map) wrapped in a CanvasTexture (Godot 4.7 lights any textured CanvasItem per pixel; the old Mesh2D/LightingMaterial2D route is gone), the additive-blend engine glow, the idle bob and the turn-based facing (at turn resolution the hull turns smoothly along the hop, short way around, and keeps that facing when it does not move, shipped idle and on arrival alike; `play_thrust` flares the glow while the ship hops). A subclass fills `_facets` in `_build_hull()`, supplies the silhouette through `hull_outline()`, and may add trims and glow cores; `world.gd` picks the scene per ship from the `hull_type` in its `HULL_SCENES` table (unknown types fall back to the cruiser).
  - **Cruiser** (`src/ships/cruiser_mesh.gd`, `CruiserMesh`, in `src/ships/cruiser.tscn`): the original broad hull — flat facets ringed by wing strakes, a bridge block, gold trim, red wing accents and three orange engine nozzles.
  - **Scout** (`src/ships/scout_mesh.gd`, `ScoutMesh`, in `src/ships/scout.tscn`): a small, slim ship that reads as fast and cheap next to the cruiser — ~30 px long vs 44, a sharp narrow bow, a tapered stern, small dorsal fins instead of wing strakes, a slim bridge sliver and a single nozzle. The same palette in a shifted mix: more gold deck and trim, a lighter steel hull, an orange single-nozzle core and a dimmer gold engine glow. Ship 2 is a scout.
- **Lighting:** a DirectionalLight2D "sun" (from the top-left, warm colour, `height` 0.6) lives on light layer 2. Only the ship hulls receive it (`light_mask` 2); the map, the drop shadow and the HUD stay on layer 1, so the holo-table is unlit by construction.
- **Drop shadow** (`src/ships/ship_shadow.gd`, `ShipShadow`): a shared node — a dark copy of the hull silhouette, offset away from the sun and rotated with the ship, faking a shadow on the holo-table. It reads the silhouette from its sibling Hull node (`hull_outline()`), so every hull type gets the right shadow for free.
- **Starfield** (`src/starfield_background.gd`): the world background is a 512×512 seamless image generated from the **active galaxy's own seed** — galaxy 0's is the game seed, the others derive theirs from `seed_for_galaxy` (section 4.5) — and regenerated (`regenerate()`) whenever the active galaxy changes, so each galaxy has its own starfield. It is a dark base sky and nine soft mottle washes whose hues are **any colour from the seed** — the base sits in the old deep-navy's saturation/darkness band (hsv 0.75–0.95 / 0.09–0.16) and each wash takes the old palette's saturation band with a value scaled off the base so it always reads lighter than the sky — so every galaxy gets its own coloured sky while the washes still glow on screen; the colours come from a second RNG stream seeded from the same seed, leaving the star layout unchanged. About 300 stars (mostly white, a few any hue, some with a sparkle cross). Every star is written modulo the tile and every mottle with all wrapped copies of its centre, so tiling shows no seam. `background.gdshader` still clips it to the galaxy hexagon, and its Parallax2D parent still scrolls it at 1.15× camera speed.

---

## 10. Technical design

- **Engine:** Godot 4.7.2, GDScript, GL Compatibility renderer.
- **Display:** base resolution 1600×900 (1920×1080 ÷ 1.2), stretched with `canvas_items` (aspect `expand`, scale mode `fractional`), so a 1920×1080 window renders everything 20% larger and portrait/wide windows fill the screen without letterboxing. The desktop window is overridden to 1920×1080, and handhelds are locked to landscape. UI elements are sized 2× on top of that: the project's default font size is 32 (double the engine's 16, set via `gui/theme/default_theme_scale=2`), and the HUD controls use doubled sizes and margins in the scenes.

### 10.1 Scripts

| File | Responsibility |
|---|---|
| `scripts/galaxy_generator.gd` | `GalaxyGenerator`: builds one galaxy's data from a seed; `seed_for_galaxy` derives each galaxy's own seed from the one game seed (galaxy 0 uses it unchanged); every system is stamped with its `galaxy_id` |
| `scripts/hex_coords.gd` | `HexCoords`: hex distance, ranges, axial and tile conversion, the fixed six-neighbor direction order `HEX_DIRS`, and the flat-top drawing geometry (`tile_center`, `tile_at_point`, `hex_points`) used by the HexMap |
| `scripts/ship.gd` | `Ship`: one ship's data — id, name, hex, `galaxy_id` (which galaxy its hex and orders live in), fuel, standing order, `hull_type` (the key for the hull graphic) and its `components` loadout (type → count); derived `stat(name)` (catalog value × count per fitted type) and `sight_radius()` (1 + SENSOR); pure data, no scene and no randomness |
| `scripts/component_catalog.gd` | `ComponentCatalog`: loads and caches the component catalog (`data/components.json`) — type → stats it contributes; invalid entries are logged and skipped, a missing or malformed file yields an empty catalog; stat names are free-form uppercase strings |
| `scripts/pathfinding.gd` | `Pathfinder`: pure breadth-first shortest paths over the axial grid; passability is injected as a callable so it has no scene access |
| `scripts/turn_manager.gd` | `TurnManager`: tracks turn phase (input vs resolve), queues and resolves movement orders |
| `src/logic/map_applier.gd` | `GalaxyManager`: generates and holds every galaxy (`galaxy_count`, ids 0..N-1) from the one game seed, tracks the active galaxy and per-galaxy visited/explored flags, and feeds the HexMap; `is_passable_axial` reports which hexes a ship may occupy (in a given galaxy); `update_fleet_sight` computes each galaxy's sight as the union of its own ships' discs, each drawn at that ship's own radius (clamped to ≥ 1) |
| `src/hex_map.gd` | `HexMap`: the unlit holo-table map — hexes, fog of war, visited and order-target overlays, and the per-hex system graphics, all in `_draw`; draws the active galaxy, whose graphics are rebuilt (seeded from that galaxy's own seed) when the active galaxy changes |
| `src/ships/ship_mesh.gd` | `ShipMesh`: the shared hull base — builds the painted albedo and normal maps in a CanvasTexture at `_ready` (facets come from the subclass's `_build_hull`), bobs the ship, turns it smoothly toward its hop (`turn_toward`) and flares its engine glow (`play_thrust`), and exposes `hull_outline()` for the shadow |
| `src/ships/cruiser_mesh.gd` | `CruiserMesh`: the cruiser hull — outline, facets, palette and the three-nozzle engine glow |
| `src/ships/scout_mesh.gd` | `ScoutMesh`: the scout hull — a slim single-nozzle ship with a gold-tinged palette and a dimmer glow |
| `src/ships/ship_shadow.gd` | `ShipShadow`: the fake drop shadow; reads its silhouette from the sibling Hull node so every hull type gets the right shadow |
| `src/starfield_background.gd` | generates the seamless 512×512 starfield background from the active galaxy's seed, and regenerates it when the active galaxy changes |
| `src/world.gd` | the fleet roster and per-ship orders, fuel, selection, clicks, wiring between parts; reads the starting roster from `data/fleet.json` and owns the `HULL_SCENES` table that spawns each ship's hull scene from its `hull_type`; validates each roster entry's `components` loadout; glides ship nodes between hexes after turn resolution (`_animate_hop`) and builds each ship's engine particle trail |
| `data/fleet.json` | the starting fleet roster (name, hex, fuel, and optional hull type, galaxy and `components` loadout per ship) — data, not code; a missing or invalid file logs an error and starts the game with no ships |
| `data/components.json` | the component catalog (type → stats contributed; currently `sensor`: SENSOR 2, MASS 10, `cruiser_engine`: SPEED 1, FUEL_PER_TILE 10, `scout_engine`: SPEED 2, FUEL_PER_TILE 10) — data, not code; a missing or malformed file logs an error and loads with no components |
| `src/background.gdshader` | clips the starfield background to the galaxy hexagon |
| `src/ui/system_info_panel.gd` | info panel |
| `src/ui/ship_info_panel.gd` | ship info panel: pinned top left, the focus ship's name, tile coordinates, fuel gauge, order (`Travel to (x, y)` / `IDLE`) and components line (`Components: sensor ×1` / `Components: none`) |
| `src/ui/fleet_menu.gd` | fleet menu: one row per ship with position and order, selection, ×/Esc to close |

**Determinism:** all randomness that affects a run comes from the galaxy seed, and the prototype's generated art is no exception: the starfield and the per-hex map graphics are derived from the seed (each galaxy's own seed, itself derived from the game seed — section 4.5), so the same seed draws the same galaxies. Pathfinding is deterministic too: the breadth-first search always visits neighbors in the fixed order of `HexCoords.HEX_DIRS`, so the same galaxy and the same order always give the same route.

**Godot 4.7 notes:** the 4.7 line removed the `Mesh2D` node and `LightingMaterial2D`; 2D lighting now works by assigning normal/specular maps through a `CanvasTexture` on any textured CanvasItem, and a `DirectionalLight2D` with `height` 0 shines parallel to the screen (normal maps invisible), which is why the sun sits at `height` 0.6. Per-item light control is by `light_mask` (item) vs `range_item_cull_mask` (light).

### 10.2 Tests

- `tests/test_galaxy_generator.gd` runs headless. It covers generation (including a golden snapshot for seed 42), coordinates, the map, clicks, the info panel, fixed deterministic fuel costs, fog of war (including per-ship sight discs — ships with different sensors see different radii, moving a ship updates only its own disc, and a sensorless ship sees a radius-1 disc), standing orders (distant travel, rejection, cancelling), the fleet (starts, menu, per-ship orders, per-ship passability, the fuel gauge and its components line), the component catalog (loading and malformed entries, the `stats_of` cache, unknown types, a missing file) and ship loadouts (`stat()` aggregation, `sight_radius()`, `speed()` and `fuel_per_tile()` — including base speed 1 and the empty-tank fallback — and `fleet.json` `components` wiring and validation), multiple galaxies (per-galaxy seeds and `galaxy_id` stamping, per-galaxy fog — moving in one galaxy leaves the other's intact — graphics rebuild and ship-node visibility on a galaxy switch, and `_load_fleet` galaxy validation) and pure pathfinding tests (straight lines, detours, unreachable goals, real seed-42 routes).
- **Clicks are pushed in window coordinates.** `push_input` on the root window expects screen (window) pixel positions, but the tile positions the tests compute are canvas coordinates. Under the project's `canvas_items` stretch the two differ — headless runs use a 64×64 window over a 1600×1600 canvas — so `_click_tile` converts the position with the root window's final transform before pushing.
- **Local runs use one Godot process per test.** Run `.\tools\run_tests.ps1` (Godot 4.7.2 from `d:\.godot\bin`). The runner asks the suite for its test list, then starts one headless Godot process per test and prints each test's output under a `==> name` header.
- **Watchdog: every test has a 30-second timeout.** If a test is still running when its time is up, the runner kills the process and prints `TIMEOUT <name> — killed by the watchdog after 30s`; the test counts as failed. Single-process runs (the whole suite, or a golden-snapshot update) carry the same per-test timer inside the harness, which aborts the run at the first timeout.
- **Raising a timeout:** if a test was killed by the watchdog but genuinely needs more than 30 seconds, a contributor may give it a longer timeout: add `"<test name>": <seconds>` to the `TEST_TIMEOUTS` table at the top of `tests/test_galaxy_generator.gd`, with a comment explaining why. The runner reads the per-test timeouts from that table via the suite's `-- --list` output, so the table is the single source of truth.
- GitHub Actions runs the full suite with Godot 4.7.2 on every pull request and every push to `master`.
- **Script errors fail the test.** A Godot `SCRIPT ERROR` aborts the test mid-way, so the remaining checks never run. The runner therefore counts a test as failed when its process logs a `SCRIPT ERROR`, even when every check that did run passed and the process exited 0 — it prints `FAIL <name> - N script error(s) in the test output`. This stops a test written against a deleted or renamed API from passing vacuously (a test that aborts before its checks would otherwise count as passed).
- The suite was rewritten against the `HexMap` and context-menu order interface (the prototype replaced the TileMap plumbing and the Move To button it had asserted on), and it passes on CI.

Code leftovers to clean up are listed in section 11.

---

## 11. Known issues

Found while writing this document. Each needs a fix or a decision.

### 11.1 Gameplay
1. **Runs never end.** Fuel can go below 0 with no effect, there's no goal, and there's no way back to the title screen. (Open questions 1–3.)
2. **Resources and danger do nothing.** Star systems have resources and a danger level, shown in the info panel, but nothing uses them. (Open questions 4–5.)
3. **Nebulae and asteroid fields have little effect.** Asteroid fields now block movement — their hexes are impassable and routes go around them (section 5) — but they still have no contents, and nebulae are still just empty, passable hexes. (Open question 6.)
4. **Regions have no effect.** The "star-rich" and "frontier" region rules almost never apply. Region noise is sampled at `pos * 0.1` on top of `FastNoiseLite`'s default frequency of 0.01, so it barely varies across the galaxy, and nearly every hex lands in the mixed region. (Open question 8.)
5. **Galaxy size varies.** 95% empty is an average. Each galaxy has between about 20 and 59 occupied hexes, depending on the seed. (Open question 10.)
6. **Names can repeat.** There are 80 possible star-system names, so two systems in one galaxy can share a name.

### 11.2 Presentation
7. **Map icons (resolved by the prototype).** The old icon sprites are no longer on the map; the HexMap draws a distinct procedural graphic per type (section 9.5). What remains is final art (section 9.4).
8. **All media is placeholder.** See section 9.4.

### 11.3 Code
9. **Zoom action names are reversed.** Mouse-wheel zoom works, but `zoom_in` is bound to wheel-down and zooms out, and `zoom_out` is bound to wheel-up and zooms in. Swap the bindings or the names.
10. **Unused code.** `src/logic/vertSim.gd` is an empty stub. `src/player.gd` is no longer attached to any scene (the prototype's ship is the cruiser, section 9.5) and can be deleted outright, along with its unused `fuel` variable and commented-out platformer code.
11. **Unused files.**
    - `heic1411a.jpg` and `planets.png` aren't used by any scene.
    - `derelicts.png` and `showstuff.png` are in the TileSet but never placed on the map.
    - The prototype left `gfx/shrimp.png`, `gfx/background2.jpg` and `src/world.gdshader` unreferenced.
    - `docs/llm/` holds a chat log about GitHub automation, unrelated to the game.

---

## 12. Proposed roadmap

A suggested order, each step building on the last:

1. **Make it a game.**
   - **Fail state:** running out of fuel ends the run. Show a game-over screen with the number of systems found.
   - **Fuel pickups:** visiting a star system collects its fuel resource.
   - **Return to title.**
2. **Give the map meaning.**
   - **Icons:** fix the icon mismatch.
   - **Nebulae:** block or shorten sight.
   - **Asteroid fields:** cost extra fuel to cross.
   - **Danger level:** gives a chance of losing fuel or other resources on arrival.
3. **A goal.** Choose one, for example:
   - **Destination:** reach a beacon hidden in the galaxy.
   - **Survey:** visit N habitable worlds.
   - **Endurance:** survive as many jumps as possible (score attack).
4. **Resources and the ship.** Collect water, food, minerals, helium-3 and ice, and spend them on ship upgrades such as sight radius, tank size or jump cost.
5. **Seeds and runs.**
   - **Seed choice:** enter a seed, or pick a random one on the title screen.
   - **Seed display:** show the seed in the HUD so runs can be shared.
   - **Saves:** optionally save and load.
6. **New media.** Replace all placeholder artwork, sound and music (section 9.4) — including the prototype's procedural art (section 9.5): ship, map graphics, background, title art, a UI theme in the project palette, music, and sound effects. Add planet art to the info panel and a legend for map icons.

---

## 13. Open questions

These are design decisions to make; the code doesn't answer them yet.

1. **Win condition:** what is the player trying to do? (Section 12, step 3.)
2. **Empty tank:** what happens at 0 fuel? Game over, drifting, or a rescue at a cost?
3. **Refuelling:** how does the player get fuel? From the fuel resource in star systems, by trading, or something else?
4. **Resources:** what are water, food, minerals, helium-3 and ice for?
5. **Danger level:** what does danger 0–5 do?
6. **Nebulae and asteroid fields:** what do they do in play? Asteroid fields are answered for now — they block movement (section 5). Nebulae remain open: they are passable and have no other effect yet.
7. **Derelicts:** the art exists. Are derelicts a separate hex type to discover?
8. **Regions:** should star-rich and frontier regions actually cluster systems? That needs the noise fixed, and it changes the type mix.
9. **Seeds:** fixed (42), random each run, or chosen by the player?
10. **Density:** should every galaxy have exactly the same number of systems, or is the current 20–59 range fine?
11. **Sight radius:** answered for now — sight is per ship, 1 + SENSOR from its fitted components (sections 5 and 7), and sensors are upgradeable in principle (more sensors = wider disc). Open: should the radius be capped, and should nebulae shorten it (section 7)?
12. **The world's story:** who is the space avatar, and what is "ISU-6"? The setting isn't written down anywhere in the project.
13. **Fleet growth:** how does the fleet grow past the two starting ships? The data structures already support more than two, but acquisition mechanics (buying, rescuing, building) are out of scope for the current round.
14. **Travel between galaxies:** how do ships cross — gates, special hexes, a fuel cost? And should galaxies differ in size or shape, or keep the shared radius-15 hexagon? The game now generates two galaxies and the fleet starts split between them (section 4.5), but nothing connects them yet.
15. **Stats beyond SENSOR:** MASS is in the component catalog but does nothing yet. How should it wire in — fuel cost driven by engine mass, a per-ship power budget that components draw from, life support? (Section 5.)
16. **Component swapping:** how do players fit, swap or remove components — at star systems, at stations, or never? There is no loadout-editing UI; loadouts are set only in `data/fleet.json`.
17. **Per-instance component state:** components are currently anonymous counts. Damage, levels or unique named components would need per-instance state, which the data model doesn't have yet.
