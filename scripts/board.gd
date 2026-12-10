class_name Board
extends RefCounted
## The world: a 3D grid of voxels, plus the units in it and the rules for
## movement, sight, damage and pushing. No drawing here.
##
## Every position is a Vector3i(x, y, z). x grows east, y grows south, z is the
## height. Each voxel is a 60 cm cube (VOXEL_METERS), so the scale roughly
## matches the real world: a person is BODY_HEIGHT = 3 voxels (1.8 m) tall,
## a storey is FLOOR_HEIGHT = 5 voxels (3 m).
##
## Each voxel holds one of:
##   AIR       empty. You can see, walk and fall through it.
##   WATER     lakes. Ending up in water drowns you.
##   EARTH     natural ground (grass on top).
##   ROCK      boulders and cliffs.
##   CONCRETE  building walls, floors, roofs and stairs.
##   WOOD      tree trunks.
##   LEAVES    tree canopies (high up, they hide what is under them).
## Everything from EARTH on is solid.
##
## A unit's position is the voxel its feet are in. It also fills the two voxels
## above (BODY_HEIGHT), so it needs three voxels of AIR and something solid
## under its feet. Walking can step up or down one voxel (a kerb, a stair step,
## a gentle slope). Two voxels or more is a ledge: you cannot walk it, and
## being pushed off it is a fall.

enum Cell { AIR, WATER, EARTH, ROCK, CONCRETE, WOOD, LEAVES }

const VOXEL_METERS := 0.6
const MIN_Z := -6
const MAX_Z := 25
const BODY_HEIGHT := 3  # voxels a standing creature fills, feet included
const EYE_HEIGHT := 2  # eyes are this many voxels above the feet
const CHEST_HEIGHT := 1  # ranged attacks fly at this height above the feet
const FLOOR_HEIGHT := 5  # one storey of a building: 4 voxels of room + 1 slab
const MAX_STEP_UP := 1  # voxels you can climb in one step without stairs
const MAX_STEP_DOWN := 1  # voxels you can step down in one step
const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const UP := Vector3i(0, 0, 1)
const DOWN := Vector3i(0, 0, -1)
const NOWHERE := Vector3i(-1, -1, -99)  # "no valid destination"
## How far anyone can see, in voxels, in every direction (8 = a 17x17 square, about 10 m).
const SIGHT_RADIUS := 8
## Falls of up to FALL_SAFE_DROP voxels are harmless; after that you lose
## 1 HP for every FALL_VOXELS_PER_DAMAGE voxels (rounded up).
const FALL_SAFE_DROP := 2
const FALL_VOXELS_PER_DAMAGE := 2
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


## Builds a world from text, one picture per height: {0: [rows], 1: [rows]}.
## Heights below the lowest picture are solid ROCK, heights above the highest
## are AIR. Legend: # rock, C concrete, ~ water, . or _ air,
##                  @ survivor, B brute, S spitter (feet in that voxel).
static func from_layers(layers: Dictionary) -> Board:
	var lowest: int = layers.keys().min()
	var first: Array = layers[lowest]
	var board := Board.create((first[0] as String).length(), first.size())
	for z in range(MIN_Z, MAX_Z + 1):
		for y in board.height:
			for x in board.width:
				var p := Vector3i(x, y, z)
				if not layers.has(z):
					board.set_cell(p, Cell.ROCK if z < lowest else Cell.AIR)
					continue
				var symbol: String = (layers[z][y] as String)[x]
				match symbol:
					"#":
						board.set_cell(p, Cell.ROCK)
					"C":
						board.set_cell(p, Cell.CONCRETE)
					"~":
						board.set_cell(p, Cell.WATER)
					_:
						board.set_cell(p, Cell.AIR)
				match symbol:
					"@":
						board.units.append(Unit.new("survivor", p))
					"B":
						board.units.append(Unit.new("brute", p))
					"S":
						board.units.append(Unit.new("spitter", p))
	return board


## A flat world with the ground at height 0 (solid below, air above).
## A # here is a rock wall taller than a person; ~ is a lake.
static func from_layout(rows: Array) -> Board:
	var walls_only: Array = []
	for row: String in rows:
		var line := ""
		for symbol in row:
			line += "#" if symbol == "#" else "."
		walls_only.append(line)
	var layers := {0: rows}
	for z in range(1, BODY_HEIGHT + 1):
		layers[z] = walls_only
	var board := from_layers(layers)
	# Lakes: the water surface is flush with the ground, so water fills the voxel below too.
	for y in board.height:
		for x in board.width:
			if board.get_cell(Vector3i(x, y, 0)) == Cell.WATER:
				board.set_cell(Vector3i(x, y, -1), Cell.WATER)
				board.set_cell(Vector3i(x, y, 0), Cell.AIR)
	return board


static func is_solid_cell(cell: int) -> bool:
	return cell >= Cell.EARTH


## Steps needed to walk from a to b, counting a height change as one step.
static func distance(a: Vector3i, b: Vector3i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y) + absi(a.z - b.z)


