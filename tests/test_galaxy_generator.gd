# Tests for the galaxy procgen, the map applier and the world scene. They
# started as characterization tests pinning existing behavior; the golden
# snapshot still proves refactors leave the generated galaxy unchanged.
#
# Run locally with the per-test runner: one Godot 4.7.2 process per test,
# each with a 30-second watchdog that kills the process and reports
# `TIMEOUT <name> — killed by the watchdog after 30s`:
#   .\tools\run_tests.ps1
#
# Direct Godot invocation (from the project folder). Import first so new
# class_name scripts are registered (opening the editor does the same):
#   <godot_console.exe> --headless --path . --import
# Full suite in a single process (the harness carries the same
# 30-second-per-test watchdog built in):
#   <godot_console.exe> --headless --path . -s res://tests/test_galaxy_generator.gd
# List the tests as `name<TAB>timeout` lines (machine output; the runner uses it):
#   <godot_console.exe> --headless --path . -s res://tests/test_galaxy_generator.gd -- --list
# Run a single test by its index in the `-- --list` output (used by the runner;
# in this mode the runner owns the watchdog and kills the process, so there is
# no built-in timer):
#   <godot_console.exe> --headless --path . -s res://tests/test_galaxy_generator.gd -- --only-index 3
# Regenerate the golden snapshot (only when a change is intentional):
#   <godot_console.exe> --headless --path . -s res://tests/test_galaxy_generator.gd -- --update-golden
extends SceneTree

const Gen := preload("res://scripts/galaxy_generator.gd")
const Applier := preload("res://src/logic/map_applier.gd")

const GOLDEN_PATH := "res://tests/golden/galaxy_seed42.txt"
const GALAXY_SEED := 42
const EXPECTED_HEX_COUNT := 721  # 3*R*(R+1)+1 for R = 15

# Every test must finish within DEFAULT_TEST_TIMEOUT seconds; the per-test
# watchdog (tools/run_tests.ps1, and this file in single-process runs) kills
# the test that runs longer. A test that genuinely needs more time gets an
# entry in TEST_TIMEOUTS with a comment explaining why.
const DEFAULT_TEST_TIMEOUT := 30.0
const TEST_TIMEOUTS := {
	# "example test": 60.0,
}

const PREFIXES := ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta", "Eta", "Theta", "Iota", "Kappa"]
const SUFFIXES := ["Prime", "Minor", "Major", "Secundus", "Tertius", "IV", "V", "VI"]
const SYSTEM_KEYS := ["position", "type", "name", "planet_type", "resources", "danger_level", "explored", "visited"]

var _passed := 0
var _failed := 0
var _current := ""
var _mode := "full"  # "full" runs every test; "only" runs one (--only-index)
var _timed_out := false
var _watchdog_gen := 0  # bumped per armed watchdog; makes stale timers no-ops


