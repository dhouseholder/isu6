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
const EXPECTED_HEX_COUNT := 1951  # 3*R*(R+1)+1 for R = 25
## The End Turn button's scene background while it reads "Next Idle Ship" (the
## amber StyleBoxFlat in src/world.tscn); green while it reads "End Turn".
const END_TURN_AMBER := Color(0.721569, 0.52549, 0.0431373, 1)
## The two-ship roster the test worlds build from. The shipped
## data/fleet.json no longer starts Ship 2 (a new game starts with Ship 1
## only), but the fleet tests still exercise the two-ship seed-42 fixture
## fleet, so every test world points at this fixture instead. The one test
## that pins the shipped roster (_test_new_game_starts_with_ship_one_only)
## builds its world from data/fleet.json directly.
const TEST_FLEET_PATH := "res://tests/fixtures/fleet.json"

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
const SYSTEM_KEYS := ["position", "type", "name", "planets", "resources", "danger_level", "explored", "visited", "galaxy_id"]

var _passed := 0
var _failed := 0
var _current := ""
var _mode := "full"  # "full" runs every test; "only" runs one (--only-index)
var _timed_out := false
var _watchdog_gen := 0  # bumped per armed watchdog; makes stale timers no-ops


# _initialize (not _init) so the scene tree is running and tests can await frames.
func _initialize() -> void:
	# The save file is redirected for the whole suite: the world saves at the
	# end of every turn, and no test may ever touch the real
	# user://savegame.json. A stale file from a crashed run is removed first.
	var savegame: Variant = root.get_node("SaveGame")
	savegame.save_path = "user://test_savegame.json"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(savegame.save_path))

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
		["non-star systems: nebula fuel, asteroid deposits, empty space blank", _test_non_star_systems],
		["nebulae: always exactly one fuel deposit, 20-100", _test_nebula_fuel],
		["asteroid fields: minerals always 100-200, radioactives half the time 50-150", _test_asteroid_resources],
		["star system contents", _test_star_systems],
		["star systems: each of the four resources at half chance", _test_star_system_resources],
		["star systems: science deposit is 10 points per planet", _test_science_generation],
		["planets: counts by star class, sizes uniform, types by size", _test_planet_distribution],
		["star classes: 50% dwarfs, 25% yellow/orange, 25% giants", _test_star_class_distribution],
		["galaxy is 95% empty, mix kept", _test_type_distribution],
		["seed: same seed reproduces, different seeds differ", _test_seed_reproduces_and_differs],
		["per-galaxy seeds and galaxy_id stamping", _test_seed_for_galaxy],
		["golden snapshot (seed 42)", _test_golden.bind(update_golden)],
		["map: a graphic per system type, on hex centers", _test_map_graphics_per_type_on_hex_centers],
		["map: asteroid chunks are simple polygons", _test_asteroid_chunks_are_simple],
		["map: asteroid chunks rotate slowly and independently", _test_asteroid_chunks_rotate],
		["map: star graphic size follows the star class", _test_star_graphic_sizes],
		["map: switching galaxies rebuilds the graphics", _test_galaxy_switch_rebuilds_graphics],
		["applier stores generated galaxy", _test_applier_stores_galaxy],
		["applier: active galaxy and accessors", _test_applier_active_galaxy],
		["applier: fog is per galaxy", _test_applier_per_galaxy_fog],
		["applier: on-demand galaxies via ensure_galaxy()", _test_applier_ensure_galaxy],
		["get_system_at lookups", _test_get_system_at],
		["axial/tile conversion round-trips", _test_coord_round_trip],
		["axial neighbors are the six adjacent hexes", _test_axial_neighbors],
		["world.gd standing order travels a distant hex", _test_standing_order_travels_distant_hex],
		["world: order to an asteroid field is rejected", _test_order_rejected_on_asteroid_field],
		["world: order to an unreachable hex is rejected", _test_order_rejected_when_no_route],
		["world: cancel orders clears the active order", _test_cancel_orders_clears_order],
		["world: cancel orders also cancels a queued warp", _test_cancel_orders_cancels_warp],
		["world: the Wait button orders the focus ship to hold position", _test_wait_button],
		["world: the order route highlights the path in blue", _test_order_path_highlight],
		["world: the selected ship's hex is highlighted green", _test_selected_ship_hex_highlight],
		["world: map cells are exactly the galaxy", _test_world_cells_match_galaxy],
		["world: background clip matches the galaxy", _test_background_clip_synced],
		["world: music cycles the royalty-free tracks shuffled, 15 dB below full volume", _test_world_music],
		["menu: the Menu button opens the menu and Settings swaps to the settings menu", _test_game_menu],
		["menu: the Menu button sits top-right and the system panel opens below it", _test_menu_button_layout],
		["settings: the music checkbox pauses and resumes the world music", _test_music_setting],
		["settings: the music setting persists between sessions", _test_settings_persist],
		["title: the title track stays off while music is disabled", _test_title_music_off],
		["save: the end of each turn saves the game state", _test_save_at_end_of_turn],
		["save: the fleet, galaxies, fog and selection round-trip", _test_save_round_trip],
		["save: a queued warp survives the round trip", _test_save_warp_round_trip],
		["save: a WAIT order survives the round trip", _test_save_wait_round_trip],
		["save: drained resource deposits and the stores survive the round trip", _test_save_resource_deposits_round_trip],
		["title: Exit, New Game and Continue; Continue is disabled without a save", _test_title_continue_buttons],
		["save: the in-game menu's Exit Game button saves and quits", _test_exit_game_saves],
		["world: sfx play on on-screen moves and warp animations", _test_sfx],
		["world: clicking a tile selects its system and opens the info panel", _test_world_click_selects_and_opens_panel],
		["camera: two-finger pinch zooms anchored on the midpoint, clamped", _test_pinch_zoom],
		["map: taps fire on finger lift, drags and a second finger cancel them", _test_tap_vs_pinch],
		["info panel: star and non-star system details", _test_panel_star_and_non_star],
		["info panel: closes with button and Esc", _test_panel_closes],
		["mark_visited sets flags and signals once", _test_mark_visited],
		["world: start and moves mark hexes visited", _test_world_marks_visited],
		["world: open panel updates when its hex is visited", _test_panel_updates_on_visit],
		["world: fuel costs are fixed per tile and deterministic", _test_fuel_costs_are_fixed],
		["harvest: a harvester collects fuel, minerals, radioactives and food, draining the deposits", _test_harvester],
		["harvest: a science lab collects 5 science per turn, draining the system's science", _test_science_lab],
		["ui: the resource status bar shows the fleet's stores across the top", _test_resource_status_bar],
		["sight: radius 3 is visible, the rest unseen", _test_sight_initial],
		["sight: hexes left behind stay seen", _test_sight_remembers],
		["sight: a move reveals the discs swept along its path", _test_sight_swept_along_path],
		["sight: two ships with different sensors see different discs", _test_sight_per_ship_discs],
		["sight: moving a ship updates only its own disc", _test_sight_move_updates_own_disc],
		["sight: a sensorless ship sees a radius-1 disc", _test_sight_sensorless_radius_one],
		["sight: moving in one galaxy leaves the other's fog intact", _test_move_one_galaxy_leaves_the_other],
		["sight: only visible systems can be selected", _test_sight_gates_clicks],
		["sight: panel closes when its system leaves sight", _test_sight_closes_panel],
		["sight: map shader gets the fog state", _test_sight_fog_on_map],
		["fleet: two ships start on distinct passable hexes", _test_fleet_roster_starts],
		["fleet: a new game starts with Ship 1 only", _test_new_game_starts_with_ship_one_only],
		["fleet: menu opens, lists the ships, closes on selection and Esc", _test_fleet_menu],
		["fleet: orders and their display follow the selected ship", _test_fleet_orders_and_display_follow_selection],
		["fleet: fuel gauge keeps the last selected ship's tank", _test_fleet_fuel_gauge],
		["fleet: ordering to another ship's hex is rejected", _test_fleet_order_to_occupied_hex_rejected],
		["fleet: hexes are blocked for the other ships only", _test_fleet_passability],
		["fleet: a ship's trip executes over multiple turns", _test_fleet_ship2_trip],
		["fleet: clicking a system keeps the ship selected", _test_fleet_click_keeps_selection],
		["fleet: the Next Ship button cycles selection", _test_next_ship_button],
		["fleet: the End Turn button cycles idle ships before ending the turn", _test_end_turn_button_idle_cycle],
		["fleet: selecting a ship switches the active galaxy", _test_select_ship_switches_active_galaxy],
		["fleet: ship nodes follow the active galaxy", _test_ship_nodes_follow_active_galaxy],
		["fleet: _load_fleet validates the galaxy id", _test_load_fleet_rejects_bad_galaxy],
		["world: the hop animation cruises through intermediate hexes", _test_hop_cruises_through_intermediate_hexes],
		["components: catalog loads and skips malformed entries", _test_component_catalog],
		["components: stats_of cache, unknown types, missing file", _test_component_catalog_stats_of],
		["ship: components stat() aggregation and sight_radius()", _test_ship_components],
		["components: fleet.json wiring — loadout, defaults, validation", _test_load_fleet_components],
		["warp: catalog and has_warp_drive() wiring", _test_warp_drive_wiring],
		["warp: the Warp button queues the focus ship", _test_warp_button],
		["components: the ship info panel's Components button opens the components screen", _test_components_panel],
		["hulls: catalog loads data/hulls.json and skips malformed entries", _test_hull_catalog],
		["hulls: definition_of cache, unknown types and the built-in fallback", _test_hull_catalog_fallback],
		["hulls: ship nodes draw their hull type's definition", _test_ship_node_hulls],
		["tech: the tech tree loader reads data/techtree.json and skips malformed entries", _test_techtree_loader],
		["tech: the Tech button opens the tree; researching the warp drive pays, grants and is one-time", _test_tech_tree_research],
		["tech: a researched technology survives the save round trip", _test_research_save_round_trip],
		["warp: the warp resolves at end of turn into a generated galaxy", _test_warp_resolves_at_end_of_turn],
		["warp: the galaxy swap is deferred behind the warp animation", _test_warp_animation_timing],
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
	# Hermetic start: the world auto-saves at the end of every turn, so a test
	# that ends a turn leaves the (redirected) save file behind. The per-test
	# runner hides this with a fresh process per test; the single-process run
	# (CI) does not, so every test starts from no save — the save test and the
	# title screen's Continue-disabled check both assume that.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(_savegame().save_path))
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
	_check(result.keys().size() == 3 and result.has("systems") and result.has("seed") and result.has("galaxy_id"), "result keys: %s" % [result.keys()])
	_check(result["seed"] == GALAXY_SEED, "seed echoed back as %s" % [result["seed"]])
	_check(result["galaxy_id"] == 0, "galaxy_id echoed back as %s" % [result["galaxy_id"]])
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
		if s.type == Gen.SystemType.STAR_SYSTEM:
			expected.append("star_class")
		expected.sort()
		if not _check(keys == expected, "%s keys %s" % [pos, keys]):
			return
		if not _check(s.position == pos, "%s position field is %s" % [pos, s.position]):
			return
		if not _check(s.type in Gen.SystemType.values(), "%s bad type %s" % [pos, s.type]):
			return
		if not _check(s.explored == false and s.visited == false, "%s explored/visited not false" % [pos]):
			return
		if not _check(s.galaxy_id == 0, "%s galaxy_id is %s, expected 0" % [pos, s.galaxy_id]):
			return
		if s.type == Gen.SystemType.STAR_SYSTEM:
			if not _check(s.star_class in Gen.StarClass.values(), "%s bad star_class %s" % [pos, s.star_class]):
				return
		elif not _check(not s.has("star_class"), "%s non-star system carries a star_class" % [pos]):
			return


func _test_non_star_systems() -> void:
	var systems: Dictionary = _make_galaxy()["systems"]
	for pos in systems:
		var s: Dictionary = systems[pos]
		if s.type == Gen.SystemType.STAR_SYSTEM:
			continue
		var ok: bool = s.name == "" and s.planets.is_empty() and s.danger_level == 0
		if s.type == Gen.SystemType.NEBULA:
			# Nebulae always hold exactly one fuel deposit, 20-100.
			ok = ok and s.resources.size() == 1 \
				and s.resources[0].keys().size() == 2 and s.resources[0].type == "fuel" \
				and s.resources[0].amount >= Gen.NEBULA_FUEL_MIN \
				and s.resources[0].amount <= Gen.NEBULA_FUEL_MAX
		elif s.type == Gen.SystemType.ASTEROID_FIELD:
			# Asteroid fields always hold minerals (100-200), and may hold
			# radioactives (50-150); nothing else.
			var has_minerals := false
			for res in s.resources:
				if not (res.keys().size() == 2):
					ok = false
					break
				if res.type == "minerals":
					has_minerals = true
					ok = ok and res.amount >= Gen.ASTEROID_MINERAL_MIN \
						and res.amount <= Gen.ASTEROID_MINERAL_MAX
				elif res.type == "radioactives":
					ok = ok and res.amount >= Gen.ASTEROID_RADIOACTIVE_MIN \
						and res.amount <= Gen.ASTEROID_RADIOACTIVE_MAX
				else:
					ok = false
					break
			ok = ok and has_minerals
		else:
			ok = ok and s.resources.is_empty()
		if not _check(ok, "%s non-star system has content: %s" % [pos, s]):
			return


## Nebulae are fuel reservoirs: over many seeds every nebula holds exactly one
## fuel deposit rolled uniformly between 20 and 100 (both ends of the range
## show up across enough nebulae).
func _test_nebula_fuel() -> void:
	var nebulae := 0
	var min_amount := 10000
	var max_amount := -1
	var seeds := 40
	for i in seeds:
		var systems: Dictionary = _make_galaxy(100 + i)["systems"]
		for pos in systems:
			var s: Dictionary = systems[pos]
			if s.type == Gen.SystemType.NEBULA:
				nebulae += 1
				if not _check(s.resources.size() == 1 and s.resources[0].keys().size() == 2 \
						and s.resources[0].type == "fuel",
						"%s: nebula resources %s, expected exactly one fuel deposit" % [pos, s.resources]):
					return
				var amount: int = s.resources[0].amount
				if not _check(amount >= Gen.NEBULA_FUEL_MIN and amount <= Gen.NEBULA_FUEL_MAX,
						"%s: nebula fuel %d outside %d..%d" % [pos, amount, Gen.NEBULA_FUEL_MIN, Gen.NEBULA_FUEL_MAX]):
					return
				min_amount = mini(min_amount, amount)
				max_amount = maxi(max_amount, amount)
	_check(nebulae > 0, "no nebulae generated at all")
	_check(min_amount <= Gen.NEBULA_FUEL_MIN + 5 and max_amount >= Gen.NEBULA_FUEL_MAX - 5,
		"%d nebulae span %d..%d, expected the range to reach both ends of %d..%d" % [
			nebulae, min_amount, max_amount, Gen.NEBULA_FUEL_MIN, Gen.NEBULA_FUEL_MAX])


## Asteroid fields are mineral-rich: over many seeds every field holds exactly
## one minerals deposit (100-200, both ends showing up across enough fields),
## about half of them also hold a radioactives deposit (50-150), and nothing
## else. Loose bounds; the golden test pins the exact output.
func _test_asteroid_resources() -> void:
	var fields := 0
	var with_radioactives := 0
	var min_minerals := 10000
	var max_minerals := -1
	var min_radioactive := 10000
	var max_radioactive := -1
	var seeds := 40
	for i in seeds:
		var systems: Dictionary = _make_galaxy(100 + i)["systems"]
		for pos in systems:
			var s: Dictionary = systems[pos]
			if s.type != Gen.SystemType.ASTEROID_FIELD:
				continue
			fields += 1
			if not _check(s.resources.size() >= 1 and s.resources.size() <= 2,
					"%s: asteroid field resources %s, expected minerals plus an optional radioactives deposit" % [pos, s.resources]):
				return
			if s.resources[0].type != "minerals":
				_check(false, "%s: asteroid field's first resource is %s, expected minerals" % [pos, s.resources[0].type])
				return
			var minerals: int = s.resources[0].amount
			if not _check(minerals >= Gen.ASTEROID_MINERAL_MIN and minerals <= Gen.ASTEROID_MINERAL_MAX,
					"%s: asteroid minerals %d outside %d..%d" % [pos, minerals, Gen.ASTEROID_MINERAL_MIN, Gen.ASTEROID_MINERAL_MAX]):
				return
			min_minerals = mini(min_minerals, minerals)
			max_minerals = maxi(max_minerals, minerals)
			if s.resources.size() == 2:
				with_radioactives += 1
				if s.resources[1].type != "radioactives":
					_check(false, "%s: asteroid field's second resource is %s, expected radioactives" % [pos, s.resources[1].type])
					return
				var radioactive: int = s.resources[1].amount
				if not _check(radioactive >= Gen.ASTEROID_RADIOACTIVE_MIN and radioactive <= Gen.ASTEROID_RADIOACTIVE_MAX,
						"%s: asteroid radioactives %d outside %d..%d" % [pos, radioactive, Gen.ASTEROID_RADIOACTIVE_MIN, Gen.ASTEROID_RADIOACTIVE_MAX]):
					return
				min_radioactive = mini(min_radioactive, radioactive)
				max_radioactive = maxi(max_radioactive, radioactive)
	_check(fields > 0, "no asteroid fields generated at all")
	_check(with_radioactives > 0, "no asteroid field held radioactives in %d fields" % fields)
	var radio_share: float = float(with_radioactives) / float(fields)
	_check(radio_share > 0.35 and radio_share < 0.65, "radioactives share %.3f, expected about 0.5" % radio_share)
	_check(min_minerals <= Gen.ASTEROID_MINERAL_MIN + 5 and max_minerals >= Gen.ASTEROID_MINERAL_MAX - 5,
		"%d fields span minerals %d..%d, expected the range to reach both ends of %d..%d" % [
			fields, min_minerals, max_minerals, Gen.ASTEROID_MINERAL_MIN, Gen.ASTEROID_MINERAL_MAX])
	_check(min_radioactive <= Gen.ASTEROID_RADIOACTIVE_MIN + 5 and max_radioactive >= Gen.ASTEROID_RADIOACTIVE_MAX - 5,
		"%d fields span radioactives %d..%d, expected the range to reach both ends of %d..%d" % [
			with_radioactives, min_radioactive, max_radioactive, Gen.ASTEROID_RADIOACTIVE_MIN, Gen.ASTEROID_RADIOACTIVE_MAX])


func _test_star_systems() -> void:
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
		if not _check(s.danger_level >= 0 and s.danger_level <= 5, "%s danger %s" % [pos, s.danger_level]):
			return
		# Each planet is a size/type pair legal for its size (the per-star-class
		# count ranges and the uniformity are pinned by _test_planet_distribution).
		for p in s.planets:
			if not _check(p.keys().size() == 2 and p.size in Gen.PlanetSize.values() \
					and p.type in Gen.PlanetType.values(), "%s bad planet %s" % [pos, p]):
				return
			var allowed: Array = Gen.SMALL_PLANET_TYPES
			if p.size == Gen.PlanetSize.LARGE:
				allowed = Gen.LARGE_PLANET_TYPES
			elif p.size == Gen.PlanetSize.HUGE:
				allowed = [Gen.PlanetType.GAS]
			if not _check(p.type in allowed, "%s planet %s cannot be %s" % [pos,
					Gen.PlanetSize.keys()[p.size], Gen.PlanetType.keys()[p.type]]):
				return
		# Resources: fuel, minerals, radioactives, food and science, each at
		# most once; the four rolled ones stay within their own range (the half
		# chances are pinned by _test_star_system_resources) and science is
		# exactly 10 points per planet (derived, not rolled).
		var seen := []
		for res in s.resources:
			if not _check(res.keys().size() == 2 and res.type in ["fuel", "minerals", "radioactives", "food", "science"], "%s bad resource %s" % [pos, res]):
				return
			if res.type == "science":
				var expected_science: int = Gen.SYSTEM_SCIENCE_PER_PLANET * s.planets.size()
				if not _check(res.amount == expected_science, "%s science %s, expected %d (%d per planet, %d planets)" % [pos, res.amount, expected_science, Gen.SYSTEM_SCIENCE_PER_PLANET, s.planets.size()]):
					return
			else:
				var lo: int
				var hi: int
				match res.type:
					"fuel":
						lo = Gen.SYSTEM_FUEL_MIN
						hi = Gen.SYSTEM_FUEL_MAX
					"minerals":
						lo = Gen.SYSTEM_MINERAL_MIN
						hi = Gen.SYSTEM_MINERAL_MAX
					"radioactives":
						lo = Gen.SYSTEM_RADIOACTIVE_MIN
						hi = Gen.SYSTEM_RADIOACTIVE_MAX
					_:
						lo = Gen.SYSTEM_FOOD_MIN
						hi = Gen.SYSTEM_FOOD_MAX
				if not _check(res.amount >= lo and res.amount <= hi, "%s %s amount %s outside %d..%d" % [pos, res.type, res.amount, lo, hi]):
					return
			if not _check(not (res.type in seen), "%s duplicate resource %s" % [pos, res.type]):
				return
			seen.append(res.type)
	_check(stars > 0, "no star systems generated at all")


## Star system deposits: over many seeds each of fuel, minerals, radioactives
## and food shows up on about half of all star systems (every type shows up),
## and no system ever carries two of the same type. Loose bounds; the golden
## test pins the exact output. Science is skipped here — it is derived from the
## planet count, not rolled (pinned by _test_science_generation), so it is on
## every star system and would skew the half-chance shares.
func _test_star_system_resources() -> void:
	var type_counts := {"fuel": 0, "minerals": 0, "radioactives": 0, "food": 0}
	var stars := 0
	var seeds := 40
	for i in seeds:
		var systems: Dictionary = _make_galaxy(100 + i)["systems"]
		for pos in systems:
			var s: Dictionary = systems[pos]
			if s.type != Gen.SystemType.STAR_SYSTEM:
				continue
			stars += 1
			var seen := []
			for res in s.resources:
				if res.type == "science":
					continue
				if not (res.type in type_counts):
					_check(false, "%s: star system carries unknown resource %s" % [pos, res.type])
					return
				if res.type in seen:
					_check(false, "%s: star system carries %s twice" % [pos, res.type])
					return
				seen.append(res.type)
				type_counts[res.type] += 1
	_check(stars > 0, "no star systems generated at all")
	for type in type_counts:
		var share: float = float(type_counts[type]) / float(stars)
		_check(type_counts[type] > 0, "no star system held %s in %d systems" % [type, stars])
		_check(share > 0.4 and share < 0.6, "%s share %.3f, expected about 0.5" % [type, share])


## Science generation: every star system carries exactly one science deposit
## of SYSTEM_SCIENCE_PER_PLANET (10) points per planet — a 5-planet system
## holds 50, a 0-planet system holds 0 — while nebulae, asteroid fields and
## empty space (no planets) carry none. Over many seeds both a planetless and
## a planet-carrying system show up, so a constant amount cannot pass. Loose
## bounds; the golden test pins the exact output.
func _test_science_generation() -> void:
	var with_planets := 0
	var without_planets := 0
	var stars := 0
	var seeds := 20
	for i in seeds:
		var systems: Dictionary = _make_galaxy(200 + i)["systems"]
		for pos in systems:
			var s: Dictionary = systems[pos]
			var science_deposits := 0
			var science_amount := -1
			for res in s.resources:
				if res.type == "science":
					science_deposits += 1
					science_amount = int(res.amount)
			if s.type == Gen.SystemType.STAR_SYSTEM:
				stars += 1
				if s.planets.is_empty():
					without_planets += 1
				else:
					with_planets += 1
				var expected: int = Gen.SYSTEM_SCIENCE_PER_PLANET * s.planets.size()
				if not _check(science_deposits == 1, "%s: star system carries %d science deposits, expected 1" % [pos, science_deposits]):
					return
				if not _check(science_amount == expected, "%s: science %d, expected %d (%d per planet, %d planets)" % [pos, science_amount, expected, Gen.SYSTEM_SCIENCE_PER_PLANET, s.planets.size()]):
					return
			elif not _check(science_deposits == 0, "%s: %s carries science without planets" % [pos, Gen.SystemType.keys()[s.type]]):
				return
	_check(stars > 0, "no star systems generated at all")
	_check(with_planets > 0 and without_planets > 0, "fixture: expected both planet-carrying (%d) and planetless (%d) star systems" % [with_planets, without_planets])


func _test_planet_distribution() -> void:
	# Over many seeds: every star system's planet count stays within its star
	# class's range (red/white dwarfs 0-2, yellow/orange dwarfs 0-5, giants
	# 0-3), the five sizes show up with roughly equal shares, and each planet's
	# type is within its size's allowed set (Huge is always Gas). Loose bounds;
	# the golden test pins the exact output.
	var size_counts := {}
	for sz in Gen.PlanetSize.values():
		size_counts[sz] = 0
	var type_counts := {}
	for t in Gen.PlanetType.values():
		type_counts[t] = 0
	var seeds := 40
	for i in seeds:
		var systems: Dictionary = _make_galaxy(100 + i)["systems"]
		for pos in systems:
			var s: Dictionary = systems[pos]
			if s.type != Gen.SystemType.STAR_SYSTEM:
				continue
			var max_count := 5
			match s.star_class:
				Gen.StarClass.RED_DWARF, Gen.StarClass.WHITE_DWARF:
					max_count = 2
				Gen.StarClass.WHITE_GIANT, Gen.StarClass.RED_GIANT, Gen.StarClass.BLUE_GIANT:
					max_count = 3
			if not _check(s.planets.size() <= max_count,
					"%s: %d planets on a %s star" % [pos, s.planets.size(), Gen.StarClass.keys()[s.star_class]]):
				return
			for p in s.planets:
				size_counts[p.size] += 1
				type_counts[p.type] += 1
	var planets := 0
	for sz in size_counts:
		planets += size_counts[sz]
	_check(planets > 0, "no planets generated at all")
	for sz in Gen.PlanetSize.values():
		var share: float = float(size_counts[sz]) / float(planets)
		_check(share > 0.15 and share < 0.25, "size %s share %.3f, expected about 0.2" % [Gen.PlanetSize.keys()[sz], share])
	for t in Gen.PlanetType.values():
		_check(type_counts[t] > 0, "no %s planets in %d galaxies" % [Gen.PlanetType.keys()[t], seeds])


func _test_star_class_distribution() -> void:
	# Over many seeds the star classes split into 50% red/white dwarfs, 25%
	# yellow/orange dwarfs and 25% white/red/blue giants, each group split
	# evenly, and every class shows up. Loose bounds; the golden test pins
	# the exact output.
	var counts := {}
	for c in Gen.StarClass.values():
		counts[c] = 0
	var seeds := 40
	for i in seeds:
		var systems: Dictionary = _make_galaxy(100 + i)["systems"]
		for pos in systems:
			var s: Dictionary = systems[pos]
			if s.type == Gen.SystemType.STAR_SYSTEM:
				counts[s.star_class] += 1
	var stars := 0
	for c in counts:
		stars += counts[c]
	_check(stars > 0, "no star systems generated at all")
	var dwarfs: float = float(counts[Gen.StarClass.RED_DWARF] + counts[Gen.StarClass.WHITE_DWARF]) / float(stars)
	var yellow_orange: float = float(counts[Gen.StarClass.YELLOW_DWARF] + counts[Gen.StarClass.ORANGE_DWARF]) / float(stars)
	var giants: float = float(counts[Gen.StarClass.WHITE_GIANT] + counts[Gen.StarClass.RED_GIANT] + counts[Gen.StarClass.BLUE_GIANT]) / float(stars)
	_check(dwarfs > 0.44 and dwarfs < 0.56, "dwarfs %.3f, expected about 0.5" % dwarfs)
	_check(yellow_orange > 0.19 and yellow_orange < 0.31, "yellow/orange dwarfs %.3f, expected about 0.25" % yellow_orange)
	_check(giants > 0.19 and giants < 0.31, "giants %.3f, expected about 0.25" % giants)
	for c in Gen.StarClass.values():
		_check(counts[c] > 0, "no %s in %d galaxies" % [Gen.StarClass.keys()[c], seeds])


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


func _test_seed_reproduces_and_differs() -> void:
	# The seed determines everything: different seeds give different galaxies.
	var a := _serialize(_make_galaxy(7))
	var c := _serialize(_make_galaxy(8))
	_check(a != c, "different galaxy seeds produced the same galaxy")
	# Fresh instances with the same seed must match (was broken: rng unseeded).
	var s1 := _serialize(Gen.new().generate_galaxy(GALAXY_SEED))
	var s2 := _serialize(Gen.new().generate_galaxy(GALAXY_SEED))
	_check(s1 == s2, "two fresh generators with the same seed differ")
	# Reusing one instance must also match: generate_galaxy reseeds every call,
	# so earlier calls on the same generator can't shift it.
	var gen = Gen.new()
	gen.generate_galaxy(99)
	var s3 := _serialize(gen.generate_galaxy(GALAXY_SEED))
	_check(s1 == s3, "a reused generator gave a different galaxy for the same seed")


func _test_seed_for_galaxy() -> void:
	# Galaxy 0 keeps the game seed unchanged (its generation and the golden
	# snapshot must not shift); every other galaxy derives its own seed from
	# the game seed.
	_check(Gen.seed_for_galaxy(GALAXY_SEED, 0) == GALAXY_SEED, "galaxy 0 seed changed to %d" % Gen.seed_for_galaxy(GALAXY_SEED, 0))
	var s1 := Gen.seed_for_galaxy(GALAXY_SEED, 1)
	var s2 := Gen.seed_for_galaxy(GALAXY_SEED, 2)
	_check(s1 != GALAXY_SEED and s2 != GALAXY_SEED, "derived seeds equal the game seed: %d, %d" % [s1, s2])
	_check(s1 != s2, "galaxies 1 and 2 derived the same seed")
	# Deterministic across calls: it is static and pure.
	_check(Gen.seed_for_galaxy(GALAXY_SEED, 1) == s1, "seed_for_galaxy(%d, 1) is not deterministic" % GALAXY_SEED)
	_check(Gen.seed_for_galaxy(GALAXY_SEED, 2) == s2, "seed_for_galaxy(%d, 2) is not deterministic" % GALAXY_SEED)
	# A derived seed generates a galaxy like any other, and generate_galaxy
	# stamps its galaxy_id on the result and on every system (no RNG spent).
	var g := Gen.new().generate_galaxy(s1, 1)
	_check(g["seed"] == s1 and g["galaxy_id"] == 1, "galaxy record for id 1: seed %s, id %s" % [g["seed"], g["galaxy_id"]])
	var bad := []
	for axial in g["systems"]:
		if g["systems"][axial].galaxy_id != 1:
			bad.append(axial)
	_check(bad.is_empty(), "%d systems without galaxy_id 1, first %s" % [bad.size(), bad.slice(0, 3)])
	# The default id is 0, so existing callers are untouched.
	var g0 := Gen.new().generate_galaxy(GALAXY_SEED)
	_check(g0["galaxy_id"] == 0, "default galaxy_id is %s, expected 0" % [g0["galaxy_id"]])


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
		var sc: String = Gen.StarClass.keys()[s.star_class] if s.type == Gen.SystemType.STAR_SYSTEM else "-"
		var pl := PackedStringArray()
		for p in s.planets:
			pl.append("%s:%s" % [Gen.PlanetSize.keys()[p.size], Gen.PlanetType.keys()[p.type]])
		lines.append("%d,%d|t=%d|sc=%s|n=%s|p=%d|pl=%s|d=%d|e=%s|v=%s|r=%s" % [
			pos.x, pos.y, s.type, sc, s.name, s.planets.size(), ",".join(pl), s.danger_level,
			s.explored, s.visited, ",".join(res)])
	return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- map applier

