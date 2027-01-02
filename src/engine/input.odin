// engine/input — central control mapping + per-frame input snapshot.
//
// All gameplay input goes through named ACTIONS. Bindings are data in one table
// (`active_bindings`) and are runtime-remappable (regional / disability rebinds). Systems
// consume the `Input` snapshot and never touch raylib input directly, so rebinding / extra
// devices only changes this file.
package engine

import rl "vendor:raylib"
import "core:c"
import "core:strings"

Action :: enum {
	Move_Forward,
	Move_Back,
	Strafe_Left,
	Strafe_Right,
	Run,           // sprint while held (default: Left Shift)
	Walk,          // walk while held (default: Left Ctrl)
	Free_Look,     // look around without turning (default: Left Alt)
	Jump,
	Crouch,
	Prone,
	Interact,      // interact with the focused object (default: F)
	Primary_Use,   // use whatever is in the active hand (default: left mouse)
	Secondary_Use, // aim: hold = shoulder, tap = sights (default: right mouse)
	Drop,          // drop the held item (default: G)
	Map,           // toggle the full map (default: M)
	Inventory,     // toggle the inventory (default: Tab)
	Impact,        // trigger the hit/impact reaction (default: H, test hook)
	Reload,        // reload the held firearm (default: R)
	Release_Mouse, // free/lock the cursor manually (default: `)
	Slot_1, Slot_2, Slot_3, Slot_4, Slot_5, // draw the weapon in that slot (default: 1-5)
	Holster,       // put the weapon away / take it back out (default: X)
	Fire_Mode,     // automatic <-> single (default: B)
	Peek_Left,     // lean out (default: Q / E)
	Peek_Right,
	Zero_Up,       // sight distance (default: Page Up / Page Down)
	Zero_Down,
	Calmer,        // test levels: weather down / up ([ and ])
	Rougher,
	Spawn_Tool,    // training spawn menu (default: ,)
	Back,          // close the open UI, or open the menu if none is up (default: Esc)
}

Binding_Device :: enum {
	Key,
	Mouse,
}

Binding :: struct {
	device: Binding_Device,
	code:   c.int, // rl.KeyboardKey or rl.MouseButton value
}

Bindings :: struct {
	slots: [Action]Binding,
}

// Remappable global mapping (systems read actions, never raw keys).
@(private)
active_bindings: Bindings

