extends SceneTree
## Headless smoke test. Run from the project folder with:
##   godot --headless --script res://tests/smoke_test.gd
## Prints PASS/FAIL lines and exits with code 1 if anything failed.

var failures := 0


func check(condition: bool, label: String) -> void:
	print(("PASS  " if condition else "FAIL  ") + label)
	if not condition:
		failures += 1


func _initialize() -> void:
	test_rules()
	test_sight()
	test_world_gen()
	await test_scene_runs()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func test_rules() -> void:
	var board := Board.from_layout([
		"@B~",
		"..#",
		"S..",
	])
	var player := board.player()
	var brute := board.unit_at(Vector2i(1, 0))
	check(player != null and player.pos == Vector2i(0, 0), "layout places the survivor")
	check(board.enemies().size() == 2, "layout places two enemies")
	check(board.get_tile(Vector2i(2, 1)) == Board.Tile.ROCK, "layout places rocks")

	var reach := board.reachable_tiles(player.pos, 2)
	check(Vector2i(1, 1) in reach and not (Vector2i(1, 0) in reach), "movement avoids occupied tiles")

	board.push(brute, Vector2i.RIGHT)
	check(not brute.is_alive(), "pushing into water drowns")

	var spitter := board.unit_at(Vector2i(0, 2))
	spitter.intent_dir = Vector2i.UP
	check(board.intent_target(spitter) == player.pos, "ranged attack stops at first unit")

	EnemyAI.plan_turn(spitter, board, player)
	check(spitter.has_intent(), "AI always telegraphs an attack")


func test_sight() -> void:
	var board := Board.from_layout([
		"@...B......",
		"...........",
		"..........S",
	])
	var player := board.player()
	var near := board.unit_at(Vector2i(4, 0))
	var far := board.unit_at(Vector2i(10, 2))
	check(Board.can_see(player.pos, Vector2i(4, 4)) and not Board.can_see(player.pos, Vector2i(5, 0)), "sight is a 9x9 square")
	check(EnemyAI.take_turn(near, board, player) and near.has_intent(), "a monster that sees you telegraphs")
	check(not EnemyAI.take_turn(far, board, player) and not far.has_intent(), "a monster that can't see you wanders")


func test_world_gen() -> void:
	var board := WorldGen.generate(12345)
	var player := board.player()
	check(board.width == WorldGen.WIDTH and board.height == WorldGen.HEIGHT, "world is %dx%d" % [WorldGen.WIDTH, WorldGen.HEIGHT])
	check(board.enemies().size() == WorldGen.ENEMY_COUNT, "world has %d monsters" % WorldGen.ENEMY_COUNT)
	var all_far := true
	for enemy in board.enemies():
		if Board.can_see(enemy.pos, player.pos):
			all_far = false
	check(all_far, "no monster starts in sight of the survivor")
	# Every monster stands next to a tile the survivor can walk to.
	var walkable := board.reachable_tiles(player.pos, 9999)
	var all_reachable := true
	for enemy in board.enemies():
		var touches := false
		for dir in Board.DIRECTIONS:
			if enemy.pos + dir in walkable or enemy.pos + dir == player.pos:
				touches = true
		if not touches:
			all_reachable = false
	check(all_reachable, "every monster can be reached")
	var again := WorldGen.generate(12345)
	check(again.player().pos == player.pos and again.enemies()[0].pos == board.enemies()[0].pos, "same seed, same world")


## Plays the real scene for a while: the survivor walks around and ends turns.
func test_scene_runs() -> void:
	var game: Node2D = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	var turns := 0
	for frame in 4000:
		await process_frame
		if game.phase == game.Phase.PLAYER:
			game.step(Board.DIRECTIONS.pick_random())
			if game.phase == game.Phase.PLAYER:
				game.end_player_turn()  # step was blocked
			turns += 1
		if game.phase == game.Phase.WON or game.phase == game.Phase.LOST or turns >= 60:
			break
	check(turns > 0, "the game loop runs")
	print("    played %d turns, phase %s, HP %d, monsters left %d" % [turns, game.Phase.keys()[game.phase], game.player.hp, game.board.enemies().size()])
	game.queue_free()