# _initialize (not _init) so the scene tree is running and tests can await frames.
func _initialize() -> void:
	var user_args := OS.get_cmdline_user_args()
	var update_golden := "--update-golden" in user_args
	var tests := _tests(update_golden)
	if "--list" in user_args:
		# Machine output for tools/run_tests.ps1: one `name<TAB>timeout` line per test.
		for t in tests:
			print("%s\t%.1f" % [t[0], _timeout_for(String(t[0]))])
		quit(0)
		return
	for i in user_args.size():
		if user_args[i] == "--only-index" and i + 1 < user_args.size():
			var idx := int(user_args[i + 1])
			if idx < 0 or idx >= tests.size():
				printerr("--only-index %d out of range (0..%d)" % [idx, tests.size() - 1])
				quit(1)
				return
			# In this mode tools/run_tests.ps1 owns the watchdog and kills the
			# process, so _run() does not arm its own timer.
			_mode = "only"
			await _run(String(tests[idx][0]), tests[idx][1])
			# No summary line: the runner aggregates the per-test results.
			quit(1 if _failed > 0 else 0)
			return
	for t in tests:
		await _run(String(t[0]), t[1])
	print("\n%d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


## All the tests, in run order: `[name, callable]` pairs.
func _tests(update_golden: bool) -> Array:
	return [
		["hex distance", _test_hex_distance],
		["cells_in_radius order and count", _test_cells_in_radius],
		["galaxy shape", _test_galaxy_shape],
		["system schema", _test_system_schema],
		["non-star systems are blank", _test_non_star_systems],
		["star system contents", _test_star_systems],
		["galaxy is 95% empty, mix kept", _test_type_distribution],
		["galaxy seed determines output", _test_seed_determines_output],
		["same seed reproduces across instances and calls", _test_seed_reproducible],
		["golden snapshot (seed 42)", _test_golden.bind(update_golden)],
		["applier has a tile for every system type", _test_tile_for_every_type],
		["applier tile mapping", _test_tile_mapping],
		["applier places every hex", _test_applier_places_tiles],
		["applier stores generated galaxy", _test_applier_stores_galaxy],
		["get_system_at lookups", _test_get_system_at],
		["axial/tile conversion round-trips", _test_coord_round_trip],
		["axial neighbors are Godot tile neighbors", _test_axial_neighbors_match_tileset],
		["world.gd standing order travels a distant hex", _test_standing_order_travels_distant_hex],
		["world: order to an asteroid field is rejected", _test_order_rejected_on_asteroid_field],
		["world: order to an unreachable hex is rejected", _test_order_rejected_when_no_route],
		["world: Move To/Cancel button state machine", _test_move_button_cancels],
		["world: map cells are exactly the galaxy", _test_world_cells_match_galaxy],
		["world: background clip matches the galaxy", _test_background_clip_synced],
		["world: clicking a tile selects its system", _test_world_click_selects_system],
		["info panel: star system details", _test_panel_star_system],
		["info panel: non-star system", _test_panel_non_star],
		["info panel: closes with button and Esc", _test_panel_closes],
		["world: clicking a tile opens the info panel", _test_world_click_opens_panel],
		["mark_visited sets flags and signals once", _test_mark_visited],
		["world: start and moves mark hexes visited", _test_world_marks_visited],
		["world: open panel updates when its hex is visited", _test_panel_updates_on_visit],
		["cell state texture marks exactly the visited cells", _test_visited_texture],
		["world: map shader gets the visited texture", _test_world_visited_outline_synced],
		["world: fuel costs repeat for the same seed", _test_fuel_repeats_for_seed],
		["world: fuel costs differ for another seed", _test_fuel_differs_by_seed],
		["sight: radius 3 is visible, the rest unseen", _test_sight_initial],
		["sight: hexes left behind stay seen", _test_sight_remembers],
		["sight: only visible systems can be selected", _test_sight_gates_clicks],
		["sight: panel closes when its system leaves sight", _test_sight_closes_panel],
		["sight: map shader gets the fog state", _test_sight_fog_on_map],
		["fleet: two ships start on distinct passable hexes", _test_fleet_roster_starts],
		["fleet: menu opens, lists the ships, closes on selection and Esc", _test_fleet_menu],
		["fleet: selecting a ship re-targets orders", _test_fleet_selection_retargets_orders],
		["fleet: fuel gauge keeps the last selected ship's tank", _test_fleet_fuel_gauge],
		["fleet: order display follows the selected ship", _test_fleet_order_display_follows_selection],
		["fleet: ordering to another ship's hex is rejected", _test_fleet_order_to_occupied_hex_rejected],
		["fleet: hexes are blocked for the other ships only", _test_fleet_passability],
		["fleet: a ship's trip executes over multiple turns", _test_fleet_ship2_trip],
		["fleet: clicking a system deselects the ship", _test_fleet_click_deselects],
		["pathfinder: straight line, determinism, start == goal", _test_path_straight_line],
		["pathfinder: detours around blocked hexes", _test_path_detour],
		["pathfinder: impassable and enclosed goals give null", _test_path_unreachable],
		["pathfinder: real galaxy paths avoid asteroid fields", _test_path_real_galaxy],
	]


func _timeout_for(name: String) -> float:
	return float(TEST_TIMEOUTS.get(name, DEFAULT_TEST_TIMEOUT))


# ---------------------------------------------------------------- harness

func _run(name: String, fn: Callable) -> void:
	_current = name
	var before := _failed
	if _mode == "full":
		# Watchdog: in a single-process run a hung test can't be skipped (a
		# hung coroutine never resumes), so a timeout aborts the whole suite.
		# In --only-index mode tools/run_tests.ps1 owns the watchdog and kills
		# the process, so there is no timer here.
		_timed_out = false
		# SceneTreeTimer has no kill(), so a finished test can't cancel its
		# watchdog; bumping the generation makes the timer's late timeout a
		# no-op instead of aborting the suite.
		_watchdog_gen += 1
		var gen := _watchdog_gen
		var watchdog := create_timer(_timeout_for(name))
		watchdog.timeout.connect(_test_timed_out.bind(name, gen))
		await fn.call()
		if _timed_out:
			return
	else:
		await fn.call()
	if _failed == before:
		_passed += 1
		print("PASS  ", name)


func _test_timed_out(name: String, gen: int) -> void:
	if gen != _watchdog_gen:
		return  # this test already finished; its watchdog is stale
	_timed_out = true
	_failed += 1
	printerr("TIMEOUT  %s: still running after %.0fs; aborting the suite" % [name, _timeout_for(name)])
	print("\n%d passed, %d failed (aborted by the watchdog)" % [_passed, _failed])
	quit(1)


func _check(cond: bool, msg: String) -> bool:
	if not cond:
		_failed += 1
		printerr("FAIL  %s: %s" % [_current, msg])
	return cond


func _make_galaxy(galaxy_seed: int = GALAXY_SEED) -> Dictionary:
	return Gen.new().generate_galaxy(galaxy_seed)


# ---------------------------------------------------------------- generator

func _test_hex_distance() -> void:
	var cases := [
		[0, 0, 0, 0, 0],
		[0, 0, 1, 0, 1],
		[0, 0, 0, 1, 1],
		[0, 0, 1, -1, 1],
		[0, 0, 2, -1, 2],
		[0, 0, 15, 0, 15],
		[0, 0, -15, 15, 15],
		[0, 0, 8, 8, 16],
		[3, -2, -1, 4, 6],
	]
	for c in cases:
		var d := HexCoords.distance(Vector2i(c[0], c[1]), Vector2i(c[2], c[3]))
		if not _check(d == c[4], "distance((%d,%d), (%d,%d)) = %d, expected %d" % [c[0], c[1], c[2], c[3], d, c[4]]):
			return


func _test_galaxy_shape() -> void:
	var result := _make_galaxy()
	_check(result.keys().size() == 2 and result.has("systems") and result.has("seed"), "result keys: %s" % [result.keys()])
	_check(result["seed"] == GALAXY_SEED, "seed echoed back as %s" % [result["seed"]])
	var systems: Dictionary = result["systems"]
	_check(systems.size() == EXPECTED_HEX_COUNT, "hex count %d, expected %d" % [systems.size(), EXPECTED_HEX_COUNT])
	for pos in systems.keys():
		if not _check(pos is Vector2i, "key %s is not Vector2i" % [pos]):
			return
		if not _check(HexCoords.distance(Vector2i.ZERO, pos) <= Gen.HEX_RADIUS, "key %s outside radius" % [pos]):
			return


func _test_system_schema() -> void:
	var systems: Dictionary = _make_galaxy()["systems"]
	for pos in systems:
		var s: Dictionary = systems[pos]
		var keys := s.keys()
		keys.sort()
		var expected := SYSTEM_KEYS.duplicate()
		expected.sort()
		if not _check(keys == expected, "%s keys %s" % [pos, keys]):
			return
		if not _check(s.position == pos, "%s position field is %s" % [pos, s.position]):
			return
		if not _check(s.type in Gen.SystemType.values(), "%s bad type %s" % [pos, s.type]):
			return
		if not _check(s.explored == false and s.visited == false, "%s explored/visited not false" % [pos]):
			return


func _test_non_star_systems() -> void:
	var systems: Dictionary = _make_galaxy()["systems"]
	for pos in systems:
		var s: Dictionary = systems[pos]
		if s.type == Gen.SystemType.STAR_SYSTEM:
			continue
		var ok: bool = s.name == "" and s.planet_type == Gen.PlanetType.MOON \
			and s.resources.is_empty() and s.danger_level == 0
		if not _check(ok, "%s non-star system has content: %s" % [pos, s]):
			return


func _test_star_systems() -> void:
	var allowed := {
		Gen.PlanetType.HABITABLE: {"water": [10, 50], "food": [5, 25]},
		Gen.PlanetType.DESERT: {"minerals": [15, 40]},
		Gen.PlanetType.GAS_GIANT: {"helium_3": [20, 60]},
		Gen.PlanetType.ICE_WORLD: {"ice": [15, 45]},
	}
	var systems: Dictionary = _make_galaxy()["systems"]
	var stars := 0
	for pos in systems:
		var s: Dictionary = systems[pos]
		if s.type != Gen.SystemType.STAR_SYSTEM:
			continue
		stars += 1
		var parts: PackedStringArray = s.name.split(" ")
		if not _check(parts.size() == 2 and parts[0] in PREFIXES and parts[1] in SUFFIXES, "%s bad name '%s'" % [pos, s.name]):
			return
		if not _check(s.planet_type in allowed, "%s star has planet_type %s" % [pos, s.planet_type]):
			return
		if not _check(s.danger_level >= 0 and s.danger_level <= 5, "%s danger %s" % [pos, s.danger_level]):
			return
		var ranges: Dictionary = allowed[s.planet_type].duplicate()
		ranges["fuel"] = [5, 20]
		var seen := []
		for res in s.resources:
			if not _check(res.keys().size() == 2 and res.type in ranges, "%s bad resource %s for planet %s" % [pos, res, s.planet_type]):
				return
			var r: Array = ranges[res.type]
			if not _check(res.amount >= r[0] and res.amount <= r[1], "%s %s amount %s outside %s" % [pos, res.type, res.amount, r]):
				return
			if not _check(not (res.type in seen), "%s duplicate resource %s" % [pos, res.type]):
				return
			seen.append(res.type)
		# fuel, when present, is always appended last
		if "fuel" in seen:
			if not _check(seen[-1] == "fuel", "%s fuel not last: %s" % [pos, seen]):
				return
	_check(stars > 0, "no star systems generated at all")


func _test_type_distribution() -> void:
	# Over many seeds the galaxy is 95% empty space (GalaxyGenerator.OCCUPIED_SHARE),
	# and the occupied hexes keep the 2:1:1 mix of star systems, nebulae and
	# asteroid fields. Loose bounds; the golden test pins exact output.
	var counts := {}
	for t in Gen.SystemType.values():
		counts[t] = 0
	var seeds := 40
	for i in seeds:
		var systems: Dictionary = _make_galaxy(100 + i)["systems"]
		for pos in systems:
			counts[systems[pos].type] += 1
	var total := float(EXPECTED_HEX_COUNT * seeds)
	var empty_share: float = counts[Gen.SystemType.EMPTY] / total
	_check(empty_share > 0.94 and empty_share < 0.96, "empty share %.4f, expected about 0.95" % empty_share)
	for t in [Gen.SystemType.STAR_SYSTEM, Gen.SystemType.NEBULA, Gen.SystemType.ASTEROID_FIELD]:
		_check(counts[t] > 0, "no %s in %d galaxies" % [Gen.SystemType.keys()[t], seeds])
	var stars_per_nebula: float = float(counts[Gen.SystemType.STAR_SYSTEM]) / max(1, counts[Gen.SystemType.NEBULA])
	_check(stars_per_nebula > 1.5 and stars_per_nebula < 2.5, "%.2f star systems per nebula, expected about 2" % stars_per_nebula)


func _test_seed_determines_output() -> void:
	var a := _serialize(_make_galaxy(7))
	var c := _serialize(_make_galaxy(8))
	_check(a != c, "different galaxy seeds produced the same galaxy")


func _test_seed_reproducible() -> void:
	# Fresh instances with the same seed must match (was broken: rng unseeded).
	var a := _serialize(Gen.new().generate_galaxy(GALAXY_SEED))
	var b := _serialize(Gen.new().generate_galaxy(GALAXY_SEED))
	_check(a == b, "two fresh generators with the same seed differ")
	# Reusing one instance must also match: generate_galaxy reseeds every call,
	# so earlier calls on the same generator can't shift it.
	var gen = Gen.new()
	gen.generate_galaxy(99)
	var c := _serialize(gen.generate_galaxy(GALAXY_SEED))
	_check(a == c, "a reused generator gave a different galaxy for the same seed")


func _test_golden(update: bool) -> void:
	var text := _serialize(_make_galaxy())
	if update:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(GOLDEN_PATH.get_base_dir()))
		var f := FileAccess.open(GOLDEN_PATH, FileAccess.WRITE)
		f.store_string(text)
		f.close()
		print("      golden snapshot written to ", GOLDEN_PATH)
		return
	if not _check(FileAccess.file_exists(GOLDEN_PATH), "no golden file; run with -- --update-golden"):
		return
	var expected := FileAccess.get_file_as_string(GOLDEN_PATH)
	if text == expected:
		return
	var got_lines := text.split("\n")
	var exp_lines := expected.split("\n")
	for i in max(got_lines.size(), exp_lines.size()):
		var g: String = got_lines[i] if i < got_lines.size() else "<missing>"
		var e: String = exp_lines[i] if i < exp_lines.size() else "<missing>"
		if g != e:
			_check(false, "first diff at line %d\n      expected: %s\n      got:      %s" % [i + 1, e, g])
			return


func _serialize(result: Dictionary) -> String:
	# One canonical, diff-friendly line per hex, sorted by (q, r).
	var systems: Dictionary = result["systems"]
	var keys := systems.keys()
	keys.sort_custom(func(a, b): return a.x < b.x or (a.x == b.x and a.y < b.y))
	var lines := PackedStringArray(["seed=%s" % result["seed"]])
	for pos in keys:
		var s: Dictionary = systems[pos]
		var res := PackedStringArray()
		for r in s.resources:
			res.append("%s:%d" % [r.type, r.amount])
		lines.append("%d,%d|t=%d|n=%s|p=%d|d=%d|e=%s|v=%s|r=%s" % [
			pos.x, pos.y, s.type, s.name, s.planet_type, s.danger_level,
			s.explored, s.visited, ",".join(res)])
	return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- map applier

