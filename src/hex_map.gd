# hex_map.gd
# The holo-table galaxy map: an unlit hex grid with fog-of-war tinting,
# hover / order overlays, and a small procedural graphic per occupied
# system (star, nebula, asteroid field) of the active galaxy. Replaces the
# old TileMapLayer + world.gdshader.
class_name HexMap
extends Node2D

## Emitted when the player left-clicks or touches a galaxy hex. screen_pos
## is the click/tap position in window (screen) coordinates, for UI that
## pops up at the pointer.
signal tile_clicked(tile: Vector2i, screen_pos: Vector2)

const TILE_SIZE := Vector2(48, 48)

## Look-pass tunables; the old world.gdshader parameters kept in one place.
const VISIBLE_TINT := Color(1.0, 0.93, 0.72, 0.08)
const SEEN_COLOR := Color(0.0, 0.188, 0.286, 0.45)
const UNSEEN_COLOR := Color(0.02, 0.03, 0.06, 0.85)
const OUTLINE_COLOR := Color(0.475, 0.0, 0.0, 1.0)
const UNSEEN_OUTLINE_STRENGTH := 0.35
const HOVER_COLOR := Color(1.0, 1.0, 1.0, 0.4)
const ORDER_COLOR := Color(1.0, 0.9, 0.0, 0.7)
const ORDER_MARKER_COLOR := Color(1.0, 0.9, 0.0, 1.0)
const PATH_COLOR := Color(0.25, 0.55, 1.0, 0.45)
## The selected ship's own hex: a green tint under the ship, so the tile the
## player is ordering around is easy to find.
const SHIP_COLOR := Color(0.2, 0.9, 0.4, 0.5)
## Every star system hex carries a dark purple outline of the tile, drawn
## over its red grid outline — whatever the ship situation: it marks the
## system's hex for as long as the hex is known.
const STAR_OUTLINE_COLOR := Color(0.3, 0.05, 0.45)
## Width of that outline, in px; wider than the grid's 1.0 px red outline so
## it fully covers it at any zoom.
const STAR_OUTLINE_WIDTH := 3.0
## How far (window px) a finger may travel between press and release and still
## count as a tap; beyond it the gesture belongs to the camera (pan/pinch).
const TAP_SLOP := 30.0

var _gm: Node
var _tiles: Array[Vector2i] = []
## Per-tile fog state (GalaxyManager.Fog value), same order as _tiles.
var _fog: Array[int] = []
var _hovered: Vector2i = Vector2i(-1, -1)
var _order_target: Vector2i = Vector2i(-1, -1)
## The selected ship's ordered route: the tiles it will travel through, from
## its own hex up to (but excluding) the destination, which keeps the yellow
## highlight. Empty when there is no route to show.
var _order_path: Array[Vector2i] = []
## The selected ship's current hex, highlighted green (star system hexes keep
## their always-on dark purple outline instead); (-1, -1) when nothing
## is selected.
var _ship_tile: Vector2i = Vector2i(-1, -1)

## Touch tap bookkeeping (see _unhandled_input): the fingers currently down,
## the finger whose tap is pending (or -1), its press position, and whether
## it is still within TAP_SLOP of it.
var _down_fingers: Dictionary = {}
var _tap_index := -1
var _tap_pos := Vector2.ZERO
var _tap_valid := true

var _grid: Node2D
var _overlay: Node2D
## The system graphics' container: a child between the grid and the overlay,
## so rebuilding the graphics (a galaxy switch) can never reorder the layers.
var _graphics_root: Node2D
var _graphics: Array[Node2D] = []


