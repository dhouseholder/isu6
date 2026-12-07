# save_game.gd
# Global save-game autoload: the file I/O behind the save system. The world
# serializes its state (world.gd's _save_dict) and writes it here as JSON
# under user://; the title screen's Continue button reads it back and the
# world consumes it on its next startup (world._load_save). The path is a var
# so tests can point it at a temp file (the same pattern as
# World.fleet_data_path and Settings.config_path).
extends Node

## Path of the save file. A var so tests can redirect it.
var save_path := "user://savegame.json"

## The state the next world startup loads: set by continue_game() before
## switching scenes, consumed (cleared) by world._ready. Empty means "start a
## new game".
var loaded_state: Dictionary = {}


## True once a save file exists (a corrupt one still counts: continue_game()
## is what reports it).
func save_exists() -> bool:
	return FileAccess.file_exists(save_path)


## Writes `state` (the world's save dictionary) to save_path as JSON. False
## when the file cannot be written.
func save_game(state: Dictionary) -> bool:
	var file := FileAccess.open(save_path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(state))
	return true


## Reads the save file into loaded_state for the next world startup. False
## when there is no file, it cannot be read, or its content is not a JSON
## object (a corrupt save falls back to a new game).
func continue_game() -> bool:
	loaded_state = {}
	if not save_exists():
		return false
	var file := FileAccess.open(save_path, FileAccess.READ)
	if file == null:
		return false
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		return false
	loaded_state = parsed
	return true
