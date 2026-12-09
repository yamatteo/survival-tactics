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
	test_levels()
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
	var brute := board.unit_at(Vector3i(1, 0, 0))
	check(player != null and player.pos == Vector3i(0, 0, 0), "layout places the survivor")
	check(board.enemies().size() == 2, "layout places two enemies")
	check(board.get_cell(Vector3i(2, 1, 0)) == Board.Cell.WALL, "layout places rocks")
	check(board.get_cell(Vector3i(0, 0, -1)) == Board.Cell.WALL and board.get_cell(Vector3i(0, 0, 1)) == Board.Cell.AIR, "solid below, air above")

	var reach := board.reachable_tiles(player.pos, 2)
	check(Vector3i(1, 1, 0) in reach and not (Vector3i(1, 0, 0) in reach), "movement avoids occupied tiles")

	board.push(brute, Vector2i.RIGHT)
	check(not brute.is_alive(), "pushing into water drowns")

	var spitter := board.unit_at(Vector3i(0, 2, 0))
	spitter.intent_dir = Vector2i.UP
	check(board.intent_target(spitter) == player.pos, "ranged attack stops at first unit")

	EnemyAI.plan_turn(spitter, board, player)
	check(spitter.has_intent(), "AI always telegraphs an attack")


func test_sight() -> void:
	var board := Board.from_layout([
		"@...B......",
		"...........",
		"..........S",
		"..#........",
		"..#B.......",
	])
	var player := board.player()
	var near := board.unit_at(Vector3i(4, 0, 0))
	var far := board.unit_at(Vector3i(10, 2, 0))
	var hidden := board.unit_at(Vector3i(3, 4, 0))
	check(board.can_see(player.pos, Vector3i(4, 4, 0)) and not board.can_see(player.pos, Vector3i(5, 0, 0)), "sight is a 9x9 square")
	check(EnemyAI.take_turn(near, board, player) and near.has_intent(), "a monster that sees you telegraphs")
	check(not EnemyAI.take_turn(far, board, player) and not far.has_intent(), "a monster that can't see you wanders")
	check(not board.can_see(player.pos, hidden.pos), "rocks block sight")


## A two-level world: a plateau at level 1 with a ramp at its foot.
##   level 0:  @ stands at the foot, ^ leads up east, # is the plateau body
##   level 1:  the plateau top (.) with air (_) over the lowland
func test_levels() -> void:
	var board := Board.from_layers({
		0: [
			"..^##",
			"@...#",
			".....",
		],
		1: [
			"___..",
			"____.",
			"_____",
		],
	})
	var player := board.player()
	var ramp := Vector3i(2, 0, 0)
	var top := Vector3i(3, 0, 1)
	check(board.step_target(ramp, Vector2i.RIGHT) == top, "a ramp leads up one level")
	check(board.step_target(top, Vector2i.LEFT) == ramp, "you can walk back down the ramp")
	check(board.step_target(Vector3i(3, 1, 0), Vector2i.RIGHT) == Board.NOWHERE, "a cliff blocks walking")
	check(top in board.reachable_tiles(player.pos, 4), "pathfinding climbs ramps")
	check(board.surface_below(Vector2i(0, 0), 1) == Vector3i(0, 0, 0), "looking down finds the floor below")

	var brute := Unit.new("brute", Vector3i(4, 1, 1))
	board.units.append(brute)
	board.push(brute, Vector2i.DOWN)
	check(brute.pos == Vector3i(4, 2, 0) and brute.hp == brute.max_hp - Board.FALL_DAMAGE_PER_LEVEL, "pushed off a cliff: fall and take damage")

	check(board.has_line_of_sight(Vector3i(4, 0, 1), Vector3i(0, 2, 0)), "from the plateau you see the lowland")
	# Raise a ridge between (0,1) and (4,1).
	board.set_cell(Vector3i(2, 1, 0), Board.Cell.WALL)
	board.set_cell(Vector3i(2, 1, 1), Board.Cell.FLOOR)
	check(not board.has_line_of_sight(Vector3i(0, 1, 0), Vector3i(4, 1, 0)), "a ridge in between blocks sight")


func test_world_gen() -> void:
	var board := WorldGen.generate(12345)
	var player := board.player()
	check(board.width == WorldGen.WIDTH and board.height == WorldGen.HEIGHT, "world is %dx%d" % [WorldGen.WIDTH, WorldGen.HEIGHT])
	check(board.enemies().size() == WorldGen.ENEMY_COUNT, "world has %d monsters" % WorldGen.ENEMY_COUNT)
	var all_far := true
	for enemy in board.enemies():
		if Board.sight_distance(enemy.pos, player.pos) <= Board.SIGHT_RADIUS:
			all_far = false
	check(all_far, "no monster starts in sight of the survivor")
	var walk := board.path_distances(player.pos)
	var all_reachable := true
	for enemy in board.enemies():
		if not walk.has(enemy.pos):
			all_reachable = false
	check(all_reachable, "every monster can be reached on foot")
	var levels := {}
	var ramps := 0
	var water_below_zero := 0
	for y in board.height:
		for x in board.width:
			for z in range(Board.MIN_Z, Board.MAX_Z + 1):
				var p := Vector3i(x, y, z)
				var cell := board.get_cell(p)
				if board.is_standable(p):
					levels[z] = true
				if cell == Board.Cell.RAMP:
					ramps += 1
				if cell == Board.Cell.WATER and z < 0:
					water_below_zero += 1
	check(levels.size() >= 3, "the world has several walkable levels (%s)" % [levels.keys()])
	check(ramps > 0 and water_below_zero > 0, "the world has ramps (%d) and deep water (%d)" % [ramps, water_below_zero])
	var again := WorldGen.generate(12345)
	check(again.player().pos == player.pos and again.enemies()[0].pos == board.enemies()[0].pos, "same seed, same world")


## Plays the real scene for a while: the survivor walks around and ends turns.
func test_scene_runs() -> void:
	var game: Node2D = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	var turns := 0
	var levels_visited := {}
	for frame in 4000:
		await process_frame
		if game.phase == game.Phase.PLAYER:
			game.step(Board.DIRECTIONS.pick_random())
			if game.phase == game.Phase.PLAYER:
				game.end_player_turn()  # step was blocked
			turns += 1
			levels_visited[game.player.pos.z] = true
		if game.phase == game.Phase.WON or game.phase == game.Phase.LOST or turns >= 60:
			break
	check(turns > 0, "the game loop runs")
	print("    played %d turns, phase %s, HP %d, monsters left %d, levels visited %s" % [turns, game.Phase.keys()[game.phase], game.player.hp, game.board.enemies().size(), levels_visited.keys()])
	game.queue_free()
