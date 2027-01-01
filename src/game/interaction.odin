// game/interaction — the "focus an interactable, prompt, interact" system.
//
// Each frame it finds the nearest interactable object in reach of the player, toggles its
// highlight (glow), and on the Interact action calls the object's `interact`. The prompt
// text is data-driven: the object's `prompt` proc returns its verb ("PICK UP", "OPEN", …).
// Any object whose vtable provides `prompt` participates — no hard-coded item list.
package game

import rl "vendor:raylib"
import core "../core"
import engine "../engine"
import player "player"
import objects "objects"
import inventory "inventory"

Interact_State :: struct {
	target:     ^core.Object,
	verb:       string,
	name:       string,
	offset:     f32, // prompt height above the target origin (m)
	has_target: bool,
}

// interaction_update advances the interaction system one frame.
interaction_update :: proc(state: ^Interact_State, p: ^player.Player, ents: ^core.Entities, inp: engine.Input) {
	actor := &p.anchor
	pos := p.position

	best: ^core.Object = nil
	best_d: f32 = 1e9
	best_prompt: core.Interact_Prompt

	for o in ents.items {
		if o == nil || o.parent != nil {
			continue // world-root objects only; held/child objects are not interactables
		}
		if !core.object_is_interactable(o) {
			continue
		}
		pr := core.object_prompt(o, actor)
		if !pr.ok {
			continue
		}
		wt := core.object_world_transform(o)
		d := rl.Vector3Distance(pos, wt.position)
		if d <= pr.range && d < best_d {
			best = o
			best_d = d
			best_prompt = pr
		}
	}

	// move the highlight from the old target to the new one
	if state.target != nil && state.target != best {
		core.object_highlight(state.target, false)
	}
	state.target = best
	state.has_target = best != nil
	if best != nil {
		state.verb = best_prompt.verb
		state.name = core.object_display_name(best)
		state.offset = best_prompt.offset
		core.object_highlight(best, true)
	} else {
		state.verb = ""
	}

	// fire the interaction
	if state.has_target && inp.interact_pressed {
		taken := inventory.take(p, state.target) if objects.item_of(state.target) != nil else core.object_interact(state.target, actor)
		if taken {
			core.object_highlight(state.target, false)
			state.target = nil
			state.has_target = false
			state.verb = ""
		}
	}
}