func _test_map_graphics_per_type_on_hex_centers() -> void:
	# Every non-empty system gets its own graphic on the map, sitting at the
	# center of its system's hex; catches a new type added to the generator
	# but not to the HexMap.
	var ctx := await _make_map()
	var map: HexMap = ctx["map"]
	var systems: Dictionary = ctx["gm"].galaxy_data["systems"]
	_check(map._graphics.size() > 0, "no system graphics at all")
	var types_on_map := {}
	var misplaced := []
	for g in map._graphics:
		types_on_map[g.system.type] = true
		var want := HexCoords.tile_center(HexCoords.axial_to_tile(g.system.position), map.TILE_SIZE)
		if g.position != want:
			misplaced.append("%s at %s, expected %s" % [g.system.position, g.position, want])
	_check(misplaced.is_empty(), "graphics off their hex centers, first %s" % [misplaced.slice(0, 3)])
	var types_in_galaxy := {}
	for axial in systems:
		var t = systems[axial].type
		if t != GalaxyGenerator.SystemType.EMPTY:
			types_in_galaxy[t] = true
	_check(types_on_map == types_in_galaxy, "map types %s, galaxy types %s" % [types_on_map.keys(), types_in_galaxy.keys()])
	_free_map(ctx)


func _test_asteroid_chunks_are_simple() -> void:
	# Asteroid chunks are drawn with draw_colored_polygon(), whose ear-clipping
	# triangulation refuses a self-intersecting polygon ("Invalid polygon data,
	# triangulation failed") and drops the chunk without a word to the player.
	# The chunk vertices used to be placed at unsorted random angles, so a good
	# share of the fields silently lost chunks. Every chunk must be a simple
	# polygon: enough distinct vertices, no crossing edges, and a triangulation
	# that succeeds.
	var seeds := [GALAXY_SEED, 1, 7, 123, 999]
	var chunks := 0
	for seed in seeds:
		var systems: Dictionary = _make_galaxy(seed)["systems"]
		var graphics: Array = []
		for axial in systems:
			var s: Dictionary = systems[axial]
			if s.type != GalaxyGenerator.SystemType.ASTEROID_FIELD:
				continue
			# Build the graphic the way the map does, so the chunks checked are
			# the ones _draw_asteroids() hands to the renderer.
			var g := HexMap.SystemGraphic.new()
			g.system = s
			g.seed_value = seed
			graphics.append(g)
			root.add_child(g)
		# The chunks are built in _ready(), on the frame the graphics enter the
		# tree.
		await process_frame
		for g in graphics:
			for chunk in g._asteroids:
				chunks += 1
				var bad := _first_polygon_problem(chunk.verts, "seed %d hex %s" % [seed, g.system.position])
				if bad != "":
					for old in graphics:
						old.queue_free()
					_check(false, bad)
					return
			g.queue_free()
	_check(chunks > 0, "no asteroid chunks built for seeds %s" % [seeds])


func _test_asteroid_chunks_rotate() -> void:
	# Asteroid fields animate: every chunk spins slowly around its own center
	# at its own seeded rate (spin, rad/s, either direction), so each field
	# turns gently and its chunks independently. Only asteroid fields
	# process; star and nebula graphics stay still. The spin rolls come from
	# the same per-hex seed as the chunk shapes, so a seed always rebuilds
	# the same field.
	var ctx := await _make_map()
	var map: HexMap = ctx["map"]
	var fields := 0
	var chunks := 0
	for g in map._graphics:
		var s: Dictionary = g.system
		if s.type != GalaxyGenerator.SystemType.ASTEROID_FIELD:
			if not _check(not g.is_processing(), "a graphic at %s processes but is not an asteroid field" % s.position):
				_free_map(ctx)
				return
			continue
		fields += 1
		if not _check(g.is_processing(), "the asteroid field at %s does not process" % s.position):
			_free_map(ctx)
			return
		var spins := {}
		for chunk in g._asteroids:
			chunks += 1
			if not _check(absf(chunk.spin) >= 0.08 and absf(chunk.spin) <= 0.25,
					"spin %f outside 0.08..0.25 at %s" % [chunk.spin, s.position]):
				_free_map(ctx)
				return
			spins[chunk.spin] = true
		# Chunks of one field spin independently: no two share a rate.
		if not _check(spins.size() == g._asteroids.size(), "two chunks share a spin rate at %s" % s.position):
			_free_map(ctx)
			return
		# The animation itself: _process advances every chunk by its own rate.
		var before := []
		for chunk in g._asteroids:
			before.append(chunk.angle)
		g._process(0.5)
		for i in g._asteroids.size():
			var expected: float = before[i] + g._asteroids[i].spin * 0.5
			if not _check(is_equal_approx(g._asteroids[i].angle, expected),
					"chunk %d angle did not advance by spin * delta at %s" % [i, s.position]):
				_free_map(ctx)
				return
	_check(fields > 0, "the seed 42 galaxy has no asteroid fields")
	_check(chunks > 0, "no asteroid chunks built")
	# Determinism: rebuilding a field from the same seed and hex produces the
	# same chunks, spins and centers included.
	var asteroid_axial := _find_asteroid_axial(map._gm.galaxy_data["systems"])
	if not _check(asteroid_axial != Vector2i.MIN, "fixture: the galaxy has no asteroid field"):
		_free_map(ctx)
		return
	var field: Dictionary = map._gm.galaxy_data["systems"][asteroid_axial]
	var rebuilt := []
	for i in 2:
		var g := HexMap.SystemGraphic.new()
		g.system = field
		g.seed_value = map._gm.galaxy_seed_of(0)
		rebuilt.append(g)
		root.add_child(g)
	await process_frame
	if not _check(rebuilt[0]._asteroids.size() == rebuilt[1]._asteroids.size() and rebuilt[0]._asteroids.size() > 0,
			"the rebuilt field has %d chunks, the original %d" % [rebuilt[1]._asteroids.size(), rebuilt[0]._asteroids.size()]):
		for g in rebuilt:
			g.queue_free()
		_free_map(ctx)
		return
	for i in rebuilt[0]._asteroids.size():
		var a: Dictionary = rebuilt[0]._asteroids[i]
		var b: Dictionary = rebuilt[1]._asteroids[i]
		if not _check(a.spin == b.spin and a.center == b.center and a.verts == b.verts,
				"rebuilt field chunk %d differs (spin %f vs %f)" % [i, a.spin, b.spin]):
			for g in rebuilt:
				g.queue_free()
			_free_map(ctx)
			return
	for g in rebuilt:
		g.queue_free()
	_free_map(ctx)


## A description of the first way `pts` isn't a polygon the renderer can
## triangulate, or "" when it is one.
func _first_polygon_problem(pts: PackedVector2Array, where: String) -> String:
	if pts.size() < 3:
		return "%s: chunk has %d vertices" % [where, pts.size()]
	var n := pts.size()
	for i in n:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % n]
		if a == b:
			return "%s: chunk vertices %d and %d coincide" % [where, i, (i + 1) % n]
		for j in range(i + 2, n):
			# The pair (0, n-1) is adjacent through the closing edge.
			if i == 0 and j == n - 1:
				continue
			var c: Vector2 = pts[j]
			var d: Vector2 = pts[(j + 1) % n]
			if Geometry2D.segment_intersects_segment(a, b, c, d) != null:
				return "%s: chunk edges %d-%d and %d-%d cross" % [where, i, (i + 1) % n, j, (j + 1) % n]
	if Geometry2D.triangulate_polygon(pts).is_empty():
		return "%s: chunk triangulation failed" % where
	return ""


func _test_star_graphic_sizes() -> void:
	# The star graphic on the map follows the system's star class, drawn at
	# 85% of the class size (STAR_SIZE_SCALE, a 15% reduction): yellow and
	# orange dwarfs keep the original 10-12 px radius, red and white dwarfs
	# are half that (5-6 px), giants twice as big (20-24 px) — each ×0.85.
	# Yellow dwarfs keep the original gold-core/orange-rim gradient.
	var ctx := await _make_map()
	var map: HexMap = ctx["map"]
	var dwarfs := 0
	var yellows := 0
	var giants := 0
	const SIZE_SCALE := 0.85
	for g in map._graphics:
		var s: Dictionary = g.system
		if s.type != GalaxyGenerator.SystemType.STAR_SYSTEM:
			continue
		var sc: int = s.star_class
		var r: float = g._star_radius
		var ok := true
		if sc == Gen.StarClass.RED_DWARF or sc == Gen.StarClass.WHITE_DWARF:
			ok = r >= 5.0 * SIZE_SCALE - 0.0001 and r <= 6.0 * SIZE_SCALE + 0.0001
			dwarfs += 1
		elif sc == Gen.StarClass.YELLOW_DWARF or sc == Gen.StarClass.ORANGE_DWARF:
			ok = r >= 10.0 * SIZE_SCALE - 0.0001 and r <= 12.0 * SIZE_SCALE + 0.0001
			yellows += 1
			if sc == Gen.StarClass.YELLOW_DWARF:
				ok = ok and g._star_core == Color("#FCBF49") and g._star_rim == Color("#F77F00")
		else:
			ok = r >= 20.0 * SIZE_SCALE - 0.0001 and r <= 24.0 * SIZE_SCALE + 0.0001
			giants += 1
		if not _check(ok, "%s class %s radius %s outside its class range" % [s.position, Gen.StarClass.keys()[sc], r]):
			_free_map(ctx)
			return
	_check(dwarfs > 0 and yellows > 0 and giants > 0,
			"the seed 42 galaxy has %d dwarfs, %d yellow/orange, %d giants" % [dwarfs, yellows, giants])
	_free_map(ctx)


func _test_galaxy_switch_rebuilds_graphics() -> void:
	# Switching the active galaxy rebuilds the system graphics: one per
	# non-empty system of the new galaxy, each tagged with that galaxy's id
	# and seeded from the galaxy's own seed. The graphics stay between the
	# grid and the overlay in draw order, and switching back restores
	# galaxy 0's graphics.
	var ctx := await _make_map()
	var map: HexMap = ctx["map"]
	var gm = ctx["gm"]
	_check(map._graphics.size() > 0, "no graphics for galaxy 0 at start")
	gm.set_active_galaxy(1)
	var expected := _count_non_empty(gm.galaxies[1]["systems"])
	_check(map._graphics.size() == expected, "galaxy 1 has %d graphics, expected %d" % [map._graphics.size(), expected])
	for g in map._graphics:
		if not _check(g.system.galaxy_id == 1, "graphic for %s carries galaxy_id %d" % [g.system.position, g.system.galaxy_id]):
			break
		if not _check(g.seed_value == gm.galaxy_seed_of(1), "graphic seed is %d, expected %d" % [g.seed_value, gm.galaxy_seed_of(1)]):
			break
	# Draw order: grid, graphics container, overlay.
	var order := []
	for child in map.get_children():
		order.append(str(child.name))
	_check(order == ["grid", "system_graphics", "overlay"], "draw order is %s" % [order])
	# Back to galaxy 0: its own graphics again.
	gm.set_active_galaxy(0)
	var expected0 := _count_non_empty(gm.galaxies[0]["systems"])
	_check(map._graphics.size() == expected0, "galaxy 0 has %d graphics after switching back, expected %d" % [map._graphics.size(), expected0])
	for g in map._graphics:
		if not _check(g.system.galaxy_id == 0, "graphic for %s carries galaxy_id %d after switching back" % [g.system.position, g.system.galaxy_id]):
			break
	_free_map(ctx)


## How many systems of a galaxy are not empty (each gets a graphic).
func _count_non_empty(systems: Dictionary) -> int:
	var n := 0
	for axial in systems:
		if systems[axial].type != GalaxyGenerator.SystemType.EMPTY:
			n += 1
	return n


## A GalaxyManager with a HexMap sibling, the world scene's layout, with the
## seed 42 galaxy already generated. Returns a Dictionary with keys
## container/gm/map; _free_map() cleans it up.
func _make_map() -> Dictionary:
	var container := Node2D.new()
	root.add_child(container)
	var gm = Applier.new()
	gm.name = "GalaxyManager"
	container.add_child(gm)
	var map: HexMap = HexMap.new()
	container.add_child(map)
	await process_frame
	return {"container": container, "gm": gm, "map": map}


func _free_map(ctx: Dictionary) -> void:
	ctx["container"].queue_free()
	await process_frame


func _make_applier() -> Node:
	var applier = Applier.new()
	applier.generator = Gen.new()
	applier.generate_and_apply(GALAXY_SEED)  # called directly; _ready() is not run
	return applier


func _test_applier_stores_galaxy() -> void:
	# get_system_at() (used by world.gd _on_tile_clicked) needs galaxy_data.
	var applier := _make_applier()
	var expected := _make_galaxy()
	_check(_serialize(applier.galaxy_data) == _serialize(expected), "galaxy_data differs from generator output")
	# galaxies holds every galaxy: the generator's output plus "id" and "name".
	_check(applier.galaxies.size() == applier.galaxy_count, "galaxies holds %d, expected %d" % [applier.galaxies.size(), applier.galaxy_count])
	_check(applier.galaxies[0]["id"] == 0 and applier.galaxies[0]["name"] == "Galaxy 1",
			"galaxy 0 metadata is %s/%s" % [applier.galaxies[0].get("id"), applier.galaxies[0].get("name")])
	_check(_serialize(applier.galaxies[0]) == _serialize(expected), "galaxies[0] differs from generator output")
	# Galaxy 1 comes from the seed derived for it, and differs from galaxy 0.
	var expected2 := Gen.new().generate_galaxy(Gen.seed_for_galaxy(GALAXY_SEED, 1), 1)
	_check(_serialize(applier.galaxies[1]) == _serialize(expected2), "galaxies[1] differs from the derived-seed generation")
	_check(applier.galaxies[1]["id"] == 1 and applier.galaxies[1]["name"] == "Galaxy 2",
			"galaxy 1 metadata is %s/%s" % [applier.galaxies[1].get("id"), applier.galaxies[1].get("name")])
	_check(_serialize(applier.galaxies[1]) != _serialize(expected), "galaxy 1 should differ from galaxy 0")
	applier.free()


func _test_applier_active_galaxy() -> void:
	# Accessors and set_active_galaxy(): galaxy 0 starts active, switching
	# emits active_galaxy_changed once (plus sight_changed) and moves
	# galaxy_data with it; unknown or already-active ids are no-ops.
	var applier := _make_applier()
	_check(applier.active_galaxy_id == 0, "active galaxy should start at 0, is %d" % applier.active_galaxy_id)
	_check(applier.has_galaxy(0) and applier.has_galaxy(1), "both galaxies should exist")
	_check(not applier.has_galaxy(2), "galaxy 2 was not generated (galaxy_count is %d)" % applier.galaxy_count)
	_check(applier.galaxy_name(0) == "Galaxy 1" and applier.galaxy_name(1) == "Galaxy 2",
			"names are %s / %s" % [applier.galaxy_name(0), applier.galaxy_name(1)])
	_check(applier.galaxy_name(5) == "", "an unknown galaxy should have an empty name")
	_check(applier.galaxy_seed_of(0) == GALAXY_SEED, "galaxy 0 seed is %d, expected %d" % [applier.galaxy_seed_of(0), GALAXY_SEED])
	_check(applier.galaxy_seed_of(1) == Gen.seed_for_galaxy(GALAXY_SEED, 1), "galaxy 1 seed should be the derived one")
	_check(applier.galaxy_seed_of(5) == -1, "an unknown galaxy's seed should be -1")

	var switched := []
	var sight_emits := []
	applier.active_galaxy_changed.connect(func(id): switched.append(id))
	applier.sight_changed.connect(func(): sight_emits.append(true))
	applier.set_active_galaxy(0)  # already active: no-op
	_check(switched.is_empty() and sight_emits.is_empty(), "switching to the active galaxy should not emit")
	applier.set_active_galaxy(7)  # does not exist: no-op
	_check(switched.is_empty() and sight_emits.is_empty(), "switching to an unknown galaxy should not emit")
	applier.set_active_galaxy(1)
	_check(switched == [1], "expected exactly one active_galaxy_changed(1), got %s" % [switched])
	_check(sight_emits.size() == 1, "switching should emit sight_changed once, got %d" % sight_emits.size())
	_check(applier.active_galaxy_id == 1, "active galaxy should be 1 after switching")
	# galaxy_data follows the active galaxy.
	_check(_serialize(applier.galaxy_data) == _serialize(applier.galaxies[1]), "galaxy_data should be the active galaxy's record")
	applier.set_active_galaxy(0)
	_check(_serialize(applier.galaxy_data) == _serialize(_make_galaxy()), "galaxy_data should follow back to galaxy 0")
	applier.free()


func _test_applier_per_galaxy_fog() -> void:
	# Fog is per galaxy: a center's sight touches its own galaxy only, -1
	# (the default) reads the active galaxy, explored memory survives with no
	# ship nearby, and mark_visited/get_system_at take the galaxy too.
	var applier := _make_applier()
	var g0: Dictionary = applier.galaxies[0]["systems"]
	var center := HexCoords.axial_to_tile(Vector2i.ZERO)  # exists in both galaxies

	# Sight from a galaxy-1 center touches galaxy 1 only.
	applier.update_fleet_sight([{"galaxy_id": 1, "tile": center, "radius": 3}])
	var g0_explored := 0
	for axial in g0:
		if g0[axial].explored:
			g0_explored += 1
	_check(g0_explored == 0, "galaxy 0 got %d explored hexes from a galaxy-1 center" % g0_explored)
	_check(applier.fog_at_axial(Vector2i.ZERO, 1) == applier.Fog.VISIBLE, "the galaxy-1 center should be visible")
	_check(applier.fog_at(center, 1) == applier.Fog.VISIBLE and applier.fog_at(center) == applier.Fog.UNSEEN,
			"fog_at should resolve per galaxy (-1 reads the active galaxy)")

	# A center in a galaxy that does not exist is ignored, and the explored
	# memory of galaxy 1 survives with no ship in it: seen, not unseen.
	applier.update_fleet_sight([{"galaxy_id": 7, "tile": center, "radius": 3}])
	_check(applier.fog_at_axial(Vector2i.ZERO, 1) == applier.Fog.SEEN, "galaxy 1 should remember its explored hexes")
	_check(applier.fog_at_axial(Vector2i.ZERO) == applier.Fog.UNSEEN, "galaxy 0 should still be unseen")

	# -1 follows the active galaxy after a switch.
	applier.set_active_galaxy(1)
	_check(applier.fog_at_axial(Vector2i.ZERO) == applier.Fog.SEEN, "the default should read the newly active galaxy")
	applier.set_active_galaxy(0)

	# mark_visited and get_system_at take the galaxy too.
	var tile := HexCoords.axial_to_tile(Vector2i(3, -2))
	var s0 = applier.get_system_at(tile, 0)
	var s1 = applier.get_system_at(tile, 1)
	_check(s0 != null and s1 != null and s0 != s1, "the same tile should hold each galaxy's own system")
	_check(s0.galaxy_id == 0 and s1.galaxy_id == 1, "systems should be stamped with their galaxy id")
	applier.mark_visited(tile, 1)
	_check(s1.visited and not s0.visited, "mark_visited should touch only the given galaxy")
	_check(applier.mark_visited(HexCoords.axial_to_tile(Vector2i(99, 99)), 1) == null, "visiting a non-system tile should return null")
	applier.free()


func _test_applier_ensure_galaxy() -> void:
	# ensure_galaxy() is the on-demand generation path (the framework a warp
	# mechanic builds on): it generates and holds a galaxy that startup did
	# not, is idempotent, and the result behaves like a startup galaxy.
	var applier := _make_applier()
	_check(not applier.has_galaxy(5), "galaxy 5 should not exist before ensure_galaxy()")

	_check(applier.ensure_galaxy(5), "ensure_galaxy(5) should return true")
	_check(applier.has_galaxy(5), "ensure_galaxy(5) should generate galaxy 5")
	_check(applier.galaxies[5]["id"] == 5 and applier.galaxy_name(5) == "Galaxy 6",
			"galaxy 5 metadata is %s/%s" % [applier.galaxies[5].get("id"), applier.galaxy_name(5)])
	_check(applier.galaxy_seed_of(5) == Gen.seed_for_galaxy(GALAXY_SEED, 5),
			"galaxy 5 seed should be the derived one (%d)" % Gen.seed_for_galaxy(GALAXY_SEED, 5))

	# Deterministic: identical to a directly generated galaxy.
	var expected := Gen.new().generate_galaxy(Gen.seed_for_galaxy(GALAXY_SEED, 5), 5)
	_check(_serialize(applier.galaxies[5]) == _serialize(expected), "galaxy 5 differs from the direct generation")

	# Idempotent: a second call keeps the same record (identity check).
	var record: Dictionary = applier.galaxies[5]
	_check(applier.ensure_galaxy(5), "a second ensure_galaxy(5) should still return true")
	_check(applier.galaxies[5] == record, "a second ensure_galaxy(5) should not regenerate the galaxy")

	# On-demand galaxies behave like startup ones: activatable, unseen fog.
	applier.set_active_galaxy(5)
	_check(applier.active_galaxy_id == 5, "set_active_galaxy(5) should make galaxy 5 active")
	_check(_serialize(applier.galaxy_data) == _serialize(applier.galaxies[5]), "galaxy_data should follow to galaxy 5")
	var unseen := true
	for axial in applier.galaxies[5]["systems"]:
		if applier.fog_at_axial(axial, 5) != applier.Fog.UNSEEN:
			unseen = false
			break
	_check(unseen, "a freshly generated galaxy should start fully unseen")

	# Startup galaxies are untouched by later on-demand generation.
	var g0: Dictionary = applier.galaxies[0]
	var g1: Dictionary = applier.galaxies[1]
	applier.ensure_galaxy(6)
	_check(applier.galaxies[0] == g0 and applier.galaxies[1] == g1, "ensure_galaxy(6) should not touch the startup galaxies")
	_check(applier.has_galaxy(6) and applier.galaxy_name(6) == "Galaxy 7", "galaxy 6 should exist after ensure_galaxy(6)")

	# Negative ids are rejected.
	_check(not applier.ensure_galaxy(-1), "ensure_galaxy(-1) should return false")
	_check(not applier.has_galaxy(-1), "ensure_galaxy(-1) should not generate a galaxy")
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
	# Outside the galaxy: tile (HEX_RADIUS + 5, 0) is five hexes beyond the
	# rim (its axial distance from the centre is HEX_RADIUS + 5).
	var outside_tile := Vector2i(Gen.HEX_RADIUS + 5, 0)
	_check(applier.get_system_at(outside_tile) == null, "tile %s is outside the radius and should be null" % outside_tile)
	_check(applier.get_system_at(Vector2i(100, 0)) == null, "tile (100, 0) should be null")
	applier.free()


# ---------------------------------------------------------------- world scene

## Clicks the middle of a map tile in a running world scene.
## The tile center is computed in canvas coordinates (camera + stretch
## applied), but pushed input events carry window (pixel) coordinates, so
## the root window's final transform converts before pushing. The camera is
## stopped and centered on the tile first so the click lands on it at any
## window size.
func _click_tile(world: Node, tile: Vector2i) -> void:
	var map: HexMap = world.get_node("hex_map")
	var cam: Camera2D = world.get_node("Camera2D")
	cam.set_process(false)
	cam.global_position = map.center_of(tile)
	await process_frame
	await process_frame
	var canvas_pos: Vector2 = map.get_global_transform_with_canvas() * HexCoords.tile_center(tile, map.TILE_SIZE)
	_check(root.get_visible_rect().has_point(canvas_pos), "click on %s at %s is outside the window %s" % [tile, canvas_pos, root.get_visible_rect()])
	_click_at(root.get_final_transform() * canvas_pos)
	await process_frame


func _click_at(viewport_pos: Vector2) -> void:
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = viewport_pos
		ev.global_position = viewport_pos
		root.push_input(ev)


## Pushes a synthetic touch press/release at a window position (same
## pre-multiplied-by-the-final-transform convention as _click_at). emulated
## marks the engine's synthetic touch counterparts, which the touch paths
## ignore.
func _push_touch(index: int, pressed: bool, viewport_pos: Vector2, emulated := false) -> void:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.pressed = pressed
	ev.position = root.get_final_transform() * viewport_pos
	if emulated:
		ev.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(ev)


## Pushes a synthetic finger drag to a window position (same convention as
## _push_touch).
func _push_drag(index: int, viewport_pos: Vector2, emulated := false) -> void:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = root.get_final_transform() * viewport_pos
	if emulated:
		ev.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(ev)


func _test_world_click_selects_and_opens_panel() -> void:
	# End to end: real world.tscn, a real mouse event pushed into the viewport,
	# through the GUI (background TextureRect, HUD) to hex_map -> world. A click
	# selects the system (signals fire) and opens the info panel on it.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	await process_frame

	var map: HexMap = world.get_node("hex_map")
	_check(map.tile_clicked.is_connected(world._on_tile_clicked), "world is not connected to tile_clicked")
	var panel: Control = world.get_node("hud_CanvasLayer/SystemInfoPanel")
	_check(not panel.visible, "panel should start hidden")

	var clicked_tiles := []
	var selected := []
	map.tile_clicked.connect(func(t, _p): clicked_tiles.append(t))
	world.system_selected.connect(func(s): selected.append(s))

	# A real click on the player's hex: the signals fire and the panel opens
	# on the clicked system.
	var tile: Vector2i = world.current_hex
	await _click_tile(world, tile)
	var expected = world.get_node("GalaxyManager").get_system_at(tile)
	if _check(clicked_tiles == [tile], "tile_clicked got %s, expected [%s]" % [clicked_tiles, tile]):
		_check(selected.size() == 1 and selected[0] == expected, "system_selected got %s" % [selected])
	_check(panel.visible and panel.system == expected, "click on %s: panel visible=%s system=%s" % [tile, panel.visible, panel.system])

	# A click on a hex with no system emits nothing.
	clicked_tiles.clear()
	selected.clear()
	var empty_tile := Vector2i(40, 40)
	_check(world.get_node("GalaxyManager").get_system_at(empty_tile) == null, "%s unexpectedly has a system" % [empty_tile])
	await _click_tile(world, empty_tile)
	_check(clicked_tiles.is_empty() and selected.is_empty(), "click on empty cell emitted %s / %s" % [clicked_tiles, selected])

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


func _test_pinch_zoom() -> void:
	# Two real touches pushed into the viewport drive the camera's pinch: the
	# zoom scales by the ratio of the finger distance, anchored on the pinch
	# midpoint (the world point under the midpoint stays fixed), and clamps to
	# [ZOOM_MIN, ZOOM_MAX]. The follow lerp is frozen (camera_speed = 0) so the
	# anchored positions are exact; the expected position after each step comes
	# from the same anchor formula the camera applies, using the canvas
	# transform as the camera itself reads it.
	var world: Node = await _make_world()
	var cam: Camera2D = world.get_node("Camera2D")
	cam.camera_speed = 0.0
	cam.zoom = Vector2(2.0, 2.0)
	await process_frame
	await process_frame

	var mid := root.get_visible_rect().get_center()
	# The helpers push window positions pre-multiplied by the final transform;
	# the engine converts them back before dispatch (the contract _click_at
	# relies on), so the camera's stored touches — and its pinch midpoint —
	# are exactly the viewport coordinates the helpers were given. The
	# expected anchor converts that midpoint with the canvas transform, as
	# the camera itself does.

	# Fingers spread 100 px -> 200 px: zoom 2 -> 4 (ZOOM_MAX), anchored on mid.
	var pos := cam.global_position
	var world_mid: Vector2 = cam.get_canvas_transform().affine_inverse() * mid
	var s: float = cam.ZOOM_MAX / cam.zoom.x
	var expected: Vector2 = pos + (world_mid - pos) * (1.0 - 1.0 / s)
	_push_touch(0, true, mid + Vector2(-50.0, 0.0))
	_push_touch(1, true, mid + Vector2(50.0, 0.0))
	_push_drag(0, mid + Vector2(-100.0, 0.0))
	_push_drag(1, mid + Vector2(100.0, 0.0))
	await process_frame
	await process_frame
	if _check(is_equal_approx(cam.zoom.x, cam.ZOOM_MAX), "pinch out: zoom %s, expected %s" % [cam.zoom.x, cam.ZOOM_MAX]):
		_check(cam.global_position.distance_to(expected) < 0.5, "pinch out: camera at %s, expected anchored %s" % [cam.global_position, expected])

	# Beyond ZOOM_MAX the fingers keep spreading but the zoom stays clamped and
	# the anchor step is a no-op.
	pos = cam.global_position
	_push_drag(0, mid + Vector2(-200.0, 0.0))
	_push_drag(1, mid + Vector2(200.0, 0.0))
	await process_frame
	await process_frame
	_check(is_equal_approx(cam.zoom.x, cam.ZOOM_MAX), "beyond ZOOM_MAX: zoom %s" % cam.zoom.x)
	_check(cam.global_position.distance_to(pos) < 0.5, "beyond ZOOM_MAX: camera moved to %s" % cam.global_position)

	# Fingers together 400 px -> 100 px: zoom 4 -> 1, anchored on mid again.
	pos = cam.global_position
	world_mid = cam.get_canvas_transform().affine_inverse() * mid
	s = 1.0 / cam.zoom.x
	expected = pos + (world_mid - pos) * (1.0 - 1.0 / s)
	_push_drag(0, mid + Vector2(-50.0, 0.0))
	_push_drag(1, mid + Vector2(50.0, 0.0))
	await process_frame
	await process_frame
	if _check(is_equal_approx(cam.zoom.x, 1.0), "pinch in: zoom %s, expected 1.0" % cam.zoom.x):
		_check(cam.global_position.distance_to(expected) < 0.5, "pinch in: camera at %s, expected anchored %s" % [cam.global_position, expected])

	# Pinching past ZOOM_MIN clamps at 0.5; the step beyond that is a no-op.
	_push_drag(0, mid + Vector2(-10.0, 0.0))
	_push_drag(1, mid + Vector2(10.0, 0.0))
	await process_frame
	await process_frame
	_check(is_equal_approx(cam.zoom.x, cam.ZOOM_MIN), "past ZOOM_MIN: zoom %s, expected %s" % [cam.zoom.x, cam.ZOOM_MIN])
	pos = cam.global_position
	_push_drag(0, mid + Vector2(-5.0, 0.0))
	_push_drag(1, mid + Vector2(5.0, 0.0))
	await process_frame
	await process_frame
	_check(is_equal_approx(cam.zoom.x, cam.ZOOM_MIN), "beyond ZOOM_MIN: zoom %s, expected %s" % [cam.zoom.x, cam.ZOOM_MIN])
	_check(cam.global_position.distance_to(pos) < 0.5, "beyond ZOOM_MIN: camera moved to %s" % cam.global_position)

	# Emulated touches are ignored: a synthetic pinch must not zoom.
	_push_touch(0, true, mid + Vector2(-80.0, 0.0), true)
	_push_touch(1, true, mid + Vector2(80.0, 0.0), true)
	_push_drag(0, mid + Vector2(-160.0, 0.0), true)
	_push_drag(1, mid + Vector2(160.0, 0.0), true)
	await process_frame
	await process_frame
	_check(is_equal_approx(cam.zoom.x, cam.ZOOM_MIN), "emulated pinch: zoom %s, expected %s" % [cam.zoom.x, cam.ZOOM_MIN])

	# Lifting a finger ends the pinch; the next pair re-seats the baseline
	# instead of resuming a stale ratio (a stale 10 px baseline against the new
	# 100 px spread would zoom 10x instead of staying put).
	_push_touch(0, false, mid + Vector2(-50.0, 0.0))
	_push_touch(1, false, mid + Vector2(50.0, 0.0))
	_push_touch(0, true, mid + Vector2(-50.0, 0.0))
	_push_touch(1, true, mid + Vector2(50.0, 0.0))
	_push_drag(0, mid + Vector2(-50.0, 0.0))
	_push_drag(1, mid + Vector2(50.0, 0.0))
	await process_frame
	await process_frame
	_check(is_equal_approx(cam.zoom.x, cam.ZOOM_MIN), "re-seated pinch: zoom %s, expected %s" % [cam.zoom.x, cam.ZOOM_MIN])

	# The wheel clamps to the same limits (handled directly in _input, no
	# frame needed: 0.5 * 1.1^23 > 4 and 4 * 0.9^20 < 0.5).
	for i in 23:
		var out_ev := InputEventAction.new()
		out_ev.action = &"zoom_out"
		out_ev.pressed = true
		root.push_input(out_ev)
	_check(is_equal_approx(cam.zoom.x, cam.ZOOM_MAX), "wheel zoom out: zoom %s, expected %s" % [cam.zoom.x, cam.ZOOM_MAX])
	for i in 20:
		var in_ev := InputEventAction.new()
		in_ev.action = &"zoom_in"
		in_ev.pressed = true
		root.push_input(in_ev)
	_check(is_equal_approx(cam.zoom.x, cam.ZOOM_MIN), "wheel zoom in: zoom %s, expected %s" % [cam.zoom.x, cam.ZOOM_MIN])

	world.queue_free()
	await process_frame


