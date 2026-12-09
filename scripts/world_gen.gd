class_name WorldGen
extends RefCounted
## Builds a random world from a height map: lowland at level 0, hills rising
## in terraces up to MAX_HILL, lakes sinking below level 0 and filled with
## water up to level 0, boulders, and ramps where terraces meet.
## The survivor starts near the centre; monsters spread across the parts of
## the map the survivor can walk to.

const WIDTH := 64
const HEIGHT := 64
const ENEMY_COUNT := 20
const SPITTER_SHARE := 0.4  # the rest are brutes

const NOISE_FREQUENCY := 0.03
const NOISE_OCTAVES := 2  # fewer = smoother, broader hills
const WATER_BELOW := -0.3  # noise under this is a lake...
const DEEP_WATER_BELOW := -0.45  # ...two levels deep under this
const HILL_ABOVE := 0.15  # noise over this is a hill...
const HILL_STEP := 0.09  # ...one level higher for every extra HILL_STEP
const MAX_HILL := 4
const BOULDER_CHANCE := 0.03  # lone rocks on open ground, for cover
const RAMP_CHANCE := 0.15  # chance a terrace edge tile becomes a ramp

const MIN_START_DISTANCE := 8  # monsters start at least this many tiles away
const MIN_OPEN_SHARE := 0.45  # reroll maps where less than this is walkable
const MAX_ATTEMPTS := 20


static func generate(world_seed: int) -> Board:
	var board: Board = null
	var open_tiles: Array[Vector3i] = []
	for attempt in MAX_ATTEMPTS:
		board = _build_terrain(world_seed + attempt)
		open_tiles = board.reachable_tiles(board.player().pos, WIDTH * HEIGHT)
		if open_tiles.size() >= MIN_OPEN_SHARE * WIDTH * HEIGHT:
			break
	_place_enemies(board, open_tiles, world_seed)
	return board


## Terrain plus the survivor, standing on level-0 ground closest to the centre.
static func _build_terrain(world_seed: int) -> Board:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	var noise := FastNoiseLite.new()
	noise.seed = world_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = NOISE_FREQUENCY
	noise.fractal_octaves = NOISE_OCTAVES

	var board := Board.create(WIDTH, HEIGHT)
	for y in HEIGHT:
		for x in WIDTH:
			var value := noise.get_noise_2d(x, y)
			if value < WATER_BELOW:
				var bottom := -2 if value < DEEP_WATER_BELOW else -1
				_fill_column(board, x, y, bottom, Board.Cell.WATER, 0)
			else:
				var ground := 0
				if value > HILL_ABOVE:
					ground = mini(1 + floori((value - HILL_ABOVE) / HILL_STEP), MAX_HILL)
				var top := Board.Cell.WALL if rng.randf() < BOULDER_CHANCE else Board.Cell.FLOOR
				_fill_column(board, x, y, ground, top, ground)
	_add_ramps(board, rng)

	var center := Vector3i(WIDTH / 2, HEIGHT / 2, 0)
	var start := Board.NOWHERE
	for y in HEIGHT:
		for x in WIDTH:
			var p := Vector3i(x, y, 0)
			if board.is_standable(p) and (start == Board.NOWHERE or Board.distance(p, center) < Board.distance(start, center)):
				start = p
	board.units.append(Unit.new("survivor", start))
	return board


## One column of the world: solid WALL below `from_z`, then `cell` from
## `from_z` up to `to_z`, then AIR up to the sky.
static func _fill_column(board: Board, x: int, y: int, from_z: int, cell: int, to_z: int) -> void:
	for z in range(Board.MIN_Z, Board.MAX_Z + 1):
		var p := Vector3i(x, y, z)
		if z < from_z:
			board.set_cell(p, Board.Cell.WALL)
		elif z <= to_z:
			board.set_cell(p, cell)
		else:
			board.set_cell(p, Board.Cell.AIR)


## Turns some floor tiles at the foot of a one-level terrace step into ramps.
static func _add_ramps(board: Board, rng: RandomNumberGenerator) -> void:
	for z in range(0, MAX_HILL):
		for y in HEIGHT:
			for x in WIDTH:
				var p := Vector3i(x, y, z)
				if board.get_cell(p) != Board.Cell.FLOOR:
					continue
				for dir in Board.DIRECTIONS:
					var above_neighbor := p + Board.flat(dir) + Board.UP
					if board.get_cell(above_neighbor) == Board.Cell.FLOOR and rng.randf() < RAMP_CHANCE:
						board.set_cell(p, Board.Cell.RAMP)
						break


static func _place_enemies(board: Board, open_tiles: Array[Vector3i], world_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	var start := board.player().pos
	var candidates: Array[Vector3i] = []
	for p in open_tiles:
		if Board.sight_distance(p, start) >= MIN_START_DISTANCE:
			candidates.append(p)
	for i in mini(ENEMY_COUNT, candidates.size()):
		var p: Vector3i = candidates.pop_at(rng.randi_range(0, candidates.size() - 1))
		var kind := "spitter" if rng.randf() < SPITTER_SHARE else "brute"
		board.units.append(Unit.new(kind, p))
