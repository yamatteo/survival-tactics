extends Node2D
## Main game controller: owns the board, runs the turn loop, reads input and
## draws everything with plain shapes (no art assets needed yet).
##
## The world is a large random map with z-levels (hills, lakes), but you only
## see the 9x9 square around you, and monsters only see that far too. The view
## is top-down: each tile shows the first solid thing below your level, drawn
## lighter for every level it lies below you. Levels above you are cut away.
##
## Each turn:
##   1. Monsters act. Those that see you close in and TELEGRAPH an attack
##      (red tiles + lines); the rest wander.
##   2. You move once and/or shove once. Dodge the red tiles, or shove monsters
##      into each other, into water, or off cliffs.
##   3. Press Space (or use the arrow keys): monsters carry out their attacks.
##   Kill every monster in the world to win.

const TILE_SIZE := 64
const BOARD_ORIGIN := Vector2(32, 32)
const SIDEBAR_X := 640.0
const SIDEBAR_WIDTH := 340.0
const STEP_DELAY := 0.3  # seconds between visible monster actions
const REST_TURNS := 5  # turns with no monster hunting you to heal 1 HP
const FADE_PER_LEVEL := 0.28  # how much lighter each level below you looks
const MAX_FADE := 0.7

const COLORS := {
	"ground": Color("3b4a36"),
	"ground_alt": Color("36442f"),
	"cliff": Color("4a403a"),
	"cliff_edge": Color("2e2724"),
	"ramp": Color("8c7a52"),
	"water": Color("1f4a6e"),
	"fog": Color("c9d4dc"),  # what far-below levels fade toward
	"void": Color("0b0c0d"),
	"grid": Color(0, 0, 0, 0.25),
	"hover": Color(1, 1, 1, 0.6),
	"move": Color(1, 1, 1, 0.55),
	"ledge": Color(0, 0, 0, 0.6),
	"shove": Color(1.0, 0.6, 0.2),
	"danger": Color(0.9, 0.15, 0.1, 0.45),
	"danger_line": Color(1.0, 0.25, 0.2, 0.9),
	"hp": Color("5fd35f"),
	"hp_empty": Color(0, 0, 0, 0.5),
	"survivor": Color("e8d36a"),
	"brute": Color("c0504d"),
	"spitter": Color("9b59b6"),
	"text": Color("e0e0e0"),
	"dim": Color("8a8a8a"),
	"good": Color("7fdc7f"),
	"bad": Color("ff7070"),
}

const ARROW_KEYS := {
	KEY_UP: Vector2i.UP, KEY_W: Vector2i.UP,
	KEY_DOWN: Vector2i.DOWN, KEY_S: Vector2i.DOWN,
	KEY_LEFT: Vector2i.LEFT, KEY_A: Vector2i.LEFT,
	KEY_RIGHT: Vector2i.RIGHT, KEY_D: Vector2i.RIGHT,
}

enum Phase { PLAYER, ENEMY, WON, LOST }

var board: Board
var player: Unit
var world_seed := 0
var total_enemies := 0
var phase := Phase.ENEMY
var turn := 1
var has_moved := false
var has_attacked := false
var hunters := 0  # monsters that saw you this turn
var turns_unseen := 0
var hovered_column := Vector2i(-1, -1)


func _ready() -> void:
	new_game()


func new_game() -> void:
	world_seed = randi()
	board = WorldGen.generate(world_seed)
	player = board.player()
	total_enemies = board.enemies().size()
	turn = 1
	turns_unseen = 0
	board.add_log("You wake up in the wilds.")
	board.add_log("%d monsters roam this land. Kill them all." % total_enemies)
	start_turn()


# ---------- Turn loop ----------

## Monster phase: hunters move and telegraph, the rest wander.
func start_turn() -> void:
	phase = Phase.ENEMY
	has_moved = false
	has_attacked = false
	hunters = 0
	for enemy in board.enemies():
		if EnemyAI.take_turn(enemy, board, player):
			hunters += 1
			queue_redraw()
			await get_tree().create_timer(STEP_DELAY).timeout
	rest_if_safe()
	phase = Phase.PLAYER
	queue_redraw()


## Heals the survivor after REST_TURNS turns in a row with nobody hunting.
func rest_if_safe() -> void:
	if hunters > 0:
		turns_unseen = 0
		return
	turns_unseen += 1
	if turns_unseen >= REST_TURNS and player.hp < player.max_hp:
		player.hp += 1
		turns_unseen = 0
		board.add_log("You catch your breath. +1 HP.")


