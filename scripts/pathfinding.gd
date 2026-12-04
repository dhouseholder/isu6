# pathfinding.gd
# Pure BFS pathfinding over the axial hex grid. Kept free of scene access
# (passability is injected as a callable) so it can be unit-tested directly.
class_name Pathfinder
extends RefCounted


## Finds a shortest path from start to goal, inclusive, or null if no route
## exists. Every hop costs one, so BFS is provably shortest here. Neighbors
## are visited in the fixed order of HexCoords.HEX_DIRS, so the same inputs
## always give the same path.
##
## is_passable(axial) decides which hexes the ship may occupy. The goal must
## pass; the start is assumed passable (the ship is standing on it). Every
## returned cell (including the goal) passes is_passable. The return type is
## Variant because there is no route (null) as well as Array.
static func find_path(start: Vector2i, goal: Vector2i, is_passable: Callable) -> Variant:
	if not is_passable.call(goal):
		return null
	if start == goal:
		return [start]
	var queue: Array[Vector2i] = [start]
	var came_from := {start: null}
	while not queue.is_empty():
		var current: Vector2i = queue.pop_front()
		for dir in HexCoords.HEX_DIRS:
			var next := current + dir
			if next in came_from:
				continue
			if not is_passable.call(next):
				continue
			came_from[next] = current
			if next == goal:
				return _build_path(came_from, start, goal)
			queue.append(next)
	return null


static func _build_path(came_from: Dictionary, start: Vector2i, goal: Vector2i) -> Array:
	var path: Array[Vector2i] = [goal]
	var node := goal
	while node != start:
		node = came_from[node]
		path.push_front(node)
	return path
