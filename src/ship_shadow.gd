# ship_shadow.gd
# The ship's fake drop shadow. The holo-table map is unlit by design, so a
# real 2D shadow cannot land on it; instead a dark copy of the hull
# silhouette is drawn offset away from the sun (top-left), beneath the mesh.
class_name ShipShadow
extends Node2D

## The hull outline the mesh is built from (bow at -y), shared with
## ship_mesh.gd. (Instance-level: packed arrays are not constant
## expressions.)
var HULL_OUTLINE: PackedVector2Array = PackedVector2Array([
	Vector2(0, -22), Vector2(10, -10), Vector2(11, 4), Vector2(8, 14),
	Vector2(6, 20), Vector2(-6, 20), Vector2(-8, 14), Vector2(-11, 4),
	Vector2(-10, -10),
])

## World-space offset, pointing away from the sun in the top-left.
const SHADOW_OFFSET := Vector2(6, 5)
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.35)

var _cruiser: Node2D = null


func _ready() -> void:
	_cruiser = get_node_or_null("../Cruiser") as Node2D


func _process(_delta: float) -> void:
	if _cruiser == null:
		return
	# Keep the silhouette's facing and size in sync with the hull, so the two
	# read as one ship when the hull turns toward its order.
	if rotation != _cruiser.rotation:
		rotation = _cruiser.rotation
		queue_redraw()
	if scale != _cruiser.scale:
		scale = _cruiser.scale


func _draw() -> void:
	# The offset is defined in world space (away from the sun), so rotate it
	# into local space: the silhouette follows the ship's facing, but the
	# shadow still points bottom-right however the ship turns.
	var offset := SHADOW_OFFSET.rotated(-rotation)
	var pts := PackedVector2Array()
	for p in HULL_OUTLINE:
		pts.append(p + offset)
	draw_colored_polygon(pts, SHADOW_COLOR)
