# Survival Tactics (working title)

A prototype for a survival open-world roguelike with turn-based, telegraphed
grid combat. You wake up in a random 64x64 wilderness with hills, lakes and
20 monsters roaming it, and you can only see the 9x9 square around you.
Kill them all.

![screenshot](docs/screenshot.png)

## How to run it

1. Download **Godot 4.7** (the standard build, not the .NET one) from
   https://godotengine.org/download. It is a single program, no installer needed.
2. Open Godot. In the Project Manager click **Import**, pick this folder's
   `project.godot`, then **Import & Edit**.
3. Press **F5** (or the ▶ button top right) to play.

From a terminal you can also run it directly:

```
godot --path /path/to/survival-tactics
```

## How to play

- You see 4 tiles in every direction (a 9x9 square), and so do the monsters.
  A monster that can't see you wanders at random.
- A monster that sees you closes in and **telegraphs** its attack: red tiles
  with a line from the attacker and the damage they will take.
- Arrow keys or WASD: step one tile (or shove a monster in that direction),
  and end the turn. Good for exploring.
- In a fight you can instead **move** up to 3 tiles (click a lit tile), then
  **shove** (click an adjacent monster: 1 damage and a push one tile away),
  then press **Space** to end the turn.
- Pushing into a rock or another creature deals 1 extra damage to both.
  Pushing into water drowns the target. Monsters happily hit each other.
- The world has z-levels: lakes go below level 0, hills rise up to level 4.
  The view is top-down: every tile shows the first solid thing at or below
  your level, drawn lighter for each level it lies below you, with a dark line
  where the ground drops. Levels above you are cut away (they show as rock).
- Ramps (the arrows on the ground) lead one level up, toward the arrow.
  Cliffs block walking and higher ground blocks sight. Shoving a monster off a
  ledge makes it fall: 1 damage per level.
- After 5 turns in a row with nobody hunting you, you heal 1 HP.
- Kill every monster to win. **R** starts a new random world.

## Project layout

```
project.godot        Godot project settings (window size, renderer)
scenes/main.tscn     The only scene: one Node2D running scripts/game.gd
scripts/game.gd      Turn loop, input, and all drawing (plain shapes, no art yet)
scripts/board.gd     The world: z-level cells, units, sight, movement, damage, pushes, falls
scripts/world_gen.gd Random world: height-map hills, lakes, ramps, monster placement
scripts/unit.gd      One creature; all stats are in the STATS table at the top
scripts/enemy_ai.gd  Monsters: wander when unaware, close in and telegraph when they see you
tests/smoke_test.gd  Headless checks of the rules plus a full simulated game
```

Things that are easy to tweak:

- World size, monster count, hill height, lakes and ramps: constants at the
  top of `scripts/world_gen.gd`.
- Level range and fall damage: `MIN_Z`, `MAX_Z`, `FALL_DAMAGE_PER_LEVEL` in
  `scripts/board.gd`. How fast lower levels fade: `FADE_PER_LEVEL` in
  `scripts/game.gd`.
- How far everyone sees: `SIGHT_RADIUS` in `scripts/board.gd`.
- Stats: `STATS` in `scripts/unit.gd`.
- Healing pace: `REST_TURNS` in `scripts/game.gd`.
- `Board.from_layers()` builds a hand-drawn multi-level map from text, one
  picture per level; the tests use it.

## Running the tests

```
godot --headless --path . --import          # first time only, builds the class cache
godot --headless --path . --script res://tests/smoke_test.gd
```

## Desktop or browser?

Desktop is the default, and it is the easiest while developing. The project uses
the Compatibility renderer, so it can also be exported to the web later
(Project > Export > Web) without changing any code.

## Possible next steps

- Survival layer: hunger, an inventory and scavenging between fights.
- A minimap of the places you have already explored.
- Multi-floor buildings: the cell model (AIR, FLOOR, WALL, ...) already
  stacks, so a building is walls and floors on several levels plus stairs.
- More enemy and attack types (area attacks, burrowers, ranged lobs).
- Procedurally generated combat maps.
