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
	sync_background_clip()


## Points the background shader's galaxy clip at the real tile layer, so the
## background only shows inside the galaxy hexes.
func sync_background_clip() -> void:
	var background := get_node_or_null("background") as CanvasItem
	if background == null or not (background.material is ShaderMaterial):
		return
	var mat := background.material as ShaderMaterial
	mat.set_shader_parameter("clip_to_galaxy", true)
	mat.set_shader_parameter("layer_origin", hex_map_layer.global_position)
	mat.set_shader_parameter("tile_size", Vector2(hex_map_layer.tile_set.tile_size))
	mat.set_shader_parameter("galaxy_radius", float(Gen.HEX_RADIUS))


func generate_and_apply(seed_value: int) -> void:
	galaxy_data = generator.generate_galaxy(seed_value)
	var systems: Dictionary = galaxy_data["systems"]
	for axial in systems:
		apply_system_to_tile(axial_to_tile(axial), systems[axial])


func apply_system_to_tile(tile: Vector2i, system_data: Dictionary) -> void:
	hex_map_layer.set_cell(tile, SOURCE_ICONS, get_tile_for_type(system_data.get("type")))


func get_tile_for_type(type) -> Vector2i:
	return TILE_FOR_TYPE.get(type, TILE_EMPTY)


## Looks up a system by TileMapLayer cell (as clicked or walked on).
func get_system_at(tile: Vector2i):
	var systems: Dictionary = galaxy_data.get("systems", {})
	return systems.get(tile_to_axial(tile))


# Coordinate conversion. The generator works in axial hex coordinates (q, r).
# The TileSet is flat-top hexagons with vertical offset and stacked layout,
# where Godot shifts odd columns down half a cell: "odd-q" offset coordinates.
# (q - (q & 1)) is always even, so the integer division below is exact,
# including for negative columns.

@warning_ignore("integer_division")
static func axial_to_tile(axial: Vector2i) -> Vector2i:
	var q := axial.x
	return Vector2i(q, axial.y + (q - (q & 1)) / 2)


@warning_ignore("integer_division")
static func tile_to_axial(tile: Vector2i) -> Vector2i:
	var col := tile.x
	return Vector2i(col, tile.y - (col - (col & 1)) / 2)
