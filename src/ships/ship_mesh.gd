# ship_mesh.gd
# The base class for every hull type. Built entirely in code at _ready:
# - a procedurally painted 128x128 albedo (faceted hull, per-type accents),
# - a per-facet constant normal map,
# - both wrapped in a CanvasTexture on this Sprite2D, so the scene's
#   DirectionalLight2D (light layer 2) shades the facets,
# - an additive child sprite for the engine glow,
# - a gentle idle bob. The facing is turn-based: the World turns the hull
#   along each hop (turn_toward) and flares the engine glow (play_thrust).
#
# Subclasses (CruiserMesh, ScoutMesh, ...) fill _facets in _build_hull(),
# supply the silhouette through hull_outline() (ShipShadow reads it from the
# Hull node), and may add type-specific trims and glow cores. _ready calls
# _build_hull() before painting, so any subclass works unchanged.
#
# Godot 4.7 removed the Mesh2D node and LightingMaterial2D: 2D lighting is
# now a per-pixel pass over textured CanvasItems, and normal/specular maps
# are assigned through a CanvasTexture. So the "mesh" is a flat sprite
# whose faceted look is baked into the albedo and normal maps.
# The ship root (CharacterBody2D, named "Ship%d" by world.gd) stays
# scriptless: world.gd glides it between hexes, this node only rotates and
# bobs in place.
class_name ShipMesh
extends Sprite2D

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
## The warm wash laid over the silhouette in the glow pass.
const GLOW_WASH_ALPHA := 0.25
const BOB_AMP := 1.0
## The bow points at -y (angle -PI/2), so facing a direction means rotating
## PI/2 past the angle of it.
const BOW_OFFSET := PI / 2


var _idle_time := 0.0
## One entry per painted facet: [polygon (mesh space), normal direction,
## tilt strength, albedo color].
var _facets: Array = []
## The additive engine glow sprite (added in _add_glow); play_thrust
## re-brightens it while the ship hops.
var _glow: Sprite2D = null
## The in-flight hull turn and engine flare; replaced (killed) when a new
## hop starts.
var _turn_tween: Tween = null
var _flare_tween: Tween = null


func _ready() -> void:
	_build_hull()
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


## Turns the bow along `dir` (a world-space direction) over `duration`
## seconds, taking the short way around (never a long spin). Called once per
## turn by the World when the ship hops; an in-flight turn is replaced.
func turn_toward(dir: Vector2, duration: float) -> void:
	var target := dir.angle() + BOW_OFFSET
	# Normalize the target into (rotation - PI, rotation + PI] so the tween
	# always takes the short way around.
	var delta := fmod(target - rotation + PI, TAU)
	if delta < 0.0:
		delta += TAU
	target = rotation + delta - PI
	if duration <= 0.0:
		rotation = target
		return
	if _turn_tween != null:
		_turn_tween.kill()
	_turn_tween = create_tween()
	_turn_tween.tween_property(self, "rotation", target, duration)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## The engine flare while the ship hops: the glow surges from its idle
## brightness to a peak over the first third of `duration`, then fades back
## over the rest. An in-flight flare is replaced; the glow always settles
## back at glow_energy().
func play_thrust(duration: float) -> void:
	if _glow == null or duration <= 0.0:
		return
	var idle := glow_energy()
	var peak := minf(idle * 3.0, 1.0)
	if _flare_tween != null:
		_flare_tween.kill()
	_flare_tween = create_tween()
	_flare_tween.tween_property(_glow, "modulate:a", peak, duration / 3.0)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_flare_tween.tween_property(_glow, "modulate:a", idle, duration * 2.0 / 3.0)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


## The hull silhouette (bow at -y). ShipShadow draws its silhouette from
## these points. Subclasses override it.
func hull_outline() -> PackedVector2Array:
	return PackedVector2Array()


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
	glow.modulate = Color(1, 1, 1, glow_energy())
	_glow = glow
	add_child(glow)


## Overall intensity of the additive engine glow (glow sprite modulate).
func glow_energy() -> float:
	return 0.35


## The type's facet build: the subclass fills _facets here. _ready paints
## straight after, so anything added to _facets is picked up.
func _build_hull() -> void:
	pass


## The albedo: every facet filled with its own color, then the type's trims
## and accents drawn over them.
func _paint_albedo(img: Image) -> void:
	img.fill(Color(0, 0, 0, 0))
	for f in _facets:
		_fill(img, f[0], f[3])
	_paint_albedo_trims(img)


## The type's trim, accents and engine cores, drawn over the facets.
func _paint_albedo_trims(img: Image) -> void:
	pass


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


## Faint warm wash over the silhouette; the type adds its bright cores.
## Overall intensity comes from the glow sprite's modulate (glow_energy()).
func _paint_glow(img: Image) -> void:
	img.fill(Color(0, 0, 0, 0))
	for f in _facets:
		_fill(img, f[0], Color(1.0, 0.45, 0.12, GLOW_WASH_ALPHA))
	_paint_glow_cores(img)


## The type's bright glow cores, drawn over the wash.
func _paint_glow_cores(img: Image) -> void:
	pass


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
