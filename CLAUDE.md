# Notes for AI coding assistants

This is a Godot 4.7 project written in GDScript, mostly built by "vibe coding".
Keep it easy for a human to read and tweak.

- Prefer simple, explicit GDScript with static types (`var x: int`, `-> void`).
- Game rules live in plain `RefCounted` classes (`Board`, `Unit`, `EnemyAI`);
  only `scripts/game.gd` touches nodes, input and drawing. Keep that split.
- Positions are `Vector3i(x, y, level)`. The world is a stack of levels of
  cells (`Board.Cell`: AIR, FLOOR, WALL, WATER, RAMP); units stand in FLOOR
  or RAMP cells. New terrain (stairs, building floors) should fit that model.
- Put tunable numbers in constants or the `Unit.STATS` table, not inline.
- Use original names and content. The game takes mechanical inspiration from
  survival roguelikes and telegraphed grid tactics games, never their names,
  characters, art or text.
- After a change, run the smoke test (see README) and add a check for any new rule.
- Do not commit the `.godot/` folder.
