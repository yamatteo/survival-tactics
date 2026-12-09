extends Node2D
## Main game controller: owns the board, runs the turn loop, reads input and
## draws everything with plain shapes (no art assets needed yet).
##
## Turn order (telegraphed tactics):
##   1. Enemies move and TELEGRAPH their attacks (red tiles + lines).
##   2. You move once and/or shove once. Dodge the red tiles, or shove enemies
##      so their attacks hit each other, or into water and rocks.
##   3. Press Space: enemies carry out the attacks they telegraphed.
##   Survive TURNS_TO_SURVIVE turns to win.

const TILE_SIZE := 64
const BOARD_ORIGIN := Vector2(32, 32)
const SIDEBAR_X := 580.0
const SIDEBAR_WIDTH := 340.0
const TURNS_TO_SURVIVE := 6
const REINFORCEMENT_TURNS := [2, 4]  # a new enemy arrives at the start of these turns
const STEP_DELAY := 0.3  # seconds between enemy actions, so you can follow them

## Map legend: . ground, # rock, ~ water, @ survivor, B brute, S spitter
const LAYOUT := [
	"..#.....",
	".....~~.",
	"..B..~..",
	"........",
	".#..@..#",
	"......S.",
	".~~.....",
	"....#...",
]

const COLORS := {
	"ground": Color("3b4a36"),
	"ground_alt": Color("36442f"),
	"rock": Color("6b6460"),
	"water": Color("1f4a6e"),
	"grid": Color(0, 0, 0, 0.25),
	"hover": Color(1, 1, 1, 0.6),
	"move": Color(0.85, 0.95, 1.0, 0.22),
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

enum Phase { PLAYER, ENEMY, WON, LOST }

var board: Board
var player: Unit
var phase := Phase.ENEMY
var turn := 1
var has_moved := false
var has_attacked := false
var hovered_tile := Vector2i(-1, -1)


func _ready() -> void:
	new_game()


func new_game() -> void:
	board = Board.from_layout(LAYOUT)
	player = board.player()
	turn = 1
	board.add_log("You wake up in the wilds.")
	board.add_log("Survive %d turns." % TURNS_TO_SURVIVE)
	start_turn()


# ---------- Turn loop ----------

## Enemy planning phase: reinforcements arrive, enemies move and telegraph.
func start_turn() -> void:
	phase = Phase.ENEMY
	has_moved = false
	has_attacked = false
	if turn in REINFORCEMENT_TURNS:
		spawn_reinforcement()
	for enemy in board.enemies():
		EnemyAI.plan_turn(enemy, board, player)
		queue_redraw()
		await get_tree().create_timer(STEP_DELAY).timeout
	phase = Phase.PLAYER
	board.add_log("-- Turn %d: your move --" % turn)
	queue_redraw()


## Enemy attack phase: every enemy hits the tile it telegraphed.
func end_player_turn() -> void:
	if phase != Phase.PLAYER:
		return
	phase = Phase.ENEMY
	for enemy in board.enemies():
		if not enemy.is_alive() or not enemy.has_intent():
			continue  # it may have been killed by another enemy this phase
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
	elif turn >= TURNS_TO_SURVIVE:
		phase = Phase.WON
		board.add_log("You survived! Press R to play again.")
	elif not check_victory():
		turn += 1
		start_turn()
	queue_redraw()


## Wins early if every enemy is dead and no more are coming.
func check_victory() -> bool:
	var more_coming := false
	for t in REINFORCEMENT_TURNS:
		if t > turn:
			more_coming = true
	if board.enemies().is_empty() and not more_coming:
		phase = Phase.WON
		board.add_log("The area is clear. You survived!")
		return true
	return false


func spawn_reinforcement() -> void:
	var candidates: Array[Vector2i] = []
	for y in board.height:
		for x in board.width:
			var p := Vector2i(x, y)
			var on_edge := x == 0 or y == 0 or x == board.width - 1 or y == board.height - 1
			if on_edge and board.is_free(p) and Board.distance(p, player.pos) >= 4:
				candidates.append(p)
	if candidates.is_empty():
		return
	var kind: String = ["brute", "spitter"].pick_random()
	var enemy := Unit.new(kind, candidates.pick_random())
	board.units.append(enemy)
	board.add_log("A %s emerges from the wilds!" % enemy.display_name)


# ---------- Player actions ----------

func can_move_to(tile: Vector2i) -> bool:
	return not has_moved and not has_attacked \
		and tile in board.reachable_tiles(player.pos, player.move_range)


func can_shove(tile: Vector2i) -> bool:
	var target := board.unit_at(tile)
	return not has_attacked and target != null and target.is_enemy() \
		and Board.distance(player.pos, tile) == 1


## Shove: 1 damage, then push the target one tile away from you.
func shove(target: Unit) -> void:
	var dir := target.pos - player.pos
	board.add_log("You shove the %s." % target.display_name)
	board.hurt(target, player.damage)
	if target.is_alive():
		board.push(target, dir)
	has_attacked = true
	board.remove_dead_enemies()
	check_victory()


func on_tile_clicked(tile: Vector2i) -> void:
	if phase != Phase.PLAYER or not board.in_bounds(tile):
		return
	if can_shove(tile):
		shove(board.unit_at(tile))
	elif can_move_to(tile):
		player.pos = tile
		has_moved = true
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion:
		hovered_tile = screen_to_tile(get_local_mouse_position())
		queue_redraw()
		return
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		on_tile_clicked(screen_to_tile(get_local_mouse_position()))
		return
	var key := event as InputEventKey
	if key and key.pressed and not key.echo:
		match key.keycode:
			KEY_SPACE, KEY_ENTER:
				end_player_turn()
			KEY_R:
				if phase != Phase.ENEMY:
					new_game()


# ---------- Drawing ----------

func tile_rect(p: Vector2i) -> Rect2:
	return Rect2(BOARD_ORIGIN + Vector2(p) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))


