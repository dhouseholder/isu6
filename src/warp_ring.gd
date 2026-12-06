class_name WarpRing
extends Node2D

## One warp flash ring: a blue circle outline that either collapses from the
## edges of the tile down to nothing (departure) or expands from nothing out
## to the tile's edges (arrival), in both cases while its alpha falls, drawn
## fresh every frame by _draw. Spawned by World._spawn_warp_ring at the
## departure and arrival hexes of a warp (see World._animate_warp and
## World._land_warp_swap); its tween frees the ring when the animation
## finishes. Purely visual: no gameplay state, no assets — the arc is drawn
## from code.


## Current circle radius in px. Tweened by the spawner (World moves it
## between zero and WARP_RING_TILE_RADIUS, collapsing or expanding).
var radius := 24.0
## Current ring alpha. Tweened by the spawner down to 0 as the ring collapses.
var alpha := 1.0

const COLOR := Color(0.35, 0.7, 1.0)  # bright blue, brighter than the route highlight
const THICKNESS := 3.0
const SEGMENTS := 64


func _process(_delta: float) -> void:
	# The tween drives radius and alpha, but the engine has no knowledge of
	# plain script variables: without a redraw request the ring is drawn once
	# when it enters the tree and stays frozen at its start radius until it
	# is freed. Redrawing every frame keeps the collapse visible; it is
	# self-limiting because the ring only lives for the collapse (~1 s) and
	# its tween frees it at the end.
	queue_redraw()


func _draw() -> void:
	if alpha <= 0.0:
		return
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, SEGMENTS,
		Color(COLOR.r, COLOR.g, COLOR.b, alpha), THICKNESS, true)
