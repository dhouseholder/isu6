# scout_mesh.gd
# The "scout" hull type: a small, slim ship that reads as fast and cheap
# next to the cruiser — a sharp narrow bow, a tapered stern, small dorsal
# fins instead of wing strakes, and a single nozzle. Bow at -y, roughly
# 30 px long. Everything type-specific (outline, facets, palette, trims,
# glow cores) lives here; the paint pipeline, bob and facing come from
# ShipMesh, and the drop shadow comes free from ShipShadow via the outline.
class_name ScoutMesh
extends ShipMesh

## The faceted hull outline (bow at -y). ShipShadow draws its silhouette
## from the same points. (Instance-level: packed arrays are not constant
## expressions.)
var HULL_OUTLINE: PackedVector2Array = PackedVector2Array([
	Vector2(0, -15), Vector2(5, -11), Vector2(7, -5), Vector2(7, 3),
	Vector2(5, 10), Vector2(3, 15), Vector2(-3, 15), Vector2(-5, 10),
	Vector2(-7, 3), Vector2(-7, -5), Vector2(-5, -11),
])

## Look-pass tunables: the DESIGN.md §9.1 palette in a shifted mix — more
## gold deck and trim, a lighter steel hull, one orange nozzle core and a
## gold engine glow.
const HULL_BASE := Color(0.18, 0.23, 0.31)
const HULL_DECK := Color(0.38, 0.34, 0.23)
const FIN_COLOR := Color(0.24, 0.29, 0.38)
const BRIDGE_COLOR := Color(0.55, 0.50, 0.37)
const ENGINE_COLOR := Color(0.10, 0.10, 0.11)
const NOZZLE_COLOR := Color(0.06, 0.05, 0.06)
const TRIM_GOLD := Color("#FCBF49")
const NOZZLE_CORE := Color("#F77F00")
## Smaller ship, less engine: a dimmer additive glow than the cruiser.
const GLOW_ENERGY := 0.25


func hull_outline() -> PackedVector2Array:
	return HULL_OUTLINE


func glow_energy() -> float:
	return GLOW_ENERGY


## The faceted hull: 11 ring quads around a gold-tinted center deck, then
## two small dorsal fins, a slim bridge sliver, an engine block and a
## single nozzle. Bow at -y, roughly 30 px long.
func _build_hull() -> void:
	_facets.clear()

	var hull := hull_outline()
	var center := Vector2.ZERO
	var inner := PackedVector2Array()
	for p in hull:
		inner.append(center + (p - center) * 0.5)

	# Ring quads: one facet each, tilted outward from the hull's center.
	for i in hull.size():
		var i2 := (i + 1) % hull.size()
		var quad := PackedVector2Array([hull[i], hull[i2], inner[i2], inner[i]])
		var fc := quad[0] + quad[1] + quad[2] + quad[3]
		var d := (fc * 0.25 - center).normalized()
		var lift := 0.8 + 0.4 * maxf(0.0, d.dot(-SUN_TRAVEL))
		_facets.append([quad, d, NORMAL_EXAGGERATION, HULL_BASE.lightened((lift - 1.0) * 0.5)])

	# Center-deck cap: a flat facet whose normal is biased straight at the
	# light, so the deck reads as the brightest part of the hull.
	_facets.append([inner, Vector2.ZERO, 0.0, HULL_DECK])

	# Dorsal fins: small swept slivers on each flank, drawn over the hull
	# edges (later facets overwrite).
	var fin_r := PackedVector2Array([Vector2(2, -8), Vector2(10, -3), Vector2(3, -2)])
	var fin_l := PackedVector2Array([Vector2(-2, -8), Vector2(-10, -3), Vector2(-3, -2)])
	_facets.append([fin_r, Vector2(1, 0.3).normalized(), NORMAL_EXAGGERATION, FIN_COLOR])
	_facets.append([fin_l, Vector2(-1, 0.3).normalized(), NORMAL_EXAGGERATION, FIN_COLOR])

	# Bridge sliver, tilted toward the light.
	var bridge := PackedVector2Array([Vector2(-1.2, -10), Vector2(1.2, -10), Vector2(1.5, -5), Vector2(-1.5, -5)])
	_facets.append([bridge, -SUN_TRAVEL, 1.2, BRIDGE_COLOR])

	# Engine block and one nozzle, tilted aft so the stern stays in shade.
	var engine := PackedVector2Array([Vector2(-3.5, 11), Vector2(3.5, 11), Vector2(3, 15), Vector2(-3, 15)])
	_facets.append([engine, Vector2(0, 1), NORMAL_EXAGGERATION * 0.8, ENGINE_COLOR])
	var nozzle := PackedVector2Array([
		Vector2(-1.25, 13.5), Vector2(1.25, 13.5),
		Vector2(1.25, 16.5), Vector2(-1.25, 16.5),
	])
	_facets.append([nozzle, Vector2(0, 1), NORMAL_EXAGGERATION, NOZZLE_COLOR])


## Gold trim: bow stripe and the centerline down to the engine, and an
## orange core inside the single nozzle.
func _paint_albedo_trims(img: Image) -> void:
	_stroke_line(img, Vector2(0, -13.5), Vector2(0, -9), TRIM_GOLD, 0)
	_stroke_line(img, Vector2(0, -4), Vector2(0, 11), TRIM_GOLD, 0)
	_fill(img, PackedVector2Array([
		Vector2(-0.8, 13.9), Vector2(0.8, 13.9),
		Vector2(0.8, 16.2), Vector2(-0.8, 16.2),
	]), NOZZLE_CORE)


## One bright gold core in the single nozzle, over the silhouette wash.
func _paint_glow_cores(img: Image) -> void:
	_fill(img, PackedVector2Array([
		Vector2(-1.6, 13.3), Vector2(1.6, 13.3),
		Vector2(1.6, 16.7), Vector2(-1.6, 16.7),
	]), Color(1.0, 0.78, 0.33, 1.0))
