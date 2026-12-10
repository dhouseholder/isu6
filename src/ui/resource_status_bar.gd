# resource_status_bar.gd
# HUD strip across the top of the screen showing the fleet's global resource
# stores: Minerals, Radioactives, Food and Science. The world updates it after
# every harvest and whenever a save is loaded; the stores start at 0. Fuel is
# not shown here — each ship carries its own fuel in its tank.
extends PanelContainer

@onready var minerals_label: Label = %MineralsLabel
@onready var radioactives_label: Label = %RadioactivesLabel
@onready var food_label: Label = %FoodLabel
@onready var science_label: Label = %ScienceLabel


## Shows the fleet's stored Minerals, Radioactives, Food and Science.
func set_stores(minerals: int, radioactives: int, food: int, science: int) -> void:
	minerals_label.text = "Minerals: %d" % minerals
	radioactives_label.text = "Radioactives: %d" % radioactives
	food_label.text = "Food: %d" % food
	science_label.text = "Science: %d" % science
