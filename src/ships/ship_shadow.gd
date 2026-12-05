# ship_shadow.gd
# The ship's fake drop shadow. The holo-table map is unlit by design, so a
# real 2D shadow cannot land on it; instead a dark copy of the hull
# silhouette is drawn offset away from the sun (top-left), beneath the mesh.
# Shared by every hull type: the silhouette is read from the sibling Hull
# node (a ShipMesh subclass), so each type gets the right shadow for free.
class_name ShipShadow
extends Node2D

## World-space offset, pointing away from the sun in the top-left.
const SHADOW_OFFSET := Vector2(6, 5)
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.35)

var _hull: ShipMesh = null
var _outline: PackedVector2Array = PackedVector2Array()


func _ready() -> void:
	# The Hull node sits alongside this one in the ship scene. Its
	# hull_outline() is pure data, so it is safe to read before the mesh
	# paints itself in its own _ready.
	_hull = get_node_or_null("../Hull") as ShipMesh
	if _hull != null:
		_outline = _hull.hull_outline()


func _process(_delta: float) -> void:
	if _hull == null:
		return
	# Keep the silhouette's facing and size in sync with the hull, so the two
	# read as one ship when the hull turns toward its order.
	if rotation != _hull.rotation:
		rotation = _hull.rotation
		queue_redraw()
	if scale != _hull.scale:
		scale = _hull.scale


func _draw() -> void:
	# The offset is defined in world space (away from the sun), so rotate it
	# into local space: the silhouette follows the ship's facing, but the
	# shadow still points bottom-right however the ship turns.
	var offset := SHADOW_OFFSET.rotated(-rotation)
	var pts := PackedVector2Array()
	for p in _outline:
		pts.append(p + offset)
	draw_colored_polygon(pts, SHADOW_COLOR)
