# map_applier.gd
# Generates the galaxy, paints one tile per system onto hex_map_layer, and
# tracks what the player has visited and can see (fog of war).
extends Node  # Must extend Node for @export

## Emitted the first time the player enters a system's hex.
signal system_visited(system: Dictionary)

## Emitted after the player's sight changes (update_sight()).
signal sight_changed

const TILE_EMPTY = Vector2i(5, 0)
const TILE_STAR_SYSTEM = Vector2i(3, 0)
const TILE_NEBULA = Vector2i(0, 0)
const TILE_ASTEROID_FIELD = Vector2i(4, 0)

const SOURCE_ICONS = 0  # Source ID for the icon sprite sheet

## How far the player can see, in hexes.
const SIGHT_RADIUS := 3

## Fog of war for one hex: never seen, seen before (remembered), or in sight now.
enum Fog { UNSEEN, SEEN, VISIBLE }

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

## Per-cell state for the map shader (world.gdshader): one RGBA8 pixel per
## map cell. R = 1.0 where visited; G = fog (0 unseen, 0.5 seen, 1 visible).
## Pixel (0, 0) is map cell cell_state_origin.
var cell_state_image: Image
var cell_state_texture: ImageTexture
var cell_state_origin := Vector2i.ZERO

## Axial positions currently in the player's sight.
var _visible_axials := {}


func _ready() -> void:
	if not hex_map_layer:
		push_error("hex_map_layer not assigned in inspector!")
		return
	generate_and_apply(galaxy_seed)
	sync_background_clip()
	sync_map_shader()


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


## Gives the map shader (world.gdshader) the per-cell state texture, so it can
## draw fog of war and green outlines on visited tiles.
func sync_map_shader() -> void:
	var mat := hex_map_layer.material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter("cell_state", cell_state_texture)
	mat.set_shader_parameter("cell_state_origin", cell_state_origin)
	mat.set_shader_parameter("layer_origin", hex_map_layer.global_position)


func generate_and_apply(seed_value: int) -> void:
	galaxy_data = generator.generate_galaxy(seed_value)
	var systems: Dictionary = galaxy_data["systems"]
	for axial in systems:
		apply_system_to_tile(HexCoords.axial_to_tile(axial), systems[axial])
	_build_cell_state()


func _build_cell_state() -> void:
	var systems: Dictionary = galaxy_data["systems"]
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := -lo
	for axial in systems:
		var tile := HexCoords.axial_to_tile(axial)
		lo = Vector2i(mini(lo.x, tile.x), mini(lo.y, tile.y))
		hi = Vector2i(maxi(hi.x, tile.x), maxi(hi.y, tile.y))
	cell_state_origin = lo
	var size := hi - lo + Vector2i.ONE
	cell_state_image = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	_visible_axials = {}
	for axial in systems:
		_write_cell_state(axial)
	cell_state_texture = ImageTexture.create_from_image(cell_state_image)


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
	var changed := _visible_axials.keys()
	_visible_axials = {}
	for tile in center_tiles:
		for axial in HexCoords.cells_around(HexCoords.tile_to_axial(tile), SIGHT_RADIUS):
			if systems.has(axial):
				_visible_axials[axial] = true
				systems[axial].explored = true
				changed.append(axial)
	for axial in changed:
		_write_cell_state(axial)
	cell_state_texture.update(cell_state_image)
	sight_changed.emit()


func _write_cell_state(axial: Vector2i) -> void:
	var system: Dictionary = galaxy_data["systems"][axial]
	var fog := 0.0
	match fog_at_axial(axial):
		Fog.SEEN:
			fog = 0.5
		Fog.VISIBLE:
			fog = 1.0
	var visited := 1.0 if system.visited else 0.0
	cell_state_image.set_pixelv(HexCoords.axial_to_tile(axial) - cell_state_origin, Color(visited, fog, 0.0, 1.0))


## The state the map shader sees for a cell: [visited, fog]. For tests.
func cell_state_on_map(tile: Vector2i) -> Array:
	var p := tile - cell_state_origin
	if p.x < 0 or p.y < 0 or p.x >= cell_state_image.get_width() or p.y >= cell_state_image.get_height():
		return [false, Fog.UNSEEN]
	var c := cell_state_image.get_pixelv(p)
	var fog: Fog = Fog.UNSEEN
	if c.g > 0.75:
		fog = Fog.VISIBLE
	elif c.g > 0.25:
		fog = Fog.SEEN
	return [c.r > 0.5, fog]


func apply_system_to_tile(tile: Vector2i, system_data: Dictionary) -> void:
	hex_map_layer.set_cell(tile, SOURCE_ICONS, get_tile_for_type(system_data.get("type")))


func get_tile_for_type(type) -> Vector2i:
	return TILE_FOR_TYPE.get(type, TILE_EMPTY)


## Looks up a system by TileMapLayer cell (as clicked or walked on).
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
		_write_cell_state(HexCoords.tile_to_axial(tile))
		cell_state_texture.update(cell_state_image)
		system_visited.emit(system)
	return system
