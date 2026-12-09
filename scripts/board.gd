class_name Board
extends RefCounted
## The world: a stack of z-levels, each a grid of cells, plus the units in it
## and the rules for movement, sight, damage and pushing. No drawing here.
##
## Every position is a Vector3i(x, y, z). z is the level: 0 is the lake surface,
## higher numbers are hills (and later, upper floors of buildings).
##
## Each cell holds one of:
##   AIR   empty space. You can see through it, and fall through it.
##   FLOOR open space with solid footing. Units stand in FLOOR cells.
##   WALL  solid: the earth inside a hill, a boulder, later a building wall.
##   WATER lakes fill their basins up to level 0. Ending up in water drowns you.
##   RAMP  a FLOOR that also lets you walk up to a neighbouring floor one level higher.
## So a hill of height 2 is WALL at z 0 and 1, FLOOR at z 2 and AIR above that.

enum Cell { AIR, FLOOR, WALL, WATER, RAMP }

const MIN_Z := -3
const MAX_Z := 5
const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const UP := Vector3i(0, 0, 1)
const DOWN := Vector3i(0, 0, -1)
const NOWHERE := Vector3i(-1, -1, -99)  # "no valid destination"
## How far anyone can see, in tiles, in every direction (4 = a 9x9 square).
const SIGHT_RADIUS := 4
const FALL_DAMAGE_PER_LEVEL := 1
const MAX_LOG_LINES := 14

var width := 0
var height := 0
var units: Array[Unit] = []
var log_lines: Array[String] = []
var _cells := PackedByteArray()


## An empty world (all AIR), to be filled in by WorldGen.
static func create(w: int, h: int) -> Board:
	var board := Board.new()
	board.width = w
	board.height = h
	board._cells.resize(w * h * (MAX_Z - MIN_Z + 1))
	board._cells.fill(Cell.AIR)
	return board


## Builds a world from text, one picture per level: {0: [rows], 1: [rows]}.
## Levels below the lowest picture are solid WALL, levels above it are AIR.
## Legend: . floor, # wall, ~ water, ^ ramp, _ air,
##         @ survivor, B brute, S spitter (standing on floor).
static func from_layers(layers: Dictionary) -> Board:
	var lowest: int = layers.keys().min()
	var first: Array = layers[lowest]
	var board := Board.create((first[0] as String).length(), first.size())
	for z in range(MIN_Z, MAX_Z + 1):
		for y in board.height:
			for x in board.width:
				var p := Vector3i(x, y, z)
				if not layers.has(z):
					board.set_cell(p, Cell.WALL if z < lowest else Cell.AIR)
					continue
				var symbol: String = (layers[z][y] as String)[x]
				match symbol:
					"#":
						board.set_cell(p, Cell.WALL)
					"~":
						board.set_cell(p, Cell.WATER)
					"^":
						board.set_cell(p, Cell.RAMP)
					"_":
						board.set_cell(p, Cell.AIR)
					_:
						board.set_cell(p, Cell.FLOOR)
				match symbol:
					"@":
						board.units.append(Unit.new("survivor", p))
					"B":
						board.units.append(Unit.new("brute", p))
					"S":
						board.units.append(Unit.new("spitter", p))
	return board


## A single-level world at z 0 (solid ground below, open air above).
static func from_layout(rows: Array) -> Board:
	return from_layers({0: rows})


## Steps needed to walk from a to b, counting a level change as one step.
static func distance(a: Vector3i, b: Vector3i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y) + absi(a.z - b.z)


