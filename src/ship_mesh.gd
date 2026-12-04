# ship_mesh.gd
# The low-poly cruiser. Built entirely in code at _ready:
# - a procedurally painted 128x128 albedo (faceted hull, gold trim, red
#   wing accents, orange nozzle cores),
# - a per-facet constant normal map,
# - both wrapped in a CanvasTexture on this Sprite2D, so the scene's
#   DirectionalLight2D (light layer 2) shades the facets,
# - an additive child sprite for the engine glow,
# - a gentle idle bob and a constant-rate turn toward the standing order.
#
# Godot 4.7 removed the Mesh2D node and LightingMaterial2D: 2D lighting is
# now a per-pixel pass over textured CanvasItems, and normal/specular maps
# are assigned through a CanvasTexture. So the "mesh" is a flat sprite
# whose faceted look is baked into the albedo and normal maps (~40 facets).
# The ship root (CharacterBody2D, named "Ship%d" by world.gd) stays
# scriptless and snapped: this node only rotates and bobs in place.
class_name ShipMesh
extends Sprite2D

## The faceted hull outline (bow at -y). ShipShadow draws its silhouette
## from the same points. (Instance-level: packed arrays are not constant
## expressions.)
var HULL_OUTLINE: PackedVector2Array = PackedVector2Array([
	Vector2(0, -22), Vector2(10, -10), Vector2(11, 4), Vector2(8, 14),
	Vector2(6, 20), Vector2(-6, 20), Vector2(-8, 14), Vector2(-11, 4),
	Vector2(-10, -10),
])

const TEX_SIZE := 128
## Mesh-space to texture-pixel scale (1 mesh px = TEX_SCALE texture px).
const TEX_SCALE := 2.5
## How hard the facet normals are tilted away from the view plane. A
## perfectly flat (0, 0, 1) normal gets no light from a planar 2D light, so
## the ship's shading lives entirely in this tilt.
const NORMAL_EXAGGERATION := 2.5
## The Sun's direction of travel (top-left to bottom-right), matching the
## DirectionalLight2D in world.tscn; normals biased against it face the light.
const SUN_TRAVEL := Vector2(0.81, 0.59)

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
const BOB_AMP := 1.0
const TURN_RATE := 3.0  # rad/s
## The bow points at -y (angle -PI/2), so facing a target means rotating
## PI/2 past the angle to it.
const BOW_OFFSET := PI / 2


var _idle_time := 0.0
## One entry per painted facet: [polygon (mesh space), normal direction,
## tilt strength, albedo color].
var _facets: Array = []


func _ready() -> void:
	_build_facets()
	var albedo := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	_paint_albedo(albedo)
	var normal := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	_paint_normals(normal)

	var ctex := CanvasTexture.new()
	ctex.diffuse_texture = ImageTexture.create_from_image(albedo)
	# A non-null normal texture is what turns normal mapping on in 4.7.
	ctex.normal_texture = ImageTexture.create_from_image(normal)
	texture = ctex

	_add_glow()


func _process(delta: float) -> void:
	_idle_time += delta
	# Idle bob: ±BOB_AMP px, 2 s period. The shadow does not bob, so the
	# hull reads as hovering over it.
	position.y = sin(_idle_time * PI) * BOB_AMP

	# Turn toward the standing-order destination at a constant rate (no
	# tween). Facing is kept when an order is cleared or completed.
	var ship_root := get_parent()
	if ship_root == null:
		return
	var world := ship_root.get_parent()
	if world == null or not world is World:
		return
	var w: World = world
	var ships: Array = w.ships
	var idx := ship_root.name.substr(4).to_int()
	if idx >= ships.size():
		return
	var ship = ships[idx]
	if ship.standing_order == null or w.hex_map == null:
		return
	var target: Vector2 = w.hex_map.center_of(ship.standing_order)
	var angle := (target - global_position).angle() + BOW_OFFSET
	var d := fmod(angle - rotation + PI, TAU) - PI
	if d <= -PI:
		d += TAU
	rotation += clampf(d, -TURN_RATE * delta, TURN_RATE * delta)


## The additive engine glow: a child sprite blended with BLEND_MODE_ADD so
## it reads as light emitted by the ship (the 4.7 replacement for material
## emission). Unlit itself (light_mask 0) so the sun can't double-brighten
## it.
func _add_glow() -> void:
	var glow := Sprite2D.new()
	glow.name = "Glow"
	var img := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	_paint_glow(img)
	glow.texture = ImageTexture.create_from_image(img)
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	glow.material = m
	glow.light_mask = 0
	glow.modulate = Color(1, 1, 1, GLOW_ENERGY)
	add_child(glow)


## The faceted hull: 9 ring quads around a brighter center-deck cap, then
## the wing strakes, bridge block, engine block and three nozzles. Bow at
## -y, roughly 44 px long.
func _build_facets() -> void:
	_facets.clear()

	var hull := HULL_OUTLINE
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


