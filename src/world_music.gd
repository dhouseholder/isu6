# world_music.gd
# World-scene background music: cycles through the royalty-free tracks,
# shuffled without repeats within a pass, 15 dB below full volume, forever; a
# reshuffled pass never restarts the track that just ended. Muted while the
# Settings autoload's music_enabled is off (the settings menu's checkbox).
#
# The tracks are assigned in the scene (the `tracks` array, one entry per
# royalty-free MP3), NOT discovered at runtime: exported games ship only
# the imported .mp3str resources (resolved by uid) — the source .mp3 files
# and a usable res:// directory listing do not exist inside a package — so
# a DirAccess scan plus path loads would only ever work in the editor.
extends AudioStreamPlayer

## The playlist, assigned in world.tscn (one entry per royalty-free track).
@export var tracks: Array[AudioStream] = []

var _order: Array[int] = []
var _next := 0
var _last := -1
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	volume_db = -15.0  # 15 dB below full volume
	if tracks.is_empty():
		# Warn, never error: headless test logs must stay SCRIPT ERROR-free.
		push_warning("WorldMusic: no tracks assigned in the scene")
		return
	_shuffle()
	# The settings autoload mutes all music: stay silent when it is off (the
	# playlist is still shuffled, so enabling music mid-game starts a track).
	if Settings.music_enabled:
		_play_current()
	finished.connect(_play_next)
	Settings.music_enabled_changed.connect(_on_music_enabled_changed)


## The settings checkbox flipped: pause the player while off, and resume the
## track when back on (or start the playlist if music was off at load, when
## no track ever got going). AudioStreamPlayer has no pause(): stream_paused
## holds the playback position, and resuming means unpausing and playing in
## the same frame (unpausing on its own does not restart playback).
func _on_music_enabled_changed(enabled: bool) -> void:
	if enabled:
		if stream == null:
			_play_current()
		else:
			stream_paused = false
			play()
	else:
		stream_paused = true


func _shuffle() -> void:
	_order.clear()
	for i in tracks.size():
		_order.append(i)
	for i in range(_order.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp: int = _order[i]
		_order[i] = _order[j]
		_order[j] = tmp
	_next = 0
	# A reshuffled pass must not restart the track that just ended.
	if tracks.size() > 1 and _order[0] == _last:
		var k := _rng.randi_range(1, _order.size() - 1)
		var tmp: int = _order[0]
		_order[0] = _order[k]
		_order[k] = tmp


func _play_current() -> void:
	stream = tracks[_order[_next]]
	play()
	_last = _order[_next]


func _play_next() -> void:
	_next += 1
	if _next >= tracks.size():
		_shuffle()
	_play_current()
