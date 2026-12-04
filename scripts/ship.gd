# ship.gd
# One ship of the fleet. Pure data: no scene, no RNG. The world owns the
# roster and the node drawn for each ship.
class_name Ship
extends RefCounted

var id: int
var name: String
## The ship's hex, in tile coordinates (the space the map layer and
## standing orders already use).
var hex: Vector2i
var fuel: int
## Standing order: the tile hex this ship is travelling to, or null.
var standing_order: Variant = null


func _init(p_id: int, p_name: String, p_hex: Vector2i, p_fuel: int = 200) -> void:
	id = p_id
	name = p_name
	hex = p_hex
	fuel = p_fuel
