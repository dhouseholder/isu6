extends ProgressBar


## Shows the focus ship's tank (the last ship selected in the fleet menu).
## Stays visible after deselection — it only hides before any ship has
## ever been selected.
func _process(_delta):
	var world = get_node("/root/World")
	if world.focus_ship != null:
		visible = true
		max_value = 200.0
		value = world.focus_ship.fuel
	else:
		visible = false
