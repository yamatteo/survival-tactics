class_name EnemyAI
extends RefCounted
## Decides where each enemy moves and which way it will attack.
## Enemies always commit (telegraph) their attack BEFORE the player acts,
## so the player can dodge it or push the enemy so it hits something else.

const WANDER_CHANCE := 0.6  # chance an unaware monster takes a random step


## One monster's turn. If it can see the target it closes in and telegraphs
## an attack (returns true). Otherwise it wanders at random (returns false).
static func take_turn(enemy: Unit, board: Board, target: Unit) -> bool:
	if board.can_see(enemy.pos, target.pos):
		plan_turn(enemy, board, target)
		return true
	wander(enemy, board)
	return false


static func wander(enemy: Unit, board: Board) -> void:
	enemy.intent_dir = Vector2i.ZERO
	if randf() > WANDER_CHANCE:
		return
	var next := board.step_target(enemy.pos, Board.DIRECTIONS.pick_random())
	if next != Board.NOWHERE and board.is_free(next):
		enemy.pos = next


## Moves `enemy` to its favourite reachable tile and sets its attack direction.
static func plan_turn(enemy: Unit, board: Board, target: Unit) -> void:
	var walk := board.path_distances(target.pos)  # how far each tile is from the target, on foot
	var options := board.reachable_tiles(enemy.pos, enemy.move_range)
	options.append(enemy.pos)  # standing still is allowed
	var best_tile := enemy.pos
	var best_score := -INF
	for tile in options:
		# A tiny random bonus breaks ties so enemies feel less robotic.
		var score := score_tile(enemy, tile, board, target, walk) + randf() * 0.1
		if score > best_score:
			best_score = score
			best_tile = tile
	enemy.pos = best_tile
	enemy.intent_dir = direction_toward(enemy.pos, target.pos)


## Higher score = better place for this enemy to end its move.
static func score_tile(enemy: Unit, tile: Vector3i, board: Board, target: Unit, walk: Dictionary) -> float:
	var walk_dist: float = walk.get(tile, 99)
	var dir := direction_toward(tile, target.pos)
	var would_hit := board.attack_target(enemy, tile, dir) == target.pos
	if enemy.attack_type == "ranged":
		# Spitters want a clear straight shot from a few tiles away.
		var dist := Board.sight_distance(tile, target.pos)
		if would_hit and dist >= 2:
			return 100.0 - absi(dist - 3)
		var off_axis := mini(absi(tile.x - target.pos.x), absi(tile.y - target.pos.y))
		return -2.0 * off_axis - 0.5 * walk_dist
	# Brutes want to stand where their swing connects.
	if would_hit:
		return 100.0
	return -walk_dist


## The main compass direction from `from` toward `to`, seen from above.
static func direction_toward(from: Vector3i, to: Vector3i) -> Vector2i:
	var dx := to.x - from.x
	var dy := to.y - from.y
	if dx == 0 and dy == 0:
		return Vector2i.RIGHT
	if absi(dx) >= absi(dy):
		return Vector2i(signi(dx), 0)
	return Vector2i(0, signi(dy))
