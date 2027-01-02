# ceto

A small third-person island game in **Odin + raylib**, built on a 2007-era workflow: assets
are authored in **Blender** and exported by scripts into a small engine-native format
(`.glb` + a JSON sidecar + side data). The engine is assembled mechanically from those
exports — no off-the-shelf editor, no scene graph library.

```
make            # build ./ceto
make run        # build and run
make shot       # render one frame to shot.png and exit (headless friendly)
make island     # re-author the island terrain prefab from Blender (headless)
make palette    # rebuild the Asset Browser palette from assets/prop/*
make world      # create the world authoring .blend (island floor)
make world-export  # export the world .blend -> overworld.world.json
make server     # build the headless UDP game server (pure Odin)
make docker-build / docker-run / docker-ip   # run the server in Docker
make testbed    # generate the testbed level prefabs (flag + ramps/stairs/platform)
make animtest   # score every scripted movement sequence (slide, float, pops, grips...)
make animwatch  # watch those sequences play in a window
make run-testbed   # build and run the testbed level (CETO_LEVEL=testbed)
make plymouth      # build Plymouth Island (32 km² sea, NJ-shaped island) + authoring .blend
make run-plymouth  # build and run Plymouth Island (CETO_LEVEL=plymouth)
make kb3d          # KitBash3D treasure-island kit -> prop prefabs, refresh the palette
```

