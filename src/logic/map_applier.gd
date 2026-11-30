# map_applier.gd
extends Node  # Must extend Node for @export

const TILE_EMPTY = Vector2i(5, 0)
const TILE_STAR_SYSTEM = Vector2i(3, 0)
const TILE_NEBULA = Vector2i(0, 0)
const TILE_ASTEROID_FIELD = Vector2i(4, 0)

# If using multiple sources:
const SOURCE_ICONS = 0  # Source ID for your icon sprite sheet

enum SystemType { EMPTY, STAR_SYSTEM, NEBULA, ASTEROID_FIELD }

@export var hex_map_layer: TileMapLayer
var generator = null
var galaxy_data: Dictionary = {}
var _inspected_system = false


func _ready() -> void:
	generator = load("res://scripts/galaxy_generator.gd").new()
	
	if not hex_map_layer:
		push_error("hex_map_layer not assigned in inspector!")
		return
	
	# Test placement works (we just confirmed this)
	print("Test tiles placed successfully")
	# Add temporarily to map_applier.gd _ready() before generate_and_apply()
	var gen = load("res://scripts/galaxy_generator.gd").new()
	var result = gen.generate_galaxy(42)

	print("Generator returned type: ", typeof(result))
	if typeof(result) == TYPE_DICTIONARY:
		print("Dictionary size: ", result.size())
		var keys = result.keys()
		if keys.size() > 0:
			print("First key: ", keys[0])
			print("First value type: ", typeof(result[keys[0]]))

	# Now try full galaxy generation
	generate_and_apply(42)
	
func generate_and_apply(seed: int) -> void:
	print("=== Galaxy Generation Starting ===")
	
	var result = generator.generate_galaxy(seed)
	galaxy_data = result
	var systems_dict = result["systems"]
	print("Systems dictionary has ", systems_dict.size(), " entries")
	
	# Find coordinate range BEFORE placing
	var min_x = 999999; var max_x = -999999
	var min_y = 999999; var max_y = -999999
	
	for pos in systems_dict.keys():
		min_x = min(min_x, pos.x)
		max_x = max(max_x, pos.x)
		min_y = min(min_y, pos.y)
		max_y = max(max_y, pos.y)
	
	print("Coordinate range: X[", min_x, ",", max_x, "] Y[", min_y, ",", max_y, "]")
	# Iterate over position-keyed dictionary directly
	var placed_count = 0
	for pos in systems_dict.keys():
		var system_data = systems_dict[pos]
		
		# Convert Vector2i to proper format if needed
		var tile_pos = Vector2i(pos.x, pos.y)
		
		apply_system_to_tile(tile_pos, system_data)
		placed_count += 1
	
	print("=== Generation Complete ===")
	print("Tiles placed: ", placed_count)

func process_systems(systems) -> void:
	var min_x = 999999; var max_x = -999999
	var min_y = 999999; var max_y = -999999
	
	var placed_count = 0
	for system in systems:
		var pos = null
		
		if typeof(system) == TYPE_DICTIONARY:
			if system.has("position"):
				pos = system.position
			elif system.has("pos"):
				pos = system.pos
		elif typeof(system) == TYPE_OBJECT and system.has("position"):
			pos = system.position
		
		if pos != null:
			min_x = min(min_x, pos.x)
			max_x = max(max_x, pos.x)
			min_y = min(min_y, pos.y)
			max_y = max(max_y, pos.y)
			
			apply_system_to_tile(pos, system)
			placed_count += 1
	
	print("=== Generation Complete ===")
	print("Tiles placed: ", placed_count)

func apply_system_to_tile(pos, system_data) -> void:
	if (!_inspected_system):
		print("System data type: ", typeof(system_data))
		if (typeof(system_data) == TYPE_DICTIONARY):
			print("System keys: ", system_data.keys())
			# Print actual type values from first few systems
			var sample_types = []
			for i in range(5):
				sample_types.append(system_data["type"])
			print("Sample type values: ", sample_types)
		_inspected_system = true
	
	var tile_coords = TILE_EMPTY
	
	if (typeof(system_data) == TYPE_DICTIONARY):
		if (system_data.has("type")):
			var sys_type = system_data["type"]
			#print("Mapping type ", sys_type, " to tile")  # Debug this line
			tile_coords = get_tile_for_type(sys_type)
	
	hex_map_layer.set_cell(pos, SOURCE_ICONS, tile_coords)


func get_tile_for_type(type) -> Vector2i :
	if (type == SystemType.EMPTY) : return TILE_EMPTY;
	if (type == SystemType.STAR_SYSTEM) : return TILE_STAR_SYSTEM;
	if (type == SystemType.NEBULA) : return TILE_NEBULA;
	if (type == SystemType.ASTEROID_FIELD) : return TILE_ASTEROID_FIELD;
	return TILE_EMPTY;

func get_system_at(pos) :
	var systems = galaxy_data.get("systems", {});
	if (systems.has(pos)) : return systems[pos];
	return null;
