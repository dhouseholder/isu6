# ISU-6 ("Space Shrimp") — Game Design Document

| | |
|---|---|
| **Working title** | ISU-6, also called *Space Shrimp* (from the title card) |
| **Studio** | Vengde Soft |
| **Status** | Tech demo: exploration prototype, not yet a full game loop |
| **Engine** | Godot 4.7.2 (GL Compatibility renderer) |
| **Platform** | PC (Windows configured), Android (export presets) |
| **Document date** | 2026-11-30 |

**How to read this document.** Each section says what is **implemented** today, taken from the code. Anything marked **Proposed** is a design suggestion, not a decision. Section 11 lists known issues, and section 13 lists the open questions that need a decision before the game can be called complete.

---

## 1. Overview

### 1.1 Concept
The player pilots a small ship, drawn as a space shrimp, across a procedurally generated hex-grid galaxy. Most of the galaxy is empty space. The player can only see a few hexes around the ship, and every jump costs fuel, so exploring is a series of choices about where to spend a limited budget.

### 1.2 Current state
The demo supports:
- starting a game from a title screen
- moving around a 721-hex galaxy generated from a seed
- **controlling a fleet of ships** (two at start) — select a ship, give it orders; each has its own fuel tank
- **turn-based movement** — set a standing order for any hex; each turn the ship moves one hex along the shortest route to it
- spending fuel on each jump
- uncovering the map through fog of war
- inspecting nearby systems in an info panel

There is no goal, no way to fail, and no use for the resources systems carry yet.

### 1.3 Design pillars (Proposed)
1. **Exploration under scarcity.** Each jump costs fuel, and the player sees only 3 hexes ahead. Every move is a decision.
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

1. **Look.** Everything within 3 hexes of any of the player's ships is visible.
2. **Inspect.** Click a visible hex to see its system in the info panel.
3. **Set an order.** Pick a ship in the **Fleet** menu, then click the **Move To** button and click any hex in the galaxy as that ship's destination. The destination is highlighted in yellow. Asteroid fields, hexes occupied by another ship, and hexes with no route are rejected.
4. **End turn.** Press the **End Turn** button to advance the turn. Each ship with a standing order moves one hex along its own shortest path to its ordered destination, in id order, and each order carries on until that ship arrives.
5. **Pay.** Each jump costs 1–11 fuel from that ship's tank.
6. **Reveal.** The view follows the selected ship; hexes left behind stay remembered on the map.

**Proposed:** the loop needs a reason to jump and a way to recover fuel. For example, a star system's fuel resource could refill the tank when visited, which turns exploration into a route-planning puzzle between fuel stops. See section 13.

---

## 4. The galaxy

### 4.1 Shape and coordinates
- A hexagon of radius 15 hexes around the centre, **721 hexes** in total.
- The generator works in axial hex coordinates. The map uses Godot's flat-top "odd-q" tile layout. `scripts/hex_coords.gd` converts between them and holds all hex math.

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

---

## 5. Fleet and movement

**Implemented** (`src/world.gd`, `scripts/ship.gd`, `scripts/turn_manager.gd`, `scripts/pathfinding.gd`):
- **Ships:** each ship is a `Ship` (id, name, hex, fuel, standing order in `scripts/ship.gd`) drawn as a shrimp sprite (`gfx/shrimp.png`, 32×32). The world owns the roster and spawns one scene node per ship.
- **Start:** the fleet starts with two ships, five hexes apart: ship 1 on map cell (10, 5) (axial (10, 0)) and ship 2 on map cell (12, 1) (axial (12, −5)). Both starts count as visited.
- **Selection:** the player selects which ship to give orders to in the **Fleet** menu (section 8). With no ship selected, **Move To** is disabled and the fuel bar is hidden.
- **Standing orders:** orders are per ship. Instead of one adjacent move per turn, the player sets a standing order for the selected ship: click the **Move To** button, then click any hex in the galaxy. The order persists across turns — on each turn the ship moves one hex along the shortest path to its destination, until it arrives and the order completes.
- **One ship per hex:** a hex occupied by another ship is impassable to the player's ships, so two ships can never share a hex, and an order to an occupied hex is rejected. A ship's own hex stays passable to itself.
- **Pathfinding:** each ship's route is recomputed at the start of every turn by breadth-first search (`Pathfinder.find_path` in `scripts/pathfinding.gd`), all hops cost 1, in ship id order. Routes are recomputed per ship, so a ship stalled behind a ship that just moved proceeds the following turn. Asteroid fields are impassable, so routes go around them; empty space, star systems and nebulae are passable.
- **Rejected orders:** a destination that is off the galaxy, an asteroid field, occupied by another ship, or has no route is rejected at order time with a message, and the selection exits. The galaxy is static, so "no route" is permanent.
- **Fuel:** each one-hex jump still costs 2d6−1 (1–11) from the seeded dice, out of that ship's own tank (section 6).
- **Limits:** a ship can only move onto passable galaxy hexes, so it can't leave the galaxy.
- **Camera:** follows the last selected ship smoothly (the first ship before any selection). Deselecting a ship does not move the camera; it keeps the focus until a different ship is selected in the fleet menu. The mouse wheel zooms.

