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


## The grid-relative center of a map tile (flat-top hexes, odd-q stacked:
## odd columns shifted down half a tile), the exact layout the old
## TileMapLayer used with 48x48 tiles (columns 3/4 of a tile apart).
static func tile_center(tile: Vector2i, tile_size: Vector2) -> Vector2:
	return Vector2(
		0.75 * tile_size.x * tile.x + tile_size.x * 0.5,
		tile_size.y * (tile.y + 0.5 * (tile.x & 1)) + tile_size.y * 0.5
	)


## The tile whose hex contains the given grid-relative position. The nearest
## center wins: the hex lattice's Voronoi regions are the hexes themselves,
## so a small candidate window around the column/row estimate is exact.
static func tile_at_point(pos: Vector2, tile_size: Vector2) -> Vector2i:
	var est_col := int(floor((pos.x - tile_size.x * 0.5) / (tile_size.x * 0.75) + 0.5))
	var best := Vector2i.ZERO
	var best_dist := INF
	for c in range(est_col - 2, est_col + 3):
		var row_shift := tile_size.y * 0.5 * (c & 1)
		var est_row := int(floor((pos.y - tile_size.y * 0.5 - row_shift) / tile_size.y + 0.5))
		for r in range(est_row - 2, est_row + 3):
			var tile := Vector2i(c, r)
			var d := (tile_center(tile, tile_size) - pos).length_squared()
			if d < best_dist:
				best_dist = d
				best = tile
	return best


## The six vertices of the flat-top hex centered at `center`, the stretched
## hex Godot draws in a tile_size-wide tile (points at the left/right, flat
## top/bottom edges).
static func hex_points(center: Vector2, tile_size: Vector2) -> PackedVector2Array:
	var hw := tile_size.x * 0.5
	var hh := tile_size.y * 0.5
	return PackedVector2Array([
		center + Vector2(hw, 0),
		center + Vector2(hw * 0.5, -hh),
		center + Vector2(-hw * 0.5, -hh),
		center + Vector2(-hw, 0),
		center + Vector2(-hw * 0.5, hh),
		center + Vector2(hw * 0.5, hh),
	])
