# tech_tree_panel.gd
# HUD screen listing the fleet's tech tree: one row per technology with its
# display name, its resource cost, what the fleet currently holds of those
# resources, and a Research button. A researched technology reads "Researched"
# with its button disabled; an unaffordable one has its button disabled until
# the fleet can pay. Follows the components_panel pattern: hidden at rest,
# closes with its × button or Esc.
extends Control

@onready var rows: VBoxContainer = %Rows
@onready var close_button: Button = %CloseButton


func _ready() -> void:
	hide()
	close_button.pressed.connect(close)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Rebuilds one row per technology in the tree: the display name, the cost
## ("Cost: 250 Science, 100 Radioactives"), the fleet's current holdings of the
## cost's resources ("Have: 0 Science, 0 Radioactives") and a Research button.
## The button reads "Researched" and is disabled once the technology is in
## world.researched_techs; otherwise it is disabled while the fleet cannot pay
## (world._can_afford). Pressing Research asks the world to research the tech;
## the world refreshes this panel (deferred) on success, so the row flips to
## Researched and the holdings drop. `world` provides the stores, the researched
## list and the research action — the panel never reaches into the scene tree.
func refresh(world: Node) -> void:
	# Free the rows now (not queue_free): a reopened panel must not mix in the
	# previous build's rows until the frame ends.
	for child in rows.get_children():
		rows.remove_child(child)
		child.free()
	var techs: Dictionary = TechTree.all_techs()
	var listed := false
	for tech_id in techs:
		listed = true
		var tech: Dictionary = techs[tech_id]
		var cost: Dictionary = tech.get("cost", {})
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_label := Label.new()
		name_label.text = str(tech.get("name", tech_id))
		name_label.add_theme_font_size_override("font_size", 30)
		info.add_child(name_label)
		var cost_label := Label.new()
		cost_label.text = "Cost: %s" % _format_amounts(cost)
		cost_label.add_theme_font_size_override("font_size", 22)
		info.add_child(cost_label)
		var have_label := Label.new()
		have_label.text = "Have: %s" % _format_holdings(cost, world)
		have_label.add_theme_font_size_override("font_size", 22)
		info.add_child(have_label)
		row.add_child(info)
		var button := Button.new()
		var researched: bool = world.researched_techs.has(tech_id)
		button.text = "Researched" if researched else "Research"
		button.disabled = researched or not world._can_afford(cost)
		button.pressed.connect(_on_research_pressed.bind(world, tech_id))
		row.add_child(button)
		rows.add_child(row)
	if not listed:
		var none := Label.new()
		none.text = "No technologies"
		rows.add_child(none)
	show()


## Asks the world to research `tech_id`. The world deducts the cost, grants the
## component and (on success) refreshes this panel deferred — so this button is
## not freed inside its own pressed signal.
func _on_research_pressed(world: Node, tech_id: StringName) -> void:
	world.research_tech(tech_id)


func close() -> void:
	hide()


## A cost map as "250 Science, 100 Radioactives" — amounts and resource names,
## sorted by resource name so the order is deterministic. An empty cost reads
## "free".
static func _format_amounts(cost: Dictionary) -> String:
	if cost.is_empty():
		return "free"
	var names: Array = cost.keys()
	names.sort()
	var parts: PackedStringArray = []
	for resource in names:
		parts.append("%d %s" % [int(cost[resource]), _display_resource(String(resource))])
	return ", ".join(parts)


## The fleet's current holdings of a cost's resources, in the same order as
## _format_amounts: "0 Science, 0 Radioactives".
static func _format_holdings(cost: Dictionary, world: Node) -> String:
	if cost.is_empty():
		return "nothing needed"
	var names: Array = cost.keys()
	names.sort()
	var parts: PackedStringArray = []
	for resource in names:
		parts.append("%d %s" % [world._store_amount(String(resource)), _display_resource(String(resource))])
	return ", ".join(parts)


## A resource type as the player reads it: first letter capitalized
## ("radioactives" → "Radioactives").
static func _display_resource(type: String) -> String:
	return type.capitalize()
