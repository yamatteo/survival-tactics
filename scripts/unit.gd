class_name Unit
extends RefCounted
## A single creature on the board: the survivor (player) or an enemy.
## All tunable numbers live in STATS, so balancing is a one-line change.
## "move" is in voxels (60 cm each) per turn.

const STATS := {
	"survivor": {"name": "Survivor", "letter": "@", "team": "player", "hp": 5, "move": 5, "damage": 1, "attack": "shove"},
	"brute": {"name": "Brute", "letter": "B", "team": "enemy", "hp": 3, "move": 5, "damage": 2, "attack": "melee"},
	"spitter": {"name": "Spitter", "letter": "S", "team": "enemy", "hp": 2, "move": 4, "damage": 1, "attack": "ranged"},
}

var kind: String
var display_name: String
var letter: String
var team: String
var pos: Vector3i  # (x, y, z) of the voxel its feet are in
var hp: int
var max_hp: int
var move_range: int
var damage: int
var attack_type: String  # "shove", "melee" (adjacent voxel) or "ranged" (straight line)

## Direction of the attack this enemy will make when the player ends the turn.
## Vector2i.ZERO means "no attack planned".
var intent_dir := Vector2i.ZERO


func _init(p_kind: String, p_pos: Vector3i) -> void:
	var stats: Dictionary = STATS[p_kind]
	kind = p_kind
	pos = p_pos
	display_name = stats["name"]
	letter = stats["letter"]
	team = stats["team"]
	max_hp = stats["hp"]
	hp = max_hp
	move_range = stats["move"]
	damage = stats["damage"]
	attack_type = stats["attack"]


func is_alive() -> bool:
	return hp > 0


func is_enemy() -> bool:
	return team == "enemy"


func has_intent() -> bool:
	return intent_dir != Vector2i.ZERO