func _test_tile_for_every_type() -> void:
	# Every generator type needs its own tile; catches a new type added to the
	# generator but not to map_applier.TILE_FOR_TYPE.
	var applier = Applier.new()
	var tiles := {}
	for t in Gen.SystemType.values():
		_check(Applier.TILE_FOR_TYPE.has(t), "no tile for SystemType %s" % [t])
		tiles[applier.get_tile_for_type(t)] = true
	_check(tiles.size() == Gen.SystemType.size(), "SystemTypes share tiles: %s" % [tiles.keys()])
	applier.free()


func _test_tile_mapping() -> void:
	var applier = Applier.new()
	_check(applier.get_tile_for_type(Gen.SystemType.EMPTY) == Applier.TILE_EMPTY, "EMPTY")
	_check(applier.get_tile_for_type(Gen.SystemType.STAR_SYSTEM) == Applier.TILE_STAR_SYSTEM, "STAR_SYSTEM")
	_check(applier.get_tile_for_type(Gen.SystemType.NEBULA) == Applier.TILE_NEBULA, "NEBULA")
	_check(applier.get_tile_for_type(Gen.SystemType.ASTEROID_FIELD) == Applier.TILE_ASTEROID_FIELD, "ASTEROID_FIELD")
	_check(applier.get_tile_for_type(99) == Applier.TILE_EMPTY, "unknown type falls back to EMPTY")
	applier.free()


func _make_applier() -> Node:
	var layer := TileMapLayer.new()
	var applier = Applier.new()
	applier.hex_map_layer = layer
	applier.generator = Gen.new()
	applier.generate_and_apply(GALAXY_SEED)  # called directly; _ready() is not run
	return applier


func _test_applier_places_tiles() -> void:
	var applier := _make_applier()
	var layer: TileMapLayer = applier.hex_map_layer
	var used := layer.get_used_cells()
	_check(used.size() == EXPECTED_HEX_COUNT, "placed %d cells, expected %d" % [used.size(), EXPECTED_HEX_COUNT])
	# Each axial system lands on its converted odd-q tile.
	var systems: Dictionary = _make_galaxy()["systems"]
	for pos in systems:
		var tile := HexCoords.axial_to_tile(pos)
		var coords := layer.get_cell_atlas_coords(tile)
		var want: Vector2i = applier.get_tile_for_type(systems[pos].type)
		if not _check(coords == want, "axial %s (tile %s) has tile %s, expected %s" % [pos, tile, coords, want]):
			break
		if not _check(layer.get_cell_source_id(tile) == Applier.SOURCE_ICONS, "tile %s wrong source id" % [tile]):
			break
	layer.free()
	applier.free()


func _test_applier_stores_galaxy() -> void:
	# get_system_at() (used by world.gd _on_tile_clicked) needs galaxy_data.
	var applier := _make_applier()
	var expected := _make_galaxy()
	_check(_serialize(applier.galaxy_data) == _serialize(expected), "galaxy_data differs from generator output")
	applier.hex_map_layer.free()
	applier.free()


func _test_get_system_at() -> void:
	# Before any generation: no crash, just null.
	var empty = Applier.new()
	_check(empty.get_system_at(Vector2i.ZERO) == null, "lookup before generation should return null")
	empty.free()

	var applier := _make_applier()
	var systems: Dictionary = _make_galaxy()["systems"]
	# get_system_at takes tile coordinates; systems are keyed by axial.
	for pos in [Vector2i(0, 0), Vector2i(-15, 0), Vector2i(15, -15), Vector2i(3, -7), Vector2i(-7, 15)]:
		var tile := HexCoords.axial_to_tile(pos)
		var got = applier.get_system_at(tile)
		if not _check(got != null and got.position == pos, "tile %s (axial %s) lookup returned %s" % [tile, pos, got]):
			break
		if not _check(got == systems[pos], "tile %s lookup differs from generated system" % [tile]):
			break
	# Outside the galaxy: tile (20, 0) is axial (20, -10), distance 20.
	_check(applier.get_system_at(Vector2i(20, 0)) == null, "tile (20, 0) is outside the radius and should be null")
	_check(applier.get_system_at(Vector2i(100, 0)) == null, "tile (100, 0) should be null")
	applier.hex_map_layer.free()
	applier.free()


# ---------------------------------------------------------------- world scene

## Clicks the middle of a map tile in a running world scene.
## Pushed input events carry window (screen) coordinates, but the tile's
## position is computed in canvas coordinates; with the canvas_items stretch
## the two differ (headless: a 64x64 window over a 1600x1600 canvas at scale
## 0.04), so convert with the root window's final transform before pushing.
## The camera is stopped and centered on the tile first so the click lands
## on it at any window size.
func _click_tile(world: Node, tile: Vector2i) -> void:
	var layer: TileMapLayer = world.get_node("hex_map_layer")
	var cam: Camera2D = world.get_node("Camera2D")
	cam.set_process(false)
	cam.global_position = layer.to_global(layer.map_to_local(tile))
	await process_frame
	await process_frame
	var screen_pos: Vector2 = layer.get_global_transform_with_canvas() * layer.map_to_local(tile)
	_check(root.get_visible_rect().has_point(screen_pos), "click on %s at %s is outside the window %s" % [tile, screen_pos, root.get_visible_rect()])
	_click_at(root.get_final_transform() * screen_pos)
	await process_frame


func _click_at(viewport_pos: Vector2) -> void:
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = viewport_pos
		ev.global_position = viewport_pos
		root.push_input(ev)


func _test_world_click_selects_system() -> void:
	# End to end: real world.tscn, a real mouse event pushed into the viewport,
	# through the GUI (background TextureRect, HUD) to hex_map_layer -> world.
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	await process_frame

	var layer: TileMapLayer = world.get_node("hex_map_layer")
	_check(layer.tile_clicked.is_connected(world._on_tile_clicked), "world is not connected to tile_clicked")

	var clicked_tiles := []
	var selected := []
	layer.tile_clicked.connect(func(t): clicked_tiles.append(t))
	world.system_selected.connect(func(s): selected.append(s))

	var tile: Vector2i = world.current_hex
	await _click_tile(world, tile)

	if _check(clicked_tiles == [tile], "tile_clicked got %s, expected [%s]" % [clicked_tiles, tile]):
		var expected = world.get_node("GalaxyManager").get_system_at(tile)
		_check(selected.size() == 1 and selected[0] == expected, "system_selected got %s" % [selected])

	# A click on a cell with no tile emits nothing.
	clicked_tiles.clear()
	selected.clear()
	var empty_tile := Vector2i(40, 40)
	_check(layer.get_cell_source_id(empty_tile) == -1, "%s unexpectedly has a tile" % [empty_tile])
	await _click_tile(world, empty_tile)
	_check(clicked_tiles.is_empty() and selected.is_empty(), "click on empty cell emitted %s / %s" % [clicked_tiles, selected])

	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- coordinates

func _world_tile_set() -> TileSet:
	# The real TileSet from world.tscn, so a change to its layout breaks these tests.
	var world: Node = load("res://src/world.tscn").instantiate()
	var ts: TileSet = world.get_node("hex_map_layer").tile_set
	world.free()
	return ts


func _test_coord_round_trip() -> void:
	var seen := {}
	for q in range(-Gen.HEX_RADIUS, Gen.HEX_RADIUS + 1):
		for r in range(-Gen.HEX_RADIUS, Gen.HEX_RADIUS + 1):
			if HexCoords.distance(Vector2i.ZERO, Vector2i(q, r)) > Gen.HEX_RADIUS:
				continue
			var a := Vector2i(q, r)
			var t := HexCoords.axial_to_tile(a)
			if not _check(HexCoords.tile_to_axial(t) == a, "axial %s -> tile %s -> %s" % [a, t, HexCoords.tile_to_axial(t)]):
				return
			if not _check(not seen.has(t), "axial %s and %s both map to tile %s" % [seen.get(t), a, t]):
				return
			seen[t] = a
	_check(HexCoords.axial_to_tile(Vector2i.ZERO) == Vector2i.ZERO, "galaxy center should stay at tile (0, 0)")


func _test_axial_neighbors_match_tileset() -> void:
	var layer := TileMapLayer.new()
	layer.tile_set = _world_tile_set()
	# Even, odd and negative columns, including the galaxy edge.
	for a in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(4, -3), Vector2i(-5, 2), Vector2i(-15, 7), Vector2i(15, -15), Vector2i(-6, 15)]:
		var tile := HexCoords.axial_to_tile(a)
		var godot_neighbors := {}
		for c in layer.get_surrounding_cells(tile):
			godot_neighbors[c] = true
		var ours := {}
		for d in HexCoords.HEX_DIRS:
			ours[HexCoords.axial_to_tile(a + d)] = true
		if not _check(ours == godot_neighbors, "axial %s (tile %s): axial neighbors %s, Godot neighbors %s" % [a, tile, ours.keys(), godot_neighbors.keys()]):
			break
	layer.free()


