# system_info_panel.gd
# HUD panel showing the details of the system the player clicked.
# world.gd connects its system_selected signal to show_system(), and the
# galaxy manager's system_visited signal to refresh_if_showing().
extends PanelContainer

const TYPE_NAMES := {
	GalaxyGenerator.SystemType.EMPTY: "Empty space",
	GalaxyGenerator.SystemType.STAR_SYSTEM: "Star system",
	GalaxyGenerator.SystemType.NEBULA: "Nebula",
	GalaxyGenerator.SystemType.ASTEROID_FIELD: "Asteroid field",
}

const RESOURCE_NAMES := {
	"fuel": "Fuel",
	"minerals": "Minerals",
	"radioactives": "Radioactives",
	"food": "Food",
	"science": "Science",
}

## The system currently shown (empty while hidden or before the first click).
var system: Dictionary = {}

@onready var title_label: Label = %Title
@onready var type_label: Label = %Type
@onready var details: VBoxContainer = %Details
@onready var planet_label: Label = %Planet
@onready var danger_label: Label = %Danger
@onready var resources_label: Label = %Resources
@onready var status_label: Label = %Status
@onready var close_button: Button = %CloseButton


func _ready() -> void:
	hide()
	close_button.pressed.connect(close)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func show_system(new_system: Dictionary) -> void:
	system = new_system
	var type_name: String = TYPE_NAMES.get(system.get("type"), "Unknown")
	var is_star: bool = system.get("type") == GalaxyGenerator.SystemType.STAR_SYSTEM
	var is_nebula: bool = system.get("type") == GalaxyGenerator.SystemType.NEBULA
	var is_asteroid: bool = system.get("type") == GalaxyGenerator.SystemType.ASTEROID_FIELD
	var system_name: String = system.get("name", "")

	# Star systems are titled by name with the type underneath; anything else
	# is titled by its type.
	title_label.text = system_name if is_star and system_name != "" else type_name
	type_label.text = type_name
	type_label.visible = is_star

	details.visible = is_star
	if is_star:
		planet_label.text = "Planets: %d" % int((system.get("planets", []) as Array).size())
		danger_label.text = "Danger: %d / 5" % int(system.get("danger_level", 0))
	# Nebulae always hold a fuel deposit and asteroid fields minerals (and
	# sometimes radioactives), so their panels show the resources line too;
	# the line lives outside Details so a nebula or asteroid can show it
	# alone.
	if is_star or is_nebula or is_asteroid:
		resources_label.visible = true
		resources_label.text = "Resources: %s" % format_resources(system.get("resources", []))
	else:
		resources_label.visible = false

	status_label.text = format_status(system)
	show()


## Re-shows a system if it is the one on display, e.g. after it was visited.
func refresh_if_showing(changed: Dictionary) -> void:
	if visible and is_same(changed, system):
		show_system(changed)


func close() -> void:
	hide()
	system = {}


static func format_resources(resources: Array) -> String:
	if resources.is_empty():
		return "None"
	var parts := PackedStringArray()
	for res in resources:
		parts.append("%s %d" % [RESOURCE_NAMES.get(res.get("type"), str(res.get("type"))), int(res.get("amount", 0))])
	return ", ".join(parts)


static func format_status(s: Dictionary) -> String:
	var explored := "Explored" if s.get("explored", false) else "Unexplored"
	var visited := "visited" if s.get("visited", false) else "not visited"
	return "%s, %s" % [explored, visited]