func tile_center(p: Vector2i) -> Vector2:
	return tile_rect(p).get_center()


func screen_to_tile(screen_pos: Vector2) -> Vector2i:
	var local := (screen_pos - BOARD_ORIGIN) / TILE_SIZE
	return Vector2i(floori(local.x), floori(local.y))


func _draw() -> void:
	if board == null:
		return
	draw_terrain()
	draw_player_options()
	draw_intents()
	draw_units()
	draw_sidebar()


func draw_terrain() -> void:
	for y in board.height:
		for x in board.width:
			var p := Vector2i(x, y)
			var rect := tile_rect(p)
			match board.get_tile(p):
				Board.Tile.ROCK:
					draw_rect(rect, COLORS["ground_alt"])
					draw_circle(rect.get_center(), TILE_SIZE * 0.4, COLORS["rock"])
				Board.Tile.WATER:
					draw_rect(rect, COLORS["water"])
				_:
					draw_rect(rect, COLORS["ground"] if (x + y) % 2 == 0 else COLORS["ground_alt"])
			draw_rect(rect, COLORS["grid"], false, 1.0)
	if board.in_bounds(hovered_tile):
		draw_rect(tile_rect(hovered_tile).grow(-2), COLORS["hover"], false, 2.0)


func draw_player_options() -> void:
	if phase != Phase.PLAYER:
		return
	if not has_moved and not has_attacked:
		for tile in board.reachable_tiles(player.pos, player.move_range):
			draw_rect(tile_rect(tile), COLORS["move"])
	for dir in Board.DIRECTIONS:
		var tile := player.pos + dir
		if can_shove(tile):
			draw_rect(tile_rect(tile).grow(-3), COLORS["shove"], false, 3.0)


func draw_intents() -> void:
	var damage_on_tile := {}  # tile -> total incoming damage
	for enemy in board.enemies():
		if not enemy.has_intent():
			continue
		var target := board.intent_target(enemy)
		if not board.in_bounds(target) or target == enemy.pos:
			continue
		damage_on_tile[target] = damage_on_tile.get(target, 0) + enemy.damage
		draw_line(tile_center(enemy.pos), tile_center(target), COLORS["danger_line"], 3.0)
		draw_circle(tile_center(target), 5.0, COLORS["danger_line"])
	for tile: Vector2i in damage_on_tile:
		draw_rect(tile_rect(tile), COLORS["danger"])
		var corner := tile_rect(tile).position + Vector2(TILE_SIZE - 12, 14)
		draw_text_centered("-%d" % damage_on_tile[tile], corner, 13, COLORS["text"])


func draw_units() -> void:
	for u in board.units:
		if not u.is_alive():
			continue
		var center := tile_center(u.pos)
		draw_circle(center, TILE_SIZE * 0.32, COLORS[u.kind])
		draw_text_centered(u.letter, center, 24, Color.BLACK)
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
	y = draw_text_line("Turn %d / %d     HP %d / %d" % [turn, TURNS_TO_SURVIVE, player.hp, player.max_hp], y + 4, 16, COLORS["text"])
	match phase:
		Phase.PLAYER:
			var move_text := "used" if has_moved or has_attacked else "ready"
			var shove_text := "used" if has_attacked else "ready"
			y = draw_text_line("Your move   Move: %s   Shove: %s" % [move_text, shove_text], y, 15, COLORS["good"])
		Phase.ENEMY:
			y = draw_text_line("Enemies are acting...", y, 15, COLORS["bad"])
		Phase.WON:
			y = draw_text_line("YOU SURVIVED!  Press R", y, 15, COLORS["good"])
		Phase.LOST:
			y = draw_text_line("YOU DIED.  Press R", y, 15, COLORS["bad"])
	y += 8
	for line in [
		"Click a lit tile: move (before shoving)",
		"Click adjacent enemy: shove (1 dmg + push)",
		"Space: end turn      R: restart",
		"Red tiles: where enemies will strike",
		"Push into rock/unit: +1 dmg. Water: drowns",
	]:
		y = draw_text_line(line, y, 13, COLORS["dim"])
	y += 10
	for line in board.log_lines:
		y = draw_text_line(line, y, 13, COLORS["text"])


## Draws one line of sidebar text and returns the y position for the next one.
func draw_text_line(text: String, y: float, size: int, color: Color) -> float:
	draw_string(ThemeDB.fallback_font, Vector2(SIDEBAR_X, y), text, HORIZONTAL_ALIGNMENT_LEFT, SIDEBAR_WIDTH, size, color)
	return y + size + 6


func draw_text_centered(text: String, center: Vector2, size: int, color: Color) -> void:
	var font := ThemeDB.fallback_font
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, center + Vector2(-width / 2.0, size * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
