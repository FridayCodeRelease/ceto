# AGENTS.md — ceto contributor & agent guide

Read this first. It is the contract for anyone — human or AI agent — working in this repo.
The deeper rationale lives in [`docs/`](docs/); this file is the working summary and the
strict rules.

**ceto** is a small third-person island game in **Odin + raylib**, built deliberately like
a game from **~2007**:

- **Blender is the level/asset editor.** Assets are authored there and exported by scripts
  into a small engine-native format (`.glb` + a JSON sidecar + optional side data).
- **The engine is assembled mechanically from those exports.** No off-the-shelf engine
  editor, no scene-graph library, no reflection editor.
- Behaviour lives in **code modules** registered by **classname**; meshes are only visuals.

If you are about to do something that a Unity/Unreal/Godot workflow would do
(drag-and-drop components in an inspector, ECS-of-the-month, runtime procedural world as
the main path), stop — that is not how this project works.

---

## 1. Golden rules (never break)

1. **Convention wins.** When in doubt, follow the naming and folder rules here and in
   `docs/CONVENTIONS.md` exactly.
2. **A mesh never makes anything interactive.** Behaviour = an object module bound to a
   `classname`. Visual = a mesh. The bridge = the prefab sidecar (`<name>.prefab.json`).
3. **One prefab = one folder = one naming stem.** `world.island` → `assets/world/island/`.
4. **The asset tree and code tree mirror each other.** You must be able to answer "where is
   the asset for this code?" by reading the path.
5. **Local space only for leaves.** Children store transforms relative to a socket/parent;
   they never store a global coordinate. Compose to world on demand.
6. **Reusable objects with parts are prefabs *with sockets and children*** — never one
   skinned/boned mesh. Bones are for deformation, not for interaction.
7. **Pivots/scale are fixed on export.** +Y up in engine space, origin at the base, 1 unit
   = 1 m. No per-asset scale/pivot hacks in game code.
8. **One owner per resource**, deterministic cleanup (`defer`), no globals for game state.
9. **Layering is one-way:** `main → game/world → core → engine → config`. No upward
   imports, no cycles, no raylib input calls outside `engine/input.odin`.
10. **Copy-paste is allowed only at the declarative layer.** A concrete object module may
    mirror another, but shared logic lives in a base component — never duplicate behaviour
    logic.
11. **Don't add dependencies or new tooling casually.** Everything runs on Odin + raylib +
    Blender + Python stdlib. If you add tooling, document it here and in `docs/`.

---

## 2. Repo map

```
assets/                              authored content (mirrors src/) — see §3/§4
  characters/player/player.glb       the player model (kept from the PoC)
  world/island/                      world.island prefab: island.glb + .prefab.json + .height + map.png
  world/overworld/                   the level: overworld.blend (authoring) + .world.json (export)
  prop/<name>/                       scene props: <name>.glb + <name>.prefab.json (classname prop.static)
  item/flag/                         item.flag pickup prefab (classname item.pickup; placeholder flag)
  spawn/player/                      spawn.player marker prefab (capsule; invisible in-game)
  world/testbed/                     the testbed level: testbed.glb + .prefab.json + .height + .world.json + map.png
  palette/ceto_palette.blend         Asset Browser palette (asset library "ceto")
  shaders/lit.*, shadow.*            lit shader (sun+ambient+fog+shadow lookup) + shadow depth pass
  download/                          RAW downloaded source packs — warehouse, never loaded by the engine
tools/blender/                       Blender scripts (headless + addon)
  build_island.py                    procedural island -> glb + sidecar + heightmap
  build_player_glb.py                Mixamo paladin -> player.glb (strips root motion)
  bake_inplace.py                    strip root motion from a rig's clips; prints natural speeds
  import_prop.py                     source .glb -> normalized prop prefab   (adding props)
  build_markers.py                   editor marker prefabs (spawn.player capsule)
  build_palette.py                   placeable prefabs -> ceto_palette.blend
  build_world.py                     overworld.blend with the island floor
  export_world.py                    overworld.blend -> overworld.world.json
  build_flag.py                      placeholder flag pickup prefab (item.flag)
  add_clip.py                        append one Mixamo FBX clip to player.glb in place
  build_ak47.py                      umodel AK-47 export -> item.ak47 prefab (sockets/sight/fingers)
  build_suppressor.py                umodel suppressor glTF -> item.suppressor (attachment)
  ../add_weapon_fx.py                add socket.muzzle + fx.muzzle_flash/fx.sound children to firearms
  add_psa_clip.py                    retarget a UE .psa (PSK ref skeleton) -> clip in player.glb
  ../extract_weapon_audio.py         WeaponsBank.bnk + Weapon_ReloadBank.bnk -> assets/audio/weapon/<stem>/
  ../add_reload_sfx.py               attach reload sound triggers (mag out/in, bolt) to weapons
  ../extract_weapon_anims.py         PUBG reload/recoil sequences -> player.glb clips + prefab params
  ../build_muzzle_flash.py           procedural muzzle-flash sprite -> assets/fx/
  ../build_decal.py                  procedural bullet-hole decal sprite -> assets/fx/decal/
  ../build_impact_sound.py           synthesised terrain impact takes -> assets/audio/impact/
  build_vehicle.py                   UE vehicle mesh -> prefab glb (multi-material + textures)
  ../extract_vehicles.py             Boat_PG117/Dacia/UAZ/Buggy -> assets/vehicle/<stem>/
  ../extract_vehicle_audio.py        Vehicle_Buggy/Common banks -> assets/audio/vehicle/
  ../extract_character_anims.py      PUBG swim + vehicle seat clips -> player.glb
  build_weapon.py                    generalized UE weapon glTF -> two-handed prefab (sockets/sight)
  ../extract_weapons.py              umodel the TslGame rifle/shotgun set -> assets/item/<stem>/ (all 18)
  build_testbed.py                   testbed terrain + world manifest (ramps/stairs/platform/flag)
  ceto_level_tools.py                Blender addon: Drop to Ground + Export World ("Ceto" sidebar)
  bridge/                            live-Blender RPC + MCP proxy (see §11)
src/
  main.odin                          glue: registry + prefab library + world manifest + loop
  config/config.odin                 tunables + palette (data only)
  engine/*.odin                      game-agnostic services: math, random, clock, input, camera, mesh, color,
                                     lighting, audio, ui
  sim/                               renderer-free shared sim: math/vec, move_step (kinematics), terrain_field
  net/protocol.odin                  UDP wire protocol (Hello/Welcome/Input/Snapshot); shared by server + client
  server/main.odin                   authoritative 60 Hz UDP game server (pure Odin, no raylib)
  core/*.odin                        object system: object, registry, prefab, manifest, world_manifest,
                                     spawn, entities, transform, terrain, draw
  game/player/player.odin            the player (owns assets/characters/player/player.glb)
  game/controls.odin                 inputs -> gait, aim, sights, fire, reload (shared with animbed)
  animbed/                           animation test bed binary (make animtest)
  game/interaction.odin              focus nearest interactable -> prompt + highlight -> interact
  game/objects/prop.odin             base object: prop.static (generic scenery)
  game/objects/pickup.odin           reusable pickup object: item.pickup (verb/range/hand/hold)
  game/ui.odin                       UI_State: owns panels + map view, toggles map/inventory
  game/fx/fx.odin                    fx.sound + fx.muzzle_flash objects (children fired via fire tree)
  game/vehicle/vehicle.odin          vehicle.base object: seats, boarding, driving, engine loops
  sim/vehicle.odin                   renderer-free vehicle kinematics step (shared with server later)
  sim/ocean.odin, sim/buoyancy.odin  renderer-free FFT sea + hull physics (shared with server)
  water/water.odin, water/ripples.odin   ocean render, foam, ripples, wake queries
  game/wading.odin, game/test_hull.odin  player/water splashes, CETO_HULL example boat
  game/ui_reticle.odin               red dot / holo reticles and the picture inside magnified scopes
  game/ui_map.odin                   Map_View + minimap (HUD) + full map (M) panels
  game/ui_inventory.odin             inventory screen (Tab): left/right hand slots
  game/ui_menu.odin                  menu panel (Esc): Join Server (IP entry) / Quit Game
  game/net_client.odin               client UDP: connect, send input, snapshots -> remote players, reconcile
  world/island/island.odin           the island prefab object (classname terrain.island)
docs/                                CONVENTIONS.md, MANIFEST.md, BLENDER_WORKFLOW.md
Dockerfile / .dockerignore         container image for the headless server
AGENTS.md  README.md  Makefile  run.sh
```