func _test_standing_order_travels_distant_hex() -> void:
	# A distant order via the Move To button + tile click. The order persists:
	# each ended turn moves the ship one hex along the shortest path until it
	# arrives. In seed 42 the corridor from the start to tile (10, -5) is
	# clear, so the trip takes exactly 10 turns.
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # orders are per selected ship
	var mat := (world.get_node("hex_map_layer") as TileMapLayer).material as ShaderMaterial
	var start: Vector2i = world.current_hex
	var target := Vector2i(10, -5)
	var fuel_before: int = world.fuel
	var dist: int = HexCoords.distance(HexCoords.tile_to_axial(start), HexCoords.tile_to_axial(target))
	_check(dist == 10, "fixture: start is %d hexes from target, expected 10" % dist)

	world._on_move_pressed()
	_check(world.move_button.text == "Cancel", "Move To should read Cancel while selecting")
	world._on_tile_clicked(target)
	_check(world.standing_order == target, "order not set to %s" % [target])
	_check(world.move_button.text == "Cancel", "button should read Cancel while the order is active")
	_check(mat.get_shader_parameter("has_move_target") == true, "destination not highlighted")

	var turns := 0
	while world.standing_order != null and turns < 30:
		world._on_end_turn_pressed()
		await process_frame
		turns += 1
		var d: int = HexCoords.distance(HexCoords.tile_to_axial(world.current_hex), HexCoords.tile_to_axial(target))
		_check(d == dist - turns, "after %d turns, %d hexes from target, expected %d" % [turns, d, dist - turns])
	_check(turns == 10, "trip took %d turns, expected 10" % turns)
	_check(world.current_hex == target, "ship at %s, expected %s" % [world.current_hex, target])
	_check(world.standing_order == null, "order not cleared on arrival")
	_check(world.move_button.text == "Move To", "button should read Move To after arrival, reads '%s'" % world.move_button.text)
	_check(mat.get_shader_parameter("has_move_target") == false, "highlight not cleared on arrival")
	_check(world.order_label.text == "", "order label not cleared on arrival")
	_check(world.fuel < fuel_before, "fuel did not decrease over the trip")
	world.queue_free()
	await process_frame


func _test_order_rejected_on_asteroid_field() -> void:
	# Asteroid fields are impassable: ordering to one is rejected at order
	# time, the selection exits, and the ship never moves.
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # orders are per selected ship
	var gm = world.get_node("GalaxyManager")
	var start: Vector2i = world.current_hex
	var fuel_before: int = world.fuel
	# Axial (7, -5) is an asteroid field in seed 42, at tile (7, -2).
	var asteroid_tile := Vector2i(7, -2)
	var system = gm.get_system_at(asteroid_tile)
	_check(system != null and system.type == GalaxyGenerator.SystemType.ASTEROID_FIELD, "fixture: %s is not an asteroid field" % [asteroid_tile])

	world._on_move_pressed()
	_check(world.awaiting_order_target, "Move To did not enter selection mode")
	world._on_tile_clicked(asteroid_tile)
	_check(world.standing_order == null, "order to an asteroid field was accepted")
	_check(not world.awaiting_order_target, "still in selection mode after rejection")
	_check(world.move_button.text == "Move To", "button should read Move To after rejection, reads '%s'" % world.move_button.text)

	world._on_end_turn_pressed()
	await process_frame
	_check(world.current_hex == start, "ship moved to %s without a valid order" % [world.current_hex])
	_check(world.fuel == fuel_before, "fuel changed without a move")
	world.queue_free()
	await process_frame


func _test_order_rejected_when_no_route() -> void:
	# The galaxy is static, so "no route" is permanent and rejected at order
	# time. Enclose the destination in asteroid fields to make it unreachable.
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # orders are per selected ship
	var gm = world.get_node("GalaxyManager")
	var start: Vector2i = world.current_hex
	var fuel_before: int = world.fuel
	var target := Vector2i(10, -5)
	var target_axial := HexCoords.tile_to_axial(target)
	for a in HexCoords.cells_around(target_axial, 1):
		if a != target_axial:
			gm.galaxy_data["systems"][a].type = GalaxyGenerator.SystemType.ASTEROID_FIELD
	_check(gm.is_passable_axial(target_axial), "fixture: the goal itself should stay passable")
	_check(not gm.is_passable_axial(target_axial + Vector2i(0, 1)), "fixture: the enclosing ring should be impassable")

	world._on_move_pressed()
	world._on_tile_clicked(target)
	_check(world.standing_order == null, "order to an unreachable hex was accepted")
	_check(not world.awaiting_order_target, "still in selection mode after rejection")
	_check(world.move_button.text == "Move To", "button should read Move To after rejection, reads '%s'" % world.move_button.text)

	world._on_end_turn_pressed()
	await process_frame
	_check(world.current_hex == start, "ship moved to %s without a valid order" % [world.current_hex])
	_check(world.fuel == fuel_before, "fuel changed without a move")
	world.queue_free()
	await process_frame


func _test_move_button_cancels() -> void:
	# The Move To / Cancel button state machine: Move To -> Cancel (selecting);
	# Cancel again exits the selection. An active order shows Cancel and is
	# cleared by pressing it, so the ship then moves nowhere.
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # orders are per selected ship
	var mat := (world.get_node("hex_map_layer") as TileMapLayer).material as ShaderMaterial
	var start: Vector2i = world.current_hex
	var fuel_before: int = world.fuel

	_check(world.move_button.text == "Move To", "button should start as Move To, reads '%s'" % world.move_button.text)
	world._on_move_pressed()
	_check(world.awaiting_order_target, "not in selection mode after Move To")
	_check(world.move_button.text == "Cancel", "button should read Cancel during selection")
	world._on_move_pressed()  # second click cancels the selection
	_check(not world.awaiting_order_target, "still awaiting after cancel")
	_check(world.standing_order == null, "order set by a cancelled selection")
	_check(world.move_button.text == "Move To", "button should read Move To after cancel")
	_check(mat.get_shader_parameter("has_move_target") == false, "highlight set without an order")

	# An active order: the button reads Cancel and clears the order.
	var target := Vector2i(10, -5)
	world._on_move_pressed()
	world._on_tile_clicked(target)
	_check(world.standing_order == target, "order not set to %s" % [target])
	_check(world.move_button.text == "Cancel", "button should read Cancel while an order is active")
	world._on_move_pressed()  # cancel the active order
	_check(world.standing_order == null, "order not cleared")
	_check(world.move_button.text == "Move To", "button should read Move To after clearing the order")
	_check(mat.get_shader_parameter("has_move_target") == false, "highlight not cleared with the order")
	_check(world.order_label.text == "", "order label not cleared with the order")

	world._on_end_turn_pressed()
	await process_frame
	_check(world.current_hex == start, "ship moved to %s after the order was cancelled" % [world.current_hex])
	_check(world.fuel == fuel_before, "fuel changed without a move")
	world.queue_free()
	await process_frame


func _test_world_cells_match_galaxy() -> void:
	# In the real scene, every map cell must be a galaxy hex: no stray
	# hand-painted tiles the player could walk onto outside the galaxy.
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var layer: TileMapLayer = world.get_node("hex_map_layer")
	var galaxy := {}
	for axial in world.get_node("GalaxyManager").galaxy_data["systems"]:
		galaxy[HexCoords.axial_to_tile(axial)] = true
	var cells := layer.get_used_cells()
	_check(cells.size() == EXPECTED_HEX_COUNT, "%d map cells, expected %d" % [cells.size(), EXPECTED_HEX_COUNT])
	for c in cells:
		if not _check(galaxy.has(c), "map cell %s is outside the galaxy" % [c]):
			break
	world.queue_free()
	await process_frame


func _test_background_clip_synced() -> void:
	# The background shader clips to the galaxy using these values; they must
	# match the real tile layer and generator, or the clip drifts off the hexes.
	# (Headless runs can't execute the shader itself; it is checked by rendering.)
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var layer: TileMapLayer = world.get_node("hex_map_layer")
	var bg: CanvasItem = world.get_node("GalaxyManager/background")
	var mat := bg.material as ShaderMaterial
	if _check(mat != null, "background has no ShaderMaterial"):
		_check(mat.get_shader_parameter("clip_to_galaxy") == true, "clip_to_galaxy is off")
		_check(mat.get_shader_parameter("layer_origin") == layer.global_position, "layer_origin %s != layer %s" % [mat.get_shader_parameter("layer_origin"), layer.global_position])
		_check(mat.get_shader_parameter("tile_size") == Vector2(layer.tile_set.tile_size), "tile_size %s != %s" % [mat.get_shader_parameter("tile_size"), layer.tile_set.tile_size])
		_check(is_equal_approx(mat.get_shader_parameter("galaxy_radius"), Gen.HEX_RADIUS), "galaxy_radius %s != %s" % [mat.get_shader_parameter("galaxy_radius"), Gen.HEX_RADIUS])
		# The shader's clip assumes this tile layout.
		_check(layer.tile_set.tile_shape == TileSet.TILE_SHAPE_HEXAGON and layer.tile_set.tile_offset_axis == TileSet.TILE_OFFSET_AXIS_VERTICAL and layer.tile_set.tile_layout == TileSet.TILE_LAYOUT_STACKED, "tile layout changed; update background.gdshader")
	world.queue_free()
	await process_frame


