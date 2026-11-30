# Characterization tests for the galaxy procgen (Phase 2 of the refactor).
# They pin what the code does TODAY, including known bugs, so later
# refactor steps can prove they changed nothing.
#
# Run (from the project folder):
#   <godot_console.exe> --headless --path . -s res://tests/test_galaxy_generator.gd
# Regenerate the golden snapshot (only when a change is intentional):
#   <godot_console.exe> --headless --path . -s res://tests/test_galaxy_generator.gd -- --update-golden
extends SceneTree

const Gen := preload("res://scripts/galaxy_generator.gd")
const Applier := preload("res://src/logic/map_applier.gd")

const GOLDEN_PATH := "res://tests/golden/galaxy_seed42_rng12345.txt"
const GALAXY_SEED := 42
const RNG_SEED := 12345
const EXPECTED_HEX_COUNT := 721  # 3*R*(R+1)+1 for R = 15

const PREFIXES := ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta", "Eta", "Theta", "Iota", "Kappa"]
const SUFFIXES := ["Prime", "Minor", "Major", "Secundus", "Tertius", "IV", "V", "VI"]
const SYSTEM_KEYS := ["position", "type", "name", "planet_type", "resources", "danger_level", "explored", "visited"]

var _passed := 0
var _failed := 0
var _current := ""


func _init() -> void:
	var update_golden := "--update-golden" in OS.get_cmdline_user_args()

	_run("hex_distance", _test_hex_distance)
	_run("galaxy shape", _test_galaxy_shape)
	_run("system schema", _test_system_schema)
	_run("non-star systems are blank", _test_non_star_systems)
	_run("star system contents", _test_star_systems)
	_run("type distribution sanity", _test_type_distribution)
	_run("noise is seeded by galaxy seed", _test_noise_seeded)
	_run("KNOWN BUG: galaxy seed does not seed rng", _test_known_bug_rng_unseeded)
	_run("golden snapshot (seed 42, rng 12345)", _test_golden.bind(update_golden))
	_run("applier enum matches generator enum", _test_enum_sync)
	_run("applier tile mapping", _test_tile_mapping)
	_run("applier places every hex", _test_applier_places_tiles)
	_run("KNOWN BUG: applier never stores galaxy_data", _test_known_bug_galaxy_data_empty)

	print("\n%d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


# ---------------------------------------------------------------- harness

func _run(name: String, fn: Callable) -> void:
	_current = name
	var before := _failed
	fn.call()
	if _failed == before:
		_passed += 1
		print("PASS  ", name)


func _check(cond: bool, msg: String) -> bool:
	if not cond:
		_failed += 1
		printerr("FAIL  %s: %s" % [_current, msg])
	return cond


func _make_galaxy(galaxy_seed: int = GALAXY_SEED, rng_seed: int = RNG_SEED) -> Dictionary:
	var gen = Gen.new()
	gen.rng.seed = rng_seed  # test-only: the generator never seeds its rng itself
	return gen.generate_galaxy(galaxy_seed)


# ---------------------------------------------------------------- generator

func _test_hex_distance() -> void:
	var gen = Gen.new()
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
		var d: int = gen.hex_distance(c[0], c[1], c[2], c[3])
		if not _check(d == c[4], "hex_distance(%d,%d,%d,%d) = %d, expected %d" % [c[0], c[1], c[2], c[3], d, c[4]]):
			return


func _test_galaxy_shape() -> void:
	var result := _make_galaxy()
	_check(result.keys().size() == 2 and result.has("systems") and result.has("seed"), "result keys: %s" % [result.keys()])
	_check(result["seed"] == GALAXY_SEED, "seed echoed back as %s" % [result["seed"]])
	var systems: Dictionary = result["systems"]
	_check(systems.size() == EXPECTED_HEX_COUNT, "hex count %d, expected %d" % [systems.size(), EXPECTED_HEX_COUNT])
	var gen = Gen.new()
	for pos in systems.keys():
		if not _check(pos is Vector2i, "key %s is not Vector2i" % [pos]):
			return
		if not _check(gen.hex_distance(0, 0, pos.x, pos.y) <= Gen.HEX_RADIUS, "key %s outside radius" % [pos]):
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
	# Loose bounds over several seeds: catches a refactor that breaks the
	# thresholds without pinning exact numbers (the golden test does that).
	var counts := {}
	for t in Gen.SystemType.values():
		counts[t] = 0
	for i in 5:
		var systems: Dictionary = _make_galaxy(100 + i, 900 + i)["systems"]
		for pos in systems:
			counts[systems[pos].type] += 1
	var total := EXPECTED_HEX_COUNT * 5
	for t in counts:
		var frac: float = float(counts[t]) / total
		_check(frac > 0.05 and frac < 0.7, "type %s fraction %.3f out of loose bounds" % [t, frac])


func _test_noise_seeded() -> void:
	# Same galaxy seed + same rng seed -> identical galaxy.
	var a := _serialize(_make_galaxy(7, 1))
	var b := _serialize(_make_galaxy(7, 1))
	_check(a == b, "same seeds produced different galaxies")
	# Different galaxy seed, same rng seed -> different galaxy (noise differs).
	var c := _serialize(_make_galaxy(8, 1))
	_check(a != c, "galaxy seed has no effect on output")


func _test_known_bug_rng_unseeded() -> void:
	# generate_galaxy(seed) seeds only the noise, never `rng`, and a new
	# RandomNumberGenerator starts from a random seed. So the same galaxy seed
	# gives a different galaxy every run. When this is fixed, this test
	# will FAIL. Then flip it to assert equality.
	var a := _serialize(Gen.new().generate_galaxy(GALAXY_SEED))
	var b := _serialize(Gen.new().generate_galaxy(GALAXY_SEED))
	_check(a != b, "fresh generators with the same seed now match: rng bug appears fixed, update this test")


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

func _test_enum_sync() -> void:
	# map_applier.gd duplicates the SystemType enum; they must stay in step.
	_check(Applier.SystemType == Gen.SystemType, "applier %s != generator %s" % [Applier.SystemType, Gen.SystemType])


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
	applier.generator.rng.seed = RNG_SEED
	applier.generate_and_apply(GALAXY_SEED)  # called directly; _ready() is not run
	return applier


func _test_applier_places_tiles() -> void:
	var applier := _make_applier()
	var layer: TileMapLayer = applier.hex_map_layer
	var used := layer.get_used_cells()
	_check(used.size() == EXPECTED_HEX_COUNT, "placed %d cells, expected %d" % [used.size(), EXPECTED_HEX_COUNT])
	# Axial coordinates are written straight into the TileMapLayer, unconverted.
	var systems: Dictionary = _make_galaxy()["systems"]
	for pos in systems:
		var coords := layer.get_cell_atlas_coords(pos)
		var want: Vector2i = applier.get_tile_for_type(systems[pos].type)
		if not _check(coords == want, "%s has tile %s, expected %s" % [pos, coords, want]):
			break
		if not _check(layer.get_cell_source_id(pos) == Applier.SOURCE_ICONS, "%s wrong source id" % [pos]):
			break
	layer.free()
	applier.free()


func _test_known_bug_galaxy_data_empty() -> void:
	# generate_and_apply() never assigns galaxy_data, so get_system_at()
	# (called by world.gd _on_tile_clicked) would crash on the missing key.
	var applier := _make_applier()
	_check(applier.galaxy_data.is_empty(), "galaxy_data is now populated: bug appears fixed, update this test")
	applier.hex_map_layer.free()
	applier.free()
