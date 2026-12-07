# world_music.gd
# World-scene background music: cycles through the royalty-free MP3s in
# res://audio/music. Autoplays when the world loads, full volume, forever:
# each pass is a Fisher-Yates shuffle of all tracks with no repeats within
# the pass, and a fresh pass never restarts the track that just ended.
# Music order affects no gameplay state, so determinism is untouched.
# The title screen keeps its own track (title_screen.tscn) — this player
# only exists in the world scene.
extends AudioStreamPlayer

const MUSIC_DIR := "res://audio/music"

## Sorted track filenames found in MUSIC_DIR (exposed for tests).
var tracks: PackedStringArray = []

var _order: Array[int] = []
var _next := 0
var _last := -1
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	volume_db = 0.0  # full volume
	_scan_tracks()
	if tracks.is_empty():
		# Warn, never error: headless test logs must stay SCRIPT ERROR-free.
		push_warning("WorldMusic: no MP3s found in %s" % MUSIC_DIR)
		return
	_shuffle()
	_play_current()
	finished.connect(_play_next)


func _scan_tracks() -> void:
	tracks.clear()
	var dir := DirAccess.open(MUSIC_DIR)
	if dir == null:
		return
	for file in dir.get_files():
		if file.get_extension().to_lower() == "mp3":
			tracks.append(file)
	tracks.sort()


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
	stream = load(MUSIC_DIR.path_join(tracks[_order[_next]]))
	play()
	_last = _order[_next]


func _play_next() -> void:
	_next += 1
	if _next >= _order.size():
		_shuffle()
	_play_current()
