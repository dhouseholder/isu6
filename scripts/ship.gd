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
## the world owns the hull_type-to-scene table, so the Ship never touches
## scene resources.
var hull_type: StringName = &"cruiser"


func _init(p_id: int, p_name: String, p_hex: Vector2i, p_fuel: int = 200, p_hull_type: StringName = &"cruiser", p_galaxy_id: int = 0) -> void:
	id = p_id
	name = p_name
	hex = p_hex
	galaxy_id = p_galaxy_id
	fuel = p_fuel
	hull_type = p_hull_type