func _test_cells_in_radius() -> void:
	# The generator rolls random numbers in this order, so it is part of the
	# galaxy's output; the golden snapshot also depends on it.
	var expected: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, -1), Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, -1), Vector2i(1, 0)]
	_check(HexCoords.cells_in_radius(1) == expected, "radius 1 gave %s" % [HexCoords.cells_in_radius(1)])
	_check(HexCoords.cells_in_radius(0) == [Vector2i.ZERO], "radius 0 gave %s" % [HexCoords.cells_in_radius(0)])
	_check(HexCoords.cells_in_radius(Gen.HEX_RADIUS).size() == EXPECTED_HEX_COUNT, "radius %d gave %d cells" % [Gen.HEX_RADIUS, HexCoords.cells_in_radius(Gen.HEX_RADIUS).size()])


# ---------------------------------------------------------------- info panel

const PANEL_SCENE := "res://src/ui/system_info_panel.tscn"

const STAR_SYSTEM_FIXTURE := {
	"position": Vector2i(3, -2),
	"type": GalaxyGenerator.SystemType.STAR_SYSTEM,
	"name": "Gamma Secundus",
	"planet_type": GalaxyGenerator.PlanetType.GAS_GIANT,
	"resources": [{"type": "helium_3", "amount": 42}, {"type": "fuel", "amount": 7}],
	"danger_level": 3,
	"explored": false,
	"visited": false,
}


func _make_panel() -> Control:
	var panel: Control = load(PANEL_SCENE).instantiate()
	root.add_child(panel)
	await process_frame
	return panel


func _test_panel_star_system() -> void:
	var panel := await _make_panel()
	_check(not panel.visible, "panel should start hidden")
	panel.show_system(STAR_SYSTEM_FIXTURE)
	_check(panel.visible, "panel not shown")
	_check(panel.title_label.text == "Gamma Secundus", "title '%s'" % panel.title_label.text)
	_check(panel.type_label.visible and panel.type_label.text == "Star system", "type '%s' visible=%s" % [panel.type_label.text, panel.type_label.visible])
	_check(panel.details.visible, "details hidden for a star system")
	_check(panel.planet_label.text == "Planet: Gas giant", "planet '%s'" % panel.planet_label.text)
	_check(panel.danger_label.text == "Danger: 3 / 5", "danger '%s'" % panel.danger_label.text)
	_check(panel.resources_label.text == "Resources: Helium-3 42, Fuel 7", "resources '%s'" % panel.resources_label.text)
	_check(panel.status_label.text == "Unexplored, not visited", "status '%s'" % panel.status_label.text)
	_check(panel.format_resources([]) == "None", "empty resources should read None")
	panel.queue_free()
	await process_frame


func _test_panel_non_star() -> void:
	var panel := await _make_panel()
	panel.show_system(STAR_SYSTEM_FIXTURE)  # then switch: nothing may linger
	var nebula := {"position": Vector2i(0, 1), "type": GalaxyGenerator.SystemType.NEBULA, "name": "",
		"planet_type": GalaxyGenerator.PlanetType.MOON, "resources": [], "danger_level": 0,
		"explored": true, "visited": false}
	panel.show_system(nebula)
	_check(panel.title_label.text == "Nebula", "title '%s'" % panel.title_label.text)
	_check(not panel.type_label.visible, "type line should be hidden when the title is the type")
	_check(not panel.details.visible, "details should be hidden for a non-star system")
	_check(panel.status_label.text == "Explored, not visited", "status '%s'" % panel.status_label.text)
	_check(panel.system == nebula, "panel.system not updated")
	panel.queue_free()
	await process_frame


func _test_panel_closes() -> void:
	var panel := await _make_panel()
	panel.show_system(STAR_SYSTEM_FIXTURE)
	panel.close_button.pressed.emit()
	_check(not panel.visible and panel.system.is_empty(), "close button did not close the panel")

	panel.show_system(STAR_SYSTEM_FIXTURE)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	root.push_input(esc)
	await process_frame
	_check(not panel.visible, "Esc did not close the panel")
	panel.queue_free()
	await process_frame


func _test_world_click_opens_panel() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	await process_frame
	var panel: Control = world.get_node("hud_CanvasLayer/SystemInfoPanel")
	_check(not panel.visible, "panel should start hidden")

	# A real click on the player's hex.
	var tile: Vector2i = world.current_hex
	await _click_tile(world, tile)
	var expected = world.get_node("GalaxyManager").get_system_at(tile)
	_check(panel.visible and panel.system == expected, "click on %s: panel visible=%s system=%s" % [tile, panel.visible, panel.system])

	# Selecting a star system shows its name.
	var star_tile := Vector2i(-999, -999)
	for axial in world.get_node("GalaxyManager").galaxy_data["systems"]:
		if world.get_node("GalaxyManager").galaxy_data["systems"][axial].type == GalaxyGenerator.SystemType.STAR_SYSTEM:
			star_tile = HexCoords.axial_to_tile(axial)
			break
	# Out of sight it can't be selected; once in sight (looking from it) it can.
	var shown_before: Dictionary = panel.system
	world._on_tile_clicked(star_tile)
	_check(is_same(panel.system, shown_before), "a star out of sight opened the panel")
	world.get_node("GalaxyManager").update_sight(star_tile)
	world._on_tile_clicked(star_tile)
	var star = world.get_node("GalaxyManager").get_system_at(star_tile)
	_check(panel.title_label.text == star.name, "star title '%s', expected '%s'" % [panel.title_label.text, star.name])
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- visiting

func _count_visited(galaxy_data: Dictionary) -> int:
	var n := 0
	for axial in galaxy_data["systems"]:
		if galaxy_data["systems"][axial].visited:
			n += 1
	return n


## Queues a move to an adjacent tile via the Move button + tile click, then ends
## the turn so the queued move executes. The direction string maps to a side
## constant to find the target hex; the actual move goes through the new
## Move button / tile-click interaction rather than a keyboard action.
func _press_move(action: String, world: Node) -> void:
	# Orders are per selected ship; select the first ship so the Move To
	# button state machine runs.
	world.select_ship(world.ships[0])
	var sides := {
		"move_north": TileSet.CELL_NEIGHBOR_TOP_SIDE,
		"move_northeast": TileSet.CELL_NEIGHBOR_TOP_RIGHT_SIDE,
		"move_southeast": TileSet.CELL_NEIGHBOR_BOTTOM_RIGHT_SIDE,
		"move_south": TileSet.CELL_NEIGHBOR_BOTTOM_SIDE,
		"move_southwest": TileSet.CELL_NEIGHBOR_BOTTOM_LEFT_SIDE,
		"move_northwest": TileSet.CELL_NEIGHBOR_TOP_LEFT_SIDE,
	}
	var target = world.get_node("hex_map_layer").get_neighbor_cell(world.current_hex, sides[action])
	world._on_move_pressed()
	world._on_tile_clicked(target)
	world._on_end_turn_pressed()
	await process_frame


func _test_mark_visited() -> void:
	var applier := _make_applier()
	var visits := []
	applier.system_visited.connect(func(s): visits.append(s))
	var tile := HexCoords.axial_to_tile(Vector2i(2, -1))

	var s = applier.mark_visited(tile)
	_check(s != null and s.position == Vector2i(2, -1), "mark_visited returned %s" % [s])
	_check(s.visited and s.explored, "flags after visit: visited=%s explored=%s" % [s.visited, s.explored])
	_check(visits.size() == 1 and is_same(visits[0], s), "system_visited emitted %d times" % visits.size())
	applier.mark_visited(tile)
	_check(visits.size() == 1, "second visit emitted again (%d)" % visits.size())
	_check(_count_visited(applier.galaxy_data) == 1, "%d systems visited, expected 1" % _count_visited(applier.galaxy_data))
	_check(applier.mark_visited(Vector2i(100, 0)) == null and visits.size() == 1, "off-galaxy tile should return null and not signal")
	applier.hex_map_layer.free()
	applier.free()


func _test_world_marks_visited() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	var start: Vector2i = world.current_hex
	_check(gm.get_system_at(start).visited, "starting hex %s not visited" % [start])
	_check(gm.get_system_at(world.ships[1].hex).visited, "second ship's starting hex not visited")
	_check(_count_visited(gm.galaxy_data) == 2, "%d visited at start, expected 2 (both ships' starts)" % _count_visited(gm.galaxy_data))

	await _press_move("move_north", world)
	var moved_to: Vector2i = world.current_hex
	if _check(moved_to == start + Vector2i(0, -1), "move_north went from %s to %s" % [start, moved_to]):
		_check(gm.get_system_at(moved_to).visited and gm.get_system_at(moved_to).explored, "hex %s not marked after moving there" % [moved_to])
		_check(_count_visited(gm.galaxy_data) == 3, "%d visited after one move, expected 3" % _count_visited(gm.galaxy_data))
	world.queue_free()
	await process_frame


func _test_panel_updates_on_visit() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var panel: Control = world.get_node("hud_CanvasLayer/SystemInfoPanel")
	var target: Vector2i = world.current_hex + Vector2i(0, 1)  # the hex to the south

	world._on_tile_clicked(target)
	_check(panel.visible and panel.status_label.text == "Explored, not visited", "before visiting (in sight, so explored): '%s'" % panel.status_label.text)
	await _press_move("move_south", world)
	_check(world.current_hex == target, "move_south went to %s, expected %s" % [world.current_hex, target])
	_check(panel.status_label.text == "Explored, visited", "after visiting: '%s'" % panel.status_label.text)
	world.queue_free()
	await process_frame


