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
	test_voxel_steps()
	test_falls()
	test_cover_and_windows()
	test_house()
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
	check(board.is_solid(Vector3i(2, 1, 0)) and board.is_solid(Vector3i(2, 1, 3)), "layout places walls taller than a person")
	check(board.is_solid(Vector3i(0, 0, -1)) and board.get_cell(Vector3i(0, 0, 1)) == Board.Cell.AIR, "solid below, air above")
	check(board.unit_at(Vector3i(1, 0, 2)) == brute and board.unit_at(Vector3i(1, 0, 3)) == null, "a creature is 3 voxels tall")

	var reach := board.reachable_tiles(player.pos, 2)
	check(Vector3i(1, 1, 0) in reach and not (Vector3i(1, 0, 0) in reach), "movement avoids occupied spots")

	board.push(brute, Vector2i.RIGHT)
	check(not brute.is_alive(), "pushing into water drowns")

	var spitter := board.unit_at(Vector3i(0, 2, 0))
	spitter.intent_dir = Vector2i.UP
	check(Board.in_body(player.pos, board.intent_target(spitter)), "ranged attack stops at the first creature")

	EnemyAI.plan_turn(spitter, board, player)
	check(spitter.has_intent(), "AI always telegraphs an attack")


func test_sight() -> void:
	var r := Board.SIGHT_RADIUS
	var rows: Array = []
	for y in r + 3:
		rows.append(".".repeat(r + 6))
	var board := Board.from_layout(rows)
	var player := Unit.new("survivor", Vector3i(0, 0, 0))
	var near := Unit.new("brute", Vector3i(r, 0, 0))
	var far := Unit.new("spitter", Vector3i(r + 3, 2, 0))
	board.units.append_array([player, near, far])
	check(board.can_see(player.pos, Vector3i(r, r, 0)) and not board.can_see(player.pos, Vector3i(r + 1, 0, 0)), "sight is a %dx%d square" % [2 * r + 1, 2 * r + 1])
	check(EnemyAI.take_turn(near, board, player) and near.has_intent(), "a monster that sees you telegraphs")
	check(not EnemyAI.take_turn(far, board, player) and not far.has_intent(), "a monster that can't see you wanders")
	board.fill_column(1, 1, 0, 3, Board.Cell.ROCK)
	check(not board.can_see(Vector3i(0, 0, 0), Vector3i(2, 2, 0)), "a wall taller than you blocks sight")


## A slope of single steps, a two-voxel ledge and a low ceiling.
##   heights along y=0:  0 1 2 4   (the last one is a ledge)
func test_voxel_steps() -> void:
	var board := Board.from_layout([
		".......",
		".......",
	])
	board.fill_column(1, 0, 0, 0, Board.Cell.ROCK)  # stand at 1
	board.fill_column(2, 0, 0, 1, Board.Cell.CONCRETE)  # stand at 2
	board.fill_column(3, 0, 0, 3, Board.Cell.CONCRETE)  # stand at 4: two higher
	check(board.step_target(Vector3i(0, 0, 0), Vector2i.RIGHT) == Vector3i(1, 0, 1), "you can step up one voxel without a ramp")
	check(board.step_target(Vector3i(1, 0, 1), Vector2i.RIGHT) == Vector3i(2, 0, 2), "...and another, like stairs")
	check(board.step_target(Vector3i(2, 0, 2), Vector2i.RIGHT) == Board.NOWHERE, "two voxels up is a ledge you can't walk")
	check(board.step_target(Vector3i(2, 0, 2), Vector2i.LEFT) == Vector3i(1, 0, 1), "you can step down one voxel")
	check(Vector3i(2, 0, 2) in board.reachable_tiles(Vector3i(0, 1, 0), 4), "pathfinding climbs single steps")
	# A ceiling 3 voxels over the bottom of the slope: room to stand, not to step up.
	board.set_cell(Vector3i(0, 0, 3), Board.Cell.CONCRETE)
	check(board.is_standable(Vector3i(0, 0, 0)), "3 voxels of headroom is enough to stand")
	check(board.step_target(Vector3i(0, 0, 0), Vector2i.RIGHT) == Board.NOWHERE, "no stepping up under a low ceiling")
	check(board.roof_above(Vector3i(0, 0, 0)) == Vector3i(0, 0, 3) and board.roof_above(Vector3i(0, 1, 0)) == Board.NOWHERE, "the game knows when you are under a roof")