func _test_tap_vs_pinch() -> void:
	# Touch taps fire on finger lift, not press, and only when the finger stays
	# within TAP_SLOP of its press position and no second finger presses in the
	# meantime (a multi-finger gesture belongs to the camera's pinch). Mouse
	# clicks keep firing on press, as before.
	var world: Node = await _make_world()
	var map: HexMap = world.get_node("hex_map")
	var cam: Camera2D = world.get_node("Camera2D")
	var menu: Control = world.get_node("hud_CanvasLayer/ContextMenu")
	var tapped := []
	# The position lambda writes through an array: a lambda captures scalars by
	# value, so an outer variable would never see the update.
	var last_pos := [Vector2.ZERO]
	map.tile_clicked.connect(func(t, _p): tapped.append(t))
	map.tile_clicked.connect(func(_t, p): last_pos[0] = p)

	var tile: Vector2i = world.current_hex
	if not _check(world.get_node("GalaxyManager").get_system_at(tile) != null, "current hex %s should hold a system" % tile):
		world.queue_free()
		return
	# The camera is stopped and centered on the tile so the tap lands on it at
	# any window size (same convention as _click_tile).
	cam.set_process(false)
	cam.global_position = map.center_of(tile)
	await process_frame
	await process_frame
	var tap_pos: Vector2 = map.get_global_transform_with_canvas() * HexCoords.tile_center(tile, map.TILE_SIZE)

	# A tap fires on lift, not on press.
	_push_touch(0, true, tap_pos)
	await process_frame
	_check(tapped.is_empty(), "tap fired on press, not lift")
	_push_touch(0, false, tap_pos)
	await process_frame
	if _check(tapped == [tile], "tap on lift got %s, expected [%s]" % [tapped, tile]):
		# A successful tap opens the context menu (a ship is selected); its
		# backdrop would eat the next press, so close it before the next case.
		menu.close()

	# A drag beyond TAP_SLOP cancels the tap.
	tapped.clear()
	_push_touch(0, true, tap_pos)
	_push_drag(0, tap_pos + Vector2(map.TAP_SLOP + 20.0, 0.0))
	_push_touch(0, false, tap_pos + Vector2(map.TAP_SLOP + 20.0, 0.0))
	await process_frame
	_check(tapped.is_empty(), "dragged tap fired, expected nothing")

	# A drag within TAP_SLOP is still a tap; it fires on the press position.
	tapped.clear()
	_push_touch(0, true, tap_pos)
	_push_drag(0, tap_pos + Vector2(map.TAP_SLOP * 0.5, 0.0))
	_push_touch(0, false, tap_pos + Vector2(map.TAP_SLOP * 0.5, 0.0))
	await process_frame
	if _check(tapped == [tile], "within-slop drag tap got %s, expected [%s]" % [tapped, tile]):
		_check(last_pos[0] == tap_pos, "tap position %s, expected the press position %s" % [last_pos[0], tap_pos])
		menu.close()

	# A second finger pressing cancels the pending tap.
	tapped.clear()
	_push_touch(0, true, tap_pos)
	_push_touch(1, true, tap_pos + Vector2(200.0, 0.0))
	_push_touch(0, false, tap_pos)
	_push_touch(1, false, tap_pos + Vector2(200.0, 0.0))
	await process_frame
	_check(tapped.is_empty(), "second finger did not cancel the tap")

	# Emulated touches are ignored (the engine's synthetic counterparts of the
	# other input type; a physical tap fires exactly once).
	_push_touch(0, true, tap_pos, true)
	_push_touch(0, false, tap_pos, true)
	await process_frame
	_check(tapped.is_empty(), "emulated touch fired a tap")

	# A tap on a hex with no system emits nothing and leaves the state clean.
	tapped.clear()
	var empty_tile := Vector2i(40, 40)
	_check(world.get_node("GalaxyManager").get_system_at(empty_tile) == null, "%s unexpectedly has a system" % empty_tile)
	var empty_canvas: Vector2 = map.get_global_transform_with_canvas() * HexCoords.tile_center(empty_tile, map.TILE_SIZE)
	_push_touch(0, true, empty_canvas)
	_push_touch(0, false, empty_canvas)
	await process_frame
	# The array is wrapped so an empty `tapped` formats as [] — `% tapped`
	# would treat the array as the argument list and find no arguments.
	_check(tapped.is_empty(), "empty-hex tap emitted %s" % [tapped])

	# A mouse click still fires on press (no release needed), as before.
	tapped.clear()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = root.get_final_transform() * tap_pos
	ev.global_position = ev.position
	root.push_input(ev)
	await process_frame
	if _check(tapped == [tile], "mouse press got %s, expected [%s]" % [tapped, tile]):
		menu.close()

	# After all the cancels a plain tap still works: the state is clean.
	tapped.clear()
	_push_touch(0, true, tap_pos)
	_push_touch(0, false, tap_pos)
	await process_frame
	_check(tapped == [tile], "follow-up tap got %s, expected [%s]" % [tapped, tile])

	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- coordinates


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


func _test_axial_neighbors() -> void:
	# The fixed six directions are exactly the six distance-1 neighbors, and
	# convert to six distinct tiles. Even, odd and negative columns,
	# including the galaxy edge.
	for a in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(4, -3), Vector2i(-5, 2), Vector2i(-15, 7), Vector2i(15, -15), Vector2i(-6, 15)]:
		var ours := {}
		for d in HexCoords.HEX_DIRS:
			ours[HexCoords.axial_to_tile(a + d)] = true
		var expected := {}
		for n in HexCoords.cells_around(a, 1):
			if n != a:
				expected[HexCoords.axial_to_tile(n)] = true
		if not _check(ours == expected, "axial %s: HEX_DIRS neighbors %s, expected %s" % [a, ours.keys(), expected.keys()]):
			break
		if not _check(ours.size() == 6, "axial %s has %d distinct neighbors, expected 6" % [a, ours.size()]):
			break


func _test_standing_order_travels_distant_hex() -> void:
	# A distant order via the tile context menu's "Move Here" row. The order
	# persists: each ended turn moves the ship its speed (2) tiles along the
	# shortest path until it arrives. In seed 42 the corridor from the start to
	# tile (10, -5) is clear, so the trip takes exactly 5 turns.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # orders are per selected ship
	var map: HexMap = world.get_node("hex_map")
	var start: Vector2i = world.current_hex
	var target := Vector2i(10, -5)
	var fuel_before: int = world.fuel
	var dist: int = HexCoords.distance(HexCoords.tile_to_axial(start), HexCoords.tile_to_axial(target))
	_check(dist == 10, "fixture: start is %d hexes from target, expected 10" % dist)
	_check(world.ships[0].speed() == 2, "fixture: ship 1 should have speed 2, got %d" % world.ships[0].speed())

	world._on_move_here_pressed(target)
	_check(world.standing_order == target, "order not set to %s" % [target])
	_check(map._order_target == target, "destination not highlighted")

	var turns := 0
	while world.standing_order != null and turns < 30:
		world._on_end_turn_pressed()
		await process_frame
		turns += 1
		var d: int = HexCoords.distance(HexCoords.tile_to_axial(world.current_hex), HexCoords.tile_to_axial(target))
		_check(d == dist - turns * 2, "after %d turns, %d hexes from target, expected %d" % [turns, d, dist - turns * 2])
	_check(turns == 5, "trip took %d turns, expected 5" % turns)
	_check(world.current_hex == target, "ship at %s, expected %s" % [world.current_hex, target])
	_check(world.standing_order == null, "order not cleared on arrival")
	_check(map._order_target == Vector2i(-1, -1), "highlight not cleared on arrival")
	_check(world.fuel == fuel_before - 100, "fuel is %d, expected the full trip cost of 100" % world.fuel)
	world.queue_free()
	await process_frame


func _test_order_rejected_on_asteroid_field() -> void:
	# Asteroid fields are impassable: ordering to one is rejected at order
	# time and the ship never moves.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # orders are per selected ship
	var gm = world.get_node("GalaxyManager")
	var start: Vector2i = world.current_hex
	var fuel_before: int = world.fuel
	# An asteroid field of the galaxy, looked up rather than pinned (the first
	# in fixed order): the order is rejected at order time, wherever it lies.
	var asteroid_axial := _find_asteroid_axial(gm.galaxy_data["systems"])
	_check(asteroid_axial != Vector2i.MIN, "fixture: the galaxy has no asteroid field")
	var asteroid_tile := HexCoords.axial_to_tile(asteroid_axial)

	world._on_move_here_pressed(asteroid_tile)
	_check(world.standing_order == null, "order to an asteroid field was accepted")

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
	world.fleet_data_path = TEST_FLEET_PATH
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

	world._on_move_here_pressed(target)
	_check(world.standing_order == null, "order to an unreachable hex was accepted")

	world._on_end_turn_pressed()
	await process_frame
	_check(world.current_hex == start, "ship moved to %s without a valid order" % [world.current_hex])
	_check(world.fuel == fuel_before, "fuel changed without a move")
	world.queue_free()
	await process_frame


func _test_cancel_orders_clears_order() -> void:
	# The ship info panel's Cancel Orders button: it clears the focus ship's
	# standing order and its destination highlight, so the ship then moves
	# nowhere.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # the panel shows the focus ship
	var map: HexMap = world.get_node("hex_map")
	var order_label: Label = world.get_node("hud_CanvasLayer/ShipInfoPanel/Margin/VBox/Order")
	var start: Vector2i = world.current_hex
	var fuel_before: int = world.fuel

	# An active order: highlighted on the map and shown in the panel.
	var target := Vector2i(10, -5)
	world._on_move_here_pressed(target)
	_check(world.standing_order == target, "order not set to %s" % [target])
	_check(map._order_target == target, "order not highlighted")
	await process_frame
	_check(order_label.text.contains("(%d, %d)" % [target.x, target.y]), "panel '%s' does not show the active order" % order_label.text)

	# Cancel Orders clears the order, the highlight and the panel's line.
	world.cancel_focus_ship_order()
	_check(world.standing_order == null, "order not cleared")
	_check(map._order_target == Vector2i(-1, -1), "highlight not cleared with the order")
	await process_frame
	_check(order_label.text == "IDLE", "panel still shows the order: '%s'" % order_label.text)

	world._on_end_turn_pressed()
	await process_frame
	_check(world.current_hex == start, "ship moved to %s after the order was cancelled" % [world.current_hex])
	_check(world.fuel == fuel_before, "fuel changed without a move")
	world.queue_free()
	await process_frame


func _test_order_path_highlight() -> void:
	# The selected ship's standing order is drawn as a blue route: the tiles
	# it will travel through, starting at its own hex and stopping before the
	# destination (which keeps the yellow highlight). The route shortens as
	# the ship moves, follows the selection, and clears when the order is
	# cancelled or fulfilled.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])  # orders are per selected ship
	var map: HexMap = world.get_node("hex_map")
	var start: Vector2i = world.current_hex
	var target := Vector2i(10, -5)
	var dist: int = HexCoords.distance(HexCoords.tile_to_axial(start), HexCoords.tile_to_axial(target))
	_check(dist == 10, "fixture: start is %d hexes from target, expected 10" % dist)

	world._on_move_here_pressed(target)
	_check(world.standing_order == target, "order not set to %s" % [target])
	_check(map._order_target == target, "destination not highlighted")
	var route: Array = map._order_path
	_check(route.size() == dist, "route has %d tiles, expected %d" % [route.size(), dist])
	_check(route.size() > 0 and route[0] == start, "route does not start at the ship's hex")
	_check(route.size() > 0 and HexCoords.distance(HexCoords.tile_to_axial(route[route.size() - 1]), HexCoords.tile_to_axial(target)) == 1,
		"route does not end one hex from the destination")
	_check(not route.has(target), "route includes the destination hex")
	var contiguous := true
	for i in range(1, route.size()):
		if HexCoords.distance(HexCoords.tile_to_axial(route[i]), HexCoords.tile_to_axial(route[i - 1])) != 1:
			contiguous = false
			break
	_check(contiguous, "route tiles are not hex-adjacent")

	# One turn: the ship moves its speed (2) hexes and the route shrinks from
	# the front.
	world._on_end_turn_pressed()
	await process_frame
	_check(world.current_hex != start, "ship did not move")
	_check(map._order_path.size() == dist - 2, "route has %d tiles after one turn, expected %d" % [map._order_path.size(), dist - 2])
	_check(map._order_path.size() > 0 and map._order_path[0] == world.current_hex, "route does not start at the ship's new hex")

	# Cancel Orders clears the route along with the order.
	world.cancel_focus_ship_order()
	_check(map._order_path.is_empty(), "route not cleared with the order")

	# A new order draws the route again; it follows the selection: ship 2 is
	# idle, so switching to it clears the route and back restores it.
	world._on_move_here_pressed(target)
	_check(map._order_path.size() == dist - 2, "route not drawn for the new order")
	world.select_ship(world.ships[1])
	_check(map._order_path.is_empty(), "route still shown for ship 2 (no order)")
	world.select_ship(world.ships[0])
	_check(map._order_path.size() == dist - 2, "route not restored for ship 1")

	# The route keeps shrinking until the ship arrives; on arrival the order,
	# the destination highlight and the route all clear.
	var turns := 1
	while world.standing_order != null and turns < 30:
		world._on_end_turn_pressed()
		await process_frame
		turns += 1
		var d: int = HexCoords.distance(HexCoords.tile_to_axial(world.current_hex), HexCoords.tile_to_axial(target))
		_check(map._order_path.size() == d, "after %d turns the route has %d tiles, expected %d" % [turns, map._order_path.size(), d])
	_check(turns == 5, "trip took %d turns, expected 5" % turns)
	_check(world.current_hex == target, "ship at %s, expected %s" % [world.current_hex, target])
	_check(map._order_target == Vector2i(-1, -1), "destination highlight not cleared on arrival")
	_check(map._order_path.is_empty(), "route not cleared on arrival")
	world.queue_free()
	await process_frame


func _test_selected_ship_hex_highlight() -> void:
	# The selected ship's own hex is highlighted (a green fill; star system
	# hexes keep their always-on dark purple outline): set from the start
	# (ship 1 is selected by default), following the selection and tracking
	# the ship as it moves.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var map: HexMap = world.get_node("hex_map")
	_check(map._ship_tile == world.ships[0].hex, "ship 1's hex not highlighted at start: %s vs %s" % [map._ship_tile, world.ships[0].hex])

	# Following the selection: ship 2 starts two hexes east in the same galaxy,
	# so selecting it highlights its hex (the map stays put); selecting ship 1
	# back restores the highlight.
	world.select_ship(world.ships[1])
	_check(map._ship_tile == world.ships[1].hex, "highlight did not follow the selection to ship 2")
	world.select_ship(world.ships[0])
	_check(map._ship_tile == world.ships[0].hex, "highlight did not follow back to ship 1")

	# The highlight tracks the ship as it moves: give ship 1 an order and end
	# the turn.
	world._on_move_here_pressed(Vector2i(10, -5))
	world._on_end_turn_pressed()
	await process_frame
	_check(map._ship_tile == world.ships[0].hex, "highlight did not track the move: %s vs %s" % [map._ship_tile, world.ships[0].hex])
	_check(map._ship_tile != Vector2i(-1, -1), "highlight cleared while a ship is selected")

	# Every star system hex carries a dark purple outline over its red grid
	# outline whenever it is known — full strength while visible, half alpha
	# while seen, none while unseen — regardless of ships or selection; the
	# ship's own hex keeps a green fill only on non-star tiles.
	var gm: Node = world.get_node("GalaxyManager")
	var star_tile := Vector2i(-1, -1)
	var plain_tile := Vector2i(-1, -1)
	for axial in gm.galaxy_data["systems"]:
		var tile: Vector2i = HexCoords.axial_to_tile(axial)
		if gm.galaxy_data["systems"][axial].type == GalaxyGenerator.SystemType.STAR_SYSTEM:
			if star_tile == Vector2i(-1, -1):
				star_tile = tile
		elif plain_tile == Vector2i(-1, -1):
			plain_tile = tile
	_check(star_tile != Vector2i(-1, -1), "the galaxy has no star system tile")
	_check(map.is_star_tile(star_tile), "is_star_tile misses the star system tile")
	_check(not map.is_star_tile(plain_tile), "is_star_tile reports a nebula/asteroid tile as a star system")
	_check(not map.is_star_tile(Vector2i(99, 99)), "is_star_tile reports an empty tile as a star system")
	_check(map.star_outline_color(star_tile, gm.Fog.VISIBLE) == HexMap.STAR_OUTLINE_COLOR, "a visible star system tile has no full-strength purple outline")
	_check(map.star_outline_color(star_tile, gm.Fog.SEEN) == Color(HexMap.STAR_OUTLINE_COLOR, 0.5), "a seen star system tile's purple outline is not half strength")
	_check(map.star_outline_color(star_tile, gm.Fog.UNSEEN).a == 0.0, "an unseen star system tile leaks its purple outline")
	_check(map.star_outline_color(plain_tile, gm.Fog.VISIBLE).a == 0.0, "a nebula/asteroid tile carries a purple outline")
	_check(map.star_outline_color(Vector2i(99, 99), gm.Fog.VISIBLE).a == 0.0, "a tile with no system carries a purple outline")
	world.queue_free()
	await process_frame


func _test_world_cells_match_galaxy() -> void:
	# In the real scene the map cells are exactly the galaxy hexes, once each:
	# no stray hand-painted tiles the player could walk onto outside the
	# galaxy, and no galaxy hex missing from the map.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var map: HexMap = world.get_node("hex_map")
	var galaxy := {}
	for axial in world.get_node("GalaxyManager").galaxy_data["systems"]:
		galaxy[HexCoords.axial_to_tile(axial)] = true
	var cells := map._tiles
	_check(cells.size() == EXPECTED_HEX_COUNT, "%d map cells, expected %d" % [cells.size(), EXPECTED_HEX_COUNT])
	var on_map := {}
	for c in cells:
		if not _check(galaxy.has(c), "map cell %s is outside the galaxy" % [c]):
			break
		if not _check(not on_map.has(c), "map cell %s is on the map twice" % [c]):
			break
		on_map[c] = true
	for c in galaxy:
		if not _check(on_map.has(c), "galaxy hex %s is not on the map" % [c]):
			break
	world.queue_free()
	await process_frame


func _test_background_clip_synced() -> void:
	# The background shader clips to the galaxy using these values; they must
	# match the hex grid and generator, or the clip drifts off the hexes.
	# (Headless runs can't execute the shader itself; it is checked by rendering.)
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	var map: HexMap = world.get_node("hex_map")
	var bg: CanvasItem = gm.get_node("background")
	var mat := bg.material as ShaderMaterial
	if _check(mat != null, "background has no ShaderMaterial"):
		_check(mat.get_shader_parameter("clip_to_galaxy") == true, "clip_to_galaxy is off")
		_check(mat.get_shader_parameter("layer_origin") == gm.MAP_ORIGIN, "layer_origin %s != %s" % [mat.get_shader_parameter("layer_origin"), gm.MAP_ORIGIN])
		_check(mat.get_shader_parameter("tile_size") == gm.TILE_SIZE, "tile_size %s != %s" % [mat.get_shader_parameter("tile_size"), gm.TILE_SIZE])
		_check(is_equal_approx(mat.get_shader_parameter("galaxy_radius"), Gen.HEX_RADIUS), "galaxy_radius %s != %s" % [mat.get_shader_parameter("galaxy_radius"), Gen.HEX_RADIUS])
		# The grid the clip is drawn against must use the same origin and
		# tile size, or it drifts off the hexes.
		_check(map.global_position == gm.MAP_ORIGIN, "map at %s, clip assumes %s" % [map.global_position, gm.MAP_ORIGIN])
		_check(map.TILE_SIZE == gm.TILE_SIZE, "map tile size %s != %s" % [map.TILE_SIZE, gm.TILE_SIZE])
	world.queue_free()
	await process_frame


func _test_world_music() -> void:
	# The world scene cycles the royalty-free tracks in audio/music: shuffled
	# (no repeats within a pass), autoplay, 15 dB below full volume, forever.
	# The title scene keeps its own track and player, untouched.
	var world: Node = await _make_world()
	var music: AudioStreamPlayer = world.get_node("WorldMusic")
	if _check(music != null, "world has no WorldMusic player"):
		_check(music.tracks.size() == 8, "expected 8 royalty-free tracks, found %d" % music.tracks.size())
		_check(music.stream != null, "WorldMusic has no stream on ready")
		_check(music.playing, "WorldMusic is not playing")
		_check(music.volume_db == -15.0, "WorldMusic volume is %s dB, expected -15" % music.volume_db)
		# One full pass plays all 8 tracks exactly once.
		var seen := {}
		seen[music.stream.resource_path] = true
		for i in range(7):
			music._play_next()
			seen[music.stream.resource_path] = true
		_check(seen.size() == 8, "one pass played %d distinct tracks, expected 8" % seen.size())
		# A reshuffled pass never restarts the track that just ended.
		var last: String = music.stream.resource_path
		music._play_next()
		_check(music.stream.resource_path != last, "reshuffled pass restarted %s" % last.get_file())
	world.queue_free()
	await process_frame
	# Title scene: unchanged — its own player still autoplays the dark track.
	var title: Node = load("res://src/title_screen.tscn").instantiate()
	root.add_child(title)
	await process_frame
	var title_music: AudioStreamPlayer = title.get_node("AudioStreamPlayer")
	if _check(title_music != null, "title scene lost its AudioStreamPlayer"):
		_check(title_music.autoplay, "title player no longer autoplays")
		_check(title_music.stream != null and title_music.stream.resource_path.ends_with("audiocopper-dark-571483.mp3"),
				"title player lost its dark track")
	title.queue_free()
	await process_frame


# ---------------------------------------------------------------- menu & settings

## The Settings autoload node. Autoload identifiers (Settings.music_enabled)
## do not resolve in this script: it is compiled with -s at startup, before
## the engine registers the autoload singletons, so the singleton is fetched
## from the tree instead. Scene scripts (world_music.gd, settings_menu.gd)
## compile later and use the identifier normally.
func _settings() -> Variant:
	return root.get_node("Settings")


func _test_game_menu() -> void:
	# The Menu button (top right) opens the main menu; its Settings button
	# trades the menu for the settings menu; Esc (or ×) closes the settings
	# menu back to the main menu, and Esc (or ×) closes the main menu to the
	# world. Only one of the two menus is ever visible.
	var world: Node = await _make_world()
	var menu_button: Button = world.get_node("hud_CanvasLayer/MenuButton")
	var game_menu: Control = world.get_node("hud_CanvasLayer/GameMenu")
	var settings_menu: Control = world.get_node("hud_CanvasLayer/SettingsMenu")
	if not _check(menu_button != null and game_menu != null and settings_menu != null,
			"the world lost its menu nodes"):
		world.queue_free()
		await process_frame
		return
	_check(not game_menu.visible and not settings_menu.visible, "both menus should start hidden")

	menu_button.pressed.emit()
	_check(game_menu.visible and not settings_menu.visible, "the Menu button did not open the main menu")

	var settings_button: Button = game_menu.find_child("SettingsButton", true, false)
	if not _check(settings_button != null and settings_button.text == "Settings",
			"the main menu has no Settings button"):
		world.queue_free()
		await process_frame
		return
	settings_button.pressed.emit()
	_check(settings_menu.visible and not game_menu.visible, "Settings did not swap to the settings menu")

	# Esc closes the settings menu, which reopens the main menu behind it.
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	root.push_input(esc)
	await process_frame
	_check(not settings_menu.visible and game_menu.visible,
			"Esc did not return from the settings menu to the main menu")

	# A second Esc closes the main menu to the world.
	root.push_input(esc)
	await process_frame
	_check(not game_menu.visible, "Esc did not close the main menu")

	# The × button closes the main menu too.
	menu_button.pressed.emit()
	var close_button: Button = game_menu.find_child("CloseButton", true, false)
	if _check(close_button != null, "the main menu has no close button"):
		close_button.pressed.emit()
		_check(not game_menu.visible, "the × button did not close the main menu")
	world.queue_free()
	await process_frame


func _test_menu_button_layout() -> void:
	# The Menu button matches the Fleet/Next Ship buttons (240x120) and sits
	# 20px below the resource status bar, in the top-right corner; the system
	# info panel opens below it, clear of the button (the panel used to own
	# that whole corner).
	var world: Node = await _make_world()
	var menu_button: Button = world.get_node("hud_CanvasLayer/MenuButton")
	var fleet_button: Button = world.get_node("hud_CanvasLayer/FleetButton")
	var next_ship_button: Button = world.get_node("hud_CanvasLayer/NextShipButton")
	var panel: Control = world.get_node("hud_CanvasLayer/SystemInfoPanel")
	_check(menu_button.size == Vector2(240.0, 120.0), "the Menu button is %s, expected 240x120" % menu_button.size)
	_check(menu_button.size == fleet_button.size and menu_button.size == next_ship_button.size,
			"the Menu button %s differs from Fleet %s / Next Ship %s" % [menu_button.size, fleet_button.size, next_ship_button.size])
	var menu_rect := menu_button.get_global_rect()
	var vp_size: Vector2 = menu_button.get_viewport().get_visible_rect().size
	_check(menu_rect.position.y == 84.0 and menu_rect.position.x == vp_size.x - 260.0,
			"the Menu button is at %s, expected 20px below the status bar (x %s, y 84) on a %s wide viewport" % [menu_rect.position, vp_size.x - 260.0, vp_size.x])

	# Open the system panel on a hex in sight: it must clear the button.
	var edge := HexCoords.axial_to_tile(HexCoords.tile_to_axial(world.current_hex) + Vector2i(0, 3))
	world._on_tile_clicked(edge)
	await process_frame
	_check(panel.visible, "the system panel did not open")
	var panel_rect := panel.get_global_rect()
	_check(not panel_rect.intersects(menu_rect),
			"the system panel %s overlaps the Menu button %s" % [panel_rect, menu_rect])
	_check(panel_rect.position.y >= menu_rect.end.y,
			"the system panel top %s is not below the Menu button bottom %s" % [panel_rect.position.y, menu_rect.end.y])
	world.queue_free()
	await process_frame


func _test_music_setting() -> void:
	# The settings menu's Music checkbox drives the Settings autoload, which
	# pauses and resumes the world music: unchecking stops playback (keeping
	# the track), re-checking resumes it, and a world loaded while music is
	# off stays silent until the checkbox turns it back on. The config is
	# redirected to a temp file so the real settings file is never touched.
	# (The autoload is fetched from the tree: autoload identifiers do not
	# resolve in this -s-compiled script — see _settings().)
	var settings: Variant = _settings()
	var tmp_path := "user://test_settings_music.cfg"
	settings.config_path = tmp_path
	settings.set_music_enabled(true)
	var world: Node = await _make_world()
	var music: AudioStreamPlayer = world.get_node("WorldMusic")
	var settings_menu: Control = world.get_node("hud_CanvasLayer/SettingsMenu")
	var box: CheckBox = settings_menu.find_child("MusicCheck", true, false)
	if not _check(music != null and box != null, "the world lost its music player or the settings menu its checkbox"):
		world.queue_free()
		await process_frame
		return
	if _check(music.playing, "WorldMusic should play while music is on"):
		settings_menu.open()
		_check(box.button_pressed, "the checkbox should start checked while music is on")
		box.button_pressed = false
		_check(not music.playing, "unchecking Music should stop the world music")
		_check(not settings.music_enabled, "unchecking Music should clear the setting")
		box.button_pressed = true
		_check(music.playing, "re-checking Music should resume the world music")
		_check(settings.music_enabled, "re-checking Music should set the setting")
		settings_menu.close()
	world.queue_free()
	await process_frame

	# A world loaded while music is off stays silent, the checkbox starts
	# unchecked, and enabling music from there starts the playlist.
	settings.set_music_enabled(false)
	var world2: Node = await _make_world()
	var music2: AudioStreamPlayer = world2.get_node("WorldMusic")
	if _check(not music2.playing, "WorldMusic should stay off when music is off at load"):
		var settings_menu2: Control = world2.get_node("hud_CanvasLayer/SettingsMenu")
		settings_menu2.open()
		var box2: CheckBox = settings_menu2.find_child("MusicCheck", true, false)
		_check(not box2.button_pressed, "the checkbox should start unchecked while music is off")
		box2.button_pressed = true
		_check(music2.playing, "enabling music should start the playlist")
		settings_menu2.close()
	world2.queue_free()
	await process_frame
	settings.set_music_enabled(true)
	settings.config_path = "user://settings.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_path))


