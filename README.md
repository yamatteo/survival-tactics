# Survival Tactics (working title)

A prototype for a survival open-world roguelike with turn-based, telegraphed
grid combat. You wake up in a random wilderness of 60 cm voxels (128x128, about
77 m across) with hills, lakes, trees, concrete buildings and 24 monsters
roaming it, and you can only see about 10 m around you. Kill them all.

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

- The world is made of 60 cm cubes (voxels). You and the monsters are 3 voxels
  tall (1.8 m). You see 8 voxels in every direction (a 17x17 square), and so do
  the monsters. A monster that can't see you wanders at random.
- A monster that sees you closes in and **telegraphs** its attack: red squares
  with a line from the attacker and the damage they will take.
- Arrow keys or WASD: step one voxel (or shove a monster in that direction),
  and end the turn. Good for exploring.
- In a fight you can instead **move** up to 5 voxels (click a lit square), then
  **shove** (click an adjacent monster: 1 damage and a push one voxel away),
  then press **Space** to end the turn.
- You can step up or down **one voxel** anywhere: a kerb, a stair step, a gentle
  slope. Two voxels or more is a ledge you can't walk. Stairs are just concrete
  steps one voxel apart.
- Pushing into a wall or another creature deals 1 extra damage to both.
  Pushing into water drowns the target. Pushed off a ledge, a creature falls:
  up to 1.2 m is harmless, a full storey (3 m) costs 2 HP. Monsters happily hit
  each other.
- Sight goes eye to eye: a waist-high wall or boulder (2 voxels) doesn't hide
  you, but it stops spit, which flies at chest height. Windows let you look
  through a wall but not walk through it.
- **The view** is top-down, in 3D. From above you see the top of everything,
  even trees and roofs taller than you. When you are under a roof (or a tree),
  everything from that roof up is cut away, so you see the room you are in; the
  sliced walls show dark, like a floor plan. The camera is a narrow lens high
  above you, so higher things look slightly bigger and lean outward as you
  move: that gives a feel for height. Lower ground is drawn darker.
- Buildings have one to three storeys, two rooms per floor, doors, windows and
  a run of stairs up to each floor.
- After 5 turns in a row with nobody hunting you, you heal 1 HP.
- Kill every monster to win. **R** starts a new random world.

## Project layout

```
project.godot        Godot project settings (window size, renderer)
scenes/main.tscn     The only scene: one Node running scripts/game.gd (it builds the 3D view in code)
scripts/game.gd      Turn loop, input, 3D view (coloured cubes, no art yet), sidebar
scripts/board.gd     The world: voxels, units, sight, movement, damage, pushes, falls
scripts/world_gen.gd Random world: hills, lakes, trees, buildings with stairs, monsters
scripts/unit.gd      One creature; all stats are in the STATS table at the top
scripts/enemy_ai.gd  Monsters: wander when unaware, close in and telegraph when they see you
tests/smoke_test.gd  Headless checks of the rules plus a full simulated game
```

Things that are easy to tweak:

- World size, monster count, hills, lakes, trees and buildings (size, floors,
  windows): constants at the top of `scripts/world_gen.gd`.
- Voxel rules: body height, step height, storey height, height range, fall
  damage, sight radius: constants at the top of `scripts/board.gd`.
- The camera: `CAMERA_HEIGHT` in `scripts/game.gd` (lower = stronger
  perspective and parallax), and the colours of each kind of voxel.
- Stats, including how many voxels each creature moves: `STATS` in `scripts/unit.gd`.
- Healing pace: `REST_TURNS` in `scripts/game.gd`.
- `Board.from_layers()` builds a hand-drawn map from text, one picture per
  height; `Board.from_layout()` a flat one. The tests use them.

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
- Doors that open and close, ladders (climb 2+ voxels), stairs to the roof.
- Smooth camera and unit movement instead of snapping.
- More enemy and attack types (area attacks, burrowers, ranged lobs).
- Procedurally generated combat maps.
