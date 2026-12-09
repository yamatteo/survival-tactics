class_name Board
extends RefCounted
## The tactical map: terrain tiles, the units standing on them, and the
## rules for movement, damage and pushing. No drawing happens here.

enum Tile { GROUND, ROCK, WATER }

const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const MAX_LOG_LINES := 14
## How far anyone can see, in tiles, in every direction (4 = a 9x9 square).
const SIGHT_RADIUS := 4

var width := 0
var height := 0
var units: Array[Unit] = []
var log_lines: Array[String] = []
var _tiles: Array[int] = []  # row by row: index = y * width + x


## Builds a board from rows of text.
## Legend: . ground, # rock, ~ water, @ survivor, B brute, S spitter
static func from_layout(layout: Array) -> Board:
	var board := Board.new()
	board.height = layout.size()
	board.width = (layout[0] as String).length()
	for y in board.height:
		var row: String = layout[y]
		for x in board.width:
			var p := Vector2i(x, y)
			match row[x]:
				"#":
					board._tiles.append(Tile.ROCK)
				"~":
					board._tiles.append(Tile.WATER)
				_:
					board._tiles.append(Tile.GROUND)
			match row[x]:
				"@":
					board.units.append(Unit.new("survivor", p))
				"B":
					board.units.append(Unit.new("brute", p))
				"S":
					board.units.append(Unit.new("spitter", p))
	return board


## An empty board of plain ground, to be filled in by WorldGen.
static func create(w: int, h: int) -> Board:
	var board := Board.new()
	board.width = w
	board.height = h
	for i in w * h:
		board._tiles.append(Tile.GROUND)
	return board


## Steps needed to walk from a to b (no diagonals).
static func distance(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


## Size of the square around a that contains b (diagonals count as 1).
static func sight_distance(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


static func can_see(a: Vector2i, b: Vector2i) -> bool:
	return sight_distance(a, b) <= SIGHT_RADIUS


# ---------- Queries ----------

func in_bounds(p: Vector2i) -> bool:
	return p.x >= 0 and p.y >= 0 and p.x < width and p.y < height


func get_tile(p: Vector2i) -> int:
	return _tiles[p.y * width + p.x]


func set_tile(p: Vector2i, tile: int) -> void:
	_tiles[p.y * width + p.x] = tile


func is_walkable(p: Vector2i) -> bool:
	return in_bounds(p) and get_tile(p) == Tile.GROUND


func unit_at(p: Vector2i) -> Unit:
	for u in units:
		if u.is_alive() and u.pos == p:
			return u
	return null


func is_free(p: Vector2i) -> bool:
	return is_walkable(p) and unit_at(p) == null


func player() -> Unit:
	for u in units:
		if not u.is_enemy():
			return u
	return null


func enemies() -> Array[Unit]:
	var result: Array[Unit] = []
	for u in units:
		if u.is_enemy() and u.is_alive():
			result.append(u)
	return result


## Every free tile reachable from `from` in at most `max_steps` steps
## (breadth-first search). Does not include `from` itself.
func reachable_tiles(from: Vector2i, max_steps: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var steps := {from: 0}
	var frontier: Array[Vector2i] = [from]
	while not frontier.is_empty():
		var current: Vector2i = frontier.pop_front()
		var d: int = steps[current]
		if d == max_steps:
			continue
		for dir in DIRECTIONS:
			var next := current + dir
			if steps.has(next) or not is_free(next):
				continue
			steps[next] = d + 1
			result.append(next)
			frontier.append(next)
	return result


## Follows a straight line from `from` (not included) and returns the first
## tile that stops a projectile: a unit or a rock. Water does not block.
## If nothing is hit, returns the last tile inside the board.
func trace_line(from: Vector2i, dir: Vector2i, ignore: Unit = null) -> Vector2i:
	var p := from
	while in_bounds(p + dir):
		p += dir
		var u := unit_at(p)
		if (u != null and u != ignore) or get_tile(p) == Tile.ROCK:
			return p
	return p


## The tile an enemy's telegraphed attack will hit, given where it stands now.
## Recomputed every time, so pushing an enemy also moves its attack.
func intent_target(enemy: Unit) -> Vector2i:
	if enemy.attack_type == "ranged":
		return trace_line(enemy.pos, enemy.intent_dir, enemy)
	return enemy.pos + enemy.intent_dir


# ---------- Rules that change the board ----------

func add_log(text: String) -> void:
	log_lines.append(text)
	while log_lines.size() > MAX_LOG_LINES:
		log_lines.pop_front()


func hurt(unit: Unit, amount: int) -> void:
	unit.hp = maxi(0, unit.hp - amount)
	add_log("%s takes %d damage." % [unit.display_name, amount])
	if not unit.is_alive():
		add_log("%s dies!" % unit.display_name)


## Pushes a unit one tile in `dir`.
## Rock or another unit in the way: bump damage. Water: the unit drowns.
## The map edge simply stops the push.
func push(unit: Unit, dir: Vector2i) -> void:
	var dest := unit.pos + dir
	if not in_bounds(dest):
		return
	if get_tile(dest) == Tile.WATER:
		unit.hp = 0
		add_log("%s is pushed into the water and drowns!" % unit.display_name)
		return
	if get_tile(dest) == Tile.ROCK:
		add_log("%s slams into a rock." % unit.display_name)
		hurt(unit, 1)
		return
	var other := unit_at(dest)
	if other != null:
		add_log("%s crashes into %s." % [unit.display_name, other.display_name])
		hurt(unit, 1)
		hurt(other, 1)
		return
	unit.pos = dest


func remove_dead_enemies() -> void:
	var alive: Array[Unit] = []
	for u in units:
		if u.is_alive() or not u.is_enemy():
			alive.append(u)
	units = alive
