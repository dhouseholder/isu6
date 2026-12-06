extends SceneTree
## One-off: captures Google Play phone screenshots for Space Avatar.
##
## Run from the project root (a window briefly appears; the game is driven
## programmatically, no input needed):
##   D:\.godot\bin\Godot_v4.7.2-stable_win64_console.exe --path . --script res://tools/store_assets/capture_shots.gd
##
## Loads the world scene at 1080x1920 (Play phone ratio), waits for the camera
## to settle, saves a shot, then queues a few adjacent moves via
## world.pending_move + End Turn and saves one shot per stop.

const OUT_DIR := "res://docs/store/shots"
const SHOT_W := 1080
const SHOT_H := 1920
const FIRST_SETTLE := 420  # frames: scene load + window resize + camera settle + shader warmup
const MOVE_SETTLE := 150   # frames: camera lerp (delta*8) settles in ~1s
const MOVES := 3

var world: Node2D = null
var settle_left := 0
var moves_left := MOVES
var shots_taken := 0
var last_from := Vector2i(-1, -1)
var window_set := false


func _initialize() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var packed: PackedScene = load("res://src/world.tscn")
	world = packed.instantiate()
	root.add_child(world)
	moves_left = MOVES
	settle_left = FIRST_SETTLE


func _process(_delta: float) -> bool:
	if not window_set:
		# Set size once the window exists (first frame), so it wins over
		# the project default 1152x648.
		DisplayServer.window_set_size(Vector2i(SHOT_W, SHOT_H))
		DisplayServer.window_set_title("ISU-6 store capture")
		window_set = true

	if world == null or world.end_turn_button == null:
		return false  # still setting up

	if settle_left > 0:
		settle_left -= 1
		return false

	# Settled: capture this view.
	_save_shot("shot%d.png" % (shots_taken + 1))
	print("  hex=%s fuel=%d" % [world.current_hex, world.fuel])
	shots_taken += 1

	if moves_left <= 0:
		print("capture complete: %d shots in %s" % [shots_taken, OUT_DIR])
		return true

	# Drive one adjacent move, then let the camera settle again.
	var target := _pick_target()
	if target == Vector2i.ZERO:
		push_warning("no valid adjacent hex from %s - stopping early" % world.current_hex)
		return true
	last_from = world.current_hex
	world.pending_move = target
	world.end_turn_button.pressed.emit()
	moves_left -= 1
	settle_left = MOVE_SETTLE
	return false


## First (deterministic) existing adjacent hex in the 3x3 window around the
## current position, preferring not to step straight back where we came from.
func _pick_target() -> Vector2i:
	var candidates: Array[Vector2i] = []
	var fallback: Array[Vector2i] = []
	var from: Vector2i = world.current_hex
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var c := from + Vector2i(dx, dy)
			if c == from or not world._hex_exists(c, world.ships[0].galaxy_id) or not world._is_adjacent(c):
				continue
			if c != last_from:
				candidates.append(c)
			else:
				fallback.append(c)
	if not candidates.is_empty():
		return candidates[0]
	if not fallback.is_empty():
		return fallback[0]
	return Vector2i.ZERO


func _save_shot(file_name: String) -> void:
	var img := root.get_viewport().get_texture().get_image()
	var path := OUT_DIR.path_join(file_name)
	img.save_png(path)
	print("saved %s (%dx%d)" % [path, img.get_width(), img.get_height()])
