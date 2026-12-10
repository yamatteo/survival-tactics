extends Node
## Main game controller: owns the board, runs the turn loop, reads input and
## draws everything. The world is drawn in 3D from plain coloured cubes (no art
## assets needed yet), with a sidebar of text on the right.
##
## The camera looks straight down from high above the survivor through a
## narrow lens. So the view is top-down, but things that stand higher look a
## little bigger and lean outward as you move: that is the depth cue.
## From above you see the top of every column, even a tree or a roof higher
## than you. When you are under a roof (or a tree), everything from that roof
## up is cut away, so you see the room you are in; cut walls show dark.
##
## Each turn:
##   1. Monsters act. Those that see you close in and TELEGRAPH an attack
##      (red tiles + lines); the rest wander.
##   2. You move once and/or shove once. Dodge the red tiles, or shove monsters
##      into each other, into water, or off ledges.
##   3. Press Space (or use the arrow keys): monsters carry out their attacks.
##   Kill every monster in the world to win.

const VIEW_SIZE := Vector2(640, 640)  # pixels for the 3D view, left of the sidebar
const SIDEBAR_X := 656.0
const SIDEBAR_WIDTH := 330.0
const STEP_DELAY := 0.3  # seconds between visible monster actions
const REST_TURNS := 5  # turns with no monster hunting you to heal 1 HP

## Camera height above the survivor's feet, in voxels. Higher = flatter view
## with less parallax; lower = stronger perspective.
const CAMERA_HEIGHT := 40.0
const VIEW_MARGIN := 0.4  # extra voxels shown around the sight square
const DEPTH_FADE_PER_VOXEL := 0.045  # how much darker each voxel below your feet looks
const MAX_DEPTH_FADE := 0.6
const HEIGHT_GLOW_PER_VOXEL := 0.03  # how much lighter things above your head look
const MAX_HEIGHT_GLOW := 0.25
const SIDE_SHADE := 0.72  # walls are darker than tops (north/south faces)
const SIDE_SHADE_EW := 0.6  # east/west faces

## Top and side colour of each kind of voxel.
const VOXEL_COLORS := {
	Board.Cell.WATER: [Color("2c5f8a"), Color("234c70")],
	Board.Cell.EARTH: [Color("56703f"), Color("6b5236")],
	Board.Cell.ROCK: [Color("7d7a76"), Color("67635f")],
	Board.Cell.CONCRETE: [Color("b3b0a8"), Color("98958d")],
	Board.Cell.WOOD: [Color("6e4f30"), Color("5a3f25")],
	Board.Cell.LEAVES: [Color("2f6b33"), Color("28592b")],
}