---

## 6. Fuel

**Implemented:**
- **Starting fuel:** 200 per ship. Placing the fleet at its starts is free.
- **Jump cost:** two six-sided dice minus one, so 1–11 fuel per jump, about 6 on average. A full tank covers about 33 jumps.
- **Seeded dice:** the dice use their own random stream, seeded from the galaxy seed, shared by the whole fleet and rolled in ship id order when a jump happens. The same seed and the same moves always cost the same fuel; ships that don't move roll nothing.
- **HUD:** a bar in the top-left corner shows the selected ship's fuel left as a percentage of its 200; it is hidden while no ship is selected.

**Missing:**
- **Empty tank:** nothing happens at 0. The ship keeps moving and fuel goes negative.
- **Refuelling:** there's no way to refuel.

---

## 7. Fog of war and knowledge

**Implemented** (`src/logic/map_applier.gd`, `src/world.gdshader`):

| State | Meaning | Map shows |
|---|---|---|
| Visible | within 3 hexes of any ship now (the union of all ships' discs) | full colour |
| Seen | in sight at some point, remembered | dimmed, with system icons still shown |
| Unseen | never in sight | dark fog with a faint grid line, so the galaxy's shape shows |

- **Flags:** each system has two. *Explored* means the system has been seen. *Visited* means a ship has been on its hex.
- **Visited hexes** get a green outline on the map.
- **Tuning:** the fog's colour, how much remembered hexes are dimmed, and how much grid shows through are settings on the map material (`fog_color`, `seen_dim`, `unseen_outline_strength`).

**Proposed:** nebulae could block or shorten sight. That would give nebulae a gameplay role (section 13).

---

## 8. Interface

**Implemented:**
- **Fuel bar** (top left, 240×100): the last selected ship's fuel as a percentage of 200. It stays visible after a ship is deselected; it is hidden only before any ship has been selected.
- **End Turn button** (bottom left): press to advance the turn; each ship with an active standing order moves one hex along it.
- **Move To / Cancel button** (bottom left, next to End Turn): drives the standing-order state machine for the selected ship, and is disabled until a ship is selected.
  - No order, not selecting: the label is **Move To**. Press to enter destination selection; the label becomes **Cancel**.
  - Selecting: the label is **Cancel**. Click any galaxy hex to set it as the ordered destination, or press the button to abort the selection.
  - Order active, not selecting: the label is **Cancel**. Press to clear the order and its highlight.
  - The ordered destination is highlighted in yellow for the life of the order.
- **Fleet button** (bottom left, above the End Turn button) and the **Fleet menu** (`src/ui/fleet_menu.tscn`): the menu lists one row per ship with its name, tile position and current order, each with a **Select** button; the selected ship's row is marked. Selecting a row makes that ship the one the player orders and closes the menu; it also closes with its × button or Esc. The **Fleet** button reopens it.
- **HUD layout:** the End Turn (200×60) and Move To (120×60) buttons sit in a row, and the Fleet (120×60) button sits above the End Turn button. All are scene nodes in `src/world.tscn`, anchored to the bottom-left corner so they stay pinned to the corner at any window size. The fuel bar sits 240×100 in the top left, and the system info panel is 560px wide in the top right.
- **Order label** (above the button row): shows the selected ship's order's destination and the remaining distance in hexes; empty when the selected ship has no order. The label and the yellow highlight both track the selected ship.
- **Clicking a system deselects the current ship**, so inspecting the map takes the controls off the ship until one is picked again. The camera and fuel gauge keep the focus on that ship regardless.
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
| `stars.png` | black hole, stars of several colours and sizes | map icons |
| `shrimp.png` | the ship | player |
| `derelicts.png` | stations, satellites, debris, asteroid clusters | in the TileSet; not placed on the map |
| `planets.png` | rocky, lava, ice, earth-like and gas-giant planets, purple clouds | not used yet |
| `showstuff.png` | 1024×1024 sheet | in the TileSet; not placed on the map |
| `background2.jpg` | deep-space background | world background, cropped to the galaxy |

- **Mismatched icons:** the map icons don't match the system types. Nebulae show the **black hole** sprite, and asteroid fields show a **blue-white star**.
- **Proposed fix:** the new artwork (section 9.4) should give each hex type its own icon. Until then, the asteroid clusters in `derelicts.png` and the purple clouds in `planets.png` could stand in for asteroid fields and nebulae.

### 9.3 Audio
- **Title screen:** `audiocopper-dark-571483.mp3`.
- **World:** `mmaudio-the-chase-begins-512528.mp3`.
- No sound effects yet. All music is placeholder, and the finished game needs new music and sound effects (section 9.4).

### 9.4 Media status: all placeholder, to be replaced
All current media is **royalty-free placeholder material**, used to build and test the demo. The finished game needs **all new artwork, sound effects and music**. None of the current files are meant to ship.

What has to be replaced:

| Area | Current placeholder | Needed |
|---|---|---|
| Ship | `shrimp.png` | player ship sprite (and any animation) |
| Map icons | `stars.png` | an icon for each hex type: star system, nebula, asteroid field, and any new types such as derelicts |
| Background | `background2.jpg` | space background for the galaxy |
| Other sheets | `derelicts.png`, `planets.png`, `showstuff.png`, `heic1411a.jpg` | as needed by new features (e.g. planet art in the info panel) |
| Title screen | `ISU-6-Tech-Demo-aka-SPACE-SHRI-7-30-2026.jpg` | title art and logo |
| UI | Godot's default theme | a theme in the project palette (section 9.1) for the HUD, info panel and menus |
| Music | `audiocopper-dark-571483.mp3`, `mmaudio-the-chase-begins-512528.mp3` | title and exploration music |
| Sound effects | none | jumps, clicks, panel open and close, low fuel, game over |

The title card currently reads *"Property of Vengde Soft — Not for Distribution"*.

---

## 10. Technical design

- **Engine:** Godot 4.7.2, GDScript, GL Compatibility renderer.
- **Display:** base resolution 1600×900 (1920×1080 ÷ 1.2), stretched with `canvas_items` (aspect `expand`, scale mode `fractional`), so a 1920×1080 window renders everything 20% larger and portrait/wide windows fill the screen without letterboxing. The desktop window is overridden to 1920×1080, and handhelds are locked to landscape. UI elements are sized 2× on top of that: the project's default font size is 32 (double the engine's 16, set via `gui/theme/default_theme_scale=2`), and the HUD controls use doubled sizes and margins in the scenes.