## Size of the square (seen from above) around a that contains b.
static func sight_distance(a: Vector3i, b: Vector3i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


static func flat(dir: Vector2i) -> Vector3i:
	return Vector3i(dir.x, dir.y, 0)


# ---------- Cells ----------

func in_bounds(p: Vector3i) -> bool:
	return p.x >= 0 and p.y >= 0 and p.x < width and p.y < height and p.z >= MIN_Z and p.z <= MAX_Z


## Outside the map: open sky above the top level, solid everywhere else.
func get_cell(p: Vector3i) -> int:
	if in_bounds(p):
		return _cells[_index(p)]
	if p.z > MAX_Z and in_bounds(Vector3i(p.x, p.y, MAX_Z)):
		return Cell.AIR
	return Cell.WALL


func set_cell(p: Vector3i, cell: int) -> void:
	_cells[_index(p)] = cell


func _index(p: Vector3i) -> int:
	return ((p.z - MIN_Z) * height + p.y) * width + p.x


func is_standable(p: Vector3i) -> bool:
	var cell := get_cell(p)
	return cell == Cell.FLOOR or cell == Cell.RAMP


## Looking straight down the column at `column` from level `from_z`:
## the first cell that is not AIR. This is what the player sees on that tile.
func surface_below(column: Vector2i, from_z: int) -> Vector3i:
	var p := Vector3i(column.x, column.y, from_z)
	while p.z > MIN_Z and get_cell(p) == Cell.AIR:
		p += DOWN
	return p


## For a ramp: the direction in which it leads up (Vector2i.ZERO if none).
func ramp_direction(p: Vector3i) -> Vector2i:
	for dir in DIRECTIONS:
		if step_target(p, dir).z == p.z + 1:
			return dir
	return Vector2i.ZERO


# ---------- Units ----------

func unit_at(p: Vector3i) -> Unit:
	for u in units:
		if u.is_alive() and u.pos == p:
			return u
	return null


func is_free(p: Vector3i) -> bool:
	return is_standable(p) and unit_at(p) == null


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


# ---------- Movement ----------

## Where a single step from `from` in `dir` leads, ignoring other units:
## the same level, up a ramp, or down onto a ramp. NOWHERE if blocked
## (walls, cliffs, water and the map edge all block walking).
func step_target(from: Vector3i, dir: Vector2i) -> Vector3i:
	var next := from + flat(dir)
	if not in_bounds(next):
		return NOWHERE
	if is_standable(next):
		return next
	# Up: standing on a ramp, facing a wall with floor on top of it.
	if get_cell(from) == Cell.RAMP and get_cell(next) == Cell.WALL \
			and is_standable(next + UP) and get_cell(from + UP) == Cell.AIR:
		return next + UP
	# Down: stepping off an edge onto a ramp one level below.
	if get_cell(next) == Cell.AIR and get_cell(next + DOWN) == Cell.RAMP:
		return next + DOWN
	return NOWHERE


## Every free position reachable from `from` in at most `max_steps` steps
## (breadth-first search). Does not include `from` itself.
func reachable_tiles(from: Vector3i, max_steps: int) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	var steps := {from: 0}
	var frontier: Array[Vector3i] = [from]
	while not frontier.is_empty():
		var current: Vector3i = frontier.pop_front()
		var d: int = steps[current]
		if d == max_steps:
			continue
		for dir in DIRECTIONS:
			var next := step_target(current, dir)
			if next == NOWHERE or steps.has(next) or not is_free(next):
				continue
			steps[next] = d + 1
			result.append(next)
			frontier.append(next)
	return result


## Walking distance from `from` to every position, ignoring units.
## Monsters use it to find the way around cliffs and up ramps.
func path_distances(from: Vector3i) -> Dictionary:
	var steps := {from: 0}
	var frontier: Array[Vector3i] = [from]
	while not frontier.is_empty():
		var current: Vector3i = frontier.pop_front()
		for dir in DIRECTIONS:
			var next := step_target(current, dir)
			if next != NOWHERE and not steps.has(next):
				steps[next] = steps[current] + 1
				frontier.append(next)
	return steps


# ---------- Sight ----------

func can_see(a: Vector3i, b: Vector3i) -> bool:
	return sight_distance(a, b) <= SIGHT_RADIUS and has_line_of_sight(a, b)


## Walks the straight line from a to b (rising or dropping smoothly between
## their levels). Any WALL on the way blocks sight, so a hill hides what is
## behind it and the edge of a plateau hides what is right below it.
func has_line_of_sight(a: Vector3i, b: Vector3i) -> bool:
	var steps := sight_distance(a, b)
	for i in range(1, steps):
		var t := float(i) / steps
		var p := Vector3i(roundi(lerpf(a.x, b.x, t)), roundi(lerpf(a.y, b.y, t)), roundi(lerpf(a.z, b.z, t)))
		if get_cell(p) == Cell.WALL:
			return false
	return true


# ---------- Attacks ----------

## The cell a melee attack (or a shove) from `from` in `dir` reaches:
## where a step would lead (so it follows ramps), else the cell straight ahead.
func melee_target(from: Vector3i, dir: Vector2i) -> Vector3i:
	var target := step_target(from, dir)
	return target if target != NOWHERE else from + flat(dir)


## Follows a straight line on one level from `from` (not included) and returns
## the first cell that stops a projectile: a unit or a wall. Water and air do
## not block. If nothing is hit, returns the last cell inside the map.
func trace_line(from: Vector3i, dir: Vector2i, ignore: Unit = null) -> Vector3i:
	var p := from
	while in_bounds(p + flat(dir)):
		p += flat(dir)
		var u := unit_at(p)
		if (u != null and u != ignore) or get_cell(p) == Cell.WALL:
			return p
	return p


## The cell an enemy's telegraphed attack will hit, given where it stands now.
## Recomputed every time, so pushing an enemy also moves its attack.
func intent_target(enemy: Unit) -> Vector3i:
	return attack_target(enemy, enemy.pos, enemy.intent_dir)


## Where `attacker` would hit if it stood at `from` and attacked toward `dir`.
func attack_target(attacker: Unit, from: Vector3i, dir: Vector2i) -> Vector3i:
	if attacker.attack_type == "ranged":
		return trace_line(from, dir, attacker)
	return melee_target(from, dir)


# ---------- Rules that change the world ----------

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
##   Wall or another unit in the way: 1 bump damage (both units).
##   Water: the unit drowns.
##   Air (off a cliff): the unit falls, taking damage for every level fallen.
##   The map edge simply stops the push.
func push(unit: Unit, dir: Vector2i) -> void:
	var dest := unit.pos + flat(dir)
	if not in_bounds(dest):
		return
	match get_cell(dest):
		Cell.WATER:
			_drown(unit)
		Cell.WALL:
			add_log("%s slams into rock." % unit.display_name)
			hurt(unit, 1)
		Cell.AIR:
			_fall(unit, dest)
		_:
			var other := unit_at(dest)
			if other != null:
				add_log("%s crashes into %s." % [unit.display_name, other.display_name])
				hurt(unit, 1)
				hurt(other, 1)
			else:
				unit.pos = dest


func _drown(unit: Unit) -> void:
	unit.hp = 0
	add_log("%s goes into the water and drowns!" % unit.display_name)


## `start` is an AIR cell past a ledge: drop down to whatever is below it.
func _fall(unit: Unit, start: Vector3i) -> void:
	var landing := surface_below(Vector2i(start.x, start.y), start.z)
	var levels := start.z - landing.z
	match get_cell(landing):
		Cell.WATER:
			_drown(unit)
		Cell.FLOOR, Cell.RAMP:
			var other := unit_at(landing)
			if other != null:
				add_log("%s teeters on the edge and hits %s." % [unit.display_name, other.display_name])
				hurt(unit, 1)
				hurt(other, 1)
				return
			unit.pos = landing
			add_log("%s falls %d level(s)!" % [unit.display_name, levels])
			hurt(unit, levels * FALL_DAMAGE_PER_LEVEL)
		_:
			add_log("%s slams into rock." % unit.display_name)
			hurt(unit, 1)


func remove_dead_enemies() -> void:
	var alive: Array[Unit] = []
	for u in units:
		if u.is_alive() or not u.is_enemy():
			alive.append(u)
	units = alive
