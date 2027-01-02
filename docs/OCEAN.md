# The ocean

`make run-cove` (or `CETO_LEVEL=cove ./ceto`). `[` and `]` change the weather, `CETO_SEA=0..1` sets it at start.

## How it works

The method is the one Rare described for Sea of Thieves (SIGGRAPH 2018 talk), rewritten for this engine.

1. **Waves** (`src/sim/ocean.odin`): an inverse FFT of the Phillips spectrum, three patches of 512, 91 and 17 m.
   It runs on a worker thread and is uploaded as textures, so it costs the GPU almost nothing and needs no compute shaders.
2. **Mesh** (`src/water/water.odin`): a quadtree of one small grid, fine near you and coarse far away, that blends between sizes.
3. **Colour** (`assets/shaders/ocean/water.fs`): a deep colour and a sub-surface colour, mixed by a mask of wave peaks, view angle
   and sun direction. Plus refraction, absorption by depth, sky reflection and a large soft sun.
4. **Foam**: born where the surface folds, spread and faded every step, then cut out of a painted texture.
5. **Shore**: each band of waves flattens over the depth it needs; rollers always travel straight in to the beach.
6. **Underwater** (`post.fs`): absorption, light shafts, caustics from the real waves, the bright window overhead, and a waterline when
   the camera is half in.
7. **Ripples** (`src/water/ripples.odin`): a 97 m sheet around the camera that players, boats and bullets push and whiten.

## Multiplayer

The sea is a pure function of a clock. A snapshot carries the server tick and one byte of weather; both sides compute the same
waves. Ripples, spray and foam are local decoration. `OCEAN_PHYSICS` is the number of patches gameplay feels: two, so the
server never computes the smallest.

**`common.glsl` and `sim/ocean.odin` contain the same formulas** (patch sizes, shore damping, rollers). Change both or things will
float beside the water.

## For boats

| Need | Use |
|---|---|
| Height of the sea | `water.height(x, z)`; on the server `sim.ocean_height(&s.ocean, x, z)` |
| A boat | `sim.Hull`: `hull_box`, `hull_push` (sail, oar, rudder), `hull_step`. Pure, runs on the server |
| A moored or drifting prop | `prop.floater`; no network traffic |
| Keep the sea out of the hull | a lid mesh at the gunwale: param `lid` on the prefab |
| Wake | `water.disturb` every frame at bow and stern; `water.splash` for spray |

`src/game/test_hull.odin` is a complete small example: `CETO_HULL=1 make run-cove`.

## Turning a level into an ocean

On the terrain prefab: `"ocean": "true"`, `"sea": "0.45"`, `"wind_deg": "150"`. Sea level is y = 0.

## Art

`assets/ocean/foam.png` is meant to be repainted. R lace, G bubbles, B clouds and large patches, A spare. It must tile, and R, G, B
should use all brightnesses evenly, because foam amount is a threshold on them. `tools/build_cove.py` generates the placeholder, the island
and the props (needs numpy and pillow).

## Knobs

| Cost | Where |
|---|---|
| Triangles | `CELLS`, `LOD_RANGE` in `water.odin` (keep `LOD_RANGE` at 5 or more or cracks appear) |
| Light shafts | the 8-step loop in `post.fs` |
| Ripple sheet | `RIPPLE_RES` |
| Weather table | `SEA_STATES` in `sim/ocean.odin` |

## Checks

`make seatest` (waves, clock, buoyancy; no window). With `./ceto-server cove` running: `make seanet` (two clients wade, swim, dive).
