class_name EnemyAI
extends RefCounted
## Decides where each enemy moves and which way it will attack.
## Enemies always commit (telegraph) their attack BEFORE the player acts,
## so the player can dodge it or push the enemy so it hits something else.


const WANDER_CHANCE := 0.6  # chance an unaware monster takes a random step


## One monster's turn. If it can see the target it closes in and telegraphs
## an attack (returns true). Otherwise it wanders at random (returns false).
static func take_turn(enemy: Unit, board: Board, target: Unit) -> bool:
	if Board.can_see(enemy.pos, target.pos):
		plan_turn(enemy, board, target)
		return true
	wander(enemy, board)
	return false


static func wander(enemy: Unit, board: Board) -> void:
	enemy.intent_dir = Vector2i.ZERO
	if randf() > WANDER_CHANCE:
		return
	var dir: Vector2i = Board.DIRECTIONS.pick_random()
	if board.is_free(enemy.pos + dir):
		enemy.pos += dir


## Moves `enemy` to its favourite reachable tile and sets its attack direction.
static func plan_turn(enemy: Unit, board: Board, target: Unit) -> void:
	var options := board.reachable_tiles(enemy.pos, enemy.move_range)
	options.append(enemy.pos)  # standing still is allowed
	var best_tile := enemy.pos
	var best_score := -INF
	for tile in options:
		# A tiny random bonus breaks ties so enemies feel less robotic.
		var score := score_tile(enemy, tile, board, target) + randf() * 0.1
		if score > best_score:
			best_score = score
			best_tile = tile
	enemy.pos = best_tile
	enemy.intent_dir = direction_toward(enemy.pos, target.pos)


## Higher score = better place for this enemy to end its move.
static func score_tile(enemy: Unit, tile: Vector2i, board: Board, target: Unit) -> float:
	var dist := Board.distance(tile, target.pos)
	if enemy.attack_type == "ranged":
		# Spitters want a clear straight shot from a few tiles away.
		var lined_up := tile.x == target.pos.x or tile.y == target.pos.y
		if lined_up and dist >= 2:
			var dir := direction_toward(tile, target.pos)
			if board.trace_line(tile, dir, enemy) == target.pos:
				return 100.0 - absi(dist - 3)
		var off_axis := mini(absi(tile.x - target.pos.x), absi(tile.y - target.pos.y))
		return -2.0 * off_axis - 0.5 * dist
	# Brutes just want to stand next to their target.
	if dist == 1:
		return 100.0
	return -float(dist)


## The main cardinal direction from `from` toward `to`.
static func direction_toward(from: Vector2i, to: Vector2i) -> Vector2i:
	var diff := to - from
	if diff == Vector2i.ZERO:
		return Vector2i.RIGHT
	if absi(diff.x) >= absi(diff.y):
		return Vector2i(signi(diff.x), 0)
	return Vector2i(0, signi(diff.y))