input_default_bindings :: proc() -> Bindings {
	b: Bindings
	b.slots[.Move_Forward]  = {.Key,   c.int(rl.KeyboardKey.W)}
	b.slots[.Move_Back]     = {.Key,   c.int(rl.KeyboardKey.S)}
	b.slots[.Strafe_Left]   = {.Key,   c.int(rl.KeyboardKey.A)}
	b.slots[.Strafe_Right]  = {.Key,   c.int(rl.KeyboardKey.D)}
	b.slots[.Run]           = {.Key,   c.int(rl.KeyboardKey.LEFT_SHIFT)}
	b.slots[.Walk]          = {.Key,   c.int(rl.KeyboardKey.LEFT_CONTROL)}
	b.slots[.Free_Look]     = {.Key,   c.int(rl.KeyboardKey.LEFT_ALT)}
	b.slots[.Jump]          = {.Key,   c.int(rl.KeyboardKey.SPACE)}
	b.slots[.Crouch]        = {.Key,   c.int(rl.KeyboardKey.C)}
	b.slots[.Prone]         = {.Key,   c.int(rl.KeyboardKey.Z)}
	b.slots[.Interact]      = {.Key,   c.int(rl.KeyboardKey.F)}
	b.slots[.Primary_Use]   = {.Mouse, c.int(rl.MouseButton.LEFT)}
	b.slots[.Secondary_Use] = {.Mouse, c.int(rl.MouseButton.RIGHT)}
	b.slots[.Drop]          = {.Key,   c.int(rl.KeyboardKey.G)}
	b.slots[.Map]           = {.Key,   c.int(rl.KeyboardKey.M)}
	b.slots[.Inventory]     = {.Key,   c.int(rl.KeyboardKey.TAB)}
	b.slots[.Impact]        = {.Key,   c.int(rl.KeyboardKey.H)}
	b.slots[.Reload]        = {.Key,   c.int(rl.KeyboardKey.R)}
	b.slots[.Release_Mouse] = {.Key,   c.int(rl.KeyboardKey.GRAVE)}
	b.slots[.Slot_1]        = {.Key,   c.int(rl.KeyboardKey.ONE)}
	b.slots[.Slot_2]        = {.Key,   c.int(rl.KeyboardKey.TWO)}
	b.slots[.Slot_3]        = {.Key,   c.int(rl.KeyboardKey.THREE)}
	b.slots[.Slot_4]        = {.Key,   c.int(rl.KeyboardKey.FOUR)}
	b.slots[.Slot_5]        = {.Key,   c.int(rl.KeyboardKey.FIVE)}
	b.slots[.Holster]       = {.Key,   c.int(rl.KeyboardKey.X)}
	b.slots[.Fire_Mode]     = {.Key,   c.int(rl.KeyboardKey.B)}
	b.slots[.Peek_Left]     = {.Key,   c.int(rl.KeyboardKey.Q)}
	b.slots[.Peek_Right]    = {.Key,   c.int(rl.KeyboardKey.E)}
	b.slots[.Zero_Up]       = {.Key,   c.int(rl.KeyboardKey.PAGE_UP)}
	b.slots[.Zero_Down]     = {.Key,   c.int(rl.KeyboardKey.PAGE_DOWN)}
	b.slots[.Calmer]        = {.Key,   c.int(rl.KeyboardKey.LEFT_BRACKET)}
	b.slots[.Rougher]       = {.Key,   c.int(rl.KeyboardKey.RIGHT_BRACKET)}
	b.slots[.Spawn_Tool]    = {.Key,   c.int(rl.KeyboardKey.COMMA)}
	b.slots[.Back]          = {.Key,   c.int(rl.KeyboardKey.ESCAPE)}
	return b
}

input_bindings_init :: proc() {
	active_bindings = input_default_bindings()
}

// input_set_binding remaps an action at runtime (settings menu / config file).
input_set_binding :: proc(action: Action, binding: Binding) {
	active_bindings.slots[action] = binding
}

input_binding :: proc(action: Action) -> Binding {
	return active_bindings.slots[action]
}

// action_label returns a short human-readable name for the bound control, e.g. "F" or
// "MOUSE LEFT" — used by the "PRESS F TO ..." prompt so it follows rebinds.
action_label :: proc(action: Action) -> string {
	b := active_bindings.slots[action]
	if b.device == .Mouse {
		#partial switch rl.MouseButton(b.code) {
		case .LEFT:   return "LEFT MOUSE"
		case .RIGHT:  return "RIGHT MOUSE"
		case .MIDDLE: return "MIDDLE MOUSE"
		case:         return "MOUSE"
		}
		return "MOUSE"
	}
	#partial switch rl.KeyboardKey(b.code) { // keys without a printable name
	case .LEFT_SHIFT, .RIGHT_SHIFT:     return "Shift"
	case .LEFT_CONTROL, .RIGHT_CONTROL: return "Ctrl"
	case .LEFT_ALT, .RIGHT_ALT:         return "Alt"
	case .SPACE:     return "Space"
	case .TAB:       return "Tab"
	case .ESCAPE:    return "Esc"
	case .PAGE_UP:   return "PgUp"
	case .PAGE_DOWN: return "PgDn"
	}
	name := rl.GetKeyName(rl.KeyboardKey(b.code))
	if name != nil {
		return strings.to_upper(string(name), context.temp_allocator)
	}
	return "?"
}

@(private)
binding_down :: proc(b: Binding) -> bool {
	if b.device == .Mouse {
		return rl.IsMouseButtonDown(rl.MouseButton(b.code))
	}
	return rl.IsKeyDown(rl.KeyboardKey(b.code))
}

@(private)
binding_pressed :: proc(b: Binding) -> bool {
	if b.device == .Mouse {
		return rl.IsMouseButtonPressed(rl.MouseButton(b.code))
	}
	return rl.IsKeyPressed(rl.KeyboardKey(b.code))
}

