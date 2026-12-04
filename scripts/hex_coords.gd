# hex_coords.gd
# Hex grid math shared by the generator and the map.
#
# The galaxy uses axial coordinates (q, r). The TileMapLayer's TileSet is
# flat-top hexagons with vertical offset and stacked layout, where Godot shifts
# odd columns down half a cell: "odd-q" offset coordinates. Convert at the
# boundary with axial_to_tile() and tile_to_axial().
# background.gdshader repeats the pixel-to-hex part of this math in GLSL.
class_name HexCoords
extends RefCounted


## The six axial neighbor directions, in a fixed order. Anything that
## enumerates neighbors (pathfinding, tests) iterates in this order so its
## results stay deterministic.
const HEX_DIRS: Array[Vector2i] = [
	Vector2i(1, 0),
	Vector2i(1, -1),
	Vector2i(0, -1),
	Vector2i(-1, 0),
	Vector2i(-1, 1),
	Vector2i(0, 1),
]


## Number of hex steps between two axial positions.
static func distance(a: Vector2i, b: Vector2i) -> int:
	var dq := a.x - b.x
	var dr := a.y - b.y
	return maxi(maxi(absi(dq), absi(dr)), absi(dq + dr))


## Every axial position within radius of (0, 0), q-major then r.
## Callers that consume random numbers per hex rely on this order.
static func cells_in_radius(radius: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for q in range(-radius, radius + 1):
		for r in range(-radius, radius + 1):
			var cell := Vector2i(q, r)
			if distance(Vector2i.ZERO, cell) <= radius:
				cells.append(cell)
	return cells


## Every axial position within radius of center, in the same order as
## cells_in_radius().
static func cells_around(center: Vector2i, radius: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for offset in cells_in_radius(radius):
		cells.append(center + offset)
	return cells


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
