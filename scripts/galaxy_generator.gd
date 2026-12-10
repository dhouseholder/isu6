# galaxy_generator.gd
# Builds a hex-shaped galaxy of systems from a seed. Output depends only on the
# seed: the same seed always gives the same galaxy.
#
# Result: { "seed": int, "galaxy_id": int, "systems": { Vector2i axial position: system } }
# Each system is a Dictionary with: position, type, name, planets, resources,
# danger_level, explored, visited, galaxy_id, and (star systems only)
# star_class. Each planet is {"size": PlanetSize, "type": PlanetType}; star
# systems carry 0-5 planets depending on their star class (roll_planet_count()),
# everything else an empty array. Resources: star systems roll a fuel (5-20),
# minerals (20-100), radioactives (20-100) and food (20-100) deposit, each at
# half chance (generate_resources()), and always carry a science deposit of
# SYSTEM_SCIENCE_PER_PLANET (10) points per planet — derived, not rolled, so
# it consumes no RNG; nebulae always hold one fuel deposit rolled between 20
# and 100 (generate_nebula_resources()); asteroid fields always hold 100-200
# minerals and half the time 50-150 radioactives (generate_asteroid_resources()).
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
enum PlanetType { ROCK, OCEAN, ICE, TOXIC, INFERNO, GAS }
enum PlanetSize { TINY, SMALL, MEDIUM, LARGE, HUGE }

## The star at the centre of a star system. Roughly half of all star systems
## are red or white dwarfs, a quarter yellow or orange dwarfs, and a quarter
## white, red or blue giants (roll_star_class()).
enum StarClass { RED_DWARF, WHITE_DWARF, ORANGE_DWARF, YELLOW_DWARF, WHITE_GIANT, RED_GIANT, BLUE_GIANT }

const NAME_PREFIXES: Array[String] = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta",
		"Eta", "Theta", "Iota", "Kappa"]
const NAME_SUFFIXES: Array[String] = ["Prime", "Minor", "Major", "Secundus", "Tertius", "IV", "V", "VI"]

## The five planet sizes, rolled uniformly for every planet (roll_planet_size()).
const PLANET_SIZES: Array[PlanetSize] = [PlanetSize.TINY, PlanetSize.SMALL, PlanetSize.MEDIUM,
		PlanetSize.LARGE, PlanetSize.HUGE]
## Types a Tiny, Small or Medium planet can be (roll_planet_type()); Large adds
## Gas on top.
const SMALL_PLANET_TYPES: Array[PlanetType] = [PlanetType.ROCK, PlanetType.OCEAN,
		PlanetType.ICE, PlanetType.TOXIC, PlanetType.INFERNO]
const LARGE_PLANET_TYPES: Array[PlanetType] = [PlanetType.ROCK, PlanetType.OCEAN,
		PlanetType.ICE, PlanetType.TOXIC, PlanetType.INFERNO, PlanetType.GAS]

## The fuel deposit every nebula holds, rolled uniformly between the two bounds
## (generate_nebula_resources()).
const NEBULA_FUEL_MIN := 20
const NEBULA_FUEL_MAX := 100

## A star system's deposits: fuel, minerals, radioactives and food each roll
## independently at half chance, uniformly between their bounds
## (generate_resources()).
const SYSTEM_FUEL_MIN := 5
const SYSTEM_FUEL_MAX := 20
const SYSTEM_MINERAL_MIN := 20
const SYSTEM_MINERAL_MAX := 100
const SYSTEM_RADIOACTIVE_MIN := 20
const SYSTEM_RADIOACTIVE_MAX := 100
const SYSTEM_FOOD_MIN := 20
const SYSTEM_FOOD_MAX := 100

## The science points a star system holds: 10 per planet, so a 5-planet system
## carries 50. Derived from the planet count, not rolled — it consumes no RNG,
## so the rest of the galaxy is untouched by it. Science Labs drain it
## (world._harvest_science).
const SYSTEM_SCIENCE_PER_PLANET := 10