Hierarchy at a glance:

```
main → game/world → core → engine → config
              (game/* and world/* may use core; core may use engine; engine may use config)
```

---

## 3. The four nouns

| Noun | What it is | Lives in |
|---|---|---|
| **Object** | Reusable *behaviour* (Odin module/struct + vtable). e.g. `prop.static`, `terrain.island`, (planned) `door`, `rigid_body`, `interactable`. | `src/game/objects/` (base) / `src/world/...` (concrete prefabs) |
| **Prefab** | Named, reusable *bundle of data + assets*: mesh, sockets, child bindings, params; references one object `classname`. | `assets/<family>/<name>/` |
| **Instance** | A prefab placed in the world: transform + runtime state. | authored in a world manifest |
| **World** | The list of instances that make up a level. | `assets/world/<level>/<level>.world.json` |

**Golden split:** visual = mesh · behaviour = object module bound by `classname` · bridge =
the prefab sidecar. A mesh with no `classname` is static decoration; a mesh with a
`classname` gets an object constructed for it.

### Classnames in use today

- `terrain.island` — the island (draws its mesh, answers the ground/heightmap query).
- `prop.static` — any placed scenery prop (trees, rocks); just draws its prefab mesh.
- `item.pickup` — a pick-up-able item (e.g. `item.flag`). Interactable (prompt verb, glow),
  hand-off to the player on interact. Params drive it: see §15.
- `spawn.player` — the player spawn marker. A capsule you drag onto the island in Blender
  (rotate it to set facing); its object draws nothing, and `main` reads its transform to
  spawn the knight there. Markers are ordinary prefabs whose object simply has no `draw`.

**Planned (not yet implemented):** `rigid_body` / `interactable` base components and a
`door` object family. When you add them, a prefab with parts uses **sockets + child
bindings** (see §6), not a skinned mesh.

---

## 4. Naming & folder conventions (strict)

| Thing | Rule | Example |
|---|---|---|
| Prefab name | `<family>.<name>`, lowercase, dot-separated, no spaces | `world.island`, `prop.tree_09_round_green`, `door.iron` |
| Asset folder | `assets/<family>/<name>/` — dots → slashes, last segment is the stem | `prop.tree_09_round_green` → `assets/prop/tree_09_round_green/` |
| Files in folder | `<stem>.glb`, `<stem>.prefab.json`, plus side data (e.g. `<stem>.height`) | `rock_00101.glb`, `rock_00101.prefab.json` |
| Classname | lowercase dotted; mirrors the object family | `terrain.island`, `prop.static` |
| Socket name | `socket.<type>.<id>`; local frame = child's frame; origin = hinge/pivot | `socket.door.01`, `socket.spawn.01` |
| World manifest | `assets/world/<level>/<level>.world.json` | `assets/world/overworld/overworld.world.json` |
| World blend | `assets/world/<level>/<level>.blend` | `assets/world/overworld/overworld.blend` |
| Instance id | stable string; unique in a manifest | `island`, `door_03` |
| Code module | mirrors the asset path | `world.island` → `src/world/island/island.odin` |
| Odin package | one per folder; import by relative path | `import core "../../core"` |

