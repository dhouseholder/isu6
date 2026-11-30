# map_applier.gd
# Generates the galaxy and paints one tile per system onto hex_map_layer.
extends Node  # Must extend Node for @export

## Emitted the first time the player enters a system's hex.
signal system_visited(system: Dictionary)

const TILE_EMPTY = Vector2i(5, 0)
const TILE_STAR_SYSTEM = Vector2i(3, 0)
const TILE_NEBULA = Vector2i(0, 0)
const TILE_ASTEROID_FIELD = Vector2i(4, 0)

const SOURCE_ICONS = 0  # Source ID for the icon sprite sheet

const TILE_FOR_TYPE := {
	GalaxyGenerator.SystemType.EMPTY: TILE_EMPTY,
	GalaxyGenerator.SystemType.STAR_SYSTEM: TILE_STAR_SYSTEM,
	GalaxyGenerator.SystemType.NEBULA: TILE_NEBULA,
	GalaxyGenerator.SystemType.ASTEROID_FIELD: TILE_ASTEROID_FIELD,
}

@export var hex_map_layer: TileMapLayer
@export var galaxy_seed: int = 42

var generator := GalaxyGenerator.new()
var galaxy_data: Dictionary = {}

## Visited state for the map shader: one R8 pixel per map cell, 1.0 where the
## player has visited. Pixel (0, 0) is map cell visited_origin.
var visited_image: Image
var visited_texture: ImageTexture
var visited_origin := Vector2i.ZERO


func _ready() -> void:
	if not hex_map_layer:
		push_error("hex_map_layer not assigned in inspector!")
		return
	generate_and_apply(galaxy_seed)
	sync_background_clip()
	sync_visited_outline()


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
	mat.set_shader_parameter("galaxy_radius", float(GalaxyGenerator.HEX_RADIUS))


## Gives the map shader (world.gdshader) the visited texture, so visited
## tiles get a green outline.
func sync_visited_outline() -> void:
	var mat := hex_map_layer.material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter("visited_tiles", visited_texture)
	mat.set_shader_parameter("visited_tiles_origin", visited_origin)
	mat.set_shader_parameter("layer_origin", hex_map_layer.global_position)


func generate_and_apply(seed_value: int) -> void:
	galaxy_data = generator.generate_galaxy(seed_value)
	var systems: Dictionary = galaxy_data["systems"]
	for axial in systems:
		apply_system_to_tile(HexCoords.axial_to_tile(axial), systems[axial])
	_build_visited_map()


func _build_visited_map() -> void:
	var systems: Dictionary = galaxy_data["systems"]
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := -lo
	for axial in systems:
		var tile := HexCoords.axial_to_tile(axial)
		lo = Vector2i(mini(lo.x, tile.x), mini(lo.y, tile.y))
		hi = Vector2i(maxi(hi.x, tile.x), maxi(hi.y, tile.y))
	visited_origin = lo
	var size := hi - lo + Vector2i.ONE
	visited_image = Image.create_empty(size.x, size.y, false, Image.FORMAT_R8)
	for axial in systems:
		if systems[axial].visited:
			_set_visited_pixel(HexCoords.axial_to_tile(axial))
	visited_texture = ImageTexture.create_from_image(visited_image)


func _set_visited_pixel(tile: Vector2i) -> void:
	visited_image.set_pixelv(tile - visited_origin, Color(1, 0, 0))


## True if the visited texture marks this map cell (what the shader sees).
func is_marked_on_map(tile: Vector2i) -> bool:
	var p := tile - visited_origin
	if p.x < 0 or p.y < 0 or p.x >= visited_image.get_width() or p.y >= visited_image.get_height():
		return false
	return visited_image.get_pixelv(p).r > 0.5


func apply_system_to_tile(tile: Vector2i, system_data: Dictionary) -> void:
	hex_map_layer.set_cell(tile, SOURCE_ICONS, get_tile_for_type(system_data.get("type")))


func get_tile_for_type(type) -> Vector2i:
	return TILE_FOR_TYPE.get(type, TILE_EMPTY)


## Looks up a system by TileMapLayer cell (as clicked or walked on).
func get_system_at(tile: Vector2i):
	var systems: Dictionary = galaxy_data.get("systems", {})
	return systems.get(HexCoords.tile_to_axial(tile))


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
		_set_visited_pixel(tile)
		visited_texture.update(visited_image)
		system_visited.emit(system)
	return system
