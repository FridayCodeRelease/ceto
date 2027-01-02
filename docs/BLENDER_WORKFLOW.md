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

## Plymouth Island (KitBash3D treasure-island kit)

Plymouth is the big ocean map: 32 km² (5657 m square) of open sea with one long island
(~4.8 km, ~5.9 km² of land) whose outline is **New Jersey rotated 90° counter-clockwise**
— northern tip west, Atlantic beach along the top (`-Z`), Cape May east, Delaware-bay shore
along the bottom. Water, weather and swimming come from the cove's ocean system (the terrain
prefab carries `ocean/sea/wind_deg`), the player spawn markers sit on the waterline.

- **Terrain + initial dressing:** `python3 tools/build_plymouth.py` (or `make plymouth`).
  Produces `assets/world/plymouth/{plymouth.glb,plymouth.height,plymouth.prefab.json,map.png}`
  and `plymouth.world.json`: the spawn beach camp, 7 villages (~45 buildings), hill towers,
  the beached galleon, ~120 palms, rock-kit cliffs/outcrops, boats, cannons and village props.
- **Authoring .blend:** `tools/blender/build_plymouth_blend.py` turns that manifest into
  `assets/world/plymouth/plymouth.blend` (`Terrain` + `Placed` collections, one shared mesh
  per prefab). Edit it in Blender, drag more prefabs from the palette, then export with
  `export_world.py` — the manifest round-trips exactly (`position`/`rotation`/`scale`).
  `make run-plymouth` plays it (`CETO_LEVEL=plymouth`).
- **The prefab library (`make kb3d`):** `tools/extract_kb3d.py` downsamples the kit's 2K
  basecolours (incl. palm/thatch/burlap opacity cutouts, which the lit shader discards at
  `alpha < 0.4`) to 512 px PNGs, then `tools/blender/extract_kb3d_prefabs.py` joins each
  kit piece into one mesh per prefab, bottom-centre pivot, `prop.static` (so bullets and
  vehicles collide with everything) under `assets/prop/`:
  - `ti_*` — the 68 single kit assets (palms, crates, barrels, cannon, chest, fence, ladder,
    lantern, boat, sign, torch, table, shack, wall, ...)
  - `bldg_*` — 19 buildings/towers cut out of the showcase dioramas (`bldg_house_*`,
    `bldg_cabin_*`, `bldg_tower_*`, `bldg_belltower`, `bldg_warehouse`) and `ship_hull`
    (the 65 m galleon hull)
  - `rock_kit` — the user's `rock.blend` kit-bash block (scale/rotate freely; place with the
    bottom slightly buried: the builder does `y -= 0.35 * scale` for each instance)
  `make palette` then rebuilds `assets/palette/ceto_palette.blend` (173 asset-marked objects,
  prefab custom property set): register that file once under Preferences → File Paths →
  Asset Libraries and every ceto prefab is available in Blender's Asset Browser.
- **Collision model:** the terrain heightmap is the walk surface (ground, wading, swimming);
  every prefab is `solid`, so weapon rays (`core.hit_segment`) and the vehicle hull sweep
  collide with it. Player-vs-prop collision is still the general engine gap (props don't
  block footsteps on any level yet).
- **Rebuilding the kit:** the raw downloads live in `assets/download/` (gitignored):
  `kb3d_ti/kb3d_treasureisland-native.blend` (from `kb3d_treasureisland.blender.native.zip`),
  the 2K PNG zip, and `rock/`. Blender kit pieces are joined by `extract_kb3d_prefabs.py`;
  list new buildings in its `BUILDINGS` dict.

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
