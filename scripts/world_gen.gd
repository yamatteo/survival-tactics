class_name WorldGen
extends RefCounted
## Builds a random world out of 60 cm voxels: rolling ground from a height map,
## lakes, boulders, trees, and concrete buildings with rooms, doors, windows
## and stairs between floors. The survivor starts near the centre; monsters
## spread across the parts of the map the survivor can walk to.
##
## Ground height changes of one voxel can be walked, so gentle hills are open;
## where the ground jumps two voxels or more there is a small cliff.

const WIDTH := 128  # voxels: about 77 m
const HEIGHT := 128
const ENEMY_COUNT := 24
const SPITTER_SHARE := 0.4  # the rest are brutes

# Ground
const NOISE_FREQUENCY := 0.022
const NOISE_OCTAVES := 3
const HILL_ABOVE := 0.0  # noise over this rises above height 0...
const HILL_VOXELS_PER_UNIT := 22.0  # ...by this many voxels per unit of noise
const MAX_GROUND := 10
const WATER_BELOW := -0.32  # noise under this is a lake
const LAKE_VOXELS_PER_UNIT := 20.0  # how fast lakes get deep
const BOULDER_CHANCE := 0.012  # lone rocks, 1 or 2 voxels tall: cover
const TREE_CHANCE := 0.006
const TRUNK_HEIGHT := 5  # voxels of trunk under the canopy (3 m)
const CANOPY_THICKNESS := 2

# Buildings
const BUILDING_ATTEMPTS := 400
const MAX_BUILDINGS := 7
const BUILDING_MIN_SIZE := Vector2i(11, 8)  # 11 wide: stairs, landing and two rooms fit
const BUILDING_MAX_SIZE := Vector2i(16, 13)
const MAX_FLOORS := 3
const MAX_SITE_SLOPE := 6  # voxels of height difference a site may have; earth is piled up to level it
const BUILDING_GAP := MAX_SITE_SLOPE + 2  # free voxels between buildings (room for the piled earth)
const ROOM_HEIGHT := Board.FLOOR_HEIGHT - 1  # 4 voxels (2.4 m) from floor to ceiling
const DOOR_HEIGHT := 3  # 1.8 m: exactly a person
const WINDOW_CHANCE := 0.3  # per outer wall voxel; windows let you look but not walk through
const STAIR_STEPS := Board.FLOOR_HEIGHT - 1  # steps before you reach the floor above

const START_FROM_DOOR := 3  # voxels between the front door and where you wake up
const MIN_START_DISTANCE := 14  # monsters start at least this many voxels away
const MIN_OPEN_SHARE := 0.4  # reroll maps where less than this is walkable
const MAX_ATTEMPTS := 10


static func generate(world_seed: int) -> Board:
	var board: Board = null
	var open_tiles: Array[Vector3i] = []
	for attempt in MAX_ATTEMPTS:
		board = _build_world(world_seed + attempt)
		open_tiles = board.reachable_tiles(board.player().pos, WIDTH * HEIGHT * 2)
		if open_tiles.size() >= MIN_OPEN_SHARE * WIDTH * HEIGHT:
			break
	_place_enemies(board, open_tiles, world_seed)
	return board


static func _build_world(world_seed: int) -> Board:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	var board := Board.create(WIDTH, HEIGHT)
	var ground := _ground_heights(world_seed)
	for y in HEIGHT:
		for x in WIDTH:
			var g: int = ground[y * WIDTH + x]
			board.fill_column(x, y, Board.MIN_Z, g - 1, Board.Cell.EARTH)
			if g < 0:
				board.fill_column(x, y, g, -1, Board.Cell.WATER)

	var reserved := {}  # columns kept clear of trees and rocks (around buildings)
	var buildings: Array[Rect2i] = []
	var doorsteps: Array[Vector3i] = []  # just outside each building's front door
	for attempt in BUILDING_ATTEMPTS:
		if buildings.size() >= MAX_BUILDINGS:
			break
		var size := Vector2i(rng.randi_range(BUILDING_MIN_SIZE.x, BUILDING_MAX_SIZE.x), rng.randi_range(BUILDING_MIN_SIZE.y, BUILDING_MAX_SIZE.y))
		var rect := Rect2i(Vector2i(rng.randi_range(2, WIDTH - size.x - 2), rng.randi_range(2, HEIGHT - size.y - 2)), size)
		if _site_is_ok(rect, ground, buildings):
			var base := _grade_site(board, ground, rect)
			doorsteps.append(_build_house(board, rect, rng.randi_range(1, MAX_FLOORS), base, rng))
			buildings.append(rect)
			var around := rect.grow(MAX_SITE_SLOPE + 1)
			for y in range(around.position.y, around.end.y):
				for x in range(around.position.x, around.end.x):
					reserved[Vector2i(x, y)] = true

	_add_boulders_and_trees(board, ground, reserved, rng)
	board.units.append(Unit.new("survivor", _start_position(board, doorsteps)))
	return board


