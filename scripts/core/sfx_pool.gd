class_name SfxPool
extends Node
## Small fixed pool of AudioStreamPlayers: no allocation per sound. Oldest voice is reused when all are busy.

@export var voices := 6
@export var bus := &"Master"

var _players: Array[AudioStreamPlayer] = []
var _next := 0
var plays := 0  # counted for tests/diagnostics


func _ready() -> void:
	for i in maxi(voices, 1):
		var p := AudioStreamPlayer.new()
		p.bus = bus
		add_child(p)
		_players.append(p)


func play(stream: AudioStream, volume_db: float = 0.0, pitch: float = 1.0) -> void:
	if stream == null or _players.is_empty():
		return
	var chosen: AudioStreamPlayer = null
	for p in _players:
		if not p.playing:
			chosen = p
			break
	if chosen == null:
		chosen = _players[_next]
		_next = (_next + 1) % _players.size()
	chosen.stream = stream
	chosen.volume_db = volume_db
	chosen.pitch_scale = pitch
	chosen.play()
	plays += 1
