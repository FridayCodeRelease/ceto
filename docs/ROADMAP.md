# ceto — roadmap & TODO

Working list of what's next and what's consciously deferred. Keep this honest: when a
capability moves or is added, tick it off here.

---

## Gameplay (make it fun)

- [x] **60 fps locomotion + strafing + actions (pass 1).** Rebuilt player.glb from 60 fps
      clips (idle/walk/run/jump + strafe walk/run L/R + impact + punch), stances + neutral-arm
      variants + grip profiles (friend's pass). Camera-facing movement, strafe blend,
      crouch/prone, one-shot Punch/Impact. **Follow-ups:** re-author the long-gun support
      pose for the new jump clip (`check_grips` reports ~69 mm short during jump); add
      neutral-arm `free_strafe_*` variants; wire real melee/shoot actions.
- [x] **Weapons / shooting (pass 1).** Firearms are pickups with `ammo`/`ammo_max` params:
      LMB fires (`fire` clip) decrementing `ammo`; R reloads (`reload` clip); `ammo` replicates
      as a generic entity prop (`net_capture`/`net_apply` + `sim.prop_key("ammo")`) so a dropped
      gun keeps its remaining rounds for whoever picks it up next. Long gun = test firearm.
      Unarmed/one-handed LMB = **Punch** (melee; no sword asset yet). **Follow-ups:** muzzle
      flash/tracer/impact FX, real damage hit detection, sword asset + swing clip, reload
      cancels.
- [x] **Movement + animation (pass 2).** PUBG gaits, foot planting, jump/landing matched to the
      arc, run_stop, action layers over running legs, two-hand weapon solve, shoulder aim and
      sights, solid players, jump-to-mantle (server-side), replicated aim/actions/mantle, and
      the animation test bed. See `docs/ANIMATION.md`. **Follow-ups:** collision with props
      (trees/rocks), turn-in-place and 8-way rifle clips, lean/peek, vault over low walls.
- [ ] **Inventory polish.** Drag/equip between left/right hand, drop with left hand, item
      icons (thumbnails), weight/stacking if needed.
- [ ] **More prefab families.** buildings with sockets + doors (`rigid_body` /
      `interactable` components), NPCs/pickups using the `game/player` shape.
- [ ] **Capture-the-flag rules.** Team/flag logic on top of the replicated flag entity (the
      state plumbing already exists — flag holder is global).

## Multiplayer — scale (the big one)

Current: full snapshots every 60 Hz tick, fixed caps (`STATE_PLAYERS_MAX 16`,
`STATE_ENTITIES_MAX 8`, `STATE_PROPS_MAX 4`, `MAX_PACKET 1400`). Plenty for local testing;
not for a big match. **All of this lives at the protocol/server layer — the state model
(`sim.Entity_Net`), object hooks and gameplay modules do not change.**

- [ ] **Chunked snapshots.** If a snapshot exceeds a safe datagram size (~1200 B), split it
      into `Snapshot_Chunk` packets keyed by `(tick, chunk_index, chunk_count)`; the client
      reassembles by tick and drops incomplete ticks. Raises the player/entity cap arbitrarily.
- [ ] **Delta / baseline snapshots.** Per-client last-acked baseline; send only changed
      fields/entities, with periodic full keyframes for late joiners / recovery.
- [ ] **Quantization.** Pack positions to 16-bit fixed inside a playfield, yaw to 16-bit,
      flags/ids to bits — shrinks records hugely.
- [ ] **Interest management.** Spatial hash / grid on the server; per-client, send only
      entities + players within an interest radius (always include nearby/changed/fast ones).
      This is what makes 100+ players affordable.
- [ ] **Client snapshot interpolation / jitter buffer.** Render remote players between
      snapshots (currently a simple lerp toward latest) with a small interpolation delay.
- [ ] **Reliability where it matters.** Entity_Update currently fire-and-forget; add a light
      ack/resend (or include entity state in a reliable lane) so a dropped update self-heals
      quickly. (The pending/ack echo already recovers within the 400 ms window.)
- [ ] **Lobby / server browser / rooms**, configurable match size.

## Explicitly deferred to the very last

We are **not** doing these while we build the game — they add friction to testing and are
easy to bolt on later because we own the whole stack:

- [ ] **Authentication** (accounts, identity, tokens).
- [ ] **Anti-cheat / input validation.** Today the server trusts clients: it accepts the
      entity/player state they send (last-write-wins) and rebroadcasts it. That is a
      deliberate choice for fast iteration. Add server-side validation/sanitisation only at
      the end, if/when it matters.
- [ ] **Persistence / saves / databases.**
- [ ] **Telemetry, metrics, crash reporting, moderation, compliance.**

See AGENTS.md §18 ("How we work") for the reasoning.

## Content / pipeline / polish

- [ ] **Terrain detail** (tiling grass/dirt textures or detail normals) — current island is a
      33 m vertex-colour grid.
- [ ] **More island content** via the Blender palette loop; more imported props/structures.
- [ ] **Audio** (none yet).
- [ ] **Real flag/weapon art** (replace generated placeholders; download packs need a glb).
- [ ] **Editor niceties** (Blender addon: more tools; world placement helpers).

## Audio / FX notes (current state)
- Weapon shot sounds + muzzle flash are live: `fx.sound` / `fx.muzzle_flash` child prefabs
  triggered by the generic `core.object_fire_tree` call in `pickup_try_fire`. Suppressor
  attachment sets the `suppressed` tag and switches to the suppressed take.
- Done: attachments, inventory, spawn tool, casings, peek, hold breath, zeroing (`docs/WEAPONS.md`).
- Next: damage and health (hits already report player and head), sidearms / melee / throwables (slots exist,
  no items yet), a match rule for "no other weapon with the flag".
- **Replace before release:** gun models, gun sounds and gun animations extracted from another game.
- Follow-ups: reload/equip sounds; per-weapon fire rate/auto
  fire; tracers/impact decals; rifle fire montages from `TslGame-WindowsNoEditor_etc.pak`
  (Characters/Animations/Human_Biped/Military_Rifle) could replace the Mixamo `fire` clip.


## Weapon animation notes
- Reloads and per-caliber firing recoil now come from the PUBG humanoid sequences (retargeted
  to the Mixamo rig). Fire modes/rates are per-prefab (`fire_mode`/`fire_rate`/`burst`).
- Follow-ups: firemode-switch montages, bolt-action cycles per sniper, the weapon-rig
  mag/bolt animations (needs skeletal weapon meshes), prone/crouch reload variants.

## Tracers / decals notes
- Tracers + decals now ride the fx tree: `fx.tracer` raycasts the terrain heightfield from the
  camera centre line (or remote actor aim), draws a streak, and delivers a `Shot_Hit` through
  `object_impact_tree` to `fx.decal` (surface-aligned hole quads, ring buffer per weapon) and
  an impact `fx.sound`.
- Follow-ups: collide shots with players/props/static meshes (currently terrain only), impact
  sparks, multiple surface decal types (dirt/wood/metal by surface), decal normal blending,
  tracer penetration, and moving decals into a world-owned pool instead of per-weapon ring.

## Vehicles / swimming (current state)
- Assets: PG-117 boat, Dacia, UAZ, Buggy extracted (multi-material glb + prefab with seats &
  tuning) in `assets/vehicle/`; engine/ambient loops in `assets/audio/vehicle/`. Boat-specific
  Wwise banks and UAZ/Dacia horns are encrypted in this pak build — vehicle audio uses the
  plaintext Buggy engine bank + Vehicle_Common + a synthesised horn; boat water ambience uses
  the common water loop.
- Code: `game/vehicle` object (F to board/exit, seats, engine loops), `sim/vehicle_step`;
  on a sea level boats ride `water.height` with wave-slope tilt and wake (`water.disturb`);
  seat clips drive seated poses (drivers: Mixamo `drive` clip, hands on wheel). Collision:
  slope limit (~37°), hull sweep vs solid props/vehicles/terrain, deep water stops cars.
- Follow-ups: vehicle state replication (protocol), move drivable boats onto `sim.Hull`
  buoyancy + server step, collision with props/players beyond terrain height, per-vehicle
  engine samples, passenger seats for remote players, horn input.
- Swimming is a locomotion state (`Foot | Swim | Swim_Edge | Vehicle` + `player_caps` table):
  Mixamo `swim` / `tread` clips for open water (dive/rise by camera aim), `swim_edge` plays
  when F boards a boat from the water, then the seat clip takes over.

## Ocean

- Done: FFT sea shared with the server, shore, underwater, ripples, swimming, buoyancy (`docs/OCEAN.md`).
- Next: boats (drive `sim.Hull` on the server and replicate it, standing on a moving deck), a real swimming clip, breath, water and
  splash sounds, shadows on the water surface, water on deck.
