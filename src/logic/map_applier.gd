# map_applier.gd
# Generates the galaxy and tracks what the player has visited and can see
# (fog of war). The HexMap node renders it.
extends Node  # Must extend Node for @export

## Emitted the first time the player enters a system's hex.
signal system_visited(system: Dictionary)

## Emitted after the player's sight changes (update_sight()).
signal sight_changed

## How far the player can see, in hexes.
const SIGHT_RADIUS := 3

## Fog of war for one hex: never seen, seen before (remembered), or in sight now.
enum Fog { UNSEEN, SEEN, VISIBLE }

## The hex grid's world position and tile size (the HexMap's): the
## background shader's galaxy clip reads them from here.
const MAP_ORIGIN := Vector2(0, -1)
const TILE_SIZE := Vector2(48, 48)

@export var galaxy_seed: int = 42

var generator := GalaxyGenerator.new()
var galaxy_data: Dictionary = {}

## Axial positions currently in the player's sight.
var _visible_axials := {}


func _ready() -> void:
	generate_and_apply(galaxy_seed)
	sync_background_clip()


## Points the background shader's galaxy clip at the hex grid, so the
## background only shows inside the galaxy hexes.
func sync_background_clip() -> void:
	var background := get_node_or_null("background") as CanvasItem
	if background == null or not (background.material is ShaderMaterial):
		return
	var mat := background.material as ShaderMaterial
	mat.set_shader_parameter("clip_to_galaxy", true)
	mat.set_shader_parameter("layer_origin", MAP_ORIGIN)
	mat.set_shader_parameter("tile_size", TILE_SIZE)
	mat.set_shader_parameter("galaxy_radius", float(GalaxyGenerator.HEX_RADIUS))


func generate_and_apply(seed_value: int) -> void:
	galaxy_data = generator.generate_galaxy(seed_value)
	_visible_axials = {}


## Fog of war for an axial position, from the system's flags and current sight.
func fog_at_axial(axial: Vector2i) -> Fog:
	if _visible_axials.has(axial):
		return Fog.VISIBLE
	var system = galaxy_data.get("systems", {}).get(axial)
	if system != null and system.explored:
		return Fog.SEEN
	return Fog.UNSEEN


## Fog of war for a map cell (as clicked or walked on).
func fog_at(tile: Vector2i) -> Fog:
	return fog_at_axial(HexCoords.tile_to_axial(tile))


## True if the map cell is in the player's sight right now.
func is_in_sight(tile: Vector2i) -> bool:
	return fog_at(tile) == Fog.VISIBLE


## One-center sight, as before: delegates to the fleet version.
func update_sight(center_tile: Vector2i) -> void:
	update_fleet_sight([center_tile])


## Recomputes what the fleet can see: hexes within SIGHT_RADIUS of any of the
## given map cells become visible and explored (remembered from then on);
## hexes that drop out of range stay seen. Emits sight_changed once.
func update_fleet_sight(center_tiles: Array) -> void:
	var systems: Dictionary = galaxy_data["systems"]
	_visible_axials = {}
	for tile in center_tiles:
		for axial in HexCoords.cells_around(HexCoords.tile_to_axial(tile), SIGHT_RADIUS):
			if systems.has(axial):
				_visible_axials[axial] = true
				systems[axial].explored = true
	sight_changed.emit()


## Looks up a system by map cell (as clicked or walked on).
func get_system_at(tile: Vector2i):
	var systems: Dictionary = galaxy_data.get("systems", {})
	return systems.get(HexCoords.tile_to_axial(tile))


## True if the ship may occupy the axial position: it holds a system and the
## system is not an asteroid field. Empty space, star systems and nebulae
## are all passable; off-galaxy positions are not.
func is_passable_axial(axial: Vector2i) -> bool:
	var system = galaxy_data.get("systems", {}).get(axial)
	if system == null:
		return false
	return system.type != GalaxyGenerator.SystemType.ASTEROID_FIELD


## Marks the system at a tile as visited (and explored: being there explores
## it). Emits system_visited the first time. Returns the system, or null if
## the tile has none.
func mark_visited(tile: Vector2i):
	var system = get_system_at(tile)
	if system == null:
		return null
	if not system.visited:
		system.visited = true
		system.explored = true
		system_visited.emit(system)
	return system
