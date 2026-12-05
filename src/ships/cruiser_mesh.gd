# cruiser_mesh.gd
# The "cruiser" hull type: a broad hull ringed by wing strakes, a bridge
# block, and a three-nozzle engine. Bow at -y, roughly 44 px long.
# Everything type-specific (outline, facets, palette, trims, glow cores)
# lives here; the paint pipeline, bob and facing come from ShipMesh.
class_name CruiserMesh
extends ShipMesh

## The faceted hull outline (bow at -y). ShipShadow draws its silhouette
## from the same points. (Instance-level: packed arrays are not constant
## expressions.)
var HULL_OUTLINE: PackedVector2Array = PackedVector2Array([
	Vector2(0, -22), Vector2(10, -10), Vector2(11, 4), Vector2(8, 14),
	Vector2(6, 20), Vector2(-6, 20), Vector2(-8, 14), Vector2(-11, 4),
	Vector2(-10, -10),
])

## Look-pass tunables (DESIGN.md §9.1 palette).
const HULL_BASE := Color(0.13, 0.18, 0.26)
const HULL_DECK := Color(0.21, 0.27, 0.36)
const WING_COLOR := Color(0.16, 0.22, 0.30)
const BRIDGE_COLOR := Color(0.38, 0.44, 0.52)
const ENGINE_COLOR := Color(0.09, 0.09, 0.11)
const NOZZLE_COLOR := Color(0.05, 0.05, 0.06)
const TRIM_GOLD := Color("#FCBF49")
const ACCENT_RED := Color("#D62828")
const ENGINE_ORANGE := Color("#F77F00")
## Overall intensity of the additive engine glow (glow sprite modulate).
const GLOW_ENERGY := 0.35


func hull_outline() -> PackedVector2Array:
	return HULL_OUTLINE


func glow_energy() -> float:
	return GLOW_ENERGY


## The faceted hull: 9 ring quads around a brighter center-deck cap, then
## the wing strakes, bridge block, engine block and three nozzles. Bow at
## -y, roughly 44 px long.
func _build_hull() -> void:
	_facets.clear()

	var hull := hull_outline()
	var center := Vector2(0, 3)
	var inner := PackedVector2Array()
	for p in hull:
		inner.append(center + (p - center) * 0.55)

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

	# Wing strakes, drawn over the hull edges (later facets overwrite).
	var wing_r := PackedVector2Array([Vector2(10, 0), Vector2(19, 9), Vector2(15, 13), Vector2(8, 12)])
	var wing_l := PackedVector2Array([Vector2(-10, 0), Vector2(-19, 9), Vector2(-15, 13), Vector2(-8, 12)])
	_facets.append([wing_r, Vector2(1, 0.3).normalized(), NORMAL_EXAGGERATION, WING_COLOR])
	_facets.append([wing_l, Vector2(-1, 0.3).normalized(), NORMAL_EXAGGERATION, WING_COLOR])

	# Bridge block, tilted toward the light.
	var bridge := PackedVector2Array([Vector2(-3, -14), Vector2(3, -14), Vector2(3.5, -8), Vector2(-3.5, -8)])
	_facets.append([bridge, -SUN_TRAVEL, 1.2, BRIDGE_COLOR])

	# Engine block and three nozzles, tilted aft so the stern stays in shade.
	var engine := PackedVector2Array([Vector2(-5, 16), Vector2(5, 16), Vector2(6, 20), Vector2(-6, 20)])
	_facets.append([engine, Vector2(0, 1), NORMAL_EXAGGERATION * 0.8, ENGINE_COLOR])
	for cx in [-4.0, 0.0, 4.0]:
		var nozzle := PackedVector2Array([
			Vector2(cx - 1.25, 19), Vector2(cx + 1.25, 19),
			Vector2(cx + 1.25, 22.5), Vector2(cx - 1.25, 22.5),
		])
		_facets.append([nozzle, Vector2(0, 1), NORMAL_EXAGGERATION, NOZZLE_COLOR])


## Gold trim: bow stripe and the centerline down to the engine, red accents
## on the wing strakes, and an orange core inside each nozzle.
func _paint_albedo_trims(img: Image) -> void:
	_stroke_line(img, Vector2(0, -20), Vector2(0, -14), TRIM_GOLD, 1)
	_stroke_line(img, Vector2(0, -7), Vector2(0, 15), TRIM_GOLD, 0)
	_stroke_line(img, Vector2(12.5, 7.5), Vector2(16, 10.5), ACCENT_RED, 0)
	_stroke_line(img, Vector2(-12.5, 7.5), Vector2(-16, 10.5), ACCENT_RED, 0)
	for cx in [-4.0, 0.0, 4.0]:
		_fill(img, PackedVector2Array([
			Vector2(cx - 0.8, 19.4), Vector2(cx + 0.8, 19.4),
			Vector2(cx + 0.8, 22.2), Vector2(cx - 0.8, 22.2),
		]), ENGINE_ORANGE)


## A bright core in each of the three nozzles, over the silhouette wash.
func _paint_glow_cores(img: Image) -> void:
	for cx in [-4.0, 0.0, 4.0]:
		_fill(img, PackedVector2Array([
			Vector2(cx - 1.4, 18.8), Vector2(cx + 1.4, 18.8),
			Vector2(cx + 1.4, 22.6), Vector2(cx - 1.4, 22.6),
		]), Color(1.0, 0.55, 0.15, 1.0))