func _test_visited_texture() -> void:
	var applier := _make_applier()
	var tile := HexCoords.axial_to_tile(Vector2i(-7, 3))  # odd, negative column
	_check(not applier.cell_state_on_map(tile)[0], "%s marked before any visit" % [tile])
	applier.mark_visited(tile)
	_check(applier.cell_state_on_map(tile)[0], "%s not marked after visiting" % [tile])
	# Every galaxy cell fits in the texture, and only the visited one is marked.
	var marked := 0
	for axial in applier.galaxy_data["systems"]:
		if applier.cell_state_on_map(HexCoords.axial_to_tile(axial))[0]:
			marked += 1
	_check(marked == 1, "%d cells marked, expected 1" % marked)
	var size := Vector2i(applier.cell_state_image.get_width(), applier.cell_state_image.get_height())
	for axial in applier.galaxy_data["systems"]:
		var p: Vector2i = HexCoords.axial_to_tile(axial) - applier.cell_state_origin
		if not _check(p.x >= 0 and p.y >= 0 and p.x < size.x and p.y < size.y, "cell %s outside the %s texture" % [HexCoords.axial_to_tile(axial), size]):
			break
	# The texture the shader samples matches the image. (Headless runs keep no
	# texture data, so its contents are checked by rendering instead.)
	_check(Vector2i(applier.cell_state_texture.get_size()) == size, "cell_state_texture is %s, image is %s" % [applier.cell_state_texture.get_size(), size])
	applier.hex_map_layer.free()
	applier.free()


func _test_world_visited_outline_synced() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	var layer: TileMapLayer = world.get_node("hex_map_layer")
	var mat := layer.material as ShaderMaterial
	if _check(mat != null, "map layer has no ShaderMaterial"):
		_check(mat.get_shader_parameter("cell_state") == gm.cell_state_texture, "map shader is not using the cell state texture")
		_check(mat.get_shader_parameter("cell_state_origin") == gm.cell_state_origin, "cell_state_origin %s != %s" % [mat.get_shader_parameter("cell_state_origin"), gm.cell_state_origin])
		_check(mat.get_shader_parameter("layer_origin") == layer.global_position, "layer_origin %s != %s" % [mat.get_shader_parameter("layer_origin"), layer.global_position])
	_check(gm.cell_state_on_map(world.current_hex)[0], "starting hex not marked on the map")
	await _press_move("move_north", world)
	_check(gm.cell_state_on_map(world.current_hex)[0], "hex %s not marked on the map after moving there" % [world.current_hex])
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- fuel

const FUEL_MOVES := ["move_north", "move_north", "move_northeast", "move_southeast", "move_south", "move_southwest"]


## Runs world.tscn with a galaxy seed and the FUEL_MOVES key presses.
## Returns the fuel left after placement and after each move.
func _fuel_history(galaxy_seed: int) -> Array:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.get_node("GalaxyManager").galaxy_seed = galaxy_seed
	root.add_child(world)
	await process_frame
	var history := [world.fuel]
	for action in FUEL_MOVES:
		var before: Vector2i = world.current_hex
		await _press_move(action, world)
		_check(world.current_hex != before, "%s from %s did not move (seed %d)" % [action, before, galaxy_seed])
		history.append(world.fuel)
	world.queue_free()
	await process_frame
	return history


func _test_fuel_repeats_for_seed() -> void:
	var a: Array = await _fuel_history(GALAXY_SEED)
	randomize()  # the global generator used to drive the dice; it must not matter now
	var b: Array = await _fuel_history(GALAXY_SEED)
	_check(a == b, "same seed, different fuel: %s vs %s" % [a, b])
	# Placement is free; each move costs two dice minus one: 1 to 11.
	_check(a[0] == 200, "fuel after placement is %d, expected the full 200" % a[0])
	var prev: int = a[0]
	for f in a.slice(1):
		var cost: int = prev - f
		if not _check(cost >= 1 and cost <= 11, "fuel step cost %d in %s" % [cost, a]):
			break
		prev = f


func _test_fuel_differs_by_seed() -> void:
	var a: Array = await _fuel_history(GALAXY_SEED)
	var b: Array = await _fuel_history(GALAXY_SEED + 1)
	_check(a != b, "seeds %d and %d gave the same fuel: %s" % [GALAXY_SEED, GALAXY_SEED + 1, a])


# ---------------------------------------------------------------- fog of war

func _make_world() -> Node:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	return world


func _test_sight_initial() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	# Fleet sight is the union of every ship's radius-3 disc; at start the
	# two ships are five hexes apart, so 37 + 37 - 8 overlapping = 66.
	var centers: Array = []
	for s in world.ships:
		centers.append(HexCoords.tile_to_axial(s.hex))
	var visible := 0
	var bad := []
	for axial in gm.galaxy_data["systems"]:
		var in_sight := false
		for c in centers:
			if HexCoords.distance(c, axial) <= gm.SIGHT_RADIUS:
				in_sight = true
				break
		var fog: int = gm.fog_at_axial(axial)
		var want: int = gm.Fog.VISIBLE if in_sight else gm.Fog.UNSEEN
		if fog != want:
			bad.append([axial, in_sight, fog])
		if fog == gm.Fog.VISIBLE:
			visible += 1
			if not gm.galaxy_data["systems"][axial].explored:
				bad.append([axial, "visible but not explored"])
	_check(bad.is_empty(), "wrong fog for %d hexes, first %s" % [bad.size(), bad.slice(0, 3)])
	_check(visible == 66, "%d hexes visible, expected 66 (union of the two ships' radius-3 discs)" % visible)
	world.queue_free()
	await process_frame


func _test_sight_remembers() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var start := HexCoords.tile_to_axial(world.current_hex)
	var start2 := HexCoords.tile_to_axial(world.ships[1].hex)  # the other ship never moves
	await _press_move("move_north", world)
	await _press_move("move_north", world)
	var now := HexCoords.tile_to_axial(world.current_hex)
	_check(HexCoords.distance(start, now) == 2, "expected to be 2 hexes from the start, at %s" % [now])
	var counts := {gm.Fog.UNSEEN: 0, gm.Fog.SEEN: 0, gm.Fog.VISIBLE: 0}
	var bad := []
	for axial in gm.galaxy_data["systems"]:
		var near_now: bool = HexCoords.distance(now, axial) <= gm.SIGHT_RADIUS \
			or HexCoords.distance(start2, axial) <= gm.SIGHT_RADIUS  # ship 2 never moves
		var seen_before: bool = HexCoords.distance(start, axial) <= gm.SIGHT_RADIUS \
			or HexCoords.distance(start2, axial) <= gm.SIGHT_RADIUS
		var mid: bool = HexCoords.distance(start + (now - start) / 2, axial) <= gm.SIGHT_RADIUS
		var want: int = gm.Fog.VISIBLE if near_now else (gm.Fog.SEEN if (seen_before or mid) else gm.Fog.UNSEEN)
		var fog: int = gm.fog_at_axial(axial)
		counts[fog] += 1
		if fog != want:
			bad.append([axial, want, fog])
	_check(bad.is_empty(), "wrong fog for %d hexes, first %s" % [bad.size(), bad.slice(0, 3)])
	_check(counts[gm.Fog.SEEN] > 0, "nothing remembered after moving: %s" % [counts])
	world.queue_free()
	await process_frame


func _test_sight_gates_clicks() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var selected := []
	world.system_selected.connect(func(s): selected.append(s))
	var start: Vector2i = world.current_hex
	var in_sight := HexCoords.axial_to_tile(HexCoords.tile_to_axial(start) + Vector2i(0, 3))  # distance 3
	var unseen := HexCoords.axial_to_tile(HexCoords.tile_to_axial(start) + Vector2i(-8, 0))  # distance 8

	world._on_tile_clicked(in_sight)
	_check(selected.size() == 1, "click on a hex in sight (distance 3) selected %d" % selected.size())
	world._on_tile_clicked(unseen)
	_check(selected.size() == 1 and gm.fog_at(unseen) == gm.Fog.UNSEEN, "click on an unseen hex selected something")

	# Walk north 2: the start's southern edge (distance 3 from start, 5 from here) is now only remembered.
	await _press_move("move_north", world)
	await _press_move("move_north", world)
	_check(gm.fog_at(in_sight) == gm.Fog.SEEN, "%s should be seen, is %s" % [in_sight, gm.fog_at(in_sight)])
	world._on_tile_clicked(in_sight)
	_check(selected.size() == 1, "click on a remembered (seen) hex selected something")
	world.queue_free()
	await process_frame


func _test_sight_closes_panel() -> void:
	var world: Node = await _make_world()
	var panel: Control = world.get_node("hud_CanvasLayer/SystemInfoPanel")
	var edge := HexCoords.axial_to_tile(HexCoords.tile_to_axial(world.current_hex) + Vector2i(0, 3))  # 3 south
	world._on_tile_clicked(edge)
	_check(panel.visible, "panel did not open for a hex in sight")
	await _press_move("move_north", world)  # now 4 away
	_check(not panel.visible, "panel still open after its system left sight")

	# A panel on a hex that stays in sight stays open.
	var near := HexCoords.axial_to_tile(HexCoords.tile_to_axial(world.current_hex) + Vector2i(0, -1))
	world._on_tile_clicked(near)
	await _press_move("move_north", world)  # player now on that hex
	_check(panel.visible, "panel closed although its system is still in sight")
	world.queue_free()
	await process_frame


