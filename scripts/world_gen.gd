class_name WorldGen
extends RefCounted
## Builds a random world: noise-based terrain (lakes, rock outcrops and
## scattered boulders), the survivor near the centre, and monsters spread
## across the parts of the map the survivor can walk to.

const WIDTH := 64
const HEIGHT := 64
const ENEMY_COUNT := 20
const SPITTER_SHARE := 0.4  # the rest are brutes

const NOISE_FREQUENCY := 0.06
const WATER_BELOW := -0.3  # noise value under which a tile is water
const ROCK_ABOVE := 0.35  # noise value over which a tile is rock
const BOULDER_CHANCE := 0.04  # lone rocks on open ground, for tactical cover

const MIN_START_DISTANCE := 8  # monsters start at least this many tiles away
const MIN_OPEN_SHARE := 0.45  # reroll maps where less than this is walkable
const MAX_ATTEMPTS := 20


static func generate(world_seed: int) -> Board:
	var board: Board = null
	var open_tiles: Array[Vector2i] = []
	for attempt in MAX_ATTEMPTS:
		board = _build_terrain(world_seed + attempt)
		open_tiles = board.reachable_tiles(board.player().pos, WIDTH * HEIGHT)
		if open_tiles.size() >= MIN_OPEN_SHARE * WIDTH * HEIGHT:
			break
	_place_enemies(board, open_tiles, world_seed)
	return board


## Terrain plus the survivor, standing on the ground tile closest to the centre.
static func _build_terrain(world_seed: int) -> Board:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	var noise := FastNoiseLite.new()
	noise.seed = world_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = NOISE_FREQUENCY

	var board := Board.create(WIDTH, HEIGHT)
	var center := Vector2i(WIDTH / 2, HEIGHT / 2)
	var start := Vector2i(-1, -1)
	for y in HEIGHT:
		for x in WIDTH:
			var p := Vector2i(x, y)
			var value := noise.get_noise_2d(x, y)
			if value < WATER_BELOW:
				board.set_tile(p, Board.Tile.WATER)
			elif value > ROCK_ABOVE or rng.randf() < BOULDER_CHANCE:
				board.set_tile(p, Board.Tile.ROCK)
			elif start.x < 0 or Board.distance(p, center) < Board.distance(start, center):
				start = p
	board.units.append(Unit.new("survivor", start))
	return board


static func _place_enemies(board: Board, open_tiles: Array[Vector2i], world_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	var start := board.player().pos
	var candidates: Array[Vector2i] = []
	for p in open_tiles:
		if Board.sight_distance(p, start) >= MIN_START_DISTANCE:
			candidates.append(p)
	for i in mini(ENEMY_COUNT, candidates.size()):
		var p: Vector2i = candidates.pop_at(rng.randi_range(0, candidates.size() - 1))
		var kind := "spitter" if rng.randf() < SPITTER_SHARE else "brute"
		board.units.append(Unit.new(kind, p))