func _test_settings_persist() -> void:
	# The Settings autoload persists music_enabled to its config file: a fresh
	# instance (the next launch) reads the saved value back, and a missing
	# file keeps the default (on). (The autoload is fetched from the tree:
	# autoload identifiers do not resolve in this -s-compiled script.)
	var settings: Variant = _settings()
	var tmp_path := "user://test_settings_persist.cfg"
	settings.config_path = tmp_path
	settings.set_music_enabled(false)
	var fresh: Node = load("res://scripts/settings.gd").new()
	fresh.config_path = tmp_path
	fresh._load()
	_check(fresh.music_enabled == false, "a fresh session read music back as %s, expected off" % fresh.music_enabled)
	fresh.set_music_enabled(true)
	_check(fresh.music_enabled, "set_music_enabled(true) did not update the value")
	# A missing config file keeps the default.
	var fresh2: Node = load("res://scripts/settings.gd").new()
	fresh2.config_path = "user://test_settings_missing.cfg"
	fresh2._load()
	_check(fresh2.music_enabled, "a missing config should default music to on")
	fresh.free()
	fresh2.free()
	# Restore.
	settings.set_music_enabled(true)
	settings.config_path = "user://settings.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_path))


func _test_title_music_off() -> void:
	# The settings autoload mutes all music: the title track stays off while
	# the setting is off, and autoplays normally when it is on. (Config
	# redirected so the real settings file is never touched; the autoload is
	# fetched from the tree — autoload identifiers do not resolve in this
	# -s-compiled script.)
	var settings: Variant = _settings()
	settings.config_path = "user://test_settings_title.cfg"
	settings.set_music_enabled(false)
	var title: Node = load("res://src/title_screen.tscn").instantiate()
	root.add_child(title)
	await process_frame
	var player: AudioStreamPlayer = title.get_node("AudioStreamPlayer")
	_check(not player.playing, "the title track should stay off while music is disabled")
	title.queue_free()
	await process_frame
	settings.set_music_enabled(true)
	title = load("res://src/title_screen.tscn").instantiate()
	root.add_child(title)
	await process_frame
	player = title.get_node("AudioStreamPlayer")
	_check(player.playing, "the title track should autoplay while music is enabled")
	title.queue_free()
	await process_frame
	settings.config_path = "user://settings.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_settings_title.cfg"))


# ---------------------------------------------------------------- save / load

## The SaveGame autoload node. Autoload identifiers do not resolve in this
## -s-compiled script (see _settings()); the suite redirects its save path in
## _initialize() so no test ever touches the real save file.
func _savegame() -> Variant:
	return root.get_node("SaveGame")


## The explored hexes of one galaxy, as an axial -> true dictionary.
func _explored_set(gm, galaxy_id: int) -> Dictionary:
	var out := {}
	var systems: Dictionary = gm.galaxies[galaxy_id]["systems"]
	for axial in systems:
		if systems[axial].explored:
			out[axial] = true
	return out


## The visited hexes of one galaxy, as an axial -> true dictionary.
func _visited_set(gm, galaxy_id: int) -> Dictionary:
	var out := {}
	var systems: Dictionary = gm.galaxies[galaxy_id]["systems"]
	for axial in systems:
		if systems[axial].visited:
			out[axial] = true
	return out


## The hexes currently in sight in one galaxy, as an axial -> true dictionary.
func _visible_set(gm, galaxy_id: int) -> Dictionary:
	var out := {}
	var systems: Dictionary = gm.galaxies[galaxy_id]["systems"]
	for axial in systems:
		if gm.fog_at_axial(axial, galaxy_id) == gm.Fog.VISIBLE:
			out[axial] = true
	return out


func _test_save_at_end_of_turn() -> void:
	# The game saves at the end of every turn: the save file appears after
	# the first ended turn and holds the fleet's new state (positions, fuel,
	# the order still in flight) plus the galaxy flags, ready for the next
	# session.
	var savegame: Variant = _savegame()
	var world: Node = await _make_world()
	_check(not savegame.save_exists(), "the save file should not exist before the first turn ends")
	world.select_ship(world.ships[0])
	var target := Vector2i(10, -5)
	world._on_move_here_pressed(target)
	world._on_end_turn_pressed()
	await process_frame
	if not _check(savegame.save_exists(), "no save file after the turn ended"):
		world.queue_free()
		await process_frame
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(savegame.save_path))
	if not _check(parsed is Dictionary, "the save file is not a JSON object"):
		world.queue_free()
		await process_frame
		return
	_check(int(parsed["version"]) == 2, "save version is %s, expected 2" % [parsed.get("version")])
	_check(int(parsed["galaxy_seed"]) == 42 and int(parsed["galaxy_count"]) == 2,
			"saved galaxy seed/count %s/%s, expected 42/2" % [parsed.get("galaxy_seed"), parsed.get("galaxy_count")])
	_check(parsed["galaxies"].has("0") and parsed["galaxies"].has("1"), "both galaxies should be saved")
	_check(int(parsed["selected_ship"]) == 0, "saved selection is %s, expected ship 0" % [parsed.get("selected_ship")])
	_check(int(parsed["active_galaxy_id"]) == 0, "saved active galaxy is %s, expected 0" % [parsed.get("active_galaxy_id")])
	var ship_rec: Dictionary = parsed["ships"][0]
	_check(int(ship_rec["id"]) == 0 and str(ship_rec["name"]) == "Ship 1", "saved ship 0 is %s" % [ship_rec])
	_check(str(ship_rec["hull_type"]) == "cruiser", "saved hull_type is %s, expected cruiser" % [ship_rec.get("hull_type")])
	_check(int(ship_rec["fuel"]) == world.ships[0].fuel, "saved fuel %s does not match %d" % [ship_rec["fuel"], world.ships[0].fuel])
	_check(Vector2i(int(ship_rec["hex"][0]), int(ship_rec["hex"][1])) == world.ships[0].hex,
			"saved hex %s does not match the moved ship %s" % [ship_rec["hex"], world.ships[0].hex])
	_check(Vector2i(int(ship_rec["standing_order"][0]), int(ship_rec["standing_order"][1])) == target,
			"saved order %s does not match %s (still in flight)" % [ship_rec["standing_order"], target])
	var visited: Array = parsed["galaxies"]["0"]["visited"]
	# The save stores axial coordinates (the systems dict's keys), not tiles.
	var ship_axial := HexCoords.tile_to_axial(world.ships[0].hex)
	var found := false
	for pair in visited:
		if int(pair[0]) == ship_axial.x and int(pair[1]) == ship_axial.y:
			found = true
			break
	_check(found, "the ship's new hex (axial %s) is not in the saved visited list" % [ship_axial])
	var explored: Array = parsed["galaxies"]["0"]["explored"]
	_check(explored.size() > 0, "nothing is marked explored in the save")
	world.queue_free()
	await process_frame


func _test_save_round_trip() -> void:
	# A played game survives the round trip through the save file: the fleet
	# (positions, fuel, orders, loadouts), the selection, the active galaxy
	# and every galaxy's explored/visited/visible fog come back identical.
	var savegame: Variant = _savegame()
	var world: Node = await _make_world()
	# Play a turn: ship 1 moves toward (10, -5) (its order stays in flight);
	# ship 2 (selected) gets an order of its own, so the save holds
	# a non-default selection and a moved ship.
	world.select_ship(world.ships[0])
	world._on_move_here_pressed(Vector2i(10, -5))
	world.select_ship(world.ships[1])
	var t2: Vector2i = _find_target(world, 1, 2)
	_check(t2 != Vector2i.MIN, "fixture: no valid target for ship 2")
	world._on_move_here_pressed(t2)
	world._on_end_turn_pressed()
	await process_frame
	# Snapshot world A's state before it goes away.
	var gm_a = world.get_node("GalaxyManager")
	var a := {
		"hexes": [world.ships[0].hex, world.ships[1].hex],
		"fuel": [world.ships[0].fuel, world.ships[1].fuel],
		"orders": [world.ships[0].standing_order, world.ships[1].standing_order],
		"sel_idx": world.ships.find(world.selected_ship),
		"focus_idx": world.ships.find(world.focus_ship),
		"active": gm_a.active_galaxy_id,
		"explored": [_explored_set(gm_a, 0), _explored_set(gm_a, 1)],
		"visited": [_visited_set(gm_a, 0), _visited_set(gm_a, 1)],
		"visible": [_visible_set(gm_a, 0), _visible_set(gm_a, 1)],
	}
	world.queue_free()
	await process_frame

	# Continue: the title screen's flow — read the save, start the world.
	_check(savegame.continue_game(), "the save could not be read back")
	var world2: Node = await _make_world()
	var gm_b = world2.get_node("GalaxyManager")
	if not _check(world2.ships.size() == 2, "the loaded fleet has %d ships, expected 2" % world2.ships.size()):
		world2.queue_free()
		await process_frame
		return
	_check(savegame.loaded_state.is_empty(), "the world did not consume the loaded state")
	for i in world2.ships.size():
		_check(world2.ships[i].hex == a["hexes"][i], "ship %d at %s, expected %s" % [i, world2.ships[i].hex, a["hexes"][i]])
		_check(world2.ships[i].fuel == a["fuel"][i], "ship %d fuel %d, expected %d" % [i, world2.ships[i].fuel, a["fuel"][i]])
		_check(world2.ships[i].standing_order == a["orders"][i], "ship %d order %s, expected %s" % [i, world2.ships[i].standing_order, a["orders"][i]])
	_check(world2.ships.find(world2.selected_ship) == a["sel_idx"], "selected ship is %d, expected %d" % [world2.ships.find(world2.selected_ship), a["sel_idx"]])
	_check(world2.ships.find(world2.focus_ship) == a["focus_idx"], "focus ship is %d, expected %d" % [world2.ships.find(world2.focus_ship), a["focus_idx"]])
	_check(gm_b.active_galaxy_id == a["active"], "active galaxy is %d, expected %d" % [gm_b.active_galaxy_id, a["active"]])
	for gid in [0, 1]:
		_check(_explored_set(gm_b, gid) == a["explored"][gid], "galaxy %d explored set differs" % gid)
		_check(_visited_set(gm_b, gid) == a["visited"][gid], "galaxy %d visited set differs" % gid)
		_check(_visible_set(gm_b, gid) == a["visible"][gid], "galaxy %d visible set differs" % gid)
	# The loadouts survive too: ship 1 keeps its sensor and science lab, ship 2
	# stays a scout.
	_check(int(world2.ships[0].components.get(&"sensor", 0)) == 1, "ship 1 lost its sensor")
	_check(int(world2.ships[0].components.get(&"science_lab", 0)) == 1, "ship 1 lost its science lab")
	_check(world2.ships[1].hull_type == &"scout", "ship 2 hull_type is %s, expected scout" % [world2.ships[1].hull_type])
	world2.queue_free()
	await process_frame


func _test_save_warp_round_trip() -> void:
	# A queued warp is part of the save: exiting mid-turn (the menu's Exit
	# Game button saves before quitting) keeps the warp queued, and the
	# loaded world resolves it at the next end of turn.
	var savegame: Variant = _savegame()
	var world: Node = await _make_world()
	# warp_focus_ship() only queues a warp-drive ship; ship 1 starts without one
	# now (it is researched), so fit it for this test.
	world.ships[0].components[&"warp_drive"] = 1
	world.warp_focus_ship()
	_check(world.ships[0].warping, "fixture: the warp was not queued")
	world.save_game()
	_check(savegame.save_exists(), "the mid-turn save was not written")
	world.queue_free()
	await process_frame
	_check(savegame.continue_game(), "the save could not be read back")
	var world2: Node = await _make_world()
	_check(world2.ships[0].warping, "the queued warp did not survive the round trip")
	_check(world2.ships[0].standing_order == null, "the warp should have cleared the standing order")
	world2.queue_free()
	await process_frame


func _test_save_wait_round_trip() -> void:
	# WAIT is part of the save: exiting mid-turn (the menu's Exit Game button
	# saves before quitting) keeps the order, and the loaded ship is still not
	# idle — the End Turn cycle skips it and the turn leaves it in place.
	var savegame: Variant = _savegame()
	var world: Node = await _make_world()
	world.wait_focus_ship()
	_check(world.ships[0].waiting, "fixture: the WAIT order was not set")
	var hex_before: Vector2i = world.ships[0].hex
	world.save_game()
	_check(savegame.save_exists(), "the mid-turn save was not written")
	world.queue_free()
	await process_frame
	_check(savegame.continue_game(), "the save could not be read back")
	var world2: Node = await _make_world()
	_check(world2.ships[0].waiting, "the WAIT order did not survive the round trip")
	_check(world2.ships[0].standing_order == null, "WAIT should have cleared the standing order")
	# The loaded ship is still not idle: the cycle offers ship 2 (the idle
	# one), never the waiting ship 1, and the turn leaves ship 1 in place.
	_check(world2._next_idle_ship() == world2.ships[1],
			"the loaded cycle offered %s, expected idle ship 2" % [world2._next_idle_ship()])
	world2._on_end_turn_pressed()
	await process_frame
	_check(world2.ships[0].hex == hex_before,
			"the waiting ship moved: %s, expected %s" % [world2.ships[0].hex, hex_before])
	_check(world2.ships[0].waiting, "the WAIT order did not survive the turn")
	world2.queue_free()
	await process_frame


## Harvested resource deposits survive the round trip: the galaxies regenerate
## from the seed with their full generated amounts, so the save carries every
## system's remaining deposits and the fleet's global stores, and the loaded
## world harvests from the drained amounts, not the generated ones.
func _test_save_resource_deposits_round_trip() -> void:
	var savegame: Variant = _savegame()
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var fuel_tile := _find_fuel_tile(gm.galaxies[0]["systems"])
	if not _check(fuel_tile != Vector2i.MIN, "fixture: the galaxy should hold a fuel tile"):
		world.queue_free()
		await process_frame
		return
	# Pin every deposit the harvesters collect on the tile to a known amount
	# (ship 1 carries a harvester and a science lab; the science deposit proves
	# both the lab's drain and its save/load round trip).
	var system: Dictionary = gm.get_system_at(fuel_tile, 0)
	system.resources = [
		{"type": "fuel", "amount": 12},
		{"type": "minerals", "amount": 12},
		{"type": "radioactives", "amount": 12},
		{"type": "food", "amount": 12},
		{"type": "science", "amount": 12},
	]
	var ship1: Ship = world.ships[0]
	ship1.hex = fuel_tile
	ship1.fuel = 50
	# The end of the turn auto-saves: ship 1 collects 10 of each harvester
	# resource (deposits 12 → 2, stores 0 → 10) and 5 science with its lab
	# (deposit 12 → 7, store 0 → 5), and the save goes out with the drained
	# deposits and the stores.
	world._on_end_turn_pressed()
	await process_frame
	_check(ship1.fuel == 60, "the harvest should fill to 60: %d" % ship1.fuel)
	for type in ["fuel", "minerals", "radioactives", "food"]:
		var deposit: Dictionary = _resource_of(system, type)
		_check(int(deposit.get("amount", -1)) == 2, "the %s deposit should drain to 2: %s" % [type, str(deposit.get("amount"))])
	_check(world.store_minerals == 10 and world.store_radioactives == 10 and world.store_food == 10,
			"the stores should be 10/10/10 after one harvest: %d/%d/%d" % [world.store_minerals, world.store_radioactives, world.store_food])
	_check(int(_resource_of(system, "science").get("amount", -1)) == 7,
			"the science deposit should drain to 7: %s" % str(_resource_of(system, "science").get("amount")))
	_check(world.store_science == 5, "the science store should be 5 after one lab harvest: %d" % world.store_science)
	world.queue_free()
	await process_frame

	_check(savegame.continue_game(), "the save could not be read back")
	var world2: Node = await _make_world()
	var gm2 = world2.get_node("GalaxyManager")
	if not _check(world2.ships.size() == 2, "the loaded fleet has %d ships, expected 2" % world2.ships.size()):
		world2.queue_free()
		await process_frame
		return
	_check(world2.ships[0].fuel == 60, "the loaded fuel should be 60: %d" % world2.ships[0].fuel)
	_check(world2.store_minerals == 10 and world2.store_radioactives == 10 and world2.store_food == 10,
			"the loaded stores should be 10/10/10: %d/%d/%d" % [world2.store_minerals, world2.store_radioactives, world2.store_food])
	_check(world2.store_science == 5, "the loaded science store should be 5: %d" % world2.store_science)
	var system2: Dictionary = gm2.get_system_at(fuel_tile, 0)
	for type in ["fuel", "minerals", "radioactives", "food"]:
		var deposit2: Dictionary = _resource_of(system2, type)
		_check(int(deposit2.get("amount", -1)) == 2,
				"the loaded %s deposit should be the drained 2, not the generated amount: %s" % [type, str(deposit2.get("amount"))])
	_check(int(_resource_of(system2, "science").get("amount", -1)) == 7,
			"the loaded science deposit should be the drained 7, not the generated amount: %s" % str(_resource_of(system2, "science").get("amount")))
	# Harvesting again takes only what is left: +2 fuel, +2 to each store, the
	# four harvester deposits empty, and the lab takes 5 of the 7 science left
	# (store 5 → 10, deposit 7 → 2).
	world2._on_end_turn_pressed()
	await process_frame
	_check(world2.ships[0].fuel == 62, "the loaded harvest should take only the 2 left: %d, expected 62" % world2.ships[0].fuel)
	_check(world2.store_minerals == 12 and world2.store_radioactives == 12 and world2.store_food == 12,
			"the loaded stores should take only the 2 left each: %d/%d/%d, expected 12/12/12" % [world2.store_minerals, world2.store_radioactives, world2.store_food])
	for type in ["fuel", "minerals", "radioactives", "food"]:
		var deposit3: Dictionary = _resource_of(system2, type)
		_check(int(deposit3.get("amount", -1)) == 0, "the %s deposit should be empty: %s" % [type, str(deposit3.get("amount"))])
	_check(int(_resource_of(system2, "science").get("amount", -1)) == 2,
			"the science deposit should be the 2 left after the lab's take: %s" % str(_resource_of(system2, "science").get("amount")))
	_check(world2.store_science == 10, "the science store should be 10 after the second lab harvest: %d" % world2.store_science)
	# One more turn: the lab takes the last 2 science (store 10 → 12) and every
	# deposit, science included, is empty.
	world2._on_end_turn_pressed()
	await process_frame
	_check(int(_resource_of(system2, "science").get("amount", -1)) == 0,
			"the science deposit should be empty: %s" % str(_resource_of(system2, "science").get("amount")))
	_check(world2.store_science == 12, "the science store should be 12 after the last take: %d" % world2.store_science)
	world2.queue_free()
	await process_frame


func _test_title_continue_buttons() -> void:
	# The title screen offers EXIT, NEW GAME and CONTINUE; Continue is only
	# enabled once a save exists (disabled on a fresh install), and the other
	# two are always available.
	var savegame: Variant = _savegame()
	# No save: Continue disabled.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(savegame.save_path))
	var title: Node = load("res://src/title_screen.tscn").instantiate()
	root.add_child(title)
	await process_frame
	var vbox: VBoxContainer = title.get_node("VBoxContainer")
	var exit_button: MenuButton = vbox.get_node("ExitButton")
	var start_button: MenuButton = vbox.get_node("StartButton")
	var continue_button: MenuButton = vbox.get_node("ContinueButton")
	if not _check(exit_button != null and start_button != null and continue_button != null,
			"the title screen lost its buttons"):
		title.queue_free()
		await process_frame
		return
	_check(exit_button.text == "EXIT", "the exit button reads '%s'" % exit_button.text)
	_check(start_button.text == "NEW GAME", "the new game button reads '%s'" % start_button.text)
	_check(continue_button.text == "CONTINUE", "the continue button reads '%s'" % continue_button.text)
	_check(continue_button.disabled, "Continue should be disabled without a save")
	title.queue_free()
	await process_frame
	# A save exists: Continue enabled.
	savegame.save_game({"version": 1})
	title = load("res://src/title_screen.tscn").instantiate()
	root.add_child(title)
	await process_frame
	continue_button = title.get_node("VBoxContainer/ContinueButton")
	_check(continue_button != null and not continue_button.disabled, "Continue should be enabled with a save")
	title.queue_free()
	await process_frame


func _test_exit_game_saves() -> void:
	# The in-game menu's Exit Game button saves the game and closes it. The
	# quit itself is not exercised here (it would end the test process): the
	# button, its signal, the world's handler wiring and the save it triggers
	# are checked instead.
	var savegame: Variant = _savegame()
	var world: Node = await _make_world()
	var game_menu: Control = world.get_node("hud_CanvasLayer/GameMenu")
	var exit_button: Button = game_menu.find_child("ExitButton", true, false)
	if not _check(exit_button != null and exit_button.text == "Exit Game", "the main menu has no Exit Game button"):
		world.queue_free()
		await process_frame
		return
	_check(game_menu.exit_pressed.is_connected(world._on_exit_game_pressed),
			"the world does not handle the menu's exit_pressed signal")
	# The button emits the signal. Pressed on a standalone menu: the world's
	# handler would quit the process, so the button is not pressed there.
	var standalone: Control = load("res://src/ui/game_menu.tscn").instantiate()
	root.add_child(standalone)
	await process_frame
	var emitted := []
	standalone.exit_pressed.connect(func(): emitted.append(true))
	var btn: Button = standalone.find_child("ExitButton", true, false)
	btn.pressed.emit()
	_check(emitted.size() == 1, "the Exit Game button did not emit exit_pressed")
	standalone.queue_free()
	await process_frame
	# The world's save path writes the file (the same call the exit handler
	# makes before quitting).
	world.save_game()
	_check(savegame.save_exists(), "save_game() did not write the save file")
	world.queue_free()
	await process_frame


func _test_sfx() -> void:
	# SFX wiring: the jet engine sounds when an on-screen ship starts its hop,
	# the horn-up sounds at the start of a warp animation, and the horn-down
	# sounds at the dark beat of the warp animation, before the ship fades
	# back in. The mix: the engine 15 dB down, both horns 10 dB down, and the
	# engine sound is half its original length.
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var engine_sfx: AudioStreamPlayer = world.get_node("EngineSfx")
	var warp_up: AudioStreamPlayer = world.get_node("WarpStartSfx")
	var warp_down: AudioStreamPlayer = world.get_node("WarpEndSfx")
	if not _check(engine_sfx != null and warp_up != null and warp_down != null,
			"the world has no SFX players"):
		world.queue_free()
		await process_frame
		return
	_check(engine_sfx.stream != null and warp_up.stream != null and warp_down.stream != null,
			"an SFX player has no stream")
	_check(engine_sfx.volume_db == -15.0,
			"the engine sound should be 15 dB quieter, got %s" % engine_sfx.volume_db)
	_check(warp_up.volume_db == -10.0 and warp_down.volume_db == -10.0,
			"both warp horns should be 10 dB quieter, got %s / %s" % [warp_up.volume_db, warp_down.volume_db])
	# The jet engine sound was halved: 1.660s -> 0.830s.
	_check(abs(engine_sfx.stream.get_length() - 0.83) < 0.05,
			"the engine sound should be ~0.83s long, got %s" % engine_sfx.stream.get_length())

	# An on-screen ship's move starts the engine sound (ship 1, galaxy 0, the
	# default selection; the target is 2 hexes away, so it arrives this turn).
	world.select_ship(world.ships[0])
	var t: Vector2i = _find_target(world, 0, 2)
	_check(t != Vector2i.MIN, "fixture: no valid target for ship 1")
	world._on_move_here_pressed(t)
	world._on_end_turn_pressed()
	_check(engine_sfx.playing, "the engine sound should play when an on-screen ship moves")

	# An off-screen ship's move stays silent: the shipped roster keeps both
	# ships in galaxy 0, so ship 2 is moved to galaxy 1 (its old split start)
	# and ordered there; the view switches back to galaxy 0 and the turn ends.
	engine_sfx.stop()
	world._clear_standing_order(world.ships[0])
	world.ships[1].galaxy_id = 1
	world.ships[1].hex = Vector2i(12, 1)
	world.select_ship(world.ships[1])
	var t2: Vector2i = _find_target(world, 1, 2)
	_check(t2 != Vector2i.MIN, "fixture: no valid target for ship 2")
	world._on_move_here_pressed(t2)
	world.select_ship(world.ships[0])
	world._on_end_turn_pressed()
	_check(not engine_sfx.playing, "the engine sound should stay silent for an off-screen ship")

	# Warp: the horn-up sounds as the animation starts...
	# Ship 1 no longer starts with a warp drive (it is researched now); fit one.
	world.ships[0].components[&"warp_drive"] = 1
	warp_up.stop()
	world.warp_focus_ship()
	_check(world.ships[0].warping, "fixture: the warp was not queued")
	world._on_end_turn_pressed()
	_check(warp_up.playing, "the horn-up should play at the start of the warp animation")
	# ...and the horn-down sounds at the dark beat, before the ship fades
	# back in — not after the animation has finished.
	var horn_started: bool = await _wait_until(func(): return warp_down.playing)
	_check(horn_started, "the horn-down should start during the warp animation")
	_check(not world._warp_anims.is_empty(),
			"the horn-down should start before the warp animation finishes")
	var landed: bool = await _wait_until(func(): return world._warp_anims.is_empty())
	_check(landed, "the warp animation should finish within 10s")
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
	"planets": [
		{"size": GalaxyGenerator.PlanetSize.MEDIUM, "type": GalaxyGenerator.PlanetType.OCEAN},
		{"size": GalaxyGenerator.PlanetSize.HUGE, "type": GalaxyGenerator.PlanetType.GAS},
	],
	"resources": [{"type": "fuel", "amount": 7}, {"type": "minerals", "amount": 55}, {"type": "radioactives", "amount": 30}, {"type": "food", "amount": 80}],
	"danger_level": 3,
	"explored": false,
	"visited": false,
}


func _make_panel() -> Control:
	var panel: Control = load(PANEL_SCENE).instantiate()
	root.add_child(panel)
	await process_frame
	return panel


func _test_panel_star_and_non_star() -> void:
	var panel := await _make_panel()
	_check(not panel.visible, "panel should start hidden")
	panel.show_system(STAR_SYSTEM_FIXTURE)
	_check(panel.visible, "panel not shown")
	_check(panel.title_label.text == "Gamma Secundus", "title '%s'" % panel.title_label.text)
	_check(panel.type_label.visible and panel.type_label.text == "Star system", "type '%s' visible=%s" % [panel.type_label.text, panel.type_label.visible])
	_check(panel.details.visible, "details hidden for a star system")
	_check(panel.planet_label.text == "Planets: 2", "planet '%s'" % panel.planet_label.text)
	_check(panel.danger_label.text == "Danger: 3 / 5", "danger '%s'" % panel.danger_label.text)
	_check(panel.resources_label.text == "Resources: Fuel 7, Minerals 55, Radioactives 30, Food 80", "resources '%s'" % panel.resources_label.text)
	_check(panel.status_label.text == "Unexplored, not visited", "status '%s'" % panel.status_label.text)
	_check(panel.format_resources([]) == "None", "empty resources should read None")
	# A drained deposit still shows, at 0 — the panel reports what exists.
	_check(panel.format_resources([{"type": "fuel", "amount": 0}]) == "Fuel 0", "a depleted deposit should read Fuel 0")
	var drained := STAR_SYSTEM_FIXTURE.duplicate(true)
	drained.resources = [{"type": "fuel", "amount": 0}]
	panel.show_system(drained)
	_check(panel.resources_label.text == "Resources: Fuel 0", "depleted resources '%s'" % panel.resources_label.text)

	# A nebula on the same panel: no planet/danger lines, but its fuel deposit
	# shows — nebulae always hold one.
	var nebula := {"position": Vector2i(0, 1), "type": GalaxyGenerator.SystemType.NEBULA, "name": "",
		"planets": [], "resources": [{"type": "fuel", "amount": 42}], "danger_level": 0,
		"explored": true, "visited": false}
	panel.show_system(nebula)
	_check(panel.title_label.text == "Nebula", "title '%s'" % panel.title_label.text)
	_check(not panel.type_label.visible, "type line should be hidden when the title is the type")
	_check(not panel.details.visible, "details should be hidden for a nebula")
	_check(panel.resources_label.visible, "a nebula's fuel deposit should show")
	_check(panel.resources_label.text == "Resources: Fuel 42", "nebula resources '%s'" % panel.resources_label.text)
	_check(panel.status_label.text == "Explored, not visited", "status '%s'" % panel.status_label.text)
	_check(panel.system == nebula, "panel.system not updated")

	# An asteroid field carries its deposits and shows the resources line,
	# but neither the planet nor the danger line.
	var asteroid := {"position": Vector2i(2, 2), "type": GalaxyGenerator.SystemType.ASTEROID_FIELD, "name": "",
		"planets": [], "resources": [{"type": "minerals", "amount": 150}, {"type": "radioactives", "amount": 90}],
		"danger_level": 0, "explored": false, "visited": false}
	panel.show_system(asteroid)
	_check(not panel.details.visible, "an asteroid field should hide the details line")
	_check(panel.resources_label.visible, "an asteroid field's deposits should show")
	_check(panel.resources_label.text == "Resources: Minerals 150, Radioactives 90", "asteroid resources '%s'" % panel.resources_label.text)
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


# ---------------------------------------------------------------- visiting

func _count_visited(galaxy_data: Dictionary) -> int:
	var n := 0
	for axial in galaxy_data["systems"]:
		if galaxy_data["systems"][axial].visited:
			n += 1
	return n


## The tile `_press_move(action)` moves to: the neighbour of the world's
## current hex in the action's direction. Axial neighbor directions in the
## flat-top odd-q layout: north/south are straight up/down, the east and west
## hexes slant half a row.
func _move_target(world: Node, action: String) -> Vector2i:
	var sides := {
		"move_north": Vector2i(0, -1),
		"move_northeast": Vector2i(1, -1),
		"move_southeast": Vector2i(1, 0),
		"move_south": Vector2i(0, 1),
		"move_southwest": Vector2i(-1, 1),
		"move_northwest": Vector2i(-1, 0),
	}
	return HexCoords.axial_to_tile(HexCoords.tile_to_axial(world.current_hex) + sides[action])


## Queues a move to an adjacent tile via the tile context menu's "Move Here"
## row, then ends the turn so the queued order executes.
func _press_move(action: String, world: Node) -> void:
	# Orders are per selected ship; select the first ship so its order runs.
	world.select_ship(world.ships[0])
	world._on_move_here_pressed(_move_target(world, action))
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
	applier.free()


