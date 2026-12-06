# starfield_background.gd
# Step 4: procedural replacement for the old background2.jpg tile.
# The background node is a TextureRect that tiles its texture (stretch_mode
# TILE) under the galaxy clip of background.gdshader, and its Parallax2D
# parent supplies the parallax. This script only supplies the texture: a
# 512x512 seamless starfield image generated at _ready, seeded from the
# active galaxy's seed so the same seed always gives the same starfield
# (repeatable-runs pillar). Switching the active galaxy regenerates it
# (regenerate()), so each galaxy has its own starfield.
#
# The base and every mottle wash take any hue from the seed, at the same
# darkness and saturation as the original navy/violet/plum/teal palette, so
# each galaxy gets its own coloured sky while the washes still read on screen.
#
# Every mottle is drawn with all wrapped copies of its center, and every
# star pixel is written modulo the tile, so the image is exactly periodic
# in both axes and the tiling never shows a seam.
extends TextureRect

const TILE_SIZE := 512

## Look-pass tunables.
const MOTTLE_COUNT := 9
const MOTTLE_MIN_RADIUS := 40.0
const MOTTLE_MAX_RADIUS := 150.0
const MOTTLE_MAX_ALPHA := 0.65
const STAR_COUNT := 300
const STAR_TINTED_CHANCE := 0.15  # fraction of stars that may be any color
const STAR_2PX_CHANCE := 0.13
const STAR_SPARKLE_CHANCE := 0.02

## Base sky: a random hue at the old deep-navy's saturation and darkness
## (that navy is hsv(0.59, 0.84, 0.125)), darker than the map.
const BASE_SAT_MIN := 0.75
const BASE_SAT_MAX := 0.95
const BASE_VAL_MIN := 0.09
const BASE_VAL_MAX := 0.16

## Mottle washes: a random hue, the old palette's saturation band (its four
## colours are s 0.65-0.75), and a value scaled off the base so a wash is
## always clearly lighter than the sky it sits on.
const MOTTLE_SAT_MIN := 0.65
const MOTTLE_SAT_MAX := 0.85
const MOTTLE_VAL_MIN_MULT := 2.2  # base value * this is the old palette's floor
const MOTTLE_VAL_MAX_MULT := 3.9  # base value * this is the old palette's ceiling
const MOTTLE_VAL_MIN := 0.24
const MOTTLE_VAL_MAX := 0.50

var _rng := RandomNumberGenerator.new()

## Colours (base + washes) come from their own stream so the star layout is
## untouched by the colour change; the offset keeps the two streams from
## starting in the same state.
const COLOUR_SEED_OFFSET := 0x9E3779B9
var _colour_rng := RandomNumberGenerator.new()


func _ready() -> void:
	# Runtime ImageTextures default to clamp; the shader samples UVs beyond
	# 1 in TILE stretch mode, so force repeat.
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	texture = ImageTexture.create_from_image(generate_starfield(_galaxy_seed()))
	# One galaxy on screen at a time: re-tile the background whenever the
	# active galaxy changes (each galaxy has its own seed). The GalaxyManager
	# is the parent and owns the signal; connecting here keeps the
	# regeneration in one place.
	var parent = get_parent()
	if parent != null and parent.has_signal("active_galaxy_changed"):
		parent.active_galaxy_changed.connect(_on_active_galaxy_changed)


## The parent switched the active galaxy: regenerate the starfield from that
## galaxy's own seed.
func _on_active_galaxy_changed(galaxy_id: int) -> void:
	var parent = get_parent()
	if parent == null or not parent.has_method("galaxy_seed_of"):
		return
	var seed_value: int = int(parent.call("galaxy_seed_of", galaxy_id))
	if seed_value == -1:
		return
	regenerate(seed_value)


## The seed the starfield is generated from: the active galaxy's own seed.
## At startup the galaxies are not generated yet (a child's _ready runs
## before its parent's), so this falls back to the GalaxyManager's game seed
## — galaxy 0's seed, the galaxy that is active at startup.
func _galaxy_seed() -> int:
	var parent = get_parent()
	if parent != null:
		var active: Variant = parent.get("active_galaxy_id")
		if active != null and parent.has_method("galaxy_seed_of"):
			var seed_value: int = int(parent.call("galaxy_seed_of", int(active)))
			if seed_value != -1:
				return seed_value
		if parent.get("galaxy_seed") != null:
			return int(parent.get("galaxy_seed"))
	return 42


## Rebuilds the starfield tile for a different seed (a galaxy switch): the
## same periodic generator, a new texture.
func regenerate(seed_value: int) -> void:
	texture = ImageTexture.create_from_image(generate_starfield(seed_value))


