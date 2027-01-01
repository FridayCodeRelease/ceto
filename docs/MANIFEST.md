# Manifests & sidecars

Two small JSON formats carry everything raylib's loaders can't: a **prefab sidecar** (one per
prefab, lives in the prefab's asset folder) and a **world manifest** (one per level, lists
placed instances). Coordinates are glTF space: **+Y up, X right, Z toward viewer, metres**.

---

## Prefab sidecar — `<assets>/<family>/<name>/<name>.prefab.json`

Authored/emitted by the Blender export script. Describes one reusable prefab.

```json
{
  "name": "world.island",
  "classname": "terrain.island",
  "mesh": "island.glb",
  "sockets": [
    { "name": "socket.spawn.01", "position": [0.0, 12.5, 0.0], "rotation": [0, 0, 0, 1], "scale": 1.0 }
  ],
  "children": [
    { "socket": "socket.door.01", "prefab": "door.iron", "params": { "locked": "true" } }
  ],
  "params": { "heightmap": "island.height" }
}
```

| Field | Type | Required | Meaning |
|---|---|---|---|
| `name` | string | yes | Prefab name, `<family>.<name>`. Must match the path. |
| `classname` | string | yes | Behavior object to construct (registry key). |
| `mesh` | string | no | `.glb` filename in this folder. Omit for data-only prefabs. |
| `sockets` | array | no | Attachment points. Each: `name`, `position` `[x,y,z]`, `rotation` quaternion `[x,y,z,w]`, `scale`. |
| `grip_pose` | array | no | Masked arm rotations: records with bone `name` and parent-local quaternion `rotation` (xyzw). |
| `grip_prone_pose` | array | no | Optional prone-specific override for the same grip sockets. See [GRIPS.md](GRIPS.md). |
| `children` | array | no | Child bindings spawned at a socket: `socket` (socket name), `prefab` (child prefab name), optional `params` overrides. |
| `params` | object | no | Free-form `string → string` key/values for the object module. Parsed by the module with typed helpers. |

Rules:

- Unknown fields are ignored; missing optional fields take defaults.
- `classname` must be registered before spawn or the instance is skipped with a warning.
- A prefab's `mesh` is loaded **once** and shared by every instance.
- Sockets are the only thing children hang off; never compute child placement in code.
- `children[].params` overrides the child prefab's params for that binding only (read via
  `core.object_param` on the child object). Used e.g. for per-weapon `fx.sound` bindings.
- Fireable objects call `core.object_fire_tree(o)`: every child's `fire` vtable hook runs,
  so `fx.sound` / `fx.muzzle_flash` children are the whole effect tree (no hardcoding).
- Generic state flags live on the object (`core.object_tag`/`object_tag_set`), e.g. a weapon's
  `"suppressed"`; fx children gate on them with `when` / `unless` params.
- Fireable objects also deliver shot hits: `core.object_impact_tree(o, hit)` calls every
  child's `impact` vtable hook with a `core.Shot_Hit{position, normal, distance}`
  (`fx.tracer` casts the ray and calls it; `fx.decal` stamps a decal, `fx.sound` with
  `trigger:"impact"` plays the hit sound).

---

## World manifest — `assets/world/<name>/<name>.world.json`

Lists placed instances. It is the level file. (Not emitted yet; schema fixed so the loader
and the Blender exporter agree.)

```json
{
  "name": "world.overworld",
  "instances": [
    { "id": "island", "prefab": "world.island", "position": [0, 0, 0], "rotation": [0, 0, 0, 1], "scale": 1.0 },
    { "id": "house_a", "prefab": "building.house_small", "position": [12, 6, -4] },
    { "id": "house_a", "prefab": "building.house_small", "params": { "door": "locked" } }
  ]
}
```

| Field | Type | Required | Meaning |
|---|---|---|---|
| `id` | string | yes | Stable unique name; used for cross-entity references. |
| `prefab` | string | yes | Prefab name to instantiate. |
| `position` | `[x,y,z]` | no | Default `[0,0,0]`. |
| `rotation` | quaternion `[x,y,z,w]` | no | Default identity `[0,0,0,1]`. |
| `scale` | f32 | no | Default `1.0`. |
| `params` | object | no | Per-instance overrides merged over the prefab's `params`. |

---

## Side data files

Binary collateral a prefab's object module loads by name, referenced from `params`:

### `<name>.height` — terrain collision heightmap (classname `terrain.island`)

Little-endian binary, used by the island's `height_at` query. Matches the exported mesh:

| Offset | Type | Meaning |
|---|---|---|
| 0 | `char[4]` | magic `"CETH"` |
| 4 | `u32` | `res` — samples per side |
| 8 | `f32` | `size` — world extent per side, centred on origin |
| 12 | `f32[res*res]` | row-major heights, `z` outer / `x` inner, sample at `x = -size/2 + i*size/(res-1)` |

The visual mesh should be generated from the same height function so visuals and collision
agree.

---

## Loader contract (core/manifest.odin)

1. Resolve a prefab name → folder (`dots → slashes`, stem = last segment).
2. Parse `<stem>.prefab.json` into a `core.Prefab` (mesh path, sockets, children, params).
3. Load the `.glb` once into the prefab.
4. `registry_spawn(prefab, transform)` constructs the object for `classname`, attaches
   children at their sockets, and adds the object to the entity list.