func _test_world_marks_visited() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	var start: Vector2i = world.current_hex
	_check(gm.get_system_at(start, 0).visited, "starting hex %s not visited" % [start])
	_check(gm.get_system_at(world.ships[1].hex, 0).visited, "second ship's starting hex not visited in galaxy 0")
	_check(_count_visited(gm.galaxies[0]) == 2, "%d visited in galaxy 0 at start, expected 2 (ship 1's and ship 2's starts)" % _count_visited(gm.galaxies[0]))
	_check(_count_visited(gm.galaxies[1]) == 0, "%d visited in galaxy 1 at start, expected 0 (no ship starts there)" % _count_visited(gm.galaxies[1]))

	await _press_move("move_north", world)
	var moved_to: Vector2i = world.current_hex
	if _check(moved_to == start + Vector2i(0, -1), "move_north went from %s to %s" % [start, moved_to]):
		_check(gm.get_system_at(moved_to, 0).visited and gm.get_system_at(moved_to, 0).explored, "hex %s not marked after moving there" % [moved_to])
		_check(_count_visited(gm.galaxies[0]) == 3, "%d visited in galaxy 0 after one move, expected 3" % _count_visited(gm.galaxies[0]))
		_check(_count_visited(gm.galaxies[1]) == 0, "%d visited in galaxy 1 after a galaxy-0 move, expected 0" % _count_visited(gm.galaxies[1]))
	world.queue_free()
	await process_frame


func _test_panel_updates_on_visit() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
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


# ---------------------------------------------------------------- fuel

const FUEL_MOVES := ["move_north", "move_north", "move_northeast", "move_southeast", "move_south", "move_southwest"]


## Runs world.tscn with a galaxy seed and the FUEL_MOVES key presses.
## Returns the fuel left after placement and after each move.
func _fuel_history(galaxy_seed: int) -> Array:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	world.get_node("GalaxyManager").galaxy_seed = galaxy_seed
	root.add_child(world)
	await process_frame
	var history := [world.fuel]
	var gm = world.get_node("GalaxyManager")
	for action in FUEL_MOVES:
		var before: Vector2i = world.current_hex
		# The route's terrain is incidental to this test (fuel costs are fixed
		# per tile): clear each target hex so no seed's asteroid layout can
		# block a move, and strip its resources so no seed's fuel deposit can
		# feed ship 1's harvester and blur the burn.
		var target := _move_target(world, action)
		var system: Dictionary = gm.galaxy_data["systems"][HexCoords.tile_to_axial(target)]
		system.type = GalaxyGenerator.SystemType.EMPTY
		system.resources = []
		await _press_move(action, world)
		_check(world.current_hex != before, "%s from %s did not move (seed %d)" % [action, before, galaxy_seed])
		history.append(world.fuel)
	world.queue_free()
	await process_frame
	return history


func _test_fuel_costs_are_fixed() -> void:
	var a: Array = await _fuel_history(GALAXY_SEED)
	randomize()  # the global generator must not matter: costs are pure data now
	var b: Array = await _fuel_history(GALAXY_SEED)
	_check(a == b, "same seed, different fuel: %s vs %s" % [a, b])
	# Placement is free; each move burns the engines' fixed FUEL_PER_TILE
	# (10) per tile, and every _press_move step is exactly one tile.
	_check(a[0] == 200, "fuel after placement is %d, expected the full 200" % a[0])
	for i in range(1, a.size()):
		if not _check(a[i] == a[i - 1] - 10, "fuel step %d in %s is not a fixed 10" % [i, a]):
			break
	# Costs are data, not RNG: a different galaxy seed changes the map layout
	# but never the fuel history.
	var other: Array = await _fuel_history(GALAXY_SEED + 1)
	_check(a == other, "seeds %d and %d gave different fuel: %s vs %s" % [GALAXY_SEED, GALAXY_SEED + 1, a, other])


## The harvester: a ship fitted with one and standing on a tile whose system
## holds resources collects up to its HARVEST_PER_TURN (10) of each resource
## type present at the end of every turn — fuel into its tank, clamped by the
## tank's free space; minerals, radioactives and food into the fleet's global
## stores, uncapped — and the system loses exactly what was collected: a
## partial deposit yields a partial take, a full tank collects no more fuel,
## and a deposit at 0 yields nothing. A ship without a harvester collects
## nothing on the same tile.
func _test_harvester() -> void:
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	# The shipped loadouts: ship 1 carries a harvester, ship 2 does not.
	_check(world.ships[0].harvest_per_turn() == 10, "ship 1 should harvest 10/turn, got %d" % world.ships[0].harvest_per_turn())
	_check(world.ships[1].harvest_per_turn() == 0, "ship 2 should harvest nothing, got %d" % world.ships[1].harvest_per_turn())
	# The global stores start at 0.
	_check(world.store_minerals == 0 and world.store_radioactives == 0 and world.store_food == 0,
			"the stores should start at 0: %d/%d/%d" % [world.store_minerals, world.store_radioactives, world.store_food])

	# A tile in the home galaxy (seed 42 — a star system or a nebula, both
	# hold a fuel deposit), looked up rather than pinned so a regenerated
	# galaxy cannot break the fixture; every deposit it carries is pinned to a
	# known amount so the depletion arithmetic is exact.
	var fuel_tile_0 := _find_fuel_tile(gm.galaxies[0]["systems"])
	if not _check(fuel_tile_0 != Vector2i.MIN, "fixture: the galaxy should hold a fuel tile"):
		world.queue_free()
		await process_frame
		return
	var system: Dictionary = gm.get_system_at(fuel_tile_0, 0)
	system.resources = [
		{"type": "fuel", "amount": 100},
		{"type": "minerals", "amount": 100},
		{"type": "radioactives", "amount": 100},
		{"type": "food", "amount": 100},
	]
	var bar_minerals: Label = world.get_node("hud_CanvasLayer/ResourceStatusBar/Margin/Row/MineralsLabel")
	var bar_radioactives: Label = world.get_node("hud_CanvasLayer/ResourceStatusBar/Margin/Row/RadioactivesLabel")
	var bar_food: Label = world.get_node("hud_CanvasLayer/ResourceStatusBar/Margin/Row/FoodLabel")

	# Ship 1 (harvester x1) stands on the tile with a damaged tank: two ended
	# turns collect 10 of each resource — the harvest is per turn, at the
	# ship's hex, with no order involved — and the deposits lose what was
	# collected: 100 → 90 → 80, while the stores climb 10 → 20.
	var ship1: Ship = world.ships[0]
	ship1.hex = fuel_tile_0
	ship1.fuel = 100
	world._on_end_turn_pressed()
	await process_frame
	_check(ship1.fuel == 110, "after one turn on a resource tile: %d, expected 110" % ship1.fuel)
	for type in ["fuel", "minerals", "radioactives", "food"]:
		_check(int(_resource_of(system, type).get("amount", -1)) == 90,
				"the %s deposit should drop to 90 after one harvest: %s" % [type, str(_resource_of(system, type).get("amount"))])
	_check(world.store_minerals == 10 and world.store_radioactives == 10 and world.store_food == 10,
			"the stores should be 10/10/10 after one harvest: %d/%d/%d" % [world.store_minerals, world.store_radioactives, world.store_food])
	world._on_end_turn_pressed()
	await process_frame
	_check(ship1.fuel == 120, "after two turns on a resource tile: %d, expected 120" % ship1.fuel)
	for type in ["fuel", "minerals", "radioactives", "food"]:
		_check(int(_resource_of(system, type).get("amount", -1)) == 80,
				"the %s deposit should drop to 80 after two harvests: %s" % [type, str(_resource_of(system, type).get("amount"))])
	_check(world.store_minerals == 20 and world.store_radioactives == 20 and world.store_food == 20,
			"the stores should be 20/20/20 after two harvests: %d/%d/%d" % [world.store_minerals, world.store_radioactives, world.store_food])
	# The status bar follows the harvest.
	_check(bar_minerals.text == "Minerals: 20" and bar_radioactives.text == "Radioactives: 20" and bar_food.text == "Food: 20",
			"the status bar should follow the stores: '%s' / '%s' / '%s'" % [bar_minerals.text, bar_radioactives.text, bar_food.text])

	# The tank clamps at its capacity: 195 + 10 fills to 200, never past, and
	# only the 5 actually collected leave the fuel deposit — the uncapped
	# stores still take their full 10.
	ship1.fuel = 195
	world._on_end_turn_pressed()
	await process_frame
	_check(ship1.fuel == 200, "the harvest should clamp to capacity: %d, expected 200" % ship1.fuel)
	_check(int(_resource_of(system, "fuel").get("amount", -1)) == 75,
			"the fuel deposit should drop by the 5 collected: %s" % str(_resource_of(system, "fuel").get("amount")))
	_check(world.store_minerals == 30 and world.store_radioactives == 30 and world.store_food == 30,
			"the uncapped stores should keep filling: %d/%d/%d, expected 30/30/30" % [world.store_minerals, world.store_radioactives, world.store_food])

	# A full tank collects no more fuel, so the fuel deposit stays untouched —
	# but the uncapped stores keep filling.
	world._on_end_turn_pressed()
	await process_frame
	_check(int(_resource_of(system, "fuel").get("amount", -1)) == 75,
			"a full tank should not drain the fuel deposit: %s" % str(_resource_of(system, "fuel").get("amount")))
	_check(world.store_minerals == 40 and world.store_radioactives == 40 and world.store_food == 40,
			"the stores should keep filling: %d/%d/%d, expected 40/40/40" % [world.store_minerals, world.store_radioactives, world.store_food])

	# A deposit smaller than the rate yields a partial take: 3 left of food.
	# The other deposits are emptied so this isolates the partial take.
	var fuel_dep: Dictionary = _resource_of(system, "fuel")
	fuel_dep["amount"] = 0
	var minerals_dep: Dictionary = _resource_of(system, "minerals")
	minerals_dep["amount"] = 0
	var radioactives_dep: Dictionary = _resource_of(system, "radioactives")
	radioactives_dep["amount"] = 0
	var food_dep: Dictionary = _resource_of(system, "food")
	food_dep["amount"] = 3
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_food == 43, "a partial deposit should yield a partial fill: %d, expected 43" % world.store_food)
	_check(int(_resource_of(system, "food").get("amount", -1)) == 0, "the food deposit should be empty")
	# At 0 nothing more is collected, turn after turn.
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_food == 43, "a depleted deposit should yield nothing: %d, expected 43" % world.store_food)
	_check(int(_resource_of(system, "food").get("amount", -1)) == 0, "the deposit should stay empty")

	# Ship 2 (no harvester) stands on the depleted tile with a damaged tank:
	# nothing is collected.
	var ship2: Ship = world.ships[1]
	ship2.hex = fuel_tile_0
	ship2.fuel = 10
	world._on_end_turn_pressed()
	await process_frame
	_check(ship2.fuel == 10, "a ship without a harvester should not harvest: %d, expected 10" % ship2.fuel)
	_check(world.store_minerals == 40 and world.store_radioactives == 40 and world.store_food == 43,
			"a ship without a harvester should not fill the stores: %d/%d/%d" % [world.store_minerals, world.store_radioactives, world.store_food])

	# Ship 1 stripped of its harvester collects nothing on fresh deposits
	# either: the component, not the tile, does the harvesting.
	system.resources = [
		{"type": "fuel", "amount": 40},
		{"type": "minerals", "amount": 40},
		{"type": "radioactives", "amount": 40},
		{"type": "food", "amount": 40},
	]
	ship1.fuel = 100
	ship1.components = {}
	world._on_end_turn_pressed()
	await process_frame
	_check(ship1.fuel == 100, "a ship without a harvester should not harvest: %d, expected 100" % ship1.fuel)
	for type in ["fuel", "minerals", "radioactives", "food"]:
		_check(int(_resource_of(system, type).get("amount", -1)) == 40,
				"no harvester should not drain the %s deposit: %s" % [type, str(_resource_of(system, type).get("amount"))])

	world.queue_free()
	await process_frame


## The science lab: a ship fitted with one and standing on a star system with
## science left collects up to its SCIENCE_PER_TURN (5) of the system's
## science deposit per turn into the fleet's science store, resolved at end of
## turn. The deposit drains and stops at 0, a partial deposit yields a partial
## take, a system with 0 science or no science deposit at all yields nothing,
## the harvester never collects science, and a ship without a lab collects
## none — the component, not the tile, does the harvesting.
func _test_science_lab() -> void:
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	# The shipped loadouts: ship 1 carries a science lab, ship 2 does not.
	_check(world.ships[0].science_per_turn() == 5, "ship 1 should harvest 5 science/turn, got %d" % world.ships[0].science_per_turn())
	_check(world.ships[1].science_per_turn() == 0, "ship 2 should harvest no science, got %d" % world.ships[1].science_per_turn())
	# The science store starts at 0, like the other stores.
	_check(world.store_science == 0, "the science store should start at 0: %d" % world.store_science)

	# A star system tile in the home galaxy, looked up rather than pinned so a
	# regenerated galaxy cannot break the fixture; its deposits are pinned to
	# known amounts so the depletion arithmetic is exact. Fuel rides along
	# (ship 1 carries a harvester too) to prove the harvester never touches
	# science: the deposit loses exactly 5 per turn, not 10.
	var science_tile := _find_star_tile(gm.galaxies[0]["systems"])
	if not _check(science_tile != Vector2i.MIN, "fixture: the galaxy should hold a star system"):
		world.queue_free()
		await process_frame
		return
	var system: Dictionary = gm.get_system_at(science_tile, 0)
	system.resources = [
		{"type": "fuel", "amount": 100},
		{"type": "science", "amount": 50},
	]
	var bar_science: Label = world.get_node("hud_CanvasLayer/ResourceStatusBar/Margin/Row/ScienceLabel")

	# Ship 1 (lab x1) stands on the tile with a damaged tank: two ended turns
	# collect 5 science each — deposit 50 → 45 → 40, store 0 → 5 → 10 — while
	# the harvester takes its 10 fuel per turn and never any science.
	var ship1: Ship = world.ships[0]
	ship1.hex = science_tile
	ship1.fuel = 100
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_science == 5, "the science store should be 5 after one lab harvest: %d" % world.store_science)
	_check(int(_resource_of(system, "science").get("amount", -1)) == 45,
			"the science deposit should drop to 45 after one harvest: %s" % str(_resource_of(system, "science").get("amount")))
	_check(int(_resource_of(system, "fuel").get("amount", -1)) == 90,
			"the harvester should still take its 10 fuel: %s" % str(_resource_of(system, "fuel").get("amount")))
	_check(ship1.fuel == 110, "ship 1's tank should take the 10 fuel: %d" % ship1.fuel)
	_check(bar_science.text == "Science: 5", "the status bar should follow the science store: '%s'" % bar_science.text)
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_science == 10, "the science store should be 10 after two lab harvests: %d" % world.store_science)
	_check(int(_resource_of(system, "science").get("amount", -1)) == 40,
			"the science deposit should drop to 40 after two harvests: %s" % str(_resource_of(system, "science").get("amount")))
	_check(bar_science.text == "Science: 10", "the status bar should follow the science store: '%s'" % bar_science.text)

	# A partial deposit yields a partial take: 3 science left (fuel emptied so
	# the take is isolated). At 0 nothing more is collected, turn after turn.
	system.resources = [
		{"type": "fuel", "amount": 0},
		{"type": "science", "amount": 3},
	]
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_science == 13, "a partial deposit should yield a partial fill: %d, expected 13" % world.store_science)
	_check(int(_resource_of(system, "science").get("amount", -1)) == 0, "the science deposit should be empty")
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_science == 13, "a 0-science system should yield nothing: %d, expected 13" % world.store_science)
	_check(int(_resource_of(system, "science").get("amount", -1)) == 0, "the deposit should stay empty")

	# A second tile for the isolation checks: ship 1 parks on it (its deposits
	# emptied, so it harvests nowhere) while ship 2 tests the science tile.
	var other_tile := Vector2i.MIN
	for pos in HexCoords.cells_in_radius(GalaxyGenerator.HEX_RADIUS):
		var tile := HexCoords.axial_to_tile(pos)
		if tile != science_tile:
			other_tile = tile
			break
	var parked: Dictionary = gm.get_system_at(other_tile, 0)
	parked.resources = []
	ship1.hex = other_tile

	# Ship 2 (no lab, no harvester) stands on fresh deposits: nothing is
	# collected — the store stays at 13 and both deposits untouched.
	system.resources = [
		{"type": "fuel", "amount": 50},
		{"type": "science", "amount": 50},
	]
	var ship2: Ship = world.ships[1]
	ship2.hex = science_tile
	ship2.fuel = 10
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_science == 13, "a ship without a lab should not harvest science: %d, expected 13" % world.store_science)
	_check(int(_resource_of(system, "science").get("amount", -1)) == 50,
			"a ship without a lab should not drain the science deposit: %s" % str(_resource_of(system, "science").get("amount")))
	_check(int(_resource_of(system, "fuel").get("amount", -1)) == 50,
			"a ship without a harvester should not drain the fuel deposit: %s" % str(_resource_of(system, "fuel").get("amount")))
	_check(ship2.fuel == 10, "ship 2's tank should be untouched: %d" % ship2.fuel)

	# Ship 1 stripped of its lab (harvester and tank kept) collects no science
	# on fresh deposits either, while its harvester keeps working: the lab
	# component, not the tile, does the science harvesting.
	ship1.components = {"harvester": 1, "capital_ship_fuel_tank": 1}
	ship1.hex = science_tile
	ship1.fuel = 100
	system.resources = [
		{"type": "fuel", "amount": 40},
		{"type": "science", "amount": 40},
	]
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_science == 13, "a ship without a lab should not harvest science: %d, expected 13" % world.store_science)
	_check(int(_resource_of(system, "science").get("amount", -1)) == 40,
			"a ship without a lab should not drain the science deposit: %s" % str(_resource_of(system, "science").get("amount")))
	_check(int(_resource_of(system, "fuel").get("amount", -1)) == 30,
			"the harvester should still drain fuel: %s" % str(_resource_of(system, "fuel").get("amount")))
	_check(ship1.fuel == 110, "ship 1's tank should take the 10 fuel: %d" % ship1.fuel)

	# A tile with no science deposit at all (a nebula's fuel, say) yields
	# nothing either: the lab stays silent where there is no science to take.
	ship1.components = {"science_lab": 1}
	ship1.fuel = 100
	system.resources = [
		{"type": "fuel", "amount": 50},
	]
	world._on_end_turn_pressed()
	await process_frame
	_check(world.store_science == 13, "a system without a science deposit should yield nothing: %d, expected 13" % world.store_science)
	_check(int(_resource_of(system, "fuel").get("amount", -1)) == 50,
			"a lab-only ship should not drain the fuel deposit: %s" % str(_resource_of(system, "fuel").get("amount")))
	_check(ship1.fuel == 100, "ship 1's tank should be untouched: %d" % ship1.fuel)

	world.queue_free()
	await process_frame


## The resource status bar: a strip across the very top of the screen showing
## the fleet's global stores (Minerals, Radioactives, Food, Science). The
## stores start at 0 and the bar shows it; the bar follows the stores after a
## harvest, and the top-anchored HUD (ship info panel, Menu button, system
## info panel) sits below the bar.
func _test_resource_status_bar() -> void:
	var world: Node = await _make_world()
	var bar: Control = world.get_node("hud_CanvasLayer/ResourceStatusBar")
	if not _check(bar != null, "the world lost its ResourceStatusBar"):
		world.queue_free()
		await process_frame
		return
	var minerals_label: Label = bar.get_node("Margin/Row/MineralsLabel")
	var radioactives_label: Label = bar.get_node("Margin/Row/RadioactivesLabel")
	var food_label: Label = bar.get_node("Margin/Row/FoodLabel")
	var science_label: Label = bar.get_node("Margin/Row/ScienceLabel")
	# The stores start at 0 and the bar shows it.
	_check(world.store_minerals == 0 and world.store_radioactives == 0 and world.store_food == 0 and world.store_science == 0,
			"the stores should start at 0: %d/%d/%d/%d" % [world.store_minerals, world.store_radioactives, world.store_food, world.store_science])
	_check(minerals_label.text == "Minerals: 0" and radioactives_label.text == "Radioactives: 0" and food_label.text == "Food: 0" and science_label.text == "Science: 0",
			"the bar should read the empty stores: '%s' / '%s' / '%s' / '%s'" % [minerals_label.text, radioactives_label.text, food_label.text, science_label.text])
	# The bar spans the viewport's full width across the very top, and the
	# top-anchored HUD sits below it.
	var bar_rect := bar.get_global_rect()
	var vp_size: Vector2 = bar.get_viewport().get_visible_rect().size
	_check(bar_rect.position == Vector2.ZERO and bar_rect.size.x == vp_size.x,
			"the bar is at %s with size %s, expected the full width across the top of a %s wide viewport" % [bar_rect.position, bar_rect.size, vp_size])
	for name in ["ShipInfoPanel", "MenuButton", "SystemInfoPanel"]:
		var control: Control = world.get_node("hud_CanvasLayer/" + name)
		_check(control.get_global_rect().position.y >= bar_rect.end.y,
				"%s at y %s overlaps the status bar (bottom %s)" % [name, control.get_global_rect().position.y, bar_rect.end.y])
	# The bar follows the stores (the world pushes them after every harvest
	# and after a load).
	world.store_minerals = 120
	world.store_radioactives = 45
	world.store_food = 7
	world.store_science = 9
	world._update_resource_bar()
	await process_frame
	_check(minerals_label.text == "Minerals: 120" and radioactives_label.text == "Radioactives: 45" and food_label.text == "Food: 7" and science_label.text == "Science: 9",
			"the bar should follow the stores: '%s' / '%s' / '%s' / '%s'" % [minerals_label.text, radioactives_label.text, food_label.text, science_label.text])
	world.queue_free()
	await process_frame


## The tile of the first system carrying a fuel resource (a star system or a
## nebula — both hold deposits), in cells_in_radius order so it is stable for
## a fixed seed; Vector2i.MIN when the galaxy has none (the caller checks).
func _find_fuel_tile(systems: Dictionary) -> Vector2i:
	for pos in HexCoords.cells_in_radius(GalaxyGenerator.HEX_RADIUS):
		for res in systems[pos].get("resources", []):
			if res is Dictionary and res.get("type", "") == "fuel":
				return HexCoords.axial_to_tile(pos)
	return Vector2i.MIN


## The tile of the first star system, in cells_in_radius order so it is stable
## for a fixed seed; Vector2i.MIN when the galaxy has none (the caller
## checks). Star systems are the only tiles that generate a science deposit.
func _find_star_tile(systems: Dictionary) -> Vector2i:
	for pos in HexCoords.cells_in_radius(GalaxyGenerator.HEX_RADIUS):
		if systems[pos].type == GalaxyGenerator.SystemType.STAR_SYSTEM:
			return HexCoords.axial_to_tile(pos)
	return Vector2i.MIN


## The system's deposit of one resource type, by reference, or an empty
## Dictionary when the system is null or carries no such resource.
func _resource_of(system, type: String) -> Dictionary:
	if system == null:
		return {}
	for res in system.get("resources", []):
		if res is Dictionary and res.get("type", "") == type:
			return res
	return {}


# ---------------------------------------------------------------- fog of war

func _make_world() -> Node:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	return world


func _test_sight_initial() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	# Fleet sight is per ship: each ship's own sight_radius() disc (1 + its
	# SENSOR sum) is visible only in its own galaxy, and each galaxy's explored
	# flags come only from the ships in it. Seed 42 fixtures: both ships start
	# in galaxy 0 — ship 1 (one sensor, radius 3) at (10, 5) and ship 2 (no
	# components, radius 1) two hexes east — so galaxy 0's visible hexes are
	# the union of the two discs, and both discs sit fully inside the map;
	# galaxy 1 holds no ships, so it holds no sight at all.
	for gid in [0, 1]:
		var galaxy: Dictionary = gm.galaxies[gid]
		var bad := []
		var visible := 0
		var expected := 0
		for axial in galaxy["systems"]:
			var in_sight: bool = false
			for i in world.ships.size():
				var s: Ship = world.ships[i]
				if s.galaxy_id == gid and HexCoords.distance(HexCoords.tile_to_axial(s.hex), axial) <= s.sight_radius():
					in_sight = true
					break
			if in_sight:
				expected += 1
			var fog: int = gm.fog_at_axial(axial, gid)
			var want: int = gm.Fog.VISIBLE if in_sight else gm.Fog.UNSEEN
			if fog != want:
				bad.append([axial, in_sight, fog])
			if fog == gm.Fog.VISIBLE:
				visible += 1
				if not galaxy["systems"][axial].explored:
					bad.append([axial, "visible but not explored"])
			elif galaxy["systems"][axial].explored:
				bad.append([axial, "explored outside the own-galaxy discs"])
		_check(bad.is_empty(), "galaxy %d: wrong fog for %d hexes, first %s" % [gid, bad.size(), bad.slice(0, 3)])
		_check(visible == expected, "galaxy %d: %d hexes visible, expected %d (the union of its ships' discs)" % [gid, visible, expected])
	# The shipped loadouts: ship 1's sensor gives radius 3, ship 2's empty
	# loadout gives radius 1.
	_check(world.ships[0].sight_radius() == 3 and world.ships[1].sight_radius() == 1,
			"sight radii should be 3 and 1, got %d and %d" % [world.ships[0].sight_radius(), world.ships[1].sight_radius()])
	world.queue_free()
	await process_frame


func _test_sight_remembers() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	# Ship 1 moves two hexes north in galaxy 0. Ship 2 stays put two hexes
	# east in the same galaxy, so its radius-1 disc stays visible too. The disc
	# is ship 1's own radius (3: one sensor).
	var start := HexCoords.tile_to_axial(world.current_hex)
	await _press_move("move_north", world)
	await _press_move("move_north", world)
	var now := HexCoords.tile_to_axial(world.current_hex)
	_check(HexCoords.distance(start, now) == 2, "expected to be 2 hexes from the start, at %s" % [now])
	var radius: int = world.selected_ship.sight_radius()
	var counts := {gm.Fog.UNSEEN: 0, gm.Fog.SEEN: 0, gm.Fog.VISIBLE: 0}
	var bad := []
	for axial in gm.galaxy_data["systems"]:
		var near_now: bool = HexCoords.distance(now, axial) <= radius
		var seen_before: bool = HexCoords.distance(start, axial) <= radius
		var mid: bool = HexCoords.distance(start + (now - start) / 2, axial) <= radius
		var other_disc: bool = HexCoords.distance(HexCoords.tile_to_axial(world.ships[1].hex), axial) <= world.ships[1].sight_radius()
		var want: int = gm.Fog.VISIBLE if (near_now or other_disc) else (gm.Fog.SEEN if (seen_before or mid) else gm.Fog.UNSEEN)
		var fog: int = gm.fog_at_axial(axial)
		counts[fog] += 1
		if fog != want:
			bad.append([axial, want, fog])
	_check(bad.is_empty(), "wrong fog for %d hexes, first %s" % [bad.size(), bad.slice(0, 3)])
	_check(counts[gm.Fog.SEEN] > 0, "nothing remembered after moving: %s" % [counts])
	world.queue_free()
	await process_frame


## mark_swept(): a move reveals the sight discs swept along its path, so the
## side neighbours of the middle hexes stay SEEN even though the final disc
## never reaches them. A 5-hex straight path with radius 1: the side hex
## (2, -1) is 3 hexes from the goal, so only a swept disc can reveal it.
## mark_swept emits nothing (the turn ends with update_fleet_sight, which
## emits sight_changed once); the sweep is per galaxy and leaves the goal's
## disc to the fleet sight refresh.
func _test_sight_swept_along_path() -> void:
	var applier := _make_applier()
	var d: Vector2i = HexCoords.HEX_DIRS[0]
	var path_axials: Array[Vector2i] = [Vector2i.ZERO, d, d * 2, d * 3, d * 4]
	var path_tiles: Array = []
	for axial in path_axials:
		path_tiles.append(HexCoords.axial_to_tile(axial))
	var side: Vector2i = path_axials[2] + Vector2i(0, -1)  # 1 hex off the middle, 3 from the goal
	var far: Vector2i = Vector2i(0, -3)  # 3+ hexes from every path hex
	var emits := []
	applier.sight_changed.connect(func() -> void: emits.append(true))
	# Sweeping galaxy 1 leaves galaxy 0's fog untouched.
	applier.mark_swept(path_tiles, 1, 1)
	_check(applier.fog_at_axial(side, 1) == applier.Fog.SEEN, "galaxy 1's swept side hex should be SEEN")
	_check(applier.fog_at_axial(side, 0) == applier.Fog.UNSEEN, "galaxy 0 should be untouched by a galaxy-1 sweep")
	# Sweeping the active galaxy marks the side hex explored (SEEN, not
	# visible) and leaves hexes far from the path UNSEEN.
	applier.mark_swept(path_tiles, 1)
	_check(applier.fog_at_axial(side) == applier.Fog.SEEN, "the swept side hex should be SEEN, is %d" % applier.fog_at_axial(side))
	_check(applier.get_system_at(HexCoords.axial_to_tile(side)).explored, "the swept side hex should be explored")
	_check(applier.fog_at_axial(far) == applier.Fog.UNSEEN, "a hex far from the path should stay UNSEEN")
	_check(emits.is_empty(), "mark_swept emitted sight_changed %d times" % emits.size())
	# The fleet sight refresh still makes the goal's disc VISIBLE; the swept
	# hexes stay SEEN and the far hex stays UNSEEN.
	applier.update_fleet_sight([{"galaxy_id": 0, "tile": path_tiles[4], "radius": 1}])
	_check(applier.fog_at_axial(path_axials[4]) == applier.Fog.VISIBLE, "the goal hex should be VISIBLE")
	_check(applier.fog_at_axial(side) == applier.Fog.SEEN, "the swept side hex should stay SEEN, not become visible")
	_check(applier.fog_at_axial(far) == applier.Fog.UNSEEN, "the far hex should stay UNSEEN")
	applier.free()


## Two ships in one galaxy with different sensors: each ship's disc uses its
## own sight_radius() (1 + SENSOR sum), so the fleet's union of discs differs
## from either disc alone — ship A (one sensor) sees a 37-hex disc, sensorless
## ship B only its own 7.
func _test_sight_per_ship_discs() -> void:
	var applier := _make_applier()
	var a := Ship.new(0, "A", HexCoords.axial_to_tile(Vector2i(0, 0)), 200, &"cruiser", 0, {&"sensor": 1})
	var b := Ship.new(1, "B", HexCoords.axial_to_tile(Vector2i(6, 0)), 200, &"scout", 0, {})
	applier.update_fleet_sight([
		{"galaxy_id": 0, "tile": a.hex, "radius": a.sight_radius()},
		{"galaxy_id": 0, "tile": b.hex, "radius": b.sight_radius()},
	])
	var a_axial := HexCoords.tile_to_axial(a.hex)
	var b_axial := HexCoords.tile_to_axial(b.hex)
	_check(a.sight_radius() == 3 and b.sight_radius() == 1, "radii should be 3 and 1, got %d and %d" % [a.sight_radius(), b.sight_radius()])
	# Both ships' own hexes are visible, and each disc is the full size its
	# radius implies (every hex of the galaxy holds a system).
	_check(applier.fog_at_axial(a_axial) == applier.Fog.VISIBLE, "ship A's own hex should be visible")
	_check(applier.fog_at_axial(b_axial) == applier.Fog.VISIBLE, "ship B's own hex should be visible")
	_check(applier.fog_at_axial(a_axial + Vector2i(2, 0)) == applier.Fog.VISIBLE, "a hex 2 steps from A should be in its radius-3 disc")
	_check(applier.fog_at_axial(b_axial + Vector2i(1, 0)) == applier.Fog.VISIBLE, "a hex 1 step from B should be in its radius-1 disc")
	# B's disc stops at its neighbours: a hex 2 steps from B is outside it,
	# and far outside A's disc too.
	_check(applier.fog_at_axial(b_axial + Vector2i(2, 0)) == applier.Fog.UNSEEN, "a hex 2 steps from B should be outside its radius-1 disc")
	var visible := 0
	for axial in applier.galaxy_data["systems"]:
		if applier.fog_at_axial(axial) == applier.Fog.VISIBLE:
			visible += 1
	_check(visible == 44, "the union disc should hold 37 + 7 = 44 hexes, got %d" % visible)
	applier.free()


