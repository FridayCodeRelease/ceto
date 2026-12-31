# Authoring the island in Blender (the level-editor loop)

This is what "making the world" looks like in ceto. **Blender is the level editor.** You
drag prefabs from a palette onto the island floor, place them, then export a manifest the
engine loads. No engine editor, no scene-graph library.

## The three files

| File | Role |
|---|---|
| `assets/palette/ceto_palette.blend` | **Palette / asset library.** One asset-marked object per prop prefab, each tagged with `prefab = "<prefab.name>"`. Registered in Blender as the Asset Library `ceto`. |
| `assets/world/overworld/overworld.blend` | **The level.** The island mesh (the floor, `prefab = "world.island"`) plus a `Placed` collection you drag props into. |
| `assets/world/overworld/overworld.world.json` | **The export.** A list of `{id, prefab, position, rotation, scale}` instances — the world manifest the engine spawns. |

The flow is one-way and mechanical:

```
palette (assets/prop/<name>/)  --drag-->  overworld.blend  --Export World-->  overworld.world.json  -->  engine
```

## One-time setup (already done)

- Prop prefabs live in `assets/prop/<name>/` (`.glb` + `.prefab.json`, classname `prop.static`).
- `tools/blender/build_palette.py` builds `ceto_palette.blend` from those prefabs and marks
  each object as a Blender **Asset**.
- The palette folder is registered as an Asset Library: *Preferences → File Paths → Asset
  Libraries → `ceto` = `assets/palette`*.
- `tools/blender/build_world.py` builds `overworld.blend` with the island floor.
- The **Ceto Level Tools** addon (`tools/blender/ceto_level_tools.py`, installed to
  `~/.config/blender/<ver>/scripts/addons/`) adds a **Ceto** tab in the 3D view sidebar (N)
  with **Drop Selected to Ground** and **Export World**.

## Daily loop

1. Open `assets/world/overworld/overworld.blend` in Blender.
2. Change an area to the **Asset Browser** (top-left editor-type dropdown) and pick the
   **ceto** library. You'll see the palette (trees, rocks, …).
3. **Drag** a prop from the palette onto the island. It arrives as a real object carrying
   its `prefab` tag.
4. Place it: `G` to move, `R` then `Z` to yaw, `S` to scale. To sit it on the terrain,
   select it and use **Ceto → Drop Selected to Ground** (raycasts each selected object onto
   the island surface).
5. `Ctrl+S` to save the `.blend`.
6. **Ceto → Export World** (or `make world-export`). Writes `overworld.world.json`.
7. `make run` (or `make shot`) to see it in the engine.

Placing/rotating/scaling in Blender is the only thing you do by hand — the export is
mechanical.

## Markers (spawn points, etc.)

The palette also holds **marker** prefabs — objects that are visible in Blender but
invisible in the game:

- **`spawn.player`** (a magenta capsule the size of the knight). Drag it onto the island
  where the player should start; rotate it about **Z** to set which way the knight faces.
  The engine's `spawn.player` object draws nothing and `main` reads the marker's transform
  to spawn the player (position + yaw). No coordinates are hard-coded in game code.

Markers export exactly like props (they carry a `prefab` tag and land in the world
manifest). The only difference is the object's `draw` proc is `nil`. To add a new marker,
generate its capsule/mesh in `tools/blender/build_markers.py`, then `make palette`.

## Adding a new prop from `assets/download/`

The downloads are a raw warehouse (zips of asset packs). To promote one model to a prefab:

```bash
# 1. pick a source .glb and import it as a prefab (normalizes origin/scale, optional decimate)
blender -b --python tools/blender/import_prop.py -- \
    /path/to/source.glb prop.rock_big 1.5 1.0
#                                                            ^name      ^height ^decimate(1.0=none)

# 2. rebuild the palette so the new prop appears in the Asset Browser
make palette
```

`import_prop.py` joins meshes, bakes transforms, scales to the target height, puts the
origin at the base, downscales textures over 1024px, and writes the precedence
`.glb` + `.prefab.json` (classname `prop.static`). Re-open/refresh the Asset Browser to see
it.

## Player animation (root motion)

The Mixamo locomotion clips carry **root motion** — the Hips bone translates forward each
cycle (run ~2.7 m / 0.7 s, walk ~1.5 m / 1.1 s). raylib only poses bones; it does not consume
root motion, so if left in the clip the mesh drifts forward inside the object and snaps back
when the loop wraps. So we **bake the root motion out** (make the clips in-place):

- `tools/blender/bake_inplace.py -- <in.glb> <out.glb>` detrends the Hips location curves and
  prints each clip's natural ground speed. (Also built into `build_player_glb.py`.)
- `CLIP_INFO` in `game/player/anim.odin` stores each clip's length and the ground it covers per
  cycle. Phase advances by distance travelled, so the feet match any movement speed.
- Looping uses period `keyframeCount - 1` (raylib clamps `nextFrame` to the last keyframe;
  looping on the count holds the last pose for a frame and causes a hitch).

If you re-export the player clips, keep them in-place and update `CLIP_INFO` with
the printed values, then run `make animtest`. To add a single clip use `add_clip.py`; rebuilding
the model or the `free_*` clips drops added clips, so run it again afterwards for `run_stop`.

## Conventions reminders

- **Coordinates:** Blender is Z-up; the exporter converts to engine/glTF space (Y-up):
  `engine_pos = C·blender_pos`, `engine_rot = C·blender_rot·C⁻¹` with `C = rot_x(-90°)`.
  You never think about this — just place things in Blender.
- **Pivots:** prefabs have their origin at the base, so dropping an object sets its origin
  at ground height directly.
- **Floor:** the island object must keep `prefab = "world.island"` so the exporter emits it
  and the engine gets its heightmap grounding.
- **Static scenery = classname `prop.static`.** Anything with unique behaviour (a door, a
  chest) gets its own classname + object module and its own prefab — that is the next layer
  on top of this one.
- **Tuning the island shape** is still the procedural generator
  (`tools/blender/build_island.py`, `make island`); the world scene just imports the result
  as its floor.
