# ship.gd
# One ship of the fleet. Pure data: no scene, no RNG. The world owns the
# roster and the node drawn for each ship.
class_name Ship
extends RefCounted

var id: int
var name: String
## The ship's hex, in tile coordinates (the space the map layer and
## standing orders already use), within the ship's galaxy (see galaxy_id).
var hex: Vector2i
## The galaxy this ship belongs to (0-based; a key into the GalaxyManager's
## galaxies). hex and standing_order are tile coordinates within this
## galaxy, and every query about the ship is resolved against it.
var galaxy_id: int = 0
var fuel: int
## Standing order: the tile hex this ship is travelling to (within
## galaxy_id), or null.
var standing_order: Variant = null
## The hull type drawn for this ship ("cruiser", "scout", ...). A key only:
## the hull graphics are data (data/hulls.json, read by HullCatalog), so
## the Ship never touches scene resources or graphics code.
var hull_type: StringName = &"cruiser"
## This ship's loadout: component type -> how many of it is installed
## ("sensor" -> 1). Counts are plain ints; the stats each type contributes
## come from the catalog (ComponentCatalog), never stored here. An empty
## dictionary is a ship with nothing fitted.
var components: Dictionary = {}
## Set when the ship is queued to warp to a random galaxy at end of turn.
## Only meaningful for ships fitted with a warp drive.
var warping: bool = false
## Set when the ship is ordered to hold position (the ship info panel's Wait
## button): the ship keeps its hex through the turn. A waiting ship is not
## idle — it counts as an order and the End Turn idle cycle skips it. Issuing
## a new travel order or Cancel Orders clears it; a queued warp replaces it
## (the ship is committed to leaving).
var waiting: bool = false


func _init(p_id: int, p_name: String, p_hex: Vector2i, p_fuel: int = 0, p_hull_type: StringName = &"cruiser", p_galaxy_id: int = 0, p_components: Dictionary = {}) -> void:
	id = p_id
	name = p_name
	hex = p_hex
	galaxy_id = p_galaxy_id
	fuel = p_fuel
	hull_type = p_hull_type
	components = p_components


## Whether this ship is fitted with a warp drive. The component count may
## be stored under a String or a StringName key, so both spellings count.
func has_warp_drive() -> bool:
	var count: Variant = components.get(&"warp_drive", 0)
	if not (count is int):
		count = components.get("warp_drive", 0)
	return count is int and count > 0


## A ship's total of one stat ("SENSOR", "MASS", ...): the catalog's value
## for each fitted component type times how many are installed. Types the
## catalog does not know, stats they do not carry, and non-positive counts
## all contribute 0.
func stat(stat_name: String) -> int:
	var total := 0
	for type in components:
		var count: Variant = components[type]
		if not (count is int):
			continue
		if count <= 0:
			continue
		total += int(ComponentCatalog.stats_of(StringName(type)).get(stat_name, 0)) * count
	return total


## How far this ship sees into the fog, in hexes: one hex of own presence
## plus its sensors (SENSOR sum). A ship with no sensors still sees the hex
## it is on and its six neighbours.
func sight_radius() -> int:
	return 1 + stat("SENSOR")


## How many tiles this ship can move per turn: a base speed of 1 — every
## ship, even with no engines and no fuel — plus the SPEED sum of its
## engines. An empty tank (fuel <= 0) leaves only the base speed.
func speed() -> int:
	if fuel <= 0:
		return 1
	return 1 + stat("SPEED")


## Fuel burned per tile moved: the FUEL_PER_TILE sum of the fitted engines
## (cruiser_engine 10, scout_engine 1). A ship with no engines burns no fuel.
func fuel_per_tile() -> int:
	return stat("FUEL_PER_TILE")


## The ship's fuel capacity: the FUEL_CAPACITY sum of its fitted fuel tanks.
## A ship with no tank has capacity 0.
func fuel_capacity() -> int:
	return stat("FUEL_CAPACITY")


## What this ship harvests per turn while it stands on a tile whose system
## carries resources: the HARVEST_PER_TURN sum of its fitted harvesters
## (harvester 10), collected per resource type present on the tile — fuel
## into its tank, minerals, radioactives and food into the fleet's global
## stores. A ship with no harvester harvests nothing. The world applies it at
## end of turn (world._harvest).
func harvest_per_turn() -> int:
	return stat("HARVEST_PER_TURN")


## What this ship's science labs harvest per turn while it stands on a star
## system with science left: the SCIENCE_PER_TURN sum of its fitted science
## labs (science_lab 5), taken from the system's science deposit into the
## fleet's global science store. Science is lab-only — harvesters never
## collect it. A system with 0 science (or no science deposit) yields
## nothing. The world applies it at end of turn (world._harvest_science).
func science_per_turn() -> int:
	return stat("SCIENCE_PER_TURN")