## Moving one ship updates its own disc only: the other ship's disc stays
## exactly where it was, and the mover's old far hexes drop to remembered
## (seen) instead of visible.
func _test_sight_move_updates_own_disc() -> void:
	var applier := _make_applier()
	var a := Ship.new(0, "A", HexCoords.axial_to_tile(Vector2i(0, 0)), 200, &"cruiser", 0, {&"sensor": 1})
	var b := Ship.new(1, "B", HexCoords.axial_to_tile(Vector2i(6, 0)), 200, &"scout", 0, {})
	var b_axial := HexCoords.tile_to_axial(b.hex)
	applier.update_fleet_sight([
		{"galaxy_id": 0, "tile": a.hex, "radius": a.sight_radius()},
		{"galaxy_id": 0, "tile": b.hex, "radius": b.sight_radius()},
	])
	# A moves two hexes east: its new disc is centred there, its old far edge
	# (3 steps west of the start) is now remembered, B's disc is untouched.
	var new_axial := Vector2i(2, 0)
	applier.update_fleet_sight([
		{"galaxy_id": 0, "tile": HexCoords.axial_to_tile(new_axial), "radius": a.sight_radius()},
		{"galaxy_id": 0, "tile": b.hex, "radius": b.sight_radius()},
	])
	_check(applier.fog_at_axial(new_axial) == applier.Fog.VISIBLE, "A's new hex should be visible")
	_check(applier.fog_at_axial(Vector2i(-3, 0)) == applier.Fog.SEEN, "A's old far hex should be remembered, not visible")
	_check(applier.fog_at_axial(b_axial) == applier.Fog.VISIBLE, "B's own hex should still be visible")
	_check(applier.fog_at_axial(b_axial + Vector2i(1, 0)) == applier.Fog.VISIBLE, "B's disc should be unchanged by A's move")
	_check(applier.fog_at_axial(Vector2i(8, 0)) == applier.Fog.UNSEEN, "a hex beyond both discs should stay unseen")
	applier.free()


## A ship with no sensors sees a radius-1 disc: its own hex and its six
## neighbours. Ship 2 of the shipped roster fits no sensors, so inside
## galaxy 0's fleet sight its disc is that radius-1 ring — all seven hexes
## visible — while a hex two steps out of it (outside ship 1's radius-3 disc
## too) stays unseen.
func _test_sight_sensorless_radius_one() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var s: Ship = world.ships[1]
	_check(s.stat("SENSOR") == 0, "fixture: ship 2 should fit no sensors, got %s" % [s.components])
	_check(s.sight_radius() == 1, "ship 2's sight radius should be 1, got %d" % s.sight_radius())
	var own := HexCoords.tile_to_axial(s.hex)
	var visible := []
	for axial in gm.galaxies[0]["systems"]:
		if HexCoords.distance(own, axial) <= 1 and gm.fog_at_axial(axial, 0) == gm.Fog.VISIBLE:
			visible.append(axial)
	_check(visible.size() == 7 and visible.has(own),
			"ship 2 should see exactly its radius-1 disc (7 hexes incl. %s), got %s" % [own, visible])
	_check(gm.fog_at_axial(own + Vector2i(2, 0), 0) == gm.Fog.UNSEEN, "a hex 2 steps from ship 2 should be unseen")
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
	var map: HexMap = world.get_node("hex_map")
	await _press_move("move_north", world)
	await _press_move("move_north", world)
	var bad := []
	for i in map._tiles.size():
		var tile := map._tiles[i]
		if map._fog[i] != gm.fog_at(tile):
			bad.append([tile, map._fog[i], gm.fog_at(tile)])
	_check(bad.is_empty(), "map disagrees for %d cells, first %s" % [bad.size(), bad.slice(0, 3)])
	world.queue_free()
	await process_frame


func _test_move_one_galaxy_leaves_the_other() -> void:
	# Moving ship 1 (galaxy 0) twice changes galaxy 0's fog and leaves
	# galaxy 1's fog, explored and visited flags untouched.
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var before := {}
	for axial in gm.galaxies[1]["systems"]:
		var sys = gm.galaxies[1]["systems"][axial]
		before[axial] = [gm.fog_at_axial(axial, 1), sys.explored, sys.visited]
	await _press_move("move_north", world)
	await _press_move("move_north", world)
	var bad := []
	for axial in gm.galaxies[1]["systems"]:
		var sys = gm.galaxies[1]["systems"][axial]
		if [gm.fog_at_axial(axial, 1), sys.explored, sys.visited] != before[axial]:
			bad.append(axial)
	_check(bad.is_empty(), "galaxy 1 changed after a galaxy-0 move for %d hexes, first %s" % [bad.size(), bad.slice(0, 3)])
	# And galaxy 0's sight did follow ship 1: three hexes north of the new
	# position are visible.
	var ahead := HexCoords.axial_to_tile(HexCoords.tile_to_axial(world.current_hex) + Vector2i(0, 3))
	_check(gm.fog_at(ahead) == gm.Fog.VISIBLE, "galaxy 0 sight did not follow ship 1 to %s" % [world.current_hex])
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- fleet
# Both ships start in galaxy 0, two hexes apart: orders, fuel and sight are
# per ship, and the player selects which ship to order in the fleet menu.
# The worlds here build from the two-ship test roster (tests/fixtures/fleet.json
# — TEST_FLEET_PATH; the shipped data/fleet.json starts Ship 1 only).
# Seed 42 fixtures: ship 1 at tile (10, 5) (axial (10, 0)), ship 2 at tile
# (12, 6) (axial (12, 0)).

## A passable, unoccupied hex exactly `dist` steps from the ship in the
## ship's own galaxy, with a shortest route of exactly that length. The first
## hit in the fixed neighbor order is stable across runs because seed 42 is
## fixed.
func _find_target(world: Node, ship_idx: int, dist: int) -> Vector2i:
	var gm = world.get_node("GalaxyManager")
	var ship: Ship = world.ships[ship_idx]
	var base := HexCoords.tile_to_axial(ship.hex)
	for a in HexCoords.cells_around(base, dist):
		if HexCoords.distance(base, a) != dist:
			continue
		if not gm.is_passable_axial(a, ship.galaxy_id):
			continue
		if world._ship_occupying(a, ship.galaxy_id) != null:
			continue
		var path = Pathfinder.find_path(base, a, func(x: Vector2i) -> bool: return world._passable_for_ship(ship, x))
		if path != null and path.size() - 1 == dist:
			return HexCoords.axial_to_tile(a)
	return Vector2i.MIN  # no such hex; the caller checks


## The axial position of an asteroid field in the given systems dictionary:
## the first in cells_in_radius order, so it is stable for a fixed seed.
## Tests that need "an asteroid field" look one up this way instead of
## pinning a tile, so a regenerated galaxy cannot silently break the fixture.
func _find_asteroid_axial(systems: Dictionary) -> Vector2i:
	for pos in HexCoords.cells_in_radius(GalaxyGenerator.HEX_RADIUS):
		if systems[pos].type == GalaxyGenerator.SystemType.ASTEROID_FIELD:
			return pos
	return Vector2i.MIN  # no asteroid field; the caller checks


func _test_fleet_roster_starts() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	var map: HexMap = world.get_node("hex_map")
	_check(world.ships.size() == 2, "fleet has %d ships, expected 2" % world.ships.size())
	_check(world.ships[0].hex == Vector2i(10, 5), "ship 1 at %s, expected (10, 5)" % [world.ships[0].hex])
	_check(world.ships[1].hex == Vector2i(12, 6), "ship 2 at %s, expected (12, 6)" % [world.ships[1].hex])
	_check(world.ships[0].galaxy_id == 0, "ship 1 in galaxy %d, expected 0" % world.ships[0].galaxy_id)
	_check(world.ships[1].galaxy_id == 0, "ship 2 in galaxy %d, expected 0" % world.ships[1].galaxy_id)
	var gap: int = HexCoords.distance(HexCoords.tile_to_axial(world.ships[0].hex), HexCoords.tile_to_axial(world.ships[1].hex))
	_check(gap == 2, "ship 2 starts %d hexes from ship 1, expected 2" % gap)
	_check(world.ships[0].hex != world.ships[1].hex, "both ships start on the same hex")
	_check(world.ship_nodes.size() == 2, "fleet has %d scene nodes, expected 2" % world.ship_nodes.size())
	for i in world.ships.size():
		var axial := HexCoords.tile_to_axial(world.ships[i].hex)
		_check(gm.is_passable_axial(axial, world.ships[i].galaxy_id), "ship %d starts on impassable %s in galaxy %d" % [i, axial, world.ships[i].galaxy_id])
		_check(gm.get_system_at(world.ships[i].hex, world.ships[i].galaxy_id).visited, "ship %d start %s not visited in galaxy %d" % [i, world.ships[i].hex, world.ships[i].galaxy_id])
		var expect: Vector2 = map.center_of(world.ships[i].hex)
		_check(world.ship_nodes[i].global_position.distance_to(expect) < 0.01, "ship %d node at %s, expected %s" % [i, world.ship_nodes[i].global_position, expect])
	_check(world.selected_ship == world.ships[0], "ship 1 not selected by default")
	_check(world.focus_ship == world.ships[0], "ship 1 not focused by default")
	world.queue_free()
	await process_frame


## The shipped data/fleet.json: a new game starts with Ship 1 only — Ship 2
## was removed from the new-game roster (the fleet tests above keep the old
## two-ship fleet via the TEST_FLEET_PATH fixture).
func _test_new_game_starts_with_ship_one_only() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = "res://data/fleet.json"  # the shipped roster, explicitly
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	if not _check(world.ships.size() == 1, "new game has %d ships, expected 1 (Ship 1 only)" % world.ships.size()):
		world.queue_free()
		await process_frame
		return
	var ship: Ship = world.ships[0]
	_check(ship.name == "Ship 1", "the only ship is '%s', expected 'Ship 1'" % ship.name)
	_check(ship.hex == Vector2i(10, 5), "Ship 1 at %s, expected (10, 5)" % [ship.hex])
	_check(ship.galaxy_id == 0, "Ship 1 in galaxy %d, expected 0" % ship.galaxy_id)
	_check(ship.components == {&"sensor": 1, &"cruiser_engine": 1, &"capital_ship_fuel_tank": 1, &"harvester": 1, &"science_lab": 1},
			"Ship 1 loadout should be {sensor: 1, cruiser_engine: 1, capital_ship_fuel_tank: 1, harvester: 1, science_lab: 1}, got %s" % [ship.components])
	_check(ship.fuel == 200, "Ship 1 should start full at 200, got %d" % ship.fuel)
	_check(world.ship_nodes.size() == 1, "fleet has %d scene nodes, expected 1" % world.ship_nodes.size())
	_check(world.selected_ship == ship and world.focus_ship == ship, "Ship 1 not selected and focused by default")
	_check(gm.get_system_at(ship.hex, 0).visited, "Ship 1's start hex not visited")
	world.queue_free()
	await process_frame


func _test_fleet_menu() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var menu: Control = world.get_node("hud_CanvasLayer/FleetMenu")
	_check(not menu.visible, "fleet menu visible before it is opened")
	world._on_fleet_pressed()
	_check(menu.visible, "fleet menu did not open")
	var rows: VBoxContainer = menu.get_node("Panel/Margin/VBox/Rows")
	_check(rows.get_child_count() == 2, "menu lists %d rows, expected 2" % rows.get_child_count())
	var row0: HBoxContainer = rows.get_child(0)
	_check((row0.get_child(0) as Label).text == "Ship 1  Galaxy 1 (10, 5)  IDLE",
		"first row: '%s'" % (row0.get_child(0) as Label).text)
	var row1: HBoxContainer = rows.get_child(1)
	_check((row1.get_child(0) as Label).text == "Ship 2  Galaxy 1 (12, 6)  IDLE",
		"second row: '%s'" % (row1.get_child(0) as Label).text)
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


func _test_fleet_orders_and_display_follow_selection() -> void:
	# Orders are per ship: the order API (standing_order) and both displays
	# (the map's yellow destination highlight and the ship info panel's order
	# line) follow the selected ship.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	await process_frame
	var map: HexMap = world.get_node("hex_map")
	var order_label: Label = world.get_node("hud_CanvasLayer/ShipInfoPanel/Margin/VBox/Order")

	# Ship 1 (selected by default) gets an order.
	world.select_ship(world.ships[0])
	var t1 := Vector2i(10, -5)
	world._on_move_here_pressed(t1)
	_check(world.standing_order == t1, "ship 1's order not set to %s" % [t1])
	_check(map._order_target == t1, "ship 1's order not highlighted")
	await process_frame
	_check(order_label.text.contains("(%d, %d)" % [t1.x, t1.y]), "panel '%s' does not show ship 1's target" % order_label.text)

	# Switching ships re-targets the order API at the other ship: ship 2 is idle.
	world.select_ship(world.ships[1])
	_check(world.standing_order == null, "proxy still shows ship 1's order after selecting ship 2")
	_check(map._order_target == Vector2i(-1, -1), "highlight not cleared for ship 2 (no order)")
	await process_frame
	_check(order_label.text == "IDLE", "panel still shows ship 1's order: '%s'" % order_label.text)

	# Ship 2 gets its own order.
	var t2 := _find_target(world, 1, 2)
	_check(t2 != Vector2i.MIN, "fixture: no valid target for ship 2 in galaxy 0 (seed 42)")
	world._on_move_here_pressed(t2)
	_check(world.standing_order == t2, "ship 2's order not set to %s" % [t2])
	_check(map._order_target == t2, "ship 2's order not highlighted")
	await process_frame
	_check(order_label.text.contains("(%d, %d)" % [t2.x, t2.y]), "panel '%s' does not show ship 2's target" % order_label.text)

	# Back to ship 1: its order survived the switch.
	world.select_ship(world.ships[0])
	_check(world.standing_order == t1, "ship 1's order lost after switching ships")
	_check(world.ships[1].standing_order == t2, "ship 2's order changed by selecting ship 1")
	await process_frame
	_check(order_label.text.contains("(%d, %d)" % [t1.x, t1.y]), "panel '%s' does not show ship 1's target after switching back" % order_label.text)
	world.queue_free()
	await process_frame


func _test_fleet_fuel_gauge() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	await process_frame
	var bar: ProgressBar = world.get_node("hud_CanvasLayer/ShipInfoPanel/Margin/VBox/FuelBar")
	var fuel_text: Label = world.get_node("hud_CanvasLayer/ShipInfoPanel/Margin/VBox/FuelBar/FuelText")
	var coords_label: Label = world.get_node("hud_CanvasLayer/ShipInfoPanel/Margin/VBox/Coords")
	# Ship 1 is selected by default, so the gauge shows from the start.
	_check(bar.visible, "fuel gauge not showing for the default selection")
	# The bar is a little taller than the numbers drawn over it: ~23 px of
	# digit height at the 32 px font, and a 28 px minimum height.
	_check(bar.get_combined_minimum_size().y == 28.0, "fuel bar minimum height is %s, expected 28 (taller than the digits)" % bar.get_combined_minimum_size().y)
	_check(int(bar.value) == world.ships[0].fuel, "gauge %s != ship 1 fuel %d" % [bar.value, world.ships[0].fuel])
	_check(fuel_text.text == "200 / 200", "gauge text '%s', expected '200 / 200'" % fuel_text.text)
	_check(bar.max_value == 200.0, "gauge max %s != ship 1 capacity 200" % bar.max_value)
	_check(coords_label.text == "Galaxy 1  (10, 5)", "coords line '%s'" % coords_label.text)
	world.select_ship(world.ships[1])
	await process_frame
	_check(int(bar.value) == world.ships[1].fuel, "gauge %s != ship 2 fuel %d" % [bar.value, world.ships[1].fuel])
	_check(fuel_text.text == "30 / 30", "gauge text '%s', expected '30 / 30'" % fuel_text.text)
	_check(bar.max_value == 30.0, "gauge max %s != ship 2 capacity 30" % bar.max_value)
	_check(coords_label.text == "Galaxy 1  (12, 6)", "coords line '%s'" % coords_label.text)
	# Deselecting keeps the focus (and the gauge) on the last selected ship.
	world.select_ship(null)
	await process_frame
	_check(bar.visible, "fuel gauge should stay visible for the last selected ship")
	_check(int(bar.value) == world.ships[1].fuel, "gauge %s != ship 2 fuel %d after deselect" % [bar.value, world.ships[1].fuel])
	_check(fuel_text.text == "30 / 30", "gauge text '%s' after deselect, expected '30 / 30'" % fuel_text.text)
	world.queue_free()
	await process_frame


func _test_fleet_order_to_occupied_hex_rejected() -> void:
	# A ship blocks a hex only for ships in the same galaxy — and both ships
	# start in galaxy 0, so ship 1's order to ship 2's hex is rejected from the
	# start, exactly as with the single galaxy.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[0])
	var start: Vector2i = world.ships[0].hex
	var fuel_before: int = world.ships[0].fuel
	_check(world.ships[0].galaxy_id == world.ships[1].galaxy_id, "fixture: both ships should start in the same galaxy")
	world._on_move_here_pressed(world.ships[1].hex)
	_check(world.standing_order == null, "order to ship 2's hex was accepted while both ships share a galaxy")
	world._on_end_turn_pressed()
	await process_frame
	_check(world.ships[0].hex == start, "ship 1 moved to %s without a valid order" % [world.ships[0].hex])
	_check(world.ships[0].fuel == fuel_before, "fuel changed without a move")
	world.queue_free()
	await process_frame


func _test_fleet_passability() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var a1 := HexCoords.tile_to_axial(world.ships[0].hex)
	var a2 := HexCoords.tile_to_axial(world.ships[1].hex)
	_check(world._passable_for_ship(world.ships[0], a1), "ship 1's own hex must stay passable to ship 1")
	_check(world._passable_for_ship(world.ships[1], a2), "ship 2's own hex must stay passable to ship 2")
	# The ships start in the same galaxy: each blocks the other's hex.
	_check(world.ships[0].galaxy_id == world.ships[1].galaxy_id, "fixture: the ships should start in the same galaxy")
	_check(not world._passable_for_ship(world.ships[0], a2), "ship 2's hex must block ship 1 in the same galaxy")
	_check(not world._passable_for_ship(world.ships[1], a1), "ship 1's hex must block ship 2 in the same galaxy")
	# In another galaxy a ship does not block: ship 2 moves to galaxy 1 (its
	# old split start) and both hexes open up again.
	world.ships[1].galaxy_id = 1
	_check(world._passable_for_ship(world.ships[0], a2), "ship 2's hex must not block ship 1 in another galaxy")
	_check(world._passable_for_ship(world.ships[1], a1), "ship 1's hex must not block ship 2 in another galaxy")
	# Asteroid fields stay impassable for everyone (an asteroid field of galaxy
	# 0, looked up rather than pinned; both ships are back in galaxy 0 for it).
	world.ships[1].galaxy_id = 0
	var asteroid := _find_asteroid_axial(world.get_node("GalaxyManager").galaxy_data["systems"])
	_check(asteroid != Vector2i.MIN, "fixture: galaxy 0 has no asteroid field")
	_check(not world._passable_for_ship(world.ships[0], asteroid), "asteroid field passable to ship 1")
	_check(not world._passable_for_ship(world.ships[1], asteroid), "asteroid field passable to ship 2")
	world.queue_free()
	await process_frame


func _test_fleet_ship2_trip() -> void:
	# Per-ship order execution: ship 2 (scout engines, speed 3) covers a
	# two-hex order in a single turn while ship 1, with no order, stays put
	# and spends no fuel.
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	world.select_ship(world.ships[1])
	var target := _find_target(world, 1, 2)
	_check(target != Vector2i.MIN, "fixture: no valid target for ship 2 in galaxy 0 (seed 42)")
	var fuel_before: int = world.ships[1].fuel
	world._on_move_here_pressed(target)
	_check(world.ships[1].standing_order == target, "order not set to %s" % [target])
	var turns := 0
	while world.ships[1].standing_order != null and turns < 10:
		world._on_end_turn_pressed()
		await process_frame
		turns += 1
	_check(turns == 1, "ship 2's trip took %d turns, expected 1" % turns)
	_check(world.ships[1].hex == target, "ship 2 at %s, expected %s" % [world.ships[1].hex, target])
	_check(world.ships[1].fuel == fuel_before - 2, "ship 2 fuel is %d, expected the 2-tile cost of 2" % world.ships[1].fuel)
	_check(world.ships[0].hex == Vector2i(10, 5), "ship 1 moved to %s without an order" % [world.ships[0].hex])
	_check(world.ships[0].fuel == 200, "ship 1 fuel is %d, expected the full 200" % world.ships[0].fuel)
	world.queue_free()
	await process_frame


func _test_fleet_click_keeps_selection() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	var gm = world.get_node("GalaxyManager")
	world.select_ship(world.ships[1])
	_check(gm.get_system_at(world.ships[1].hex) != null, "fixture: no system on ship 2's hex")
	world._on_tile_clicked(world.ships[1].hex)
	# Clicking a system only inspects it: the selection is unchanged, so its
	# orders can still be issued via the tile context menu.
	_check(world.selected_ship == world.ships[1], "clicking a system should keep the ship selected")
	var info_panel = world.get_node("hud_CanvasLayer/SystemInfoPanel")
	_check(info_panel.visible, "info panel should show the clicked system")
	_check(info_panel.system == gm.get_system_at(world.ships[1].hex), "info panel should show the clicked system's data")
	# Camera focus stays on the selected ship.
	_check(world.focus_ship == world.ships[1], "camera focus should stay on ship 2 after clicking a system")
	_check(world.get_focus_ship_node() == world.ship_nodes[1], "camera focus node should stay on ship 2")
	world.queue_free()
	await process_frame


func _test_next_ship_button() -> void:
	var world: Node = load("res://src/world.tscn").instantiate()
	world.fleet_data_path = TEST_FLEET_PATH
	root.add_child(world)
	await process_frame
	await process_frame
	var button: Button = world.get_node("hud_CanvasLayer/NextShipButton")
	# Orders are per ship: ship 1 (selected by default) gets an order...
	var t1 := Vector2i(10, -5)
	world._on_move_here_pressed(t1)
	_check(world.standing_order == t1, "fixture: ship 1's order not set")
	# ...and the button selects the next ship in the roster, moving the
	# focus (camera, ship info panel) with it.
	button.pressed.emit()
	_check(world.selected_ship == world.ships[1], "Next Ship selected '%s', expected ship 2" % [world.selected_ship])
	_check(world.focus_ship == world.ships[1], "Next Ship did not move the focus to ship 2")
	_check(world.get_focus_ship_node() == world.ship_nodes[1], "camera focus node did not move to ship 2")
	# Orders follow the ship: ship 2 is idle and ship 1 kept its order.
	_check(world.standing_order == null, "ship 2 shows ship 1's order after switching")
	world.select_ship(world.ships[0])
	_check(world.standing_order == t1, "ship 1's order was lost by switching ships")
	# A tap on the button while the context menu is open still cycles the
	# selection: the menu's full-screen backdrop must not swallow it.
	world._on_tile_clicked(world.ships[0].hex, Vector2(300.0, 300.0))
	var ctx_menu: Control = world.get_node("hud_CanvasLayer/ContextMenu")
	_check(ctx_menu.visible, "fixture: the context menu did not open")
	world._on_context_menu_background_clicked(button.get_global_rect().get_center())
	_check(world.selected_ship == world.ships[1], "a backdrop tap over Next Ship did not cycle the selection")
	# After the last ship the button wraps around to the first.
	button.pressed.emit()
	_check(world.selected_ship == world.ships[0], "Next Ship did not wrap around to ship 1, selected '%s'" % [world.selected_ship])
	world.queue_free()
	await process_frame


func _test_end_turn_button_idle_cycle() -> void:
	# The End Turn button (bottom right) doubles as the idle-ship cycler: while
	# an idle ship (no standing order) other than the selected one remains
	# unselected it reads "Next Idle Ship" and each press selects the next idle
	# ship in roster order (the first press: the first idle ship that is not
	# already selected — the cycle skips the selected ship); once every idle
	# ship has been selected one time it reads "End Turn", and the press then
	# ends the turn and resets the cycle.
	var world: Node = await _make_world()
	var button: Button = world.get_node("hud_CanvasLayer/EndTurnButton")
	var gm = world.get_node("GalaxyManager")
	# Fresh fleet, both ships idle (ship 1 selected by default): ship 2 is
	# idle and unselected, so the button already reads "Next Idle Ship".
	_check(button.text == "Next Idle Ship", "fresh idle fleet label is '%s', expected 'Next Idle Ship'" % button.text)
	# "Next Idle Ship" keeps the scene's amber background.
	_check(button.get_theme_stylebox("normal").bg_color == END_TURN_AMBER,
			"fresh idle fleet background is %s, expected the scene amber" % [button.get_theme_stylebox("normal").bg_color])
	# First press: the cycle skips the selected ship 1 and selects ship 2 (in
	# the same galaxy — the map stays put). Ship 1 is idle but the cycle does
	# not wrap, so nothing is left to offer and the button reads "End Turn"
	# straight away.
	button.pressed.emit()
	_check(world.selected_ship == world.ships[1], "first press selected '%s', expected ship 2 (the cycle skips the selected ship)" % [world.selected_ship])
	_check(gm.active_galaxy_id == world.ships[1].galaxy_id, "selecting ship 2 did not switch the active galaxy")
	_check(button.text == "End Turn", "label after the first press is '%s', expected 'End Turn' (ship 1 is skipped, ship 2 cycled)" % button.text)
	# "End Turn" turns the background green.
	_check(button.get_theme_stylebox("normal").bg_color == World.END_TURN_GREEN,
			"End Turn background is %s, expected green" % [button.get_theme_stylebox("normal").bg_color])
	# The "End Turn" press ends the turn and resets the cycle; no orders were
	# issued, so both ships are idle again. Ship 2 is still selected and ship
	# 1 is the unselected idle ship, so the button reads "Next Idle Ship".
	button.pressed.emit()
	await process_frame
	_check(world.turn_manager.phase == TurnManager.TurnPhase.INPUT, "turn did not resolve back to the input phase")
	_check(world._idle_cycle_last == null, "cycle was not reset after ending the turn")
	_check(button.text == "Next Idle Ship", "label after the reset with idle ships is '%s', expected 'Next Idle Ship'" % button.text)
	_check(button.get_theme_stylebox("normal").bg_color == END_TURN_AMBER,
			"background after the reset is %s, expected the scene amber" % [button.get_theme_stylebox("normal").bg_color])
	# Ordering a ship drops it from the cycle: ship 1 (selected) gets an order
	# to a distant hex; the remaining idle ship (ship 2) is still offered, and
	# after it the button reads "End Turn".
	world.select_ship(world.ships[0])
	var target := Vector2i(10, -5)
	world._on_move_here_pressed(target)
	_check(world.ships[0].standing_order == target, "fixture: ship 1's order not set to %s" % [target])
	_check(button.text == "Next Idle Ship", "label with ship 2 idle is '%s', expected 'Next Idle Ship'" % button.text)
	button.pressed.emit()
	_check(world.selected_ship == world.ships[1], "press selected '%s', expected idle ship 2" % [world.selected_ship])
	_check(button.text == "End Turn", "label with no idle ship left to offer is '%s', expected 'End Turn'" % button.text)
	# With no ships idle at all the button reads "End Turn" straight away: give
	# ship 2 an order too (it is selected, so its galaxy is the active one).
	var target2 := _find_target(world, 1, 2)
	_check(target2 != Vector2i.MIN, "fixture: no valid target for ship 2 in galaxy 0 (seed 42)")
	world._on_move_here_pressed(target2)
	_check(world.ships[1].standing_order == target2, "fixture: ship 2's order not set to %s" % [target2])
	_check(button.text == "End Turn", "label with no idle ships is '%s', expected 'End Turn'" % button.text)
	_check(button.get_theme_stylebox("normal").bg_color == World.END_TURN_GREEN,
			"background with no idle ships is %s, expected green" % [button.get_theme_stylebox("normal").bg_color])
	# A queued warp counts as an order: the cycle skips warping ships. Give
	# ship 2 its order back and mark it warping instead — the only unselected
	# ship left is warping, so the button reads "End Turn" and the press ends
	# the turn (resolving the warp) instead of selecting it.
	world._clear_standing_order(world.ships[1])
	world.ships[1].warping = true
	world._update_end_turn_button()
	_check(button.text == "End Turn", "label with only a warping ship idle is '%s', expected 'End Turn'" % button.text)
	world.select_ship(world.ships[0])
	button.pressed.emit()
	await process_frame
	_check(world.selected_ship == world.ships[0], "press selected the warping ship '%s', expected ship 1" % [world.selected_ship])
	_check(not world.ships[1].warping, "the warping ship's warp was not resolved by the End Turn")
	# Ship 2 warped from the active galaxy, so its swap is staged behind the
	# animation: let it run out before the world goes away.
	var warped_landed: bool = await _wait_until(func(): return world._warp_anims.is_empty())
	_check(warped_landed, "ship 2's warp animation should finish within 10s")
	world.queue_free()
	await process_frame


func _test_cancel_orders_cancels_warp() -> void:
	# A queued warp is an order: Cancel Orders cancels it too, so the focus
	# ship is idle again and the following End Turn leaves it in place.
	var world: Node = await _make_world()
	world.select_ship(world.ships[0])
	var ship: Ship = world.ships[0]
	var galaxy_before: int = ship.galaxy_id
	var hex_before: Vector2i = ship.hex
	ship.warping = true
	world.cancel_focus_ship_order()
	_check(not ship.warping, "Cancel Orders did not cancel the queued warp")
	world._on_end_turn_pressed()
	await process_frame
	_check(ship.galaxy_id == galaxy_before and ship.hex == hex_before,
			"the cancelled ship moved anyway: galaxy %d hex %s" % [ship.galaxy_id, ship.hex])
	world.queue_free()
	await process_frame


