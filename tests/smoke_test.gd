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
	await test_full_game()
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


## Plays the real scene: the survivor never acts, just ends turns.
func test_full_game() -> void:
	var game: Node2D = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	var ended_turns := 0
	for frame in 3000:
		await process_frame
		if game.phase == game.Phase.PLAYER:
			game.end_player_turn()
			ended_turns += 1
		if game.phase == game.Phase.WON or game.phase == game.Phase.LOST:
			break
	check(game.phase == game.Phase.WON or game.phase == game.Phase.LOST, "a passive game reaches an ending")
	print("    ended %d turns, final phase %s, HP %d" % [ended_turns, game.Phase.keys()[game.phase], game.player.hp])
	game.queue_free()