## The full tile: a seeded dark base, soft mottle washes of any hue, then the
## stars. Exactly periodic in both axes.
func generate_starfield(seed_value: int) -> Image:
	# `seed` is a property in Godot 4 (it was a method in 3).
	_rng.seed = seed_value
	_colour_rng.seed = seed_value ^ COLOUR_SEED_OFFSET
	var img := Image.create_empty(TILE_SIZE, TILE_SIZE, false, Image.FORMAT_RGBA8)
	var base := _random_base_color()
	img.fill(base)
	_paint_mottles(img, base)
	_paint_stars(img)
	return img


## The sky colour: any hue, at the base's saturation and darkness band.
func _random_base_color() -> Color:
	return Color.from_hsv(
		_colour_rng.randf(),
		_colour_rng.randf_range(BASE_SAT_MIN, BASE_SAT_MAX),
		_colour_rng.randf_range(BASE_VAL_MIN, BASE_VAL_MAX))


## One wash colour: any hue, the palette's saturation band, and a value
## scaled off the base so it always reads as lighter than the sky.
func _random_mottle_color(base: Color) -> Color:
	var val := base.v * _colour_rng.randf_range(MOTTLE_VAL_MIN_MULT, MOTTLE_VAL_MAX_MULT)
	return Color.from_hsv(
		_colour_rng.randf(),
		_colour_rng.randf_range(MOTTLE_SAT_MIN, MOTTLE_SAT_MAX),
		clampf(val, MOTTLE_VAL_MIN, MOTTLE_VAL_MAX))


func _paint_mottles(img: Image, base: Color) -> void:
	for i in MOTTLE_COUNT:
		var c := Vector2(_rng.randf_range(0, float(TILE_SIZE)), _rng.randf_range(0, float(TILE_SIZE)))
		var r := _rng.randf_range(MOTTLE_MIN_RADIUS, MOTTLE_MAX_RADIUS)
		var col := _random_mottle_color(base)
		var alpha := _rng.randf_range(0.65, 1.0) * MOTTLE_MAX_ALPHA
		for ox in [-TILE_SIZE, 0, TILE_SIZE]:
			for oy in [-TILE_SIZE, 0, TILE_SIZE]:
				_paint_blob(img, c + Vector2(ox, oy), r, col, alpha)


## One soft blob with smooth falloff, clipped to the tile. Painting every
## wrapped copy of the center makes the wash periodic.
func _paint_blob(img: Image, c: Vector2, r: float, col: Color, alpha: float) -> void:
	var x0 := maxi(0, int(c.x - r))
	var x1 := mini(TILE_SIZE - 1, int(c.x + r))
	var y0 := maxi(0, int(c.y - r))
	var y1 := mini(TILE_SIZE - 1, int(c.y + r))
	var r2 := r * r
	for y in range(y0, y1 + 1):
		var dy := float(y) + 0.5 - c.y
		for x in range(x0, x1 + 1):
			var dx := float(x) + 0.5 - c.x
			var d2 := dx * dx + dy * dy
			if d2 >= r2:
				continue
			var t := 1.0 - sqrt(d2) / r
			var px: Color = img.get_pixel(x, y)
			img.set_pixel(x, y, px.lerp(col, alpha * t))


func _paint_stars(img: Image) -> void:
	for i in STAR_COUNT:
		var x := _rng.randi_range(0, TILE_SIZE - 1)
		var y := _rng.randi_range(0, TILE_SIZE - 1)
		var col := Color.WHITE
		if _rng.randf() < STAR_TINTED_CHANCE:
			col = Color.from_hsv(_rng.randf(), _rng.randf_range(0.4, 0.95), _rng.randf_range(0.8, 1.0))
		var roll := _rng.randf()
		if roll < STAR_SPARKLE_CHANCE:
			# Bright star: 3x3 core plus a faint one-px cross.
			for dy in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					_plot(img, x + dx, y + dy, col, 0.95)
			for arm in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2)]:
				_plot(img, x + arm.x, y + arm.y, col, 0.45)
		elif roll < STAR_SPARKLE_CHANCE + STAR_2PX_CHANCE:
			for dy in [0, 1]:
				for dx in [0, 1]:
					_plot(img, x + dx, y + dy, col, 0.8)
		else:
			_plot(img, x, y, col, _rng.randf_range(0.5, 0.95))


## Pixel write modulo the tile, so a star near an edge continues on the
## opposite side.
static func _plot(img: Image, x: int, y: int, color: Color, strength: float) -> void:
	var wx := ((x % TILE_SIZE) + TILE_SIZE) % TILE_SIZE
	var wy := ((y % TILE_SIZE) + TILE_SIZE) % TILE_SIZE
	var px: Color = img.get_pixel(wx, wy)
	img.set_pixel(wx, wy, px.lerp(color, strength))
