# pathfinding.gd
# Shortest paths over the axial hex grid. Pure and static: passability is
# injected as a callable, so this has no scene access and is unit-testable.
# Every hop costs one, so breadth-first search finds a shortest path (in hex
# steps) whenever one exists.
class_name Pathfinder
extends RefCounted


## Breadth-first search from start to goal, both axial positions.
## is_passable(axial) decides which hexes the ship may enter; the goal must
## pass it, the start is used as-is (the ship stands there).
## Returns [start, ..., goal] — one hex per step — [start] when start == goal,
## and null when the goal is impassable or no route exists. Neighbor order is
## the fixed HexCoords.HEX_DIRS order, so repeated calls return the same path.
static func find_path(start: Vector2i, goal: Vector2i, is_passable: Callable):
	if not is_passable.call(goal):
		return null
	if start == goal:
		return [start]
	var came_from := {start: null}
	var frontier: Array[Vector2i] = [start]
	while not frontier.is_empty():
		var next_frontier: Array[Vector2i] = []
		for cell in frontier:
			for dir in HexCoords.HEX_DIRS:
				var neighbor := cell + dir
				if came_from.has(neighbor) or not is_passable.call(neighbor):
					continue
				came_from[neighbor] = cell
				if neighbor == goal:
					return _reconstruct(came_from, start, goal)
				next_frontier.append(neighbor)
		frontier = next_frontier
	return null


## Walks came_from back from goal to start and returns the path forward.
static func _reconstruct(came_from: Dictionary, start: Vector2i, goal: Vector2i) -> Array:
	var path: Array[Vector2i] = [goal]
	var cell := goal
	while cell != start:
		cell = came_from[cell]
		path.append(cell)
	path.reverse()
	return path
