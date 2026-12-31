# ceto — house rules

These are the conventions the whole project runs on. They replace the editor/reflection
magic of an off-the-shelf engine with **discipline**: fixed naming, a mirrored asset/code
tree, and a small sidecar format. Follow them exactly; when in doubt, the convention wins.

The target is a 2007-era workflow: **Blender is the level/asset authoring tool**, assets are
exported by a script into a small engine-native format, and the game is assembled
mechanically from those exports. raylib gives us the platform; everything above it is ours.

---

## 1. The four nouns

| Noun | What it is | Where it lives |
|---|---|---|
| **Object** | A reusable *behaviour* module (C++ "class"). e.g. `door`, `rigid_body`, `interactable`, `terrain`. | `src/game/objects/` |
| **Prefab** | A named, reusable *bundle of data + assets*: a mesh, sockets, child bindings, default params. References exactly one object `classname`. | `assets/<family>/<name>/` |
| **Instance** | A prefab placed in the world: a transform + per-instance param overrides + runtime state. | authored in a world manifest, spawned at load |
| **World** | The list of instances (and markers) that make up a level. | a world manifest file |

The golden split:

- **Visual = mesh.** A mesh never makes anything interactive.
- **Behaviour = object module, bound by `classname`.**
- **The bridge = the prefab's sidecar (`.prefab.json`):** mesh reference, sockets, child
  bindings, and `classname` + params.

A mesh with no `classname` is pure static decoration. A mesh with a `classname` gets an
object constructed for it, which owns the mesh and its state.

---

## 2. Naming

- **Prefab name:** `<family>.<name>` — lowercase, dot-separated, no spaces.
  Examples: `world.island`, `building.house_small`, `door.iron`, `prop.tree`.
- **Asset folder:** `assets/<family>/<name>/` — the dots become path separators, the last
  segment is the stem.
  `world.island` → `assets/world/island/`; `door.iron` → `assets/door/iron/`.
- **Asset files in that folder:** `<name>.glb`, `<name>.prefab.json`, plus any per-asset
  binary data (e.g. `<name>.height`). One prefab = one folder = one `.glb`.
- **Mesh node names inside the `.glb`:** lowercase, dot-separated, stable:
  `mesh.<part>` (e.g. `mesh.shell`, `mesh.roof`). Never rename casually.
- **Socket names:** `socket.<type>.<id>` — e.g. `socket.door.01`, `socket.spawn.01`.
  The socket's **local +Z** is the child's forward, **+Y** is up, origin is the hinge/pivot.
- **Classname:** lowercase, dot-separated, mirrors the object family: `terrain.island`,
  `door.iron`, `rigid_body`. A spawner is registered under the classname.
- **Code module path mirrors the asset path.** See §7.
- **IDs in a world manifest:** stable strings (`door_03`, `gate_main`). Cross-entity
  references use these names, never pointers across prefabs.

---

## 3. Coordinate & pivot rules

Fix these once, apply on export, never patch per-asset in code:

- **+Y up, right-handed.** glTF is Y-up; Blender is Z-up and the exporter converts. Author
  in Blender, but reason about the world in glTF space (X right, Y up, Z toward viewer).
- **Origin at the base / pivot.** Characters and props: feet/base at origin. Doors: origin
  at the hinge. Buildings: origin at ground center.
- **Apply scale on export.** 1 unit = 1 metre. No runtime scale fixups; there is no
  `prop_scale`-style table. Scale lives in the prefab `params` only if a prefab genuinely
  wants a default display scale.
- **Scale standard (anchor points):** 1 unit = 1 metre. Knight ≈ 1.73 units (about 6 ft);
  trees ≈ 8–15 units (25–50 ft); the island is ~8000 units across (8 km). When in doubt,
  measure against these. `build_island.py`, `import_prop.py` and `config/config.odin`
  encode them; keep new assets consistent.
- **Sockets define the child's local frame.** A door placed at a socket inherits the
  socket's position *and* orientation. Rotating the door about its local up axis opens it.

### Local-space rule

**Leaves store local transforms; they never know a global coordinate.** A door stores only
its transform relative to its socket; the building stores only its transform relative to the
world. World transforms are composed on demand:

```
world(child) = world(parent) ∘ local(socket) ∘ local(child)
```

Gameplay logic operates in each object's **own** space. Reach for a world coordinate only at
the boundary (proximity test, trigger check, save file), and compute it by composing.

---

## 4. Prefabs: shells, sockets, children

A reusable object with parts (a building with doors, a chest with a lid) is a **prefab with
children**, never one skinned mesh:

- **Model the shell with sockets.** Place an Empty at each attachment point named
  `socket.door.01`, oriented so its local frame is the child's frame.
- **Model each child as its own prefab** (`door.iron`) with its pivot at the hinge.
- **Bind children in the shell's sidecar:**

```json
"children": [
  { "socket": "socket.door.01", "prefab": "door.iron", "params": { "locked": "true" } }
]
```

At spawn, the shell object instantiates each child at the socket's composed transform and
sets the child's parent. The shell **owns** its children (they are born and die with it).

**Why not bones?** Bones are for *deformation*. A hinged door is a rigid part rotating about
a pivot; the pivot comes from the socket. Skinned doors break reuse, per-door state, and
instancing. Use animation *clips* only for non-interactive ambient motion (windmill, flag).