**Never:** uppercase, spaces, or ad-hoc names in prefab/socket/classname/path. Never rename
a prefab, classname, socket, or instance id casually — data files reference them by name.

---

## 5. Coordinates, pivots, scale

- **Engine/world space (glTF):** +Y up, +X right, +Z toward viewer, 1 unit = 1 metre.
- **Scale standard (anchor points):** 1 unit = 1 m · knight ≈ 1.73 units (≈6 ft) · trees
  ≈ 8–15 units (25–50 ft) · island ≈ 8000 units across (8 km). Measure new assets against
  these. Encoded in `build_island.py` (`SIZE`), `import_prop.py` (target height),
  `config.odin` (player speed).
- **Blender is Z-up.** You author in Blender; the exporter converts:
  `engine_pos = C·blender_pos`, `engine_rot = C·blender_rot·C⁻¹`, `C = rot_x(-90°)`.
  You do not do this math by hand — it is in `export_world.py`.
- **Origin at the base/pivot** (feet/base for props & characters, hinge for doors, ground
  center for buildings). **Apply scale on export.**
- **Local-space rule:** leaves store only local transforms; `core.object_world_transform`
  composes `world(child) = world(parent) · local(socket) · local(child)` on demand.

---

## 6. Prefabs with parts = sockets + children

A reusable object with sub-parts (building + doors, chest + lid) is a **shell prefab with
sockets**, and each part is **its own prefab**, bound in the shell's sidecar:

```json
"children": [
  { "socket": "socket.door.01", "prefab": "door.iron", "params": { "locked": "true" } }
]
```

At spawn the shell owns its children, instantiating each at the socket (`core/spawn.odin`).
The engine side of this (sockets read from the sidecar, children spawned, `rigid_body`/
`interactable`/`door` objects) is the **next layer**, but the data model and the spawn code
are already in place (`core/prefab.odin`, `core/spawn.odin`).

---

## 7. Daily workflow

```bash
make            # build ./ceto
make run        # build + run
make shot       # render one frame to shot.png then quit (headless friendly)
make island     # re-author the island prefab from Blender (headless)
make markers    # generate editor marker prefabs (spawn.player capsule)
make palette    # rebuild the Asset Browser palette from placeable prefabs
make world      # create the world authoring .blend (island floor)
make world-export  # export world .blend -> <level>.world.json
```

Dev hooks: `CETO_SHOT=file.png` (screenshot then quit), `CETO_AUTORUN=1` (synthetic
forward/run input for headless testing).

Controls: **WASD** move (jog), **Shift** sprint
(forward only), **Ctrl** walk, **Space** jump / climb the ledge you face, **C** crouch,
**Z** prone, **LMB** fire held gun (else punch), **RMB** hold = shoulder aim, tap = full ADS
(first person, through the real sight), **,** spawn tool in the testbed,
**Alt** free look, **R** reload, **F** interact, **Tab** inventory,
**`` ` ``** release/capture cursor, **Esc** closes the open UI or opens the menu.

### The Blender level-editing loop (the world)

Blender **is** the level editor. Three files, one mechanical loop:

```
assets/palette/ceto_palette.blend     palette (Asset Browser library "ceto")
        │ drag props onto the island
        ▼
assets/world/overworld/overworld.blend   the level (island floor + Placed collection)
        │ Ceto → Export World   (or: make world-export)
        ▼
assets/world/overworld/overworld.world.json → engine spawns it
```

In Blender:

1. Open `assets/world/overworld/overworld.blend`.
2. Switch an editor area to **Asset Browser**, library **ceto** (register the folder
   `assets/palette` under Preferences → File Paths → Asset Libraries if it isn't there).
3. Drag a prop onto the island. Place with `G` / `R`,`Z` (yaw) / `S`.
4. **Ceto** tab in the 3D-view sidebar (`N`): **Drop Selected to Ground** snaps selection
   onto the island surface (raycast); **Export World** writes the manifest.
5. `Ctrl+S`, export, then `make run` / `make shot`.

Full detail: [`docs/BLENDER_WORKFLOW.md`](docs/BLENDER_WORKFLOW.md).

---

## 8. How to add a prop to the palette

Source packs are in `assets/download/` (raw warehouse — the engine never loads these).
Promote one model to a prefab:

```bash
# 1. import + normalize -> assets/prop/<name>/<name>.glb + .prefab.json
blender -b --python tools/blender/import_prop.py -- \
    /path/to/source.glb prop.rock_big 1.5 1.0
#   args: <src.glb> <prefab.name> [target_height_m] [decimate_ratio(1.0 = none)]