Controls (central, remappable in `engine/input.odin`): **WASD** move (jog), **Shift** sprint
(forward only), **Ctrl** walk, **Space** jump / climb the ledge you face, **C** crouch,
**Z** prone, **F** also boards/exits vehicles; **LMB** fire (hold for auto; else punch), **RMB** hold = shoulder aim, tap = down the sights
(tap again to leave), **Shift** in the sights = hold breath, **B** automatic / single, **Page Up / Page Down** sight distance,
**Q / E** peek, **1 2 3 4 5** long gun, long gun, sidearm, melee, throwable (wheel cycles), **X** holster, in a vehicle: **W/S** drive, **A/D** steer, **Shift** boost, wheel zooms out,
**Alt** free look, **R** reload, **F** pick up / interact, **H** impact reaction, **G** drop, **M** map,
**Tab** inventory (drag and drop; right click equips, fits or drops), **,** spawn tool (testbed and cove), **[ ]** weather (cove). In the water: look where you want to swim, aim up/down to rise/dive (**Space** up, **C** down), **F** to climb into a boat,
**mouse** look, `` ` `` release/capture cursor, **Esc** close UI / menu.

Pick a level with the `CETO_LEVEL` env var (default `overworld`; `testbed` for the
mechanics testbed, `cove` for the ocean). Dev hooks: `CETO_SHOT=file.png` (screenshot then quit), `CETO_AUTORUN=1`
(synthetic forward/run), `CETO_AUTOPICK=1` (auto-interact — headless pickup), `CETO_SERVER=ip:port`
(auto-join a server on launch), `CETO_UI=map|inventory|spawn|menu` (open a UI panel for headless
screenshots), `CETO_EQUIP=item.awm,item.sight_8x` (carry these; attachments are fitted), `CETO_SIGHTS=1`
(start looking down the sights), `CETO_FIRE=<frame>` (fire on that frame),
`CETO_HOLD_FIRE=<frame>` (hold the trigger for chain fire), `CETO_RELOAD=<frame>`, `CETO_AIM=1` (shoulder the gun),
`CETO_STEP=1` (every frame counts as 1/60 s), `CETO_FRAME=<n>` (which frame `CETO_SHOT` saves),
`CETO_YAW=<rad>`, `CETO_AT=x,y,z` (start there), `CETO_EYE=x,y,z,yaw,pitch` (fixed camera, degrees, no HUD),
`CETO_SEA=0..1`, `CETO_HULL=1` (test boat), `CETO_PITCH=<rad>` (start the camera pitched up/down),
`CETO_VEHICLE=vehicle.boat,drive` (spawn a vehicle ahead and sit in it).

## Read these first

- [`AGENTS.md`](AGENTS.md) — **start here**: the working summary of the workflow, naming
  and folder rules, how to add assets to the palette, and the checklist before you commit.
- [`docs/CONVENTIONS.md`](docs/CONVENTIONS.md) — the house rules: the four nouns
  (object / prefab / instance / world), naming, pivots, sockets, prefabs-with-children,
  ownership, and the asset↔code tree mirror. **Everything hangs off this.**
- [`docs/MANIFEST.md`](docs/MANIFEST.md) — the prefab sidecar (`<name>.prefab.json`), the
  world manifest, and binary side data (`<name>.height`).
- [`docs/BLENDER_WORKFLOW.md`](docs/BLENDER_WORKFLOW.md) — how you author the level in
  Blender: the palette (Asset Browser), the world `.blend`, and the export loop.
- [`docs/WEAPONS.md`](docs/WEAPONS.md) — items, inventory rules, attachments, gun balance, sights, bullets.
- [`docs/OCEAN.md`](docs/OCEAN.md) — the sea: waves, shaders, multiplayer clock, and what boats need.
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — what's next (gameplay, multiplayer scale) and what's
  deferred to the very last (auth, anti-cheat).

## Layout

```
assets/                  authored assets, one folder per prefab (mirrors src/)
  characters/player/     player.glb
  world/island/          island.glb + island.prefab.json + island.height
  world/overworld/       overworld.blend (level) + overworld.world.json (export)
  prop/<name>/           scene props: <name>.glb + <name>.prefab.json (prop.static)
  item/flag/             item.flag pickup prefab (classname item.pickup, grip socket + pose)
  item/<stem>/           the TslGame firearm arsenal: ak47 m16 hk416 scar_l groza m249 awm
                         kar98k m24 mk14 mini14 sks vector ump uzi thompson m1897 saiga12
                         beretta686 (two-handed weapons: grip sockets, sight, ammo,
                         socket.muzzle + fx children)
  item/suppressor/       item.suppressor attachment (attaches at socket.muzzle, sets
                         "suppressed" state -> suppressed fire sound)
  fx/sound/, fx/muzzle_flash/, fx/tracer/, fx/decal/   reusable effect child prefabs
                         (driven by the weapon's fire tree; tracer impact drives decals)
  audio/weapon/<stem>/   weapon shot takes (fire_NN.wav, fire_suppressed_01.wav)
  audio/impact/          terrain bullet-impact takes (synthesised)
  vehicle/               driveable PUBG vehicles: boat, dacia, uaz, buggy (prefab + textured glb);
                         the cove has a PG-117 moored by the beach
  audio/vehicle/         engine loops/start + water/skid/crash + horn
  spawn/player/          spawn.player marker prefab (capsule; invisible in-game)
  world/testbed/         testbed level: testbed.glb + .prefab.json + .height + .world.json
  palette/               ceto_palette.blend (Asset Browser library)
  download/              raw downloaded source packs (warehouse)
tools/blender/           Blender scripts (headless + addon)
  build_island.py        procedural island -> glb + sidecar + heightmap
  build_player_glb.py    Mixamo paladin -> player.glb (strips root motion)
  bake_inplace.py        strip root motion from a rig's clips; prints natural speeds
  import_prop.py         source .glb -> normalized prop prefab
  build_markers.py       editor marker prefabs (spawn.player capsule)
  build_palette.py       placeable prefabs -> ceto_palette.blend (asset library)
  build_world.py         overworld.blend with the island floor
  export_world.py        overworld.blend -> overworld.world.json
  build_flag.py          placeholder flag pickup prefab (item.flag)
  build_player_stances.py  append crouch/prone clips to player.glb
  build_grips.py         append neutral-arm free_* clips + grip profiles
  grip_workshop.py       Blender authoring tool for a new item grip profile
  check_grips.py / check_player_stances.py  offline regression checks
  add_clip.py            append one Mixamo FBX clip to player.glb in place
  build_ak47.py          umodel AK-47 export -> item.ak47 prefab
  build_testbed.py       testbed terrain + world manifest (ramps/stairs/platform/flag)
  ceto_level_tools.py    addon: Drop to Ground + Export World (Ceto sidebar)
  bridge/                live-Blender RPC + MCP proxy (see below)
src/
  main.odin              glue: registry + prefab library + world manifest + loop
  config/                tunables + palette (data only)
  engine/                game-agnostic services (math, rng, clock, input, camera, mesh)
  core/                  object system: Object/vtable, registry, prefab, manifest loader,
                         world manifest, spawn, entities, transform, terrain query, draw
  game/player/           the third-person avatar (owns player.glb) + hand/inventory state
  game/controls.odin     what inputs mean: gait, aim, sights, fire, reload
  animbed/               animation test bed (runs the real player code)
  game/interaction.odin  focus nearest interactable -> prompt + glow -> interact
  game/ui.odin           UI state: minimap, full map (M), inventory (Tab)
  game/ui_map.odin       map view + minimap/full-map panels
  game/ui_inventory.odin inventory screen
  game/ui_menu.odin      menu panel (Esc): Join Server (IP entry) / Quit Game
  game/net_client.odin   client UDP: connect, input, snapshots, remote players
  sim/                   shared renderer-free sim (move_step, terrain_field, math)
  net/protocol.odin      UDP wire protocol (players + replicated entity state)
  sim/state.odin         generic replicated entity state (holder/hand/props)
  server/main.odin       authoritative 60 Hz UDP game server
  game/objects/          base objects: prop.static, item.pickup (pickup/verb/hand/hold)
  world/island/          the island prefab object (classname "terrain.island")
docs/                    conventions + MANIFEST + BLENDER_WORKFLOW + GRIPS + ROADMAP
Dockerfile / .dockerignore  server container image
```

Layering is one-way: `main → game/world → core → engine → config`.

## How the world works (short version)

1. Blender exports a **prefab**: a `.glb` (visual) + `.prefab.json` (classname, sockets,
   children, params) + any side data.
2. The engine's **prefab library** loads it once; **spawn** builds the object named by its
   `classname` from the **registry** and attaches children at their **sockets**.
3. Meshes never carry behaviour. **Objects** (code modules registered by classname) own
   meshes and state; leaves live in local space and never know a global coordinate.

## The island today

The world is authored in Blender and exported as a **world manifest**.
`assets/world/overworld/overworld.blend` holds the island floor
(`prefab = "world.island"`) plus the `Placed` collection of dragged props;
**Ceto → Export World** writes `overworld.world.json`, which `main` spawns through the
prefab library. The island prefab (classname `terrain.island`) still draws its
biome-albedo mesh — lit by `assets/shaders/lit.*` (sun + hemisphere ambient + distance fog
+ a directional shadow map; the sky gradient and visible sun are drawn in `main.draw_sky`)
— and answers the player's ground query from `island.height`; scenery props are
`prop.static` instances (trees, rocks).

See [`docs/BLENDER_WORKFLOW.md`](docs/BLENDER_WORKFLOW.md) for the day-to-day loop
(Asset Browser palette → drag onto the island → drop to ground → export).

## Multiplayer & server

UDP authoritative server (`src/server`, pure Odin) + a thin client layer
(`game/net_client.odin`). Gameplay stays single-player and net-agnostic; `sim` (shared
`move_step` + generic entity state), `net/protocol`, `server`, and `net_client` are the only
multiplayer code.

- **Server** (60 Hz): owns player movement and the **global state of replicated world
  entities** — holder, hand, and open props (e.g. a flag's holder; a weapon's `ammo`). It
  **accepts** client state mutations (last-write-wins, no validation yet) and broadcasts
  snapshots.
- **Client**: predicts its own player with the shared `sim`; renders remote players
  (ordinary `player.Player`s) and items carried by any player from server state.
- **Add a networked item**: set `"replicated": "true"` on its prefab and implement
  `net_capture`/`net_apply` (its props) + `net_hold` (carry transform) on its object module.

```bash
make docker-run        # build image + run the server in Docker (-p 27015:27015/udp)
make docker-ip         # prints the container's bridge IP
# in game: Esc -> JOIN SERVER -> type <ip>:27015   (host can also use 127.0.0.1:27015)
# or run it directly:
make server && ./ceto-server testbed 27015
# dev hook: CETO_SERVER=ip:port auto-joins on launch
```

Architecture: AGENTS.md §17. Scaling plan (chunked/delta snapshots + interest management for
large matches) and the explicitly-deferred list (auth, anti-cheat, persistence — all last):
[`docs/ROADMAP.md`](docs/ROADMAP.md).

## Driving a live Blender (MCP bridge)

The assistant can drive a running Blender GUI through a small local RPC bridge:

```
tools/blender/bridge/
  blender_bridge.py   runs inside Blender; localhost TCP RPC on 127.0.0.1:9876
  start_bridge.sh     launch GUI Blender with the bridge: blender --python ...
  bclient.py          shell client (ping / scene / exec / save / open)
  mcp_server.py       zero-dependency stdio MCP server proxying to the bridge
```

- Start: `tools/blender/bridge/start_bridge.sh` (or `blender --python tools/blender/bridge/blender_bridge.py`).
- Stop: `python3 tools/blender/bridge/bclient.py shutdown`.
- Registered with pi as the `blender` MCP server (`~/.pi/agent/mcp.json`, exposure `direct`),
  exposing `execute_blender_code`, `get_scene_info`, `save_blend`, `open_blend`. After adding
  or changing it, run `/reload` in the pi session so the `mcp__blender__*` tools appear.
- The bridge executes arbitrary Python in Blender and binds to `127.0.0.1` only — keep it local.
