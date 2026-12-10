# tech_tree.gd
# The tech tree: what each technology costs and what it grants. Pure data, no
# scene, no RNG — a flat dictionary of tech id -> {name, cost, grants_component}
# read from data/techtree.json.
#
# A technology's "cost" is a resource -> amount map whose keys are the fleet's
# store types ("science", "radioactives", "minerals", "food"); the world deducts
# them from the global stores when a tech is researched. "grants_component" is
# the component catalog type the research adds to the target ship. Stat/cost
# names are free-form; nothing here validates them against a list, so a new
# resource or component is a data edit plus the code that reads it (the same
# split as the component catalog).
class_name TechTree
extends RefCounted

const TECHTREE_PATH := "res://data/techtree.json"

## The loaded tech tree, keyed by lowercase technology id, each value a
## Dictionary {"name": String, "cost": {String: int}, "grants_component":
## StringName}. Lazily loaded on the first techs() call and cached for the life
## of the process.
static var _techs: Dictionary = {}

## Whether the tree has been loaded at least once (so a missing or empty file is
## not re-read on every lookup).
static var _loaded := false


## Parses and validates a tech tree file. Returns {tech_id: {name, cost,
## grants_component}} with every valid entry; invalid ones are logged (naming the
## tech) and skipped, so the rest still load. A file that is missing, unreadable
## or malformed yields an empty tree.
static func load_techtree(path: String) -> Dictionary:
	var techs: Dictionary = {}
	if not FileAccess.file_exists(path):
		push_error("Tech tree not found at %s — loading with no technologies" % path)
		return techs
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Tech tree could not be opened (%s) — loading with no technologies" % path)
		return techs
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		push_error("Tech tree is not a JSON object — loading with no technologies")
		return techs
	var raw_types: Variant = parsed.get("technologies")
	if not raw_types is Dictionary:
		push_error("Tech tree has no 'technologies' object — loading with no technologies")
		return techs
	for id in raw_types:
		var entry: Dictionary = _valid_tech(id, raw_types[id])
		if not entry.is_empty():
			techs[StringName(id)] = entry
	return techs


## The techs of the tree, from the cached file: {} for an id the tree does not
## have, and an empty dictionary for a tree that failed to load.
static func techs() -> Dictionary:
	if not _loaded:
		_techs = load_techtree(TECHTREE_PATH)
		_loaded = true
	return _techs


## The full cached tree (see techs()). Exposed for the UI, which lists every
## technology regardless of whether it is researched.
static func all_techs() -> Dictionary:
	return techs()


## Drops the cache so the next techs() re-reads the file. Tests use it to point
## the tree at a fixture; the game never calls it.
static func reset_cache() -> void:
	_techs = {}
	_loaded = false


## One technology entry: its display name, resource cost and granted component.
## A non-object entry, a missing/malformed "cost" (must be an object of numeric
## amounts) or a missing/non-string "grants_component" is logged and the entry
## dropped whole; "name" falls back to the id when absent or not a string.
static func _valid_tech(id: Variant, raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		push_error("Technology '%s' is not an object — skipping it" % id)
		return {}
	var cost_raw: Variant = raw.get("cost")
	if not cost_raw is Dictionary:
		push_error("Technology '%s' has no 'cost' object — skipping it" % id)
		return {}
	var cost: Dictionary = {}
	for resource in cost_raw:
		var amount: Variant = cost_raw[resource]
		if not (amount is int or amount is float):
			push_error("Technology '%s' has non-numeric cost '%s' — skipping it" % [id, resource])
			return {}
		# JSON parses every number as a float; costs are whole resources.
		cost[str(resource)] = int(amount)
	var grants: Variant = raw.get("grants_component")
	if not grants is String or String(grants).is_empty():
		push_error("Technology '%s' has no 'grants_component' — skipping it" % id)
		return {}
	var name: String = str(raw.get("name", id)) if raw.get("name") != null else str(id)
	return {"name": name, "cost": cost, "grants_component": StringName(grants)}
