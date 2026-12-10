# Notes for AI coding assistants

This is a Godot 4.7 project written in GDScript, mostly built by "vibe coding".
Keep it easy for a human to read and tweak.

- Prefer simple, explicit GDScript with static types (`var x: int`, `-> void`).
- Game rules live in plain `RefCounted` classes (`Board`, `Unit`, `EnemyAI`);
  only `scripts/game.gd` touches nodes, input and drawing. Keep that split.
- Positions are `Vector3i(x, y, z)`. The world is a grid of 60 cm voxels
  (`Board.Cell`: AIR, WATER, then solid EARTH, ROCK, CONCRETE, WOOD, LEAVES).
  A unit's position is the voxel its feet are in; it fills `BODY_HEIGHT` (3)
  voxels and needs solid footing. Walking steps up or down 1 voxel, so stairs
  are just solid steps. New terrain (ladders, doors) should fit that model.
- `game.gd` draws in 3D: board (x, y, z) maps to Godot (x, z, y), Y up.
- Put tunable numbers in constants or the `Unit.STATS` table, not inline.
- Use original names and content. The game takes mechanical inspiration from
  survival roguelikes and telegraphed grid tactics games, never their names,
  characters, art or text.
- After a change, run the smoke test (see README) and add a check for any new rule.
- Do not commit the `.godot/` folder.
