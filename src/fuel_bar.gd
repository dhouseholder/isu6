extends ProgressBar


## Shows the selected ship's tank; hidden when nothing is selected.
func _process(_delta):
	var world = get_node("/root/World")
	if world.selected_ship != null:
		visible = true
		max_value = 200.0
		value = world.selected_ship.fuel
	else:
		visible = false