action_down :: proc(a: Action) -> bool {
	return binding_down(active_bindings.slots[a])
}

action_pressed :: proc(a: Action) -> bool {
	return binding_pressed(active_bindings.slots[a])
}

Input :: struct {
	move:              rl.Vector2, // x = strafe (+right), y = forward (+forward), normalised
	run:               bool,
	walk:              bool,
	free_look:         bool,
	jump_pressed:      bool,
	crouch_pressed:    bool,
	calmer, rougher:   bool,
	jump_down:         bool,
	crouch_down:       bool,
	prone_pressed:     bool,
	interact_pressed:  bool,
	interact_down:     bool,
	primary_pressed:   bool,
	primary_down:      bool,
	secondary_pressed: bool,
	secondary_down:    bool,
	drop_pressed:      bool,
	impact_pressed:    bool,
	reload_pressed:    bool,
	map_pressed:       bool,
	inventory_pressed: bool,
	mouse_delta:       rl.Vector2,
	back_pressed:      bool,
	release_mouse:     bool,
	slot:              int, // 1-5 pressed this frame, 0 = none
	wheel:             f32,
	holster_pressed:   bool,
	fire_mode_pressed: bool,
	peek:              f32, // -1 left, +1 right
	zero:              int, // -1, 0, +1
	spawn_pressed:     bool,
}

// input_sample reads the current keyboard/mouse state into an action snapshot. Mouse
// delta is only reported while the cursor is captured (so menus can use the mouse freely).
input_sample :: proc(captured: bool) -> Input {
	inp: Input

	ax: f32
	ay: f32
	if action_down(.Strafe_Right) { ax += 1 }
	if action_down(.Strafe_Left)  { ax -= 1 }
	if action_down(.Move_Forward) { ay += 1 }
	if action_down(.Move_Back)    { ay -= 1 }
	move := rl.Vector2{ax, ay}
	if ax != 0 || ay != 0 {
		move = rl.Vector2Normalize(move)
	}
	inp.move = move

	inp.run = action_down(.Run)
	inp.walk = action_down(.Walk)
	inp.free_look = action_down(.Free_Look)
	inp.jump_pressed = action_pressed(.Jump)
	inp.crouch_pressed = action_pressed(.Crouch)
	inp.jump_down = action_down(.Jump)
	inp.crouch_down = action_down(.Crouch)
	inp.prone_pressed = action_pressed(.Prone)
	inp.interact_pressed = action_pressed(.Interact)
	inp.interact_down = action_down(.Interact)
	inp.primary_pressed = action_pressed(.Primary_Use)
	inp.primary_down = action_down(.Primary_Use)
	inp.secondary_pressed = action_pressed(.Secondary_Use)
	inp.secondary_down = action_down(.Secondary_Use)
	inp.drop_pressed = action_pressed(.Drop)
	inp.impact_pressed = action_pressed(.Impact)
	inp.reload_pressed = action_pressed(.Reload)
	inp.map_pressed = action_pressed(.Map)
	inp.inventory_pressed = action_pressed(.Inventory)
	inp.back_pressed = action_pressed(.Back)
	inp.release_mouse = action_pressed(.Release_Mouse)

	for a, i in ([5]Action{.Slot_1, .Slot_2, .Slot_3, .Slot_4, .Slot_5}) { if action_pressed(a) { inp.slot = i + 1 } }
	inp.holster_pressed = action_pressed(.Holster)
	inp.fire_mode_pressed = action_pressed(.Fire_Mode)
	if action_down(.Peek_Left) { inp.peek -= 1 }
	if action_down(.Peek_Right) { inp.peek += 1 }
	if action_pressed(.Zero_Up) { inp.zero += 1 }
	if action_pressed(.Zero_Down) { inp.zero -= 1 }
	inp.calmer, inp.rougher = action_pressed(.Calmer), action_pressed(.Rougher)
	inp.spawn_pressed = action_pressed(.Spawn_Tool)

	if captured {
		inp.wheel = rl.GetMouseWheelMove()
		inp.mouse_delta = rl.GetMouseDelta()
	}
	return inp
}