## Attack phase: every hunting monster hits the cell it telegraphed.
func end_player_turn() -> void:
	if phase != Phase.PLAYER:
		return
	phase = Phase.ENEMY
	for enemy in board.enemies():
		if not enemy.is_alive() or not enemy.has_intent():
			continue  # it may have been killed by another monster this phase
		var victim := board.unit_at(board.intent_target(enemy))
		if victim != null and victim != enemy:
			board.add_log("%s hits %s!" % [enemy.display_name, victim.display_name])
			board.hurt(victim, enemy.damage)
		else:
			board.add_log("%s attacks empty ground." % enemy.display_name)
		enemy.intent_dir = Vector2i.ZERO
		queue_redraw()
		await get_tree().create_timer(STEP_DELAY).timeout
	board.remove_dead_enemies()

	if not player.is_alive():
		phase = Phase.LOST
		board.add_log("You died. Press R to try again.")
	elif not check_victory():
		turn += 1
		start_turn()
	queue_redraw()


func check_victory() -> bool:
	if board.enemies().is_empty():
		phase = Phase.WON
		board.add_log("The land is clear. You survived!")
		return true
	return false


# ---------- Player actions ----------

## The direction to shove the monster at `cell`, or Vector2i.ZERO if you can't.
## Shoves reach the same cells a step would, so they follow ramps up and down.
func shove_direction(cell: Vector3i) -> Vector2i:
	var target := board.unit_at(cell)
	if has_attacked or target == null or not target.is_enemy():
		return Vector2i.ZERO
	for dir in Board.DIRECTIONS:
		if board.melee_target(player.pos, dir) == cell:
			return dir
	return Vector2i.ZERO


## Shove: 1 damage, then push the target one tile away from you.
func shove(target: Unit, dir: Vector2i) -> void:
	board.add_log("You shove the %s." % target.display_name)
	board.hurt(target, player.damage)
	if target.is_alive():
		board.push(target, dir)
	has_attacked = true
	board.remove_dead_enemies()
	check_victory()


func move_options() -> Array[Vector3i]:
	if has_moved or has_attacked:
		return []
	return board.reachable_tiles(player.pos, player.move_range)


func on_column_clicked(column: Vector2i) -> void:
	if phase != Phase.PLAYER or not in_view(column):
		return
	for u in board.enemies():
		if Vector2i(u.pos.x, u.pos.y) == column and shove_direction(u.pos) != Vector2i.ZERO:
			shove(u, shove_direction(u.pos))
			queue_redraw()
			return
	for tile in move_options():
		if Vector2i(tile.x, tile.y) == column:
			player.pos = tile
			has_moved = true
			break
	queue_redraw()


## Arrow keys / WASD: step or shove one tile in that direction, then end the turn.
func step(dir: Vector2i) -> void:
	if phase != Phase.PLAYER:
		return
	var reach := board.melee_target(player.pos, dir)
	var next := board.step_target(player.pos, dir)
	if shove_direction(reach) == dir:
		shove(board.unit_at(reach), dir)
	elif not has_moved and not has_attacked and next != Board.NOWHERE and board.is_free(next):
		player.pos = next
		has_moved = true
	else:
		return  # blocked: don't waste the turn
	end_player_turn()


func _unhandled_input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion:
		hovered_column = screen_to_column(get_local_mouse_position())
		queue_redraw()
		return
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		on_column_clicked(screen_to_column(get_local_mouse_position()))
		return
	var key := event as InputEventKey
	if key and key.pressed and not key.echo:
		if ARROW_KEYS.has(key.keycode):
			step(ARROW_KEYS[key.keycode])
			return
		match key.keycode:
			KEY_SPACE, KEY_ENTER:
				end_player_turn()
			KEY_R:
				if phase != Phase.ENEMY:
					new_game()


# ---------- Camera: the view follows the survivor ----------
# The screen shows columns (x, y) of the world; the level is chosen per tile.

## World column shown in the top-left corner of the view.
func view_corner() -> Vector2i:
	return Vector2i(player.pos.x, player.pos.y) - Vector2i(Board.SIGHT_RADIUS, Board.SIGHT_RADIUS)


func in_view(column: Vector2i) -> bool:
	var p := Vector2i(player.pos.x, player.pos.y)
	return maxi(absi(column.x - p.x), absi(column.y - p.y)) <= Board.SIGHT_RADIUS \
		and column.x >= 0 and column.y >= 0 and column.x < board.width and column.y < board.height


func tile_rect(column: Vector2i) -> Rect2:
	return Rect2(BOARD_ORIGIN + Vector2(column - view_corner()) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))


