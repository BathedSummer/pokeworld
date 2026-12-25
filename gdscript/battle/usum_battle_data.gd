extends RefCounted
## Static mapping-data helper for the G3 battle UI.
##
## Reads the optional Chinese name mapping files produced by the mapping
## pipeline (data/usum/mapping/{species,moves,items,abilities}.json):
##   species:   {"schema":1,"species":[{speciesId,nationalDex,alolaDex,nameZh,...}]}
##   moves:     {"schema":1,"moves":[{moveId,nameZh,type,category,power,accuracy,pp}]}
##   items:     {"schema":1,"items":[{itemId,nameZh,kind,catchMultiplier}]}
##   abilities: {"schema":1,"abilities":[{abilityId,nameZh}]}
##
## The files are OPTIONAL. When a file (or an entry) is missing, lookups return
## "" and callers must fall back to the protocol-supplied English name / id.
## Never throws, never pushes errors for missing files.

const MAPPING_DIR := "res://data/usum/mapping/"

static var _loaded: bool = false
static var _species: Dictionary = {}
static var _moves: Dictionary = {}
static var _items: Dictionary = {}
static var _abilities: Dictionary = {}


## Forces a reload on the next lookup (used by tests / after mapping updates).
static func reload() -> void:
	_loaded = false
	_species.clear()
	_moves.clear()
	_items.clear()
	_abilities.clear()


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_species = _load_index("species.json", "species", "speciesId", "nameZh")
	_moves = _load_index("moves.json", "moves", "moveId", "nameZh")
	_items = _load_index("items.json", "items", "itemId", "nameZh")
	_abilities = _load_index("abilities.json", "abilities", "abilityId", "nameZh")


static func _load_index(file_name: String, list_key: String, id_key: String, name_key: String) -> Dictionary:
	var out: Dictionary = {}
	var path := MAPPING_DIR + file_name
	if not FileAccess.file_exists(path):
		return out
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return out
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return out
	var rows = (parsed as Dictionary).get(list_key, null)
	if not (rows is Array):
		return out
	for row in rows:
		if not (row is Dictionary):
			continue
		var d: Dictionary = row
		var id := str(d.get(id_key, ""))
		var name_zh := str(d.get(name_key, ""))
		if id != "" and name_zh != "":
			out[id] = name_zh
	return out


static func is_available() -> bool:
	_ensure_loaded()
	return not (_species.is_empty() and _moves.is_empty() and _items.is_empty() and _abilities.is_empty())


static func species_zh(species_id: String) -> String:
	if species_id == "":
		return ""
	_ensure_loaded()
	return str(_species.get(species_id, ""))


static func move_zh(move_id: String) -> String:
	if move_id == "":
		return ""
	_ensure_loaded()
	return str(_moves.get(move_id, ""))


static func item_zh(item_id: String) -> String:
	if item_id == "":
		return ""
	_ensure_loaded()
	return str(_items.get(item_id, ""))


static func ability_zh(ability_id: String) -> String:
	if ability_id == "":
		return ""
	_ensure_loaded()
	return str(_abilities.get(ability_id, ""))


## Display name for a battle side dictionary: nameZh -> protocol name -> id -> fallback.
static func side_display_name(side: Dictionary, fallback: String) -> String:
	var sid := str(side.get("speciesId", ""))
	var zh := species_zh(sid)
	if zh != "":
		return zh
	var nm := str(side.get("name", ""))
	if nm != "":
		return nm
	if sid != "":
		return sid
	return fallback


## Display name for a species id: nameZh -> id -> fallback.
static func species_display_name(species_id: String, fallback: String = "宝可梦") -> String:
	var zh := species_zh(species_id)
	if zh != "":
		return zh
	if species_id != "":
		return species_id
	return fallback


## Display name for a move dictionary: moves.json nameZh -> name -> id.
static func move_display_name(move: Dictionary) -> String:
	var id := str(move.get("id", move.get("moveId", "")))
	var zh := move_zh(id)
	if zh != "":
		return zh
	var nm := str(move.get("name", ""))
	if nm != "":
		return nm
	return id


## Display name for an item id: items.json nameZh -> id.
static func item_display_name(item_id: String) -> String:
	var zh := item_zh(item_id)
	if zh != "":
		return zh
	return item_id