func _ready() -> void:
	_gm = get_node_or_null("../GalaxyManager")
	assert(_gm != null)
	# The tile list is the same for every galaxy (same radius and grid), so
	# it is built once; only the system graphics follow the active galaxy.
	var systems: Dictionary = _gm.galaxy_data["systems"]
	for axial in systems:
		_tiles.append(HexCoords.axial_to_tile(axial))

	_grid = GridLayer.new()
	_grid.name = "grid"
	_grid.map = self
	add_child(_grid)

	# The small graphic nodes live between the fog faces and the overlay so
	# the hover tint lands on top of them.
	_graphics_root = Node2D.new()
	_graphics_root.name = "system_graphics"
	add_child(_graphics_root)

	_overlay = OverlayLayer.new()
	_overlay.name = "overlay"
	_overlay.map = self
	add_child(_overlay)

	_rebuild_graphics()

	_gm.sight_changed.connect(_refresh_fog)
	_gm.active_galaxy_changed.connect(_on_active_galaxy_changed)
	_refresh_fog()


## One small graphic node per non-empty system of the active galaxy, seeded
## from that galaxy's own seed (galaxy 0's seed is the game seed, so its art
## never changes). Called from _ready and on every galaxy switch.
func _rebuild_graphics() -> void:
	for g in _graphics:
		_graphics_root.remove_child(g)
		g.queue_free()
	_graphics.clear()
	var systems: Dictionary = _gm.galaxy_data["systems"]
	var seed_value: int = _gm.galaxy_seed_of(_gm.active_galaxy_id)
	for axial in systems:
		var system: Dictionary = systems[axial]
		if system.type == GalaxyGenerator.SystemType.EMPTY:
			continue
		var g := SystemGraphic.new()
		g.name = "System_%d_%d" % [axial.x, axial.y]
		g.system = system
		g.seed_value = seed_value
		g.position = HexCoords.tile_center(HexCoords.axial_to_tile(axial), TILE_SIZE)
		_graphics_root.add_child(g)
		_graphics.append(g)


## The active galaxy changed: the map now shows another galaxy's systems, so
## rebuild the graphics and re-read the fog. The hover highlight belonged to
## the old galaxy and is cleared.
func _on_active_galaxy_changed(_galaxy_id: int) -> void:
	_hovered = Vector2i(-1, -1)
	_rebuild_graphics()
	_refresh_fog()


## Re-reads fog state for every hex and redraws the grid, the overlay and
## the system graphics' visibility.
func _refresh_fog() -> void:
	_fog = []
	for i in _tiles.size():
		_fog.append(_gm.fog_at(_tiles[i]))
	_grid.queue_redraw()
	_overlay.queue_redraw()
	for g in _graphics:
		var fog: int = _gm.fog_at_axial(g.system.position)
		if fog == _gm.Fog.VISIBLE:
			g.visible = true
			g.modulate.a = 1.0
		elif fog == _gm.Fog.SEEN:
			g.visible = true
			g.modulate.a = 0.5
		else:
			g.visible = false


func _process(_delta: float) -> void:
	var tile := tile_at_point(get_global_mouse_position())
	if _gm.get_system_at(tile) == null:
		tile = Vector2i(-1, -1)
	if tile != _hovered:
		_hovered = tile
		_overlay.queue_redraw()


## _unhandled_input so HUD controls get the click first (as before).
## Handles physical mouse clicks and physical touches alike: events with
## device DEVICE_ID_EMULATION are the synthetic counterparts the engine
## generates for the other input type (both emulations are on by default),
## so each tap or click is handled exactly once.
##
## Mouse clicks fire on press, as before. Touches fire on lift, and only if
## the finger stayed within TAP_SLOP of its press position and no second
## finger pressed in the meantime: a multi-finger gesture belongs to the
## camera (pinch zoom), not to a tile.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var m: InputEventMouseButton = event
		if not m.pressed or m.button_index != MOUSE_BUTTON_LEFT or m.device == InputEvent.DEVICE_ID_EMULATION:
			return
		_emit_tile_click(m.position)
	elif event is InputEventScreenTouch:
		_track_tap_touch(event)
	elif event is InputEventScreenDrag:
		_track_tap_drag(event)


