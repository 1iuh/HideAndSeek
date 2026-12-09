# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

A Godot 4 (GDScript-only, no .NET) demo of custom per-pixel 2D lighting on an ASCII roguelike grid: torches and crystals, a lantern, and enemy mages (`M`, one per `E` in the map) that alternate fireball and lightning attacks. `project.godot` targets feature set 4.7; README says 4.3+ works. Comments, HUD text and in-game messages are in Chinese — keep that convention.

## Running

No build step, tests or linter. The editor path (from `.vscode/settings.json`) is `/Applications/Godot.app`.

- Run the game: `/Applications/Godot.app/Contents/MacOS/Godot --path .` (or F5 in the editor)
- Parse/load check without a window: `/Applications/Godot.app/Contents/MacOS/Godot --headless --path . --quit`

Controls: arrows/WASD move, Space/`.` wait a turn, F drop a smoke bomb (`SMOKE_BOMBS` per run, costs a turn), bump `M` to attack, L lantern, O player FOV on/off, M smooth movement, K soft shadows, V mage-vision debug overlay (red boxes: standing here gets you spotted; faint boxes: in the mage's line of sight but dark enough to hide).

## Architecture

The whole scene is built in code. `main.tscn` is just a root `Node2D` with `main.gd`; there are no other scenes or resources.

- `main.gd`: everything. It parses the `MAP` string array (`#` wall, `.` floor, `@` spawn, `T` torch, `B` crystal, `E` mage, `~` river, `=` bridge, `^` lava), creates nodes in `_ready()`, and runs the turn logic, enemy AI, and fireball/lightning FX. `set_wall(p, on)` changes terrain at runtime.
- `map_view.gd`: paints floor/wall/bridge cells and the river/lava bed colors (background rect + glyph) for one `region` of the map. `main.gd` creates one `MapView` per `MAP_CHUNK` block so terrain changes only redraw one chunk; all chunks share the `map_rows` array.
- `water_view.gd`: animated `~` ripples for river cells, drawn on the fx layer. Its shader samples `LightSystem.light_buffer` at `SCREEN_UV`, tints that light blue and multiplies it by `GAIN`, so water only glows where something lights it. The river bed color is drawn by `map_view.gd`. Water blocks movement (`water` dict) but not light or LOS.
- `lava_view.gd`: the opposite of water. Lava is self-lit: heat glow, `~` and bubbles are drawn on the fx layer with additive blend. `_build_lava` places pulsing warm lights (`LAVA_*` constants). Lava blocks movement (`lava` dict) but not light or LOS. River and lava lights are placed by the shared `_liquid_light_spots`.
- `smoke.gd` / `smoke.gdshader`: turn-based smoke. `density` (one float per cell) gets emitters (`emit(c)`, `EMIT` for `EMIT_TURNS` turns), `DIFFUSE_STEPS` mass-conserving 4-neighbour diffusion steps that skip walls, and `DECAY` per `step_turn()`. Each step pushes the density to `LightSystem.set_smoke`. The visual uses a separately eased copy (`_shown`) drawn on the fx layer with domain-warped fbm, lit by sampling `light_buffer` in a ring (the buffer inside smoke is already attenuated by the smoke).
- `fov.gd` (+ `view.gdshader`, `fov_memory.gdshader`, `fov_post.gdshader`): player field of view and map memory. See "Player FOV" below.
- `glyph.gd`: a single character entity (`@`, `M`, `*`), with an optional opaque bg to cover the floor `.` beneath it.

All draw helpers use `ThemeDB.fallback_font`; cell size is `CELL` (28px).

### Lighting model
Godot's built-in 2D lighting is **not used** (no `PointLight2D`, `LightOccluder2D` or `CanvasModulate`). It caps each CanvasItem at 16 lights, which is why it was replaced. Don't reintroduce it. `light_system.gd` does it all:
- **Light buffer**: a half-res `SubViewport` with `use_hdr_2d` (values > 1 allowed). Each light is a `GridLight` (`grid_light.gd`, a `Sprite2D` with the 512px radial `light_tex`) drawn additively with `light.gdshader`. The SubViewport's root mirrors `world.position` (including shake) × `BUFFER_SCALE`.
- **Shadows**: a wall mask `Image` (`MASK_RES`=8 px per cell, R8) built from `_is_wall`, with floor-facing sides inset by `OCCLUDER_INSET` so wall faces still get lit. `light.gdshader` ray-marches from each pixel toward the light through the mask. Outside the map counts as wall. `soft` (K key) switches linear vs stepped mask sampling.
- **Smoke**: `light.gdshader` also accumulates the bilinear `smoke_mask` (R8, 1 px per cell) at every march sample and multiplies by `exp(-smoke_k * sum * step / cell_px)`. `SMOKE_K` is in `light_system.gd`.
- **Composite**: a full-screen `ColorRect` on CanvasLayer 1 (`light_composite.gdshader`): `screen × (ambient + light_buffer)`. `lights.ambient` is the ambient color; lightning flashes it.
- **Player FOV** (`fov.gd`): "hide things, not light". A second half-res SubViewport (`view_buffer`, same size and world offset as the light buffer) holds one map-sized rect drawn with `view.gdshader`. It runs the same march as `light.gdshader` toward the player's eye (`viewer` = player node), with no falloff but a range limit (`Fov.RADIUS` cells, faded ±0.75 cell; 0.5 exactly at the radius). G is the range × transmittance through walls and smoke; `>= 0.5` matches `ray_clear`. (R is wall-only and currently unused.) `fov_post.gdshader` is a full-screen pass on CanvasLayer 3, after fx and before the HUD, that reads the finished screen:
  - inside the view (3×3-tap blurred G, about `edge_px` wide): unchanged
  - outside but explored: the live image dimmed (`dim`), with dark parts desaturated and cool-tinted, so lights stay visible out of view
  - never seen: black
  Memory is a map-sized SubViewport with `CLEAR_MODE_NEVER`: `fov_memory.gdshader` marks a cell when any of 3×3 sample points is in view (and lit to `MEMORY_LIT`, currently 0). `forget()` clears it. What FOV hides is *things*: mage glyphs (`_update_mage_visibility`). Any change to the march goes in three places: `light.gdshader`, `view.gdshader` and `ray_transmittance()`.
- **Screen-space shaders**: the project uses `canvas_items` stretch, so on Retina or a resized window the framebuffer is bigger than the 1280×720 canvas. Never derive canvas positions or pixel offsets from `SCREEN_PIXEL_SIZE`/`FRAGCOORD`; use `SCREEN_UV * canvas_size` with a `canvas_size` uniform (as `fov_post.gdshader` and `smoke.gdshader` do).
- **Layers**: `world` (layer 0, lit) → composite (1) → `fx_root` (2: lightning, lava glow, water ripples, smoke; not darkened) → FOV post (3) → HUD (4). `fx_root.position` follows `world.position` every frame.
- **Lights API**: `_make_light(color, radius_cells, energy)` → `GridLight` with `color`, `energy`, `radius` (px), `enabled`, `shadows`, `is_source`. Positions are world-space px. Lights live in the SubViewport, not in `world`, so never `add_child` them to world nodes. To attach a light to a moving node set `follow`/`follow_offset`; the light frees itself when its `follow` node is freed. Free a light with `queue_free()`. `LightSystem._process` runs after `main._process` (child after parent) and pushes per-light uniforms.
- **Terrain changes**: `set_wall(p, on)` updates `walls`, `map_rows`, the affected `MapView` chunk, and `lights.update_cell(p)`, which repaints the 3×3 mask neighborhood.
- **Gameplay uses the same math as rendering.** `LightSystem.ray_clear(target, source)` replicates `light.gdshader`'s hard-shadow march exactly: same `STEP_PX`, samples `target + d*i/n` for i in 0..n-1, nearest mask lookup with `EDGE_BIAS`, threshold 0.5, outside the map counts as wall. It reads a CPU copy of the mask (`_mask_bytes`). `light_at(p)` sums lights using the same `Gradient` as `light_tex` plus `ray_clear`. Smoke goes through `ray_transmittance` (same samples, bilinear `_smoke_at`); `ray_clear` is `ray_transmittance >= SIGHT_MIN` (0.5). **Any change to the shader's shadow or smoke test must be mirrored in `ray_transmittance()`.** With smoke, a GPU comparison gave a mean transmittance error of 0.002 and 0.04% threshold flips, all near T = 0.5. A GPU readback comparison over ~185k pixels found 1 mismatch.
- `_los(from, to)` (mage sight) is `ray_clear(center(to), center(from))`, i.e. "would a light at `from` reach `to`'s center". Because walls are inset (`OCCLUDER_INSET`), a lone pillar blocks only its middle ~0.3 cell. Soft shadows (K) only blur a few px around the hard boundary that the logic uses.
- **River reflection**: `_update_river` calls `light_at(pos, sources_only=true, with_ambient=false)` at each river reflection light and sets its energy and color. Reflection lights have `is_source = false` to avoid feedback. Tunables: `RIVER_*` constants.
- `flickers` holds per-light noise/sine animation state updated in `_process`.
- Measured on an M2: 180+ moving shadowed lights still run at 180+ fps. GDScript cost grows with light count (mostly `_update_river`, which runs `light_at` per river spot every frame): ~0.7 ms at 32 lights, ~2 ms at 180.

### Turn flow
- Logic is grid-based (`player_cell`, each `Mage.cell`); visuals tween separately. `act(dir)` and `throw_smoke()` are the player-turn entry points; both end with `_end_turn()` (`smoke.step_turn()`, then `_enemy_turn()`).
- Input gating: while `moving` (step tween), one input is queued (`queued`/`has_queued`) and replayed in `_on_move_done`. While `busy` (spells playing), input is dropped. Spells cast in one enemy turn go into `cast_queue` and play **one after another**: `_next_cast` pops one and sets `busy`; when its FX ends (`_explode`, end of `_update_bolt`) it calls `_cast_done`, which waits `CAST_GAP` and plays the next or clears `busy`. A queued mage's `charge_light` stays on until its cast starts. Bolt state (`bolt_t`, `bolt_lights`, …) is global, so bolts must never overlap; any new long FX must also end with `_cast_done()` (or clear `busy`).
- **Stealth**: `_mage_sees(m)` requires `_in_mage_sight(m, c)` (within `ENEMY_RANGE` and `_los`) and `_cell_lum(player_cell) >= STEALTH_LIT`; being adjacent (incl. diagonal, `_near`) always counts as seen. `_mage_sees_player()` is "any mage sees you"; the V overlay merges all living mages. The reverse uses the same rule: `_update_mage_visibility` shows a mage glyph only if it is adjacent, or within `Fov.RADIUS`, in the player's `_los` and `_lum_from_player(cell) >= STEALTH_LIT` (lantern counted from `player_cell`, 0.04 hysteresis). It is visual only; no logic depends on it. `_cell_lum` is `light_at` at the cell center with the lantern excluded and then added at full strength when enabled, because the lantern node lags the logical cell during the move tween. Spell lights (charge, fireball, bolt, explosion) count, so they can reveal the player. The HUD (`_update_light_label`) and the V overlay (`_compute_vision`, recomputed when `vision_dirty`) use the same functions.
- `player_marker`: a faint additive `@` outline on the fx layer, so the player can find themselves in the dark. Its alpha fades with `_cell_lum` and reaches 0 at `MARKER_FADE_LUM`. It is a visual aid only: not a light, and not part of the stealth logic.
- Enemies: `mages: Array[Mage]` (inner class `Mage` in `main.gd`: glyph, spawn, cell, hp, alive, charging, cd, respawn, charge_light, next). `_enemy_turn` runs `_mage_turn(m)` for each; it returns `[priority, message]` and only the highest-priority message is shown. A mage that sees the player (`_mage_sees`) and is off cooldown charges for one turn (`charge_light` red = fire, blue = bolt), then queues its cast next turn if still in sight. `m.next` alternates attacks. Bumping (`_mage_at`, `_hit_mage`) interrupts the charge; 3 hits kill it, and it respawns after `m.respawn` turns.
- Lightning is driven frame-by-frame in `_update_bolt` (`bolt_t >= 0` means active), with a hand-tuned strobe curve in `_bolt_envelope`; arcs are regenerated every ~50ms.
- `GOD_MODE` (top of `main.gd`) disables damage.
