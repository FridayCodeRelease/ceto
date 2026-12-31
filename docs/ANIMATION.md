# Player movement and animation

## Per frame

1. `game/controls.odin` turns inputs into gait, aim, stance and actions.
2. `sim.move_step` (60 Hz, same code on the server) moves the body: gaits, jump, player
   collision, ledge mantling.
3. `player_evaluate_pose` (per rendered frame, presentation only):
   `anim.odin` one bone-space pose → `legs.odin` feet and pelvis → `weapon.odin` chest, head,
   gun, both arms → `grip.odin` one-handed items and fingers → skinning.

## Rules that keep it from getting janky

- **Phase follows distance**, never time. `CLIP_INFO.dist` is metres per cycle.
- **Transitions are inertial.** The new motion starts at once and the visible difference decays
  (`ANIM_HALF_LIFE`). Nothing waits for a cross-fade.
- **Entry frames are matched.** Starts, stops, landings and direction changes begin at the
  frame whose feet are closest to where they already are (`match_phase`, `match_stop`).
- **A planted foot is pinned in the world** until the clip lifts it. At full stretch the heel
  rolls up; if left behind, it steps. One foot at a time.
- **Jumps follow the arc**: rising by vertical speed, falling by time left to the ground.
- **Actions are layers.** Moving, a punch owns the torso and arms and the legs keep running.
- **The gun is placed first**, then both arms are solved onto it.

## Tuning

| Want | Change |
|---|---|
| Speeds, acceleration, jump, body radius, ledge heights | `sim/move.odin` (`MOVE_*`, `BODY_*`, `MANTLE_*`) |
| Stop animation strength / length (0 turns it off) | `ANIM_STOP_AMOUNT`, `ANIM_STOP_TIME` |
| Snappier or softer transitions | `ANIM_HALF_LIFE` |
| How the gun is held in each state | `HOLDS` in `game/player/weapon.odin` |
| Camera distance, shoulder offset, zoom | `CAM_*` in `config.odin` |

Speeds are published in-game measurements of PUBG. Its acceleration, camera offsets and
animation graph are not public, so those values are our own.

## Test bed

`make animtest` plays 46 scripted sequences through the real controls, sim and pose code and
fails if any crosses a limit in `src/animbed/scenarios.odin`.

```sh
./ceto-animbed gun                         # only names containing "gun"
./ceto-animbed ledge --strip out --every 3 # filmstrip PNGs (folder must exist)
./ceto-animbed gun_ads --strip out --game  # through the game camera
./ceto-animbed jog_stop --trace            # per-frame foot heights, slide and lock state
./ceto-animbed --watch                     # in a window, looping
```

Columns: `slide` planted-foot speed (cm/s) · `float`/`sink` feet above/below ground (cm) ·
`glide` frames travelling with still legs · `pop` largest one-frame jump (cm) · `elbow` right
elbow raised sideways (deg) · `grip` hand-to-socket error (mm) · `bone` stretch (%).

It cannot judge style or feel. Look at the strips, then play it.