## Touch bookkeeping for tap-vs-gesture disambiguation: the first finger down
## starts a pending tap, a later press cancels it (the gesture is the
## camera's), and the tap fires on the pending finger's lift if it stayed
## within TAP_SLOP of the press position.
func _track_tap_touch(t: InputEventScreenTouch) -> void:
	if t.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if t.pressed:
		# Any new press cancels a pending tap; only the first finger down
		# starts one, so a pinch can never end in a tap.
		_tap_index = -1
		if _down_fingers.is_empty():
			_tap_index = t.index
			_tap_pos = t.position
			_tap_valid = true
		_down_fingers[t.index] = true
	else:
		_down_fingers.erase(t.index)
		if t.index != _tap_index:
			return
		_tap_index = -1
		if not _tap_valid or (t.position - _tap_pos).length() > TAP_SLOP:
			return
		_emit_tile_click(_tap_pos)


## A drag of the pending finger carries it beyond TAP_SLOP: the tap is no
## longer a tap (the drag belongs to the camera's pan/pinch).
func _track_tap_drag(d: InputEventScreenDrag) -> void:
	if d.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if d.index != _tap_index or not _tap_valid:
		return
	if (d.position - _tap_pos).length() > TAP_SLOP:
		_tap_valid = false


## Fires tile_clicked for the tile under `pos` (window coordinates), if any;
## otherwise the event is left alone. The event's own position, not the
## viewport's mouse cache: in real play the two are identical, but pushed
## events (tests) never update the cache.
func _emit_tile_click(pos: Vector2) -> void:
	var tile := tile_at_point(get_canvas_transform().affine_inverse() * pos)
	if _gm.get_system_at(tile) == null:
		return
	get_viewport().set_input_as_handled()
	tile_clicked.emit(tile, pos)


## Global position of a tile's hex center.
func center_of(tile: Vector2i) -> Vector2:
	return to_global(HexCoords.tile_center(tile, TILE_SIZE))


## The tile whose hex contains the given global (canvas) position.
func tile_at_point(world_pos: Vector2) -> Vector2i:
	return HexCoords.tile_at_point(world_pos - global_position, TILE_SIZE)


## Show the yellow order-destination highlight, or clear it with null.
func set_order_target(tile) -> void:
	_order_target = tile if tile != null else Vector2i(-1, -1)
	_overlay.queue_redraw()


## Show the blue route of the selected ship's standing order: `tiles` are the
## hexes the ship will travel through, starting at its own hex and stopping
## before the destination (which keeps the yellow highlight). Null or empty
## clears the route.
func set_order_path(tiles) -> void:
	_order_path = []
	if tiles != null:
		for t in tiles:
			_order_path.append(t)
	_overlay.queue_redraw()


## Show the highlight over the selected ship's hex, or clear it with null.
## The highlight follows the ship as it moves and the selection changes: a
## green fill, except on star system tiles, where the always-on dark purple
## outline (see star_outline_color) is the highlight.
func set_ship_tile(tile) -> void:
	_ship_tile = tile if tile != null else Vector2i(-1, -1)
	_overlay.queue_redraw()


## True if `tile` carries a star system in the active galaxy.
func is_star_tile(tile: Vector2i) -> bool:
	var system = _gm.get_system_at(tile)
	return system != null and system.type == GalaxyGenerator.SystemType.STAR_SYSTEM


## The dark purple outline colour for `tile`'s hex at `fog_state`, or a
## transparent colour when no outline should be drawn: only star system hexes
## carry one, and only while the hex is known — an unseen hex keeps its faint
## red outline, so the fog never leaks where a star system is. Seen hexes get
## the colour at half alpha, matching their dimmed system graphics.
func star_outline_color(tile: Vector2i, fog_state: int) -> Color:
	if fog_state == _gm.Fog.UNSEEN or not is_star_tile(tile):
		return Color(0, 0, 0, 0)
	var c := STAR_OUTLINE_COLOR
	if fog_state == _gm.Fog.SEEN:
		c.a = 0.5
	return c


