# galaxy_generator.gd
# Builds a hex-shaped galaxy of systems from a seed. Output depends only on the
# seed: the same seed always gives the same galaxy.
#
# Result: { "seed": int, "galaxy_id": int, "systems": { Vector2i axial position: system } }
# Each system is a Dictionary with: position, type, name, planet_type,
# resources, danger_level, explored, visited, galaxy_id, and (star systems
# only) star_class.
# The seed passed to generate_galaxy() is the galaxy's own seed; the seed
# derivation from the one game seed lives in seed_for_galaxy() and is applied
# by the caller (GalaxyManager).
class_name GalaxyGenerator
extends RefCounted

const HEX_RADIUS := 25

## Share of hexes that hold a star system, nebula or asteroid field; the rest
## (95%) are empty space. Applies to mixed regions, where nearly every hex is.
const OCCUPIED_SHARE := 0.05
## The mixed-region thresholds in _roll_system_type() add up to this.
const _MIXED_REGION_THRESHOLD_TOTAL := 0.6

enum SystemType { EMPTY, STAR_SYSTEM, NEBULA, ASTEROID_FIELD }
enum PlanetType { HABITABLE, DESERT, GAS_GIANT, ICE_WORLD, MOON }

## The star at the centre of a star system. Roughly half of all star systems
## are red or white dwarfs, a quarter yellow or orange dwarfs, and a quarter
## white, red or blue giants (roll_star_class()).
enum StarClass { RED_DWARF, WHITE_DWARF, ORANGE_DWARF, YELLOW_DWARF, WHITE_GIANT, RED_GIANT, BLUE_GIANT }

const NAME_PREFIXES: Array[String] = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta",
		"Eta", "Theta", "Iota", "Kappa"]
const NAME_SUFFIXES: Array[String] = ["Prime", "Minor", "Major", "Secundus", "Tertius", "IV", "V", "VI"]

## Planet types a star system can have (MOON is the default for everything else).
const STAR_PLANET_TYPES: Array[PlanetType] = [PlanetType.HABITABLE, PlanetType.DESERT,
		PlanetType.GAS_GIANT, PlanetType.ICE_WORLD]

var rng := RandomNumberGenerator.new()
var noise := FastNoiseLite.new()

## The galaxy id stamped onto every system of the galaxy generate_galaxy() is
## building. Set per call; it consumes no RNG, so stamping it cannot shift the
## generated galaxy.
var _galaxy_id: int = 0


## The seed for one galaxy, derived from the single game seed: galaxy 0 uses
## the game seed unchanged (so its generation, and the golden snapshot, stay
## as they were); every other galaxy hashes its id into the game seed. Pure
## and static, so tests can pin it; GalaxyManager derives seeds with this
## before generating each galaxy.
static func seed_for_galaxy(game_seed: int, galaxy_id: int) -> int:
	if galaxy_id == 0:
		return game_seed
	return hash("galaxy:%d:%d" % [game_seed, galaxy_id])


func generate_galaxy(galaxy_seed: int, galaxy_id: int = 0) -> Dictionary:
	noise.set_seed(galaxy_seed)
	rng.seed = galaxy_seed
	_galaxy_id = galaxy_id

	var systems := {}
	# The visiting order fixes the order of random rolls, so it must not change.
	for pos in HexCoords.cells_in_radius(HEX_RADIUS):
		systems[pos] = generate_system(pos)

	return { "systems": systems, "seed": galaxy_seed, "galaxy_id": galaxy_id }