const COLORS := {
	"cut": Color("2a2826"),  # walls sliced by the roof cut-away
	"void": Color("0b0c0d"),
	"hover": Color(1, 1, 1, 0.7),
	"move": Color(1, 1, 1, 0.6),
	"shove": Color(1.0, 0.6, 0.2, 0.95),
	"danger": Color(0.9, 0.15, 0.1, 0.45),
	"danger_line": Color(1.0, 0.25, 0.2, 0.9),
	"hp": Color("5fd35f"),
	"hp_empty": Color(0, 0, 0, 0.6),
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

const NO_COLUMN := Vector2i(-1, -1)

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
var hovered_column := NO_COLUMN
var cut_z := Board.MAX_Z  # voxels above this height are not drawn

# Scene pieces, built in code by build_scene().
var view_container: SubViewportContainer
var camera: Camera3D
var terrain: MeshInstance3D
var overlay: MeshInstance3D
var overlay_labels: Node3D
var units_root: Node3D
var hud: Control
var unit_materials := {}

# Vertices of the overlay mesh while it is being built.
var _overlay_vertices := PackedVector3Array()
var _overlay_colors := PackedColorArray()


func _ready() -> void:
	build_scene()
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
	refresh()
	for enemy in board.enemies():
		if EnemyAI.take_turn(enemy, board, player):
			hunters += 1
			refresh()
			await get_tree().create_timer(STEP_DELAY).timeout
	rest_if_safe()
	phase = Phase.PLAYER
	refresh()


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


## Attack phase: every hunting monster hits the voxel it telegraphed.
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
		refresh()
		await get_tree().create_timer(STEP_DELAY).timeout
	board.remove_dead_enemies()

	if not player.is_alive():
		phase = Phase.LOST
		board.add_log("You died. Press R to try again.")
	elif not check_victory():
		turn += 1
		start_turn()
	refresh()


func check_victory() -> bool:
	if board.enemies().is_empty():
		phase = Phase.WON
		board.add_log("The land is clear. You survived!")
		return true
	return false


# ---------- Player actions ----------

## The direction to shove the monster at `feet`, or Vector2i.ZERO if you can't.
## Shoves reach the same voxels a step would, so they follow stairs up and down.
func shove_direction(feet: Vector3i) -> Vector2i:
	var target := board.unit_at(feet)
	if has_attacked or target == null or not target.is_enemy():
		return Vector2i.ZERO
	for dir in Board.DIRECTIONS:
		if board.melee_target(player.pos, dir) == feet:
			return dir
	return Vector2i.ZERO


## Shove: 1 damage, then push the target one voxel away from you.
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
			refresh()
			return
	# Several spots in one column (under and over a stair landing): take the highest you can see.
	var best := Board.NOWHERE
	for tile in move_options():
		if Vector2i(tile.x, tile.y) == column and tile.z <= cut_z and tile.z > best.z:
			best = tile
	if best != Board.NOWHERE:
		player.pos = best
		has_moved = true
	refresh()


## Arrow keys / WASD: step or shove one voxel in that direction, then end the turn.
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
	if event is InputEventMouseMotion:
		var column := pick_column(view_container.get_local_mouse_position())
		if column != hovered_column:
			hovered_column = column
			rebuild_overlay()
		return
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		on_column_clicked(pick_column(view_container.get_local_mouse_position()))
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


# ---------- What you can see ----------

func in_view(column: Vector2i) -> bool:
	var p := Vector2i(player.pos.x, player.pos.y)
	return maxi(absi(column.x - p.x), absi(column.y - p.y)) <= Board.SIGHT_RADIUS and board.in_columns(column)


## Units you can see right now (the survivor always sees itself).
func is_unit_visible(u: Unit) -> bool:
	if u == player:
		return true
	return in_view(Vector2i(u.pos.x, u.pos.y)) and u.pos.z <= cut_z and board.can_see(player.pos, u.pos)


## Height of the cut-away: under open sky nothing is cut; under a roof,
## everything from the roof up is hidden.
func compute_cut() -> int:
	var roof := board.roof_above(player.pos)
	return Board.MAX_Z if roof == Board.NOWHERE else roof.z - 1


# ---------- 3D scene ----------
# The board's (x, y, z) maps to Godot's 3D axes as (x, z, y): Godot's Y is up.
# One voxel is one unit. North (smaller y) is the top of the screen.

func build_scene() -> void:
	view_container = SubViewportContainer.new()
	view_container.stretch = true
	view_container.size = VIEW_SIZE
	view_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(view_container)
	var viewport := SubViewport.new()
	viewport.transparent_bg = true
	viewport.size = Vector2i(VIEW_SIZE)
	view_container.add_child(viewport)
	var world := Node3D.new()
	viewport.add_child(world)

	camera = Camera3D.new()
	camera.rotation_degrees = Vector3(-90, 0, 0)  # straight down, north up
	camera.fov = rad_to_deg(2.0 * atan((Board.SIGHT_RADIUS + 0.5 + VIEW_MARGIN) / CAMERA_HEIGHT))
	camera.near = 1.0
	camera.far = CAMERA_HEIGHT + (Board.MAX_Z - Board.MIN_Z) + 10.0
	camera.current = true
	world.add_child(camera)

	terrain = MeshInstance3D.new()
	terrain.material_override = _flat_material(false)
	world.add_child(terrain)
	units_root = Node3D.new()
	world.add_child(units_root)
	overlay = MeshInstance3D.new()
	overlay.material_override = _flat_material(true)
	world.add_child(overlay)
	overlay_labels = Node3D.new()
	world.add_child(overlay_labels)

	for kind: String in Unit.STATS:
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = COLORS[kind]
		unit_materials[kind] = material

	hud = Control.new()
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.draw.connect(draw_hud)
	add_child(hud)


## Unlit material coloured by vertex colours. Overlays are see-through and
## drawn on top of everything, so a telegraph is never hidden behind a wall.
func _flat_material(is_overlay: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if is_overlay:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.no_depth_test = true
		material.render_priority = 10
	return material


## Redraws everything for the current state of the board.
func refresh() -> void:
	if board == null or camera == null:
		return
	cut_z = compute_cut()
	camera.position = Vector3(player.pos.x + 0.5, player.pos.z + CAMERA_HEIGHT, player.pos.y + 0.5)
	rebuild_terrain()
	rebuild_units()
	rebuild_overlay()
	hud.queue_redraw()


## One mesh with every visible voxel face in the sight square, up to the cut.
func rebuild_terrain() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := 0
	var r := Board.SIGHT_RADIUS
	for y in range(player.pos.y - r, player.pos.y + r + 1):
		for x in range(player.pos.x - r, player.pos.x + r + 1):
			var column := Vector2i(x, y)
			if not board.in_columns(column):
				continue
			# Only voxels between the lowest neighbouring surface and the cut can show.
			var lowest := board.surface_below(column, cut_z).z
			for dir in Board.DIRECTIONS:
				if in_view(column + dir):
					lowest = mini(lowest, board.surface_below(column + dir, cut_z).z)
			for z in range(lowest, cut_z + 1):
				faces += _add_voxel_faces(st, Vector3i(x, y, z))
	terrain.mesh = st.commit() if faces > 0 else null


## Adds the faces of voxel p that touch air (no bottoms: the camera is above).
## Returns how many faces were added.
func _add_voxel_faces(st: SurfaceTool, p: Vector3i) -> int:
	var cell := board.get_cell(p)
	if cell == Board.Cell.AIR:
		return 0
	var colors: Array = VOXEL_COLORS[cell]
	var tint := _depth_tint(p)
	var faces := 0
	var x := float(p.x)
	var y := float(p.y)
	var z := float(p.z)
	var above := board.get_cell(p + Board.UP)
	if p.z == cut_z and above != Board.Cell.AIR and Board.is_solid_cell(cell):
		# Sliced by the cut-away: draw the cross-section dark, like a floor plan.
		_add_quad(st, Vector3(x, z + 1, y), Vector3(x + 1, z + 1, y), Vector3(x + 1, z + 1, y + 1), Vector3(x, z + 1, y + 1), COLORS["cut"])
		faces += 1
	elif above == Board.Cell.AIR or p.z == cut_z:
		var top: Color = colors[0]
		if (p.x + p.y) % 2 == 0:
			top = top.darkened(0.04)  # faint checkerboard so single voxels can be counted
		_add_quad(st, Vector3(x, z + 1, y), Vector3(x + 1, z + 1, y), Vector3(x + 1, z + 1, y + 1), Vector3(x, z + 1, y + 1), _tinted(top, tint))
		faces += 1
	for dir in Board.DIRECTIONS:
		var n := p + Board.flat(dir)
		if not in_view(Vector2i(n.x, n.y)) or board.get_cell(n) != Board.Cell.AIR:
			continue
		var shade := SIDE_SHADE if dir.x == 0 else SIDE_SHADE_EW
		var side: Color = (colors[1] as Color) * shade
		side.a = 1.0
		# The face on the side of the voxel facing `dir`.
		var cx := x + 0.5 + dir.x * 0.5
		var cy := y + 0.5 + dir.y * 0.5
		var along := Vector2(-dir.y, dir.x) * 0.5
		_add_quad(st,
			Vector3(cx - along.x, z, cy - along.y), Vector3(cx + along.x, z, cy + along.y),
			Vector3(cx + along.x, z + 1, cy + along.y), Vector3(cx - along.x, z + 1, cy - along.y),
			_tinted(side, tint))
		faces += 1
	return faces


## Positive: voxels below your feet, which get darker. Negative: above your head, lighter.
func _depth_tint(p: Vector3i) -> float:
	var below := player.pos.z - 1 - p.z
	if below > 0:
		return minf(below * DEPTH_FADE_PER_VOXEL, MAX_DEPTH_FADE)
	var above := p.z - (player.pos.z + Board.BODY_HEIGHT)
	if above > 0:
		return -minf(above * HEIGHT_GLOW_PER_VOXEL, MAX_HEIGHT_GLOW)
	return 0.0


func _tinted(color: Color, tint: float) -> Color:
	if tint > 0.0:
		return color.lerp(COLORS["void"], tint)
	return color.lerp(Color.WHITE, -tint)


func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	for v in [a, b, c, a, c, d]:
		st.set_color(color)
		st.add_vertex(v)


## A standing cylinder per visible creature, with its letter on top.
func rebuild_units() -> void:
	for child in units_root.get_children():
		child.queue_free()
	for u in board.units:
		if not u.is_alive() or not is_unit_visible(u):
			continue
		var body := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.36
		mesh.bottom_radius = 0.3
		mesh.height = Board.BODY_HEIGHT - 0.15
		mesh.radial_segments = 16
		mesh.rings = 1
		body.mesh = mesh
		body.material_override = unit_materials[u.kind]
		body.position = Vector3(u.pos.x + 0.5, u.pos.z + mesh.height / 2.0, u.pos.y + 0.5)
		units_root.add_child(body)
		var label := _flat_label(u.letter, 56, Color.BLACK)
		label.position = Vector3(u.pos.x + 0.5, u.pos.z + Board.BODY_HEIGHT, u.pos.y + 0.5)
		units_root.add_child(label)


## Text lying flat and facing up, so the camera above reads it.
func _flat_label(text: String, font_size: int, color: Color) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font_size = font_size
	label.pixel_size = 0.008
	label.modulate = color
	label.outline_size = 0
	label.rotation_degrees = Vector3(-90, 0, 0)
	label.no_depth_test = true
	label.render_priority = 20
	return label


# ---------- Overlay: move options, telegraphs, health, hover ----------

func rebuild_overlay() -> void:
	if board == null or overlay == null:
		return
	_overlay_vertices = PackedVector3Array()
	_overlay_colors = PackedColorArray()
	for child in overlay_labels.get_children():
		child.queue_free()

	if in_view(hovered_column):
		_overlay_frame(hovered_column, board.floor_height(hovered_column, cut_z), 0.03, 0.06, COLORS["hover"])
	if phase == Phase.PLAYER:
		for tile in move_options():
			if tile.z <= cut_z:
				_overlay_frame(Vector2i(tile.x, tile.y), tile.z, 0.2, 0.05, COLORS["move"])
		for u in board.enemies():
			if shove_direction(u.pos) != Vector2i.ZERO:
				_overlay_frame(Vector2i(u.pos.x, u.pos.y), u.pos.z, 0.0, 0.09, COLORS["shove"])
	_overlay_intents()
	_overlay_health()

	var mesh: ArrayMesh = null
	if not _overlay_vertices.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _overlay_vertices
		arrays[Mesh.ARRAY_COLOR] = _overlay_colors
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	overlay.mesh = mesh


func _overlay_intents() -> void:
	var damage_on_tile := {}  # column -> [total incoming damage, floor height]
	for enemy in board.enemies():
		if not enemy.has_intent() or not is_unit_visible(enemy):
			continue
		var target := board.intent_target(enemy)
		var column := Vector2i(target.x, target.y)
		if not in_view(column) or Board.in_body(enemy.pos, target):
			continue
		var floor_z := board.floor_height(column, target.z)
		var entry: Array = damage_on_tile.get(column, [0, floor_z])
		entry[0] += enemy.damage
		damage_on_tile[column] = entry
		var from := Vector3(enemy.pos.x + 0.5, enemy.pos.z + Board.CHEST_HEIGHT + 0.5, enemy.pos.y + 0.5)
		var to := Vector3(target.x + 0.5, target.z + 0.5, target.y + 0.5)
		_overlay_line(from, to, 0.1, COLORS["danger_line"])
		_overlay_square(Vector3(to.x, to.y, to.z), 0.12, COLORS["danger_line"])
	for column: Vector2i in damage_on_tile:
		var entry: Array = damage_on_tile[column]
		_overlay_frame(column, entry[1], 0.0, 0.5, COLORS["danger"])
		var label := _flat_label("-%d" % entry[0], 60, COLORS["text"])
		label.position = Vector3(column.x + 0.78, entry[1] + 0.1, column.y + 0.22)
		overlay_labels.add_child(label)


## Health pips floating over each visible creature's head.
func _overlay_health() -> void:
	var pip := 0.13
	var gap := 0.04
	for u in board.units:
		if not u.is_alive() or not is_unit_visible(u):
			continue
		var h := u.pos.z + Board.BODY_HEIGHT + 0.1
		var start_x := u.pos.x + 0.5 - u.max_hp * (pip + gap) / 2.0
		var y := u.pos.y + 0.88
		for i in u.max_hp:
			var x := start_x + i * (pip + gap)
			var color: Color = COLORS["hp"] if i < u.hp else COLORS["hp_empty"]
			_overlay_quad(Vector3(x, h, y), Vector3(x + pip, h, y), Vector3(x + pip, h, y + 0.09), Vector3(x, h, y + 0.09), color)


## A square ring lying on the floor of `column` at height `floor_z`.
## `inset` shrinks it from the voxel edge; a thickness of 0.5 fills it.
func _overlay_frame(column: Vector2i, floor_z: float, inset: float, thickness: float, color: Color) -> void:
	var h := floor_z + 0.02
	var a := Vector2(column.x + inset, column.y + inset)
	var b := Vector2(column.x + 1 - inset, column.y + 1 - inset)
	var t := minf(thickness, (b.x - a.x) / 2.0)
	_overlay_rect(Vector2(a.x, a.y), Vector2(b.x, a.y + t), h, color)  # north
	_overlay_rect(Vector2(a.x, b.y - t), Vector2(b.x, b.y), h, color)  # south
	if b.y - a.y > 2.0 * t:
		_overlay_rect(Vector2(a.x, a.y + t), Vector2(a.x + t, b.y - t), h, color)  # west
		_overlay_rect(Vector2(b.x - t, a.y + t), Vector2(b.x, b.y - t), h, color)  # east


func _overlay_rect(a: Vector2, b: Vector2, h: float, color: Color) -> void:
	_overlay_quad(Vector3(a.x, h, a.y), Vector3(b.x, h, a.y), Vector3(b.x, h, b.y), Vector3(a.x, h, b.y), color)


func _overlay_square(center: Vector3, half: float, color: Color) -> void:
	_overlay_rect(Vector2(center.x - half, center.z - half), Vector2(center.x + half, center.z + half), center.y, color)


## A flat ribbon from a to b (seen from above it looks like a thick line).
func _overlay_line(a: Vector3, b: Vector3, width: float, color: Color) -> void:
	var along := Vector3(b.x - a.x, 0, b.z - a.z)
	if along.length() < 0.001:
		return
	var side := Vector3(-along.z, 0, along.x).normalized() * width / 2.0
	_overlay_quad(a + side, b + side, b - side, a - side, color)


func _overlay_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	for v in [a, b, c, a, c, d]:
		_overlay_vertices.append(v)
		_overlay_colors.append(color)


# ---------- Mouse picking ----------

## The column under the mouse: follows the camera ray down from the cut-away
## until it meets a creature or a voxel. NO_COLUMN if it meets nothing in view.
func pick_column(screen_pos: Vector2) -> Vector2i:
	if board == null or not Rect2(Vector2.ZERO, VIEW_SIZE).has_point(screen_pos):
		return NO_COLUMN
	var origin := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	if dir.y >= -0.001:
		return NO_COLUMN
	var start_h := minf(origin.y, cut_z + 1 + Board.BODY_HEIGHT)
	var t := (origin.y - start_h) / -dir.y
	var visible_units: Array[Unit] = []
	for u in board.units:
		if u.is_alive() and is_unit_visible(u):
			visible_units.append(u)
	while true:
		var q := origin + dir * t
		var p := Vector3i(floori(q.x), floori(q.z), floori(q.y))
		if p.z < Board.MIN_Z:
			return NO_COLUMN
		var column := Vector2i(p.x, p.y)
		if in_view(column):
			for u in visible_units:
				if Board.in_body(u.pos, p):
					return column
			if p.z <= cut_z and board.get_cell(p) != Board.Cell.AIR:
				return column
		t += 0.05
	return NO_COLUMN


# ---------- Sidebar ----------

func draw_hud() -> void:
	if board == null:
		return
	var y := 36.0
	y = draw_text_line("SURVIVAL TACTICS  (prototype)", y, 18, COLORS["text"])
	y = draw_text_line("Turn %d     HP %d / %d" % [turn, player.hp, player.max_hp], y + 4, 16, COLORS["text"])
	y = draw_text_line("Monsters left: %d / %d" % [board.enemies().size(), total_enemies], y, 16, COLORS["text"])
	var place := "indoors / under cover" if cut_z < Board.MAX_Z else "open sky"
	y = draw_text_line("Position %d, %d   height %.1f m   %s" % [player.pos.x, player.pos.y, player.pos.z * Board.VOXEL_METERS, place], y, 13, COLORS["dim"])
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
		"Click a lit square: move up to %d voxels" % player.move_range,
		"Click adjacent monster: shove (1 dmg + push)",
		"Space: end turn      R: new world",
		"Red squares: where monsters will strike",
		"1 voxel = 60 cm. You can step up or down 1",
		"Grey blocks are concrete; stairs go up 1 a step",
		"Under a roof, everything above it is cut away",
		"Push into a wall: +1 dmg. Off a ledge: falls",
	]:
		y = draw_text_line(line, y, 13, COLORS["dim"])
	y += 10
	for line in board.log_lines.slice(-10):
		y = draw_text_line(line, y, 13, COLORS["text"])


## Draws one line of sidebar text and returns the y position for the next one.
func draw_text_line(text: String, y: float, size: int, color: Color) -> float:
	hud.draw_string(ThemeDB.fallback_font, Vector2(SIDEBAR_X, y), text, HORIZONTAL_ALIGNMENT_LEFT, SIDEBAR_WIDTH, size, color)
	return y + size + 6
