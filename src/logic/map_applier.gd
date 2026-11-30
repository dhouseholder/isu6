# map_applier.gd
# Generates the galaxy and paints one tile per system onto hex_map_layer.
extends Node  # Must extend Node for @export

const Gen := preload("res://scripts/galaxy_generator.gd")

const TILE_EMPTY = Vector2i(5, 0)
const TILE_STAR_SYSTEM = Vector2i(3, 0)
const TILE_NEBULA = Vector2i(0, 0)
const TILE_ASTEROID_FIELD = Vector2i(4, 0)

const SOURCE_ICONS = 0  # Source ID for the icon sprite sheet

const TILE_FOR_TYPE := {
	Gen.SystemType.EMPTY: TILE_EMPTY,
	Gen.SystemType.STAR_SYSTEM: TILE_STAR_SYSTEM,
	Gen.SystemType.NEBULA: TILE_NEBULA,
	Gen.SystemType.ASTEROID_FIELD: TILE_ASTEROID_FIELD,
}

@export var hex_map_layer: TileMapLayer
@export var galaxy_seed: int = 42

var generator = Gen.new()
var galaxy_data: Dictionary = {}


func _ready() -> void:
	if not hex_map_layer:
		push_error("hex_map_layer not assigned in inspector!")
		return
	generate_and_apply(galaxy_seed)


func generate_and_apply(seed_value: int) -> void:
	galaxy_data = generator.generate_galaxy(seed_value)
	var systems: Dictionary = galaxy_data["systems"]
	for pos in systems:
		apply_system_to_tile(pos, systems[pos])


func apply_system_to_tile(pos: Vector2i, system_data: Dictionary) -> void:
	hex_map_layer.set_cell(pos, SOURCE_ICONS, get_tile_for_type(system_data.get("type")))


func get_tile_for_type(type) -> Vector2i:
	return TILE_FOR_TYPE.get(type, TILE_EMPTY)


func get_system_at(pos):
	var systems: Dictionary = galaxy_data.get("systems", {})
	return systems.get(pos)
