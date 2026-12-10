# hull_catalog.gd
# The hull catalog: what each hull type looks like. Pure data, no scene, no
# RNG — a flat dictionary of type -> definition read from data/hulls.json.
#
# A definition describes the hull's painted graphics (mesh space, bow at
# -y): the "outline" polygon, the "deck" (center, inner_scale, base_color
# and deck_color the ring quads and center cap are derived from), the
# explicit "facets" drawn over them (each a poly plus a normal direction,
# a tilt strength and a color — the wing strakes, bridge, engine block and
# nozzles), the "trims" painted over the albedo (a stroke from->to with a
# radius, or a poly fill), the "glow_cores" painted over the engine-glow
# wash, and the "glow_energy" the additive glow sprite idles at. Colors are
# "#RGB"-style hex strings; facet normals are normalized at paint time.
# ShipMesh builds the mesh from a definition; the ring quads and the deck
# cap are derived in code from outline + deck, so they are not data.
#
# A type the catalog does not have (a broken or missing file, or a typo'd
# hull_type that made it past the world's cruiser fallback) draws the
# built-in fallback triangle (fallback_definition()) with a logged error,
# so ships always render something.
class_name HullCatalog
extends RefCounted

const CATALOG_PATH := "res://data/hulls.json"

## The loaded catalog, keyed by hull type id, each value the definition
## Dictionary that survived load_catalog()'s validation. Lazily loaded on
## the first definition_of() call and cached for the life of the process.
static var _catalog: Dictionary = {}

## Whether the catalog has been loaded at least once (so a missing or empty
## file is not re-read on every lookup).
static var _loaded := false


## Parses and validates a catalog file. Returns {type: definition} with
## every valid hull; a hull whose entry is malformed is logged (naming the
## type) and skipped, so the rest still load. A file that is missing,
## unreadable or malformed yields an empty catalog.
static func load_catalog(path: String) -> Dictionary:
	var catalog: Dictionary = {}
	if not FileAccess.file_exists(path):
		push_error("Hull catalog not found at %s — loading with no hulls" % path)
		return catalog
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Hull catalog could not be opened (%s) — loading with no hulls" % path)
		return catalog
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		push_error("Hull catalog is not a JSON object — loading with no hulls")
		return catalog
	var raw_types: Variant = parsed.get("hulls")
	if not raw_types is Dictionary:
		push_error("Hull catalog has no 'hulls' object — loading with no hulls")
		return catalog
	for type in raw_types:
		var definition: Dictionary = _valid_definition(type, raw_types[type])
		if not definition.is_empty():
			catalog[StringName(type)] = definition
	return catalog


## The definition of a hull type, from the cached catalog: the built-in
## fallback triangle (with a logged error) for a type the catalog does not
## have, so a broken catalog still draws ships.
static func definition_of(type: StringName) -> Dictionary:
	_ensure_loaded()
	if _catalog.has(type):
		return _catalog[type]
	push_error("Hull type '%s' is not in the hull catalog — drawing the fallback hull" % type)
	return fallback_definition()


## Whether the catalog (the file, not the fallback) has a definition for
## this hull type. world.gd maps unknown hull types to the cruiser with
## this, as it did with the old hardcoded scene table.
static func has(type: StringName) -> bool:
	_ensure_loaded()
	return _catalog.has(type)


## Drops the cache so the next definition_of() re-reads the file. Tests use
## it to point the catalog at a fixture; the game never calls it.
static func reset_cache() -> void:
	_catalog = {}
	_loaded = false


## The built-in fallback: a simple triangle hull with a basic palette, a
## flat deck and a dim glow — drawn (with a logged error) whenever a hull
## type is missing from the catalog, so a broken data/hulls.json still
## renders ships instead of empty sprites.
static func fallback_definition() -> Dictionary:
	return {
		"outline": [[0, -10], [7, 8], [-7, 8]],
		"deck": {
			"center": [0, 0],
			"inner_scale": 0.5,
			"base_color": "#38424F",
			"deck_color": "#4E5A6B",
		},
		"facets": [],
		"trims": [],
		"glow_cores": [],
		"glow_energy": 0.3,
	}


static func _ensure_loaded() -> void:
	if not _loaded:
		_catalog = load_catalog(CATALOG_PATH)
		_loaded = true