## Ground height of every column (the height you stand at), from smooth noise.
static func _ground_heights(world_seed: int) -> PackedInt32Array:
	var noise := FastNoiseLite.new()
	noise.seed = world_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = NOISE_FREQUENCY
	noise.fractal_octaves = NOISE_OCTAVES
	var heights := PackedInt32Array()
	heights.resize(WIDTH * HEIGHT)
	for y in HEIGHT:
		for x in WIDTH:
			var value := noise.get_noise_2d(x, y)
			var g := 0
			if value < WATER_BELOW:
				g = maxi(-1 - floori((WATER_BELOW - value) * LAKE_VOXELS_PER_UNIT), Board.MIN_Z + 1)
			elif value > HILL_ABOVE:
				g = mini(floori((value - HILL_ABOVE) * HILL_VOXELS_PER_UNIT), MAX_GROUND)
			heights[y * WIDTH + x] = g
	return heights


## A building site needs dry, fairly flat ground and room from other buildings.
static func _site_is_ok(rect: Rect2i, ground: PackedInt32Array, buildings: Array[Rect2i]) -> bool:
	for other in buildings:
		if other.grow(BUILDING_GAP).intersects(rect):
			return false
	var low := 1 << 20
	var high := -(1 << 20)
	var ring := rect.grow(1)
	for y in range(ring.position.y, ring.end.y):
		for x in range(ring.position.x, ring.end.x):
			var g: int = ground[y * WIDTH + x]
			low = mini(low, g)
			high = maxi(high, g)
	return low >= 0 and high - low <= MAX_SITE_SLOPE


## Levels the ground for a building: the ground floor goes at the highest
## ground next to the site, and earth is piled around it so the ground drops
## at most one voxel per voxel going outward. So every door can be walked to.
## Returns the height of the ground floor. Updates `ground` too.
static func _grade_site(board: Board, ground: PackedInt32Array, rect: Rect2i) -> int:
	var base := 0
	var ring := rect.grow(1)
	for y in range(ring.position.y, ring.end.y):
		for x in range(ring.position.x, ring.end.x):
			base = maxi(base, ground[y * WIDTH + x])
	for d in range(1, MAX_SITE_SLOPE + 2):
		var band := rect.grow(d)
		var min_height := base - (d - 1)
		for y in range(band.position.y, band.end.y):
			for x in range(band.position.x, band.end.x):
				if not board.in_columns(Vector2i(x, y)) or rect.has_point(Vector2i(x, y)):
					continue
				var i := y * WIDTH + x
				if ground[i] < min_height:
					ground[i] = min_height
					board.fill_column(x, y, Board.MIN_Z, min_height - 1, Board.Cell.EARTH)
	return base


## A concrete building on `rect` with `floors` storeys:
##   - a concrete foundation, so the ground floor is level;
##   - outer walls ROOM_HEIGHT tall on every floor, with a slab on top of each
##     floor (the floor of the next one, or the roof);
##   - each floor split in two rooms by an inner wall with a doorway;
##   - one or two doors on the ground floor, windows on every floor;
##   - a straight run of stairs (one voxel up per step) from each floor to the
##     next, under a hole in the slab above. Stairs alternate between the north
##     and the south wall so they never stack on top of each other.
## `base` is the height of the ground floor. Returns the spot just outside the front door.
static func _build_house(board: Board, rect: Rect2i, floors: int, base: int, rng: RandomNumberGenerator) -> Vector3i:
	var x0 := rect.position.x
	var y0 := rect.position.y
	var x1 := rect.end.x - 1
	var y1 := rect.end.y - 1
	var top := base + floors * Board.FLOOR_HEIGHT - 1  # the roof slab
	var C := Board.Cell.CONCRETE

	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			board.fill_column(x, y, Board.MIN_Z, base - 1, C)
			board.fill_column(x, y, base, Board.MAX_Z, Board.Cell.AIR)
			var outer := x == x0 or x == x1 or y == y0 or y == y1
			if outer:
				board.fill_column(x, y, base, top, C)
			for f in floors:
				board.set_cell(Vector3i(x, y, base + f * Board.FLOOR_HEIGHT + ROOM_HEIGHT), C)

	# The stair runs start one voxel in from the west wall, so the inner wall
	# goes east of the landing at the top of the stairs.
	var stair_x := x0 + 1
	var inner_x := rng.randi_range(stair_x + STAIR_STEPS + 2, x1 - 3)
	for f in floors:
		var floor_z := base + f * Board.FLOOR_HEIGHT
		for y in range(y0 + 1, y1):
			board.fill_column(inner_x, y, floor_z, floor_z + ROOM_HEIGHT - 1, C)
		var door_y := rng.randi_range(y0 + 2, y1 - 2)
		board.fill_column(inner_x, door_y, floor_z, floor_z + DOOR_HEIGHT - 1, Board.Cell.AIR)
		_add_windows(board, rect, floor_z, rng)
		if f < floors - 1:
			var stair_y := y0 + 1 if f % 2 == 0 else y1 - 1
			_add_stairs(board, Vector2i(stair_x, stair_y), floor_z)

	# Ground floor doors: one in the south wall, sometimes one in the east wall.
	var door_x := rng.randi_range(x0 + 2, x1 - 2)
	board.fill_column(door_x, y1, base, base + DOOR_HEIGHT - 1, Board.Cell.AIR)
	if rng.randf() < 0.5:
		var door_y := rng.randi_range(y0 + 2, y1 - 2)
		board.fill_column(x1, door_y, base, base + DOOR_HEIGHT - 1, Board.Cell.AIR)
	return Vector3i(door_x, y1 + 1, base)


