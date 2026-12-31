// engine/input — central control mapping + per-frame input snapshot.
//
// All gameplay input goes through named ACTIONS. Bindings are data in one table
// (`active_bindings`) and are runtime-remappable (regional / disability rebinds). Systems
// consume the `Input` snapshot and never touch raylib input directly, so rebinding / extra
// devices only changes this file.
package engine

import rl "vendor:raylib"
import "core:c"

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
	name := rl.GetKeyName(rl.KeyboardKey(b.code))
	if name != nil {
		return string(name)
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

	if captured {
		inp.mouse_delta = rl.GetMouseDelta()
	}
	return inp
}
