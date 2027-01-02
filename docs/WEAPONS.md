# Weapons, attachments, inventory

## Where things live

| What | Where |
|---|---|
| Every gun's numbers (damage, recoil, rpm, spread, sight height) | `WEAPONS` / `CLASSES` in `tools/build_items.py`, then `make items` |
| Attachment models and what they change | same file |
| Inventory rules | `src/game/inventory/inventory.odin` |
| Input to shot, recoil, sway, breath | `src/game/controls.odin`, constants in `config.odin` |
| How the body holds a gun | `HOLDS` in `src/game/player/weapon.odin` |
| Bullets, tracers, casings | `src/game/fx/tracer.odin`, look in `assets/fx/tracer/tracer.prefab.json` |
| Sights and scope picture | `src/game/ui_reticle.odin` |
| Inventory, spawn tool, HUD | `src/game/ui_inventory.odin`, `ui_spawn.odin`, `ui_hud.odin` |

`make items` rewrites the numbers in the gun sidecars. Edit the table, not the sidecar.

> Note: the low-poly placeholder item models `build_items.py` generates (ammo, magazines,
> sights, foregrips, muzzles, stocks, irons, helmets, vests, backpacks) are **not** part of
> this repo — ceto uses its PUBG-derived assets only. The real attachment prefabs (sights,
> muzzle devices, grips, stocks, magazines and the magazine parts shown on the guns) come
> from the TslGame paks via `tools/extract_attachments.py` + `tools/blender/build_item.py`:
> 8 sights (Red Dot, Holo, 2x, 3x, 4x ACOG, 6x, 8x CQBSS, 15x PM II), 9 muzzle devices +
> choke, 5 foregrips, 3 stocks, 9 magazine attachments and 12 magazine part models. Sight
> eye points/radii are derived from the real lens geometry. (3x/6x sights and Half/Light/Thumb
> grips reuse the nearest PUBG optic/grip mesh — this pak build predates those items.)
> Ammo and armour/backpack items have no art yet, so those spawn-tool columns stay empty.
> Running `make items` rewrites the gun sidecars from the table but also regenerates the
> placeholder item art; use `python3 tools/extract_attachments.py` for item assets.

## An item is in exactly one place

`World`, `Gear` (a slot), `Bag` or `Fitted` (on a gun). `inventory.move(item, place)` is the only
thing that changes it: pickup, drop, equip, swap, fitting and drag and drop are all that call.
It returns false and changes nothing when the rules say no.

- Slots 1, 2: two-handed guns or the flag. 3: sidearm. 4: melee. 5: throwable.
- Guns never go in the bag. The bag is limited by size; vest and backpack add space and cannot
  come off while the bag needs them.
- A gun lists the attachment slots it has (`attach`); an attachment lists the gun classes it
  fits (`fits`). Both must agree.

## Multiplayer

Nothing above knows about the network. An item whose prefab has `"replicated": "true"` is
tracked by `net_client.odin`, which sends its place when it changes and calls `inventory.force`
when the server says otherwise. Each change carries a revision, so when two players grab the
same item the first one wins and the other's copy is taken back. A new item or attachment
needs no network code.

## Adding an attachment

Add an `item(...)` line in `tools/build_items.py` with `kind='attachment'`, `attach`, `fits`,
`category` and any multipliers: `mul_up`, `mul_side`, `mul_first`, `mul_hip`, `mul_pellet`, `mul_sway`,
`mul_ads`, `mul_reload` (1 = no change). Run `make items`. It appears in the spawn tool, the
inventory, its tooltip and multiplayer by itself. Sights also need `zoom`, `reticle`, `lens_r`,
`lens_z` and a `socket.eye`.

## Bullets

Real projectiles: they leave at the gun's own velocity, fall with gravity, and hit when they
arrive (terrain, solid props, players). `core.Shot_Hit` carries `body` and `head`, which is where
damage plugs in; nothing takes damage yet.

## Checks

Reloads also play per-weapon sounds from `Weapon_ReloadBank.bnk` (`reload_out/in/bolt.wav`),
scheduled by `fx.sound` children with `trigger: "reload"` and `at` (fraction of the reload);
`tools/add_reload_sfx.py` wires them. A weapon whose reload clip holds the rifle in the
support hand sets `reload_hand: "left"` (Kar98k) so the gun rides the left wrist instead.

`make animtest`, `make guntest`, and with a server running `make nettest`.