## One catalog entry's definition. A hull needs a valid outline (a list of
## >= 3 points) and a valid deck — without those it could not be painted,
## so a hull missing either is dropped whole. Everything else is optional
## and validated per sub-entry: a malformed facet, trim or glow core is
## logged (naming the hull and the part) and skipped, so the rest of the
## hull still loads.
static func _valid_definition(type: Variant, raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		push_error("Hull type '%s' is not an object — skipping it" % type)
		return {}
	var outline: Array = _valid_point_list(raw.get("outline"), 3)
	if outline.is_empty():
		push_error("Hull type '%s' has no valid outline — skipping it" % type)
		return {}
	var deck: Dictionary = _valid_deck(type, raw.get("deck"))
	if deck.is_empty():
		push_error("Hull type '%s' has no valid deck — skipping it" % type)
		return {}
	var definition := {"outline": outline, "deck": deck}

	var facets: Array = []
	for f in _as_array(raw.get("facets")):
		var facet: Dictionary = _valid_facet(type, f)
		if not facet.is_empty():
			facets.append(facet)
	definition["facets"] = facets

	var trims: Array = []
	for t in _as_array(raw.get("trims")):
		var trim: Dictionary = _valid_trim(type, t)
		if not trim.is_empty():
			trims.append(trim)
	definition["trims"] = trims

	var cores: Array = []
	for c in _as_array(raw.get("glow_cores")):
		var core: Dictionary = _valid_glow_core(type, c)
		if not core.is_empty():
			cores.append(core)
	definition["glow_cores"] = cores

	# glow_energy is optional; ShipMesh defaults it when absent.
	var energy: Variant = raw.get("glow_energy")
	if energy != null:
		if _is_num(energy):
			definition["glow_energy"] = energy
		else:
			push_error("Hull type '%s' has a non-numeric glow_energy — ignoring it" % type)
	return definition


## One hull's deck: a center point, an inner_scale and the two colors the
## ring quads and center cap are painted from. An invalid deck drops the
## whole hull (ShipMesh cannot derive the ring without it).
static func _valid_deck(type: Variant, raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var center: Array = _valid_point(raw.get("center"))
	if center.is_empty():
		return {}
	var scale: Variant = raw.get("inner_scale")
	if not _is_num(scale):
		return {}
	var base := _valid_color(type, "deck base_color", raw.get("base_color"))
	if base.is_empty():
		return {}
	var deck := _valid_color(type, "deck deck_color", raw.get("deck_color"))
	if deck.is_empty():
		return {}
	return {
		"center": center,
		"inner_scale": scale,
		"base_color": base,
		"deck_color": deck,
	}


## One explicit facet: a poly (>= 3 points), a normal direction pair, a
## tilt strength and a color. Malformed facets are skipped, not fatal.
static func _valid_facet(type: Variant, raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		push_error("Hull type '%s' has a facet that is not an object — skipping it" % type)
		return {}
	var poly: Array = _valid_point_list(raw.get("poly"), 3)
	if poly.is_empty():
		push_error("Hull type '%s' has a facet without a valid poly — skipping it" % type)
		return {}
	var normal: Array = _valid_point(raw.get("normal"))
	if normal.is_empty():
		push_error("Hull type '%s' has a facet without a valid normal — skipping it" % type)
		return {}
	var tilt: Variant = raw.get("tilt")
	if not _is_num(tilt):
		push_error("Hull type '%s' has a facet without a numeric tilt — skipping it" % type)
		return {}
	var color := _valid_color(type, "facet color", raw.get("color"))
	if color.is_empty():
		return {}
	return {"poly": poly, "normal": normal, "tilt": tilt, "color": color}


## One albedo trim: a stroke (from/to point pairs plus an optional radius)
## or a poly fill, always with a color. Malformed trims are skipped.
static func _valid_trim(type: Variant, raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		push_error("Hull type '%s' has a trim that is not an object — skipping it" % type)
		return {}
	var color := _valid_color(type, "trim color", raw.get("color"))
	if color.is_empty():
		return {}
	if raw.has("poly"):
		var poly: Array = _valid_point_list(raw.get("poly"), 3)
		if poly.is_empty():
			push_error("Hull type '%s' has a trim without a valid poly — skipping it" % type)
			return {}
		return {"poly": poly, "color": color}
	if raw.has("from") and raw.has("to"):
		var a: Array = _valid_point(raw.get("from"))
		var b: Array = _valid_point(raw.get("to"))
		if a.is_empty() or b.is_empty():
			push_error("Hull type '%s' has a trim without valid from/to points — skipping it" % type)
			return {}
		var radius: Variant = raw.get("radius", 0)
		if not _is_num(radius):
			push_error("Hull type '%s' has a trim with a non-numeric radius — skipping it" % type)
			return {}
		return {"from": a, "to": b, "color": color, "radius": radius}
	push_error("Hull type '%s' has a trim that is neither a poly nor a from/to stroke — skipping it" % type)
	return {}


## One engine-glow core: a poly (>= 3 points) and a color. Malformed cores
## are skipped.
static func _valid_glow_core(type: Variant, raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		push_error("Hull type '%s' has a glow core that is not an object — skipping it" % type)
		return {}
	var poly: Array = _valid_point_list(raw.get("poly"), 3)
	if poly.is_empty():
		push_error("Hull type '%s' has a glow core without a valid poly — skipping it" % type)
		return {}
	var color := _valid_color(type, "glow core color", raw.get("color"))
	if color.is_empty():
		return {}
	return {"poly": poly, "color": color}


## A color string, validated as an HTML hex string ("#RGB", "#RGBA",
## "#RRGGBB" or "#RRGGBBAA"); empty when invalid (the log site is here,
## naming the hull and the part that uses it).
static func _valid_color(type: Variant, part: String, raw: Variant) -> String:
	if raw is String and Color.html_is_valid(raw):
		return raw
	push_error("Hull type '%s' has an invalid %s — skipping the part that uses it" % [type, part])
	return ""


## One [x, y] point pair; empty when raw is not a pair of numbers.
static func _valid_point(raw: Variant) -> Array:
	if not raw is Array or raw.size() != 2:
		return []
	if not (_is_num(raw[0]) and _is_num(raw[1])):
		return []
	return raw


## A list of >= min_count valid point pairs; empty when the list itself is
## invalid (any bad point drops the whole list — a partial polygon is
## meaningless).
static func _valid_point_list(raw: Variant, min_count: int) -> Array:
	if not raw is Array or raw.size() < min_count:
		return []
	for p in raw:
		if _valid_point(p).is_empty():
			return []
	return raw


## A missing or non-array optional list reads as empty.
static func _as_array(raw: Variant) -> Array:
	return raw if raw is Array else []


static func _is_num(value: Variant) -> bool:
	return value is int or value is float