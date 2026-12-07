# settings.gd
# Global settings autoload: the options that persist between launches, saved
# with a ConfigFile under user://. Music on/off is the first option; future
# options get a field here and a row in the settings menu.
#
# Audio players (WorldMusic, the title screen) read music_enabled and react to
# music_enabled_changed, so the settings menu's checkbox mutes everything at
# once. The config path is a var so tests can point it at a temp file (the
# same pattern as World.fleet_data_path).
extends Node

## Emitted after music_enabled changes; audio players pause/resume here.
signal music_enabled_changed(enabled: bool)

## Path of the settings file. A var so tests can redirect it.
var config_path := "user://settings.cfg"

## Whether music plays. True by default; toggled from the settings menu.
var music_enabled := true


func _ready() -> void:
	_load()


## Sets music_enabled, persists it and notifies listeners. A no-op when the
## value does not change.
func set_music_enabled(enabled: bool) -> void:
	if music_enabled == enabled:
		return
	music_enabled = enabled
	_save()
	music_enabled_changed.emit(enabled)


func _load() -> void:
	var cf := ConfigFile.new()
	# A missing file is fine: the first launch keeps the defaults.
	if cf.load(config_path) != OK:
		return
	music_enabled = cf.get_value("audio", "music_enabled", true)


func _save() -> void:
	var cf := ConfigFile.new()
	cf.set_value("audio", "music_enabled", music_enabled)
	cf.save(config_path)