func cell_rect(p: Vector3i) -> Rect2:
	return tile_rect(Vector2i(p.x, p.y))


func cell_center(p: Vector3i) -> Vector2:
	return cell_rect(p).get_center()


func screen_to_column(screen_pos: Vector2) -> Vector2i:
	var local := (screen_pos - BOARD_ORIGIN) / TILE_SIZE
	return view_corner() + Vector2i(floori(local.x), floori(local.y))


## Lightens a color for things `levels_below` levels under the survivor.
func faded(color: Color, levels_below: int) -> Color:
	if levels_below <= 0:
		return color
	return color.lerp(COLORS["fog"], minf(levels_below * FADE_PER_LEVEL, MAX_FADE))


## Units you can see right now (the survivor always sees itself).
func is_unit_visible(u: Unit) -> bool:
	return u == player or (in_view(Vector2i(u.pos.x, u.pos.y)) and board.can_see(player.pos, u.pos))


# ---------- Drawing ----------

func _draw() -> void:
	if board == null:
		return
	draw_terrain()
	draw_player_options()
	draw_intents()
	draw_units()
	draw_sidebar()


func draw_terrain() -> void:
	var size := Board.SIGHT_RADIUS * 2 + 1
	for dy in size:
		for dx in size:
			var column := view_corner() + Vector2i(dx, dy)
			var rect := tile_rect(column)
			if not in_view(column):
				draw_rect(rect, COLORS["void"])
				continue
			var surface := board.surface_below(column, player.pos.z)
			var depth := player.pos.z - surface.z
			match board.get_cell(surface):
				Board.Cell.WALL:
					# Same level: a cliff face or boulder. Below: the top of one.
					draw_rect(rect, faded(COLORS["cliff_edge"], depth))
					draw_rect(rect.grow(-5), faded(COLORS["cliff"], depth))
				Board.Cell.WATER:
					draw_rect(rect, faded(COLORS["water"], depth))
				Board.Cell.RAMP:
					draw_rect(rect, faded(COLORS["ground"], depth))
					draw_ramp_arrow(rect, board.ramp_direction(surface), faded(COLORS["ramp"], depth))
				_:
					var ground: Color = COLORS["ground"] if (column.x + column.y) % 2 == 0 else COLORS["ground_alt"]
					draw_rect(rect, faded(ground, depth))
			draw_rect(rect, COLORS["grid"], false, 1.0)
			draw_ledges(column, surface)
	if in_view(hovered_column):
		draw_rect(tile_rect(hovered_column).grow(-2), COLORS["hover"], false, 2.0)


## A dark line on each side of the tile where the ground drops to a lower level.
func draw_ledges(column: Vector2i, surface: Vector3i) -> void:
	var rect := tile_rect(column)
	for dir in Board.DIRECTIONS:
		var neighbor := column + dir
		if not in_view(neighbor) or board.surface_below(neighbor, player.pos.z).z >= surface.z:
			continue
		var c := rect.get_center()
		var half := TILE_SIZE / 2.0
		var mid := c + Vector2(dir) * (half - 1.5)
		var along := Vector2(-dir.y, dir.x) * half
		draw_line(mid - along, mid + along, COLORS["ledge"], 3.0)


## A chevron pointing the way up the ramp.
func draw_ramp_arrow(rect: Rect2, dir: Vector2i, color: Color) -> void:
	if dir == Vector2i.ZERO:
		return
	var c := rect.get_center()
	var forward := Vector2(dir) * TILE_SIZE * 0.3
	var side := Vector2(-dir.y, dir.x) * TILE_SIZE * 0.3
	draw_colored_polygon(PackedVector2Array([c + forward, c - forward * 0.3 + side, c - forward * 0.3 - side]), color)


func draw_player_options() -> void:
	if phase != Phase.PLAYER:
		return
	for tile in move_options():
		draw_rect(cell_rect(tile).grow(-8), COLORS["move"], false, 2.0)
		if tile.z != player.pos.z:
			# Reached by a ramp: show which level you would end up on.
			draw_text_centered("%+d" % (tile.z - player.pos.z), cell_center(tile), 14, COLORS["move"])
	for u in board.enemies():
		if shove_direction(u.pos) != Vector2i.ZERO:
			draw_rect(cell_rect(u.pos).grow(-3), COLORS["shove"], false, 3.0)


