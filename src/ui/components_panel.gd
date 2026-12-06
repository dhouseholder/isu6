# components_panel.gd
# HUD screen listing the focus ship's installed components: one row per
# component type with at least one installed, showing its display name, count
# and the catalog's stats for the type. Follows the fleet_menu pattern: hidden
# at rest, closes with its × button or Esc.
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


## Rebuilds one row per installed component type with a count of at least 1:
## the display name, the count and the catalog's stats for the type (e.g.
## "Sensor ×1  SENSOR 2, MASS 10"). Types with a count below 1 are not listed
## (a ship counts nothing at zero, like ship.gd); a ship with nothing installed
## gets a single "None installed" row.
func refresh(ship: Ship) -> void:
	# Free the rows now (not queue_free): a reopened panel must not mix in
	# the previous build's rows until the frame ends.
	for child in rows.get_children():
		rows.remove_child(child)
		child.free()
	var listed := false
	for type in ship.components:
		var count: Variant = ship.components[type]
		if not (count is int) or count <= 0:
			continue
		listed = true
		var row := Label.new()
		row.text = "%s ×%d  %s" % [_display_name(type), count, _stats_text(type)]
		rows.add_child(row)
	if not listed:
		var none := Label.new()
		none.text = "None installed"
		rows.add_child(none)
	show()


func close() -> void:
	hide()


## The type id as a display name: underscores become spaces and every word is
## capitalized ("cruiser_engine" → "Cruiser Engine"). The catalog carries no
## name of its own, so the id is the source.
static func _display_name(type: StringName) -> String:
	var words := String(type).split("_")
	for i in words.size():
		words[i] = words[i].capitalize()
	return " ".join(words)


## The catalog's stats for the type as "STAT value" pairs sorted by stat name
## ("MASS 10, SENSOR 2"), or "no stats" for a type the catalog does not know.
static func _stats_text(type: StringName) -> String:
	var stats: Dictionary = ComponentCatalog.stats_of(type)
	if stats.is_empty():
		return "no stats"
	var names: Array = stats.keys()
	names.sort()
	var parts: PackedStringArray = []
	for name in names:
		parts.append("%s %s" % [name, _format_value(stats[name])])
	return ", ".join(parts)


## A stat value as the player reads it: integral values (JSON parses them as
## floats) show without a decimal point, others keep their precision.
static func _format_value(value: Variant) -> String:
	if value is float and value == floor(value):
		return str(int(value))
	return str(value)