func _test_wait_button() -> void:
	# The ship info panel's WAIT button orders the focus ship to hold position.
	# WAIT is an order, not idle: it clears any standing order, the End Turn
	# idle cycle skips the ship, a new travel order replaces it, a queued warp
	# replaces it too, and Cancel Orders clears it back to idle.
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var panel: Control = world.get_node("hud_CanvasLayer/ShipInfoPanel")
	var wait_button: Button = panel.get_node("Margin/VBox/WaitButton")
	var cancel_button: Button = panel.get_node("Margin/VBox/CancelOrders")
	var order_label: Label = panel.get_node("Margin/VBox/Order")
	var end_turn_button: Button = world.get_node("hud_CanvasLayer/EndTurnButton")
	# Ship 1 (the default selection): the button shows, enabled, ship idle.
	await process_frame
	_check(wait_button.text == "WAIT", "the button reads '%s', expected 'WAIT'" % wait_button.text)
	_check(not wait_button.disabled, "the Wait button should start enabled")
	_check(order_label.text == "IDLE", "the ship should start idle, order label is '%s'" % order_label.text)

	# Pressing it with a standing order replaces that order with WAIT.
	var t := _find_target(world, 0, 2)
	_check(t != Vector2i.MIN, "fixture: no valid target for ship 1 in galaxy 0 (seed 42)")
	world._on_move_here_pressed(t)
	_check(world.standing_order == t, "fixture: ship 1's order not set")
	wait_button.pressed.emit()
	_check(world.ships[0].waiting, "the WAIT order was not set")
	_check(world.standing_order == null, "WAIT should clear the standing order, got %s" % [world.standing_order])

	# The panel tracks the state: disabled button, WAIT order line.
	await process_frame
	_check(wait_button.disabled, "the Wait button should be disabled while the ship waits")
	_check(order_label.text == "WAIT", "order label '%s' should read WAIT" % order_label.text)

	# A waiting ship is not idle: with ship 1 waiting and ship 2 ordered, no
	# idle ship remains, so the cycle has nothing to offer and the End Turn
	# button reads "End Turn".
	world.select_ship(world.ships[1])
	var t2 := _find_target(world, 1, 2)
	_check(t2 != Vector2i.MIN, "fixture: no valid target for ship 2 in galaxy 0 (seed 42)")
	world._on_move_here_pressed(t2)
	_check(world.ships[1].standing_order == t2, "fixture: ship 2's order not set")
	_check(world._next_idle_ship() == null, "the cycle offered %s, expected none (ship 1 waits)" % [world._next_idle_ship()])
	_check(end_turn_button.text == "End Turn", "label with a waiting ship is '%s', expected 'End Turn'" % end_turn_button.text)
	# The turn resolves: the waiting ship holds its hex and keeps the order.
	var hex1: Vector2i = world.ships[0].hex
	world._on_end_turn_pressed()
	await process_frame
	_check(world.ships[0].hex == hex1, "the waiting ship moved: %s, expected %s" % [world.ships[0].hex, hex1])
	_check(world.ships[0].waiting, "the WAIT order did not survive the turn")

	# A new travel order replaces the WAIT.
	world.select_ship(world.ships[0])
	world._on_move_here_pressed(t)
	_check(not world.ships[0].waiting, "a new travel order should replace the WAIT")
	_check(world.standing_order == t, "the replacing order was not set")
	await process_frame
	_check(not wait_button.disabled, "the Wait button should re-enable once the ship is no longer waiting")
	_check(order_label.text == "Travel to (%d, %d)" % [t.x, t.y],
			"order label '%s' should read the travel order" % order_label.text)

	# Cancel Orders clears a WAIT back to idle. The cycle skips the currently
	# selected ship: ship 1 is idle but selected, so the cycle offers the other
	# idle ship instead (ship 2 arrived at its order during the turn and went
	# idle); deselecting ship 1 offers it again.
	wait_button.pressed.emit()
	_check(world.ships[0].waiting, "fixture: the WAIT order was not set again")
	cancel_button.pressed.emit()
	_check(not world.ships[0].waiting, "Cancel Orders did not cancel the WAIT")
	_check(world.standing_order == null, "Cancel Orders left an order standing")
	await process_frame
	_check(order_label.text == "IDLE", "order label '%s' should read IDLE after the cancel" % order_label.text)
	_check(world._next_idle_ship() == world.ships[1], "the cycle should skip the selected idle ship and offer ship 2, got '%s'" % [world._next_idle_ship()])
	world.select_ship(null)
	_check(world._next_idle_ship() == world.ships[0], "the cancelled ship should be idle again once unselected")
	world.select_ship(world.ships[0])

	# The fleet menu shows the WAIT order too.
	wait_button.pressed.emit()
	world._on_fleet_pressed()
	var menu: Control = world.get_node("hud_CanvasLayer/FleetMenu")
	var rows: VBoxContainer = menu.get_node("Panel/Margin/VBox/Rows")
	_check((rows.get_child(0).get_child(0) as Label).text == "Ship 1  Galaxy 1 (10, 5)  WAIT",
			"fleet row: '%s'" % (rows.get_child(0).get_child(0) as Label).text)

	# A queued warp replaces the WAIT: the ship is committed to leaving.
	# Ship 1 no longer starts with a warp drive (it is researched now); fit one.
	world.ships[0].components[&"warp_drive"] = 1
	world.warp_focus_ship()
	_check(world.ships[0].warping and not world.ships[0].waiting,
			"a queued warp should replace the WAIT (warping %s, waiting %s)" % [world.ships[0].warping, world.ships[0].waiting])

	world.queue_free()
	await process_frame


func _test_select_ship_switches_active_galaxy() -> void:
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var changes: Array = []
	gm.active_galaxy_changed.connect(func(id: int): changes.append(id))
	_check(gm.active_galaxy_id == 0, "active galaxy at start is %d, expected 0 (ship 1)" % gm.active_galaxy_id)
	# Both ships start in galaxy 0: selecting ship 2 keeps the map put.
	world.select_ship(world.ships[1])
	_check(gm.active_galaxy_id == 0, "selecting ship 2 (same galaxy) moved the active galaxy to %d" % gm.active_galaxy_id)
	_check(changes.is_empty(), "active_galaxy_changed emitted %s for a same-galaxy selection" % [changes])
	# A ship in another galaxy switches the map: ship 2 moves to galaxy 1
	# (its old split start) and selecting it again follows it there.
	world.ships[1].galaxy_id = 1
	world.ships[1].hex = Vector2i(12, 1)
	world.select_ship(world.ships[1])
	_check(gm.active_galaxy_id == 1, "selecting ship 2 left the active galaxy at %d" % gm.active_galaxy_id)
	_check(changes == [1], "active_galaxy_changed emitted %s, expected [1]" % [changes])
	world.select_ship(world.ships[0])
	_check(gm.active_galaxy_id == 0, "selecting ship 1 left the active galaxy at %d" % gm.active_galaxy_id)
	_check(changes == [1, 0], "active_galaxy_changed emitted %s, expected [1, 0]" % [changes])
	# Re-selecting the same galaxy and deselecting do not emit.
	world.select_ship(world.ships[0])
	world.select_ship(null)
	_check(gm.active_galaxy_id == 0, "active galaxy moved to %d on a no-op selection" % gm.active_galaxy_id)
	_check(changes == [1, 0], "active_galaxy_changed emitted %s for a no-op selection" % [changes])
	world.queue_free()
	await process_frame


func _test_ship_nodes_follow_active_galaxy() -> void:
	# One galaxy on screen at a time: each ship node is drawn only while its
	# ship's galaxy is the active one. Both ships start in galaxy 0, so both
	# nodes show at startup; with ship 2 moved to galaxy 1 (its old split
	# start) only ship 1's node shows, and selecting ship 2 switches the view
	# to it and back.
	var world: Node = await _make_world()
	_check(world.ships.size() >= 2, "the fixture fleet should hold at least two ships, got %d" % world.ships.size())
	_check_ship_node_visibility(world)
	_check(world.ship_nodes[0].visible and world.ship_nodes[1].visible, "at start both ships share galaxy 0, so both nodes should be visible")
	world.ships[1].galaxy_id = 1
	world._update_ship_nodes_visibility()
	_check_ship_node_visibility(world)
	_check(world.ship_nodes[0].visible and not world.ship_nodes[1].visible, "ship 2 in galaxy 1 should be hidden while galaxy 0 is active")
	world.select_ship(world.ships[1])
	_check_ship_node_visibility(world)
	_check(not world.ship_nodes[0].visible and world.ship_nodes[1].visible, "selecting ship 2 should show only its node")
	world.select_ship(world.ships[0])
	_check_ship_node_visibility(world)
	_check(world.ship_nodes[0].visible and not world.ship_nodes[1].visible, "selecting ship 1 should show only its node")
	world.queue_free()
	await process_frame


## Every ship node is drawn only while its ship's galaxy is the active one.
func _check_ship_node_visibility(world: Node) -> void:
	var gm = world.get_node("GalaxyManager")
	for i in world.ships.size():
		var want: bool = world.ships[i].galaxy_id == gm.active_galaxy_id
		_check(world.ship_nodes[i].visible == want,
				"ship %d (galaxy %d, active galaxy %d): node visible %s, expected %s" % [i + 1, world.ships[i].galaxy_id, gm.active_galaxy_id, world.ship_nodes[i].visible, want])


func _test_load_fleet_rejects_bad_galaxy() -> void:
	var world: Node = await _make_world()
	var tmp := "user://fleet_galaxy_fixture.json"
	# A missing galaxy key defaults to 0; an out-of-range or negative id
	# rejects the whole roster (the same error style as the other validation).
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	f.store_string(JSON.stringify({"ships": [
		{"name": "A", "hex": [10, 5]},
		{"name": "B", "hex": [12, 1], "galaxy": 1},
	]}))
	f.close()
	world.fleet_data_path = tmp
	var roster: Array = world._load_fleet()
	_check(roster.size() == 2, "valid fixture loaded %d entries, expected 2" % roster.size())
	_check(roster[0]["galaxy"] == 0 and roster[1]["galaxy"] == 1, "galaxy defaults/reads wrong: %s" % [roster])
	f = FileAccess.open(tmp, FileAccess.WRITE)
	f.store_string(JSON.stringify({"ships": [{"name": "A", "hex": [10, 5], "galaxy": 99}]}))
	f.close()
	roster = world._load_fleet()
	_check(roster.is_empty(), "out-of-range galaxy id accepted: %s" % [roster])
	f = FileAccess.open(tmp, FileAccess.WRITE)
	f.store_string(JSON.stringify({"ships": [{"name": "A", "hex": [10, 5], "galaxy": -1}]}))
	f.close()
	roster = world._load_fleet()
	_check(roster.is_empty(), "negative galaxy id accepted: %s" % [roster])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	world.queue_free()
	await process_frame


func _test_hop_cruises_through_intermediate_hexes() -> void:
	# Regression test for the fixed open bug: ships visibly decelerated
	# through every intermediate hex of a multi-tile hop. The first leg eases
	# in from rest over HOP_DURATION and exits at twice its average speed
	# (the cruise speed), so the middle legs must cover one hex at that
	# cruise speed — which takes half the duration. Equal durations (the bug)
	# run the middle legs at half the cruise speed, so the ship appears to
	# brake at each waypoint.
	var world: Node = await _make_world()
	for i in 20:  # settle the tree so the first tween frame has a normal delta
		await process_frame
	var ship: Ship = world.ships[0]
	var node: Node2D = world._ship_node(ship)
	var map: HexMap = world.get_node("hex_map")
	var start_axial: Vector2i = HexCoords.tile_to_axial(ship.hex)
	# Three collinear steps: the path is one straight line, so a frame's
	# distance from the start is its distance along the path and the leg
	# boundaries are unambiguous.
	var steps: Array = [
		start_axial + Vector2i(1, 0),
		start_axial + Vector2i(2, 0),
		start_axial + Vector2i(3, 0),
	]
	var waypoints: Array = []
	for a in steps:
		waypoints.append(map.center_of(HexCoords.axial_to_tile(a)))
	var start_pos: Vector2 = node.global_position
	var leg_dist: float = start_pos.distance_to(waypoints[0])
	_check(leg_dist > 0.0, "fixture: the first waypoint should differ from the start, got %s" % [waypoints[0]])
	var cruise: float = 2.0 * leg_dist / world.HOP_DURATION
	world._animate_hop(ship, steps)
	# Sample the node's distance from the start each frame until the tween
	# finishes, keeping the first/last sample inside the middle-leg window
	# [1.1, 1.9] * leg_dist — strictly inside leg 2 (the middle leg), so the
	# distance-over-time slope there is the middle leg's speed.
	var dist0 := -1.0
	var dist1 := -1.0
	var t0 := -1.0
	var t1 := -1.0
	for f in 200:
		await process_frame
		var now := float(Time.get_ticks_usec()) / 1e6
		var dist: float = node.global_position.distance_to(start_pos)
		if dist >= leg_dist * 1.1 and dist <= leg_dist * 1.9:
			if dist0 < 0.0:
				dist0 = dist
				t0 = now
			dist1 = dist
			t1 = now
		if not world._hop_tweens.has(node):
			break
	_check(node.global_position.distance_to(waypoints[2]) < 1.0,
			"hop ended at %s, expected the last waypoint %s" % [node.global_position, waypoints[2]])
	var in_window := _check(dist0 >= 0.0, "ship never crossed the middle-leg distance window")
	if in_window:
		# The middle leg is linear, so its speed is constant: ~1.0x cruise
		# with matched leg durations, ~0.5x with the old equal durations.
		var mid_speed: float = (dist1 - dist0) / (t1 - t0)
		_check(mid_speed > cruise * 0.8,
				"middle-leg speed %.1f px/s is below the cruise speed %.1f px/s: the ship brakes through intermediate hexes" % [mid_speed, cruise])
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- components
# Pure tests of the component catalog: a flat type -> {STAT: number} table
# loaded from data/components.json, and of Ship's loadout math (stat(),
# sight_radius()). Stat names are free-form, so nothing here checks them
# against a list.

const Catalog := preload("res://scripts/component_catalog.gd")
const TechTreeScript := preload("res://scripts/tech_tree.gd")


