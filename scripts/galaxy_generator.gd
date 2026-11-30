# galaxy_generator.gd 
const HEX_RADIUS := 15
const SYSTEM_DENSITY := 0.35

enum SystemType { EMPTY, STAR_SYSTEM, NEBULA, ASTEROID_FIELD }
enum PlanetType { HABITABLE, DESERT, GAS_GIANT, ICE_WORLD, MOON }

var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var noise: FastNoiseLite = FastNoiseLite.new()

func generate_galaxy(seed: int) -> Dictionary:
	noise.set_seed(seed)
	rng.seed = seed
	
	var systems: Dictionary = {}
	
	for q in range(-HEX_RADIUS, HEX_RADIUS + 1):
		for r in range(-HEX_RADIUS, HEX_RADIUS + 1):
			if hex_distance(0, 0, q, r) > HEX_RADIUS:
				continue
			
			var pos = Vector2i(q, r)
			systems[pos] = generate_system(pos)
	
	return { "systems": systems, "seed": seed }

func hex_distance(q1: int, r1: int, q2: int, r2: int) -> int:
	var x1 = q1
	var z1 = r1
	var y1 = -x1 - z1
	var x2 = q2
	var z2 = r2
	var y2 = -x2 - z2
	
	return max(abs(x1 - x2), abs(y1 - y2), abs(z1 - z2))

func generate_system(pos: Vector2i) -> Dictionary:
	# Low-freq noise determines region bias
	var region_bias = noise.get_noise_2d(pos.x * 0.1, pos.y * 0.1)
	
	# High-freq randomness for individual hexes
	var local_roll = rng.randf()
	
	var system_type: SystemType = SystemType.EMPTY
	
	if region_bias > 0.3:
		# Star-rich region - higher chance of star systems
		if local_roll < 0.5:
			system_type = SystemType.STAR_SYSTEM
	elif region_bias < -0.3:
		# Dangerous frontier - more asteroids/nebulae
		if local_roll < 0.25:
			system_type = SystemType.NEBULA
		elif local_roll < 0.45:
			system_type = SystemType.ASTEROID_FIELD
	else:
		# Mixed region
		if local_roll < 0.3:
			system_type = SystemType.STAR_SYSTEM
		elif local_roll < 0.45:
			system_type = SystemType.NEBULA
		elif local_roll < 0.6:
			system_type = SystemType.ASTEROID_FIELD
			
	# ... rest unchanged

	var system = {
		"position": pos,
		"type": system_type,
		"name": "",
		"planet_type": PlanetType.MOON,
		"resources": [],
		"danger_level": 0,
		"explored": false,
		"visited": false
	}
	
	if system_type == SystemType.STAR_SYSTEM:
		system.name = generate_system_name()
		
		var planet_types = [PlanetType.HABITABLE, PlanetType.DESERT, 
							PlanetType.GAS_GIANT, PlanetType.ICE_WORLD]
		system.planet_type = planet_types[rng.randi_range(0, planet_types.size() - 1)]
		
		system.resources = generate_resources(system.planet_type)
		system.danger_level = rng.randi_range(0, 5)
	
	return system

func generate_system_name() -> String:
	var prefixes = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta", 
				   "Eta", "Theta", "Iota", "Kappa"]
	var suffixes = ["Prime", "Minor", "Major", "Secundus", "Tertius", "IV", "V", "VI"]
	
	var prefix = prefixes[rng.randi_range(0, prefixes.size() - 1)]
	var suffix = suffixes[rng.randi_range(0, suffixes.size() - 1)]
	return prefix + " " + suffix

func generate_resources(planet_type: PlanetType) -> Array:
	var resources = []
	
	match planet_type:
		PlanetType.HABITABLE:
			if rng.randf() > 0.3:
				resources.append({"type": "water", "amount": rng.randi_range(10, 50)})
			if rng.randf() > 0.4:
				resources.append({"type": "food", "amount": rng.randi_range(5, 25)})
		PlanetType.DESERT:
			if rng.randf() > 0.3:
				resources.append({"type": "minerals", "amount": rng.randi_range(15, 40)})
		PlanetType.GAS_GIANT:
			if rng.randf() > 0.2:
				resources.append({"type": "helium_3", "amount": rng.randi_range(20, 60)})
		PlanetType.ICE_WORLD:
			if rng.randf() > 0.3:
				resources.append({"type": "ice", "amount": rng.randi_range(15, 45)})
	
	if rng.randf() > 0.5:
		resources.append({"type": "fuel", "amount": rng.randi_range(5, 20)})
	
	return resources
