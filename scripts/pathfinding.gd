# pathfinding.gd
# Shortest paths over the axial hex grid. Pure and deterministic: no scene
# access (passability is injected as a callable), no randomness, and
# neighbors are always visited in the fixed order of HexCoords.HEX_DIRS, so
# the same inputs always give the same path.
class_name Pathfinder
extends RefCounted


## Breadth-first search of the shortest path from start to goal. Every hop
## costs 1, so BFS is provably shortest here. is_passable decides which cells
## the ship may occupy (the start itself is never checked).
## Returns [start, ..., goal], [start] when start == goal, or null if the
## goal fails is_passable or no route exists. (No return type annotation:
## the result is either an Array or null.)
static func find_path(start: Vector2i, goal: Vector2i, is_passable: Callable):
	if not is_passable.call(goal):
		return null
	if start == goal:
		return [start]
	var came_from := {}
	var visited := {start: true}
	var frontier: Array[Vector2i] = [start]
	while not frontier.is_empty():
		var current: Vector2i = frontier.pop_front()
		for dir in HexCoords.HEX_DIRS:
			var next := current + dir
			if visited.has(next):
				continue
			if not is_passable.call(next):
				continue
			visited[next] = true
			came_from[next] = current
			if next == goal:
				return _build_path(came_from, start, goal)
			frontier.append(next)
	return null


## Rebuilds the path by walking came_from backwards from the goal to the start.
static func _build_path(came_from: Dictionary, start: Vector2i, goal: Vector2i) -> Array:
	var path: Array = [goal]
	var current := goal
	while current != start:
		current = came_from[current]
		path.append(current)
	path.reverse()
	return path