func draw_intents() -> void:
	var damage_on_tile := {}  # column -> total incoming damage
	for enemy in board.enemies():
		if not enemy.has_intent() or not is_unit_visible(enemy):
			continue
		var target := board.intent_target(enemy)
		var column := Vector2i(target.x, target.y)
		if not in_view(column) or target == enemy.pos:
			continue
		damage_on_tile[column] = damage_on_tile.get(column, 0) + enemy.damage
		draw_line(cell_center(enemy.pos), cell_center(target), COLORS["danger_line"], 3.0)
		draw_circle(cell_center(target), 5.0, COLORS["danger_line"])
	for column: Vector2i in damage_on_tile:
		draw_rect(tile_rect(column), COLORS["danger"])
		var corner := tile_rect(column).position + Vector2(TILE_SIZE - 12, 14)
		draw_text_centered("-%d" % damage_on_tile[column], corner, 13, COLORS["text"])


func draw_units() -> void:
	for u in board.units:
		if not u.is_alive() or not is_unit_visible(u):
			continue
		var depth := player.pos.z - u.pos.z
		var center := cell_center(u.pos)
		draw_circle(center, TILE_SIZE * 0.32, faded(COLORS[u.kind], depth))
		draw_text_centered(u.letter, center, 24, Color.BLACK)
		if u.pos.z != player.pos.z:
			# Small level marker: "+1" means one level above you.
			var corner := cell_rect(u.pos).position + Vector2(12, 14)
			draw_text_centered("%+d" % (u.pos.z - player.pos.z), corner, 13, COLORS["text"])
		# Health pips under the unit.
		var pip := 7.0
		var gap := 2.0
		var start_x := center.x - u.max_hp * (pip + gap) / 2.0
		for i in u.max_hp:
			var r := Rect2(start_x + i * (pip + gap), center.y + TILE_SIZE * 0.36 - 4, pip, 5)
			draw_rect(r, COLORS["hp"] if i < u.hp else COLORS["hp_empty"])


func draw_sidebar() -> void:
	var y := 44.0
	y = draw_text_line("SURVIVAL TACTICS  (prototype)", y, 18, COLORS["text"])
	y = draw_text_line("Turn %d     HP %d / %d     Level %+d" % [turn, player.hp, player.max_hp, player.pos.z], y + 4, 16, COLORS["text"])
	y = draw_text_line("Monsters left: %d / %d" % [board.enemies().size(), total_enemies], y, 16, COLORS["text"])
	y = draw_text_line("Position %d, %d   (world %dx%d)" % [player.pos.x, player.pos.y, board.width, board.height], y, 13, COLORS["dim"])
	match phase:
		Phase.PLAYER:
			if hunters > 0:
				y = draw_text_line("%d monster(s) hunting you!" % hunters, y, 15, COLORS["bad"])
			else:
				y = draw_text_line("Unseen. Resting %d / %d" % [turns_unseen, REST_TURNS], y, 15, COLORS["good"])
			var move_text := "used" if has_moved or has_attacked else "ready"
			var shove_text := "used" if has_attacked else "ready"
			y = draw_text_line("Move: %s   Shove: %s" % [move_text, shove_text], y, 15, COLORS["good"])
		Phase.ENEMY:
			y = draw_text_line("Monsters are acting...", y, 15, COLORS["bad"])
		Phase.WON:
			y = draw_text_line("YOU CLEARED THE LAND!  Press R", y, 15, COLORS["good"])
		Phase.LOST:
			y = draw_text_line("YOU DIED.  Press R", y, 15, COLORS["bad"])
	y += 8
	for line in [
		"Arrows/WASD: step or shove, ends turn",
		"Click a lit tile: move up to 3 tiles",
		"Click adjacent monster: shove (1 dmg + push)",
		"Space: end turn      R: new world",
		"Red tiles: where monsters will strike",
		"Lighter tiles are levels below you",
		"Arrows on ground: ramps up. Cliffs block",
		"Push into rock: +1 dmg. Off a cliff: falls",
	]:
		y = draw_text_line(line, y, 13, COLORS["dim"])
	y += 10
	for line in board.log_lines.slice(-10):
		y = draw_text_line(line, y, 13, COLORS["text"])


## Draws one line of sidebar text and returns the y position for the next one.
func draw_text_line(text: String, y: float, size: int, color: Color) -> float:
	draw_string(ThemeDB.fallback_font, Vector2(SIDEBAR_X, y), text, HORIZONTAL_ALIGNMENT_LEFT, SIDEBAR_WIDTH, size, color)
	return y + size + 6


func draw_text_centered(text: String, center: Vector2, size: int, color: Color) -> void:
	var font := ThemeDB.fallback_font
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, center + Vector2(-width / 2.0, size * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