# 2. rebuild the palette so it appears in the Asset Browser
make palette
```

`import_prop.py` joins meshes, bakes transforms, scales to the target height, puts the
origin at the base, downscales textures >1024px, decimates if requested, exports Y-up GLB
(embedded textures, animations off) and writes the sidecar with classname `prop.static`.
Then refresh/reopen the Asset Browser in Blender.

Guidance: trees ~12 m, decimate ~0.12 (source is ~100k tris → ~12k); rocks ~1.5 m, no
decimate. Keep it 2007-ish and raylib-fast.

For the zip-pack assets (some ship glTF + separate textures / multiple LODs), extract the
glb you want first and pass its path; the Elderbough/mines kits may need a small importer
tweak — if you extend `import_prop.py`, keep its CLI/behavior documented here.

---

## 9. How to add a new object / prefab family

1. **Author the asset** → `assets/<family>/<name>/<name>.glb` + `<name>.prefab.json`
   with `"classname": "<your.classname>"` (if it has parts, add `sockets` + `children`).
2. **Write the object module** mirroring the path, e.g.
   `src/world/<family>/<name>/<name>.odin` (concrete prefab) or a base component in
   `src/game/objects/<thing>.odin`:
   - a struct embedding `core.Object` (+ any base components you compose),
   - a `@(private)` vtable `core.Object_VTable{ update, draw, interact, destroy }`,
   - a `spawn(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object`,
   - a `register(reg: ^core.Registry)` that calls `core.registry_register(reg, CLASSNAME, spawn)`.
3. **Register it** in `main.odin` (`<module>.register(&reg)`).
4. **Place instances** in the world `.blend` and export (or list it directly in a world
   manifest).

Reference implementations: `src/game/objects/prop.odin` (simplest), `src/world/island/island.odin`
(draws a mesh + provides a `core.Terrain_Query` from a sidecar heightmap).

---

## 10. Data formats (quick reference)

- **Prefab sidecar** `<name>.prefab.json`: `name`, `classname`, `mesh`, `sockets[]`
  (`name` + `position[3]` + `rotation[4]` quat + `scale`), `children[]`
  (`socket` + `prefab` + `params`), `params` (`string→string`). See
  [`docs/MANIFEST.md`](docs/MANIFEST.md).
- **World manifest** `<level>.world.json`: `name`, `instances[]`:
  `{ id, prefab, position[3], rotation[4] (quat xyzw), scale, params? }`.
- **Heightmap** `<name>.height` (classname `terrain.island`): little-endian
  `"CETH" | u32 res | f32 size | f32[res*res]` heights, centred on origin.
- **Params** are `string→string`; read them with `core.prefab_param[_f32|_bool]`.

---

## 11. Code conventions (Odin)

- **Packages are directories.** One package per folder; import with relative paths.
- **Pointer-receiver procedures**, C/Go style: `terrain_height_at(t: ^Terrain, x, z)`.
- **No inheritance.** "Inherits/references base X" means **composition + vtable**:
  embed base-component structs (`rigid_body`, `interactable`, …) and expose the
  `core.Object_VTable`. Shared logic lives in the base component, never copy-pasted.
- **One owner per resource.** Prefabs own loaded `.glb`s; objects own their state; shells
  own children; the entity manager owns spawned objects. Free with `defer` at top level.
- **`config` is data, not code.** Tunables and palette only; no asset paths in config (a
  module owns its asset path, e.g. `player.MODEL_PATH`).
- **raylib input only in `engine/input.odin`.** Systems consume an `engine.Input` snapshot.
- **Fixed-step simulation, variable-rate render.** `player_update` gets `config.FIXED_DT`.
- **Third-person camera starts behind the player** (`camera_init(..., p.yaw + PI)`), looking
  along the player's facing, so W moves forward and we see the player's back.
- **Player animation** (`src/game/player/`; read `docs/ANIMATION.md` before touching it):
  `anim.odin` picks one bone-space pose per frame, `legs.odin` plants the feet, `weapon.odin`
  puts both hands on the gun, `grip.odin` does one-handed items and fingers. Blend in bone
  space only (blending model-space joints shortens limbs). Pose evaluation runs per rendered
  frame and never writes kinematic state. Run `make animtest` after any change here.
- **Lighting + shadows.** `assets/shaders/lit.{vs,fs}` (sun + hemisphere ambient + fog +
  shadow lookup) and `shadow.{vs,fs}` (depth pass), driven by `engine/lighting.odin`. A
  single directional shadow map follows the player; the shadow pass reuses the normal draw
  calls with the shadow shader installed (`lighting_shadow_begin/end`, `apply_shadow`).
  Sky gradient + visible sun disc are drawn in `main.draw_sky` from `config.SUN_DIR`.
  Terrain vertex colour is **albedo only** — do not bake shading into it. Tuning lives in
  `config` (`SUN_*`, `AMBIENT_*`, `FOG_*`, `SHADOW_*`). Shadows use raylib's raymath
  `proj * view * model` order — keep that order when building the lookup matrix.
- **Unused imports/vars are compile errors in Odin** — keep packages clean.

### Key `core` types

- `core.Object` (classname, prefab, vtable, payload, local `transform`, `parent`);
  `core.Object_VTable{ update, draw, interact, destroy }`.
- `core.Registry` (`classname → Spawn_Proc`), `core.Prefab_Library` (name → loaded prefab).
- `core.spawn_prefab(reg, lib, ents, prefab, local, parent)` — instantiate + attach children.
- `core.Entities` — flat list of live objects; drives update/draw uniformly.
- `core.Terrain_Query` — gameplay's ground contract (`height_at`, `normal_at`).
- `core.Transform` + `transform_compose` / `object_world_transform` (local→world).

### Key `config` tunables

Window/timing (`FIXED_DT`, `MAX_STEPS`, `TARGET_FPS`), player physics/animation, third-person
camera, UI palette. Edit `src/config/config.odin` to tune.

---

## 12. The island / terrain

- The island mesh/heightmap is generated by `tools/blender/build_island.py` (`make island`,
  tune `SIZE`, `ISLAND_HEIGHT`, `SEABED_DEPTH`, `SEED`, `MESH_RES`, `HEIGHTMAP_RES` at the
  top). It writes `island.glb` (biome albedo vertex colours; lit by the shader),
  `island.prefab.json`, and
  `island.height`.
- `overworld.blend` imports `island.glb` as its **floor** object, tagged
  `prefab = "world.island"`. Keep that tag and keep the object named `island` — the exporter
  and the addon's Drop-to-Ground rely on it.
- The engine's `Island` object (`terrain.island`) draws the mesh and answers the player's
  ground query from `island.height`.

---

## 13. Driving a live Blender (bridge / MCP)

```
tools/blender/bridge/
  blender_bridge.py   runs inside Blender; localhost TCP RPC on 127.0.0.1:9876
  start_bridge.sh     launch GUI Blender with the bridge
  bclient.py          shell client (ping / scene / exec / save / open)
  mcp_server.py       zero-dependency stdio MCP server proxying to the bridge
```

- Start: `tools/blender/bridge/start_bridge.sh` (or `blender --python tools/blender/bridge/blender_bridge.py`).
- Stop: `python3 tools/blender/bridge/bclient.py shutdown`.
- `bclient.py exec < script.py` runs Python on Blender's main thread (`bpy` in scope).
- Registered with pi as the `blender` MCP server (`~/.pi/agent/mcp.json`, exposure `direct`);
  tools: `execute_blender_code`, `get_scene_info`, `save_blend`, `open_blend`. Run `/reload`
  in a pi session after changing it.
- **Localhost only** and it executes arbitrary Python — keep it bound to `127.0.0.1`.

---

## 14. Checklist before you call a change done

- [ ] `make build` passes (Odin reports unused imports/vars — fix them).
- [ ] Naming matches the rules in §4 (prefab name == folder == filename stem; sidecar
      `name` matches; classname registered).
- [ ] Asset lives in `assets/<family>/<name>/`; code (if any) mirrors it under `src/...`.
- [ ] No new magic numbers; tune via `config`.
- [ ] No duplication of base-component logic; no new deps.
- [ ] If assets changed: re-exported the prefab and/or the world manifest
      (`make palette`, `make world-export`).
- [ ] If you added a tool/script, documented it here and in the relevant `docs/` file.
- [ ] Movement, animation, weapon or player-model change: `make animtest` passes.
- [ ] Verified with `make shot` (or `make run`) when it affects rendering/gameplay.

---

## 15. Input, interaction & items

- **Central input mapping** (`engine/input.odin`): named `Action`s, a remappable
  `Bindings` table (`engine.input_set_binding`), and an `Input` snapshot with action flags
  (`interact_pressed`, `primary_pressed`, `drop_pressed`, …). Systems read actions, never
  raw keys. Defaults: Interact **F**, Primary_Use **LMB**, Drop **G**, Jump Space, Run (sprint) Shift, Walk Ctrl, Secondary_Use (aim) RMB, Free_Look Alt.
  The prompt label uses `engine.action_label(.Interact)` so it follows rebinds.
- **Interactable contract** (`core/object.odin`): an object opts in by providing the vtable's
  `prompt` → `Interact_Prompt{verb, range, offset, ok}` and `highlight`. `game/interaction`
  finds the nearest interactable in reach, toggles highlight (the pickup raises the lit
  shader's `emissive` glow), draws "PRESS <key> TO <VERB>", and on Interact calls
  `vtable.interact(o, actor)`. `actor` is the player anchor (`&player.anchor`, whose
  `payload` is the `^Player`). No hard-coded item list.
- **Pickup behaviour** (`game/objects/pickup.odin`, classname `item.pickup`): reuse it by
  giving any prefab `"classname": "item.pickup"`. Params: `interact_verb`, `interact_range`,
  `hand` (right/left), `hold_x/y/z`, `hold_yaw_deg`, `hold_scale`, `prompt_height`.
- **Player hands** (`game/player`): `anchor` (a `core.Object` synced to position+yaw each
  draw) is the parent for carried items. `gear[slot]` and `bag` say what a player carries; `active`
  is the slot in hand. Carried items stay in the world's entity list, parented to a hand or to an
  anchor on the back, and only `game/inventory` moves them (see `docs/WEAPONS.md`).
- **Weapons / arsenal**: `item.pickup` prefabs with `two_handed` work as shoulder weapons.
  The testbed lays out the **full TslGame arsenal** (19 firearms: AK-47, M16A4, HK416,
  SCAR-L, Groza, M249, AWM, Kar98k, M24, MK14, Mini14, SKS, Vector, UMP, Uzi, Thompson,
  M1897, Saiga-12, Beretta 686) extracted from the UE4 paks by `tools/extract_weapons.py`
  (umodel -> `build_weapon.py`; sockets/sight derived from mesh bounds, finger curls shared).
  Balance, attachments, sights and bullets: `docs/WEAPONS.md`.
- **FX tree (sounds & muzzle flash)**: effects are ordinary child objects bound at sockets.
  `core.object_fire_tree(o)` walks `o.children` and calls each child's `fire` vtable hook —
  the weapon's fire path calls it once (`pickup_try_fire`), so adding a new effect is only
  adding a child prefab. `fx.sound` plays a one-shot (`sound` = comma list of takes picked
  at random, `volume`, `pitch`, `pitch_jitter`, `range`, `cooldown`) gated on the parent's
  state tags: `when="suppressed"` plays only if the parent has that tag, `unless=...` the
  reverse. `fx.muzzle_flash` draws a short additive billboard (`texture`, `scale`,
  `duration`). Every firearm prefab gets `socket.muzzle` + those children from
  `tools/add_weapon_fx.py`. Weapon state is `core.object_tag_set/get` (e.g. `"suppressed"`);
  the `item.suppressor` pickup attaches to the held firearm at `socket.muzzle`
  (`attach_socket`/`attach_tag` params on a pickup), sets the tag, and thereby switches which
  sound child fires. Child bindings can override params per instance (`children[].params`).
  Remote shots trigger the tree too (positional gunfire via distance falloff to the camera).
  The body fires the `fire` clip (player.glb `fire`, from `firing rifle.fbx`) as an action
  overlay; firing animation lives on the character, the weapon itself is a static mesh.
- **Fire modes & chain fire**: every firearm prefab carries `fire_mode` (`auto` | `semi` |
  `burst`), `fire_rate` (rpm) and optional `burst` count (in `add_weapon_fx.py`'s FIRE table).
  `controls_update` holds a per-weapon cooldown: `auto` fires while LMB is held, `burst`
  fires N on a press, `semi` one per click. Each shot consumes a round, fires the fx tree,
  plays the Fire action (recoil clip) and kicks the camera.
- **Weapon-operation humanoid anims (from the paks)**: PUBG stores each weapon's reload as a
  full-body base sequence + an additive delta (`AAT_LocalSpaceBase`); `extract_weapon_anims.py`
  exports those with umodel and `add_psa_clip.py` retargets them onto the Mixamo rig
  (world-space delta + rest-direction alignment) into player.glb clips `reload_<stem>`.
  Per-caliber fire recoil (`recoil_762|762_ebr|556|9|12cal|sniper`) is built the same way
  from `Rifle_Recoil_Stand_<cal>` + `Rifle_Combat_Stand_Hipfire`. Prefab params: `reload_time`,
  `recoil_clip`, `recoil_time`. The player loads any `reload_*`/`recoil_*` clip into
  `weapon_clips`; `player_action` picks the held weapon's clip. Reload plays the clip as a
  full action and skips the IK hold (the gun rides the right wrist anchor); fire applies the
  recoil clip as an *additive* torso delta (spine/neck/head) over the normal carry pose
  (weapon_solve stays fully engaged). Weapons without clips fall back to the Mixamo `fire`
  clip / procedural reload.
- **Tracers & decals (impacts)**: level with the rest of the fx tree. `fx.tracer` (child at
  `socket.muzzle`) traces each shot on `fire`: local player = active camera centre line,
  remote actors = eye + yaw/aim_pitch; `core.raycast_terrain` marches the heightfield for the
  hit; it draws a short bright cylinder streak and on hit delivers a `core.Shot_Hit` to the
  weapon's subtree via `core.object_impact_tree(parent, hit)`. Children implement the
  generic `impact` vtable hook: `fx.decal` keeps a ring buffer of world-space hits (position,
  normal, spin, size) drawn as surface-aligned alpha quads (offset along the normal, oldest
  recycled, `max` param); `fx.sound` with `trigger="impact"` plays the terrain impact take at
  the hit point. `fx.decal`/`fx.sound` are just more children from `add_weapon_fx.py`
  (tracer, decal, impact sound). No new code paths in the weapon/gameplay — same fire tree.
- **Vehicles**: `vehicle.base` objects (assets/vehicle/<stem>) are driven by
  `sim.vehicle_step` in the fixed loop (`vehicle.vehicles_step`): throttle/steer -> speed/yaw,
  Shift boosts top speed/accel, cars follow the terrain with slope tilt and **collide** —
  climb steps steeper than ~37° are walls (`VEHICLE_MAX_SLOPE`), a hull-height `hit_segment`
  sweep stops them on solid props/vehicles/cliffs, and cars stop at deep water; on a level
  with a sea (`water.on()`) boats ride `water.height` with wave-slope tilt and push a wake
  via `water.disturb` (the ocean's own `sim.Hull`/buoyancy path in `game/test_hull.odin` is
  the fuller hull physics still to fold in). Driver seat markers sit where the seat/wheel
  really are (boat: left-hand seat at the wheel); the chase camera scroll-wheel zooms out
  (1x–2x); the engine loops rev from throttle + speed + boost (idle fades off the throttle). F boards the nearest vehicle (driver seat first) / exits; a seated player skips
  `player_update`, rides the seat socket and plays its seat clip from `weapon_clips`
  (drivers use the Mixamo `drive` clip — seated facing forward, hands on the wheel — and
  passengers the `sit_*` clips; seat sockets are the floor point under the seat so the clip
  lines up with the wheel);
  engine/ambient loops run through `engine.audio_loop` (Music streams). Dev hook:
  `CETO_VEHICLE=vehicle.boat[,drive]`. Vehicle state is local-only for now.
- **Swimming / wading**: `sim.move_step` floats the body above `sim.Water_Query` (`p.swim`)
  as soon as the water is deeper than the player (`SWIM_DEPTH` 1.73 m); forward input swims
  toward the camera, aiming the camera down/up dives/rises (Space/Ctrl too). Locomotion is one
  state machine in `game/player`: `player_locomotion(p)` = `Foot | Swim | Vehicle` and
  `player_caps(p)` is the capability table each system gates on (Swim/Vehicle can do nothing
  but move/interact/exit — no fire, aim, reload, punch, stance, slots, peek). `anim.odin`
  picks Mixamo clips by state: `swim` (crawl, phase by distance), `tread` (upright float at
  rest), `drive` (driver of any vehicle — hands on the wheel), `sit_*` (passengers).
  `game/wading.odin` adds splashes/ripples; weapon is stowed automatically while swimming.
  Pressing F at a vehicle while swimming seats you straight away (PUBG style, no climb-in
  animation).
- **Slope limit**: `player_update` rejects uphill moves onto ground whose normal is steeper
  than `config.PLAYER_MAX_SLOPE_DEG` (ramps above it block).
- **Levels**: `CETO_LEVEL` env selects the world manifest (default `overworld`).
  `CETO_AUTOPICK=1` is a dev hook that fires Interact once (headless pickup test).
  The **testbed** (`make testbed` / `make run-testbed`, `assets/world/testbed/`) is a flat
  grid floor with ramps of 20/30/40/50/60°, stairs, a 2 m ledge platform, and the flag.

## 16. UI

- **Base UI** (`engine/ui.odin`): `UI_Context` (screen size, mouse, mouse state, dt), a
  retained `UI_Panel` with a vtable (`update`/`draw`) mirroring the object vtable, and a `UI`
  manager (`ui_add`, `ui_begin`, `ui_update`, `ui_draw`, `ui_any_modal`). A `modal` panel
  frees the cursor and blocks camera look while visible. Drawing helpers:
  `ui_rect`, `ui_rect_outline`, `ui_text`, `ui_text_centered`, `ui_image_rect`, `ui_hit`,
  `ui_button`. Systems use `UI_Context`, never raylib input directly.
- **Game UI** (`game/ui*.odin`): `UI_State` owns the map view + panels and registers them
  (`ui_state_init`, `ui_state_toggle_map`, `ui_state_toggle_inventory`). Panels:
  `minimap` (always-on HUD, bottom-right), `map` (modal, toggled by Action.Map = **M**),
  `inventory` (modal, Action.Inventory = **Tab**; shows left/right hand items via
  `core.object_display_name`, which falls back to classname; pickups expose `item_name`).
- **Map image**: a top-down render exported by the terrain build scripts
  (`build_island.py` / `build_testbed.py`) to `assets/world/<terrain>/map.png`, referenced by
  the terrain prefab param `map`. It covers `[-world_size/2, +world_size/2]` in world X/Z,
  north-up (image top = -Z, left = -X). The player marker maps world→UV via `map_uv`.
  Regenerate with `make island` / `make testbed`.
- **Input**: Map = M, Inventory = Tab, Back/Menu = **Esc**; manual cursor toggle = `` ` ``.
  Modal panels release the cursor automatically. **Esc (`Action.Back`)**: closes the top-most
  open UI (menu > map > inventory); if none is up it opens the menu panel, whose single
  "QUIT GAME" button sets `menu.quit_requested` and `main` exits. Esc never quits directly.
  (`main` calls `rl.SetExitKey(.KEY_NULL)` to disable raylib's default Esc-to-close so
  `WindowShouldClose` only fires on the window X button.)
- **Dev hooks**: `CETO_UI=map|inventory` opens a panel on startup for headless screenshots;
  `CETO_EQUIP=item.<stem>` equips that prefab in the right hand, `CETO_SIGHTS=1` starts
  looking down the sights (headless ADS/reticle screenshots), `CETO_FIRE=<frame>` pulls the
  trigger on that frame; reloads play `reload_out/in/bolt.wav` via the `reload` tree hook
  (fx.sound `trigger: "reload"`, `at` = fraction of the reload) — `reload_hand: "left"` on
  a weapon makes the gun ride the left wrist during its reload clip (Kar98k). Combine with
  `CETO_AUTOPICK=1`
  + the testbed suppressor next to spawn to exercise the suppressed branch).
  `CETO_HOLD_FIRE=<frame>` holds LMB from that frame (chain-fire test; exit prints ammo),
  `CETO_RELOAD=<frame>` presses reload (reload-anim test); `CETO_PITCH=<rad>` starts the
  camera looking up/down (headless aim/tracer/decal tests).