## An asteroid field's deposits: minerals always, radioactives half the time,
## each rolled uniformly between its bounds (generate_asteroid_resources()).
const ASTEROID_MINERAL_MIN := 100
const ASTEROID_MINERAL_MAX := 200
const ASTEROID_RADIOACTIVE_MIN := 50
const ASTEROID_RADIOACTIVE_MAX := 150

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
		"planets": [],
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
		system.planets = generate_planets(system.star_class)
		system.resources = generate_resources()
		# Science is derived, not rolled: SYSTEM_SCIENCE_PER_PLANET points per
		# planet of the system. No RNG, so the stream stays put and the rest of
		# the galaxy (danger roll included) is unchanged by it.
		system.resources.append({"type": "science", "amount": system.planets.size() * SYSTEM_SCIENCE_PER_PLANET})
		system.danger_level = rng.randi_range(0, 5)
	elif system_type == SystemType.NEBULA:
		# Nebulae are fuel reservoirs: they always hold a deposit.
		system.resources = generate_nebula_resources()
	elif system_type == SystemType.ASTEROID_FIELD:
		# Asteroid fields are mineral-rich: minerals always, radioactives
		# half the time.
		system.resources = generate_asteroid_resources()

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


## The planets of a star system: the count depends on the star class, then each
## planet rolls its size and, within that size's types, its type.
func generate_planets(star_class: StarClass) -> Array:
	var planets := []
	for i in roll_planet_count(star_class):
		var size := roll_planet_size()
		planets.append({"size": size, "type": roll_planet_type(size)})
	return planets


## Planets per star class, all uniform: red and white dwarfs 0-2, yellow and
## orange dwarfs 0-5, giants 0-3.
func roll_planet_count(star_class: StarClass) -> int:
	match star_class:
		StarClass.RED_DWARF, StarClass.WHITE_DWARF:
			return rng.randi_range(0, 2)
		StarClass.YELLOW_DWARF, StarClass.ORANGE_DWARF:
			return rng.randi_range(0, 5)
	return rng.randi_range(0, 3)


## Uniform over the five sizes.
func roll_planet_size() -> PlanetSize:
	return PLANET_SIZES[rng.randi_range(0, PLANET_SIZES.size() - 1)]


## The type a planet of this size can be: Tiny, Small and Medium roll
## uniformly over the five non-gas types, Large over all six; Huge is always
## Gas and rolls nothing.
func roll_planet_type(size: PlanetSize) -> PlanetType:
	if size == PlanetSize.HUGE:
		return PlanetType.GAS
	var types := LARGE_PLANET_TYPES if size == PlanetSize.LARGE else SMALL_PLANET_TYPES
	return types[rng.randi_range(0, types.size() - 1)]


func generate_resources() -> Array:
	# Any star system may hold fuel, minerals, radioactives or food: each
	# rolls independently at half chance. The roll order is fixed (fuel,
	# minerals, radioactives, food) so the galaxy stays deterministic per seed.
	var resources := []
	if rng.randf() > 0.5:
		resources.append({"type": "fuel", "amount": rng.randi_range(SYSTEM_FUEL_MIN, SYSTEM_FUEL_MAX)})
	if rng.randf() > 0.5:
		resources.append({"type": "minerals", "amount": rng.randi_range(SYSTEM_MINERAL_MIN, SYSTEM_MINERAL_MAX)})
	if rng.randf() > 0.5:
		resources.append({"type": "radioactives", "amount": rng.randi_range(SYSTEM_RADIOACTIVE_MIN, SYSTEM_RADIOACTIVE_MAX)})
	if rng.randf() > 0.5:
		resources.append({"type": "food", "amount": rng.randi_range(SYSTEM_FOOD_MIN, SYSTEM_FOOD_MAX)})

	return resources


## The fuel deposit of a nebula: always exactly one, rolled uniformly between
## NEBULA_FUEL_MIN and NEBULA_FUEL_MAX. One roll, so it consumes the RNG stream
## like any other per-hex roll.
func generate_nebula_resources() -> Array:
	return [{"type": "fuel", "amount": rng.randi_range(NEBULA_FUEL_MIN, NEBULA_FUEL_MAX)}]


## The deposits of an asteroid field: minerals always (ASTEROID_MINERAL_MIN to
## ASTEROID_MINERAL_MAX), and radioactives half the time
## (ASTEROID_RADIOACTIVE_MIN to ASTEROID_RADIOACTIVE_MAX). The minerals roll
## always runs, the radioactives roll only when its half-chance passes, so the
## RNG stream stays deterministic per seed.
func generate_asteroid_resources() -> Array:
	var resources := [{"type": "minerals", "amount": rng.randi_range(ASTEROID_MINERAL_MIN, ASTEROID_MINERAL_MAX)}]
	if rng.randf() > 0.5:
		resources.append({"type": "radioactives", "amount": rng.randi_range(ASTEROID_RADIOACTIVE_MIN, ASTEROID_RADIOACTIVE_MAX)})
	return resources
