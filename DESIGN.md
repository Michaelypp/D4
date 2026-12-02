# Design

## Target

The player steers a robot chef and its conveyor belt through three sushi restaurants with different footprints and obstacles. Each ingredient collected adds a point and a belt segment, making the restaurant harder to navigate. The robot carries cucumber, salmon, rice, and nori to customers waiting beside walls.

## Menu choices

Two items from two different groups (see the D4 guide's "The menu" tab).

| Item | Group | Done when (in your words) |
| --- | --- | --- |
| Customer orders and sushi delivery | Systems/Propose your own | Tests show that entering a customer’s wall-adjacent floor cell with too few ingredients leaves the order open, an exact match consumes the cargo, awards bonus points and removes one belt segment per ingredient, a wrong recipe with the right count empties the cargo and adds empty belt segments, and a tick-based timeout adds empty segments and replaces the customer. |
| Text-file levels | Language | Three kitchen layouts load from text files with a shared legend for floors, walls, tables, counters and the robot start, and tests verify that every layout has room for the starting belt. |

### Customer orders and sushi delivery

Start a run and read the order in the HUD. Collect the listed ingredients until the active customer turns gold and says **READY**, then drive into that customer's cell. An exact match clears the cargo, awards five bonus points, and removes one belt segment per ingredient. Too few ingredients leaves the order open. With enough items but the wrong recipe, the cargo is cleared, the existing belt stays, and one empty segment is added on the next move without a pickup. If the timer expires, the next customer takes over and the robot keeps its cargo but gains an empty segment.

[The session tests](tests/session_test.gd) cover incomplete orders, exact deliveries, wrong recipes, and expired orders.

### Text-file levels

Before starting or after a crash, use **Next restaurant** or press **Tab** to cycle through Sushi Bar (20 × 20), Counter Loop (24 × 18), and Dining Room (17 × 23). Each has a different obstacle layout. [The board test](tests/board_test.gd) loads every map and checks that all four starting belt cells and the first forward move are clear.

The game discovers `.txt` layouts in `levels/` in filename order. Use `.` for floor, `#` for walls, `T` for tables, `C` for counters, and one `S` for the robot’s starting head. Keep rows the same width, surround the map with walls, and leave three open cells to the left of `S` and one open cell to the right.

## Words we use

| Word | Meaning | In code |
| --- | --- | --- |
| Cell | One square on the restaurant grid. | `Vector2i` |
| Session | One run, including the board, robot, score, cargo, and customers. | `core/session.gd` |
| Tick | One step of the game rules. The robot moves one cell, and an active order's timer advances. | `Session.tick()` |
| Cargo | The ingredients the robot is carrying, counted by type. | `Session.cargo` |
| Active customer | The customer who can receive a delivery. The waiting customer takes over when the current order ends. | `Session.customer_cell`, `Session.waiting_customer_cell` |
| Empty belt segment | A segment that takes up space without adding an ingredient to the cargo. | `Dragon.body`, `Session.cargo` |
| Tile kind | The type of surface or obstacle in a cell, such as floor or wall. | `Board.TILES`, `tools/build_art.py` |

## Where things live

`core/session.gd` handles pickups, collisions, scoring, deliveries, and customer timers. `core/board.gd` loads the restaurant maps and defines which tiles block movement. `app/main.gd` handles input, advances the session, and updates the HUD and 3D models. Picking up an ingredient makes `Session` emit `ingredient_picked` with the ingredient type. The app listens for the signal and plays the matching voice clip. The session rules can be tested headlessly.

## Adding a tile kind

Add the tile name and its collision behavior to `Board.TILES` in `core/board.gd`. Add a character for it to `Board.LEGEND` and register a builder with the same tile name in `tools/build_art.py`. Run `deno task art`, place the character in a map under `levels/`, and run `deno task ci`.

## Patterns, and what they bought us

- **Observer.** The pickup signal lets the audio code respond to a pickup while keeping playback out of the rules.
- **Flyweight.** `app/stage.gd` shares one mesh per tile kind and draws it at different grid positions with `MultiMesh`.
- **Data-driven design.** All maps share one parser and tile legend. We can rearrange obstacles or add a restaurant by editing a text file while using the same movement and collision rules.

## One idea we carried over

- **The problem.** When the layout is written into the gameplay code, moving a table or changing the starting position requires a code edit.
- **The practice.** We keep layout data separate so either teammate can edit a map while using the same movement and collision rules.
- **The mechanism.** In Godot, `Board.load_level()` reads a text grid and turns each character into a tile or starting position. The grid is easy to read in a text editor, and our GDScript loader checks the row widths, border walls, and clear starting space before the map can be played.

## Sources we relied on

| Claim | Source (link) | How we checked it |
| --- | --- | --- |
| A signal can notify the app that a pickup happened. | [Godot 4.7 — Using signals](https://docs.godotengine.org/en/4.7/getting_started/step_by_step/signals.html) | We tested all four pickups in the exported game pack and verified that each started the matching voice clip. |
| The robot's cyan display retains its emissive properties in the glTF export. | [Blender 5.2 — glTF emissive materials](https://docs.blender.org/manual/en/5.2/addons/scene_gltf2.html#emissive) | We inspected `art/dragon_kit.glb` and found both `emissiveFactor` and `KHR_materials_emissive_strength` on the `Cyan Display` material. |

## Music credits

Background music is from the *DAVE THE DIVER* soundtrack.

| Restaurant | Track |
| --- | --- |
| Sushi Bar | “Serve, Sushi, Serve!” |
| Counter Loop | “Restaurant Prep” |
| Dining Room | “Welcome to My Bistro” |