## 17. Multiplayer (UDP) & server

- **Shared sim** (`src/sim`, pure, no raylib): canonical movement tuning (`MOVE_*`),
  `move_step` (kinematics: accel, gravity/jump, slope limit, ground snap, player-vs-player
  collision, ledge mantling) and
  `Terrain_Field` (CETH heightmap loader + queries). `config` aliases `sim.MOVE_*`; the
  client `player_update` adapts `core.Terrain_Query` -> `sim.Terrain_Procs` and calls
  `move_step`; the server calls the same `move_step` with a `sim.Terrain_Field`. One physics
  implementation, two users.
- **Protocol** (`net/protocol.odin`, package `proto`): little-endian UDP datagrams,
  `"CT" + [type]` header. Messages: `Hello`/`Welcome` (join -> assigned id), `Input`
  (seq, wish dir x/z, gait/jump/aim/armed flags, stance, yaw, pitch, action + sequence), `Entity_Update` (client -> server: accepted mutation of
  one entity's state), `Snapshot` (tick + every player's pos/vel/yaw/pitch/flags/action/mantle + replicated
  entity states). Snapshots are full & loss-tolerant, broadcast every tick. Today: fixed
  caps (`MAX_PLAYERS 16`, entities 8, packet 1400 B). **Chunked/delta snapshots + interest
  management are the next layer for large matches (see `docs/ROADMAP.md`) — they live at
  this protocol/server layer and leave the state model unchanged.**