## Size of the square (seen from above) around a that contains b.
static func sight_distance(a: Vector3i, b: Vector3i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


static func flat(dir: Vector2i) -> Vector3i:
	return Vector3i(dir.x, dir.y, 0)


## True if voxel p is inside the body of a creature whose feet are at `feet`.
static func in_body(feet: Vector3i, p: Vector3i) -> bool:
	return p.x == feet.x and p.y == feet.y and p.z >= feet.z and p.z < feet.z + BODY_HEIGHT


# ---------- Cells ----------

func in_bounds(p: Vector3i) -> bool:
	return p.x >= 0 and p.y >= 0 and p.x < width and p.y < height and p.z >= MIN_Z and p.z <= MAX_Z


func in_columns(column: Vector2i) -> bool:
	return column.x >= 0 and column.y >= 0 and column.x < width and column.y < height


## Outside the map: open sky above the top, solid everywhere else.
func get_cell(p: Vector3i) -> int:
	if in_bounds(p):
		return _cells[_index(p)]
	if p.z > MAX_Z and in_columns(Vector2i(p.x, p.y)):
		return Cell.AIR
	return Cell.ROCK


func set_cell(p: Vector3i, cell: int) -> void:
	_cells[_index(p)] = cell


func _index(p: Vector3i) -> int:
	return ((p.z - MIN_Z) * height + p.y) * width + p.x


func is_solid(p: Vector3i) -> bool:
	return is_solid_cell(get_cell(p))


## Sets every voxel of column (x, y) from `from_z` to `to_z` (both included).
func fill_column(x: int, y: int, from_z: int, to_z: int, cell: int) -> void:
	for z in range(maxi(from_z, MIN_Z), mini(to_z, MAX_Z) + 1):
		set_cell(Vector3i(x, y, z), cell)


## Can a creature stand with its feet in p? Needs BODY_HEIGHT voxels of air
## and solid footing.
func is_standable(p: Vector3i) -> bool:
	if not in_bounds(p) or not is_solid(p + DOWN):
		return false
	for i in BODY_HEIGHT:
		if get_cell(p + UP * i) != Cell.AIR:
			return false
	return true


## Looking straight down column `column` from height `from_z`: the first voxel
## that is not AIR. This is what you see on that spot from above.
func surface_below(column: Vector2i, from_z: int) -> Vector3i:
	var p := Vector3i(column.x, column.y, mini(from_z, MAX_Z))
	while p.z > MIN_Z and get_cell(p) == Cell.AIR:
		p += DOWN
	return p


## The height of the floor you would stand on in that column, looking down
## from `from_z` (one above the first non-air voxel).
func floor_height(column: Vector2i, from_z: int) -> int:
	return surface_below(column, from_z).z + 1


## The first solid voxel above a creature's head, or NOWHERE under open sky.
## A creature under a roof (or a tree canopy) sees the world cut away above it.
func roof_above(feet: Vector3i) -> Vector3i:
	var p := feet + UP * BODY_HEIGHT
	while p.z <= MAX_Z:
		if is_solid(p):
			return p
		p += UP
	return NOWHERE


# ---------- Units ----------

## The living unit whose body fills voxel p, if any.
func unit_at(p: Vector3i) -> Unit:
	for u in units:
		if u.is_alive() and in_body(u.pos, p):
			return u
	return null


## The living unit that a creature with feet at p would bump into, if any.
func unit_overlapping(p: Vector3i) -> Unit:
	for u in units:
		if u.is_alive() and u.pos.x == p.x and u.pos.y == p.y and absi(u.pos.z - p.z) < BODY_HEIGHT:
			return u
	return null


func is_free(p: Vector3i) -> bool:
	return is_standable(p) and unit_overlapping(p) == null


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
## the same height, or up to MAX_STEP_UP higher, or MAX_STEP_DOWN lower.
## NOWHERE if blocked (walls, ledges, water and the map edge all block walking).
func step_target(from: Vector3i, dir: Vector2i) -> Vector3i:
	var next := from + flat(dir)
	if not in_columns(Vector2i(next.x, next.y)):
		return NOWHERE
	for dz in [0, 1, -1, 2, -2, 3, -3]:
		if dz > MAX_STEP_UP or -dz > MAX_STEP_DOWN:
			continue
		var target: Vector3i = next + UP * dz
		if is_standable(target) and _has_headroom(from, target):
			return target
	return NOWHERE


## While stepping between heights the head passes through the higher of the two
## head positions, in both columns: that space must be free too.
func _has_headroom(from: Vector3i, to: Vector3i) -> bool:
	var top := maxi(from.z, to.z) + BODY_HEIGHT - 1
	for z in range(from.z, top + 1):
		if get_cell(Vector3i(from.x, from.y, z)) != Cell.AIR:
			return false
	for z in range(to.z, top + 1):
		if get_cell(Vector3i(to.x, to.y, z)) != Cell.AIR:
			return false
	return true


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


## Walking distance from `from` to every position within `max_steps`,
## ignoring units. Monsters use it to find the way around walls and up stairs.
func path_distances(from: Vector3i, max_steps: int = 1 << 30) -> Dictionary:
	var steps := {from: 0}
	var frontier: Array[Vector3i] = [from]
	while not frontier.is_empty():
		var current: Vector3i = frontier.pop_front()
		if steps[current] >= max_steps:
			continue
		for dir in DIRECTIONS:
			var next := step_target(current, dir)
			if next != NOWHERE and not steps.has(next):
				steps[next] = steps[current] + 1
				frontier.append(next)
	return steps


# ---------- Sight ----------

## Can a creature with feet at a see one with feet at b? Eye to eye, within
## SIGHT_RADIUS. So a waist-high wall does not hide you, a full wall does.
func can_see(a: Vector3i, b: Vector3i) -> bool:
	return sight_distance(a, b) <= SIGHT_RADIUS and has_line_of_sight(a + UP * EYE_HEIGHT, b + UP * EYE_HEIGHT)


## Walks the straight line between two voxels. Any solid voxel on the way
## blocks sight (water and air do not).
func has_line_of_sight(a: Vector3i, b: Vector3i) -> bool:
	var steps := maxi(sight_distance(a, b), absi(a.z - b.z))
	for i in range(1, steps):
		var t := float(i) / steps
		var p := Vector3i(roundi(lerpf(a.x, b.x, t)), roundi(lerpf(a.y, b.y, t)), roundi(lerpf(a.z, b.z, t)))
		if is_solid(p):
			return false
	return true


# ---------- Attacks ----------

## The voxel a melee attack (or a shove) from `from` in `dir` reaches:
## where a step would lead (so it follows stairs and slopes), else straight ahead.
func melee_target(from: Vector3i, dir: Vector2i) -> Vector3i:
	var target := step_target(from, dir)
	return target if target != NOWHERE else from + flat(dir)


## A projectile flying straight from the chest of a creature standing at `from`.
## Returns the first voxel that stops it: one inside a creature, or a solid one.
## Water and air do not stop it. If nothing is hit, returns the last voxel in the map.
func trace_line(from: Vector3i, dir: Vector2i, ignore: Unit = null) -> Vector3i:
	var p := from + UP * CHEST_HEIGHT
	while in_bounds(p + flat(dir)):
		p += flat(dir)
		var u := unit_at(p)
		if (u != null and u != ignore) or is_solid(p):
			return p
	return p


## The voxel an enemy's telegraphed attack will hit, given where it stands now.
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


## Damage for falling `voxels` voxels.
static func fall_damage(voxels: int) -> int:
	if voxels <= FALL_SAFE_DROP:
		return 0
	return ceili(float(voxels - FALL_SAFE_DROP) / FALL_VOXELS_PER_DAMAGE)


## Pushes a unit one voxel in `dir`.
##   Where a step could go (also up or down a step): the unit is moved there,
##     unless another creature stands there: 1 bump damage to both.
##   A wall in the way: 1 bump damage.
##   Water: the unit drowns.
##   Air (off a ledge): the unit falls, see fall_damage().
##   The map edge simply stops the push.
func push(unit: Unit, dir: Vector2i) -> void:
	var ahead := unit.pos + flat(dir)
	if not in_columns(Vector2i(ahead.x, ahead.y)):
		return
	var dest := step_target(unit.pos, dir)
	if dest != NOWHERE:
		var other := unit_overlapping(dest)
		if other != null and other != unit:
			add_log("%s crashes into %s." % [unit.display_name, other.display_name])
			hurt(unit, 1)
			hurt(other, 1)
		else:
			unit.pos = dest
		return
	var has_water := false
	for i in BODY_HEIGHT:
		var cell := get_cell(ahead + UP * i)
		if is_solid_cell(cell):
			add_log("%s slams into a wall." % unit.display_name)
			hurt(unit, 1)
			return
		if cell == Cell.WATER:
			has_water = true
	if has_water:
		_drown(unit)
		return
	var other := unit_overlapping(ahead)
	if other != null:
		add_log("%s crashes into %s." % [unit.display_name, other.display_name])
		hurt(unit, 1)
		hurt(other, 1)
		return
	_fall(unit, ahead)


func _drown(unit: Unit) -> void:
	unit.hp = 0
	add_log("%s goes into the water and drowns!" % unit.display_name)


## `start` is the air past a ledge: drop down to whatever is below it.
func _fall(unit: Unit, start: Vector3i) -> void:
	var landing := surface_below(Vector2i(start.x, start.y), start.z) + UP
	var voxels := start.z - landing.z
	if get_cell(landing + DOWN) == Cell.WATER:
		_drown(unit)
		return
	var other := unit_overlapping(landing)
	if other != null:
		add_log("%s teeters on the edge and hits %s." % [unit.display_name, other.display_name])
		hurt(unit, 1)
		hurt(other, 1)
		return
	unit.pos = landing
	add_log("%s falls %.1f m!" % [unit.display_name, voxels * VOXEL_METERS])
	var damage := fall_damage(voxels)
	if damage > 0:
		hurt(unit, damage)


func remove_dead_enemies() -> void:
	var alive: Array[Unit] = []
	for u in units:
		if u.is_alive() or not u.is_enemy():
			alive.append(u)
	units = alive