func _test_sight_fog_on_map() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var mat := (world.get_node("hex_map_layer") as TileMapLayer).material as ShaderMaterial
	_check(mat.get_shader_parameter("cell_state") == gm.cell_state_texture, "map shader is not using the cell state texture")
	await _press_move("move_north", world)
	await _press_move("move_north", world)
	var bad := []
	for axial in gm.galaxy_data["systems"]:
		var tile := HexCoords.axial_to_tile(axial)
		var on_map: Array = gm.cell_state_on_map(tile)
		if on_map[1] != gm.fog_at_axial(axial) or on_map[0] != gm.galaxy_data["systems"][axial].visited:
			bad.append([tile, on_map, gm.fog_at_axial(axial)])
	_check(bad.is_empty(), "texture disagrees for %d cells, first %s" % [bad.size(), bad.slice(0, 3)])
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- fleet
# Two ships start in the galaxy: orders, fuel and sight are per ship, and the
# player selects which ship to order in the fleet menu. Seed 42 fixtures:
# ship 1 at tile (10, 5) (axial (10, 0)), ship 2 at tile (12, 1) (axial
# (12, -5)), five hexes apart.

## A passable, unoccupied hex exactly `dist` steps from the ship, with a
## shortest route of exactly that length. The first hit in the fixed neighbor
## order is stable across runs because seed 42 is fixed.
func _find_target(world: Node, ship_idx: int, dist: int) -> Vector2i:
	var gm = world.get_node("GalaxyManager")
	var ship: Ship = world.ships[ship_idx]
	var base := HexCoords.tile_to_axial(ship.hex)
	for a in HexCoords.cells_around(base, dist):
		if HexCoords.distance(base, a) != dist:
			continue
		if not gm.is_passable_axial(a):
			continue
		var occupied := false
		for s in world.ships:
			if HexCoords.tile_to_axial(s.hex) == a:
				occupied = true
				break
		if occupied:
			continue
		var path = Pathfinder.find_path(base, a, func(x: Vector2i) -> bool: return world._passable_for_ship(ship, x))
		if path != null and path.size() - 1 == dist:
			return HexCoords.axial_to_tile(a)
	return Vector2i.MIN  # no such hex; the caller checks


func _test_fleet_roster_starts() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	var layer: TileMapLayer = world.get_node("hex_map_layer")
	_check(world.ships.size() == 2, "fleet has %d ships, expected 2" % world.ships.size())
	_check(world.ships[0].hex == Vector2i(10, 5), "ship 1 at %s, expected (10, 5)" % [world.ships[0].hex])
	_check(world.ships[1].hex == Vector2i(12, 1), "ship 2 at %s, expected (12, 1)" % [world.ships[1].hex])
	_check(world.ships[0].hex != world.ships[1].hex, "both ships start on the same hex")
	_check(world.ship_nodes.size() == 2, "fleet has %d scene nodes, expected 2" % world.ship_nodes.size())
	for i in world.ships.size():
		var axial := HexCoords.tile_to_axial(world.ships[i].hex)
		_check(gm.is_passable_axial(axial), "ship %d starts on impassable %s" % [i, axial])
		_check(gm.get_system_at(world.ships[i].hex).visited, "ship %d start %s not visited" % [i, world.ships[i].hex])
		var expect: Vector2 = layer.to_global(layer.map_to_local(world.ships[i].hex))
		_check(world.ship_nodes[i].global_position.distance_to(expect) < 0.01, "ship %d node at %s, expected %s" % [i, world.ship_nodes[i].global_position, expect])
	_check(world.selected_ship == null, "a ship is selected before the player picks one")
	_check(world.move_button.disabled, "Move To should be disabled with no selection")
	world.queue_free()
	await process_frame


func _test_fleet_menu() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var menu: Control = world.get_node("hud_CanvasLayer/FleetMenu")
	_check(not menu.visible, "fleet menu visible before it is opened")
	world._on_fleet_pressed()
	_check(menu.visible, "fleet menu did not open")
	var rows: VBoxContainer = menu.get_node("Panel/Margin/VBox/Rows")
	_check(rows.get_child_count() == 2, "menu lists %d rows, expected 2" % rows.get_child_count())
	var row0: HBoxContainer = rows.get_child(0)
	_check((row0.get_child(0) as Label).text.contains(world.ships[0].name), "first row: '%s'" % (row0.get_child(0) as Label).text)
	var row1: HBoxContainer = rows.get_child(1)
	_check((row1.get_child(0) as Label).text.contains(world.ships[1].name), "second row: '%s'" % (row1.get_child(0) as Label).text)
	(rows.get_child(1).get_child(1) as Button).pressed.emit()
	_check(not menu.visible, "menu did not close on selection")
	_check(world.selected_ship == world.ships[1], "selecting row 2 selected '%s'" % [world.selected_ship])
	# Reopen: the selected ship's Select button is disabled.
	world._on_fleet_pressed()
	_check(menu.visible, "fleet menu did not reopen")
	rows = menu.get_node("Panel/Margin/VBox/Rows")
	_check((rows.get_child(1).get_child(1) as Button).disabled, "selected ship's Select button not disabled")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	root.push_input(esc)
	await process_frame
	_check(not menu.visible, "Esc did not close the fleet menu")
	world.queue_free()
	await process_frame


func _test_fleet_selection_retargets_orders() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])
	var t1 := Vector2i(10, -5)
	world._on_move_pressed()
	world._on_tile_clicked(t1)
	_check(world.standing_order == t1, "ship 1's order not set to %s" % [t1])
	# Switching ships re-targets the order API at the other ship.
	world.select_ship(world.ships[1])
	_check(world.standing_order == null, "proxy still shows ship 1's order after selecting ship 2")
	_check(world.move_button.text == "Move To", "button should read Move To for ship 2, reads '%s'" % world.move_button.text)
	# Ship 2 gets its own order.
	var t2 := _find_target(world, 1, 2)
	_check(t2 != Vector2i.MIN, "fixture: no valid target for ship 2 in seed 42")
	world._on_move_pressed()
	world._on_tile_clicked(t2)
	_check(world.standing_order == t2, "ship 2's order not set to %s" % [t2])
	# Back to ship 1: its order survived the switch.
	world.select_ship(world.ships[0])
	_check(world.standing_order == t1, "ship 1's order lost after switching ships")
	_check(world.ships[1].standing_order == t2, "ship 2's order changed by selecting ship 1")
	world.queue_free()
	await process_frame


func _test_fleet_fuel_gauge() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	await process_frame
	var bar: ProgressBar = world.get_node("hud_CanvasLayer/FuelBar")
	_check(not bar.visible, "fuel gauge visible with no ship selected")
	world.select_ship(world.ships[0])
	await process_frame
	_check(bar.visible, "fuel gauge not showing for the selected ship")
	_check(int(bar.value) == world.ships[0].fuel, "gauge %s != ship 1 fuel %d" % [bar.value, world.ships[0].fuel])
	world.select_ship(world.ships[1])
	await process_frame
	_check(int(bar.value) == world.ships[1].fuel, "gauge %s != ship 2 fuel %d" % [bar.value, world.ships[1].fuel])
	# Deselecting keeps the focus (and the gauge) on the last selected ship.
	world.select_ship(null)
	await process_frame
	_check(bar.visible, "fuel gauge should stay visible for the last selected ship")
	_check(int(bar.value) == world.ships[1].fuel, "gauge %s != ship 2 fuel %d after deselect" % [bar.value, world.ships[1].fuel])
	world.queue_free()
	await process_frame


func _test_fleet_order_display_follows_selection() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var mat := (world.get_node("hex_map_layer") as TileMapLayer).material as ShaderMaterial
	world.select_ship(world.ships[0])
	var t1 := Vector2i(10, -5)
	world._on_move_pressed()
	world._on_tile_clicked(t1)
	_check(mat.get_shader_parameter("has_move_target") == true, "ship 1's order not highlighted")
	_check(world.order_label.text != "", "order label empty for ship 1's active order")
	world.select_ship(world.ships[1])
	_check(mat.get_shader_parameter("has_move_target") == false, "highlight not cleared for ship 2 (no order)")
	_check(world.order_label.text == "", "label still shows ship 1's order: '%s'" % world.order_label.text)
	var t2 := _find_target(world, 1, 2)
	_check(t2 != Vector2i.MIN, "fixture: no valid target for ship 2 in seed 42")
	world._on_move_pressed()
	world._on_tile_clicked(t2)
	_check(mat.get_shader_parameter("has_move_target") == true, "ship 2's order not highlighted")
	_check(world.order_label.text.contains("(%d, %d)" % [t2.x, t2.y]), "label '%s' does not show ship 2's target" % world.order_label.text)
	world.select_ship(world.ships[0])
	_check(world.order_label.text.contains("(%d, %d)" % [t1.x, t1.y]), "label '%s' does not show ship 1's target after switching back" % world.order_label.text)
	world.queue_free()
	await process_frame