## A platform 2 voxels up and another 6 voxels up, with low ground beside them.
func test_falls() -> void:
	check(Board.fall_damage(2) == 0 and Board.fall_damage(3) == 1 and Board.fall_damage(Board.FLOOR_HEIGHT) == 2, "falls: 1.2 m is safe, one storey hurts 2")
	var board := Board.from_layout([
		"....",
	])
	board.fill_column(0, 0, 0, 5, Board.Cell.CONCRETE)  # stand at 6
	board.fill_column(2, 0, 0, 1, Board.Cell.CONCRETE)  # stand at 2
	var brute := Unit.new("brute", Vector3i(0, 0, 6))
	var spitter := Unit.new("spitter", Vector3i(2, 0, 2))
	board.units.append_array([brute, spitter])
	board.push(brute, Vector2i.RIGHT)
	check(brute.pos == Vector3i(1, 0, 0) and brute.hp == brute.max_hp - Board.fall_damage(6), "pushed off a roof: fall 3.6 m and take damage")
	board.push(spitter, Vector2i.RIGHT)
	check(spitter.pos == Vector3i(3, 0, 0) and spitter.hp == spitter.max_hp, "pushed off a 1.2 m ledge: no damage")
	var pushed := Unit.new("brute", Vector3i(1, 0, 0))
	board.units.clear()
	board.units.append(pushed)
	board.push(pushed, Vector2i.LEFT)
	check(pushed.pos == Vector3i(1, 0, 0) and pushed.hp == pushed.max_hp - 1, "pushed into a wall: 1 damage")


## A wall 2 voxels high (waist to chest) and a wall with a window.
func test_cover_and_windows() -> void:
	var board := Board.from_layout([
		"..........",
		"..........",
	])
	board.fill_column(3, 0, 0, 1, Board.Cell.CONCRETE)  # low wall
	var spitter := Unit.new("spitter", Vector3i(0, 0, 0))
	var player := Unit.new("survivor", Vector3i(6, 0, 0))
	board.units.append_array([spitter, player])
	check(board.can_see(spitter.pos, player.pos), "you can see over a low wall")
	spitter.intent_dir = Vector2i.RIGHT
	check(board.intent_target(spitter) == Vector3i(3, 0, 1), "a low wall stops shots (cover)")
	# A full-height wall with a window opening at eye level in row 1.
	board.fill_column(3, 1, 0, 3, Board.Cell.CONCRETE)
	board.fill_column(3, 1, 1, 2, Board.Cell.AIR)
	check(board.can_see(Vector3i(0, 1, 0), Vector3i(6, 1, 0)), "you can see through a window")
	check(board.step_target(Vector3i(2, 1, 0), Vector2i.RIGHT) == Board.NOWHERE, "you can't walk through a window")


## One generated house on flat ground: you can walk in, climb the stairs and
## stand on the floor above, which is under a roof.
func test_house() -> void:
	var board := Board.create(WorldGen.WIDTH, WorldGen.HEIGHT)
	for y in board.height:
		for x in board.width:
			board.fill_column(x, y, Board.MIN_Z, -1, Board.Cell.EARTH)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var rect := Rect2i(10, 10, 12, 9)
	WorldGen._build_house(board, rect, 3, 0, rng)
	var walk := board.path_distances(Vector3i(5, 5, 0))
	var floors_reached := {}
	for p: Vector3i in walk:
		if rect.has_point(Vector2i(p.x, p.y)) and p.z % Board.FLOOR_HEIGHT == 0:
			floors_reached[p.z / Board.FLOOR_HEIGHT] = true
	check(floors_reached.size() == 3, "a 3-storey house: every floor can be reached on foot (%s)" % [floors_reached.keys()])
	var inside := Vector3i(rect.position.x + rect.size.x - 3, rect.position.y + 3, Board.FLOOR_HEIGHT)
	check(walk.has(inside) and board.roof_above(inside).z == 2 * Board.FLOOR_HEIGHT - 1, "the first floor has the next slab as its roof")
	check(board.get_cell(Vector3i(rect.position.x, rect.position.y, 3 * Board.FLOOR_HEIGHT - 1)) == Board.Cell.CONCRETE, "the house has a concrete roof")


