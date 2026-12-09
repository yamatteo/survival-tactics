# Survival Tactics (working title)

A prototype for a survival open-world roguelike with turn-based, telegraphed
grid combat. This first slice is only the combat: one small map, one survivor,
a few enemies that show their attacks before they strike.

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

- Each turn the enemies move first and **telegraph** their attacks: red tiles
  with a line from the attacker and the damage they will take.
- You may **move** once (click a lit tile), then **shove** once (click an
  adjacent enemy): 1 damage and a push one tile away.
- Pushing into a rock or another creature deals 1 extra damage to both.
  Pushing into water drowns the target.
- Attacks follow the enemy: push a Spitter and its shot changes direction or
  target. Enemies happily hit each other.
- Press **Space** to end your turn, then the enemies strike. Survive 6 turns.
  Reinforcements arrive on turns 2 and 4. **R** restarts.

## Project layout

```
project.godot        Godot project settings (window size, renderer)
scenes/main.tscn     The only scene: one Node2D running scripts/game.gd
scripts/game.gd      Turn loop, input, and all drawing (plain shapes, no art yet)
scripts/board.gd     The map: terrain, units, movement, damage and push rules
scripts/unit.gd      One creature; all stats are in the STATS table at the top
scripts/enemy_ai.gd  How enemies pick where to stand and where to attack
tests/smoke_test.gd  Headless checks of the rules plus a full simulated game
```

Things that are easy to tweak:

- The map: `LAYOUT` in `scripts/game.gd` (`.` ground, `#` rock, `~` water,
  `@` survivor, `B` brute, `S` spitter).
- Stats: `STATS` in `scripts/unit.gd`.
- Length and difficulty: `TURNS_TO_SURVIVE` and `REINFORCEMENT_TURNS` in
  `scripts/game.gd`.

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
- An overworld map where moving into an enemy group starts a tactical fight.
- More enemy and attack types (area attacks, burrowers, ranged lobs).
- Procedurally generated combat maps.