func _test_fleet_order_to_occupied_hex_rejected() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])
	var start: Vector2i = world.ships[0].hex
	var fuel_before: int = world.ships[0].fuel
	world._on_move_pressed()
	world._on_tile_clicked(world.ships[1].hex)
	_check(world.standing_order == null, "order to ship 2's hex was accepted")
	_check(not world.awaiting_order_target, "still in selection mode after rejection")
	_check(world.move_button.text == "Move To", "button should read Move To, reads '%s'" % world.move_button.text)
	world._on_end_turn_pressed()
	await process_frame
	_check(world.ships[0].hex == start, "ship 1 moved to %s without a valid order" % [world.ships[0].hex])
	_check(world.ships[0].fuel == fuel_before, "fuel changed without a move")
	world.queue_free()
	await process_frame


func _test_fleet_passability() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var a1 := HexCoords.tile_to_axial(world.ships[0].hex)
	var a2 := HexCoords.tile_to_axial(world.ships[1].hex)
	_check(world._passable_for_ship(world.ships[0], a1), "ship 1's own hex must stay passable to ship 1")
	_check(world._passable_for_ship(world.ships[1], a2), "ship 2's own hex must stay passable to ship 2")
	_check(not world._passable_for_ship(world.ships[0], a2), "ship 2's hex must block ship 1")
	_check(not world._passable_for_ship(world.ships[1], a1), "ship 1's hex must block ship 2")
	# Asteroid fields stay impassable for everyone (axial (7, -5) in seed 42).
	var asteroid := HexCoords.tile_to_axial(Vector2i(7, -2))
	_check(not world._passable_for_ship(world.ships[0], asteroid), "asteroid field passable to ship 1")
	_check(not world._passable_for_ship(world.ships[1], asteroid), "asteroid field passable to ship 2")
	world.queue_free()
	await process_frame


func _test_fleet_ship2_trip() -> void:
	# Per-ship order execution: ship 2 travels a two-hex order over two turns
	# while ship 1, with no order, stays put and spends no fuel.
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[1])
	var target := _find_target(world, 1, 2)
	_check(target != Vector2i.MIN, "fixture: no valid target for ship 2 in seed 42")
	var fuel_before: int = world.ships[1].fuel
	world._on_move_pressed()
	world._on_tile_clicked(target)
	_check(world.ships[1].standing_order == target, "order not set to %s" % [target])
	var turns := 0
	while world.ships[1].standing_order != null and turns < 10:
		world._on_end_turn_pressed()
		await process_frame
		turns += 1
	_check(turns == 2, "ship 2's trip took %d turns, expected 2" % turns)
	_check(world.ships[1].hex == target, "ship 2 at %s, expected %s" % [world.ships[1].hex, target])
	_check(world.ships[1].fuel < fuel_before, "fuel did not decrease over the trip")
	_check(world.ships[0].hex == Vector2i(10, 5), "ship 1 moved to %s without an order" % [world.ships[0].hex])
	_check(world.ships[0].fuel == 200, "ship 1 fuel is %d, expected the full 200" % world.ships[0].fuel)
	world.queue_free()
	await process_frame


func _test_fleet_click_deselects() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	world.select_ship(world.ships[1])
	_check(not world.move_button.disabled, "Move To disabled for a selected ship")
	_check(gm.get_system_at(world.ships[1].hex) != null, "fixture: no system on ship 2's hex")
	world._on_tile_clicked(world.ships[1].hex)
	_check(world.selected_ship == null, "clicking a system should deselect the ship")
	_check(world.move_button.disabled, "Move To should be disabled after deselection")
	# Deselecting must not move the camera focus back to ship 1.
	_check(world.focus_ship == world.ships[1], "camera focus should stay on ship 2 after deselecting")
	_check(world.get_focus_ship_node() == world.ship_nodes[1], "camera focus node should stay on ship 2")
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- pathfinding
# Pure tests of Pathfinder.find_path (no scene): the passability callable is
# injected, so the grid below is whatever the test wants it to be.

func _always_passable(_axial: Vector2i) -> bool:
	return true


## A valid path starts and ends where it should, every step is adjacent, and
## no step lands on a blocked cell (the start is never checked).
func _check_path_valid(path: Array, start: Vector2i, goal: Vector2i, blocked: Dictionary) -> void:
	if not _check(path.size() >= 1, "empty path"):
		return
	if not _check(path[0] == start, "starts at %s, expected %s" % [path[0], start]):
		return
	if not _check(path[path.size() - 1] == goal, "ends at %s, expected %s" % [path[path.size() - 1], goal]):
		return
	for i in range(1, path.size()):
		if not _check(HexCoords.distance(path[i - 1], path[i]) == 1, "step %d: %s -> %s not adjacent" % [i, path[i - 1], path[i]]):
			return
		if not _check(not blocked.has(path[i]), "step %d lands on blocked %s" % [i, path[i]]):
			return


func _test_path_straight_line() -> void:
	var start := Vector2i(0, 0)
	var goal := Vector2i(0, 5)
	var path = Pathfinder.find_path(start, goal, _always_passable)
	if not _check(path != null, "no path on an all-passable grid"):
		return
	var expected := HexCoords.distance(start, goal) + 1
	_check(path.size() == expected, "path size %d, expected %d" % [path.size(), expected])
	_check_path_valid(path, start, goal, {})
	# Determinism: the fixed neighbor order means the same inputs give the
	# same path.
	var again = Pathfinder.find_path(start, goal, _always_passable)
	_check(path == again, "two find_path calls differ: %s vs %s" % [path, again])
	# Start == goal: just the start.
	_check(Pathfinder.find_path(start, start, _always_passable) == [start], "start == goal should give [start], got %s" % [Pathfinder.find_path(start, start, _always_passable)])


func _test_path_detour() -> void:
	# Block the first hex of the direct line; the path must go around it.
	var start := Vector2i(0, 0)
	var goal := Vector2i(0, 3)
	var blocked := {Vector2i(0, 1): true}
	var passable := func(a: Vector2i) -> bool: return not blocked.has(a)
	var path = Pathfinder.find_path(start, goal, passable)
	if not _check(path != null, "expected a detour around the blocked hex"):
		return
	# The direct line needs (0, 1); with it blocked the shortest route is one
	# hop longer: (0, 0) -> (-1, 1) -> (-1, 2) -> (-1, 3) -> (0, 3).
	_check(path.size() == 5, "detour size %d, expected 5" % path.size())
	_check_path_valid(path, start, goal, blocked)


func _test_path_unreachable() -> void:
	# An impassable goal gives null, even when start == goal.
	var blocked := {Vector2i(0, 3): true}
	var passable := func(a: Vector2i) -> bool: return not blocked.has(a)
	_check(Pathfinder.find_path(Vector2i(0, 0), Vector2i(0, 3), passable) == null, "impassable goal should give null")
	_check(Pathfinder.find_path(Vector2i(0, 3), Vector2i(0, 3), passable) == null, "start == goal on an impassable cell should give null")
	# A goal enclosed by impassable neighbors is unreachable. The passable
	# region is a bounded disc (like the real, finite galaxy): on an
	# unbounded passable plane BFS would expand forever and never terminate.
	var goal := Vector2i(5, 5)
	var ring := {}
	for a in HexCoords.cells_around(goal, 1):
		if a != goal:
			ring[a] = true
	var enclosed_passable := func(a: Vector2i) -> bool:
		return HexCoords.distance(a, Vector2i.ZERO) <= 12 and not ring.has(a)
	_check(Pathfinder.find_path(Vector2i(0, 0), goal, enclosed_passable) == null, "enclosed goal should give null")


func _test_path_real_galaxy() -> void:
	# Real seed-42 pairs through the galaxy's own passability.
	var applier := _make_applier()
	_check(not applier.is_passable_axial(HexCoords.tile_to_axial(Vector2i(100, 0))), "off-galaxy hex is passable")
	var asteroid_tile := Vector2i(7, -2)  # axial (7, -5), an asteroid field in seed 42
	_check(not applier.is_passable_axial(HexCoords.tile_to_axial(asteroid_tile)), "asteroid field is passable")
	_check(applier.is_passable_axial(Vector2i.ZERO), "galaxy centre is not passable")

	var passable := func(a: Vector2i) -> bool: return applier.is_passable_axial(a)
	var start_axial := HexCoords.tile_to_axial(Vector2i(10, 5))
	# The straight corridor: 10 hexes from the start to Gamma V at tile (10, -5).
	var corridor_goal := HexCoords.tile_to_axial(Vector2i(10, -5))
	var p1 = Pathfinder.find_path(start_axial, corridor_goal, passable)
	if _check(p1 != null, "no path along the start corridor"):
		var expected := HexCoords.distance(start_axial, corridor_goal) + 1
		_check(p1.size() == expected, "corridor path size %d, expected %d" % [p1.size(), expected])
		_check_path_valid(p1, start_axial, corridor_goal, {})
	# Beside the asteroid field at axial (7, -5): tile (7, -1) is axial
	# (7, -4), adjacent to the field; the path must be valid and avoid it.
	var near_goal := HexCoords.tile_to_axial(Vector2i(7, -1))
	var p2 = Pathfinder.find_path(start_axial, near_goal, passable)
	if _check(p2 != null, "no path to the hex beside the asteroid field"):
		_check_path_valid(p2, start_axial, near_goal, {Vector2i(7, -5): true})
	applier.hex_map_layer.free()
	applier.free()
