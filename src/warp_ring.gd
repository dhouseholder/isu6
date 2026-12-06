class_name WarpRing
extends Node2D

## One expanding warp flash ring: a circle outline whose radius grows while
## its alpha falls, drawn fresh every frame by _draw. Spawned by
## World._spawn_warp_ring at the departure and arrival hexes of a warp
## (see World._animate_warp); its tween frees the ring when the fade-out
## finishes. Purely visual: no gameplay state, no assets — the arc is drawn
## from code.


## Current circle radius in px. Tweened by the spawner (World grows it from
## WARP_RING_START_RADIUS to WARP_RING_END_RADIUS).
var radius := 8.0
## Current ring alpha. Tweened by the spawner down to 0 as the ring expands.
var alpha := 1.0

const COLOR := Color(1.0, 0.78, 0.3)  # gold, like the engine trail's nozzle
const THICKNESS := 3.0
const SEGMENTS := 64


func _draw() -> void:
	if alpha <= 0.0:
		return
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, SEGMENTS,
		Color(COLOR.r, COLOR.g, COLOR.b, alpha), THICKNESS, true)