func _write_fixture(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()


func _test_component_catalog() -> void:
	var tmp := "user://components_fixture.json"
	# The shipped catalog: sensor carries SENSOR and MASS; science_lab carries
	# the lab's SCIENCE_PER_TURN.
	var shipped := Catalog.load_catalog("res://data/components.json")
	_check(shipped.has(&"sensor"), "shipped catalog has no sensor: %s" % [shipped])
	_check(shipped.get(&"sensor", {}).get("SENSOR") == 2, "sensor SENSOR should be 2: %s" % [shipped.get(&"sensor", {})])
	_check(shipped.get(&"sensor", {}).get("MASS") == 10, "sensor MASS should be 10: %s" % [shipped.get(&"sensor", {})])
	_check(shipped.has(&"science_lab"), "shipped catalog has no science_lab: %s" % [shipped])
	_check(shipped.get(&"science_lab", {}).get("SCIENCE_PER_TURN") == 5, "science_lab SCIENCE_PER_TURN should be 5: %s" % [shipped.get(&"science_lab", {})])

	# A malformed entry is logged and skipped; the valid ones survive. Stat
	# names are free-form, so "WARP_CORE" is just another number.
	_write_fixture(tmp, {"components": {
		"sensor": {"SENSOR": 2, "MASS": 10},
		"engine": "not an object",
		"life_support": {"O2": true},
		"warp_core": {"POWER": 5.5},
	}})
	var catalog := Catalog.load_catalog(tmp)
	_check(catalog.size() == 2, "expected sensor and warp_core, got %s" % [catalog])
	_check(float(catalog.get(&"sensor", {}).get("SENSOR", -1)) == 2.0, "sensor SENSOR should be 2: %s" % [catalog.get(&"sensor", {})])
	_check(float(catalog.get(&"sensor", {}).get("MASS", -1)) == 10.0, "sensor MASS should be 10: %s" % [catalog.get(&"sensor", {})])
	_check(float(catalog.get(&"warp_core", {}).get("POWER", -1)) == 5.5, "warp_core POWER should be 5.5: %s" % [catalog.get(&"warp_core", {})])
	_check(not catalog.has(&"engine") and not catalog.has(&"life_support"), "malformed entries should be skipped: %s" % [catalog])

	# A missing file, a non-object file and a missing "components" object all
	# give an empty catalog rather than a crash.
	_check(Catalog.load_catalog("user://components_missing.json").is_empty(), "a missing file should load empty")
	_check(Catalog.load_catalog("res://data/fleet.json").is_empty(), "a JSON object without 'components' should load empty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))


func _test_component_catalog_stats_of() -> void:
	Catalog.reset_cache()
	var sensor := Catalog.stats_of(&"sensor")
	_check(sensor.get("SENSOR") == 2 and sensor.get("MASS") == 10, "stats_of(sensor) should be the catalog entry, got %s" % [sensor])
	_check(Catalog.stats_of(&"sensor") == sensor, "stats_of should cache: two calls differ")
	_check(Catalog.stats_of(&"engine").is_empty(), "an unknown type should have no stats")
	_check(Catalog.stats_of(&"nope").get("SENSOR", 0) == 0, "an unknown stat on an unknown type should be 0")
	Catalog.reset_cache()
	_check(Catalog.stats_of(&"sensor") == sensor, "reset_cache should make the next lookup re-read the file")


# ---------------------------------------------------------------- hulls
# The hull catalog (data/hulls.json): a flat type -> definition table
# describing each hull's painted graphics — outline, deck, explicit facets,
# trims, glow cores and glow energy. ShipMesh builds the mesh from a
# definition; a type the catalog does not have draws the built-in fallback
# triangle, and world.gd maps unknown hull types to the cruiser.

## The loader: the shipped catalog carries the cruiser and the scout with
## their transcribed geometry; malformed hulls are logged and skipped; a
## malformed facet, trim or glow core is skipped individually, so the rest
## of its hull still loads. A missing file, a non-object file and a missing
## "hulls" object all give an empty catalog rather than a crash.
func _test_hull_catalog() -> void:
	var shipped := HullCatalog.load_catalog("res://data/hulls.json")
	_check(shipped.has(&"cruiser") and shipped.has(&"scout"),
			"shipped catalog should hold cruiser and scout, got %s" % [shipped])
	var cruiser: Dictionary = shipped.get(&"cruiser", {})
	_check(cruiser.get("outline", []).size() == 9,
			"cruiser outline should have 9 points: %s" % [cruiser.get("outline")])
	_check(float(cruiser.get("deck", {}).get("inner_scale", -1)) == 0.55,
			"cruiser deck inner_scale should be 0.55: %s" % [cruiser.get("deck")])
	_check(str(cruiser.get("deck", {}).get("base_color", "")) == "#212E42",
			"cruiser base color should be #212E42: %s" % [cruiser.get("deck")])
	_check(cruiser.get("facets", []).size() == 7,
			"cruiser should carry 7 explicit facets (wings, bridge, engine, 3 nozzles): %s" % [cruiser.get("facets", []).size()])
	_check(cruiser.get("trims", []).size() == 7,
			"cruiser should carry 7 trims (4 strokes, 3 nozzle cores): %s" % [cruiser.get("trims", []).size()])
	_check(cruiser.get("glow_cores", []).size() == 3,
			"cruiser should carry 3 glow cores: %s" % [cruiser.get("glow_cores", []).size()])
	_check(float(cruiser.get("glow_energy", -1)) == 0.35,
			"cruiser glow_energy should be 0.35: %s" % [cruiser.get("glow_energy")])
	var scout: Dictionary = shipped.get(&"scout", {})
	_check(scout.get("outline", []).size() == 11,
			"scout outline should have 11 points: %s" % [scout.get("outline")])
	_check(scout.get("facets", []).size() == 5,
			"scout should carry 5 explicit facets (fins, bridge, engine, nozzle): %s" % [scout.get("facets", []).size()])
	_check(scout.get("trims", []).size() == 3,
			"scout should carry 3 trims (2 strokes, 1 nozzle core): %s" % [scout.get("trims", []).size()])
	_check(scout.get("glow_cores", []).size() == 1,
			"scout should carry 1 glow core: %s" % [scout.get("glow_cores", []).size()])
	_check(float(scout.get("glow_energy", -1)) == 0.25,
			"scout glow_energy should be 0.25: %s" % [scout.get("glow_energy")])

	# A malformed entry is logged and skipped; the valid ones survive. A hull
	# needs an outline and a deck — without those it could not be painted, so
	# it is dropped whole. Malformed facets/trims/cores are skipped per entry.
	var tmp := "user://hulls_fixture.json"
	_write_fixture(tmp, {"hulls": {
		"good": _fixture_hull(),
		"bad_not_object": "nope",
		"bad_no_outline": {"deck": {"center": [0, 0], "inner_scale": 0.5, "base_color": "#333333", "deck_color": "#444444"}},
		"bad_no_deck": {"outline": [[0, -10], [6, 8], [-6, 8]]},
		"bad_parts": _fixture_hull_with_bad_parts(),
	}})
	var catalog := HullCatalog.load_catalog(tmp)
	_check(catalog.has(&"good"), "the valid hull should survive: %s" % [catalog])
	_check(not catalog.has(&"bad_not_object") and not catalog.has(&"bad_no_outline") and not catalog.has(&"bad_no_deck"),
			"malformed hulls should be skipped: %s" % [catalog])
	var bad_parts: Dictionary = catalog.get(&"bad_parts", {})
	_check(bad_parts.get("facets", []).size() == 1 and bad_parts.get("trims", []).size() == 1
			and bad_parts.get("glow_cores", []).size() == 1,
			"malformed facet/trim/core entries should be skipped individually: %s" % [bad_parts])

	# A missing file, a non-object file and a missing "hulls" object all
	# give an empty catalog rather than a crash.
	_check(HullCatalog.load_catalog("user://hulls_missing.json").is_empty(), "a missing file should load empty")
	_check(HullCatalog.load_catalog("res://data/fleet.json").is_empty(), "a JSON object without 'hulls' should load empty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))


## The cached lookup: definition_of() reads the shipped catalog and caches
## it; has() sees the file's hulls but not the fallback; an unknown type
## draws the built-in fallback triangle instead of nothing; reset_cache()
## makes the next lookup re-read the file.
func _test_hull_catalog_fallback() -> void:
	HullCatalog.reset_cache()
	var cruiser := HullCatalog.definition_of(&"cruiser")
	_check(not cruiser.is_empty() and cruiser.has("outline") and cruiser.has("deck"),
			"definition_of(cruiser) should be the catalog entry: %s" % [cruiser])
	_check(HullCatalog.definition_of(&"cruiser") == cruiser, "definition_of should cache: two calls differ")
	_check(HullCatalog.has(&"cruiser") and HullCatalog.has(&"scout"), "has() should see the shipped hulls")
	_check(not HullCatalog.has(&"no_such_hull"), "has() should not count the built-in fallback")
	# An unknown type draws the built-in fallback triangle, not nothing.
	var fallback := HullCatalog.definition_of(&"no_such_hull")
	_check(fallback.get("outline", []).size() == 3, "the fallback hull should be a triangle: %s" % [fallback.get("outline")])
	_check(fallback.has("deck") and fallback.get("facets", []).is_empty(),
			"the fallback should carry a deck and no facets: %s" % [fallback])
	_check(fallback != cruiser, "the fallback should differ from the cruiser entry")
	HullCatalog.reset_cache()
	_check(HullCatalog.definition_of(&"cruiser") == cruiser, "reset_cache should make the next lookup re-read the file")


## The world wiring: each ship node carries its hull_type as the hull id and
## draws the catalog's definition of it (the fixture fleet's cruiser and
## scout), and an unknown hull type falls back to the cruiser, as the old
## hardcoded scene table did.
func _test_ship_node_hulls() -> void:
	var world: Node = await _make_world()
	_check(world.ships.size() >= 2, "the fixture fleet should hold at least two ships")
	var hull1 := world.ship_nodes[0].get_node("Hull") as ShipMesh
	var hull2 := world.ship_nodes[1].get_node("Hull") as ShipMesh
	_check(hull1.hull_id == &"cruiser" and hull2.hull_id == &"scout",
			"ship hull ids should be cruiser and scout: %s %s" % [hull1.hull_id, hull2.hull_id])
	_check(hull1.hull_outline().size() == 9, "the cruiser node should draw the 9-point outline: %s" % [hull1.hull_outline().size()])
	_check(hull2.hull_outline().size() == 11, "the scout node should draw the 11-point outline: %s" % [hull2.hull_outline().size()])
	_check(absf(hull1.glow_energy() - 0.35) < 1e-6 and absf(hull2.glow_energy() - 0.25) < 1e-6,
			"glow energies should be 0.35 and 0.25: %s %s" % [hull1.glow_energy(), hull2.glow_energy()])
	# The definitions reached the paint pipeline: both hulls painted a texture.
	_check(hull1.texture != null and hull2.texture != null, "both hulls should have painted a texture")
	# An unknown hull type falls back to the cruiser.
	var unknown: Node2D = world._make_ship_node(&"no_such_hull")
	_check((unknown.get_node("Hull") as ShipMesh).hull_id == &"cruiser", "an unknown hull type should fall back to the cruiser")
	unknown.free()
	world.queue_free()
	await process_frame


## A minimal valid hull definition for the loader fixtures.
func _fixture_hull() -> Dictionary:
	return {
		"outline": [[0, -10], [6, 8], [-6, 8]],
		"deck": {"center": [0, 0], "inner_scale": 0.5, "base_color": "#333333", "deck_color": "#444444"},
		"facets": [{"poly": [[0, 0], [1, 0], [0, 1]], "normal": [0, 1], "tilt": 1.0, "color": "#FFFFFF"}],
		"trims": [{"from": [0, 0], "to": [1, 1], "color": "#FCBF49", "radius": 0}],
		"glow_cores": [{"poly": [[0, 0], [1, 0], [0, 1]], "color": "#FF8C26"}],
		"glow_energy": 0.3,
	}


## The same hull with one malformed facet, one malformed trim and one
## malformed glow core mixed in with the valid entries.
func _fixture_hull_with_bad_parts() -> Dictionary:
	var hull := _fixture_hull()
	hull["facets"] = hull["facets"] + ["nope", {"poly": [[0, 0], [1, 1]], "normal": [0, 1], "tilt": 1.0, "color": "#FFFFFF"}]
	hull["trims"] = hull["trims"] + [{"color": "#FCBF49"}]
	hull["glow_cores"] = hull["glow_cores"] + [{"poly": [[0, 0], [1, 1], [0, 1]], "color": "not-a-color"}]
	return hull


# ---------------------------------------------------------------- tech tree
# The tech tree (data/techtree.json): a flat tech id -> {name, cost,
# grants_component} table. The first technology, the warp drive, costs 250
# Science and 100 Radioactives and grants the warp_drive component; researching
# it deducts the cost from the fleet's stores, adds the component to Ship 1 and
# is a one-time unlock that survives the save.

## The loader: the shipped tree carries the warp drive with its cost and grant;
## malformed entries are logged and skipped; a missing file, a non-object file
## and a missing "technologies" object all give an empty tree rather than a
## crash.
func _test_techtree_loader() -> void:
	var tmp := "user://techtree_fixture.json"
	# The shipped tree: the warp drive technology costs 250 science and 100
	# radioactives and grants the warp_drive component.
	var shipped := TechTreeScript.load_techtree("res://data/techtree.json")
	_check(shipped.has(&"warp_drive"), "shipped tree has no warp_drive: %s" % [shipped])
	var warp: Dictionary = shipped.get(&"warp_drive", {})
	_check(str(warp.get("name", "")) == "Warp Drive", "warp_drive name should be 'Warp Drive': '%s'" % [warp.get("name")])
	var cost: Dictionary = warp.get("cost", {})
	_check(int(cost.get("science", -1)) == 250, "warp_drive science cost should be 250: %s" % [cost])
	_check(int(cost.get("radioactives", -1)) == 100, "warp_drive radioactives cost should be 100: %s" % [cost])
	_check(str(warp.get("grants_component", "")) == "warp_drive", "warp_drive should grant the warp_drive component: '%s'" % [warp.get("grants_component")])

	# A malformed entry is logged and skipped; the valid one survives. A tech
	# needs an object cost (all-numeric) and a string grants_component.
	_write_fixture(tmp, {"technologies": {
		"warp_drive": {"name": "Warp Drive", "cost": {"science": 250, "radioactives": 100}, "grants_component": "warp_drive"},
		"bad_not_object": "nope",
		"bad_no_cost": {"name": "No Cost", "grants_component": "sensor"},
		"bad_no_grant": {"name": "No Grant", "cost": {"science": 1}},
		"bad_cost_value": {"name": "Bad Cost", "cost": {"science": "many"}, "grants_component": "sensor"},
	}})
	var tree := TechTreeScript.load_techtree(tmp)
	_check(tree.size() == 1, "expected only warp_drive to survive, got %s" % [tree])
	_check(tree.has(&"warp_drive"), "the valid tech should survive: %s" % [tree])

	# A missing file, a non-object file and a missing "technologies" object all
	# give an empty tree rather than a crash.
	_check(TechTreeScript.load_techtree("user://techtree_missing.json").is_empty(), "a missing file should load empty")
	_check(TechTreeScript.load_techtree("res://data/fleet.json").is_empty(), "a JSON object without 'technologies' should load empty")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))


## The Tech button opens the tech tree: one row for the warp drive with its
## name, cost and the fleet's holdings, and a Research button disabled while the
## fleet cannot pay and enabled once it can. Pressing it researches: the cost is
## deducted from the stores, Ship 1 gains the warp drive, the tech is marked
## researched (one-time — a second research charges nothing and grants nothing)
## and the open panel refreshes to a disabled "Researched" row.
func _test_tech_tree_research() -> void:
	Catalog.reset_cache()
	TechTreeScript.reset_cache()
	var world: Node = await _make_world()
	var tech_button: Button = world.get_node("hud_CanvasLayer/TechButton")
	var panel: Control = world.get_node("hud_CanvasLayer/TechTreePanel")
	var rows: VBoxContainer = panel.get_node("Panel/Margin/VBox/Rows")
	_check(not panel.visible, "the tech tree panel should start hidden")

	# The Tech button opens the tree: the warp drive row, named, with its cost
	# (sorted by resource name) and the fleet's empty holdings, and a disabled
	# Research button (the fleet starts with 0 science and 0 radioactives).
	tech_button.pressed.emit()
	_check(panel.visible, "the Tech button did not open the tech tree")
	_check(rows.get_child_count() == 1, "expected one tech row, got %d" % rows.get_child_count())
	var row: HBoxContainer = rows.get_child(0)
	var info: VBoxContainer = row.get_child(0)
	_check((info.get_child(0) as Label).text == "Warp Drive", "the row should be named Warp Drive: '%s'" % [(info.get_child(0) as Label).text])
	_check((info.get_child(1) as Label).text == "Cost: 100 Radioactives, 250 Science", "the cost line is wrong: '%s'" % [(info.get_child(1) as Label).text])
	_check((info.get_child(2) as Label).text == "Have: 0 Radioactives, 0 Science", "the holdings line is wrong: '%s'" % [(info.get_child(2) as Label).text])
	var research_button: Button = row.get_child(1)
	_check(research_button.text == "Research", "the button should read Research: '%s'" % research_button.text)
	_check(research_button.disabled, "the Research button should start disabled (0 of both resources)")

	# Cover the cost: a refresh enables the button and the holdings line follows.
	world.store_science = 300
	world.store_radioactives = 150
	world._on_tech_pressed()
	_check((rows.get_child(0).get_child(0).get_child(2) as Label).text == "Have: 150 Radioactives, 300 Science", "the holdings line should follow the stores: '%s'" % [(rows.get_child(0).get_child(0).get_child(2) as Label).text])
	research_button = rows.get_child(0).get_child(1)
	_check(not research_button.disabled, "the Research button should enable once the fleet can pay")

	# Pressing it researches: the cost is deducted and Ship 1 gains the warp
	# drive (game state changes synchronously).
	research_button.pressed.emit()
	_check(world.store_science == 50, "science should drop 300 -> 50, got %d" % world.store_science)
	_check(world.store_radioactives == 50, "radioactives should drop 150 -> 50, got %d" % world.store_radioactives)
	_check(world.researched_techs.has(&"warp_drive"), "the warp drive should be marked researched: %s" % [world.researched_techs])
	_check(world.ships[0].has_warp_drive(), "Ship 1 should gain the warp drive component")
	_check(int(world.ships[0].components.get(&"warp_drive", 0)) == 1, "Ship 1 should have exactly one warp drive: %s" % [world.ships[0].components])

	# The open panel refreshes deferred: wait for the row to read Researched.
	var reads_researched: bool = await _wait_until(func() -> bool:
		if rows.get_child_count() == 0:
			return false
		var btn := rows.get_child(0).get_child(1) as Button
		return btn != null and btn.text == "Researched")
	_check(reads_researched, "the panel should refresh to a Researched row")
	_check((rows.get_child(0).get_child(1) as Button).disabled, "the Researched button should be disabled")

	# One-time: researching again charges nothing and grants nothing.
	world.research_tech(&"warp_drive")
	_check(world.store_science == 50, "a second research should not charge science: %d" % world.store_science)
	_check(world.store_radioactives == 50, "a second research should not charge radioactives: %d" % world.store_radioactives)
	_check(int(world.ships[0].components.get(&"warp_drive", 0)) == 1, "a second research should not add a second warp drive")

	# The × button and Esc close it.
	(panel.get_node("Panel/Margin/VBox/Header/CloseButton") as Button).pressed.emit()
	_check(not panel.visible, "the × button did not close the tech tree")
	world.queue_free()
	await process_frame


## A researched technology is part of the save: the researched list and the
## granted component survive the round trip, and the spent resources stay spent.
func _test_research_save_round_trip() -> void:
	var savegame: Variant = _savegame()
	Catalog.reset_cache()
	TechTreeScript.reset_cache()
	var world: Node = await _make_world()
	world.store_science = 250
	world.store_radioactives = 100
	_check(world.research_tech(&"warp_drive"), "researching with the cost covered should succeed")
	_check(world.ships[0].has_warp_drive(), "Ship 1 should have the warp drive after research")
	_check(world.store_science == 0 and world.store_radioactives == 0, "the cost should be fully spent: %d/%d" % [world.store_science, world.store_radioactives])
	world.save_game()
	_check(savegame.save_exists(), "the save was not written")
	world.queue_free()
	await process_frame
	_check(savegame.continue_game(), "the save could not be read back")
	var world2: Node = await _make_world()
	_check(world2.researched_techs.has(&"warp_drive"), "the researched tech did not survive the round trip: %s" % [world2.researched_techs])
	_check(world2.ships[0].has_warp_drive(), "Ship 1 lost the researched warp drive")
	_check(world2.store_science == 0 and world2.store_radioactives == 0, "the spent resources should stay spent: %d/%d" % [world2.store_science, world2.store_radioactives])
	world2.queue_free()
	await process_frame


func _test_ship_components() -> void:
	Catalog.reset_cache()
	# A ship with nothing fitted: every stat is 0 and it sees only its own hex.
	var bare := Ship.new(1, "Bare", Vector2i(10, 5))
	_check(bare.components.is_empty(), "a bare ship should start with an empty loadout")
	_check(bare.stat("SENSOR") == 0, "bare ship SENSOR should be 0, got %d" % bare.stat("SENSOR"))
	_check(bare.stat("MASS") == 0, "bare ship MASS should be 0, got %d" % bare.stat("MASS"))
	_check(bare.sight_radius() == 1, "bare ship sight radius should be 1, got %d" % bare.sight_radius())
	# Every ship has a base speed of 1 and burns no fuel without engines.
	_check(bare.speed() == 1, "bare ship speed should be 1, got %d" % bare.speed())
	_check(bare.fuel_per_tile() == 0, "bare ship fuel_per_tile should be 0, got %d" % bare.fuel_per_tile())
	_check(bare.fuel == 0, "a bare ship should start with 0 fuel, got %d" % bare.fuel)
	_check(bare.fuel_capacity() == 0, "bare ship fuel_capacity should be 0, got %d" % bare.fuel_capacity())

	# Aggregation: one sensor is SENSOR 2 (radius 3); two is SENSOR 4 (radius 5).
	var one := Ship.new(2, "One", Vector2i(10, 5), 200, &"cruiser", 0, {"sensor": 1})
	_check(one.stat("SENSOR") == 2, "sensor x1 should give SENSOR 2, got %d" % one.stat("SENSOR"))
	_check(one.stat("MASS") == 10, "sensor x1 should give MASS 10, got %d" % one.stat("MASS"))
	_check(one.sight_radius() == 3, "sensor x1 sight radius should be 3, got %d" % one.sight_radius())
	var two := Ship.new(3, "Two", Vector2i(10, 5), 200, &"cruiser", 0, {"sensor": 2})
	_check(two.stat("SENSOR") == 4, "sensor x2 should give SENSOR 4, got %d" % two.stat("SENSOR"))
	_check(two.sight_radius() == 5, "sensor x2 sight radius should be 5, got %d" % two.sight_radius())

	# Engines: cruiser_engine adds SPEED 1 (speed 2) and burns FUEL_PER_TILE
	# 10 per tile moved; scout_engine adds SPEED 2 (speed 3) and burns 1.
	# An empty tank leaves only the base speed.
	var cruiser := Ship.new(5, "Cruiser", Vector2i(10, 5), 200, &"cruiser", 0, {"cruiser_engine": 1})
	_check(cruiser.stat("SPEED") == 1, "cruiser_engine should give SPEED 1, got %d" % cruiser.stat("SPEED"))
	_check(cruiser.speed() == 2, "cruiser_engine ship speed should be 2, got %d" % cruiser.speed())
	_check(cruiser.fuel_per_tile() == 10, "cruiser_engine fuel_per_tile should be 10, got %d" % cruiser.fuel_per_tile())
	var scout := Ship.new(6, "Scout", Vector2i(10, 5), 200, &"scout", 0, {"scout_engine": 1})
	_check(scout.stat("SPEED") == 2, "scout_engine should give SPEED 2, got %d" % scout.stat("SPEED"))
	_check(scout.speed() == 3, "scout_engine ship speed should be 3, got %d" % scout.speed())
	_check(scout.fuel_per_tile() == 1, "scout_engine fuel_per_tile should be 1, got %d" % scout.fuel_per_tile())
	var empty := Ship.new(7, "Empty", Vector2i(10, 5), 0, &"scout", 0, {"scout_engine": 1})
	_check(empty.speed() == 1, "an empty tank should leave speed 1, got %d" % empty.speed())
	_check(empty.fuel_per_tile() == 1, "fuel_per_tile should not depend on the tank, got %d" % empty.fuel_per_tile())

	# Fuel tanks: capital_ship_fuel_tank gives FUEL_CAPACITY 200,
	# scout_fuel_tank 30; capacity sums across fitted tanks.
	var capital := Ship.new(8, "Capital", Vector2i(10, 5), 0, &"cruiser", 0, {"capital_ship_fuel_tank": 1})
	_check(capital.fuel_capacity() == 200, "capital_ship_fuel_tank capacity should be 200, got %d" % capital.fuel_capacity())
	var tank_scout := Ship.new(9, "TankScout", Vector2i(10, 5), 0, &"scout", 0, {"scout_fuel_tank": 1})
	_check(tank_scout.fuel_capacity() == 30, "scout_fuel_tank capacity should be 30, got %d" % tank_scout.fuel_capacity())

	# Harvesters: harvester harvests HARVEST_PER_TURN 10 per resource type on
	# a resource tile; the rate sums across fitted harvesters, and a ship
	# without one harvests nothing.
	var harvester := Ship.new(10, "Harvester", Vector2i(10, 5), 0, &"cruiser", 0, {"harvester": 1})
	_check(harvester.harvest_per_turn() == 10, "harvester x1 should harvest 10/turn, got %d" % harvester.harvest_per_turn())
	var twin := Ship.new(11, "Twin", Vector2i(10, 5), 0, &"cruiser", 0, {"harvester": 2})
	_check(twin.harvest_per_turn() == 20, "harvester x2 should harvest 20/turn, got %d" % twin.harvest_per_turn())
	_check(capital.harvest_per_turn() == 0, "a ship without a harvester should harvest 0, got %d" % capital.harvest_per_turn())

	# Science labs: science_lab harvests SCIENCE_PER_TURN 5 science per turn
	# from a star system's science deposit; the rate sums across fitted labs,
	# and a ship without one harvests no science. The lab's rate is separate
	# from the harvester's resource rate (science is lab-only).
	var lab := Ship.new(12, "Lab", Vector2i(10, 5), 0, &"cruiser", 0, {"science_lab": 1})
	_check(lab.science_per_turn() == 5, "science_lab x1 should harvest 5 science/turn, got %d" % lab.science_per_turn())
	var twin_lab := Ship.new(13, "TwinLab", Vector2i(10, 5), 0, &"cruiser", 0, {"science_lab": 2})
	_check(twin_lab.science_per_turn() == 10, "science_lab x2 should harvest 10 science/turn, got %d" % twin_lab.science_per_turn())
	_check(capital.science_per_turn() == 0, "a ship without a science lab should harvest 0 science, got %d" % capital.science_per_turn())
	_check(lab.harvest_per_turn() == 0, "a science lab should not feed the harvester's rate, got %d" % lab.harvest_per_turn())

	# Types the catalog does not know contribute nothing; neither does a stat
	# they do not carry, and a count that is not a positive integer.
	var junk := Ship.new(4, "Junk", Vector2i(10, 5), 200, &"cruiser", 0, {"engine": 1, "sensor": 0, "warp": -3, "life_support": 1.5})
	_check(junk.stat("SENSOR") == 0, "unknown types and non-positive counts should give SENSOR 0, got %d" % junk.stat("SENSOR"))
	_check(junk.sight_radius() == 1, "junk loadout sight radius should be 1, got %d" % junk.sight_radius())


## fleet.json wiring: _load_fleet reads each entry's optional "components"
## loadout. The test roster (tests/fixtures/fleet.json, the old shipped two-
## ship fleet) gives ship 1 a sensor, a cruiser engine, a capital fuel tank,
## a harvester and a science lab; ship 2 a scout engine and a scout fuel tank;
## a malformed loadout rejects the whole roster, while an unknown component
## type is logged by name and skipped, keeping the ship.
func _test_load_fleet_components() -> void:
	Catalog.reset_cache()
	var world: Node = await _make_world()
	# The test roster: ship 1 carries a sensor, a cruiser engine, a capital
	# fuel tank, a harvester and a science lab (the warp drive is now
	# researched, not fitted); ship 2 a scout engine and a scout fuel tank.
	# Ships start full at their tank capacity.
	_check(world.ships[0].components == {&"sensor": 1, &"cruiser_engine": 1, &"capital_ship_fuel_tank": 1, &"harvester": 1, &"science_lab": 1}, "ship 1 loadout should be {sensor: 1, cruiser_engine: 1, capital_ship_fuel_tank: 1, harvester: 1, science_lab: 1}, got %s" % [world.ships[0].components])
	_check(world.ships[1].components == {&"scout_engine": 1, &"scout_fuel_tank": 1}, "ship 2 loadout should be {scout_engine: 1, scout_fuel_tank: 1}, got %s" % [world.ships[1].components])
	_check(world.ships[0].fuel == 200, "ship 1 should start full at 200, got %d" % world.ships[0].fuel)
	_check(world.ships[1].fuel == 30, "ship 2 should start full at 30, got %d" % world.ships[1].fuel)
	_check(world.ships[0].sight_radius() == 3 and world.ships[1].sight_radius() == 1,
			"sight radii should be 3 and 1, got %d and %d" % [world.ships[0].sight_radius(), world.ships[1].sight_radius()])

	# The loader: an entry without "components" defaults to an empty loadout;
	# a JSON number becomes an int count.
	var tmp := "user://fleet_components_fixture.json"
	_write_fixture(tmp, {"ships": [
		{"name": "A", "hex": [10, 5], "components": {"sensor": 2}},
		{"name": "B", "hex": [12, 1]},
	]})
	world.fleet_data_path = tmp
	var roster: Array = world._load_fleet()
	if not _check(roster.size() == 2, "fixture should load 2 entries, got %d" % roster.size()):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		world.queue_free()
		await process_frame
		return
	_check(roster[0]["components"] == {&"sensor": 2}, "sensor x2 should load as {sensor: 2}, got %s" % [roster[0]["components"]])
	_check(roster[1]["components"].is_empty(), "an entry without 'components' should default to {}, got %s" % [roster[1]["components"]])

	# A malformed loadout rejects the whole roster: a non-object loadout, a
	# non-numeric count, a fractional count, a negative count.
	for bad in ["nope", {"sensor": "many"}, {"sensor": 1.5}, {"sensor": -1}]:
		_write_fixture(tmp, {"ships": [{"name": "A", "hex": [10, 5], "components": bad}]})
		_check(world._load_fleet().is_empty(), "a loadout of %s should reject the roster" % [bad])

	# An unknown type is logged by name and skipped; the ship and the rest of
	# its loadout are kept.
	_write_fixture(tmp, {"ships": [{"name": "A", "hex": [10, 5], "components": {"engine": 1, "sensor": 1}}]})
	roster = world._load_fleet()
	_check(roster.size() == 1 and roster[0]["components"] == {&"sensor": 1},
			"an unknown type should be skipped, keeping sensor x1, got %s" % [roster])

	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	world.queue_free()
	await process_frame


# ---------------------------------------------------------------- warp
# The warp drive: the catalog keeps warp_drive (placeholder WARP stat), Ship
# counts it under either key spelling, the ship info panel's Warp button
# queues the focus ship, and the queued warp resolves at end of turn into a
# random galaxy id (0..WARP_MAX_GALAXY_ID), generated on demand.

func _test_warp_drive_wiring() -> void:
	Catalog.reset_cache()
	var shipped := Catalog.load_catalog("res://data/components.json")
	var warp: Dictionary = shipped.get(&"warp_drive", {})
	_check(warp.get("WARP") == 1, "warp_drive should carry the placeholder WARP stat 1: %s" % [warp])
	_check(Catalog.stats_of(&"warp_drive").get("WARP") == 1,
			"the cached catalog should keep warp_drive: %s" % [Catalog.stats_of(&"warp_drive")])

	# has_warp_drive() accepts both key spellings (the fleet loader stores
	# StringName keys, hand-built Ships may use String) and counts nothing at
	# zero or empty.
	var fitted := Ship.new(1, "Fitted", Vector2i(10, 5), 200, &"cruiser", 0, {"warp_drive": 1})
	_check(fitted.has_warp_drive(), "a String-keyed warp_drive should count")
	var fitted_sn := Ship.new(2, "Fitted", Vector2i(10, 5), 200, &"cruiser", 0, {&"warp_drive": 1})
	_check(fitted_sn.has_warp_drive(), "a StringName-keyed warp_drive should count")
	var zeroed := Ship.new(3, "Zeroed", Vector2i(10, 5), 200, &"cruiser", 0, {"warp_drive": 0})
	_check(not zeroed.has_warp_drive(), "warp_drive x0 should not count")
	var bare := Ship.new(4, "Bare", Vector2i(10, 5), 200, &"cruiser", 0, {})
	_check(not bare.has_warp_drive(), "an empty loadout has no warp drive")


func _test_warp_button() -> void:
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var panel: Control = world.get_node("hud_CanvasLayer/ShipInfoPanel")
	var warp_button: Button = panel.get_node("Margin/VBox/WarpButton")
	var order_label: Label = panel.get_node("Margin/VBox/Order")
	# Ship 1 no longer starts with a warp drive (it is researched now); fit one
	# so the default selection is a warp-drive ship and the button shows.
	world.ships[0].components[&"warp_drive"] = 1
	await process_frame
	_check(panel.visible, "panel not visible for the default selection")
	_check(warp_button.visible, "the Warp button should show for a warp-drive ship")
	_check(not warp_button.disabled, "the Warp button should start enabled")

	# Pressing it with a standing order queues the warp and clears the order.
	var t := _find_target(world, 0, 2)
	_check(t != Vector2i.MIN, "fixture: no valid target for ship 1 in galaxy 0 (seed 42)")
	world._on_move_here_pressed(t)
	_check(world.standing_order == t, "fixture: ship 1's order not set")
	warp_button.pressed.emit()
	_check(world.ships[0].warping, "the warp was not queued")
	_check(world.standing_order == null, "the warp should clear the standing order, got %s" % [world.standing_order])

	# The panel tracks the queued state: disabled button, "Warping..." order.
	await process_frame
	_check(warp_button.disabled, "the Warp button should be disabled while the ship is warping")
	_check(order_label.text == "Warping...", "order label '%s' should read Warping..." % order_label.text)

	# A warping ship cannot be ordered anywhere.
	_check(not world._try_issue_order(world.ships[0], t), "an order to a warping ship should be rejected")

	# Ship 2 has no warp drive: selecting it hides the button, and warping is
	# a no-op for it.
	world.select_ship(world.ships[1])
	await process_frame
	_check(not warp_button.visible, "the Warp button should hide for a ship without a warp drive")
	world.warp_focus_ship()
	_check(not world.ships[1].warping, "ship 2 should not be able to queue a warp")
	world.queue_free()
	await process_frame


## The text of every row in a panel's Rows container, in order.
func _row_texts(rows: VBoxContainer) -> PackedStringArray:
	var texts: PackedStringArray = []
	for row in rows.get_children():
		texts.append((row as Label).text)
	return texts


func _test_components_panel() -> void:
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var info: Control = world.get_node("hud_CanvasLayer/ShipInfoPanel")
	var panel: Control = world.get_node("hud_CanvasLayer/ComponentsPanel")
	# The old one-line components label is gone; a button opens the screen.
	_check(info.get_node_or_null("Margin/VBox/Components") == null, "the old Components label should be gone")
	var components_button: Button = info.get_node_or_null("Margin/VBox/ComponentsButton")
	_check(components_button != null, "the ship info panel has no Components button")
	_check(not panel.visible, "the components panel should start hidden")

	# Ship 1 (the default selection) is fitted: sensor, cruiser_engine,
	# capital_ship_fuel_tank, harvester, science_lab — one row each, with the
	# display name, the count and the catalog's stats (sorted by stat name).
	# The warp drive is researched now, so it is not in the starting loadout.
	components_button.pressed.emit()
	_check(panel.visible, "the Components button did not open the panel")
	var rows: VBoxContainer = panel.get_node("Panel/Margin/VBox/Rows")
	var texts := _row_texts(rows)
	_check(texts.size() == 5, "expected 5 rows, got %d: %s" % [texts.size(), texts])
	_check(texts[0] == "Sensor ×1  MASS 10, SENSOR 2", "row 1: '%s'" % texts[0])
	_check(texts[1] == "Cruiser Engine ×1  FUEL_PER_TILE 10, SPEED 1", "row 2: '%s'" % texts[1])
	_check(texts[2] == "Capital Ship Fuel Tank ×1  FUEL_CAPACITY 200", "row 3: '%s'" % texts[2])
	_check(texts[3] == "Harvester ×1  HARVEST_PER_TURN 10", "row 4: '%s'" % texts[3])
	_check(texts[4] == "Science Lab ×1  SCIENCE_PER_TURN 5", "row 5: '%s'" % texts[4])

	# A component stored at zero counts nothing and gets no row.
	world.ships[0].components["sensor"] = 0
	world.show_components_panel()
	texts = _row_texts(rows)
	_check(texts.size() == 4, "a zero-count component should not be listed: %s" % texts)
	world.ships[0].components["sensor"] = 1

	# An empty loadout lists "None installed".
	world.ships[0].components = {}
	world.show_components_panel()
	texts = _row_texts(rows)
	_check(texts.size() == 1 and texts[0] == "None installed", "empty loadout: %s" % texts)
	world.ships[0].components = {"sensor": 1, "cruiser_engine": 1, "capital_ship_fuel_tank": 1, "harvester": 1, "science_lab": 1}

	# A galaxy switch closes the panel (like the system info panel): both ships
	# start in galaxy 0, so move ship 2 to galaxy 1 (its old split start) and
	# select it to switch the map.
	world.ships[1].galaxy_id = 1
	world.ships[1].hex = Vector2i(12, 1)
	world.select_ship(world.ships[1])
	_check(not panel.visible, "switching galaxies should close the panel")
	world.select_ship(world.ships[0])
	world.show_components_panel()
	texts = _row_texts(rows)
	_check(texts.size() == 5, "reopening for ship 1: %s" % texts)

	# The × button and Esc close it.
	(panel.get_node("Panel/Margin/VBox/Header/CloseButton") as Button).pressed.emit()
	_check(not panel.visible, "the × button did not close the panel")
	world.show_components_panel()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	root.push_input(esc)
	await process_frame
	_check(not panel.visible, "Esc did not close the components panel")
	world.queue_free()
	await process_frame


## Awaits frames until `pred` returns true, or until `timeout_ms` of wall
## clock has passed; returns whether the condition landed. Tweens advance
## with real time (headless included), so the cap is wall clock, not frames.
func _wait_until(pred: Callable, timeout_ms := 10000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if pred.call():
			return true
		await process_frame
	return pred.call()


func _test_warp_resolves_at_end_of_turn() -> void:
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")

	# Find a warp seed whose galaxy draw is >= 2, so the destination galaxy
	# does not exist yet and on-demand generation is exercised. The probe
	# mirrors world.warp_rng: same seed, same first draw.
	var seed_found := 0
	var galaxy_id := -1
	for s in range(1, 1000):
		var probe := RandomNumberGenerator.new()
		probe.seed = s
		var g: int = probe.randi_range(0, World.WARP_MAX_GALAXY_ID)
		if g >= 2:
			seed_found = s
			galaxy_id = g
			break
	if not _check(seed_found != 0, "no seed in 1..999 draws a galaxy id >= 2"):
		world.queue_free()
		await process_frame
		return
	_check(not gm.has_galaxy(galaxy_id), "fixture: galaxy %d should not exist yet" % galaxy_id)

	world.warp_rng.seed = seed_found
	# Ship 1 starts without a warp drive now (it is researched); fit it so the
	# warp queues.
	world.ships[0].components[&"warp_drive"] = 1
	world.warp_focus_ship()
	world._on_end_turn_pressed()
	await process_frame

	var ship: Ship = world.ships[0]
	_check(not ship.warping, "the warp should resolve at end of turn")
	_check(ship.galaxy_id == galaxy_id, "ship 1 warped to galaxy %d, expected %d (seed %d)" % [ship.galaxy_id, galaxy_id, seed_found])
	_check(gm.has_galaxy(galaxy_id), "the destination galaxy should have been generated on demand")
	var dest_axial := HexCoords.tile_to_axial(ship.hex)
	_check(gm.is_passable_axial(dest_axial, galaxy_id), "the warp landed on an impassable hex %s" % [dest_axial])
	_check(world._ship_occupying(dest_axial, galaxy_id) == ship, "no ship should occupy the warp destination %s" % [dest_axial])
	_check(gm.get_system_at(ship.hex, galaxy_id).visited, "the warp destination should be marked visited")
	# The galaxy swap and the node's repositioning are deferred behind the
	# warp animation's dark beat (fade out, swap, fade in), so wait for the
	# animation to run its course before checking where the player lands.
	var landed: bool = await _wait_until(func(): return world._warp_anims.is_empty())
	_check(landed, "the warp animation should finish within 10s")
	_check(gm.active_galaxy_id == galaxy_id, "the active galaxy should follow the focus ship to %d, got %d" % [galaxy_id, gm.active_galaxy_id])
	var map: HexMap = world.get_node("hex_map")
	_check(world.ship_nodes[0].global_position.distance_to(map.center_of(ship.hex)) < 0.01,
			"ship 1's node at %s, expected %s" % [world.ship_nodes[0].global_position, map.center_of(ship.hex)])
	# Ship 2 stays home.
	_check(world.ships[1].hex == Vector2i(12, 6) and world.ships[1].galaxy_id == 0 and not world.ships[1].warping,
			"ship 2 should not have moved: %s in galaxy %d" % [world.ships[1].hex, world.ships[1].galaxy_id])

	# Determinism: a fresh world with the same seed warps to the same galaxy
	# and the same tile.
	world.queue_free()
	await process_frame
	var world2: Node = await _make_world()
	world2.warp_rng.seed = seed_found
	world2.ships[0].components[&"warp_drive"] = 1
	world2.warp_focus_ship()
	world2._on_end_turn_pressed()
	await process_frame
	_check(world2.ships[0].galaxy_id == galaxy_id, "a second run warped to galaxy %d, expected %d" % [world2.ships[0].galaxy_id, galaxy_id])
	_check(world2.ships[0].hex == ship.hex, "a second run landed on %s, expected %s" % [world2.ships[0].hex, ship.hex])
	world2.queue_free()
	await process_frame


## The warp's data resolves the same frame, but the visible galaxy swap is
## staged behind the animation: while the ship fades out inside the departure
## ring, the active galaxy (and so the map) is still the old one; the dark
## beat's callback swaps the galaxy and lands the node at the destination
## hex, and the ship fades back in inside the arrival ring. A ship warping
## from a galaxy that is not the active one has nothing on screen to stage —
## its node just snaps to the new hex, with no pending animation.
func _test_warp_animation_timing() -> void:
	Catalog.reset_cache()
	var world: Node = await _make_world()
	var gm = world.get_node("GalaxyManager")
	var map: HexMap = world.get_node("hex_map")

	# Find a warp seed whose galaxy draw is >= 2, so the destination galaxy
	# does not exist yet and is definitely not ship 1's home galaxy (0): the
	# animation's galaxy swap is then observable. The probe mirrors
	# world.warp_rng: same seed, same first draw.
	var seed_found := 0
	var galaxy_id := -1
	for s in range(1, 1000):
		var probe := RandomNumberGenerator.new()
		probe.seed = s
		var g: int = probe.randi_range(0, World.WARP_MAX_GALAXY_ID)
		if g >= 2:
			seed_found = s
			galaxy_id = g
			break
	if not _check(seed_found != 0, "no seed in 1..999 draws a galaxy id >= 2"):
		world.queue_free()
		await process_frame
		return

	world.warp_rng.seed = seed_found
	# Ship 1 starts without a warp drive now (it is researched); fit it so the
	# warp queues.
	world.ships[0].components[&"warp_drive"] = 1
	world.warp_focus_ship()
	var ship: Ship = world.ships[0]
	var home_hex: Vector2i = ship.hex
	world._on_end_turn_pressed()
	await process_frame

	# The same frame the warp resolves, the data has moved on but the
	# visuals have not: the animation is pending and the active galaxy is
	# still the old one.
	_check(not ship.warping, "the warp data should resolve the same frame")
	_check(ship.galaxy_id == galaxy_id, "ship 1 warped to galaxy %d, expected %d (seed %d)" % [ship.galaxy_id, galaxy_id, seed_found])
	_check(gm.active_galaxy_id == 0, "the active galaxy should still be the old one while the ship fades out, got %d" % gm.active_galaxy_id)
	_check(world.ship_nodes[0].global_position.distance_to(map.center_of(home_hex)) < 0.01,
			"the ship's node should still be at the departure hex %s, got %s" % [home_hex, world.ship_nodes[0].global_position])
	_check(world._warp_anims.has(ship), "the warp animation should be pending")
	# A few frames into the fade-out: the ship is dimming at the departure
	# hex, still well inside the dark beat (0.75s fade + 0.6s pause).
	for i in 3:
		await process_frame
	_check(world.ship_nodes[0].modulate.a < 1.0, "the ship should be fading out, alpha %f" % world.ship_nodes[0].modulate.a)
	_check(gm.active_galaxy_id == 0, "the active galaxy should still be the old one mid-animation, got %d" % gm.active_galaxy_id)

	# Once the animation runs its course: the dark beat swapped the galaxy,
	# the node sits at the destination hex, the ship is visible again, and
	# no animation is pending.
	var landed: bool = await _wait_until(func(): return world._warp_anims.is_empty())
	_check(landed, "the warp animation should finish within 10s")
	_check(gm.active_galaxy_id == galaxy_id, "the active galaxy should have followed the ship to %d, got %d" % [galaxy_id, gm.active_galaxy_id])
	_check(world.ship_nodes[0].global_position.distance_to(map.center_of(ship.hex)) < 0.01,
			"ship 1's node at %s, expected %s" % [world.ship_nodes[0].global_position, map.center_of(ship.hex)])
	_check(world.ship_nodes[0].modulate.a == 1.0, "the ship should be fully visible again, alpha %f" % world.ship_nodes[0].modulate.a)

	# A ship warping from a galaxy that is not the active one snaps instead of
	# animating: ship 2 sits in galaxy 0 while the active galaxy is now the
	# warp destination, so re-arming the same seed sends ship 2 to the same
	# galaxy (its first draw) and its node jumps straight to the new hex —
	# no animation, nothing pending.
	world.warp_rng.seed = seed_found
	world.ships[1].warping = true
	world._on_end_turn_pressed()
	await process_frame
	var ship2: Ship = world.ships[1]
	_check(not ship2.warping, "ship 2's warp data should resolve the same frame")
	_check(ship2.galaxy_id == galaxy_id, "ship 2 warped to galaxy %d, expected %d" % [ship2.galaxy_id, galaxy_id])
	_check(world._warp_anims.is_empty(), "a warp from another galaxy should not animate, pending: %s" % [world._warp_anims.keys()])
	_check(world.ship_nodes[1].global_position.distance_to(map.center_of(ship2.hex)) < 0.01,
			"ship 2's node at %s, expected %s" % [world.ship_nodes[1].global_position, map.center_of(ship2.hex)])
	_check(ship2.hex != ship.hex, "ship 2 should not land on ship 1's hex %s" % [ship.hex])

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
	var asteroid_axial := _find_asteroid_axial(applier.galaxy_data["systems"])
	_check(asteroid_axial != Vector2i.MIN, "fixture: the galaxy has no asteroid field")
	_check(not applier.is_passable_axial(asteroid_axial), "asteroid field is passable")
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
	# Beside the asteroid field: the first in-galaxy passable neighbour in the
	# fixed direction order; the path must be valid and avoid the field.
	var near_goal := Vector2i.MIN
	for d in HexCoords.HEX_DIRS:
		var neighbour := asteroid_axial + d
		if applier.is_passable_axial(neighbour):
			near_goal = neighbour
			break
	if _check(near_goal != Vector2i.MIN, "fixture: the asteroid field has no passable neighbour"):
		var p2 = Pathfinder.find_path(start_axial, near_goal, passable)
		if _check(p2 != null, "no path to the hex beside the asteroid field"):
			_check_path_valid(p2, start_axial, near_goal, {asteroid_axial: true})
	applier.free()