### 10.1 Scripts

| File | Responsibility |
|---|---|
| `scripts/galaxy_generator.gd` | `GalaxyGenerator`: builds the galaxy data from a seed |
| `scripts/hex_coords.gd` | `HexCoords`: hex distance, ranges, axial and tile conversion, and the fixed six-neighbor direction order `HEX_DIRS` |
| `scripts/ship.gd` | `Ship`: one ship's data — id, name, hex, fuel and standing order; pure data, no scene and no randomness |
| `scripts/pathfinding.gd` | `Pathfinder`: pure breadth-first shortest paths over the axial grid; passability is injected as a callable so it has no scene access |
| `scripts/turn_manager.gd` | `TurnManager`: tracks turn phase (input vs resolve), queues and resolves movement orders |
| `src/logic/map_applier.gd` | `GalaxyManager`: paints tiles, tracks visited and sight, feeds the map shader; `is_passable_axial` reports which hexes a ship may occupy; `update_fleet_sight` computes the fleet's union sight (visible = within 3 hexes of any ship) |
| `src/world.gd` | the fleet roster and per-ship orders, fuel, selection, clicks, wiring between parts |
| `src/world.gdshader` | hex outlines, hover, visited outlines, fog of war |
| `src/background.gdshader` | background crop to the galaxy hexagon |
| `src/ui/system_info_panel.gd` | info panel |
| `src/ui/fleet_menu.gd` | fleet menu: one row per ship with position and order, selection, ×/Esc to close |

