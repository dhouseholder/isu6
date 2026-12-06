# map_applier.gd
# Generates the galaxies and tracks what the player has visited and can see
# (fog of war). The HexMap node renders it.
extends Node  # Must extend Node for @export

## Emitted the first time the player enters a system's hex.
signal system_visited(system: Dictionary)

## Emitted after the player's sight changes (update_sight()).
signal sight_changed

## Emitted when the active galaxy changes (set_active_galaxy()).
signal active_galaxy_changed(galaxy_id: int)

## Fog of war for one hex: never seen, seen before (remembered), or in sight now.
enum Fog { UNSEEN, SEEN, VISIBLE }

## The hex grid's world position and tile size (the HexMap's): the
## background shader's galaxy clip reads them from here.
const MAP_ORIGIN := Vector2(0, -1)
const TILE_SIZE := Vector2(48, 48)

@export var galaxy_seed: int = 42

## How many galaxies generate_and_apply() generates and holds (ids 0..N-1).
## More can be generated on demand at runtime with ensure_galaxy().
@export var galaxy_count: int = 2

var generator := GalaxyGenerator.new()

## The generated galaxies keyed by id. Each record is the generator's output
## (systems, seed, galaxy_id) plus display metadata: "id" (int) and "name"
## (String; 1-based, so id 0 is "Galaxy 1").
var galaxies: Dictionary = {}

## The galaxy that is "current": sight queries without an explicit galaxy id
## read it. The world sets it to the focus ship's galaxy whenever the
## selection changes (select_ship), so it follows the player's focus.
var active_galaxy_id: int = 0

## Axial positions currently in sight, keyed by galaxy id:
## {galaxy_id: {axial: true}}.
var _visible_axials := {}


func _ready() -> void:
	generate_and_apply(galaxy_seed)
	sync_background_clip()


## Data of the active galaxy (empty until one is generated). Returned by
## reference: callers read and mutate its systems through it.
var galaxy_data: Dictionary:
	get:
		return galaxies.get(active_galaxy_id, {})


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


## Generates and holds every galaxy (ids 0..galaxy_count-1) from one game
## seed: galaxy 0 uses the seed unchanged (so its generation, and the golden
## snapshot, stay as they were), the others derive their own seed with
## GalaxyGenerator.seed_for_galaxy(). Resets sight and makes galaxy 0 active.
func generate_and_apply(seed_value: int) -> void:
	galaxies = {}
	_visible_axials = {}
	for galaxy_id in galaxy_count:
		ensure_galaxy(galaxy_id)
	active_galaxy_id = 0


## Generates and holds the galaxy with `galaxy_id` if it does not exist yet —
## the on-demand path a future warp mechanic uses to open new galaxies at
## runtime. Idempotent: an existing galaxy is returned untouched. The seed is
## derived with GalaxyGenerator.seed_for_galaxy() from the manager's own
## `galaxy_seed`, so the same id always generates the same galaxy. Returns
## false for negative ids (ids are 0..N); the galaxy is not made active.
func ensure_galaxy(galaxy_id: int) -> bool:
	if galaxy_id < 0:
		return false
	if has_galaxy(galaxy_id):
		return true
	var derived_seed: int = GalaxyGenerator.seed_for_galaxy(galaxy_seed, galaxy_id)
	var galaxy: Dictionary = generator.generate_galaxy(derived_seed, galaxy_id)
	galaxy["id"] = galaxy_id
	galaxy["name"] = "Galaxy %d" % (galaxy_id + 1)
	galaxies[galaxy_id] = galaxy
	return true


## True once a galaxy with this id has been generated.
func has_galaxy(galaxy_id: int) -> bool:
	return galaxies.has(galaxy_id)


## A galaxy's display name ("Galaxy 1" for id 0), "" if it does not exist.
func galaxy_name(galaxy_id: int) -> String:
	return galaxies.get(galaxy_id, {}).get("name", "")


## A galaxy's own seed, -1 if it does not exist.
func galaxy_seed_of(galaxy_id: int) -> int:
	return galaxies.get(galaxy_id, {}).get("seed", -1)


## Makes another generated galaxy the active one. No-op if it does not exist
## or already is active. Emits active_galaxy_changed, then sight_changed
## (sight queries now default to the new galaxy).
func set_active_galaxy(galaxy_id: int) -> void:
	if galaxy_id == active_galaxy_id or not has_galaxy(galaxy_id):
		return
	active_galaxy_id = galaxy_id
	active_galaxy_changed.emit(galaxy_id)
	sight_changed.emit()


