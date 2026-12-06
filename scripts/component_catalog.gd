# component_catalog.gd
# The component catalog: what a component type is worth. Pure data, no scene,
# no RNG — a flat dictionary of type -> {STAT: number} read from
# data/components.json.
#
# Stat names are free-form uppercase strings ("SENSOR", "MASS", "POWER", ...);
# nothing here validates them against a list, so a new stat is a catalog edit
# plus the code that reads it. Wiring a stat to gameplay is a separate step.
class_name ComponentCatalog
extends RefCounted

const CATALOG_PATH := "res://data/components.json"

## The loaded catalog, keyed by lowercase component type id, each value a flat
## Dictionary of numeric stats. Lazily loaded on the first stats_of() call and
## cached for the life of the process.
static var _catalog: Dictionary = {}

## Whether the catalog has been loaded at least once (so a missing or empty
## file is not re-read on every lookup).
static var _loaded := false


## Parses and validates a catalog file. Returns {type: {STAT: number}} with
## every valid entry; invalid ones are logged (naming the type) and skipped,
## so the rest still load. A file that is missing, unreadable or malformed
## yields an empty catalog.
static func load_catalog(path: String) -> Dictionary:
	var catalog: Dictionary = {}
	if not FileAccess.file_exists(path):
		push_error("Component catalog not found at %s — loading with no components" % path)
		return catalog
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Component catalog could not be opened (%s) — loading with no components" % path)
		return catalog
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		push_error("Component catalog is not a JSON object — loading with no components")
		return catalog
	var raw_types: Variant = parsed.get("components")
	if not raw_types is Dictionary:
		push_error("Component catalog has no 'components' object — loading with no components")
		return catalog
	for type in raw_types:
		var stats: Dictionary = _valid_stats(type, raw_types[type])
		if not stats.is_empty():
			catalog[StringName(type)] = stats
	return catalog


## The stats of a component type, from the cached catalog: {} for a type the
## catalog does not have.
static func stats_of(type: StringName) -> Dictionary:
	if not _loaded:
		_catalog = load_catalog(CATALOG_PATH)
		_loaded = true
	return _catalog.get(type, {})


## Drops the cache so the next stats_of() re-reads the file. Tests use it to
## point the catalog at a fixture; the game never calls it.
static func reset_cache() -> void:
	_catalog = {}
	_loaded = false


## One catalog entry's stats: the numeric values of an object. Everything else
## (a non-object entry, a non-numeric stat) is logged and dropped; an entry
## left with no valid stat is dropped whole. Stat names are never checked.
static func _valid_stats(type: Variant, raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		push_error("Component type '%s' is not an object — skipping it" % type)
		return {}
	var stats: Dictionary = {}
	for stat_name in raw:
		var value: Variant = raw[stat_name]
		if not (value is int or value is float):
			push_error("Component type '%s' has non-numeric stat '%s' — skipping that stat" % [type, stat_name])
			continue
		stats[str(stat_name)] = value
	if stats.is_empty():
		push_error("Component type '%s' has no valid stats — skipping it" % type)
	return stats