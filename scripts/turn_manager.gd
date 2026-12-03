extends Node
class_name TurnManager

## Turn state: player is either inputting orders or orders are resolving.
enum TurnPhase { INPUT, RESOLVE }

var phase := TurnPhase.INPUT

## Movement orders queued this turn. Each is {ship: node, target: Vector2i}.
var movement_orders := []

signal turn_ended

func reset_for_turn() -> void:
	phase = TurnPhase.INPUT
	movement_orders = []

func queue_movement(ship: Node, target: Vector2i) -> void:
	if phase != TurnPhase.INPUT:
		return
	movement_orders.append({ship = ship, target = target})

func is_input_phase() -> bool:
	return phase == TurnPhase.INPUT

func end_player_turn() -> void:
	if phase != TurnPhase.INPUT:
		return
	phase = TurnPhase.RESOLVE
	turn_ended.emit()