func generate_system(pos: Vector2i) -> Dictionary:
	var system_type := _roll_system_type(pos)

	var system := {
		"position": pos,
		"type": system_type,
		"name": "",
		"planet_type": PlanetType.MOON,
		"resources": [],
		"danger_level": 0,
		"explored": false,
		"visited": false,
	}

	if system_type == SystemType.STAR_SYSTEM:
		# Bracket assignment keeps the key a String like the rest of the
		# dictionary's keys (dot assignment would store a StringName).
		system["star_class"] = roll_star_class()
		system.name = generate_system_name()
		system.planet_type = STAR_PLANET_TYPES[rng.randi_range(0, STAR_PLANET_TYPES.size() - 1)]
		system.resources = generate_resources(system.planet_type)
		system.danger_level = rng.randi_range(0, 5)

	# Stamped after the rolls: it consumes no RNG, so the generated galaxy is
	# unchanged by it. Bracket assignment keeps the key a String like the rest
	# of the dictionary's keys (dot assignment would store a StringName).
	system["galaxy_id"] = _galaxy_id

	return system


func _roll_system_type(pos: Vector2i) -> SystemType:
	# Low-frequency noise sets the region's character...
	var region_bias := noise.get_noise_2d(pos.x * 0.1, pos.y * 0.1)
	# ...and a per-hex roll picks within it. The roll is stretched so the
	# thresholds below cover only OCCUPIED_SHARE of hexes in a mixed region;
	# the mix of types, and each region's relative density, stay the same.
	var local_roll := rng.randf() * (_MIXED_REGION_THRESHOLD_TOTAL / OCCUPIED_SHARE)

	if region_bias > 0.3:
		# Star-rich region: higher chance of star systems.
		if local_roll < 0.5:
			return SystemType.STAR_SYSTEM
	elif region_bias < -0.3:
		# Dangerous frontier: more nebulae and asteroid fields.
		if local_roll < 0.25:
			return SystemType.NEBULA
		elif local_roll < 0.45:
			return SystemType.ASTEROID_FIELD
	else:
		# Mixed region.
		if local_roll < 0.3:
			return SystemType.STAR_SYSTEM
		elif local_roll < 0.45:
			return SystemType.NEBULA
		elif local_roll < 0.6:
			return SystemType.ASTEROID_FIELD
	return SystemType.EMPTY


func generate_system_name() -> String:
	var prefix := NAME_PREFIXES[rng.randi_range(0, NAME_PREFIXES.size() - 1)]
	var suffix := NAME_SUFFIXES[rng.randi_range(0, NAME_SUFFIXES.size() - 1)]
	return prefix + " " + suffix


## The star class of a star system: 50% red or white dwarfs (even split),
## 25% yellow or orange dwarfs (even split), 25% white, red or blue giants
## (even split).
func roll_star_class() -> StarClass:
	var roll := rng.randf()
	if roll < 0.5:
		return StarClass.RED_DWARF if rng.randf() < 0.5 else StarClass.WHITE_DWARF
	elif roll < 0.75:
		return StarClass.YELLOW_DWARF if rng.randf() < 0.5 else StarClass.ORANGE_DWARF
	var giants := [StarClass.WHITE_GIANT, StarClass.RED_GIANT, StarClass.BLUE_GIANT]
	return giants[rng.randi_range(0, giants.size() - 1)]


func generate_resources(planet_type: PlanetType) -> Array:
	var resources := []

	match planet_type:
		PlanetType.HABITABLE:
			if rng.randf() > 0.3:
				resources.append({"type": "water", "amount": rng.randi_range(10, 50)})
			if rng.randf() > 0.4:
				resources.append({"type": "food", "amount": rng.randi_range(5, 25)})
		PlanetType.DESERT:
			if rng.randf() > 0.3:
				resources.append({"type": "minerals", "amount": rng.randi_range(15, 40)})
		PlanetType.GAS_GIANT:
			if rng.randf() > 0.2:
				resources.append({"type": "helium_3", "amount": rng.randi_range(20, 60)})
		PlanetType.ICE_WORLD:
			if rng.randf() > 0.3:
				resources.append({"type": "ice", "amount": rng.randi_range(15, 45)})

	# Any star system may also have fuel.
	if rng.randf() > 0.5:
		resources.append({"type": "fuel", "amount": rng.randi_range(5, 20)})

	return resources