## Dark navy/steel hull, gold trim, orange engine, red wing accents. Outside
## the silhouette is transparent, so the ship blends into the holo-table.
func _paint_albedo(img: Image) -> void:
	img.fill(Color(0, 0, 0, 0))
	for f in _facets:
		_fill(img, f[0], f[3])
	# Gold trim: bow stripe and the centerline down to the engine.
	_stroke_line(img, Vector2(0, -20), Vector2(0, -14), TRIM_GOLD, 1)
	_stroke_line(img, Vector2(0, -7), Vector2(0, 15), TRIM_GOLD, 0)
	# Red accents on the wing strakes.
	_stroke_line(img, Vector2(12.5, 7.5), Vector2(16, 10.5), ACCENT_RED, 0)
	_stroke_line(img, Vector2(-12.5, 7.5), Vector2(-16, 10.5), ACCENT_RED, 0)
	# Engine glow: an orange core inside each nozzle.
	for cx in [-4.0, 0.0, 4.0]:
		_fill(img, PackedVector2Array([
			Vector2(cx - 0.8, 19.4), Vector2(cx + 0.8, 19.4),
			Vector2(cx + 0.8, 22.2), Vector2(cx - 0.8, 22.2),
		]), ENGINE_ORANGE)


## Per-facet constant normals: each facet is tilted outward (or toward the
## light for the deck and bridge), exaggerated, and biased against the Sun's
## travel so the whole ship is lit from the top-left. Standard (n+1)/2 RGB
## encoding.
func _paint_normals(img: Image) -> void:
	img.fill(Color(0.5, 0.5, 1.0, 1.0))
	var bias := -SUN_TRAVEL * 0.9
	for f in _facets:
		var d: Vector2 = f[1]
		var s: float = f[2]
		var n := Vector3(d.x * s + bias.x, d.y * s + bias.y, 1.0).normalized()
		_fill(img, f[0], Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5, 1.0))


## Faint warm wash over the silhouette plus a bright core in the nozzles.
## Overall intensity comes from the glow sprite's modulate (GLOW_ENERGY).
func _paint_glow(img: Image) -> void:
	img.fill(Color(0, 0, 0, 0))
	for f in _facets:
		_fill(img, f[0], Color(1.0, 0.45, 0.12, 0.25))
	for cx in [-4.0, 0.0, 4.0]:
		_fill(img, PackedVector2Array([
			Vector2(cx - 1.4, 18.8), Vector2(cx + 1.4, 18.8),
			Vector2(cx + 1.4, 22.6), Vector2(cx - 1.4, 22.6),
		]), Color(1.0, 0.55, 0.15, 1.0))


## Mesh-space to texture-pixel transform.
static func _tp(p: Vector2) -> Vector2:
	return Vector2(TEX_SIZE * 0.5, TEX_SIZE * 0.5) + p * TEX_SCALE


## Even-odd scanline polygon fill of `pts` (mesh space) in `color`.
static func _fill(img: Image, pts: PackedVector2Array, color: Color) -> void:
	var tpts := PackedVector2Array()
	for p in pts:
		tpts.append(_tp(p))
	var min_y := INF
	var max_y := -INF
	for p in tpts:
		min_y = minf(min_y, p.y)
		max_y = maxf(max_y, p.y)
	var n := tpts.size()
	for y in range(int(floor(min_y)), int(floor(max_y)) + 1):
		if y < 0 or y >= img.get_height():
			continue
		var yc := float(y) + 0.5
		var xs := PackedFloat32Array()
		for i in n:
			var a := tpts[i]
			var b := tpts[(i + 1) % n]
			if absf(b.y - a.y) < 1e-6:
				continue
			if (a.y < yc) == (b.y < yc):
				continue
			xs.append(a.x + (yc - a.y) / (b.y - a.y) * (b.x - a.x))
		if xs.size() < 2:
			continue
		xs.sort()
		var i := 0
		while i + 1 < xs.size():
			var x0 := int(ceili(xs[i]))
			var x1 := int(floor(xs[i + 1]))
			for x in range(x0, x1):
				if x >= 0 and x < img.get_width():
					img.set_pixel(x, y, color)
			i += 2


## A width-`radius` round-capped line between two mesh-space points.
static func _stroke_line(img: Image, a: Vector2, b: Vector2, color: Color, radius: int) -> void:
	var steps := int(ceili(a.distance_to(b) * 2.0))
	for i in range(steps + 1):
		var p := _tp(a.lerp(b, float(i) / float(steps)))
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if dx * dx + dy * dy > radius * radius + 1:
					continue
				var x := int(p.x) + dx
				var y := int(p.y) + dy
				if x >= 0 and x < img.get_width() and y >= 0 and y < img.get_height():
					img.set_pixel(x, y, color)
