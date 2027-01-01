// game/catalog — every item that exists, read from the asset folder.
//
// Nothing registers items by hand: a prefab under assets/item with a `category` param shows
// up in the spawn tool, and any replicated item can be created from its network `kind`.
package game

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import sim "../sim"

Catalog_Entry :: struct {
	prefab:   string, // "item.ak47"
	name:     string,
	category: string, // empty = not in the spawn tool
	kind:     u32,
}

@(private)
catalog: [dynamic]Catalog_Entry

// Order of the categories in the spawn tool; anything else is appended to ITEMS.
SPAWN_WEAPONS     := []string{"AR", "SR", "DMR", "Shotgun", "SMG", "Handgun", "Throwable", "Melee", "ETC", "LMG"}
SPAWN_ATTACHMENTS := []string{"FOREGRIP", "MAGAZINE", "MUZZLE", "STOCK", "SIGHT"}
SPAWN_ITEMS       := []string{"AMMO", "HELMET", "ARMOR", "BACKPACK"}

catalog_load :: proc() {
	Sidecar :: struct { name: string, params: map[string]string }
	dirs, err := os.read_all_directory_by_path("assets/item", context.allocator)
	if err != nil { return }
	for d in dirs {
		path := fmt.tprintf("assets/item/%s/%s.prefab.json", d.name, d.name)
		data, rerr := os.read_entire_file(path, context.allocator)
		if rerr != nil { continue }
		sc: Sidecar
		if json.unmarshal(data, &sc) != nil || sc.name == "" { continue }
		append(&catalog, Catalog_Entry{
			prefab = sc.name, name = sc.params["item_name"] or_else sc.name,
			category = sc.params["category"] or_else "", kind = sim.hash_u32(sc.name),
		})
	}
	slice.sort_by(catalog[:], proc(a, b: Catalog_Entry) -> bool {
		// "2x" before "15x": compare leading numbers as numbers
		na, nb := lead_number(a.name), lead_number(b.name)
		if na != nb { return na < nb }
		return strings.compare(a.name, b.name) < 0
	})
}

@(private)
lead_number :: proc(s: string) -> (n: int) {
	for ch in s { if ch < '0' || ch > '9' { break }; n = n * 10 + int(ch - '0') }
	return
}

item_name_of_kind :: proc(kind: u32) -> (string, bool) {
	for e in catalog { if e.kind == kind { return e.prefab, true } }
	return "", false
}

catalog_entries :: proc() -> []Catalog_Entry { return catalog[:] }
