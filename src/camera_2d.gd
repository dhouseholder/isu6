extends Camera2D

## Follows the fleet's focus ship (World.get_focus_ship_node): the last
## ship selected, or the first ship before any selection.
## Deselecting (e.g. by inspecting a system) does not move the focus.
## On a galaxy switch the camera snaps to the new focus ship instead of
## flying across the old galaxy: World switches the active galaxy (and emits
## active_galaxy_changed) before ship_selection_changed, so the snap flag is
## set before the new target arrives. Same-galaxy selection changes keep the
## smooth lerp.
##
## Zoom: the mouse wheel (zoom_in/zoom_out actions) and a two-finger pinch
## both zoom, clamped to [ZOOM_MIN, ZOOM_MAX]. The pinch tracks live touch
## points in _input and, while exactly two are down, applies one zoom step per
## frame in _process: the zoom scales by the ratio of the finger distances,
## anchored on the pinch midpoint (the world point under the midpoint stays
## fixed while zooming). Deferring the step to _process keeps both fingers'
## final positions of the frame in a single step, so asymmetric finger
## movement within a frame cannot skew the anchor.


# Called when the node enters the scene tree for the first time.
@export var camera_speed := 8.0
## Zoom limits, shared by the wheel and the pinch.
const ZOOM_MIN := 0.5
const ZOOM_MAX := 4.0

var _target: Node2D
## Set by active_galaxy_changed: the next processed frame jumps to the target
## instead of lerping (a new galaxy appeared under the camera).
var _snap_next := false
## Live touch points for the pinch: finger index -> position (window coords).
var _touches: Dictionary = {}
## Distance between the two fingers at the last pinch step; 0 while no pinch
## is in progress (zero or one finger, or the pair has just been re-seated).
var _pinch_dist := 0.0
## Set when a finger moved while exactly two are tracked; _process turns it
## into a single anchored zoom step for the frame.
var _pinch_dirty := false

func _ready() -> void:
	var world := get_parent()
	world.ship_selection_changed.connect(_on_selection_changed)
	var gm: Node = world.get_node_or_null("GalaxyManager")
	if gm != null:
		gm.active_galaxy_changed.connect(_on_active_galaxy_changed)
	_target = world.get_focus_ship_node()

func _on_selection_changed() -> void:
	_target = get_parent().get_focus_ship_node()

func _on_active_galaxy_changed(_galaxy_id: int) -> void:
	_snap_next = true

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta):
	_apply_pinch()
	# World's _ready runs after the camera's, so re-fetch until we have a target.
	if _target == null or not is_instance_valid(_target):
		_target = get_parent().get_focus_ship_node()
		if _target == null:
			return
	if _snap_next:
		_snap_next = false
		global_position = _target.global_position
	else:
		global_position = global_position.lerp(
			_target.global_position,
			delta * camera_speed
		)

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		_track_touch(event)
	elif event is InputEventScreenDrag:
		_track_drag(event)
	elif event.is_action_pressed("zoom_in"):
		zoom = _clamped_zoom(zoom * 0.9)
	elif event.is_action_pressed("zoom_out"):
		zoom = _clamped_zoom(zoom * 1.1)


## Clamps a zoom vector to the [ZOOM_MIN, ZOOM_MAX] range.
func _clamped_zoom(z: Vector2) -> Vector2:
	return z.clamp(Vector2(ZOOM_MIN, ZOOM_MIN), Vector2(ZOOM_MAX, ZOOM_MAX))


## Touches are real only: the desktop mouse emulation would otherwise feed the
## pinch (its synthetic single finger is harmless, but the guard keeps the
## touch path exclusive to real touches, like hex_map.gd).
## While exactly two fingers are tracked the pinch baseline is (re-)set to the
## current finger distance: a second press starts a fresh pinch, and lifting
## one finger of a two-finger pinch clears the baseline so the next press
## re-seats instead of resuming a stale ratio.
func _track_touch(t: InputEventScreenTouch) -> void:
	if t.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if t.pressed:
		_touches[t.index] = t.position
	else:
		_touches.erase(t.index)
		if _touches.size() < 2:
			_pinch_dist = 0.0
	if _touches.size() == 2:
		_pinch_dist = _fingers_distance()


## One finger moved: record the new position. While exactly two are tracked,
## flag the pinch so _process applies a single anchored zoom step for the
## frame (see _apply_pinch); drag events are not applied directly, because
## both fingers' events of a frame arrive together and an intermediate state
## (one finger moved, the other not yet) would skew the anchor.
func _track_drag(d: InputEventScreenDrag) -> void:
	if d.device == InputEvent.DEVICE_ID_EMULATION:
		return
	_touches[d.index] = d.position
	if _touches.size() == 2:
		_pinch_dirty = true


## Applies at most one anchored zoom step per frame, using both fingers' final
## positions for the frame: the zoom scales by the ratio of the current finger
## distance to the distance at the last step, anchored on the current
## midpoint. A missing baseline (two fingers tracked but never seated) just
## re-seats without zooming.
func _apply_pinch() -> void:
	if not _pinch_dirty:
		return
	_pinch_dirty = false
	if _touches.size() != 2:
		return
	var dist := _fingers_distance()
	if dist <= 0.0:
		return
	if _pinch_dist <= 0.0:
		_pinch_dist = dist
		return
	var factor := dist / _pinch_dist
	_pinch_dist = dist
	_zoom_anchored(zoom * factor, _fingers_midpoint())


func _fingers_distance() -> float:
	var pts: Array = _touches.values()
	if pts.size() != 2:
		return 0.0
	return (pts[0] - pts[1]).length()


func _fingers_midpoint() -> Vector2:
	var pts: Array = _touches.values()
	if pts.size() != 2:
		return Vector2.ZERO
	return (pts[0] + pts[1]) * 0.5


## Applies `new_zoom` (clamped), keeping the world point under `screen_mid`
## (window coordinates) fixed while the zoom changes. The canvas transform is
## the last frame's window-space transform; it converts the midpoint to the
## world point the zoom must stay anchored to.
func _zoom_anchored(new_zoom: Vector2, screen_mid: Vector2) -> void:
	var target := _clamped_zoom(new_zoom)
	var s := target.x / zoom.x
	if is_equal_approx(s, 1.0):
		return
	var world_mid := get_canvas_transform().affine_inverse() * screen_mid
	global_position += (world_mid - global_position) * (1.0 - 1.0 / s)
	zoom = target