# The fog faces and outlines: one hex per cell, tinted by fog state.
class GridLayer extends Node2D:
	var map: Node2D

	func _draw() -> void:
		var tiles: Array[Vector2i] = map._tiles
		var fog: Array = map._fog
		var size: Vector2 = map.TILE_SIZE
		var polys: Array = []
		for i in tiles.size():
			var pts := HexCoords.hex_points(HexCoords.tile_center(tiles[i], size), size)
			polys.append(pts)
			var f: int = fog[i]
			if f == map._gm.Fog.VISIBLE:
				draw_colored_polygon(pts, map.VISIBLE_TINT)
			elif f == map._gm.Fog.SEEN:
				draw_colored_polygon(pts, map.SEEN_COLOR)
			else:
				draw_colored_polygon(pts, map.UNSEEN_COLOR)
		for i in tiles.size():
			var pts: PackedVector2Array = polys[i]
			pts.append(pts[0])
			var oc: Color = map.OUTLINE_COLOR
			if fog[i] == map._gm.Fog.UNSEEN:
				oc = map.UNSEEN_COLOR.lerp(map.OUTLINE_COLOR, map.UNSEEN_OUTLINE_STRENGTH)
			draw_polyline(pts, oc, 1.0)
			# Star system hexes carry the dark purple outline over the red
			# one whenever the hex is known (full strength visible, half
			# alpha seen); unseen hexes are skipped so the fog never leaks
			# where a system is.
			var soc: Color = map.star_outline_color(tiles[i], fog[i])
			if soc.a > 0.0:
				draw_polyline(pts, soc, map.STAR_OUTLINE_WIDTH)


# The selected-ship hex (a green fill; star system tiles keep their
# always-on purple outline from the grid layer), the hover hex, the yellow
# order destination and the blue ordered route, on top of the system
# graphics.
class OverlayLayer extends Node2D:
	var map: Node2D

	func _draw() -> void:
		var size: Vector2 = map.TILE_SIZE
		# The ordered route first, so the hover tint and the yellow destination
		# (with its marker) stay on top of the blue tiles.
		for tile in map._order_path:
			draw_colored_polygon(HexCoords.hex_points(HexCoords.tile_center(tile, size), size), map.PATH_COLOR)
		# The selected ship's own hex: a green fill under the ship. Star
		# system tiles are skipped — their always-on dark purple outline
		# (drawn by the grid layer) is the highlight there, and a fill would
		# hide the star graphic. The highlight sits under the hover tint and
		# the yellow destination (an order to the ship's own hex keeps its
		# yellow).
		var ship_tile: Vector2i = map._ship_tile
		if ship_tile != Vector2i(-1, -1) and not map.is_star_tile(ship_tile):
			draw_colored_polygon(HexCoords.hex_points(HexCoords.tile_center(ship_tile, size), size), map.SHIP_COLOR)
		var hovered: Vector2i = map._hovered
		if hovered != Vector2i(-1, -1):
			draw_colored_polygon(HexCoords.hex_points(HexCoords.tile_center(hovered, size), size), map.HOVER_COLOR)
		var order: Vector2i = map._order_target
		if order != Vector2i(-1, -1):
			var center := HexCoords.tile_center(order, size)
			var pts := HexCoords.hex_points(center, size)
			draw_colored_polygon(pts, map.ORDER_COLOR)
			# A small diamond marker at the hex center.
			var m: PackedVector2Array = PackedVector2Array()
			m.append(center + Vector2(0, -7))
			m.append(center + Vector2(6, 0))
			m.append(center + Vector2(0, 7))
			m.append(center + Vector2(-6, 0))
			draw_colored_polygon(m, map.ORDER_MARKER_COLOR)


