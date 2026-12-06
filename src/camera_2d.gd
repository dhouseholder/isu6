extends Camera2D

## Follows the fleet's focus ship (World.get_focus_ship_node): the last
## ship selected, or the first ship before any selection.
## Deselecting (e.g. by inspecting a system) does not move the focus.
## On a galaxy switch the camera snaps to the new focus ship instead of
## flying across the old galaxy: World switches the active galaxy (and emits
## active_galaxy_changed) before ship_selection_changed, so the snap flag is
## set before the new target arrives. Same-galaxy selection changes keep the
## smooth lerp.


# Called when the node enters the scene tree for the first time.
@export var camera_speed := 8.0
var _target: Node2D
## Set by active_galaxy_changed: the next processed frame jumps to the target
## instead of lerping (a new galaxy appeared under the camera).
var _snap_next := false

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
func _input(event):
	if event.is_action_pressed("zoom_in"):
		zoom *= 0.9
	elif event.is_action_pressed("zoom_out"):
		zoom *= 1.1