**Shared mesh, per-instance state.** A prefab loads its `.glb` once; every instance shares
that model and owns only its transform + state.

---

## 5. Objects (behaviour modules)

Odin has no inheritance, so "object X inherits/references base Y" means **composition +
vtable**:

- **Base components** are plain structs with proc-receiver operations, embedded into
  concrete objects: `rigid_body`, `interactable`, `container`. All real logic lives here.
- **The object interface** is a proc table (`core.Object_VTable`):
  `update / draw / interact / destroy`, plus the payload pointer.
- **A concrete object** is a struct that embeds `core.Object` (the base record) and any
  base components, sets `obj.payload = <itself>`, and exposes a module-level vtable.

```odin
Door :: struct {
    obj:  core.Object,   // base record (classname, transform, parent, vtable, payload)
    body: objects.Rigid_Body,   // composed base component
    open: f32,
    locked: bool,
}
```

Every concrete object module provides `spawn / draw / update / destroy` (as its vtable) and
is registered by classname:

```odin
registry_register(&reg, "door.iron", door_spawn)
```

**Copy-paste is fine, but only at the declarative layer.** A concrete object file may be a
near-copy of another that references/embeds the same base modules. The moment it starts
re-implementing rotation, collision, or interaction math, that logic has failed to live in
its base component — move it there.

**Interaction** is `vtable.interact(obj, actor) -> bool`. The interaction system finds the
nearest interactable in reach of the actor and calls its `interact`. Unknown/unimplemented
hook = `nil` proc slot, not a stub.

---

## 6. Ownership & lifetime

- **One owner per resource.** A prefab owns its loaded `.glb`; an object owns its state; the
  shell owns its children; the entity manager owns spawned objects.
- **Cleanup is deterministic**, `defer`red at the top level. A destroyed object frees its
  payload through `vtable.destroy`; unloading a prefab unloads its model once.
- **No globals for game state.** Modules expose data + procs; the world/manager wires them.

---

## 7. Tree layout — assets ↔ code mirror

The asset tree and code tree mirror each other so a file always tells you where its data is.

```
assets/                                   src/
  characters/                               main.odin
    player/player.glb                       config/config.odin
  world/                                    engine/            # game-agnostic services
    island/                                   math, random, clock, input,
      island.glb                              camera, mesh, color
      island.prefab.json                    core/              # object system
      island.height                           object, registry, prefab, manifest,
  building/                                   spawn, entities, transform, terrain, draw
    house_small/                            game/
      house_small.glb                         player/player.odin     # player.glb
      house_small.prefab.json                 objects/               # base components
  door/                                         rigid_body.odin
    iron/                                       interactable.odin
      iron.glb                                  door.odin
      iron.prefab.json                      world/
                                              island/island.odin     # world.island
```

Each folder under `src/` is an Odin package. The current tree implements `assets/characters`
and `assets/world`; the `building/` and `door/` rows show the target shape.

Rules:

- `src/game/objects/` = **reusable behaviour** (base components + object types).
- `src/world/<family>/<name>/` = **concrete prefab modules** that bind an asset to an object
  (copy-paste thin, reference the base behaviour; one folder per prefab, matching
  `assets/<family>/<name>/`).
- `src/engine/` = game-agnostic services (math, rng, clock, input, camera, mesh, colour).
  No game types. No direct raylib input calls elsewhere.
- `src/config/` = tunables + palette, data only. No asset paths beyond the asset root.
- `src/core/` = the object system: `Object`, vtable, registry, prefab, prefab library,
  manifest loader, entity manager, transform, terrain query. Game-agnostic.
- **Layering is one-way:** `main → game/world → core → engine → config`. Nothing imports
  upward. No cycles.

"Where is the asset for this code?" must be answerable by reading the path.

---

## 8. The sidecar loader (why we write it)

raylib loads geometry but does **not** expose the glTF node hierarchy or node `extras`, and
it has no concept of prefabs, sockets, or classnames. So we carry that information in our
own sidecar:

- **Blender export script** (headless, `tools/blender/`) walks the scene and writes, per
  prefab: the `.glb` and the `.prefab.json` (sockets, children, params). It may also write
  binary side data (e.g. a collision heightmap).
- **The engine loader** reads the `.prefab.json`, builds a `Prefab`, and the registry turns
  its `classname` into a live object.
- The sidecar is hand-editable and diff-friendly. It is the engine's scene/level format.

See `docs/MANIFEST.md` for the exact schema.

---

## 9. The Blender loop

1. Author the asset in Blender (shell + sockets; children as their own prefabs).
2. Run the export script for that prefab → `.glb` + `.prefab.json` (+ side data).
3. Because raylib reads `.glb` directly, **the Blender viewport is the preview**. Keep the
   conventions identical so what you see is what the engine draws.
4. Iterate: export → run → `CETO_SHOT=shot.png` screenshot → repeat.
5. New behaviour = a module in `src/game/objects/`, registered by classname. Placement and
   props are data, so level changes need no recompile.

---

## 10. Legacy / prohibited

- No off-the-shelf scene graph, no reflection-based editor, no ECS-of-the-month.
- No runtime procedural *environment* generation as the primary path — the world is authored
  in Blender and exported.
- No per-asset scale/pivot hacks in code; fix the asset.
- No logic duplicated out of a base component. No unnamed/magic asset paths — everything is
  addressed by prefab name.