## Fog of war for an axial position, from the system's flags and current
## sight. galaxy_id -1 (the default) means the active galaxy.
func fog_at_axial(axial: Vector2i, galaxy_id: int = -1) -> Fog:
	var gid: int = _gid(galaxy_id)
	if _visible_axials.get(gid, {}).has(axial):
		return Fog.VISIBLE
	var system = galaxies.get(gid, {}).get("systems", {}).get(axial)
	if system != null and system.explored:
		return Fog.SEEN
	return Fog.UNSEEN


## Fog of war for a map cell (as clicked or walked on).
func fog_at(tile: Vector2i, galaxy_id: int = -1) -> Fog:
	return fog_at_axial(HexCoords.tile_to_axial(tile), galaxy_id)


## True if the map cell is in the player's sight right now.
func is_in_sight(tile: Vector2i, galaxy_id: int = -1) -> bool:
	return fog_at(tile, galaxy_id) == Fog.VISIBLE


## One-center sight for the active galaxy, at the default radius of 1:
## delegates to the fleet version.
func update_sight(center_tile: Vector2i) -> void:
	update_fleet_sight([{"galaxy_id": active_galaxy_id, "tile": center_tile}])


## Recomputes what the fleet can see: `centers` holds one
## {"galaxy_id": int, "tile": Vector2i, "radius": int} per ship — the hex it is
## in and how far it can see (a ship's sight radius comes from its sensors).
## Hexes within a center's radius of it become visible and explored (remembered
## from then on) in that center's galaxy; hexes that drop out of range stay
## seen. A missing or invalid radius defaults to 1, and any radius is clamped
## to a minimum of 1. A galaxy with no center has no visible hexes but keeps
## its explored memory. Centers in galaxies that do not exist are ignored.
## Emits sight_changed once.
func update_fleet_sight(centers: Array) -> void:
	for galaxy_id in galaxies:
		_visible_axials[galaxy_id] = {}
	for center in centers:
		var galaxy_id: int = center.get("galaxy_id", -1)
		if not galaxies.has(galaxy_id):
			continue
		var systems: Dictionary = galaxies[galaxy_id]["systems"]
		var sight: Dictionary = _visible_axials[galaxy_id]
		var radius: int = 1
		var radius_raw: Variant = center.get("radius", 1)
		if radius_raw is int or radius_raw is float:
			radius = max(1, int(radius_raw))
		for axial in HexCoords.cells_around(HexCoords.tile_to_axial(center["tile"]), radius):
			if systems.has(axial):
				sight[axial] = true
				systems[axial].explored = true
	sight_changed.emit()


## Marks the sight discs swept along a move explored in the given galaxy
## (-1 = active): every hex within `radius` of each step of `path` becomes
## explored (remembered, but not visible). Used so a ship reveals what it
## flies past, not just where it ends up. Emits nothing — the caller ends
## the turn with update_fleet_sight(), which emits sight_changed once.
## `path` is in tile coordinates (start tile first, destination last).
func mark_swept(path: Array, radius: int, galaxy_id: int = -1) -> void:
	var gid: int = _gid(galaxy_id)
	if not galaxies.has(gid):
		return
	var systems: Dictionary = galaxies[gid]["systems"]
	var r: int = max(1, radius)
	for tile in path:
		for axial in HexCoords.cells_around(HexCoords.tile_to_axial(tile), r):
			if systems.has(axial):
				systems[axial].explored = true


## Looks up a system by map cell (as clicked or walked on), in the given
## galaxy (-1 = active). Null if the cell has no system there.
func get_system_at(tile: Vector2i, galaxy_id: int = -1):
	var systems: Dictionary = galaxies.get(_gid(galaxy_id), {}).get("systems", {})
	return systems.get(HexCoords.tile_to_axial(tile))


## True if the ship may occupy the axial position: it holds a system and the
## system is not an asteroid field. Empty space, star systems and nebulae
## are all passable; off-galaxy positions are not.
func is_passable_axial(axial: Vector2i, galaxy_id: int = -1) -> bool:
	var system = galaxies.get(_gid(galaxy_id), {}).get("systems", {}).get(axial)
	if system == null:
		return false
	return system.type != GalaxyGenerator.SystemType.ASTEROID_FIELD


## Marks the system at a tile as visited (and explored: being there explores
## it), in the given galaxy (-1 = active). Emits system_visited the first
## time. Returns the system, or null if the tile has none.
func mark_visited(tile: Vector2i, galaxy_id: int = -1):
	var system = get_system_at(tile, galaxy_id)
	if system == null:
		return null
	if not system.visited:
		system.visited = true
		system.explored = true
		system_visited.emit(system)
	return system


## Resolves -1 (the default on queries) to the active galaxy's id.
func _gid(galaxy_id: int) -> int:
	return active_galaxy_id if galaxy_id == -1 else galaxy_id