func test_world_gen() -> void:
	var board := WorldGen.generate(12345)
	var player := board.player()
	check(board.width == WorldGen.WIDTH and board.height == WorldGen.HEIGHT, "world is %dx%d voxels (%.0f m)" % [WorldGen.WIDTH, WorldGen.HEIGHT, WorldGen.WIDTH * Board.VOXEL_METERS])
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
	var heights := {}
	var upper_floors := 0
	var concrete := 0
	var water := 0
	var leaves := 0
	for p: Vector3i in walk:
		heights[p.z] = true
		# Standing on a slab with a room under it: an upper floor.
		if board.get_cell(p + Board.DOWN) == Board.Cell.CONCRETE and board.get_cell(p + Board.DOWN * 2) == Board.Cell.AIR:
			upper_floors += 1
	for y in board.height:
		for x in board.width:
			for z in range(Board.MIN_Z, Board.MAX_Z + 1):
				match board.get_cell(Vector3i(x, y, z)):
					Board.Cell.CONCRETE:
						concrete += 1
					Board.Cell.WATER:
						water += 1
					Board.Cell.LEAVES:
						leaves += 1
	check(heights.size() >= 5, "you can walk at many heights (%d)" % heights.size())
	check(concrete > 0 and upper_floors > 0, "the world has buildings (%d concrete voxels) with upper floors you can reach (%d spots)" % [concrete, upper_floors])
	check(water > 0 and leaves > 0, "the world has lakes (%d) and trees (%d leaves)" % [water, leaves])
	var house_in_sight := false
	for dy in range(-Board.SIGHT_RADIUS, Board.SIGHT_RADIUS + 1):
		for dx in range(-Board.SIGHT_RADIUS, Board.SIGHT_RADIUS + 1):
			var column := Vector2i(player.pos.x + dx, player.pos.y + dy)
			if board.in_columns(column) and board.get_cell(board.surface_below(column, Board.MAX_Z)) == Board.Cell.CONCRETE:
				house_in_sight = true
	check(house_in_sight, "you wake up with a building in view")
	var again := WorldGen.generate(12345)
	check(again.player().pos == player.pos and again.enemies()[0].pos == board.enemies()[0].pos, "same seed, same world")


## Plays the real scene for a while: the survivor walks around and ends turns.
func test_scene_runs() -> void:
	var game: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	var turns := 0
	var heights_visited := {}
	for frame in 4000:
		await process_frame
		if game.phase == game.Phase.PLAYER:
			game.step(Board.DIRECTIONS.pick_random())
			if game.phase == game.Phase.PLAYER:
				game.end_player_turn()  # step was blocked
			turns += 1
			heights_visited[game.player.pos.z] = true
		if game.phase == game.Phase.WON or game.phase == game.Phase.LOST or turns >= 60:
			break
	check(turns > 0, "the game loop runs")
	check(game.terrain.mesh != null, "the 3D view has a terrain mesh")
	check(game.pick_column(game.VIEW_SIZE / 2) == Vector2i(game.player.pos.x, game.player.pos.y), "clicking the middle of the view picks the survivor's spot")
	print("    played %d turns, phase %s, HP %d, monsters left %d, heights visited %s" % [turns, game.Phase.keys()[game.phase], game.player.hp, game.board.enemies().size(), heights_visited.keys()])
	game.queue_free()