## Window openings: a sill one voxel high, then two voxels of air at eye height.
## Too low to walk through, but you can see (and be seen) through them.
static func _add_windows(board: Board, rect: Rect2i, floor_z: int, rng: RandomNumberGenerator) -> void:
	var x0 := rect.position.x
	var y0 := rect.position.y
	var x1 := rect.end.x - 1
	var y1 := rect.end.y - 1
	for x in range(x0 + 2, x1 - 1):
		for y in [y0, y1]:
			if rng.randf() < WINDOW_CHANCE:
				board.fill_column(x, y, floor_z + 1, floor_z + 2, Board.Cell.AIR)
	for y in range(y0 + 2, y1 - 1):
		for x in [x0, x1]:
			if rng.randf() < WINDOW_CHANCE:
				board.fill_column(x, y, floor_z + 1, floor_z + 2, Board.Cell.AIR)


## Stairs going east from `start`: step i is solid up to floor_z + i, so you
## stand one voxel higher on each. After STAIR_STEPS steps the next voxel east
## is the floor above. The slab over the whole run is opened for headroom.
static func _add_stairs(board: Board, start: Vector2i, floor_z: int) -> void:
	for i in STAIR_STEPS:
		board.fill_column(start.x + i, start.y, floor_z, floor_z + i, Board.Cell.CONCRETE)
		board.set_cell(Vector3i(start.x + i, start.y, floor_z + ROOM_HEIGHT), Board.Cell.AIR)


static func _add_boulders_and_trees(board: Board, ground: PackedInt32Array, reserved: Dictionary, rng: RandomNumberGenerator) -> void:
	for y in range(1, HEIGHT - 1):
		for x in range(1, WIDTH - 1):
			var g: int = ground[y * WIDTH + x]
			if g < 0 or reserved.has(Vector2i(x, y)) or board.get_cell(Vector3i(x, y, g)) != Board.Cell.AIR:
				continue
			var roll := rng.randf()
			if roll < BOULDER_CHANCE:
				board.fill_column(x, y, g, g + rng.randi_range(0, 1), Board.Cell.ROCK)
			elif roll < BOULDER_CHANCE + TREE_CHANCE:
				_add_tree(board, x, y, g)


## A trunk TRUNK_HEIGHT voxels tall with a canopy of leaves on top, high
## enough to walk under. Standing under it counts as being under a roof.
static func _add_tree(board: Board, x: int, y: int, g: int) -> void:
	board.fill_column(x, y, g, g + TRUNK_HEIGHT - 1, Board.Cell.WOOD)
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			if absi(dx) + absi(dy) > 3:
				continue
			var cx := x + dx
			var cy := y + dy
			if not board.in_columns(Vector2i(cx, cy)):
				continue
			for z in range(g + TRUNK_HEIGHT, g + TRUNK_HEIGHT + CANOPY_THICKNESS):
				var p := Vector3i(cx, cy, z)
				if board.in_bounds(p) and board.get_cell(p) == Board.Cell.AIR:
					board.set_cell(p, Board.Cell.LEAVES)


## Where the survivor wakes up: a few steps in front of the door of the
## building nearest the centre, so there is a house in sight right away.
## With no building, the free spot nearest the centre.
static func _start_position(board: Board, doorsteps: Array[Vector3i]) -> Vector3i:
	var center := Vector2i(WIDTH / 2, HEIGHT / 2)
	var best := Board.NOWHERE
	for door in doorsteps:
		for back in range(START_FROM_DOOR, -1, -1):
			var spot := Vector3i(door.x, door.y + back, 0)
			if not board.in_columns(Vector2i(spot.x, spot.y)):
				continue
			spot.z = board.floor_height(Vector2i(spot.x, spot.y), door.z + 1)
			if board.is_standable(spot) and board.roof_above(spot) == Board.NOWHERE:
				if best == Board.NOWHERE or Vector2(spot.x - center.x, spot.y - center.y).length() < Vector2(best.x - center.x, best.y - center.y).length():
					best = spot
				break
	if best != Board.NOWHERE:
		return best
	for radius in maxi(WIDTH, HEIGHT):
		for y in range(center.y - radius, center.y + radius + 1):
			for x in range(center.x - radius, center.x + radius + 1):
				if maxi(absi(x - center.x), absi(y - center.y)) != radius or not board.in_columns(Vector2i(x, y)):
					continue
				var feet := Vector3i(x, y, board.floor_height(Vector2i(x, y), Board.MAX_Z))
				if board.is_standable(feet) and board.roof_above(feet) == Board.NOWHERE:
					return feet
	return Vector3i(center.x, center.y, 0)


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