## One asteroid chunk: `verts` points around `pos`, each jittered inside its own
## 1/verts slice of the circle. The slices keep the vertices angularly ordered,
## so the chunk is always a simple polygon: draw_colored_polygon() triangulates
## with ear clipping, which refuses self-intersecting input ("Invalid polygon
## data, triangulation failed") and drops the chunk.
static func asteroid_chunk(rng: RandomNumberGenerator, pos: Vector2, verts: int, base: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for v in verts:
		var ang := TAU * (float(v) + rng.randf_range(0.2, 0.8)) / float(verts)
		var rad := base * rng.randf_range(0.7, 1.3)
		pts.append(pos + Vector2.from_angle(ang) * rad)
	return pts


# One procedural graphic per occupied system, seeded from the galaxy seed
# plus the hex's axial position, so a seed always draws the same galaxy.
class SystemGraphic extends Node2D:
	## Every star graphic draws at 85% of its class size (a 15% reduction
	## across the board): the dwarf, yellow/orange and giant class radii
	## all shrink by this factor.
	const STAR_SIZE_SCALE := 0.85

	var system: Dictionary
	var seed_value: int = 0

	var _rng := RandomNumberGenerator.new()
	var _nebula_puffs: Array = []  # [Vector2 pos, float radius, Color (alpha baked in)]
	## Asteroid chunks: [{verts, color, center, spin, angle}] — verts are
	## relative to center, spin the rotation rate in rad/s (either direction),
	## angle the current rotation (advanced in _process, see _draw_asteroids).
	var _asteroids: Array = []
	var _star_radius := 12.0
	var _star_jitter := 0.0
	var _star_core := Color("#FCBF49")
	var _star_rim := Color("#F77F00")

	func _ready() -> void:
		_rng.seed = hash("%d:%d:%d" % [seed_value, system.position.x, system.position.y])
		_build()
		# Only asteroid fields animate; stars and nebulae never redraw.
		set_process(system.type == GalaxyGenerator.SystemType.ASTEROID_FIELD)
		queue_redraw()

	# The asteroid field's slow rotation: every chunk turns around its own
	# center at its own seeded rate (spin). Purely visual — no RNG, no
	# gameplay state, determinism unaffected.
	func _process(delta: float) -> void:
		for chunk in _asteroids:
			chunk.angle += chunk.spin * delta
		queue_redraw()

	func _build() -> void:
		match system.type:
			GalaxyGenerator.SystemType.STAR_SYSTEM:
				_build_star()
			GalaxyGenerator.SystemType.NEBULA:
				var n := _rng.randi_range(4, 6)
				for i in n:
					var puff := [
						Vector2(_rng.randf_range(-10.5, 10.5), _rng.randf_range(-9.0, 9.0)),
						_rng.randf_range(9.0, 15.0),
						_rng.randf_range(0.25, 0.4),
					]
					# Every puff rolls its own hue — nebulae come in any
					# colour, seeded per hex so a seed always draws the same.
					# The colour rolls come last so the puff shapes keep
					# their established seed → shape mapping.
					var alpha: float = puff[2]
					puff[2] = Color.from_hsv(_rng.randf(), _rng.randf_range(0.45, 0.85), _rng.randf_range(0.55, 0.9), alpha)
					_nebula_puffs.append(puff)
			GalaxyGenerator.SystemType.ASTEROID_FIELD:
				var n := _rng.randi_range(4, 6)
				for i in n:
					var pos := Vector2(_rng.randf_range(-13.5, 13.5), _rng.randf_range(-12.0, 12.0))
					var verts := _rng.randi_range(3, 5)
					var base := _rng.randf_range(4.5, 10.5)
					var pts := HexMap.asteroid_chunk(_rng, pos, verts, base)
					# Each chunk rolls its own grayscale shade — any grey
					# from dark to light, no tint.
					var grey := _rng.randf_range(0.2, 0.8)
					# Each chunk spins slowly around its own center at its own
					# rate (spin, rad/s, either direction); verts are stored
					# relative to the center so _draw can rotate the chunk.
					# The spin rolls come last so the chunk shapes keep their
					# established seed → shape mapping.
					var spin := _rng.randf_range(0.08, 0.25)
					if _rng.randf() < 0.5:
						spin = -spin
					var rel := PackedVector2Array()
					for p in pts:
						rel.append(p - pos)
					_asteroids.append({"verts": rel, "color": Color(grey, grey, grey, 0.9), "center": pos, "spin": spin, "angle": 0.0})

	# The star's size and colours follow its class: yellow and orange dwarfs
	# keep the original 10-12 px radius, red and white dwarfs are half that,
	# giants twice as big — every radius scaled by STAR_SIZE_SCALE (85%, a
	# 15% reduction). Yellow dwarfs keep the original gold-core/orange-rim
	# gradient; every other class gets its own core/rim pair.
	func _build_star() -> void:
		var star_class: int = system.get("star_class", GalaxyGenerator.StarClass.YELLOW_DWARF)
		match star_class:
			GalaxyGenerator.StarClass.RED_DWARF, GalaxyGenerator.StarClass.WHITE_DWARF:
				_star_radius = _rng.randf_range(5.0, 6.0) * STAR_SIZE_SCALE
			GalaxyGenerator.StarClass.WHITE_GIANT, GalaxyGenerator.StarClass.RED_GIANT, GalaxyGenerator.StarClass.BLUE_GIANT:
				_star_radius = _rng.randf_range(20.0, 24.0) * STAR_SIZE_SCALE
			_:
				_star_radius = _rng.randf_range(10.0, 12.0) * STAR_SIZE_SCALE
		_star_jitter = _rng.randf_range(-2.0, 2.0)
		match star_class:
			GalaxyGenerator.StarClass.ORANGE_DWARF:
				_star_core = Color("#F77F00")
				_star_rim = Color("#B34000")
			GalaxyGenerator.StarClass.RED_DWARF:
				_star_core = Color("#F0523F")
				_star_rim = Color("#801212")
			GalaxyGenerator.StarClass.WHITE_DWARF:
				_star_core = Color("#FFFFFF")
				_star_rim = Color("#AFC4E8")
			GalaxyGenerator.StarClass.WHITE_GIANT:
				_star_core = Color("#FFFFFF")
				_star_rim = Color("#9DB9F0")
			GalaxyGenerator.StarClass.RED_GIANT:
				_star_core = Color("#FF7A45")
				_star_rim = Color("#8C1D0C")
			GalaxyGenerator.StarClass.BLUE_GIANT:
				_star_core = Color("#C4DAFF")
				_star_rim = Color("#3A5FE0")
			_:  # YELLOW_DWARF
				_star_core = Color("#FCBF49")
				_star_rim = Color("#F77F00")

	func _draw() -> void:
		match system.type:
			GalaxyGenerator.SystemType.STAR_SYSTEM:
				_draw_star()
			GalaxyGenerator.SystemType.NEBULA:
				_draw_nebula()
			GalaxyGenerator.SystemType.ASTEROID_FIELD:
				_draw_asteroids()

	# A circle with a radial gradient from the class's core colour to its rim
	# colour, plus a small specular dot scaled with the star. The ring's base
	# offset scales with STAR_SIZE_SCALE too, so the whole graphic draws at
	# exactly 85% of its original size.
	func _draw_star() -> void:
		var rings := 10
		for i in rings:
			var t := float(i) / float(rings - 1)
			draw_circle(Vector2(_star_jitter * 0.4, 0.0), _star_radius * (1.0 - t) + 2.0 * STAR_SIZE_SCALE, _star_rim.lerp(_star_core, t))
		var dot_off := _star_radius * 0.32
		draw_circle(Vector2(_star_jitter * 0.4 - dot_off, -dot_off), _star_radius * 0.145, Color(1.0, 0.98, 0.9, 0.9))

	# A few overlapping semi-transparent circles, each puff its own seeded
	# hue, no outline.
	func _draw_nebula() -> void:
		for puff in _nebula_puffs:
			draw_circle(puff[0], puff[1], puff[2])

	# Several small irregular grey chunks, each slowly rotating around its
	# own center (angle advanced in _process). The chunk transform is set per
	# chunk and reset at the end so nothing else inherits it.
	func _draw_asteroids() -> void:
		for chunk in _asteroids:
			draw_set_transform(chunk.center, chunk.angle)
			draw_colored_polygon(chunk.verts, chunk.color)
		draw_set_transform(Vector2.ZERO, 0.0)
