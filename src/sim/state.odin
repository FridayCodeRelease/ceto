// sim/state — the generic replicated world-state model (pure; shared by server + client).
//
// An `Entity_Net` is the synced state of one replicated world entity (a flag, weapon, ...):
// where it is, which player holds it, and a small open-ended prop table (e.g. an "ammo"
// count). Nothing here is specific to a particular asset — new items just use these fields
// and props. The server keeps the authoritative copy; clients capture/apply via object hooks.
package sim

STATE_PLAYERS_MAX  :: 16
STATE_ENTITIES_MAX :: 8
STATE_PROPS_MAX    :: 4

Prop_Net :: struct {
	key:   u32, // hash of a property name, e.g. sim.prop_key("ammo")
	value: f32,
}

Entity_Net :: struct {
	id:         u32, // stable id = net_id_hash(world instance id)
	present:    bool,
	pos:        [3]f32, // world placement (valid while in the world, holder == 0)
	yaw:        f32,
	holder:     u8, // player id carrying it (0 = in the world)
	hand:       u8, // 0 none, 1 left, 2 right
	props:      [STATE_PROPS_MAX]Prop_Net,
	prop_count: int,
}

// FNV-1a 32-bit: stable hashing for entity ids and property keys (same on server + client).
hash_u32 :: proc(s: string) -> u32 {
	h := u32(2166136261)
	for i in 0 ..< len(s) {
		h ~= u32(s[i])
		h *= u32(16777619)
	}
	return h
}

net_id_hash :: proc(s: string) -> u32 {
	h := hash_u32(s)
	return h if h != 0 else 1
}

prop_key :: proc(name: string) -> u32 {
	return hash_u32(name)
}

entity_set_prop :: proc(e: ^Entity_Net, key: u32, value: f32) {
	for i in 0 ..< e.prop_count {
		if e.props[i].key == key {
			e.props[i].value = value
			return
		}
	}
	if e.prop_count < STATE_PROPS_MAX {
		e.props[e.prop_count] = Prop_Net{key = key, value = value}
		e.prop_count += 1
	}
}

entity_get_prop :: proc(e: ^Entity_Net, key: u32) -> (value: f32, ok: bool) {
	for i in 0 ..< e.prop_count {
		if e.props[i].key == key {
			return e.props[i].value, true
		}
	}
	return 0, false
}

// entity_state_eq compares two states for change detection (bit-exact floats are fine: the
// state is captured from the same object each time).
entity_state_eq :: proc(a, b: ^Entity_Net) -> bool {
	if a.id != b.id || a.present != b.present || a.holder != b.holder || a.hand != b.hand {
		return false
	}
	if a.pos != b.pos || a.yaw != b.yaw {
		return false
	}
	if a.prop_count != b.prop_count {
		return false
	}
	for i in 0 ..< a.prop_count {
		if a.props[i].key != b.props[i].key || a.props[i].value != b.props[i].value {
			return false
		}
	}
	return true
}