- **Server** (`src/server/main.odin`, pure Odin -> no display): `make server` ->
  `./ceto-server [level=testbed] [port=27015]`. Reads the world manifest -> terrain prefab
  -> CETH heightmap; binds UDP; fixed 60 Hz tick: applies each client's latest input with
  `move_step` and broadcasts a snapshot. Clients time out after 5 s without packets.
  Docker: `make docker-build` / `make docker-run` (`-p 27015:27015/udp`, container gets a
  bridge IP; `make docker-ip` prints it). The server listens on 0.0.0.0:27015.
- **Client** (`game/net_client.odin`): connect from the menu (Esc -> JOIN SERVER -> type
  `ip:port`, default port 27015) or dev hook `CETO_SERVER=ip:port`. Each frame it sends
  `Input` (from the local player's `wish`, run, jump) and drains `Welcome`/`Snapshot`. The
  local player keeps predicting with `sim`; if it drifts >1.5 m from authority it snaps.
  Remote players are ordinary `player.Player`s (same model/anims) driven from snapshots and
  drawn in the shadow + main passes. HUD shows `ONLINE player #N`.
- **Replicated world state (generic)** — `sim.Entity_Net`: id, present, world pos/yaw,
  `holder` (player id, 0 = in world), `hand`, plus a small open prop table (`key→f32`, e.g.
  `sim.prop_key("ammo")`). No asset-specific fields. The **server** keeps the authoritative
  store, loaded from world-manifest instances whose prefab param `"replicated": "true"`.
  Items opt in with that param; their custom props ride via optional object hooks
  `net_capture(o, st)` / `net_apply(o, st)`; `net_hold(o)` gives the carried transform.
- **Sync flow**: when connected, `net_client_sync_entities` compares each replicated local
  object's captured state to what it last sent and pushes an `Entity_Update` on change; the
  server **accepts** it (last-write-wins, no validation) and rebroadcasts entity state in
  every snapshot; clients apply authority with `net_client_apply_entity` (world ↔ carried:
  attach to the local or a remote player's hand, apply props). So "who holds the flag" is
  global and converges; a held flag shows in that player's hand/inventory on every client.
- **Optimistic local mutation**: the client pushes before applying authority and marks the
  entity `pending` until the server echoes its state (400 ms timeout); stale snapshots for a
  pending entity are ignored, then authority wins. `core.entities_contains` keeps world
  re-adds idempotent. Gameplay modules never call net code — `sim`, `net/protocol`,
  `server`, `game/net_client` are the whole multiplayer surface.
- **Adding a networked item (e.g. a weapon)**: give its prefab `"replicated": "true"`, and
  implement `net_capture`/`net_apply` in its object module to read/write its props (e.g.
  ammo via `sim.entity_set_prop`/`entity_get_prop`) and `net_hold` for the carry transform.
  Nothing else changes — the server stores & distributes the props generically.
- **Scale note**: caps live in `sim/state.odin` + `net/protocol.odin`
  (`STATE_PLAYERS_MAX 16`, `STATE_ENTITIES_MAX 8`, `STATE_PROPS_MAX 4`, `MAX_PACKET 1400`).
  For PUBG-scale (100 players) the next layer is chunked/delta snapshots + interest
  management at the protocol layer — the state model, object hooks and server store are
  unchanged.
- **Boundary discipline**: gameplay/systems know nothing about networking. Only `sim`,
  `net/protocol`, `server` and `game/net_client` touch multiplayer; `main` wires them.

## 18. How we work (read this, humans and agents)

- **We own all of this.** Our game, our engine, our stack, end to end. There are no platform
  rules or third-party limits in the way. If something is in the way, change it.
- **Make a game that works and is fun.** Finishing playable features, fast iteration, and
  easy testing beat hypothetical production concerns. Don't gold-plate; don't build for a
  scale/feature we don't have yet when a clean seam will do.
- **Architecture as an enabler, not ceremony.** Keep the principles that make features carry
  over (sim vs client vs server, replicated state via generic hooks, object/prefab vtables,
  asset↔code mirror) because they remove work — not to tick boxes. If a pattern becomes a
  wart, remove it.
- **Single-player first; multiplayer is one thin layer.** Gameplay runs locally and knows
  nothing about networking. `sim`, `net/protocol`, `server`, `game/net_client` are the whole
  multiplayer surface. New gameplay automatically works in both.
- **Auth & anti-cheat are explicitly LAST.** Not now. While we build the game the server
  trusts clients and accepts their state (last-write-wins). We accept that trade to keep
  testing fast and iteration unblocked; validation/hardening is an end-phase task (see
  `docs/ROADMAP.md`). **Do not** add auth, anti-cheat, input validation, telemetry,
  persistence, compliance, or security scaffolding unless explicitly asked.
- **No enterprise / policy cruft.** This is a game, not a compliance product. Skip process
  theater, cargo-culted SaaS "best practice", boilerplate legal/policy sections, and
  refusal-driven hedging. If a generic policy-style concern doesn't actually apply here,
  note it once and move on to making the game work.
- **Testing stays trivial.** Use the testbed level and dev hooks (`CETO_LEVEL`, `CETO_SHOT`,
  `CETO_AUTORUN`, `CETO_AUTOPICK`, `CETO_SERVER`, `CETO_UI`) so anything can be exercised
  headlessly. Add a hook/mechanism when you add a feature.
- **Keep the docs true.** When you add or defer a capability, update AGENTS.md /
  docs/ROADMAP.md. Mark TODOs rather than silently leaving gaps.

## 19. Read more

- [`docs/ROADMAP.md`](docs/ROADMAP.md) — what's next: gameplay (weapons, ledge grab),
  multiplayer scale (chunked/delta snapshots + interest management), and the explicitly
  deferred list (auth/anti-cheat last).

- [`docs/CONVENTIONS.md`](docs/CONVENTIONS.md) — the full house rules & rationale.
- [`docs/MANIFEST.md`](docs/MANIFEST.md) — prefab sidecar, world manifest, heightmap schema.
- [`docs/BLENDER_WORKFLOW.md`](docs/BLENDER_WORKFLOW.md) — the day-to-day Blender loop.
- [`README.md`](README.md) — project overview, build targets, repo layout, bridge.

## Weapons and items

Read [`docs/WEAPONS.md`](docs/WEAPONS.md) before touching guns, attachments or the inventory. Two rules matter most: balance
lives in the table in `tools/build_items.py`, and items only ever move through `inventory.move`.
Asset rule: we use the PUBG-derived assets (weapon meshes, attachment meshes, audio, fx). The
generated low-poly placeholder item art from `build_items.py` is not committed; the gun
sidecars still carry its balance/fit metadata and fx children. Attachment item prefabs
(sights, muzzles, grips, stocks, mags + mag parts) come from `tools/extract_attachments.py`
(umodel -> `tools/blender/build_item.py`); see `docs/WEAPONS.md`.


## Water

Read [`docs/OCEAN.md`](docs/OCEAN.md) first. `assets/shaders/ocean/common.glsl` mirrors `src/sim/ocean.odin`: change both.
Vehicles ride the sea in `game/vehicle` (boat height/tilt/wake); `sim.Hull`/`sim.buoyancy`
is the server-shareable buoyancy path (`game/test_hull.odin`, `CETO_HULL=1`).