**Determinism:** all randomness that affects a run comes from the galaxy seed. Pathfinding is deterministic too: the breadth-first search always visits neighbors in the fixed order of `HexCoords.HEX_DIRS`, so the same galaxy and the same order always give the same route.

### 10.2 Tests

- `tests/test_galaxy_generator.gd` runs headless. It covers generation (including a golden snapshot for seed 42), coordinates, the map, clicks, the info panel, fuel, fog of war, standing orders (distant travel, rejection, cancelling), the fleet (starts, menu, per-ship orders, per-ship passability, the fuel gauge) and pure pathfinding tests (straight lines, detours, unreachable goals, real seed-42 routes).
- **Clicks are pushed in window coordinates.** `push_input` on the root window expects screen (window) pixel positions, but the tile positions the tests compute are canvas coordinates. Under the project's `canvas_items` stretch the two differ — headless runs use a 64×64 window over a 1600×1600 canvas — so `_click_tile` converts the position with the root window's final transform before pushing.
- **Local runs use one Godot process per test.** Run `.\tools\run_tests.ps1` (Godot 4.7.2 from `d:\.godot\bin`). The runner asks the suite for its test list, then starts one headless Godot process per test and prints each test's output under a `==> name` header.
- **Watchdog: every test has a 30-second timeout.** If a test is still running when its time is up, the runner kills the process and prints `TIMEOUT <name> — killed by the watchdog after 30s`; the test counts as failed. Single-process runs (the whole suite, or a golden-snapshot update) carry the same per-test timer inside the harness, which aborts the run at the first timeout.
- **Raising a timeout:** if a test was killed by the watchdog but genuinely needs more than 30 seconds, a contributor may give it a longer timeout: add `"<test name>": <seconds>` to the `TEST_TIMEOUTS` table at the top of `tests/test_galaxy_generator.gd`, with a comment explaining why. The runner reads the per-test timeouts from that table via the suite's `-- --list` output, so the table is the single source of truth.
- GitHub Actions runs the full suite with Godot 4.7.2 on every pull request and every push to `master`.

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
7. **Map icons don't match the system types.** Nebulae show a black-hole sprite and asteroid fields show a blue-white star; only star systems use a star. New artwork (section 9.4) should give each type its own icon.
8. **All media is placeholder.** See section 9.4.

### 11.3 Code
9. **Zoom action names are reversed.** Mouse-wheel zoom works, but `zoom_in` is bound to wheel-down and zooms out, and `zoom_out` is bound to wheel-up and zooms in. Swap the bindings or the names.
10. **Unused code.** `src/logic/vertSim.gd` is an empty stub, and `src/player.gd` has an unused `fuel` variable and commented-out platformer code.
11. **Unused files.**
    - `heic1411a.jpg` and `planets.png` aren't used by any scene.
    - `derelicts.png` and `showstuff.png` are in the TileSet but never placed on the map.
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
6. **New media.** Replace all placeholder artwork, sound and music (section 9.4): ship, map icons, background, title art, a UI theme in the project palette, music, and sound effects. Add planet art to the info panel and a legend for map icons.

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
11. **Sight:** should sight radius stay fixed at 3, or be upgradeable?
12. **The world's story:** who is the shrimp, and what is "ISU-6"? The setting isn't written down anywhere in the project.
13. **Fleet growth:** how does the fleet grow past the two starting ships? The data structures already support more than two, but acquisition mechanics (buying, rescuing, building) are out of scope for the current round.
