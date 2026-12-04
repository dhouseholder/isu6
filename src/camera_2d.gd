extends Camera2D

## Follows the fleet's focus ship (World.get_focus_ship_node): the last
## ship selected in the fleet menu, or the first ship before any selection.
## Deselecting (e.g. by inspecting a system) does not move the focus.


# Called when the node enters the scene tree for the first time.
@export var camera_speed := 8.0
var _target: Node2D
func _ready() -> void:
	var world := get_parent()
	world.ship_selection_changed.connect(_on_selection_changed)
	_target = world.get_focus_ship_node()

func _on_selection_changed() -> void:
	_target = get_parent().get_focus_ship_node()

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta):
	# World's _ready runs after the camera's, so re-fetch until we have a target.
	if _target == null or not is_instance_valid(_target):
		_target = get_parent().get_focus_ship_node()
		if _target == null:
			return
	global_position = global_position.lerp(
		_target.global_position,
		delta * camera_speed
	)
func _input(event):
	if event.is_action_pressed("zoom_in"):
		zoom *= 0.9
	elif event.is_action_pressed("zoom_out"):
		zoom *= 1.1
